#!/usr/bin/env python3
"""Exercise bounded reads/copies with scratch files and simulated native reads."""
from pathlib import Path
import resource
import signal
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_sandbox_directory_listing import verify_listing_migration


def verify_reader_migration(root):
    path = "lara/views/fm/FileSystemHelpers.swift"
    previous = subprocess.check_output(["git", "show", f"af7f23e:{path}"], cwd=root, text=True)
    expected = previous.replace(declaration(previous, "static func readdata("), '''static func readdata(path: String, readsbx: Bool, max: Int) -> Data? {
        EagleFileReader.read(
            path: path,
            readsSandbox: readsbx,
            maximumSize: max,
            outsideRead: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) }
        )
    }''', 1)
    expected = expected.replace(declaration(previous, "static func preparetemp("), '''static func preparetemp(item: santanderitem, readsbx: Bool, maxbytes: Int64) -> URL? {
        EagleFileReader.prepareTemporary(
            path: item.path,
            readsSandbox: readsbx,
            maximumSize: maxbytes,
            outsideFileSize: { vfs_filesize($0) },
            outsideRead: { path, count, offset in
                var bytes = [UInt8](repeating: 0, count: count)
                let got = vfs_read(path, &bytes, count, off_t(offset))
                guard got > 0, got <= count else { return nil }
                return Data(bytes.prefix(Int(got)))
            }
        )
    }''', 1)
    expected = expected.replace(declaration(previous, "static func sbxfilesize("), '''static func sbxfilesize(path: String) -> Int64? {
        EagleFileReader.sandboxFileSize(path: path)
    }''', 1)
    # Validate the subsequent listing/name extraction, then compare its reference.
    assert verify_listing_migration(root) == expected, "File helper changed outside read/copy delegation"
    reader = (root / app_source_path("EagleAdapters/Files/EagleFileReader.swift")).read_text()
    assert [line for line in reader.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(symbol not in reader for symbol in ("laramgr", "EagleAccessManager", "RemoteCall", "vfs_", "DarkSword", "UIKit", "SwiftUI"))
    return previous


def content_reader_methods(root, temporary_directory):
    """Extract the current read/copy methods and the real app callback bodies."""
    access = (root / app_source_path("EagleAdapters/Files/EagleFileContentAccess.swift")).read_text()
    services = (root / app_source_path("EagleServices/Files/EagleFileContentServices.swift")).read_text()
    methods = "\n\n".join(
        declaration(access, marker).replace("func ", "static func ", 1)
        for marker in ("func read(", "func prepareTemporary(")
    )
    default_directory = "URL(fileURLWithPath: NSTemporaryDirectory())"
    assert methods.count(default_directory) == 1
    methods = methods.replace(default_directory, temporary_directory, 1)
    for name, signature in (
        ("readOutside", "(String, Int) -> Data?"),
        ("outsideFileSize", "(String) -> Int64"),
        ("readOutsideChunk", "(String, Int, Int64) -> Data?"),
    ):
        binding = declaration(services, name + ": {")
        callback = binding[len(name + ": "):]
        methods += "\n\nstatic var " + name + ": " + signature + " {\n    " + callback + "\n}"
    return methods


def limit_copy_output():
    # Restrict only the dedicated child process, never the app or host shell.
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    _, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
    resource.setrlimit(resource.RLIMIT_FSIZE, (0, hard))


def main():
    root = Path(__file__).resolve().parents[1]
    reference = verify_reader_migration(root)
    fixture = (root / "scripts/verify_file_reader.swift").read_text()
    methods = "\n\n".join(declaration(reference, marker) for marker in (
        "static func readdata(", "static func preparetemp(", "static func sbxfilesize(",
    )).replace("NSTemporaryDirectory()", "ReadFixture.root.path")
    fixture += "\n@MainActor extension ReferenceReader {\n" + methods + "\n}\n"
    fixture += "\n@MainActor extension CurrentReader {\n" + content_reader_methods(root, "ReadFixture.root") + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-file-reader-") as directory:
        work = Path(directory)
        code = work / "Fixture.swift"
        code.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(code), str(root / app_source_path("EagleAdapters/Files/EagleFileReader.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Access/EagleVFSOperationGate.swift")), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=30)
        subprocess.run([str(binary), str(work), "--write-failure"], check=True, timeout=20, preexec_fn=limit_copy_output)


if __name__ == "__main__":
    main()
