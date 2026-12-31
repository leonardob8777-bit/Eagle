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
final class ImageDiagnosticTestLogger { func log(_ message: String) {} }
let globallogger = ImageDiagnosticTestLogger()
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

// A new v2 receipt binds the original to its inode. Only this verified
// recovery can admit a zero-byte digit into Restore's bounded target set.
func identity(_ path: String) -> EaglePasscodeFileAccess.FileIdentity? {
    var info = stat()
    guard Darwin.lstat(path, &info) == 0,
          info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
    return .init(device: UInt64(truncatingIfNeeded: info.st_dev),
                 inode: UInt64(truncatingIfNeeded: info.st_ino))
}
func readFixture(_ path: String, _ limit: Int, _ allowEmpty: Bool,
                 _ expected: EaglePasscodeFileAccess.FileIdentity?) -> Data? {
    guard let actual = identity(path), expected == nil || actual == expected,
          let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          data.count <= limit, allowEmpty || !data.isEmpty,
          identity(path) == actual else { return nil }
    return data
}
func writeFixture(_ path: String, _ data: Data, _ allowEmpty: Bool,
                  _ expected: EaglePasscodeFileAccess.FileIdentity?) -> EaglePasscodeWriteResult {
    let fd = Darwin.open(path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return .init(ok: false, message: "open") }
    defer { _ = Darwin.close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
          (allowEmpty || info.st_size > 0),
          expected == nil || identity(path) == expected else {
        return .init(ok: false, message: "identity")
    }
    let written = data.withUnsafeBytes { raw -> Int in
        guard let base = raw.baseAddress else { return 0 }
        return Darwin.pwrite(fd, base, raw.count, 0)
    }
    guard written == data.count, ftruncate(fd, off_t(data.count)) == 0,
          fsync(fd) == 0 else { return .init(ok: false, message: "write") }
    return .init(ok: true, message: "ok")
}
var v2Files = EaglePasscodeFileAccess(
    read: { readFixture($0, $1, false, nil) },
    write: { writeFixture($0, $1, false, nil) }
)
v2Files.fileIdentity = { identity($0) }
v2Files.readBound = { readFixture($0, $1, $2, $3) }
v2Files.writeBound = { writeFixture($0, $1, $2, $3) }
let v2Backups = rootURL.appendingPathComponent("v2backups")
let v2Locations = EaglePasscodeBackupLocations(
    currentDirectory: v2Backups, legacyDirectory: legacyPasscodeBackupDir
)
let v2Manager = EaglePasscodeThemeManager(
    fileAccess: v2Files,
    backupLocations: v2Locations,
    defaults: testDefaults
)
let darkFiles = EaglePasscodeFileAccess(
    read: { readFixture($0, $1, false, nil) },
    write: { writeFixture($0, $1, false, nil) }
)
let darkManager = EaglePasscodeThemeManager(
    fileAccess: darkFiles,
    backupLocations: v2Locations,
    defaults: testDefaults
)
let v2Cache = rootURL.appendingPathComponent("TelephonyUI-16")
try fm.createDirectory(at: v2Cache, withIntermediateDirectories: true)
let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 42])
for digit in 0...9 {
    try png.write(to: v2Cache.appendingPathComponent("other-2-\(digit)--dark.png"))
}
let damaged = v2Cache.appendingPathComponent("other-2-0--dark.png")
try v2Manager.applyImage(data: png + Data([99]), to: damaged.path)
let fd = Darwin.open(damaged.path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
precondition(fd >= 0 && ftruncate(fd, 0) == 0 && fsync(fd) == 0)
_ = Darwin.close(fd)
precondition(!EaglePasscodeTargets.isCompleteCandidate(at: v2Cache.path))
precondition(EaglePasscodeTargets.discoverBounded(at: v2Cache.path) == nil)
precondition(v2Manager.canRecoverEmptyTarget(damaged.path))
let damagedIdentity = identity(damaged.path)!
precondition(EaglePasscodeThemeManager.canRecoverEmptyTargetForProbe(
    damaged.path, device: damagedIdentity.device, inode: damagedIdentity.inode,
    backupLocations: v2Locations
))
precondition(!EaglePasscodeThemeManager.canRecoverEmptyTargetForProbe(
    damaged.path, device: damagedIdentity.device, inode: damagedIdentity.inode &+ 1,
    backupLocations: v2Locations
))
precondition(EaglePasscodeThemeManager.receiptTargetPathForProbe(
    "/private/var/mobile/Library/Caches/TelephonyUI-16/0.png"
) == "/var/mobile/Library/Caches/TelephonyUI-16/0.png")
mustThrow { try darkManager.restoreBackup(targetPath: damaged.path) }
let recoveryTargets = EaglePasscodeTargets.discoverBounded(
    at: v2Cache.path, recoverableEmpty: { v2Manager.canRecoverEmptyTarget($0) }
)
precondition(recoveryTargets?.count == 10)
try v2Manager.restoreAll(
    basePath: v2Cache.path, verifiedTargets: recoveryTargets!.values.flatMap { $0 }.sorted()
)
precondition(try! Data(contentsOf: damaged) == png)
precondition(EaglePasscodeTargets.isCompleteCandidate(at: v2Cache.path))
let switched = v2Cache.appendingPathComponent("other-2-4--dark.png")
try v2Manager.applyImage(data: png + Data([96]), to: switched.path)
try darkManager.applyImage(data: png + Data([97]), to: switched.path)
precondition(try! Data(contentsOf: switched) == png + Data([97]))
try darkManager.restoreBackup(targetPath: switched.path)
precondition(try! Data(contentsOf: switched) == png)

let firstBatchDigit = v2Cache.appendingPathComponent("other-2-2--dark.png")
let secondBatchDigit = v2Cache.appendingPathComponent("other-2-3--dark.png")
let batchSnapshots = try v2Manager.preflightFirstBackups(
    targetPaths: [firstBatchDigit.path, secondBatchDigit.path]
)
let externalChange = png + Data([55])
let secondIdentity = identity(secondBatchDigit.path)!
precondition(writeFixture(secondBatchDigit.path, externalChange, false, secondIdentity).ok)
try v2Manager.applyImage(data: png + Data([56]), to: firstBatchDigit.path,
                         expectedCurrent: batchSnapshots[firstBatchDigit.path])
mustThrow {
    try v2Manager.applyImage(data: png + Data([57]), to: secondBatchDigit.path,
                             expectedCurrent: batchSnapshots[secondBatchDigit.path])
}
precondition(try! Data(contentsOf: secondBatchDigit) == externalChange)
// The saved factory original differs from an already applied style by design.
try v2Manager.applyImage(data: png + Data([58]), to: firstBatchDigit.path)
precondition(try! Data(contentsOf: firstBatchDigit) == png + Data([58]))

let replaced = v2Cache.appendingPathComponent("other-2-1--dark.png")
try v2Manager.applyImage(data: png + Data([98]), to: replaced.path)
let parked = v2Cache.appendingPathComponent("parked-original")
try fm.moveItem(at: replaced, to: parked)
try Data().write(to: replaced)
precondition(identity(replaced.path) != identity(parked.path))
precondition(!v2Manager.canRecoverEmptyTarget(replaced.path))
let beforeReplaced = try Data(contentsOf: replaced)
mustThrow { try v2Manager.restoreBackup(targetPath: replaced.path) }
precondition(try! Data(contentsOf: replaced) == beforeReplaced)

// No nonempty PNG sample remains. Every one of the ten original receipts and
// the exact existing inode must pass before a recovery-only probe is admitted.
let allZeroCache = rootURL.appendingPathComponent("TelephonyUI-20")
try fm.createDirectory(at: allZeroCache, withIntermediateDirectories: true)
let allZeroPaths = (0...9).map {
    allZeroCache.appendingPathComponent("other-2-\($0)--dark.png")
}
for target in allZeroPaths {
    try png.write(to: target)
    try v2Manager.applyImage(data: png + Data([88]), to: target.path)
    let descriptor = Darwin.open(target.path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
    precondition(descriptor >= 0 && ftruncate(descriptor, 0) == 0 && fsync(descriptor) == 0)
    _ = Darwin.close(descriptor)
}
func fixtureSize(_ path: String) -> Int64? {
    var info = stat()
    guard Darwin.lstat(path, &info) == 0,
          info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
    return info.st_size
}
func fixtureCanWriteEmpty(_ path: String,
                          _ expected: EaglePasscodeFileAccess.FileIdentity) -> Bool {
    let descriptor = Darwin.open(path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { return false }
    defer { _ = Darwin.close(descriptor) }
    var info = stat()
    return fstat(descriptor, &info) == 0 &&
        info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
        info.st_size == 0 && identity(path) == expected
}
func allZeroAdmitted(_ targets: [String: [String]]) -> Bool {
    EaglePasscodeRecoveryAdmission.allEmptyTargetsVerified(
        targets, fileSize: fixtureSize, identity: identity,
        hasOriginal: { v2Manager.canRecoverEmptyTarget($0, identity: $1) },
        canWrite: fixtureCanWriteEmpty
    )
}
precondition(!EaglePasscodeTargets.isCompleteCandidate(at: allZeroCache.path))
precondition(EaglePasscodeTargets.discoverBounded(at: allZeroCache.path) == nil)
let allZeroTargets = EaglePasscodeTargets.discoverBounded(
    at: allZeroCache.path, recoverableEmpty: { v2Manager.canRecoverEmptyTarget($0) }
)
precondition(allZeroTargets?.count == 10 && allZeroAdmitted(allZeroTargets!))
let savedAllZeroTargets = allZeroTargets!.values.flatMap { $0 }.sorted()
func fixtureReceiptURL(_ path: String) -> URL {
    let name = v2Locations.currentURL(for: path).lastPathComponent
    let slot = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
    return v2Backups.deletingLastPathComponent()
        .appendingPathComponent("OriginalReceipts").appendingPathComponent(slot)
        .appendingPathExtension("json")
}
let lastAllZero = allZeroPaths[9]
let lastReceipt = fixtureReceiptURL(lastAllZero.path)
let parkedReceipt = rootURL.appendingPathComponent("parked-receipt")
try fm.moveItem(at: lastReceipt, to: parkedReceipt)
precondition(!allZeroAdmitted(allZeroTargets!))
precondition(EaglePasscodeTargets.discoverBounded(
    at: allZeroCache.path, recoverableEmpty: { v2Manager.canRecoverEmptyTarget($0) }
) == nil)
mustThrow { try v2Manager.restoreAll(
    basePath: allZeroCache.path, verifiedTargets: savedAllZeroTargets
) }
precondition(allZeroPaths.allSatisfy { fixtureSize($0.path) == 0 })
try fm.moveItem(at: parkedReceipt, to: lastReceipt)

let parkedDigit = rootURL.appendingPathComponent("parked-digit-inode")
try fm.moveItem(at: lastAllZero, to: parkedDigit)
try Data().write(to: lastAllZero)
precondition(identity(lastAllZero.path) != identity(parkedDigit.path))
precondition(!allZeroAdmitted(allZeroTargets!))
precondition(EaglePasscodeTargets.discoverBounded(
    at: allZeroCache.path, recoverableEmpty: { v2Manager.canRecoverEmptyTarget($0) }
) == nil)
mustThrow { try v2Manager.restoreAll(
    basePath: allZeroCache.path, verifiedTargets: savedAllZeroTargets
) }
precondition(allZeroPaths.allSatisfy { fixtureSize($0.path) == 0 })
try fm.removeItem(at: lastAllZero)
try fm.moveItem(at: parkedDigit, to: lastAllZero)
precondition(allZeroAdmitted(allZeroTargets!))
var interruptedFiles = v2Files
var remainingRecoveryWrites = 1
interruptedFiles.writeBound = { path, data, allowEmpty, expected in
    guard remainingRecoveryWrites > 0 else {
        return .init(ok: false, message: "carrier changed")
    }
    remainingRecoveryWrites -= 1
    return writeFixture(path, data, allowEmpty, expected)
}
let interruptedManager = EaglePasscodeThemeManager(
    fileAccess: interruptedFiles, backupLocations: v2Locations,
    defaults: testDefaults
)
mustThrow { try interruptedManager.restoreAll(
    basePath: allZeroCache.path, verifiedTargets: savedAllZeroTargets
) }
precondition(allZeroPaths.filter { fixtureSize($0.path)! > 0 }.count == 1)
let partialTargets = EaglePasscodeTargets.discoverBounded(
    at: allZeroCache.path, recoverableEmpty: { v2Manager.canRecoverEmptyTarget($0) }
)
precondition(partialTargets?.count == 10)
precondition(allZeroPaths.allSatisfy {
    v2Manager.originalDataIfAvailable(targetPath: $0.path) == png
})
try v2Manager.restoreAll(basePath: allZeroCache.path,
                         verifiedTargets: savedAllZeroTargets)
precondition(allZeroPaths.allSatisfy { (try? Data(contentsOf: $0)) == png })
precondition(EaglePasscodeTargets.isCompleteCandidate(at: allZeroCache.path))
print("PASS: 10 empty digits recover; missing receipt, replaced inode and interrupted batch remain safe")
print("PASS: v2 zero-byte recovery, route switch, replaced inode and multi-digit snapshot guard")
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
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodeImageDiagnostics.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeBackupLocations.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeTargets.swift")),
        str(root / app_source_path("EagleCore/Styles/EagleStyleRecoverySnapshot.swift")),
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift")),
        str(root / app_source_path("EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift")),
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodeFileAccess.swift")),
        str(code), "-o", str(executable),
    ], check=True)
    subprocess.run([str(executable), str(work)], check=True)
