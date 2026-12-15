#!/usr/bin/env python3
"""Exercise production passcode writes with real temporary files and injected I/O faults."""
import argparse
from eagle_project_paths import app_source_path
from pathlib import Path
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("--case", default="all")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")).read_text() + "\n" + (root / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")).read_text()

def block(text, marker):
    start = text.index(marker)
    end = text.index("{", start) + 1
    depth = 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]

swift = r'''
import Foundation
import Darwin
import CryptoKit
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
setbuf(stdout, nil)
let rootURL = URL(fileURLWithPath: CommandLine.arguments[1])
let passcodeBackupDir = rootURL.appendingPathComponent("backups")
let legacyPasscodeBackupDir = rootURL.appendingPathComponent("legacy")
let defaultsDomain = "eagle-passcode-write-safety-\(UUID().uuidString)"
let testDefaults = UserDefaults(suiteName: defaultsDomain)!
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var faults: [String] = []
    var writes = 0
    func vfsread(path: String, maxSize: Int) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }
    func vfssize(path: String) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? -1
    }
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes += 1
        let fault = faults.isEmpty ? "" : faults.removeFirst()
        if fault == "drop" { return (true, "silent no-op") }
        if fault == "fail" { return (false, "injected failure") }
        do {
            try (fault == "partial" ? Data("partial".utf8) : data).write(to: URL(fileURLWithPath: target))
            return (fault != "partial", "injected partial overwrite")
        } catch { return (false, error.localizedDescription) }
    }
}
'''
swift += block(source, "nonisolated enum EaglePasscodeDigitFilename") + "\n"
manager = block(source, "final class EaglePasscodeThemeManager").replace("@Published ", "")
manager = manager.replace(
    "static let shared = EaglePasscodeThemeManager()",
    "static let shared = EaglePasscodeThemeManager(backupLocations: EaglePasscodeBackupLocations("
    "currentDirectory: passcodeBackupDir, legacyDirectory: legacyPasscodeBackupDir), defaults: testDefaults)",
)
swift += manager
swift += r'''
func require(_ ok: @autoclosure () -> Bool, _ message: String) {
    if !ok() { print("FAIL: \(message)"); exit(1) }
}
func mustThrow(_ action: () throws -> Void) {
    do { try action(); print("FAIL: write returned false success"); exit(1) } catch {}
}
let chosen = CommandLine.arguments[2]
let manager = EaglePasscodeThemeManager.shared
let native = EagleAccessManager.shared
let fm = FileManager.default
for scenario in ["success", "empty", "drop", "partial", "rollback-failure"] where chosen == "all" || chosen == scenario {
    let target = rootURL.appendingPathComponent("other-2-5--dark-\(scenario).png")
    let original = Data("original digit".utf8)
    let current = Data("previous theme".utf8)
    let next = Data("next theme".utf8)
    try original.write(to: target)
    try manager.applyImage(data: current, to: target.path)
    require(manager.originalDataIfAvailable(targetPath: target.path) == original, "Original backup must precede the first theme")
    let before = native.writes
    if scenario == "success" {
        try manager.applyImage(data: next, to: target.path)
        require(try! Data(contentsOf: target) == next, "Successful retry writes selected bytes")
    } else if scenario == "empty" {
        mustThrow { try manager.applyImage(data: Data(), to: target.path) }
        require(native.writes == before, "Empty imported digit must not reach native write")
        mustThrow { try manager.applyImage(data: Data(repeating: 1, count: 8 * 1024 * 1024 + 1), to: target.path) }
        require(native.writes == before, "Oversized digit must not reach native write")
    } else {
        native.faults = scenario == "rollback-failure" ? ["partial", "fail"] : [scenario]
        mustThrow { try manager.applyImage(data: next, to: target.path) }
        if scenario != "rollback-failure" {
            require(try! Data(contentsOf: target) == current, "Failed apply must preserve the previous theme")
        }
    }
    require(manager.originalDataIfAvailable(targetPath: target.path) == original, "Original backup survives every failure")
    native.faults = []
    try manager.restoreBackup(targetPath: target.path)
    require(try! Data(contentsOf: target) == original, "Explicit recovery restores original bytes")
    print("PASS: \(scenario)")
}
let cache = rootURL.appendingPathComponent("TelephonyUI-15")
try fm.createDirectory(at: cache, withIntermediateDirectories: true)
let protected = cache.appendingPathComponent("other-2-5--dark.png")
let factory = Data("factory digit".utf8)
let firstStyle = Data("first style".utf8)
let secondStyle = Data("second style".utf8)
try factory.write(to: protected)
try manager.applyImage(data: firstStyle, to: protected.path)
let locations = EaglePasscodeBackupLocations(
    currentDirectory: passcodeBackupDir, legacyDirectory: legacyPasscodeBackupDir
)
let savedOriginal = locations.currentURL(for: protected.path)
let receiptRoot = passcodeBackupDir.deletingLastPathComponent()
    .appendingPathComponent("OriginalReceipts", isDirectory: true)
func receiptURL(for targetPath: String) -> URL {
    let backupName = locations.currentURL(for: targetPath).lastPathComponent
    let name = SHA256.hash(data: Data(backupName.utf8))
        .map { String(format: "%02x", $0) }.joined()
    return receiptRoot.appendingPathComponent(name).appendingPathExtension("json")
}
let savedReceipt = receiptURL(for: protected.path)
require(try! Data(contentsOf: savedOriginal) == factory, "First Apply saves factory bytes")
let receipt = try! JSONSerialization.jsonObject(with: Data(contentsOf: savedReceipt)) as! [String: Any]
require(receipt["path"] as? String == protected.path, "Receipt binds the exact target path")
require(receipt["byteCount"] as? Int == factory.count, "Receipt records original size")
require(receipt["sha256"] as? String ==
    SHA256.hash(data: factory).map { String(format: "%02x", $0) }.joined(),
    "Receipt records original digest")
try fm.removeItem(at: savedOriginal)
let afterFirstApply = native.writes
let relaunched = EaglePasscodeThemeManager(
    backupLocations: locations, defaults: testDefaults
)
mustThrow { try relaunched.applyImage(data: secondStyle, to: protected.path) }
require(native.writes == afterFirstApply, "Lost original stops next Apply before native writes")
require(try! Data(contentsOf: protected) == firstStyle, "Themed target remains unchanged")
require(!fm.fileExists(atPath: savedOriginal.path), "Themed bytes were not re-seeded as original")
mustThrow { try relaunched.restoreAll(basePath: cache.path) }
require(native.writes == afterFirstApply, "Restore cannot silently skip a previously changed digit")
try factory.write(to: savedOriginal)
try relaunched.restoreAll(basePath: cache.path)
require(try! Data(contentsOf: protected) == factory, "Recovered original remains restorable")
print("PASS: lost original blocks Apply and incomplete Restore across manager instances")

try fm.removeItem(at: savedOriginal)
let afterVerifiedRestore = native.writes
let afterRestoreRelaunch = EaglePasscodeThemeManager(
    backupLocations: locations, defaults: testDefaults
)
try afterRestoreRelaunch.restoreAll(basePath: cache.path)
require(native.writes == afterVerifiedRestore &&
        (try! Data(contentsOf: savedOriginal)) == factory,
        "Restore recreates only a matching original without writing the current digit")
try fm.removeItem(at: savedOriginal)
try afterRestoreRelaunch.applyImage(data: secondStyle, to: protected.path)
require(native.writes == afterVerifiedRestore + 1,
        "A verified original can be recaptured after its backup disappears")
require(try! Data(contentsOf: savedOriginal) == factory,
        "The recaptured backup equals the receipted original")
require(try! Data(contentsOf: protected) == secondStyle,
        "Apply continues after safe backup recovery")
try afterRestoreRelaunch.restoreBackup(targetPath: protected.path)
require(try! Data(contentsOf: protected) == factory,
        "Recovered original remains restorable")
print("PASS: a matching original recovers after verified Restore and relaunch")

let tamperedTarget = cache.appendingPathComponent("other-2-7--dark.png")
try factory.write(to: tamperedTarget)
try afterRestoreRelaunch.applyImage(data: firstStyle, to: tamperedTarget.path)
let tamperedBackup = locations.currentURL(for: tamperedTarget.path)
try Data(repeating: 88, count: factory.count).write(to: tamperedBackup)
let afterTamper = native.writes
let tamperRelaunch = EaglePasscodeThemeManager(
    backupLocations: locations, defaults: testDefaults
)
require(tamperRelaunch.originalDataIfAvailable(targetPath: tamperedTarget.path) == nil,
        "Same-size backup modification fails its digest")
mustThrow { try tamperRelaunch.applyImage(data: secondStyle, to: tamperedTarget.path) }
mustThrow { try tamperRelaunch.restoreBackup(targetPath: tamperedTarget.path) }
require(native.writes == afterTamper && (try! Data(contentsOf: tamperedTarget)) == firstStyle,
        "Corrupted backup never reaches native writes")
try factory.write(to: tamperedBackup)
try tamperRelaunch.restoreBackup(targetPath: tamperedTarget.path)
print("PASS: same-size corrupted backup rejected across relaunch")

let lostReceiptTarget = cache.appendingPathComponent("other-2-8--dark.png")
try factory.write(to: lostReceiptTarget)
try tamperRelaunch.applyImage(data: firstStyle, to: lostReceiptTarget.path)
try fm.removeItem(at: receiptURL(for: lostReceiptTarget.path))
let afterReceiptLoss = native.writes
let lostReceiptRelaunch = EaglePasscodeThemeManager(
    backupLocations: locations, defaults: testDefaults
)
require(lostReceiptRelaunch.originalDataIfAvailable(targetPath: lostReceiptTarget.path) == nil,
        "A new backup does not become legacy when its receipt disappears")
mustThrow { try lostReceiptRelaunch.applyImage(data: secondStyle, to: lostReceiptTarget.path) }
mustThrow { try lostReceiptRelaunch.restoreBackup(targetPath: lostReceiptTarget.path) }
require(native.writes == afterReceiptLoss,
        "Missing receipt blocks new Apply and Restore before native writes")
print("PASS: lost receipt fails closed across relaunch")

let corruptReceiptTarget = cache.appendingPathComponent("other-2-9--dark.png")
try factory.write(to: corruptReceiptTarget)
try lostReceiptRelaunch.applyImage(data: firstStyle, to: corruptReceiptTarget.path)
let corruptReceiptURL = receiptURL(for: corruptReceiptTarget.path)
try Data("{\"version\":1}".utf8).write(to: corruptReceiptURL)
let afterReceiptCorruption = native.writes
let corruptReceiptRelaunch = EaglePasscodeThemeManager(
    backupLocations: locations, defaults: testDefaults
)
require(corruptReceiptRelaunch.originalDataIfAvailable(targetPath: corruptReceiptTarget.path) == nil,
        "A malformed receipt cannot validate its backup")
mustThrow { try corruptReceiptRelaunch.restoreBackup(targetPath: corruptReceiptTarget.path) }
mustThrow { try corruptReceiptRelaunch.applyImage(data: secondStyle, to: corruptReceiptTarget.path) }
require(native.writes == afterReceiptCorruption,
        "Corrupt receipt blocks writes across relaunch")
print("PASS: corrupt receipt fails closed across relaunch")

let legacyTarget = cache.appendingPathComponent("other-2-6--dark.png")
try factory.write(to: legacyTarget)
try fm.createDirectory(at: legacyPasscodeBackupDir, withIntermediateDirectories: true)
let legacyOriginal = locations.legacyURL(for: legacyTarget.path)
try factory.write(to: legacyOriginal)
try relaunched.applyImage(data: firstStyle, to: legacyTarget.path)
require(try! Data(contentsOf: legacyOriginal) == factory, "Legacy original is preserved")
try fm.removeItem(at: legacyOriginal)
let afterLegacyApply = native.writes
mustThrow { try relaunched.applyImage(data: secondStyle, to: legacyTarget.path) }
require(native.writes == afterLegacyApply, "Missing legacy original cannot be recreated from a theme")
print("PASS: legacy original remains readable and is protected after the first new Apply")
try factory.write(to: legacyOriginal)

let linkedBase = rootURL.appendingPathComponent("linked-receipts", isDirectory: true)
let redirectedReceipts = rootURL.appendingPathComponent("redirected-receipts", isDirectory: true)
try fm.createDirectory(at: linkedBase, withIntermediateDirectories: true)
try fm.createDirectory(at: redirectedReceipts, withIntermediateDirectories: true)
try fm.createSymbolicLink(
    at: linkedBase.appendingPathComponent("OriginalReceipts"),
    withDestinationURL: redirectedReceipts
)
let linkedLocations = EaglePasscodeBackupLocations(
    currentDirectory: linkedBase.appendingPathComponent("Originals", isDirectory: true),
    legacyDirectory: legacyPasscodeBackupDir
)
let linkedManager = EaglePasscodeThemeManager(
    backupLocations: linkedLocations, defaults: testDefaults
)
require(linkedManager.originalDataIfAvailable(targetPath: legacyTarget.path) == factory,
        "A redirected receipt root does not hide an unreceipted Lara original")
let linkedNewTarget = cache.appendingPathComponent("other-2-3--dark.png")
try factory.write(to: linkedNewTarget)
let beforeRedirectedApply = native.writes
mustThrow { try linkedManager.applyImage(data: firstStyle, to: linkedNewTarget.path) }
require(native.writes == beforeRedirectedApply &&
        !fm.fileExists(atPath: linkedLocations.currentURL(for: linkedNewTarget.path).path),
        "A redirected receipt root cannot authorize a new original")
print("PASS: redirected receipt root preserves Lara reads and blocks new receipts")

let oldCurrentTarget = cache.appendingPathComponent("other-2-4--dark.png")
try firstStyle.write(to: oldCurrentTarget)
let oldCurrentBackup = locations.currentURL(for: oldCurrentTarget.path)
try factory.write(to: oldCurrentBackup)
require(!fm.fileExists(atPath: receiptURL(for: oldCurrentTarget.path).path),
        "The prior Eagle backup has no new receipt")
try corruptReceiptRelaunch.applyImage(data: secondStyle, to: oldCurrentTarget.path)
require(try! Data(contentsOf: oldCurrentBackup) == factory,
        "Prior Eagle original stays untouched")
try corruptReceiptRelaunch.restoreBackup(targetPath: oldCurrentTarget.path)
require(try! Data(contentsOf: oldCurrentTarget) == factory,
        "Prior Eagle original remains restorable without a receipt")
print("PASS: existing unreceipted Eagle backups retain their restore behavior")

let firstCollisionFolder = rootURL.appendingPathComponent("a_b", isDirectory: true)
let secondCollisionFolder = rootURL.appendingPathComponent("a", isDirectory: true)
try fm.createDirectory(at: firstCollisionFolder, withIntermediateDirectories: true)
try fm.createDirectory(at: secondCollisionFolder, withIntermediateDirectories: true)
let firstCollision = firstCollisionFolder.appendingPathComponent("c.png")
let secondCollision = secondCollisionFolder.appendingPathComponent("b_c.png")
require(locations.currentURL(for: firstCollision.path) ==
        locations.currentURL(for: secondCollision.path),
        "The legacy filename mapping has a real slash/underscore collision")
try factory.write(to: firstCollision)
try Data("another factory".utf8).write(to: secondCollision)
try corruptReceiptRelaunch.applyImage(data: firstStyle, to: firstCollision.path)
let beforeCollision = native.writes
mustThrow { try corruptReceiptRelaunch.applyImage(data: secondStyle, to: secondCollision.path) }
require(native.writes == beforeCollision &&
        (try! Data(contentsOf: secondCollision)) == Data("another factory".utf8),
        "A second path cannot adopt a colliding first path's original")
print("PASS: receipt target binding rejects a colliding backup filename")
testDefaults.removePersistentDomain(forName: defaultsDomain)
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-write-qa-") as directory:
    work = Path(directory)
    code = work / "main.swift"
    code.write_text(swift)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeBackupLocations.swift")),
        str(root / app_source_path("EagleServices/Passcode/EaglePasscodeFileAccess.swift")),
        str(code), "-o", str(executable),
    ], check=True)
    subprocess.run([str(executable), str(work), args.case], check=True)
