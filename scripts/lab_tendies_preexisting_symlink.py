#!/usr/bin/env python3
"""Check a preexisting symlink under the exact Tendies extractor body.

Only disposable host directories are touched. The earlier source was RED for
root/nested links; this fixture verifies the candidate without device claims.
"""
from pathlib import Path
import hashlib
import io
import subprocess
import tempfile
import zipfile

from eagle_project_paths import app_source_path


repo = Path(__file__).resolve().parents[1]
package_path = repo / app_source_path("EagleCore/Wallpapers/EagleTendiesPackage.swift")
zip_path = repo / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
source = package_path.read_text()
marker = "    private static func extract(_ archive: ZipArchive, to root: URL, log: (String) -> Void) throws {"
assert source.count(marker) == 1
start = source.index(marker)
opening = source.index("{", start)
depth = 1
end = opening + 1
while depth:
    depth += (source[end] == "{") - (source[end] == "}")
    end += 1
body = source[start:end].replace("private static func extract", "static func extract", 1)
digest = hashlib.sha256(source[start:end].encode()).hexdigest()
helper_marker = "    private static func openContainedDirectory(root: Int32, components: [Substring]) throws -> Int32 {"
assert source.count(helper_marker) == 1
helper_start = source.index(helper_marker)
helper_open = source.index("{", helper_start)
depth = 1
helper_end = helper_open + 1
while depth:
    depth += (source[helper_end] == "{") - (source[helper_end] == "}")
    helper_end += 1
body += "\n" + source[helper_start:helper_end]

runner = r'''
import Foundation

nonisolated enum TendiesExtractProbe {
METHOD
}

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let archive = try ZipArchive(
            data: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
            log: { _ in }
        )
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let outside = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
        let mode = CommandLine.arguments[4]
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        if mode == "root" {
            try fm.createSymbolicLink(at: root, withDestinationURL: outside)
        } else {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            if mode == "nested" {
                try fm.createSymbolicLink(at: root.appendingPathComponent("links"),
                                          withDestinationURL: outside)
            } else {
                let links = root.appendingPathComponent("links")
                try fm.createDirectory(at: links, withIntermediateDirectories: false)
                try Data("original".utf8).write(to: outside.appendingPathComponent("0.png"))
                try fm.createSymbolicLink(at: links.appendingPathComponent("0.png"),
                                          withDestinationURL: outside.appendingPathComponent("0.png"))
            }
        }
        let selected = mode == "root" ? "0.png" : "links/0.png"
        precondition(archive.entries.count == 1 && archive.entries[0].path == selected)
        var failed = false
        do { try TendiesExtractProbe.extract(archive, to: root, log: { _ in }) }
        catch { failed = true }
        let outsideFile = outside.appendingPathComponent("0.png")
        if mode == "leaf" {
            precondition(!failed)
            let outsideBytes = try Data(contentsOf: outsideFile)
            precondition(outsideBytes == Data("original".utf8))
            let insideFile = root.appendingPathComponent("links/0.png")
            let insideBytes = try Data(contentsOf: insideFile)
            precondition(insideBytes == Data("outside-write".utf8))
            precondition((try? fm.destinationOfSymbolicLink(atPath: insideFile.path)) == nil)
        } else {
            precondition(failed, "Root or nested symlink was accepted")
            precondition(!fm.fileExists(atPath: outsideFile.path), "Extraction wrote outside root")
        }
        print("PASS: \(mode) symlink did not write outside source-extracted Tendies root")
    }
}
'''.replace("METHOD", body)

with tempfile.TemporaryDirectory(prefix="eagle-tendies-symlink-") as directory:
    work = Path(directory)
    fixture = work / "Checks.swift"
    fixture.write_text(runner)
    binary = work / "check"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
        str(zip_path), str(fixture), "-lz", "-o", str(binary),
    ], check=True, timeout=90)
    for mode, entry in (("root", "0.png"), ("nested", "links/0.png"),
                        ("leaf", "links/0.png")):
        case = work / mode
        case.mkdir()
        archive = case / "case.zip"
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_STORED) as output:
            output.writestr(entry, b"outside-write")
        archive.write_bytes(buffer.getvalue())
        result = subprocess.run([
            str(binary), str(archive), str(case / "destination"),
            str(case / "outside"), mode,
        ], check=True, capture_output=True, text=True, timeout=25)
        print(result.stdout.strip())
print(f"PASS: characterized exact Tendies extractor body sha256={digest[:16]}; no app or device operation")
