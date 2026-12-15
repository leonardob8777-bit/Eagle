#!/usr/bin/env python3
"""Characterize the Styles Restore -> Guardian -> Restore recovery gap.

The fixture compiles the real Styles original store and Restore dispatch with
scratch files. It stubs only the system digit writer and direct backup lookup.
It is a characterization, not a production success gate.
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
    guardian_flow = declaration(source, "    func restoreGuardianCheckpoint(")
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
    original_store = original_store.replace("let url = try fileURL", "let url = fileURL", 1)
    assert "EagleStyleRecoveryStorage" not in original_store

    restore = declaration(source, "    static func restoreOriginals() throws -> Bool")
    restore = restore.replace("CompletePasscodeOriginalStore.shared", "Fixture.store", 2)
    restore = restore.replace(
        "EagleStylePasscodeMutationJournal.shared", "Fixture.journal"
    )
    assert "CompletePasscodeOriginalStore.shared" not in restore

    swift = r'''
import Darwin
import Foundation

enum CompleteStyleEngineError: Error {
    case passcodeOriginalBackupFailed
    case passcodeOriginalCleanupFailed
    case passcodeOriginalMissingAfterChange
    case passcodeSafetyRecordFailed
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
    static func restoreSnapshot(_ files: [CompleteStyleFileSnapshot]) throws -> Int {
        try Fixture.journal.markActive()
        for file in files {
            try file.data.write(to: URL(fileURLWithPath: file.path))
            guard try Data(contentsOf: URL(fileURLWithPath: file.path)) == file.data else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        return files.count
    }
'''
    swift += restore + "\n}\n"
    swift += r'''
let factory = Data("prior verified image".utf8)
let theme = Data("guardian theme".utf8)
try theme.write(to: Fixture.target)
try Fixture.store.saveIfNeeded([
    CompleteStyleFileSnapshot(path: Fixture.target.path, data: factory)
])
Fixture.require(try CompletePasscodeStyleEngine.restoreOriginals(),
                "first Restore should use the Styles original")
Fixture.require(try Data(contentsOf: Fixture.target) == factory,
                "first Restore should read back the prior image")
Fixture.require(try Fixture.store.load() == nil,
                "successful Restore removes the Styles original record")
guard case .released = try Fixture.journal.load() else {
    fatalError("first Restore did not publish release receipt")
}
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

// Guardian keeps checkpoints independently of Styles' original record. Its
// restore path calls restoreSnapshot with the checkpoint's passcodeFiles.
_ = try CompletePasscodeStyleEngine.restoreSnapshot([
    CompleteStyleFileSnapshot(path: Fixture.target.path, data: theme)
])
Fixture.require(try Data(contentsOf: Fixture.target) == theme,
                "Guardian restored the prior themed image")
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
Fixture.require(stopped, "Restore should report missing Styles original after Guardian")
Fixture.require(CompleteStyleRecoveryReads.latest != nil,
                "Restore discarded the Guardian Undo checkpoint")
Fixture.require(try Data(contentsOf: Fixture.target) == theme,
                "failed Restore changed the themed image")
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
