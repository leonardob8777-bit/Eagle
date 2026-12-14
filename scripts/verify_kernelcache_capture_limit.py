#!/usr/bin/env python3
"""Exercise the automatic capture copy limit through the real file publisher."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "EagleSources/funcs/fetchkcache.swift").read_text()
adapter = (ROOT / "EagleSources/EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift").read_text()
helper = declaration(source, "nonisolated enum EagleKernelCachePublication")
capture = declaration(adapter, "func captureKernelCache(validatePublished:")
assert "EagleKernelCachePublication.copyCapture(from: src, to: dst)" in capture
assert "kernelcache exceeds the 1 GiB capture limit" in capture

fixture = r'''
import Darwin
import Foundation

/* ACTUAL_HELPER */

@main struct Checks {
    static func copy(_ source: URL, to target: URL, limit: Int64) -> EagleKernelCachePublication.CaptureCopyResult {
        let input = Darwin.open(source.path, O_RDONLY | O_CLOEXEC)
        precondition(input >= 0)
        defer { _ = Darwin.close(input) }
        let output = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        precondition(output >= 0)
        defer { _ = Darwin.close(output) }
        return EagleKernelCachePublication.copyCapture(from: input, to: output, maximumBytes: limit)
    }

    static func publish(_ source: URL, to target: URL, limit: Int64,
                        beforePublish: () -> Bool = { true })
        -> EagleKernelCachePublication.CaptureCopyResult {
        let input = Darwin.open(source.path, O_RDONLY | O_CLOEXEC)
        precondition(input >= 0)
        defer { _ = Darwin.close(input) }
        var outcome: EagleKernelCachePublication.CaptureCopyResult = .sourceReadFailed
        let published = EagleKernelCachePublication.publish(
            to: target.path, beforePublish: beforePublish
        ) { destination in
            outcome = EagleKernelCachePublication.copyCapture(
                from: input, to: destination, maximumBytes: limit
            )
            if case .complete(let count) = outcome { return count }
            return nil
        }
        if case .complete = outcome { precondition(published) }
        else { precondition(!published) }
        return outcome
    }

    static func noStaging(_ root: URL) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        precondition(!names.contains { $0.contains(".eagle-staging-") })
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let small = root.appendingPathComponent("small.img4")
        let bytes = Data([0x30, 0x84, 0, 0, 0, 4, 1, 2, 3, 4])
        try bytes.write(to: small)
        precondition(EagleKernelCachePublication.maximumCacheBytes == 1_073_741_824)

        let exact = root.appendingPathComponent("exact")
        precondition(publish(small, to: exact, limit: Int64(bytes.count)) == .complete(bytes.count))
        let exactBytes = try Data(contentsOf: exact)
        precondition(exactBytes == bytes)

        let tooSmall = root.appendingPathComponent("too-small")
        precondition(publish(small, to: tooSmall, limit: Int64(bytes.count - 1)) == .exceededLimit)
        precondition(!FileManager.default.fileExists(atPath: tooSmall.path))
        try noStaging(root)

        let large = root.appendingPathComponent("large.img4")
        try (Data([0x30, 0x84]) + Data(repeating: 7, count: 48 * 1024)).write(to: large)
        let parked = root.appendingPathComponent("parked")
        try bytes.write(to: parked)
        let backup = URL(fileURLWithPath: EagleKernelCachePublication.backupPath(for: parked.path))
        var parkCalls = 0
        precondition(publish(large, to: parked, limit: 16 * 1024, beforePublish: {
            parkCalls += 1
            return EagleKernelCachePublication.parkExisting(at: parked.path)
        }) == .exceededLimit)
        precondition(parkCalls == 0, "Oversize copy displaced the old cache")
        let activeBytes = try Data(contentsOf: parked)
        precondition(activeBytes == bytes)
        precondition(!FileManager.default.fileExists(atPath: backup.path))
        try noStaging(root)

        precondition(publish(small, to: parked, limit: Int64(bytes.count), beforePublish: {
            parkCalls += 1
            return EagleKernelCachePublication.parkExisting(at: parked.path)
        }) == .complete(bytes.count))
        precondition(parkCalls == 1)
        let replacedBytes = try Data(contentsOf: parked)
        let backupBytes = try Data(contentsOf: backup)
        precondition(replacedBytes == bytes && backupBytes == bytes)

        let probe = root.appendingPathComponent("probe")
        let inputProbe = Darwin.open(large.path, O_RDONLY)
        let outputProbe = Darwin.open(probe.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        precondition(inputProbe >= 0 && outputProbe >= 0)
        precondition(EagleKernelCachePublication.copyCapture(
            from: inputProbe, to: outputProbe, maximumBytes: 16 * 1024
        ) == .exceededLimit)
        let consumed = Darwin.lseek(inputProbe, 0, SEEK_CUR)
        _ = Darwin.close(inputProbe)
        _ = Darwin.close(outputProbe)
        precondition(consumed > 0 && consumed < 48 * 1024,
                     "Capture consumed the whole excessive source before rejecting it")
        let probeBytes = try Data(contentsOf: probe)
        precondition(probeBytes.count <= 16 * 1024)

        let zero = root.appendingPathComponent("zero")
        precondition(copy(small, to: zero, limit: 0) == .exceededLimit)
        let zeroBytes = try Data(contentsOf: zero)
        precondition(zeroBytes.isEmpty)

        let readFailure = root.appendingPathComponent("read-failure")
        let output = Darwin.open(readFailure.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        precondition(output >= 0)
        precondition(EagleKernelCachePublication.copyCapture(from: -1, to: output, maximumBytes: 20)
                     == .sourceReadFailed)
        _ = Darwin.close(output)

        let input = Darwin.open(small.path, O_RDONLY)
        precondition(input >= 0)
        precondition(EagleKernelCachePublication.copyCapture(from: input, to: -1, maximumBytes: 20)
                     == .destinationWriteFailed)
        _ = Darwin.close(input)
        print("PASS: automatic capture copy accepts exact size, rejects excess before publish, " +
              "keeps backup and staging clean, and distinguishes read/write failures")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-kcache-copy-cap-") as folder:
    root = Path(folder)
    swift = root / "Check.swift"
    swift.write_text(fixture.replace("/* ACTUAL_HELPER */", helper))
    binary = root / "check"
    subprocess.run(["swiftc", "-swift-version", "5", "-parse-as-library",
                    str(swift), "-o", str(binary)], check=True, timeout=90)
    subprocess.run([str(binary), str(root)], check=True, timeout=30)
