#!/usr/bin/env python3
"""Exercise production digit matching and backup/restore with temporary files."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")).read_text() + "\n" + (root / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")).read_text()

def block(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]

swift = r'''
import Foundation
import Darwin
import CryptoKit
protocol ObservableObject {}
let rootURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let passcodeBackupDir = rootURL.appendingPathComponent("backups")
let legacyPasscodeBackupDir = rootURL.appendingPathComponent("legacy")
let fixtureJournal = EagleStylePasscodeMutationJournal(
    directory: rootURL.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
)
let defaultsDomain = "eagle-passcode-recovery-\(UUID().uuidString)"
let testDefaults = UserDefaults(suiteName: defaultsDomain)!
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var failPath: String?
    var dropPath: String?
    var partialPath: String?
    var partialWritten = false
    var writes = 0
    func vfsread(path: String, maxSize: Int) -> Data? { nil }
    func vfssize(path: String) -> Int64 { -1 }
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes += 1
        if target == failPath { return (false, "injected write failure") }
        if target == dropPath { return (true, "silent no-op") }
        if target == partialPath && !partialWritten {
            partialWritten = true
            try? Data("partial".utf8).write(to: URL(fileURLWithPath: target))
            return (true, "partial write")
        }
        do { try data.write(to: URL(fileURLWithPath: target)); return (true, "ok") }
        catch { return (false, error.localizedDescription) }
    }
}
'''
swift += block("nonisolated enum EaglePasscodeDigitFilename") + "\n"
manager = block("final class EaglePasscodeThemeManager").replace("@Published ", "")
manager = manager.replace(
    "static let shared = EaglePasscodeThemeManager()",
    "static let shared = EaglePasscodeThemeManager(backupLocations: EaglePasscodeBackupLocations("
    "currentDirectory: passcodeBackupDir, legacyDirectory: legacyPasscodeBackupDir), defaults: testDefaults)",
)
swift += manager
swift += r'''
func mustThrow(_ action: () throws -> Void) {
    do { try action(); fatalError("Expected an error, got false success") } catch {}
}
let fm = FileManager.default
let cache = rootURL.appendingPathComponent("TelephonyUI-15")
try fm.createDirectory(at: cache, withIntermediateDirectories: true)
let manager = EaglePasscodeThemeManager.shared
let native = EagleAccessManager.shared
for digit in 0...9 {
    for path in ["\(digit).png", "theme/\(digit).JPG", "theme\\\(digit).jpeg",
                 "other-2-\(digit)--dark.png", "folder-1-/other-2-\(digit)--dark.png",
                 "key-\(digit)@3x.png", "key_\(digit)_dark.png"] {
        precondition(EaglePasscodeDigitFilename.digit(in: path) == String(digit), path)
    }
    let target = cache.appendingPathComponent("other-2-\(digit)--dark.png")
    try Data("original-\(digit)".utf8).write(to: target)
    try manager.applyImage(data: Data("theme-\(digit)".utf8), to: target.path)
    precondition(try Data(contentsOf: target) == Data("theme-\(digit)".utf8))
}
precondition(EaglePasscodeDigitFilename.digit(in: "folder-2-/preview.png") == nil)
precondition(EaglePasscodeDigitFilename.digit(in: "10.png") == nil)
let verifiedTargets = (0...9).map {
    cache.appendingPathComponent("other-2-\($0)--dark.png").path
}
let beforeInvalidTargets = native.writes
mustThrow {
    try manager.restoreAll(basePath: cache.path,
                           verifiedTargets: [rootURL.appendingPathComponent("outside/0.png").path])
}
precondition(native.writes == beforeInvalidTargets,
             "a foreign bounded target must be rejected before any Restore write")
// A damaged later backup or an unreadable current target must stop the whole
// batch before any otherwise healthy digit is restored.
let preflightTarget = cache.appendingPathComponent("other-2-5--dark.png")
let preflightBackup = passcodeBackupDir.appendingPathComponent(
    preflightTarget.path.replacingOccurrences(of: "/", with: "_")
)
try Data().write(to: preflightBackup)
let beforeCorruptPreflight = native.writes
mustThrow { try manager.restoreAll(basePath: cache.path) }
precondition(native.writes == beforeCorruptPreflight)
for digit in 0...9 {
    precondition(try! Data(contentsOf: cache.appendingPathComponent("other-2-\(digit)--dark.png")) ==
                 Data("theme-\(digit)".utf8))
}
try Data("original-5".utf8).write(to: preflightBackup)
try Data().write(to: preflightTarget)
let beforeUnreadablePreflight = native.writes
mustThrow { try manager.restoreAll(basePath: cache.path) }
precondition(native.writes == beforeUnreadablePreflight)
for digit in 0...9 where digit != 5 {
    precondition(try! Data(contentsOf: cache.appendingPathComponent("other-2-\(digit)--dark.png")) ==
                 Data("theme-\(digit)".utf8))
}
try Data("theme-5".utf8).write(to: preflightTarget)
let unmodified = cache.appendingPathComponent("key-5@2x.png")
try Data("untouched".utf8).write(to: unmodified)
let failing = cache.appendingPathComponent("other-2-5--dark.png")
native.failPath = failing.path
mustThrow { try manager.restoreAll(basePath: cache.path) }
for digit in 0...9 where digit != 5 {
    precondition(try Data(contentsOf: cache.appendingPathComponent("other-2-\(digit)--dark.png")) == Data("original-\(digit)".utf8))
}
precondition(try Data(contentsOf: unmodified) == Data("untouched".utf8))
precondition(manager.hasBackup(targetPath: failing.path))
native.failPath = nil
try manager.restoreAll(basePath: cache.path, verifiedTargets: verifiedTargets)
precondition(try Data(contentsOf: failing) == Data("original-5".utf8))
try Data("still-themed".utf8).write(to: failing)
native.dropPath = failing.path
mustThrow { try manager.restoreAll(basePath: cache.path) }
precondition(manager.hasBackup(targetPath: failing.path))
native.dropPath = nil
try manager.restoreAll(basePath: cache.path)
// A restore that writes only part of a file must roll back the immediately
// previous themed image and keep the original backup for a later retry.
let previousTheme = Data("still-themed-after-restore".utf8)
try previousTheme.write(to: failing)
native.partialPath = failing.path
native.partialWritten = false
mustThrow { try manager.restoreBackup(targetPath: failing.path) }
precondition(try! Data(contentsOf: failing) == previousTheme)
precondition(manager.hasBackup(targetPath: failing.path))
native.partialPath = nil
try manager.restoreBackup(targetPath: failing.path)
// A backup for a digit Eagle modified must not disappear from the restore set
// merely because its current target is missing. Preflight must leave all other
// targets unchanged and retain the backup for later recovery.
let missing = cache.appendingPathComponent("other-2-8--dark-extra.png")
let missingOriginal = Data("extra original".utf8)
try missingOriginal.write(to: missing)
try manager.applyImage(data: Data("extra theme".utf8), to: missing.path)
let missingBackup = passcodeBackupDir.appendingPathComponent(missing.path.replacingOccurrences(of: "/", with: "_"))
try fm.removeItem(at: missing)
try Data("still themed".utf8).write(to: failing)
let beforeMissing = native.writes
mustThrow { try manager.restoreAll(basePath: cache.path) }
precondition(native.writes == beforeMissing)
precondition(try! Data(contentsOf: failing) == Data("still themed".utf8))
precondition(try! Data(contentsOf: missingBackup) == missingOriginal)
try Data("extra theme".utf8).write(to: missing)
try manager.restoreAll(basePath: cache.path)
precondition(try! Data(contentsOf: missing) == missingOriginal)
// A corrupt existing backup must not authorize a destructive apply or a restore.
let badBackup = passcodeBackupDir.appendingPathComponent(failing.path.replacingOccurrences(of: "/", with: "_"))
try Data().write(to: badBackup)
let before = native.writes
mustThrow { try manager.applyImage(data: Data("replacement".utf8), to: failing.path) }
mustThrow { try manager.restoreBackup(targetPath: failing.path) }
precondition(native.writes == before)
try Data(repeating: 1, count: 8 * 1024 * 1024 + 1).write(to: badBackup)
mustThrow { try manager.applyImage(data: Data("replacement".utf8), to: failing.path) }
mustThrow { try manager.restoreBackup(targetPath: failing.path) }
precondition(native.writes == before)
// Neither a symlink nor a directory may stand in for a regular backup.
let unrelated = rootURL.appendingPathComponent("unrelated")
let unrelatedData = Data("not a digit".utf8)
try unrelatedData.write(to: unrelated)
try fm.removeItem(at: badBackup)
try fm.createSymbolicLink(at: badBackup, withDestinationURL: unrelated)
precondition(manager.originalDataIfAvailable(targetPath: failing.path) == nil)
mustThrow { try manager.applyImage(data: Data("replacement".utf8), to: failing.path) }
mustThrow { try manager.restoreBackup(targetPath: failing.path) }
precondition(native.writes == before)
precondition(try! Data(contentsOf: unrelated) == unrelatedData)
try fm.removeItem(at: badBackup)
try fm.createDirectory(at: badBackup, withIntermediateDirectories: false)
precondition(manager.originalDataIfAvailable(targetPath: failing.path) == nil)
mustThrow { try manager.restoreBackup(targetPath: failing.path) }
precondition(native.writes == before)
try fm.removeItem(at: badBackup)
// The new receipt rule must keep later Restore blocked until the original
// backup is repaired; this fixture repairs it before testing legacy paths.
try Data("original-5".utf8).write(to: badBackup)
let empty = rootURL.appendingPathComponent("empty-cache")
try fm.createDirectory(at: empty, withIntermediateDirectories: true)
mustThrow { try manager.restoreAll(basePath: empty.path) }
let legacyTarget = cache.appendingPathComponent("other-2-9--dark-legacy.png")
try Data("legacy themed".utf8).write(to: legacyTarget)
try fm.createDirectory(at: legacyPasscodeBackupDir, withIntermediateDirectories: true)
let legacyBackup = legacyPasscodeBackupDir.appendingPathComponent(
    legacyTarget.path.replacingOccurrences(of: "/", with: "_")
)
let legacyOriginal = Data("legacy original".utf8)
try legacyOriginal.write(to: legacyBackup)
precondition(manager.hasBackup(targetPath: legacyTarget.path))
precondition(manager.originalDataIfAvailable(targetPath: legacyTarget.path) == legacyOriginal)
try manager.restoreBackup(targetPath: legacyTarget.path)
precondition(try! Data(contentsOf: legacyTarget) == legacyOriginal)
precondition(try! Data(contentsOf: legacyBackup) == legacyOriginal)
// A legacy original for this same cache must block a falsely complete Restore
// when its digit file disappears. Backups for other cache layouts are ignored.
let missingLegacyTarget = cache.appendingPathComponent("other-2-8--dark-obsolete.png")
let missingLegacyBackup = legacyPasscodeBackupDir.appendingPathComponent(
    missingLegacyTarget.path.replacingOccurrences(of: "/", with: "_")
)
let missingLegacyOriginal = Data("old legacy eight".utf8)
try missingLegacyOriginal.write(to: missingLegacyBackup)
let unrelatedLegacyBackup = legacyPasscodeBackupDir.appendingPathComponent(
    "_unrelated_cache_other-2-8--dark.png"
)
try Data("other layout".utf8).write(to: unrelatedLegacyBackup)
try Data("still legacy themed".utf8).write(to: legacyTarget)
let beforeLegacyMissing = native.writes
do {
    try manager.restoreAll(basePath: cache.path)
    fatalError("Missing legacy digit target was accepted")
} catch let error as NSError {
    precondition(error.domain == "PasscodeTheme" && error.code == 10)
}
precondition(native.writes == beforeLegacyMissing)
precondition(try! Data(contentsOf: legacyTarget) == Data("still legacy themed".utf8))
precondition(try! Data(contentsOf: missingLegacyBackup) == missingLegacyOriginal)
try Data("legacy theme eight".utf8).write(to: missingLegacyTarget)
try manager.restoreAll(basePath: cache.path)
precondition(try! Data(contentsOf: missingLegacyTarget) == missingLegacyOriginal)
precondition(try! Data(contentsOf: legacyTarget) == legacyOriginal)
print("PASS: all 10 digits, partial rollback, missing/corrupt/unreadable preflight and safe backup reads")
testDefaults.removePersistentDomain(forName: defaultsDomain)
'''
# Swift precondition autoclosures cannot throw.
swift = swift.replace("precondition(try Data(contentsOf:", "precondition(try! Data(contentsOf:")
swift = swift.replace(
    "defaults: testDefaults",
    "defaults: testDefaults, styleJournal: fixtureJournal, styleApplicationSupportDirectory: rootURL",
)
with tempfile.TemporaryDirectory(prefix="eagle-passcode-qa-") as work:
    work = Path(work)
    code = work / "main.swift"
    code.write_text(swift)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeBackupLocations.swift")),
        str(root / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift")),
        str(root / app_source_path("EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift")),
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodeFileAccess.swift")),
        str(code), "-o", str(executable),
    ], check=True)
    subprocess.run([str(executable), str(work)], check=True)
