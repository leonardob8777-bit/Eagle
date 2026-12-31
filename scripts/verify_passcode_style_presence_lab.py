#!/usr/bin/env python3
"""Exercise new Passcode guards and keep the untraceable legacy history RED."""

from pathlib import Path
import subprocess
import tempfile
import sys

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
mode = sys.argv[1:]
assert not mode or mode in (["--production-gate"], ["--guard-only"])
styles = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
passcode = (ROOT / app_source_path(
    "EagleServices/Passcode/EaglePasscodeThemeManager.swift"
)).read_text()
passcode_view = (ROOT / app_source_path("views/tweaks/passcode/PasscodeView.swift")).read_text()
assert 'en: "Saved digit images restored"' in styles
assert 'en: "Restore completed"' in styles
assert 'en: "Original digits restored"' not in styles
assert 'en: "Originals restored"' not in styles
assert 'en: "Saved card image restored"' in styles
assert 'en: "The card backup could not be saved or verified, so Eagle made no change."' in styles
assert 'en: "The card write could not be verified. The saved card backup is kept."' in styles
assert 'en: "Original card restored"' not in styles
assert 'en: "Restore saved digit images"' in passcode_view
assert "a Styles theme may reappear" in passcode_view
storage = (ROOT / app_source_path(
    "EagleAdapters/Styles/EagleStyleRecoveryStorage.swift"
)).read_text()
assert 'Data("EagleStyleRecoveryStorage/1\\n".utf8)' in storage
assert 'Data("EagleStyleRecoveryStorage/1\\n".utf8)' in (
    ROOT / app_source_path("EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift")
).read_text()
direct_apply = passcode_view[passcode_view.index("    func applyTheme() {"):
                             passcode_view.index("    func restoreTheme() {")]
