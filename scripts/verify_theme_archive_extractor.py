#!/usr/bin/env python3
"""Exercise current theme ZIP extraction without a historical Lara checkout.

Ordinary fixtures cover stored/deflated entries, repeated and dot separators,
metadata and traversal skips,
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
import warnings
import zipfile

from eagle_project_paths import app_source_path


parser = argparse.ArgumentParser()
parser.add_argument("--skip-symlink-contract", action="store_true",
                    help="run ordinary fixtures while the symlink fix is pending")
parser.add_argument("--extractor-source", type=Path,
                    help="use a candidate extractor source from another worktree")
args = parser.parse_args()

root = Path(__file__).resolve().parents[1]
archive = root / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
extractor = args.extractor_source or root / app_source_path(
    "EagleCore/Archives/EagleThemeArchiveExtractor.swift"
)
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
assert "!normalizedPath.contains(\"..\")" in source
assert "!normalizedPath.hasPrefix(\"/\")" in source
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
            let link = URL(fileURLWithPath: CommandLine.arguments[5])
            let position = CommandLine.arguments[6]
            var failed = false
            do {
                try EagleThemeArchiveExtractor.extract(
                    at: source, to: destination, archiveLog: { _ in }, log: { _ in }
                )
            } catch { failed = true }
            let outsideFile = outside.appendingPathComponent(
                position == "parent" ? "output/0.png" : "0.png"
            )
            if position == "leaf" {
                precondition(!failed, "Leaf symlink should be replaced inside extraction root")
                let outsideBytes = try Data(contentsOf: outsideFile)
                let insideBytes = try Data(contentsOf: link)
                precondition(outsideBytes == Data("original".utf8),
                             "Leaf symlink target was overwritten")
                precondition(insideBytes == Data("new".utf8),
                             "Leaf output was not published")
                precondition((try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil,
                             "Leaf symlink was not replaced")
            } else {
                precondition(failed, "Ancestor or nested symlink should reject the archive")
                precondition(!fm.fileExists(atPath: outsideFile.path),
                             "ZIP entry escaped through destination symlink")
                if position == "parent" {
                    precondition(!fm.fileExists(atPath: outside.appendingPathComponent("output").path),
                                 "Extractor created a directory through a parent symlink")
                }
                precondition((try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil,
                             "Extractor changed someone else's symlink")
            }
            print("PASS: \(position) symlink did not redirect extraction")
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
                    "/digits/3.png": Data("three".utf8),
                    "/digits/4.png": Data("four".utf8),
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
            } else if name.hasPrefix("duplicate-") {
                precondition(!failed, "Duplicate regular ZIP entries were rejected")
                precondition(tree == ["/same.png": Data("second".utf8)],
                             "Last duplicate entry did not replace the first")
            } else {
                precondition(name == "malformed.passthm" && failed && tree.isEmpty,
                             "Malformed archive was accepted")
            }
            precondition(!fm.fileExists(atPath: base.appendingPathComponent("escape.png").path))
            precondition(!fm.fileExists(atPath: base.appendingPathComponent("escape2.png").path))
        }
        print("PASS: stored/deflated entries, repeated/dot separators, last duplicate wins, metadata/traversal skips, CRC/write stop and malformed ZIP")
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
            # URL-based imports accepted these relative separators. Keep that
            # valid behavior while directory-FD extraction rejects symlinks.
            for path, data in [
                ("digits/", b""), ("digits/0.png", b"zero"),
                ("digits/1.jpg", b"one"), ("digits\\2.jpeg", b"two"),
                ("digits//3.png", b"three"), ("digits/./4.png", b"four"),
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
    buffer = io.BytesIO()
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", message="Duplicate name:",
                                category=UserWarning)
        with zipfile.ZipFile(buffer, "w") as output:
            output.writestr("same.png", b"first")
            output.writestr("same.png", b"second")
    fixture("duplicate-last-wins", buffer.getvalue())
    fixture("malformed", b"not a ZIP")

    nested_zip = work / "nested-symlink.passthm"
    with zipfile.ZipFile(nested_zip, "w") as output:
        output.writestr("digits/0.png", b"outside")
    simple_zip = work / "simple-symlink.passthm"
    with zipfile.ZipFile(simple_zip, "w") as output:
        output.writestr("0.png", b"new")
    nested_destination = work / "nested-destination"
    nested_outside = work / "nested-outside"
    nested_destination.mkdir()
    nested_outside.mkdir()
    nested_link = nested_destination / "digits"
    nested_link.symlink_to(nested_outside, target_is_directory=True)
    root_destination = work / "root-destination"
    root_outside = work / "root-outside"
    root_outside.mkdir()
    root_destination.symlink_to(root_outside, target_is_directory=True)
    parent_nominal = work / "parent-nominal"
    parent_outside = work / "parent-outside"
    parent_nominal.mkdir()
    parent_outside.mkdir()
    parent_link = parent_nominal / "link"
    parent_link.symlink_to(parent_outside, target_is_directory=True)
    parent_destination = parent_link / "output"
    leaf_destination = work / "leaf-destination"
    leaf_outside = work / "leaf-outside"
    leaf_destination.mkdir()
    leaf_outside.mkdir()
    (leaf_outside / "0.png").write_bytes(b"original")
    leaf_link = leaf_destination / "0.png"
    leaf_link.symlink_to(leaf_outside / "0.png")
    symlink_cases = [
        ("parent", simple_zip, parent_destination, parent_outside, parent_link),
        ("root", simple_zip, root_destination, root_outside, root_destination),
        ("nested", nested_zip, nested_destination, nested_outside, nested_link),
        ("leaf", simple_zip, leaf_destination, leaf_outside, leaf_link),
    ]

    binary = compile_fixture(work, extractor, "verify")
    subprocess.run([str(binary), "ordinary", *cases], cwd=work, check=True, timeout=30)
    mutations = {
        "allow-traversal": ('!normalizedPath.contains("..")', 'true'),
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
        failures = []
        for position, zip_path, destination, outside, link in symlink_cases:
            result = subprocess.run([
                str(binary), "symlink", str(zip_path), str(destination),
                str(outside), str(link), position,
            ], cwd=work, capture_output=True, text=True, timeout=30)
            if result.returncode != 0:
                failures.append(position)
            else:
                print(result.stdout.strip())
        if failures:
            print("FAIL: preexisting destination symlink escape: " +
                  ", ".join(failures), file=sys.stderr)
            sys.exit(1)
    else:
        print("SKIP: strict parent/root/nested/leaf symlink contracts pending production fix")

print("PASS: Icon and Passcode callers use bounded shared extractor in fresh temporary directories")
