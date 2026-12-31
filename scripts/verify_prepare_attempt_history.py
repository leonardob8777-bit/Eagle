#!/usr/bin/env python3
"""Exercise actual Prepare journal APIs using only an isolated file locator."""

from pathlib import Path
import argparse
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = ROOT / "EagleSources/EagleCore/Access/EaglePrepareAttemptJournal.swift"

FIXTURE = r'''
@MainActor
@main struct HistoryChecks {
    static var root: URL { URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) }
    static var latest: URL { root.appendingPathComponent("last-attempt.json") }
    static var history: URL { root.appendingPathComponent("previous-attempts.json") }
    static let oldID = "00000000-0000-4000-8000-000000000001"

    static func seed() throws -> Data {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let record: [String: Any] = [
            "schemaVersion": 1, "attemptID": oldID,
            "startedAt": "2026-01-01T00:00:00Z", "updatedAt": "2026-01-01T00:00:01Z",
            "bootIdentifier": "fixture-prior-boot", "machine": "fixture-device",
            "systemVersion": "fixture-version", "systemBuild": "fixture-build",
            "appBuild": "150", "route": "fixture-public", "stage": "armed",
            "detail": "Interrupted fixture, not a native diagnosis"
        ]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        try data.write(to: latest)
        return data
    }

    static func start() -> String? {
        EaglePrepareAttemptJournal.beginLatest(
            route: "fixture-public", machine: "fixture-device", systemBuild: "fixture-build"
        )
    }

    static func document(_ url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    static func assertBytes(_ url: URL, _ expected: Data) throws {
        let actual = try Data(contentsOf: url)
        precondition(actual == expected)
    }

    static func assertPreserved(_ expected: Data) throws {
        precondition(start() == nil)
        try assertBytes(latest, expected)
        let text = EaglePrepareAttemptJournal.diagnosticText()
        precondition(text.contains(oldID))
        precondition(text.contains("unavailable; stored history preserved"))
    }

    static func main() throws {
        let mode = CommandLine.arguments[2]
        if mode == "seed-retry" || mode == "baseline-loss" {
            _ = try seed()
            let next = start()!
            precondition(next != oldID)
            EaglePrepareAttemptJournal.finish(next, succeeded: true, detail: "fixture retry completed")
            let text = EaglePrepareAttemptJournal.diagnosticText()
            if mode == "baseline-loss" {
                precondition(!text.contains(oldID))
                precondition(!FileManager.default.fileExists(atPath: history.path))
                print("PASS baseline reproduction: a successful retry erases the prior interrupted checkpoint")
                return
            }
            precondition(text.contains(oldID) && text.contains(next))
            precondition(text.contains("outcome: finished"))
            let records = try document(history)["records"] as! [[String: Any]]
            precondition(records.count == 1 && records[0]["attemptID"] as? String == oldID)
            precondition(records[0]["completedAt"] == nil)
            let before = try Data(contentsOf: latest)
            EaglePrepareAttemptJournal.mark(oldID, stage: .failed, detail: "late fixture callback")
            EaglePrepareAttemptJournal.finish(oldID, succeeded: false)
            try assertBytes(latest, before)
            print("PASS: retry retains the interrupted legacy checkpoint; stale marks cannot replace the current attempt")
        } else if mode == "relaunch" {
            let text = EaglePrepareAttemptJournal.diagnosticText()
            precondition(text.contains(oldID) && text.contains("fixture retry completed"))
            print("PASS: prior interrupted and latest completed records survive a fresh process")
        } else if mode == "bounded" {
            for index in 0..<12 {
                let id = start()!
                EaglePrepareAttemptJournal.finish(id, succeeded: true, detail: "fixture-\(index)")
            }
            let records = try document(history)["records"] as! [[String: Any]]
            precondition(records.count == 8)
            precondition(Set(records.map { $0["attemptID"] as! String }).count == 8)
            let historyBytes = try Data(contentsOf: history)
            precondition(historyBytes.count <= 64 * 1024)
            let before = try Data(contentsOf: history)
            _ = EaglePrepareAttemptJournal.diagnosticText()
            try assertBytes(history, before)
            print("PASS: at most eight previous records/64KiB; report reads do not mutate history")
        } else if mode == "damaged" {
            let original = try seed()
            for damaged in [Data(), Data("not-json".utf8), Data(repeating: 65, count: 64 * 1024 + 1)] {
                try damaged.write(to: history)
                try assertPreserved(original)
                try assertBytes(history, damaged)
            }
            try FileManager.default.removeItem(at: history)
            let target = root.appendingPathComponent("linked-history-target")
            let sentinel = Data("untouched".utf8)
            try sentinel.write(to: target)
            try FileManager.default.createSymbolicLink(at: history, withDestinationURL: target)
            try assertPreserved(original)
            try assertBytes(target, sentinel)
            try FileManager.default.removeItem(at: history)
            try FileManager.default.linkItem(at: target, to: history)
            try assertPreserved(original)
            try assertBytes(target, sentinel)
            try FileManager.default.removeItem(at: history)
            precondition(history.path.withCString { mkfifo($0, 0o600) } == 0)
            try assertPreserved(original)
            print("PASS: empty/corrupt/oversize/linked/FIFO history preserves current evidence without blocking reads")
        } else if mode == "bad-current" {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let bad = Data("invalid-current".utf8)
            try bad.write(to: latest)
            precondition(start() == nil)
            try assertBytes(latest, bad)
            precondition(!FileManager.default.fileExists(atPath: history.path))
            print("PASS: malformed current checkpoint is preserved rather than replaced by a retry")
        } else if mode == "one-shot" {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let first = EaglePrepareAttemptJournal.begin(
                route: "fixture-once", machine: "fixture-device", systemBuild: "fixture-build"
            )
            guard case .started(let id) = first else { preconditionFailure() }
            EaglePrepareAttemptJournal.finish(id, succeeded: true)
            let before = try Data(contentsOf: latest)
            guard case .alreadyRecorded = EaglePrepareAttemptJournal.begin(
                route: "fixture-once", machine: "fixture-device", systemBuild: "fixture-build"
            ) else { preconditionFailure() }
            precondition(EaglePrepareAttemptJournal.hasRecordedAttempt(
                route: "fixture-once", machine: "fixture-device", systemBuild: "fixture-build"
            ))
            try assertBytes(latest, before)
            precondition(!FileManager.default.fileExists(atPath: history.path))
            print("PASS: one-shot begin/read behavior and stored bytes remain unchanged")
        } else { preconditionFailure("Unknown fixture mode") }
    }
}
'''


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--expect-baseline-loss", action="store_true")
    args = parser.parse_args()
    source = args.source.read_text()
    locator = declaration(source, "private static func journalURL(createDirectory: Bool = false)")
    replacement = '''private static func journalURL(createDirectory: Bool = false) -> URL? {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        if createDirectory {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder.appendingPathComponent("last-attempt.json")
    }'''
    with tempfile.TemporaryDirectory(prefix="eagle-prepare-history-") as directory:
        root = Path(directory)
        swift = root / "Checks.swift"
        swift.write_text(source.replace(locator, replacement, 1) + "\n" + FIXTURE)
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(swift), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        if args.expect_baseline_loss:
            modes = [("baseline", "baseline-loss")]
        else:
            modes = [("retry", "seed-retry"), ("retry", "relaunch"),
                     ("bounded", "bounded"), ("damaged", "damaged"),
                     ("bad-current", "bad-current"), ("one-shot", "one-shot")]
        for folder, mode in modes:
            subprocess.run([str(binary), str(root / folder), mode], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
