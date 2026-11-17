#!/usr/bin/env python3
"""Exercise bounded reads/copies with scratch files and simulated native reads."""
from pathlib import Path
import resource
import signal
import subprocess
import tempfile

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
    reader = (root / "lara/EagleAdapters/Files/EagleFileReader.swift").read_text()
    assert [line for line in reader.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(symbol not in reader for symbol in ("laramgr", "RemoteCall", "vfs_", "DarkSword", "UIKit", "SwiftUI"))
    return previous


def limit_copy_output():
    # Restrict only the dedicated child process, never the app or host shell.
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    _, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
    resource.setrlimit(resource.RLIMIT_FSIZE, (0, hard))


def main():
    root = Path(__file__).resolve().parents[1]
    reference = verify_reader_migration(root)
    current = (root / "lara/views/fm/FileSystemHelpers.swift").read_text()
    fixture = (root / "scripts/verify_file_reader.swift").read_text()
    for name, source in (("ReferenceReader", reference), ("CurrentReader", current)):
        markers = ["static func readdata(", "static func preparetemp("]
        if name == "ReferenceReader":
            markers.append("static func sbxfilesize(")
        methods = "\n\n".join(declaration(source, marker) for marker in markers)
        if name == "ReferenceReader":
            methods = methods.replace("NSTemporaryDirectory()", "ReadFixture.root.path")
        else:
            methods = methods.replace("maximumSize: maxbytes,", "maximumSize: maxbytes,\n            temporaryDirectory: ReadFixture.root,", 1)
        fixture += "\n@MainActor extension " + name + " {\n" + methods + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-file-reader-") as directory:
        work = Path(directory)
        code = work / "Fixture.swift"
        code.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(code), str(root / "lara/EagleAdapters/Files/EagleFileReader.swift"),
            str(root / "lara/EagleCore/Files/EagleFileItem.swift"), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=30)
        subprocess.run([str(binary), str(work), "--write-failure"], check=True, timeout=20, preexec_fn=limit_copy_output)


if __name__ == "__main__":
    main()
