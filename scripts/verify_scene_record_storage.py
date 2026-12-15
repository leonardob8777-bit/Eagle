#!/usr/bin/env python3
"""Exercise Eagle's real bounded Scene record I/O against hostile local files."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()
MARKER = "nonisolated enum EagleSceneRecordFile {"
assert SOURCE.count(MARKER) == 1
start = SOURCE.index(MARKER)
cursor = SOURCE.index("{", start) + 1
depth = 1
while depth:
    depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
    cursor += 1
record_file = SOURCE[start:cursor]

manager = SOURCE.split("final class EagleSceneManager: ObservableObject {", 1)[1].split(
    "\nstruct EagleNotice:", 1
)[0]
assert "Data(contentsOf: fileURL)" not in manager
assert "Data(contentsOf: lastRunURL)" not in manager
assert "Data(contentsOf: pendingSceneURL)" not in manager
assert manager.index("pendingStamp = try EagleSceneRecordFile.write(data, to: pendingSceneURL, expected: pendingStamp)") < manager.index(
    "pendingScene = scene"
)
assert manager.index("guard persistScenes(next) else { return false }") < manager.index(
    "customScenes = next"
)
assert "guard clearPendingScene() else { return }" in manager
assert manager.index("reloadStorage()") < manager.index("func reloadStorage()")
assert "let record = try EagleSceneRecordFile.readRecord(at: fileURL)" in manager
assert "let record = try EagleSceneRecordFile.readRecord(at: lastRunURL)" in manager
assert "let record = try EagleSceneRecordFile.readRecord(at: pendingSceneURL)" in manager
assert manager.index("guard persistScenes(next) else { return false }") < manager.index(
    "if activeSceneID == scene.id"
)
pending_visibility_marker = "    var hasPendingPreparation: Bool {"
pending_start = manager.index(pending_visibility_marker)
pending_cursor = manager.index("{", pending_start) + 1
pending_depth = 1
while pending_depth:
    pending_depth += (manager[pending_cursor] == "{") - (manager[pending_cursor] == "}")
    pending_cursor += 1
pending_visibility = manager[pending_start:pending_cursor]
capsule_import = SOURCE.split("    private func importCapsule(_ result:", 1)[1].split("\n}\n", 1)[0]
assert capsule_import.index("guard scenes.save(scene) else {") < capsule_import.index(
    "was verified and added to Your Scenes"
)

fixture = r'''
import Darwin
import Foundation

func require(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: \(message)"); exit(1) }
}
func rejects(_ body: () throws -> Void) -> Bool {
    do { try body(); return false } catch { return true }
}
struct PendingVisibility {
    var pendingScene: String?
    var pendingBlocked: Bool
__PENDING_VISIBILITY__
}
require(!PendingVisibility(pendingScene: nil, pendingBlocked: false).hasPendingPreparation,
        "absent Pending showed Prepare")
require(PendingVisibility(pendingScene: "ready", pendingBlocked: false).hasPendingPreparation,
        "valid Pending hid Prepare")
require(!PendingVisibility(pendingScene: "stale", pendingBlocked: true).hasPendingPreparation,
        "blocked stale Pending showed Prepare")
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
if CommandLine.arguments.count == 4 && CommandLine.arguments[2] == "replace" {
    try Data("first valid Scene".utf8).write(
        to: URL(fileURLWithPath: CommandLine.arguments[3]), options: .atomic
    )
    exit(0)
}
let fm = FileManager.default
let record = root.appendingPathComponent("Scenes.plist")
let neighbor = root.appendingPathComponent("neighbor")
let first = Data("first valid Scene".utf8)
let second = Data("second valid Scene".utf8)
require(try EagleSceneRecordFile.read(at: record) == nil, "absent record was not absent")
let firstStamp = try EagleSceneRecordFile.write(first, to: record)
require(try EagleSceneRecordFile.read(at: record) == first, "atomic write did not read back")
let secondStamp = try EagleSceneRecordFile.write(second, to: record, expected: firstStamp)
require(try EagleSceneRecordFile.read(at: record) == second, "replacement did not read back")
require(rejects { _ = try EagleSceneRecordFile.write(Data(), to: record, expected: secondStamp) },
        "empty write was accepted")
require(rejects {
    _ = try EagleSceneRecordFile.write(
        Data(count: EagleSceneRecordFile.maximumBytes + 1), to: record, expected: secondStamp
    )
}, "oversized write was accepted")
require(try EagleSceneRecordFile.read(at: record) == second, "rejected write changed prior record")

let legacy = root.appendingPathComponent("LastSceneRun.plist")
let xml = Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>name</key><string>legacy</string></dict></plist>".utf8)
try xml.write(to: legacy, options: .atomic)
let legacyRead = try EagleSceneRecordFile.readRecord(at: legacy)
require(legacyRead?.data == xml, "legacy XML bytes changed")
require(try PropertyListDecoder().decode([String: String].self, from: legacyRead!.data)["name"] == "legacy",
        "valid legacy XML did not decode")
let corrupt = root.appendingPathComponent("Corrupt.plist")
let corruptBytes = Data("not a property list".utf8)
try corruptBytes.write(to: corrupt)
require(rejects {
    let bytes = try EagleSceneRecordFile.readRecord(at: corrupt)!.data
    _ = try PropertyListDecoder().decode([String: String].self, from: bytes)
}, "corrupt launch property list was accepted")
require(try Data(contentsOf: corrupt) == corruptBytes, "corrupt original was removed")
let empty = root.appendingPathComponent("Empty.plist")
try Data().write(to: empty)
require(rejects { _ = try EagleSceneRecordFile.readRecord(at: empty) },
        "empty launch record was accepted")
require(fm.fileExists(atPath: empty.path), "empty original was removed")

let large = root.appendingPathComponent("PendingScene.plist")
let fd = Darwin.open(large.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
require(fd >= 0, "sparse fixture could not open")
require(Darwin.ftruncate(fd, off_t(EagleSceneRecordFile.maximumBytes + 1)) == 0,
        "sparse fixture could not size")
_ = Darwin.close(fd)
require(rejects { _ = try EagleSceneRecordFile.read(at: large) },
        "oversized sparse file was accepted")
require(fm.fileExists(atPath: large.path), "oversized original was removed")
require(rejects { _ = try EagleSceneRecordFile.write(Data([1]), to: large) },
        "oversized original was replaced without review")
var largeInfo = stat()
require(Darwin.lstat(large.path, &largeInfo) == 0 &&
        largeInfo.st_size == EagleSceneRecordFile.maximumBytes + 1,
        "oversized original changed")

try second.write(to: neighbor)
try fm.removeItem(at: record)
try fm.createSymbolicLink(at: record, withDestinationURL: neighbor)
require(rejects { _ = try EagleSceneRecordFile.read(at: record) }, "symlink read was accepted")
require(rejects { _ = try EagleSceneRecordFile.write(first, to: record) }, "symlink replacement was accepted")
require(rejects { try EagleSceneRecordFile.removeIfPresent(at: record, expected: nil) },
        "symlink removal was accepted")
require(try Data(contentsOf: neighbor) == second, "neighbor changed through symlink")
try fm.removeItem(at: record)

require(Darwin.mkfifo(record.path, mode_t(0o600)) == 0, "FIFO fixture failed")
require(rejects { _ = try EagleSceneRecordFile.read(at: record) }, "FIFO read was accepted")
try fm.removeItem(at: record)

try first.write(to: record)
require(rejects {
    _ = try EagleSceneRecordFile.read(at: record, afterOpening: {
        try! second.write(to: record, options: .atomic)
    })
}, "atomic pathname replacement was accepted after opening old inode")
require(try EagleSceneRecordFile.read(at: record) == second,
        "replacement was removed or changed by failed read")
let staleStamp = try EagleSceneRecordFile.readRecord(at: record)!.stamp
let external = Process()
external.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
external.arguments = [root.path, "replace", record.path]
try external.run()
external.waitUntilExit()
require(external.terminationStatus == 0, "external replacement process failed")
require(rejects { _ = try EagleSceneRecordFile.write(second, to: record, expected: staleStamp) },
        "stale writer overwrote cross-process replacement")
require(try EagleSceneRecordFile.read(at: record) == first,
        "stale writer changed externally replaced file")

try first.write(to: record)
require(rejects {
    _ = try EagleSceneRecordFile.read(at: record, afterOpening: {
        let mutable = Darwin.open(record.path, O_WRONLY | O_CLOEXEC)
        require(mutable >= 0, "mutation fixture could not open")
        var byte: UInt8 = 0x7f
        require(Darwin.write(mutable, &byte, 1) == 1, "mutation fixture could not write")
        _ = Darwin.close(mutable)
    })
}, "in-place mutation was accepted after opening inode")
require(fm.fileExists(atPath: record.path), "mutated record was deleted")
let mutatedStamp = try EagleSceneRecordFile.readRecord(at: record)!.stamp
try EagleSceneRecordFile.removeIfPresent(at: record, expected: mutatedStamp)
require(!fm.fileExists(atPath: record.path), "verified removal left record")
try EagleSceneRecordFile.removeIfPresent(at: record, expected: nil)
require(fm.fileExists(atPath: neighbor.path), "neighbor removed during cleanup")
print("PASS: Scene startup legacy/corrupt/empty, Pending visibility, bounded write, sparse, symlink, FIFO, cross-process replacement, mutation, cleanup")
'''

with tempfile.TemporaryDirectory(prefix="eagle-scene-record-") as directory:
    work = Path(directory)
    source = work / "main.swift"
    source.write_text("import Darwin\nimport Foundation\n" + record_file + "\n" +
                      fixture.replace("__PENDING_VISIBILITY__", pending_visibility))
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", str(source),
        "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=30)
