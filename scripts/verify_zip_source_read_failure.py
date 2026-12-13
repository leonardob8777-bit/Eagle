#!/usr/bin/env python3
"""Prove incomplete ZIP sources fail without replacing an existing archive."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / app_source_path("EagleCore/Archives/EagleZIPArchive.swift")
FIXTURE = r'''
import Foundation

@main struct Checks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-zip-failed-read-" + UUID().uuidString)
        let source = root.appendingPathComponent("source")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let empty = source.appendingPathComponent("empty")
        try Data().write(to: empty)
        let output = root.appendingPathComponent("output.zip")
        try createZipArchive(fromDirectory: source, to: output, log: { _ in })
        let archive = try ZipArchive(data: Data(contentsOf: output), log: { _ in })
        guard let entry = archive["empty"] else { preconditionFailure("Empty source was omitted") }
        let extracted = try archive.extract(entry)
        precondition(extracted.isEmpty)

        let sentinel = Data("previous archive".utf8)
        try sentinel.write(to: output)
        let outside = root.appendingPathComponent("outside")
        try Data([1, 2, 3]).write(to: outside)
        try fm.createSymbolicLink(at: source.appendingPathComponent("linked"),
                                  withDestinationURL: outside)
        var rejected = false
        do { try createZipArchive(fromDirectory: source, to: output, log: { _ in }) }
        catch ZipError.corruptArchive { rejected = true }
        precondition(rejected)
        let preserved = try Data(contentsOf: output)
        precondition(preserved == sentinel)

        let missingOutput = root.appendingPathComponent("missing.zip")
        rejected = false
        do {
            try createZipArchive(fromDirectory: root.appendingPathComponent("absent"),
                                 to: missingOutput, log: { _ in })
        } catch ZipError.corruptArchive { rejected = true }
        precondition(rejected && !fm.fileExists(atPath: missingOutput.path))
        print("PASS: empty input retained; linked and missing sources rejected without replacing output")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-zip-failed-read-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(FIXTURE)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(CORE), str(source), "-o", str(binary),
    ], cwd=ROOT, check=True, timeout=60)
    subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=20)
