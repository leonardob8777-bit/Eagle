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
context_marker = "final class EagleGuardianTransactionContext {"
context_start = SOURCE.index(context_marker)
context_cursor = SOURCE.index("{", context_start) + 1
context_depth = 1
while context_depth:
    context_depth += (SOURCE[context_cursor] == "{") - (SOURCE[context_cursor] == "}")
    context_cursor += 1
transaction_context = SOURCE[context_start:context_cursor]
styles = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
def style_declaration(marker: str) -> str:
    start = styles.index(marker)
    cursor = styles.index("{", start) + 1
    depth = 1
    while depth:
        depth += (styles[cursor] == "{") - (styles[cursor] == "}")
        cursor += 1
    return styles[start:cursor]

receipt_methods = "\n".join(style_declaration(marker) for marker in (
    "    private func rememberSceneResult(",
    "    func clearSceneResult(",
    "    func hasConfirmedSceneUndo(",
    "    func consumeSceneResult(",
))
assert "private var sceneResultReceipt: (token: UUID, result: CompleteStyleRunResult)?" in styles
assert "private var sceneUndoReceipt: UUID?" in styles
assert styles.count("rememberSceneResult(for: sceneToken)") >= 3
assert "consumeSceneResult(for: sceneReservation)" in SOURCE
reserve_styles = styles.split("    private func reserveMutations(", 1)[1].split(
    "    private init()", 1
)[0]
assert "EagleGuardianTransactionContext.shared.permitsStyleMutation(sceneToken: sceneToken)" in reserve_styles
assert "sceneToken: sceneToken" in styles.split("    func apply(selection:", 1)[1].split(
    "    func apply(custom selection:", 1
)[0]
style_apply = style_declaration("    func apply(selection:")
assert "sceneUndoReceipt = changed && undoSaved && undoSnapshot.changedLiveConfiguration == true" in style_apply
guardian_restore = style_declaration("    func restoreGuardianCheckpoint(")
assert guardian_restore.index("guard reserveMutations(passcode: false, card: false) != nil") < guardian_restore.index("isWorking = true")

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
assert "guard clearPendingScene() else {" in manager
assert manager.index("try await EagleGuardianStore.shared.protectLiveChange(") < manager.index(
    "guard clearPendingScene() else {"
)
assert manager.index("reserveScene()") < manager.index("isApplying = true")
assert "releaseScene(sceneReservation)" in manager
assert manager.index("consumeLiveChange()") < manager.index("releaseScene(sceneReservation)")
assert "sceneToken: sceneReservation" in manager
assert manager.index("hasConfirmedSceneUndo(for: sceneReservation)") < manager.index("consumeSceneResult(for: sceneReservation)")
assert manager.index("let liveUndoProtected =") < manager.index("if liveUndoProtected {") < manager.index(
    "let liveResults = await EagleLiveConfigurationController.shared.applyForScene("
)
assert "The Style did not save Undo, so Dock and Icons were not changed." in manager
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
let context = EagleGuardianTransactionContext.shared
require(context.permitsStyleMutation(sceneToken: nil), "fresh direct Styles was blocked")
let token = context.reserveScene()!
require(context.reserveScene() == nil &&
        !context.permitsStyleMutation(sceneToken: nil) &&
        context.permitsStyleMutation(sceneToken: token),
        "Scene reservation allowed direct Styles or blocked its own Styles")
context.releaseScene(UUID())
require(!context.permitsStyleMutation(sceneToken: nil),
        "unowned release cleared Scene reservation")
context.releaseScene(token)
require(context.permitsStyleMutation(sceneToken: nil) &&
        !context.permitsStyleMutation(sceneToken: token),
        "Scene reservation remained after release")
let suspendedToken = context.reserveScene()!
let suspendedScene = Task {
    try? await Task.sleep(nanoseconds: 1_000_000)
    return (!context.permitsStyleMutation(sceneToken: nil),
            context.permitsStyleMutation(sceneToken: suspendedToken))
}
let crossflowAccess = await suspendedScene.value
require(crossflowAccess.0 && crossflowAccess.1,
        "direct Styles entered during Scene suspension")
context.releaseScene(suspendedToken)
require(context.permitsStyleMutation(sceneToken: nil),
        "direct Styles did not resume after Scene completion")
let receipt = StyleResultReceiptHarness()
let sceneResult = CompleteStyleRunResult(id: UUID())
receipt.confirm(token)
require(receipt.hasConfirmedSceneUndo(for: token) &&
        !receipt.hasConfirmedSceneUndo(for: UUID()),
        "Scene Undo receipt escaped its token")
receipt.lastResult = sceneResult
receipt.record(token)
receipt.lastResult = nil // StylesView consumed its notification.
require(receipt.consumeSceneResult(for: UUID()) == nil,
        "another Scene consumed this result")
require(receipt.consumeSceneResult(for: token)?.id == sceneResult.id,
        "StylesView consumption erased Scene's own result")
require(!receipt.hasConfirmedSceneUndo(for: token),
        "Scene Undo receipt survived result consumption")
require(receipt.consumeSceneResult(for: token) == nil,
        "Scene result was reused after consumption")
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
print("PASS: Scene records, crossflow reservation across await, private result receipt after UI consumption, mutation and cleanup")
'''

with tempfile.TemporaryDirectory(prefix="eagle-scene-record-") as directory:
    work = Path(directory)
    source = work / "main.swift"
    receipt_harness = (
        "@MainActor struct CompleteStyleRunResult { let id: UUID }\n"
        "@MainActor final class StyleResultReceiptHarness {\n"
        "    var lastResult: CompleteStyleRunResult?\n"
        "    private var sceneResultReceipt: (token: UUID, result: CompleteStyleRunResult)?\n"
        "    private var sceneUndoReceipt: UUID?\n"
        + receipt_methods + "\n"
        "    func record(_ token: UUID) { rememberSceneResult(for: token) }\n"
        "    func confirm(_ token: UUID) { sceneUndoReceipt = token }\n"
        "}\n"
    )
    source.write_text("import Darwin\nimport Foundation\n" + transaction_context + "\n" +
                      receipt_harness + record_file + "\n" +
                      fixture.replace("__PENDING_VISIBILITY__", pending_visibility))
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", str(source),
        "-o", str(executable),
    ], check=True, timeout=120)
    subprocess.run([str(executable), str(work)], check=True, timeout=30)
