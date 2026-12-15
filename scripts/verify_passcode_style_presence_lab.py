#!/usr/bin/env python3
"""Characterize the Styles-to-direct Passcode original handoff without app changes."""

from pathlib import Path
import subprocess
import tempfile
import sys

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
production_gate = "--production-gate" in sys.argv
assert len(sys.argv) == 1 or sys.argv[1:] == ["--production-gate"]
styles = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
passcode = (ROOT / app_source_path(
    "EagleServices/Passcode/EaglePasscodeThemeManager.swift"
)).read_text()
storage = (ROOT / app_source_path(
    "EagleAdapters/Styles/EagleStyleRecoveryStorage.swift"
)).read_text()
assert 'Data("EagleStyleRecoveryStorage/1\\n".utf8)' in storage
assert 'Data("EagleStyleRecoveryStorage/1\\n".utf8)' in (
    ROOT / "scripts/fixtures/EaglePasscodeStyleOriginalPresence.swift"
).read_text()


def block(source: str, marker: str) -> str:
    start = source.index(marker)
    index = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


store = block(styles, "private final class CompletePasscodeOriginalStore")
store = store.replace("private final class", "final class", 1)
store = store.replace("    static let shared = CompletePasscodeOriginalStore()\n", "", 1)
store = store.replace("    private let storage = EagleStyleRecoveryStorage.shared\n", "", 1)
file_url = block(store, "    private var fileURL:")
store = store.replace(file_url, "    private let fileURL: URL", 1)
store = store.replace(
    block(store, "private init()"),
    'init(fileURL: URL) { self.fileURL = fileURL }',
    1,
)
assert "let url = try fileURL" in store
store = store.replace("let url = try fileURL", "let url = fileURL", 1)
assert "EagleStyleRecoveryStorage" not in store
manager = block(passcode, "final class EaglePasscodeThemeManager").replace("@Published ", "")

fixture = r'''
import Darwin
import Foundation
import CryptoKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
setbuf(stdout, nil)
let eagle = root.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
let lara = root.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
let marker = Data("EagleStyleRecoveryStorage/1\n".utf8)
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
enum CompleteStyleEngineError: Error { case passcodeOriginalBackupFailed }
enum LabCleanupError: Error { case beforeRemoval, afterRemoval }
enum CompleteStyleRecoveryReads {
    static func validatePendingBeforeNewAction() throws {}
    static func validateLatestUndo() throws -> Bool? { nil }
}
func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { print("FAIL: \(message)"); exit(1) }
}
'''
fixture += store + "\n"
fixture += r'''
let fm = FileManager.default
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .absent,
        "empty application support permits first use")
try fm.createDirectory(at: lara, withIntermediateDirectories: true)
let laraOriginal = lara.appendingPathComponent("OriginalPasscode.plist")
try Data("legacy Styles record".utf8).write(to: laraOriginal)
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .present,
        "legacy Styles record is visible before migration")

try fm.createDirectory(at: eagle, withIntermediateDirectories: true)
try marker.write(to: eagle.appendingPathComponent("StorageVersion"))
let eagleOriginal = eagle.appendingPathComponent("OriginalPasscode.plist")
try Data("Eagle Styles record".utf8).write(to: eagleOriginal)
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .present,
        "Eagle Styles record is visible")
try fm.removeItem(at: eagleOriginal)
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .absent,
        "Eagle authority eclipses Lara after a successful clear")

try Data("persisted after Restore".utf8).write(to: eagleOriginal)
let store = CompletePasscodeOriginalStore(fileURL: eagleOriginal)
try store.clear()
require(!fm.fileExists(atPath: eagleOriginal.path), "normal Styles clear removes record")
print("PASS: normal Styles clear removes record")

try Data("persisted after Restore".utf8).write(to: eagleOriginal)
var reportedBeforeRemoval = false
do {
    try store.clear(removing: { _, _ in throw LabCleanupError.beforeRemoval })
} catch LabCleanupError.beforeRemoval {
    reportedBeforeRemoval = true
}
require(reportedBeforeRemoval, "Styles clear must report a failed removal")
require(fm.fileExists(atPath: eagleOriginal.path),
        "failed removal must leave the Styles original record intact")
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .present,
        "presence guard sees the remaining Styles record")
print("PASS: failed Styles clear reports an error and retains the record")

try store.clear()
try Data("persisted after Restore".utf8).write(to: eagleOriginal)
var reportedAfterRemoval = false
do {
    try store.clear(removing: { directory, name in
        let status = name.withCString { Darwin.unlinkat(directory, $0, 0) }
        require(status == 0, "injected removal must remove the record")
        throw LabCleanupError.afterRemoval
    })
} catch LabCleanupError.afterRemoval {
    reportedAfterRemoval = true
}
require(reportedAfterRemoval, "Styles clear must report an uncertain post-removal state")
require(!fm.fileExists(atPath: eagleOriginal.path),
        "the record may be gone even though cleanup reported an error")
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .absent,
        "absence after an uncertain cleanup does not prove a factory baseline")
print("PASS: post-removal failure is reported even when the record is absent")

try Data("damaged".utf8).write(to: eagle.appendingPathComponent("StorageVersion"))
require(EaglePasscodeStyleOriginalPresence.scan(applicationSupportDirectory: root) == .uncertain,
        "invalid Eagle marker is not treated as absent")
print("PASS: migrated Lara record, Eagle authority and damaged marker")
'''