assert direct_apply.index("preflightFirstBackups(targetPaths: selectedPaths)") < direct_apply.index(
    "passcodeThemeManager.applyImage("
)
assert "expectedCurrent: preflightSnapshots[path]" in direct_apply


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
store = store.replace("let url = try fileURL", "let url = fileURL")
store = store.replace(
    "guard let durableIdentity, let url = try? fileURL else { return false }",
    "guard let durableIdentity else { return false }\n        let url = fileURL"
)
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
        ], str(ROOT / app_source_path("EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift")),
         str(swift), "-o", str(executable)],
        check=True,
    )
    subprocess.run([str(executable), str(work)], check=True)

    direct_fixture = r'''
import Darwin
import Foundation
import CryptoKit
final class ImageDiagnosticTestLogger { func log(_ message: String) {} }
let globallogger = ImageDiagnosticTestLogger()
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
struct EaglePasscodeWriteResult { let ok: Bool; let message: String }
struct EaglePasscodeFileAccess {
    struct FileIdentity: Equatable { let device: UInt64; let inode: UInt64 }
    let read: (String, Int) -> Data?
    let write: (String, Data) -> EaglePasscodeWriteResult
    var fileIdentity: ((String) -> FileIdentity?)? = nil
    var readBound: ((String, Int, Bool, FileIdentity) -> Data?)? = nil
    var writeBound: ((String, Data, Bool, FileIdentity) -> EaglePasscodeWriteResult)? = nil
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
    defaults: defaults,
    styleJournal: EagleStylePasscodeMutationJournal(directory: stylesDir),
    styleApplicationSupportDirectory: root
)
do {
    try direct.applyImage(data: directTheme, to: target.path)
    let captured = direct.originalDataIfAvailable(targetPath: target.path)
    require(try! Data(contentsOf: target) == directTheme, "direct Apply wrote its theme")
    require(captured == factory,
            "direct Apply recorded Styles-themed bytes as its original")
    try direct.restoreBackup(targetPath: target.path)
    require(try! Data(contentsOf: target) == factory,
            "verified original must survive Styles and direct Apply")
    print("PASS: direct Apply preserved a verified pre-Styles original")
} catch {
    let failure = error as NSError
    guard failure.domain == "PasscodeTheme", failure.code == 11,
          try Data(contentsOf: target) == stylesTheme,
          direct.originalDataIfAvailable(targetPath: target.path) != stylesTheme else {
        throw error
    }
    print("PASS: direct Apply refused uncertain Styles provenance before writing")
}
let known = root.appendingPathComponent("other-2-1--dark.png")
let freshCandidate = root.appendingPathComponent("other-2-0--dark.png")
try factory.write(to: freshCandidate)
try factory.write(to: known)
let directLocations = EaglePasscodeBackupLocations(
    currentDirectory: root.appendingPathComponent("DirectOriginals", isDirectory: true),
    legacyDirectory: root.appendingPathComponent("LegacyDirect", isDirectory: true)
)
let knownBackup = directLocations.currentURL(for: known.path)
try fm.createDirectory(at: knownBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
try factory.write(to: knownBackup)
do {
    try direct.preflightFirstBackups(targetPaths: [freshCandidate.path, known.path, target.path])
    fatalError("mixed selection crossed an uncertain Styles original")
} catch {
    let failure = error as NSError
    require(failure.domain == "PasscodeTheme" && failure.code == 11,
            "mixed selection did not refuse uncertain provenance")
}
require(try! Data(contentsOf: known) == factory,
        "mixed preflight wrote the known digit before refusing")
require(!fm.fileExists(atPath: directLocations.currentURL(for: freshCandidate.path).path),
        "mixed preflight published a backup before checking all targets")
try direct.applyImage(data: directTheme, to: known.path)
require(try! Data(contentsOf: known) == directTheme,
        "an existing direct backup was blocked by Styles presence")
print("PASS: mixed selection stops before writes; existing direct backup remains usable")
defaults.removePersistentDomain(forName: defaultsName)

let freshRoot = root.appendingPathComponent("fresh", isDirectory: true)
try fm.createDirectory(at: freshRoot, withIntermediateDirectories: true)
let untouched = freshRoot.appendingPathComponent("other-2-6--dark.png")
try factory.write(to: untouched)
let fresh = EaglePasscodeThemeManager(
    fileAccess: .live,
    backupLocations: EaglePasscodeBackupLocations(
        currentDirectory: freshRoot.appendingPathComponent("DirectOriginals", isDirectory: true),
        legacyDirectory: freshRoot.appendingPathComponent("LegacyDirect", isDirectory: true)
    ),
    defaults: defaults,
    styleJournal: EagleStylePasscodeMutationJournal(
        directory: freshRoot.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
    ),
    styleApplicationSupportDirectory: freshRoot
)
try fresh.applyImage(data: directTheme, to: untouched.path)
require(fresh.originalDataIfAvailable(targetPath: untouched.path) == factory,
        "normal first direct Apply preserves current original bytes")
print("PASS: normal first direct Apply remains available")

let releasedTarget = freshRoot.appendingPathComponent("other-2-8--dark.png")
try factory.write(to: releasedTarget)
let releasedJournal = EagleStylePasscodeMutationJournal(
    directory: freshRoot.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
)
try fm.createDirectory(
    at: freshRoot.appendingPathComponent("EagleCompleteStyles", isDirectory: true),
    withIntermediateDirectories: true
)
try releasedJournal.markActive()
try releasedJournal.markReleased(originals: [
    CompleteStyleFileSnapshot(path: releasedTarget.path, data: factory)
])
try stylesTheme.write(to: releasedTarget)
do {
    try fresh.applyImage(data: directTheme, to: releasedTarget.path)
    fatalError("released receipt accepted a changed digit as original")
} catch {
    let failure = error as NSError
    require(failure.domain == "PasscodeTheme" && failure.code == 11,
            "changed released digit did not report uncertain provenance")
}
require(try! Data(contentsOf: releasedTarget) == stylesTheme,
        "refused direct Apply changed a released digit")
try factory.write(to: releasedTarget)
try fresh.applyImage(data: directTheme, to: releasedTarget.path)
require(fresh.originalDataIfAvailable(targetPath: releasedTarget.path) == factory,
        "verified released state did not permit first direct backup")
print("PASS: released receipt blocks changed bytes and permits verified previous bytes")
let newVariant = freshRoot.appendingPathComponent("other-2-7--dark.png")
try factory.write(to: newVariant)
do {
    try fresh.applyImage(data: directTheme, to: newVariant.path)
    fatalError("released receipt accepted an unrecorded variant")
} catch {
    let failure = error as NSError
    require(failure.domain == "PasscodeTheme" && failure.code == 11,
            "unrecorded released variant did not fail closed")
}
require(try! Data(contentsOf: newVariant) == factory,
        "unrecorded variant was written")
print("PASS: unrecorded variant remains untouched after a released receipt")
try Data("broken".utf8).write(
    to: freshRoot.appendingPathComponent("EagleCompleteStyles/PasscodeMutationState.json")
)
let corruptTarget = freshRoot.appendingPathComponent("other-2-4--dark.png")
try factory.write(to: corruptTarget)
do {
    try fresh.applyImage(data: directTheme, to: corruptTarget.path)
    fatalError("corrupt mutation record allowed a new direct original")
} catch {
    let failure = error as NSError
    require(failure.domain == "PasscodeTheme" && failure.code == 11,
            "corrupt mutation record did not fail closed")
}
require(try! Data(contentsOf: corruptTarget) == factory,
        "corrupt record changed an unbacked digit")
try fresh.applyImage(data: factory, to: untouched.path)
require(try! Data(contentsOf: untouched) == factory,
        "corrupt journal blocked a verified existing direct backup")
print("PASS: corrupt record blocks new backup while existing direct backup remains usable")

if !CommandLine.arguments.contains("--guard-only") {
    // An old Styles action may have lost its original record before this
    // journal existed. The themed current file is then indistinguishable
    // from a first-use system image; keep the historical gate red.
    let legacyRoot = root.appendingPathComponent("legacy-history", isDirectory: true)
    let legacyStyles = legacyRoot.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
    try fm.createDirectory(at: legacyStyles, withIntermediateDirectories: true)
    try Data("EagleStyleRecoveryStorage/1\n".utf8)
        .write(to: legacyStyles.appendingPathComponent("StorageVersion"))
    let legacyTarget = legacyRoot.appendingPathComponent("other-2-9--dark.png")
    try factory.write(to: legacyTarget)
    try encoder.encode([CompleteStyleFileSnapshot(path: legacyTarget.path, data: factory)])
        .write(to: legacyStyles.appendingPathComponent("OriginalPasscode.plist"))
    try stylesTheme.write(to: legacyTarget)
    try fm.removeItem(at: legacyStyles.appendingPathComponent("OriginalPasscode.plist"))
    let legacyDirect = EaglePasscodeThemeManager(
        fileAccess: .live,
        backupLocations: EaglePasscodeBackupLocations(
            currentDirectory: legacyRoot.appendingPathComponent("DirectOriginals", isDirectory: true),
            legacyDirectory: legacyRoot.appendingPathComponent("LegacyDirect", isDirectory: true)
        ),
        defaults: defaults,
        styleJournal: EagleStylePasscodeMutationJournal(directory: legacyStyles),
        styleApplicationSupportDirectory: legacyRoot
    )
    try legacyDirect.applyImage(data: directTheme, to: legacyTarget.path)
    require(legacyDirect.originalDataIfAvailable(targetPath: legacyTarget.path) == stylesTheme,
            "legacy history no longer reproduces the ambiguous capture")
    try legacyDirect.restoreBackup(targetPath: legacyTarget.path)
    require(try! Data(contentsOf: legacyTarget) == stylesTheme,
            "legacy Direct Restore did not return to the ambiguous theme")
    require(try! Data(contentsOf: legacyTarget) != factory,
            "legacy Direct Restore incorrectly claimed the lost pre-Styles image")
    print("PASS: legacy Direct Restore returns to the saved pre-Apply checkpoint")
    print("RED: legacy Styles history without its original record remains ambiguous")
    if CommandLine.arguments.contains("--production-gate") { exit(2) }
}
'''
    direct_swift = swift
    direct_swift.write_text(direct_fixture)
    direct_executable = work / "verify-direct"
    subprocess.run(
        ["xcrun", "swiftc", "-swift-version", "5", *[
            str(ROOT / app_source_path(path)) for path in [
                "EagleCore/Styles/EagleStyleRecoverySnapshot.swift",
                "EagleServices/Passcode/EaglePasscodeImageDiagnostics.swift",
                "EagleCore/Passcode/EaglePasscodeDigitFilename.swift",
                "EagleCore/Passcode/EaglePasscodeBackupLocations.swift",
                "EagleCore/Networking/EagleBoundedDownloadedData.swift",
                "EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift",
                "EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift",
            ]
        ], str(direct_swift), "-o", str(direct_executable)],
        check=True,
    )
    result = subprocess.run([
        str(direct_executable), str(work),
        *mode,
    ], check=False)
    if mode == ["--production-gate"] and result.returncode == 2:
        raise SystemExit(2)
    if result.returncode != 0:
        raise RuntimeError(f"Passcode crossflow fixture failed: {result.returncode}")
