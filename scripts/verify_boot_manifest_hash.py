#!/usr/bin/env python3
"""Exercise active preboot hash selection and the legacy fallback locally."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/funcs/getbmhash.swift"
FETCH = ROOT / "EagleSources/funcs/fetchkcache.swift"


def main() -> None:
    source = SOURCE.read_text()
    assert 'getbmhash(in: "/private/preboot")' in source
    assert "guard let hash = getbmhash() else { return nil }" in FETCH.read_text()
    fixture = r'''
import Darwin
import Foundation

struct Logger { func log(_ message: String) { _ = message } }
let globallogger = Logger()

/* ACTUAL_SOURCE */

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fallback = String(repeating: "A", count: 96)
        let active = String(repeating: "B", count: 96)
        let fallbackFolder = root.appendingPathComponent(fallback, isDirectory: true)
        try FileManager.default.createDirectory(at: fallbackFolder, withIntermediateDirectories: false)
        let marker = root.appendingPathComponent("active")
        try Data((active + "\n").utf8).write(to: marker)
        precondition(getbmhash(in: root.path) == active,
                     "The active build lost to the first directory entry")

        try FileManager.default.removeItem(at: marker)
        try Data("INVALID".utf8).write(to: marker)
        precondition(getbmhash(in: root.path) == fallback)

        try FileManager.default.removeItem(at: marker)
        let victim = root.appendingPathComponent("victim")
        try Data(active.utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: victim)
        precondition(getbmhash(in: root.path) == fallback,
                     "The active marker followed a symlink")

        try FileManager.default.removeItem(at: marker)
        precondition(marker.path.withCString { mkfifo($0, 0o600) } == 0)
        precondition(getbmhash(in: root.path) == fallback,
                     "The active FIFO blocked or replaced the fallback")

        try FileManager.default.removeItem(at: marker)
        let descriptor = marker.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        }
        precondition(descriptor >= 0)
        precondition(Darwin.ftruncate(descriptor, 257) == 0)
        Darwin.close(descriptor)
        precondition(getbmhash(in: root.path) == fallback)
        print("PASS: valid active hash wins; invalid, linked, FIFO and oversized markers retain fallback")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-active-hash-") as directory:
        root = Path(directory)
        test = root / "Checks.swift"
        test.write_text(fixture.replace("/* ACTUAL_SOURCE */", source))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(test), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary), str(root)], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