with tempfile.TemporaryDirectory(prefix="eagle-passcode-style-presence-") as directory:
    work = Path(directory)
    swift = work / "main.swift"
    swift.write_text(fixture)
    executable = work / "verify"
    sources = [
        "EagleCore/Networking/EagleBoundedDownloadedData.swift",
        "EagleCore/Styles/EagleStyleRecoverySnapshot.swift",
        "EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift",
    ]
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", *[
            str(ROOT / app_source_path(path)) for path in sources
        ], str(ROOT / "scripts/fixtures/EaglePasscodeStyleOriginalPresence.swift"),
         str(swift), "-o", str(executable)],
        check=True,
    )
    subprocess.run([str(executable), str(work)], check=True)

    direct_fixture = r'''
import Darwin
import Foundation
import CryptoKit
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
struct EaglePasscodeWriteResult { let ok: Bool; let message: String }
struct EaglePasscodeFileAccess {
    let read: (String, Int) -> Data?
    let write: (String, Data) -> EaglePasscodeWriteResult
    static let live = EaglePasscodeFileAccess(
        read: { path, limit in
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  data.count <= limit else { return nil }
            return data
        },
        write: { path, data in
            do {
                try data.write(to: URL(fileURLWithPath: path))
                return .init(ok: true, message: "written")
            } catch { return .init(ok: false, message: error.localizedDescription) }
        }
    )
}
func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { print("FAIL: \(message)"); exit(1) }
}
'''
    direct_fixture += manager + "\n"
    direct_fixture += r'''
let fm = FileManager.default
let productionGate = CommandLine.arguments.contains("--production-gate")
let stylesDir = root.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
try fm.createDirectory(at: stylesDir, withIntermediateDirectories: true)
try Data("EagleStyleRecoveryStorage/1\n".utf8)
    .write(to: stylesDir.appendingPathComponent("StorageVersion"))
let target = root.appendingPathComponent("other-2-5--dark.png")
let factory = Data("factory-like original".utf8)
let stylesTheme = Data("Styles theme".utf8)
let directTheme = Data("direct theme".utf8)
try factory.write(to: target)
let encoder = PropertyListEncoder()
encoder.outputFormat = .binary
try encoder.encode([CompleteStyleFileSnapshot(path: target.path, data: factory)])
    .write(to: stylesDir.appendingPathComponent("OriginalPasscode.plist"))
try stylesTheme.write(to: target) // State after Styles saved the original, then changed digit.
let defaultsName = "eagle-passcode-crossflow-lab-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: defaultsName)!
let direct = EaglePasscodeThemeManager(
    fileAccess: .live,
    backupLocations: EaglePasscodeBackupLocations(
        currentDirectory: root.appendingPathComponent("DirectOriginals", isDirectory: true),
        legacyDirectory: root.appendingPathComponent("LegacyDirect", isDirectory: true)
    ),
    defaults: defaults
)
do {
    try direct.applyImage(data: directTheme, to: target.path)
    let captured = direct.originalDataIfAvailable(targetPath: target.path)
    require(try! Data(contentsOf: target) == directTheme, "direct Apply wrote its theme")
    if productionGate {
        guard captured == factory else {
            print("RED: direct Apply recorded Styles-themed bytes as its original")
            exit(2)
        }
        try direct.restoreBackup(targetPath: target.path)
        require(try! Data(contentsOf: target) == factory,
                "verified original must survive Styles and direct Apply")
        print("PASS: direct Apply preserved a verified pre-Styles original")
    } else {
        require(captured == stylesTheme,
                "lab reproduction: direct Apply captures the Styles theme")
        try direct.restoreBackup(targetPath: target.path)
        require(try! Data(contentsOf: target) == stylesTheme,
                "lab reproduction: direct Restore returns to Styles theme")
        print("PASS: Styles then direct Apply captures themed bytes; direct Restore returns those bytes")
    }
} catch {
    let failure = error as NSError
    guard productionGate, failure.domain == "PasscodeTheme", failure.code == 11,
          try Data(contentsOf: target) == stylesTheme,
          direct.originalDataIfAvailable(targetPath: target.path) != stylesTheme else {
        throw error
    }
    print("PASS: direct Apply refused uncertain Styles provenance before writing")
}
defaults.removePersistentDomain(forName: defaultsName)

let untouched = root.appendingPathComponent("other-2-6--dark.png")
try factory.write(to: untouched)
try direct.applyImage(data: directTheme, to: untouched.path)
require(direct.originalDataIfAvailable(targetPath: untouched.path) == factory,
        "normal first direct Apply preserves current original bytes")
print("PASS: normal first direct Apply remains available")
'''
    direct_swift = swift
    direct_swift.write_text(direct_fixture)
    direct_executable = work / "verify-direct"
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", *[
            str(ROOT / app_source_path(path)) for path in [
                "EagleCore/Styles/EagleStyleRecoverySnapshot.swift",
                "EagleCore/Passcode/EaglePasscodeDigitFilename.swift",
                "EagleCore/Passcode/EaglePasscodeBackupLocations.swift",
            ]
        ], str(direct_swift), "-o", str(direct_executable)],
        check=True,
    )
    result = subprocess.run([
        str(direct_executable), str(work),
        *(["--production-gate"] if production_gate else []),
    ], check=False)
    if production_gate and result.returncode == 2:
        raise SystemExit(2)
    if result.returncode != 0:
        raise RuntimeError(f"Passcode crossflow fixture failed: {result.returncode}")
