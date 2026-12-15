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
protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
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
require(try! Data(contentsOf: savedOriginal) == factory, "First Apply saves factory bytes")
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
