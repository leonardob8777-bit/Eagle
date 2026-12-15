#!/usr/bin/env python3
"""Exercise Eagle's real mapped-reader body after source truncation."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
CORE = (ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


identity = declaration(CORE, "nonisolated struct EagleOwnedFileIdentity:")
method = declaration(CORE, "    static func readMapped(descriptor:")
assert "Darwin.mmap(nil, expected, PROT_READ, MAP_PRIVATE, scratch, 0)" in method
assert "Darwin.mmap(nil, expected, PROT_READ, MAP_PRIVATE, descriptor, 0)" not in method
assert "Darwin.unlink" in method and "Task.checkCancellation" in method
assert method.count("FileManager.default.temporaryDirectory") == 1
method = method.replace("FileManager.default.temporaryDirectory", "Fixture.scratchRoot", 1)
assert method.count("            consumed += count") == 1
method = method.replace(
    "            consumed += count",
    "            consumed += count\n            Fixture.truncateAfterChunk.fire()",
    1,
)

fixture = r'''
import Darwin
import Foundation

nonisolated final class TruncateAfterChunk: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptor: Int32 = -1

    func arm(_ descriptor: Int32) {
        lock.lock(); self.descriptor = descriptor; lock.unlock()
    }

    func fire() {
        lock.lock()
        let target = descriptor
        descriptor = -1
        lock.unlock()
        if target >= 0 {
            precondition(Darwin.ftruncate(target, 0) == 0, "injected truncate failed")
        }
    }
}

nonisolated enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let scratchRoot = root.appendingPathComponent("scratch", isDirectory: true)
    static let truncateAfterChunk = TruncateAfterChunk()

    static func require(_ value: Bool, _ message: String) {
        if !value { print("FAIL: " + message); exit(1) }
    }

    static func scratchIsEmpty() -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: scratchRoot.path).isEmpty) == true
    }
}

@main struct Main {
    static func main() throws {
        try FileManager.default.createDirectory(at: Fixture.scratchRoot,
                                                withIntermediateDirectories: true)
        let source = Fixture.root.appendingPathComponent("valid.plist")
        let payload = Data(repeating: 0x5a, count: 12 * 1_024 * 1_024)
        let encoded = try PropertyListEncoder().encode(["blob": payload])
        try encoded.write(to: source, options: .atomic)

        let input = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(input >= 0, "could not open large source")
        let stable = try EagleBoundedDownloadedData.readMapped(
            descriptor: input, maximumBytes: 1_024 * 1_024 * 1_024)
        _ = Darwin.close(input)
        let writer = Darwin.open(source.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(writer >= 0 && Darwin.ftruncate(writer, 0) == 0,
                        "could not truncate source after private copy")
        _ = Darwin.close(writer)
        let restored = try PropertyListDecoder().decode([String: Data].self, from: stable)
        Fixture.require(restored["blob"] == payload,
                        "truncating source changed mapped private bytes")
        Fixture.require(Fixture.scratchIsEmpty(), "private scratch pathname remained")

        try encoded.write(to: source, options: .atomic)
        let interrupted = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        let interrupter = Darwin.open(source.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(interrupted >= 0 && interrupter >= 0,
                        "could not open race fixture")
        Fixture.truncateAfterChunk.arm(interrupter)
        var rejected = false
        do {
            _ = try EagleBoundedDownloadedData.readMapped(
                descriptor: interrupted, maximumBytes: 1_024 * 1_024 * 1_024)
        } catch { rejected = true }
        _ = Darwin.close(interrupted)
        _ = Darwin.close(interrupter)
        Fixture.require(rejected, "truncated source was accepted during copy")
        Fixture.require(Fixture.scratchIsEmpty(), "interrupted scratch pathname remained")

        let small = try PropertyListEncoder().encode(["value": "small"])
        try small.write(to: source, options: .atomic)
        let smallFD = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(smallFD >= 0, "could not open small source")
        let copied = try EagleBoundedDownloadedData.readMapped(
            descriptor: smallFD, maximumBytes: 1_024 * 1_024 * 1_024)
        _ = Darwin.close(smallFD)
        let smallWriter = Darwin.open(source.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        Fixture.require(smallWriter >= 0 && Darwin.ftruncate(smallWriter, 0) == 0,
                        "could not truncate small source")
        _ = Darwin.close(smallWriter)
        Fixture.require(copied == small, "small copied bytes changed after source truncate")

        let sparse = Fixture.root.appendingPathComponent("oversize.plist")
        let sparseFD = Darwin.open(sparse.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        Fixture.require(sparseFD >= 0 && Darwin.ftruncate(sparseFD, 1_024 * 1_024 * 1_024 + 1) == 0,
                        "could not make sparse fixture")
        var oversizedRejected = false
        do {
            _ = try EagleBoundedDownloadedData.readMapped(
                descriptor: sparseFD, maximumBytes: 1_024 * 1_024 * 1_024)
        } catch { oversizedRejected = true }
        _ = Darwin.close(sparseFD)
        Fixture.require(oversizedRejected, "oversized sparse source was accepted")
        Fixture.require(FileManager.default.fileExists(atPath: sparse.path),
                        "oversized original was deleted")
        print("PASS: stable private snapshot survives source truncate; interrupted copy fails; small and sparse bounds")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-stable-recovery-read-") as directory:
    work = Path(directory)
    source = work / "Fixture.swift"
    source.write_text("import Darwin\nimport Foundation\n\n" + identity +
                      "\nnonisolated enum EagleBoundedDownloadedData {\n" + method + "\n}\n" + fixture)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=60)
