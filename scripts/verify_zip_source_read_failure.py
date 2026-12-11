#!/usr/bin/env python3
"""Verify a failed ZIP input read is not silently encoded as an empty file."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/EagleCore/Archives/EagleZIPArchive.swift"


def main() -> None:
    source = SOURCE.read_text()
    helper = declaration(source, "private func crc32OfFile(at url: URL)")
    assert "let (crc, data) = try crc32OfFile(at: fileURL)" in source
    assert source.index("let (crc, data) = try crc32OfFile(at: fileURL)") < source.index(
        "guard fm.createFile(atPath: destinationURL.path"
    )
    fixture = r'''
import Foundation

extension Data { var zipCRC32: UInt32 { 0x12345678 } }
/* ACTUAL_HELPER */

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let empty = root.appendingPathComponent("empty")
        try Data().write(to: empty)
        let result = try crc32OfFile(at: empty)
        precondition(result.data.isEmpty && result.crc == 0x12345678)
        let missing = root.appendingPathComponent("missing")
        do {
            _ = try crc32OfFile(at: missing)
            preconditionFailure("Missing ZIP input became an empty entry")
        } catch {
            let observed = error as NSError
            precondition(observed.domain == NSCocoaErrorDomain && observed.code == 260)
        }
        print("PASS: legitimate empty ZIP source is retained; failed source read throws")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-zip-read-") as directory:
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
