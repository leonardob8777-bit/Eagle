#!/usr/bin/env python3
"""Exercise current theme ZIP extraction without a historical Lara checkout.

Ordinary fixtures cover stored/deflated entries, metadata and traversal skips,
CRC and write failures, and three deliberate extractor regressions. The
preexisting-destination-symlink contract is strict by default; use
--skip-symlink-contract only to characterize the other rules before its fix.
"""
import argparse
import io
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile

from eagle_project_paths import app_source_path


parser = argparse.ArgumentParser()
parser.add_argument("--skip-symlink-contract", action="store_true",
                    help="run ordinary fixtures while the symlink fix is pending")
args = parser.parse_args()

root = Path(__file__).resolve().parents[1]
archive = root / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
extractor = root / app_source_path("EagleCore/Archives/EagleThemeArchiveExtractor.swift")
icon = (root / app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")).read_text()
passcode = (root / app_source_path("EagleServices/Passcode/EaglePasscodePackageImporter.swift")).read_text()
source = extractor.read_text()

assert source.startswith("import Foundation\n")
assert all(name not in source for name in (
    "laramgr", "EagleAccessManager", "LaraL10n", "SwiftUI", "UIKit",
)), "Theme extractor acquired an app/manager dependency"
assert "maximumArchiveBytes = 64 * 1024 * 1024" in source
assert "maximumEntryBytes: UInt64 = 16 * 1024 * 1024" in source
assert "maximumExpandedBytes: UInt64 = 128 * 1024 * 1024" in source
assert "maximumEntries = 4096" in source
assert "let normalizedPath = entry.path.replacingOccurrences(of: \"\\\\\", with: \"/\")" in source
assert "guard !normalizedPath.contains(\"..\") else" in source
assert source.count("if isArchiveMetadata(normalizedPath) {") == 1
assert "try EagleThemeArchiveExtractor.copyArchive(at: workingURL, to: archivePath)" in icon
assert icon.index("try EagleThemeArchiveExtractor.copyArchive(at: workingURL, to: archivePath)") < icon.index(
    "try unzipFile(at: archivePath, to: extractDir)"
)
assert icon.count("try EagleThemeArchiveExtractor.extract(") == 1
assert "try EagleThemeArchiveExtractor.copyArchive(at: url, to: zipPath)" in passcode
assert passcode.index("try EagleThemeArchiveExtractor.copyArchive(at: url, to: zipPath)") < passcode.index(
    "try EagleThemeArchiveExtractor.extract("
)
assert "defer {" in passcode and "removeItem(at: tempDir)" in passcode

runner = r'''
import Foundation

nonisolated func snapshot(_ root: URL) throws -> [String: Data] {
    var result: [String: Data] = [:]
    let entries = FileManager.default.enumerator(atPath: root.path)!
    for case let relative as String in entries {
        let url = root.appendingPathComponent(relative)
        if try !url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory! {
            result["/" + relative] = try Data(contentsOf: url)
        }
    }
    return result
}

@main struct Checks {
    nonisolated static func main() throws {
        let fm = FileManager.default
        if CommandLine.arguments[1] == "symlink" {
            let source = URL(fileURLWithPath: CommandLine.arguments[2])
            let destination = URL(fileURLWithPath: CommandLine.arguments[3])
            let outside = URL(fileURLWithPath: CommandLine.arguments[4])
            var failed = false
            do {
                try EagleThemeArchiveExtractor.extract(
                    at: source, to: destination, archiveLog: { _ in }, log: { _ in }
                )
            } catch { failed = true }
            precondition(failed, "Preexisting symlink should reject the archive")
            precondition(!fm.fileExists(atPath: outside.appendingPathComponent("0.png").path),
                         "ZIP entry escaped through destination symlink")
            precondition((try? fm.destinationOfSymbolicLink(
                atPath: destination.appendingPathComponent("digits").path
            )) != nil, "Extractor changed someone else's symlink")
            print("PASS: preexisting destination symlink rejected; outside bytes unchanged")
            return
        }
        precondition(CommandLine.arguments[1] == "ordinary")
        for path in CommandLine.arguments.dropFirst(2) {
            let source = URL(fileURLWithPath: path)
            let base = source.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: base) }
            let destination = base.appendingPathComponent("output")
            var messages: [String] = []
            var failed = false
            do {
                try EagleThemeArchiveExtractor.extract(
                    at: source, to: destination,
                    archiveLog: { _ in }, log: { messages.append($0) }
                )
            } catch { failed = true }
            let tree = try snapshot(destination)
            let name = source.lastPathComponent
            if name.hasPrefix("valid-") {
                precondition(!failed, "Valid archive failed: " + name)
                precondition(tree == [
                    "/digits/0.png": Data("zero".utf8),
                    "/digits/1.jpg": Data("one".utf8),
                    "/digits/2.jpeg": Data("two".utf8),
                    "/empty": Data()
                ], "Valid archive wrote missing, metadata, or traversal entries: " + name)
                precondition(messages.contains("skip path traversal: ../escape.png"))
                precondition(messages.contains("skip path traversal: ../escape2.png"))
                precondition(messages.contains("skip archive metadata: __MACOSX/3.png"))
            } else if name.hasPrefix("crc-") {
                precondition(failed, "Corrupt first entry was accepted")
                precondition(tree["/0.png"] == nil && tree["/1.png"] == nil,
                             "Extractor continued after CRC failure")
            } else if name.hasPrefix("write-") {
                precondition(failed, "Directory/file collision was accepted")
                precondition(tree["/collision"] == Data("file".utf8))
                precondition(tree["/1.png"] == nil,
                             "Extractor continued after write failure")
            } else {
                precondition(name == "malformed.passthm" && failed && tree.isEmpty,
                             "Malformed archive was accepted")
            }
            precondition(!fm.fileExists(atPath: base.appendingPathComponent("escape.png").path))
            precondition(!fm.fileExists(atPath: base.appendingPathComponent("escape2.png").path))
        }
        print("PASS: stored/deflated entries, metadata/traversal skips, CRC/write stop and malformed ZIP")
    }
}
'''

flags = ["-swift-version", "5", "-default-isolation", "MainActor",
         "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library"]


def compile_fixture(work: Path, extractor_path: Path, name: str) -> Path:
    binary = work / name
    result = subprocess.run([
        "swiftc", *flags, str(archive), str(extractor_path),
        str(work / "Checks.swift"), "-o", str(binary),
    ], capture_output=True, text=True, timeout=90)
    assert result.returncode == 0, f"{name} did not compile: {result.stderr[-3000:]}"
    return binary


with tempfile.TemporaryDirectory(prefix="eagle-theme-archive-") as directory:
    work = Path(directory)
    (work / "Checks.swift").write_text(runner)
    cases = []

    def fixture(name: str, data: bytes) -> Path:
        path = work / (name + ".passthm")
        path.write_bytes(data)
        cases.append(str(path))
        return path

    for compression in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=compression) as output:
            for path, data in [
                ("digits/", b""), ("digits/0.png", b"zero"),
                ("digits/1.jpg", b"one"), ("digits\\2.jpeg", b"two"),
                ("empty", b""), ("__MACOSX/3.png", b"metadata"),
                ("digits/.DS_Store", b"metadata"), ("digits/._4.png", b"metadata"),
                ("../escape.png", b"escape"), ("..\\escape2.png", b"escape"),
            ]:
                output.writestr(path, data)
        fixture(f"valid-{compression}", buffer.getvalue())

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as output:
        output.writestr("0.png", b"bad")
        output.writestr("1.png", b"good")
    broken = bytearray(buffer.getvalue())
    central = broken.index(b"PK\x01\x02")
    struct.pack_into("<I", broken, central + 16, 0)
    fixture("crc-failure", broken)

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as output:
        output.writestr("collision", b"file")
        output.writestr("collision/0.png", b"cannot write")
        output.writestr("1.png", b"still imported")
    fixture("write-failure", buffer.getvalue())
    fixture("malformed", b"not a ZIP")

    symlink_zip = work / "symlink.passthm"
    with zipfile.ZipFile(symlink_zip, "w") as output:
        output.writestr("digits/0.png", b"outside")
    destination = work / "link-destination"
    outside = work / "outside"
    destination.mkdir()
    outside.mkdir()
    (destination / "digits").symlink_to(outside, target_is_directory=True)

    binary = compile_fixture(work, extractor, "verify")
    subprocess.run([str(binary), "ordinary", *cases], cwd=work, check=True, timeout=30)
    mutations = {
        "allow-traversal": ('guard !normalizedPath.contains("..") else',
                            'guard true else'),
        "keep-metadata": ('if isArchiveMetadata(normalizedPath) {', 'if false {'),
        "continue-after-failure": (
            'log("extract fail: \\(entry.path) to \\(error.localizedDescription)")\n'
            '                    throw error',
            'log("extract fail: \\(entry.path) to \\(error.localizedDescription)")\n'
            '                    continue',
        ),
    }
    for name, (old, new) in mutations.items():
        assert source.count(old) == 1, f"Mutation boundary changed: {name}"
        changed = work / f"{name}.swift"
        changed.write_text(source.replace(old, new, 1))
        mutant = compile_fixture(work, changed, name)
        result = subprocess.run([str(mutant), "ordinary", *cases], cwd=work,
                                capture_output=True, text=True, timeout=30)
        assert result.returncode != 0, f"Archive fixture missed mutation: {name}"
    print("PASS: three extractor regressions rejected without historical Lara source", flush=True)

    if not args.skip_symlink_contract:
        result = subprocess.run([
            str(binary), "symlink", str(symlink_zip), str(destination), str(outside),
        ], cwd=work, capture_output=True, text=True, timeout=30)
        if result.returncode != 0 or (outside / "0.png").exists():
            print("FAIL: preexisting destination symlink allowed a ZIP write outside extraction", file=sys.stderr)
            sys.exit(1)
        print(result.stdout.strip())
    else:
        print("SKIP: strict preexisting symlink contract pending production fix")

print("PASS: Icon and Passcode callers use bounded shared extractor in fresh temporary directories")
