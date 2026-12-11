#!/usr/bin/env python3
"""Exercise bounded launchd status reads using only temporary plist fixtures."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/classes/EagleLaunchdConfigurationState.swift"


def main() -> None:
    swift = r'''
import Darwin
import Foundation

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let labels = ["first", "second"]
        let valid = root.appendingPathComponent("disabled.plist")
        let enabled = try PropertyListSerialization.data(
            fromPropertyList: ["first": false, "second": false], format: .binary, options: 0
        )
        try enabled.write(to: valid)
        let reader = EagleLaunchdConfigurationReader.self
        precondition(reader.read(labels: labels, atPath: valid.path) == .configuredEnabled)
        precondition(reader.read(labels: [], atPath: valid.path) == nil)
        let partial = try PropertyListSerialization.data(
            fromPropertyList: ["first": true, "second": false], format: .binary, options: 0
        )
        try partial.write(to: valid)
        precondition(reader.read(labels: labels, atPath: valid.path) == .partial(disabled: 1, total: 2))
        let disabled = try PropertyListSerialization.data(
            fromPropertyList: ["first": true, "second": true], format: .binary, options: 0
        )
        try disabled.write(to: valid)
        precondition(reader.read(labels: labels, atPath: valid.path) == .configuredDisabled)

        let linked = root.appendingPathComponent("linked.plist")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: valid)
        precondition(reader.read(labels: labels, atPath: linked.path) == nil,
                     "A symlink must not claim a verified launchd state")
        let oversized = root.appendingPathComponent("oversized.plist")
        try Data().write(to: oversized)
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(reader.maximumConfigurationBytes + 1))
        try handle.close()
        precondition(reader.read(labels: labels, atPath: oversized.path) == nil,
                     "An oversized plist must be rejected before loading")
        let empty = root.appendingPathComponent("empty.plist")
        try Data().write(to: empty)
        precondition(reader.read(labels: labels, atPath: empty.path) == nil)
        let malformed = root.appendingPathComponent("malformed.plist")
        try Data("not a plist".utf8).write(to: malformed)
        precondition(reader.read(labels: labels, atPath: malformed.path) == nil)
        let folder = root.appendingPathComponent("folder.plist")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        precondition(reader.read(labels: labels, atPath: folder.path) == nil)
        let fifo = root.appendingPathComponent("fifo.plist")
        precondition(fifo.path.withCString { Darwin.mkfifo($0, 0o600) } == 0)
        precondition(reader.read(labels: labels, atPath: fifo.path) == nil,
                     "A pipe must not block status refresh")
        precondition(reader.fileExistence(atPath: valid.path) == .found)
        precondition(reader.fileExistence(atPath: linked.path) == .unavailable,
                     "A linked backup must not appear as a regular file")
        precondition(reader.fileExistence(atPath: folder.path) == .unavailable)
        precondition(reader.fileExistence(atPath: fifo.path) == .unavailable)
        precondition(reader.fileExistence(atPath: root.appendingPathComponent("missing").path) == .notFound)
        print("PASS: launchd states, bounded plist and regular backup existence")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-launchd-read-") as directory:
        root = Path(directory)
        test = root / "Checks.swift"
        test.write_text(swift)
        binary = root / "verify"
        subprocess.run(
            ["xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
             "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
             str(SOURCE), str(test), "-o", str(binary)],
            cwd=ROOT, check=True, timeout=60,
        )
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=20)


if __name__ == "__main__":
    main()
