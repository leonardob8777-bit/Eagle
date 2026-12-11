#!/usr/bin/env python3
"""Exercise bounded, no-follow loading of the actual Prepare journal helper."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleCore/Access/EaglePrepareAttemptJournal.swift"


def main() -> None:
    source = SOURCE.read_text()
    helper = declaration(source, "static func readJournalData(at url: URL, maximumBytes: Int)")
    assert "readJournalData(at: url, maximumBytes: maximumRecordBytes)" in source
    assert "data.count <= maximumRecordBytes" in source
    fixture = r'''
import Darwin
import Foundation

nonisolated enum JournalRead {
/* ACTUAL_HELPER */
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let journal = root.appendingPathComponent("last-attempt.json")
        let small = Data(#"{"stage":"armed"}"#.utf8)
        try small.write(to: journal)
        precondition(JournalRead.readJournalData(at: journal, maximumBytes: 64 * 1024) == small)
        precondition(JournalRead.readJournalData(at: journal, maximumBytes: small.count - 1) == nil)
        precondition(JournalRead.readJournalData(at: journal, maximumBytes: 0) == nil)

        let large = root.appendingPathComponent("large")
        try Data(repeating: 65, count: 64 * 1024 + 1).write(to: large)
        precondition(JournalRead.readJournalData(at: large, maximumBytes: 64 * 1024) == nil)
        let exact = root.appendingPathComponent("exact")
        try Data(repeating: 66, count: 64 * 1024).write(to: exact)
        precondition(JournalRead.readJournalData(at: exact, maximumBytes: 64 * 1024)?.count == 64 * 1024)

        let linked = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: journal)
        precondition(JournalRead.readJournalData(at: linked, maximumBytes: 64 * 1024) == nil)
        let hardlinked = root.appendingPathComponent("hardlinked")
        try FileManager.default.linkItem(at: journal, to: hardlinked)
        precondition(JournalRead.readJournalData(at: hardlinked, maximumBytes: 64 * 1024) == nil)
        let fifo = root.appendingPathComponent("fifo")
        precondition(fifo.path.withCString { mkfifo($0, 0o600) } == 0)
        precondition(JournalRead.readJournalData(at: fifo, maximumBytes: 64 * 1024) == nil)
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        precondition(JournalRead.readJournalData(at: folder, maximumBytes: 64 * 1024) == nil)
        print("PASS: Prepare journal reads complete bounded regular files; rejects links, FIFO and folders")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-prepare-journal-") as directory:
        root = Path(directory)
        test = root / "Checks.swift"
        test.write_text(fixture.replace("/* ACTUAL_HELPER */", helper))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(test), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
