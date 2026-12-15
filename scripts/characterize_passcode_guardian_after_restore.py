#!/usr/bin/env python3
"""Verify Styles Restore -> Guardian/Undo -> Restore generations.

The fixture compiles the real Styles original store and Restore dispatch with
scratch files. It stubs only the system digit writer and direct backup lookup.
It also covers interruption points and ambiguous earlier records.
"""

from pathlib import Path
import subprocess
import sys
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / app_source_path("views/styles/CompleteStylesView.swift")


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    index = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


def main() -> None:
    production_gate = sys.argv[1:] == ["--production-gate"]
    assert not sys.argv[1:] or production_gate
    source = VIEW.read_text()
    guardian_entry = declaration(source, "    func restoreGuardianCheckpoint(")
    guardian_flow = declaration(source, "    private func beginVerifiedGuardianRestore(")
    assert "await EagleGuardianIO.shared.verify(source)" in guardian_entry
    assert "beginVerifiedGuardianRestore(verified.snapshot" in guardian_entry
    restore_flow = declaration(source, "    func restoreOriginals()")
    assert "CompletePasscodeStyleEngine.restoreSnapshot(target.passcodeFiles)" in guardian_flow
    assert "try CompletePasscodeStyleEngine.restoreOriginals()" in restore_flow
    assert "CompleteStyleUndoStore.shared.clear()" in restore_flow
    assert "results.append(.init(component: .passcode, state: .failed" in restore_flow
    assert restore_flow.index("var failed = results.contains") < restore_flow.index("if !failed {")
    original_store = declaration(source, "private final class CompletePasscodeOriginalStore")
    original_store = original_store.replace("private final class", "final class", 1)
    original_store = original_store.replace(
        "    static let shared = CompletePasscodeOriginalStore()\n", "", 1
    )
    original_store = original_store.replace(
        "    private let storage = EagleStyleRecoveryStorage.shared\n", "", 1
    )
    original_store = original_store.replace(
        declaration(original_store, "    private var fileURL:"),
        "    private let fileURL: URL", 1,
    )
    original_store = original_store.replace(
        declaration(original_store, "    private init()"),
        "    init(fileURL: URL) { self.fileURL = fileURL }", 1,
    )
    assert "let url = try fileURL" in original_store
    original_store = original_store.replace("let url = try fileURL", "let url = fileURL")
    original_store = original_store.replace(
        "guard let durableIdentity, let url = try? fileURL else { return false }",
        "guard let durableIdentity else { return false }\n        let url = fileURL"
    )
    assert "EagleStyleRecoveryStorage" not in original_store

    restore = declaration(source, "    static func restoreOriginals() throws -> Bool")
    restore = restore.replace("CompletePasscodeOriginalStore.shared", "Fixture.store", 2)
    restore = restore.replace(
        "EagleStylePasscodeMutationJournal.shared", "Fixture.journal"
    )
    assert "CompletePasscodeOriginalStore.shared" not in restore
    restore_snapshot = declaration(source, "    static func restoreSnapshot(_ files:")
    restore_snapshot = restore_snapshot.replace(
        "EagleStylePasscodeMutationJournal.shared", "Fixture.journal"
    )
    rearm = declaration(source, "    private static func rearmReleasedOriginalsIfNeeded(")
    rearm = rearm.replace(
        "EagleStylePasscodeMutationJournal.shared", "Fixture.journal"
    ).replace("CompletePasscodeOriginalStore.shared", "Fixture.store")
    assert restore_snapshot.index("rearmReleasedOriginalsIfNeeded(currentTargets: currentTargets)") < restore_snapshot.index("journal.markActive()") < restore_snapshot.index("EagleAccessManager.shared.overwriteFile")
    assert restore.index("Fixture.journal.markReleased(entries: releaseEntries)") < restore.index("Fixture.store.clear()")

    swift = r'''
import CryptoKit
import Darwin
import Foundation

enum CompleteStyleEngineError: Error {
    case passcodeOriginalBackupFailed
    case passcodeOriginalCleanupFailed
    case passcodeOriginalMissingAfterChange
    case passcodeSafetyRecordFailed
    case passcodeUnavailable
    case unsafeRecoveryTarget
    case undoPreparationFailed(String)
    case undoWriteFailed(String)
    case passcodeVerificationFailed
}
enum CompleteStyleRecoveryReads {
    static func validatePendingBeforeNewAction() throws {}
    static var latest: CompleteStyleUndoSnapshot?
    static func validateLatestUndo() throws -> CompleteStyleUndoSnapshot? { latest }
}
enum CompleteStyleComponent: String { case passcode }
enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
final class EaglePasscodeThemeManager {
    static let shared = EaglePasscodeThemeManager()
    var backupAvailable = false
    var restoreCalls = 0
    func hasBackup(targetPath: String) -> Bool { backupAvailable }
    func restoreAll(basePath: String) throws {
        restoreCalls += 1
    }
}
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var writes = 0
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes += 1
        do {
            try data.write(to: URL(fileURLWithPath: target))
            return (true, "ok")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
'''
    swift += original_store + "\n"
    swift += r'''
enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let target = root.appendingPathComponent("digit-0.png")
    static var addedVariant: URL?
    static let journal = EagleStylePasscodeMutationJournal(directory: root)
    static let store = CompletePasscodeOriginalStore(
        fileURL: root.appendingPathComponent("OriginalPasscode.plist")
    )
    static func require(_ result: Bool, _ reason: String) {
        if !result { print("FAIL: \(reason)"); exit(1) }
    }
}
enum CompletePasscodeStyleEngine {
    static let maximumPasscodeImageBytes = 8 * 1024 * 1024
    static func basePath() -> String? { Fixture.root.path }
    static func targetPaths(in root: String) -> [String: [String]] {
        var targets = ["0": [Fixture.target.path]]
        if let added = Fixture.addedVariant {
            targets["1"] = [added.path]
        }
        return targets
    }
    static func read(_ path: String, maximumSize: Int) -> Data? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              data.count <= maximumSize else { return nil }
        return data
    }
'''
    swift += rearm + "\n" + restore_snapshot + "\n" + restore + "\n}\n"
    swift += r'''
let factory = Data("prior verified image".utf8)
let theme = Data("guardian theme".utf8)
let original = CompleteStyleFileSnapshot(path: Fixture.target.path, data: factory)
let themed = CompleteStyleFileSnapshot(path: Fixture.target.path, data: theme)
try theme.write(to: Fixture.target)
try Fixture.store.saveIfNeeded([original])
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "first Restore should use the Styles original")
Fixture.require(try Data(contentsOf: Fixture.target) == factory,
                "first Restore should read back the prior image")
Fixture.require(try Fixture.store.load() == nil,
                "successful Restore removes the Styles original record")
guard case .released = try Fixture.journal.load() else {
    fatalError("first Restore did not publish release receipt")
}
// Simulate a process exit after release publication but before original file
// cleanup. A repeated Restore must consume this record without inventing a
// new baseline or using the direct Passcode backup.
try Fixture.store.saveIfNeeded([original])
try Data("direct theme after partial cleanup".utf8).write(to: Fixture.target)
EaglePasscodeThemeManager.shared.backupAvailable = true
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "retry with released receipt, retained originals and direct change failed")
Fixture.require(try Data(contentsOf: Fixture.target) == factory,
                "retry did not restore the verified original after direct change")
Fixture.require(EaglePasscodeThemeManager.shared.restoreCalls == 0,
                "retry fell back to an uncertain direct backup")
Fixture.require(try Fixture.store.load() == nil,
                "retry did not finish original record cleanup")
let added = Fixture.root.appendingPathComponent("digit-1.png")
try factory.write(to: added)
Fixture.addedVariant = added
var changedLayoutStopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreOriginals()
} catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {
    changedLayoutStopped = true
}
Fixture.require(changedLayoutStopped,
                "released receipt accepted a new Passcode target after layout change")
Fixture.addedVariant = nil

// A changed current image cannot be promoted into the original backup.
let writesBeforeMismatch = EagleAccessManager.shared.writes
try Data("unverified current image".utf8).write(to: Fixture.target)
var changedCurrentStopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreSnapshot([themed])
} catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {
    changedCurrentStopped = true
}
Fixture.require(changedCurrentStopped && EagleAccessManager.shared.writes == writesBeforeMismatch,
                "released receipt accepted changed current bytes")
Fixture.require(try Fixture.store.load() == nil,
                "changed current bytes became a new original")
try factory.write(to: Fixture.target)

// A retained backup from an interrupted re-arm must match the release hash.
try Fixture.store.saveIfNeeded([themed])
var mismatchedBackupStopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreSnapshot([themed])
} catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {
    mismatchedBackupStopped = true
}
Fixture.require(mismatchedBackupStopped && EagleAccessManager.shared.writes == writesBeforeMismatch,
                "mismatched retained backup reached the writer")
try Fixture.store.clear()

try Data("corrupt journal".utf8).write(
    to: Fixture.root.appendingPathComponent("PasscodeMutationState.json"))
var corruptJournalStopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreSnapshot([themed])
} catch CompleteStyleEngineError.passcodeSafetyRecordFailed {
    corruptJournalStopped = true
}
Fixture.require(corruptJournalStopped && EagleAccessManager.shared.writes == writesBeforeMismatch,
                "corrupt release journal reached the writer")
try FileManager.default.removeItem(
    at: Fixture.root.appendingPathComponent("PasscodeMutationState.json"))
try Fixture.journal.markActive()
try Fixture.journal.markReleased(originals: [original])

// Simulate an interrupted re-arm: the backup was saved, while the journal
// still says released. Guardian must verify it, then publish active before
// writing the previous theme.
try Fixture.store.saveIfNeeded([original])
Fixture.require(try CompletePasscodeStyleEngine.restoreSnapshot([themed]) == 1,
                "Guardian could not resume an interrupted re-arm")
Fixture.require(try Data(contentsOf: Fixture.target) == theme,
                "Guardian did not restore the previous theme")
Fixture.require(try Fixture.store.load()?.first?.data == factory,
                "Guardian lost the verified original")
guard case .active = try Fixture.journal.load() else {
    fatalError("Guardian writer did not publish active state")
}
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "Restore could not recover the original after Guardian")
Fixture.require(try Data(contentsOf: Fixture.target) == factory,
                "Restore after Guardian did not recover the original")
Fixture.require(try Fixture.store.load() == nil,
                "Restore after Guardian did not clear the original record")

// Undo uses the same production snapshot writer and must re-arm from a clean
// released state without a pre-existing original file.
Fixture.require(try CompletePasscodeStyleEngine.restoreSnapshot([themed]) == 1,
                "Undo could not re-arm a released original")
Fixture.require(try Fixture.store.load()?.first?.data == factory,
                "Undo did not preserve the original")
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "Restore after Undo could not recover the original")
Fixture.require(try Data(contentsOf: Fixture.target) == factory,
                "Restore after Undo left themed bytes")
print("PASS: Guardian and Undo re-arm and restore verified originals")

// Legacy or interrupted records can list valid paths in another order. The
// release receipt is keyed by exact path and digest, not array position.
try FileManager.default.removeItem(
    at: Fixture.root.appendingPathComponent("PasscodeMutationState.json"))
let second = Fixture.root.appendingPathComponent("digit-1.png")
let secondFactory = Data("another original variant".utf8)
try secondFactory.write(to: second)
Fixture.addedVariant = second
let secondOriginal = CompleteStyleFileSnapshot(path: second.path, data: secondFactory)
try Fixture.journal.markActive()
try Fixture.journal.markReleased(originals: [secondOriginal, original])
Fixture.require(try CompletePasscodeStyleEngine.restoreSnapshot([themed]) == 1,
                "reordered release entries prevented Guardian re-arm")
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "reordered receipt prevented original restoration")
Fixture.require(try Data(contentsOf: Fixture.target) == factory &&
                Data(contentsOf: second) == secondFactory,
                "reordered receipt changed a variant")
Fixture.addedVariant = nil

// Historical active state with no original remains ambiguous. A direct
// backup might itself contain a theme, so it must not become a false Restore.
try Fixture.journal.markActive()
try theme.write(to: Fixture.target)
CompleteStyleRecoveryReads.latest = CompleteStyleUndoSnapshot(
    createdAt: Date(),
    previousActiveName: nil,
    previousActivePackID: nil,
    previousVisualPackID: nil,
    passcodeFiles: [CompleteStyleFileSnapshot(path: Fixture.target.path, data: factory)],
    cardFile: nil,
    installedWallpaperPaths: [],
    changedComponents: ["passcode"]
)
EaglePasscodeThemeManager.shared.backupAvailable = true
var stopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreOriginals()
} catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {
    stopped = true
}
Fixture.require(stopped, "historical active state accepted missing original")
Fixture.require(CompleteStyleRecoveryReads.latest != nil,
                "Restore discarded the Guardian Undo checkpoint")
Fixture.require(try Data(contentsOf: Fixture.target) == theme,
                "historical failed Restore changed the themed image")
Fixture.require(EaglePasscodeThemeManager.shared.restoreCalls == 0,
                "Restore used a direct backup with uncertain Styles provenance")
// A later Card-only action replaces LastChange. The persisted journal must
// still stop a false Passcode success even without a Passcode Undo component.
CompleteStyleRecoveryReads.latest = CompleteStyleUndoSnapshot(
    createdAt: Date(),
    previousActiveName: nil,
    previousActivePackID: nil,
    previousVisualPackID: nil,
    passcodeFiles: [],
    cardFile: nil,
    installedWallpaperPaths: [],
    changedComponents: ["card"]
)
stopped = false
do {
    _ = try CompletePasscodeStyleEngine.restoreOriginals()
} catch CompleteStyleEngineError.passcodeOriginalMissingAfterChange {
    stopped = true
}
Fixture.require(stopped, "Card-only action erased the Passcode warning")
Fixture.require(EaglePasscodeThemeManager.shared.restoreCalls == 0,
                "Card-only action allowed a potentially themed direct backup")
print("PASS: Guardian then Card-only change keeps Passcode recovery warning")

try FileManager.default.removeItem(
    at: Fixture.root.appendingPathComponent("PasscodeMutationState.json")
)
CompleteStyleRecoveryReads.latest = nil
EaglePasscodeThemeManager.shared.backupAvailable = false
Fixture.require(try !CompletePasscodeStyleEngine.restoreOriginals(),
                "genuine absence without a receipt or recent change should remain a no-op")
print("PASS: true empty historical state remains a no-op")
'''

    with tempfile.TemporaryDirectory(prefix="eagle-passcode-guardian-after-restore-") as directory:
        work = Path(directory)
        swift_path = work / "main.swift"
        swift_path.write_text(swift)
        executable = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5",
            str(ROOT / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
            str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(ROOT / app_source_path("EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift")),
            str(ROOT / app_source_path("EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift")),
            str(swift_path), "-o", str(executable),
        ], check=True, timeout=120)
        result = subprocess.run(
            [str(executable), str(work), *(["--production-gate"] if production_gate else [])],
            check=False, timeout=60,
        )
        if result.returncode != 0:
            raise RuntimeError(f"Guardian crossflow fixture failed: {result.returncode}")


if __name__ == "__main__":
    main()
