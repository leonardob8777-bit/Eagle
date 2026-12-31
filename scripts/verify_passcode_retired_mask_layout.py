#!/usr/bin/env python3
"""Reproduce a retired mask-bold backup blocking a complete current white set.

Compiles the production manager with real temporary files and injected file I/O;
never enumerates a phone cache or constructs a native/provider session.
"""
import argparse
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--manager-source", type=Path)
parser.add_argument("--expect-baseline", action="store_true")
args = parser.parse_args()
manager_path = args.manager_source or ROOT / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


manager = declaration(manager_path.read_text(), "final class EaglePasscodeThemeManager").replace("@Published ", "")
swift = r'''
import Foundation
import Darwin
import CryptoKit

protocol ObservableObject {}
enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
final class DiagnosticSink { func log(_ line: String) {} }
let globallogger = DiagnosticSink()
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var writes: [String] = []
    var faults: [String] = []
    func vfsread(path: String, maxSize: Int) -> Data? { nil }
    func vfssize(path: String) -> Int64 { -1 }
    func overwriteFile(target: String, data: Data) -> (ok: Bool, message: String) {
        writes.append(target)
        let fault = faults.isEmpty ? "" : faults.removeFirst()
        if fault == "drop" { return (true, "dropped") }
        if fault == "fail" { return (false, "failed") }
        do {
            try (fault == "partial" ? Data("partial".utf8) : data).write(to: URL(fileURLWithPath: target))
            return (fault != "partial", "written")
        } catch { return (false, "unwritable") }
    }
}
func require(_ result: @autoclosure () -> Bool, _ message: String) {
    if !result() { fatalError(message) }
}
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let native = EagleAccessManager.shared
let fm = FileManager.default
let baseline = CommandLine.arguments.contains("--expect-baseline")
let legends = ["", "", "A B C", "D E F", "G H I", "J K L", "M N O", "P Q R S", "T U V", "W X Y Z"]
func filename(_ digit: Int, _ variant: String = "white") -> String {
    "en-\(digit)-\(legends[digit])--\(variant).png"
}
'''
swift += manager + "\n"
swift += r'''
final class Case {
    let directory: URL
    let cache: URL
    let locations: EaglePasscodeBackupLocations
    let defaults: UserDefaults
    let manager: EaglePasscodeThemeManager
    let whites: [String]
    let masks: [String]
    var log: [String] = []
    init(_ name: String, legacyMasks: Bool = false, includeLedger: Bool = false) throws {
        directory = root.appendingPathComponent(name, isDirectory: true)
        let cacheURL = directory.appendingPathComponent("TelephonyUI-10", isDirectory: true)
        cache = cacheURL
        locations = EaglePasscodeBackupLocations(
            currentDirectory: directory.appendingPathComponent("EaglePasscode/Originals", isDirectory: true),
            legacyDirectory: directory.appendingPathComponent("Legacy/Originals", isDirectory: true))
        defaults = UserDefaults(suiteName: "eagle-retired-mask-\(UUID().uuidString)")!
        whites = (0...9).map { cacheURL.appendingPathComponent(filename($0)).path }
        masks = (0...9).map { cacheURL.appendingPathComponent(filename($0, "mask-bold")).path }
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: locations.currentDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: locations.legacyDirectory, withIntermediateDirectories: true)
        for digit in 0...9 {
            try Data("theme-\(digit)".utf8).write(to: URL(fileURLWithPath: whites[digit]))
            try Data("original-white-\(digit)".utf8).write(to: locations.currentURL(for: whites[digit]))
            let maskBackup = legacyMasks ? locations.legacyURL(for: masks[digit]) : locations.currentURL(for: masks[digit])
            try Data("original-mask-\(digit)".utf8).write(to: maskBackup)
        }
        if includeLedger {
            defaults.set(whites + masks, forKey: "eagle.passcode.appliedOriginalPaths")
            defaults.set(masks, forKey: "eagle.passcode.receiptRequiredPaths")
        }
        manager = EaglePasscodeThemeManager(
            fileAccess: .live, backupLocations: locations, defaults: defaults,
            styleJournal: EagleStylePasscodeMutationJournal(directory: directory.appendingPathComponent("EagleCompleteStyles")),
            styleApplicationSupportDirectory: directory)
    }
    func restore(verified: Bool = false) throws {
        try manager.restoreAll(basePath: cache.path, verifiedTargets: verified ? whites : nil) { self.log.append($0) }
    }
    func savedBytes() throws -> [String: Data] {
        var result: [String: Data] = [:]
        for folder in [locations.currentDirectory, locations.legacyDirectory,
                       locations.currentDirectory.deletingLastPathComponent().appendingPathComponent("OriginalReceipts")] {
            guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let url as URL in enumerator {
                if (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
                    result[url.path] = try Data(contentsOf: url)
                }
            }
        }
        return result
    }
    func currentBytes() throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in whites where fm.fileExists(atPath: path) { result[path] = try Data(contentsOf: URL(fileURLWithPath: path)) }
        return result
    }
}
func rejected(_ item: Case, code: Int? = nil) throws {
    let beforeWrites = native.writes.count
    let beforeBytes = try item.currentBytes()
    do { try item.restore(); fatalError("unsafe layout was accepted") }
    catch let error as NSError {
        if let code { require(error.domain == "PasscodeTheme" && error.code == code, "wrong rejection: \(error)") }
    }
    require(native.writes.count == beforeWrites && (try! item.currentBytes()) == beforeBytes,
            "incomplete/unknown input changed a current digit")
}

let reproduction = try Case("reproduction", includeLedger: true)
if baseline {
    try rejected(reproduction, code: 10)
    print("PASS: baseline reproduces error10 with complete current10white plus retained10mask-bold backups; zero writes")
    exit(0)
}
for legacyMasks in [false, true] {
    for verified in [false, true] {
        let item = try Case("success-\(legacyMasks)-\(verified)", legacyMasks: legacyMasks, includeLedger: true)
        let saved = try item.savedBytes()
        let ledger = item.defaults.dictionaryRepresentation()
        let before = native.writes.count
        try item.restore(verified: verified)
        require(native.writes.count == before + 10 && Set(native.writes.suffix(10)) == Set(item.whites),
                "only ten admitted current targets can be written")
        require(item.masks.allSatisfy { !fm.fileExists(atPath: $0) }, "retired targets must not be created")
        require(try item.savedBytes() == saved, "every backup/receipt must remain byte-identical")
        require(NSDictionary(dictionary: item.defaults.dictionaryRepresentation()).isEqual(to: ledger),
                "retired and current ledger/required markers must remain unchanged")
        for digit in 0...9 {
            require(try! Data(contentsOf: URL(fileURLWithPath: item.whites[digit])) == Data("original-white-\(digit)".utf8),
                    "wrong white original")
        }
        require(item.log.contains { $0.contains("retiredKnown=10") && $0.contains("missingUnknown=0") },
                "known retired inventory must be logged")
    }
}
print("PASS: current/legacy retired backups and ledger preserved; exact10 current whites restored in enumerated/verified routes")

let receipted = try Case("real-retired-receipt")
try fm.removeItem(at: receipted.locations.currentURL(for: receipted.masks[0]))
try Data("old mask original".utf8).write(to: URL(fileURLWithPath: receipted.masks[0]))
try receipted.manager.applyImage(data: Data("old mask theme".utf8), to: receipted.masks[0])
try fm.removeItem(atPath: receipted.masks[0])
let receiptFiles = try receipted.savedBytes()
require(receiptFiles.keys.contains { $0.contains("/OriginalReceipts/") }, "fixture must contain an actual manager receipt")
let receiptLedger = receipted.defaults.dictionaryRepresentation()
try receipted.restore()
require(try! receipted.savedBytes() == receiptFiles &&
        NSDictionary(dictionary: receipted.defaults.dictionaryRepresentation()).isEqual(to: receiptLedger),
        "actual retired receipt and required/applied ledger must be byte-identical")
print("PASS: a real archived mask receipt and its required/applied markers remain unchanged")

let missingWhite = try Case("missing-white")
try fm.removeItem(atPath: missingWhite.whites[4])
try rejected(missingWhite, code: 10)
let incomplete = try Case("incomplete-family")
try fm.removeItem(atPath: incomplete.whites[4])
try fm.removeItem(at: incomplete.locations.currentURL(for: incomplete.whites[4]))
try rejected(incomplete, code: 10)
let unknown = try Case("unknown-backup")
let unknownTarget = unknown.cache.appendingPathComponent(filename(4, "shadow-unknown")).path
try Data("unknown original".utf8).write(to: unknown.locations.currentURL(for: unknownTarget))
try rejected(unknown, code: 10)
require(unknown.log.contains { $0.contains("missingUnknown=1") && $0.contains("shadow-unknown") },
        "unrecognized missing backup must remain an explicit rejection")
let whiteBold = try Case("white-bold-not-retired")
let oldWhite = whiteBold.cache.appendingPathComponent(filename(4, "white-bold")).path
try Data("white bold original".utf8).write(to: whiteBold.locations.currentURL(for: oldWhite))
try rejected(whiteBold, code: 10)
let malformed = try Case("malformed-family")
try fm.moveItem(atPath: malformed.whites[4], toPath: malformed.cache.appendingPathComponent("en-4-bogus--white.png").path)
try rejected(malformed, code: 10)
let mixed = try Case("mixed-directory")
let nested = mixed.cache.appendingPathComponent("nested", isDirectory: true)
try fm.createDirectory(at: nested, withIntermediateDirectories: true)
try fm.moveItem(atPath: mixed.whites[4], toPath: nested.appendingPathComponent(filename(4)).path)
try rejected(mixed, code: 10)
print("PASS: missing/incomplete whites, unknown/white-bold backups and malformed/mixed families still stop before writes")

let bounded = try Case("bounded-unknown-log")
for index in 0..<20 {
    let path = bounded.cache.appendingPathComponent("en-4-unknown\(index)-\"\n.png").path
    try Data("unknown".utf8).write(to: bounded.locations.currentURL(for: path))
}
try rejected(bounded, code: 10)
let unknownLine = bounded.log.first { $0.contains("missingUnknown=20") }!
require(!unknownLine.contains("\n") && !unknownLine.contains(bounded.cache.path), "log must be one JSON-escaped metadata line without paths")
let encodedNames = String(unknownLine.components(separatedBy: " names=").last!)
let decodedNames = try JSONSerialization.jsonObject(with: Data(encodedNames.utf8)) as! [String]
require(decodedNames.count == 16 && decodedNames.allSatisfy { $0.count <= 160 && !$0.contains("/") },
        "unknown inventory must be JSON-escaped and bounded to16 relative names")
print("PASS: unknown backup rejection keeps bounded JSON-escaped relative inventory")

let missingCurrentBackup = try Case("missing-current-backup", includeLedger: true)
try fm.removeItem(at: missingCurrentBackup.locations.currentURL(for: missingCurrentBackup.whites[4]))
try rejected(missingCurrentBackup, code: 4)
let corrupt = try Case("corrupt-current-backup")
try Data().write(to: corrupt.locations.currentURL(for: corrupt.whites[4]))
try rejected(corrupt, code: 4)
print("PASS: unreadable/missing current originals retain existing recovery gates")

let rollback = try Case("partial-restore")
let saved = try rollback.savedBytes()
let previous = try rollback.currentBytes()
native.faults = ["partial", ""]
do { try rollback.restore(); fatalError("partial restore returned success") }
catch let error as NSError { require(error.code == 6, "partial per-file error must remain aggregated") }
require(try rollback.savedBytes() == saved, "partial failure changed saved originals")
let attempted = native.writes.suffix(11)
require(attempted.allSatisfy { rollback.whites.contains($0) }, "rollback can write only current targets")
require(rollback.whites.contains { (try? Data(contentsOf: URL(fileURLWithPath: $0))) == previous[$0] },
        "failed digit must retain its immediately previous image")
print("PASS: partial current restore keeps existing rollback and writes no retired target")
'''
swift = swift.replace("require(try item.savedBytes() == saved", "require(try! item.savedBytes() == saved")
swift = swift.replace("require(try rollback.savedBytes() == saved", "require(try! rollback.savedBytes() == saved")
with tempfile.TemporaryDirectory(prefix="eagle-retired-mask-layout-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(swift)
    binary = work / "verify"
    sources = [
        "EagleCore/Passcode/EaglePasscodeDigitFilename.swift",
        "EagleCore/Passcode/EaglePasscodeBackupLocations.swift",
        "EagleCore/Styles/EagleStyleRecoverySnapshot.swift",
        "EagleCore/Networking/EagleBoundedDownloadedData.swift",
        "EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift",
        "EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift",
        "EagleServices/Passcode/EaglePasscodeFileAccess.swift",
        "EagleServices/Passcode/EaglePasscodeImageDiagnostics.swift",
    ]
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
                    *[str(ROOT / app_source_path(source)) for source in sources],
                    str(main), "-o", str(binary)], check=True, timeout=90)
    subprocess.run([str(binary), str(work), *(["--expect-baseline"] if args.expect_baseline else [])],
                   check=True, timeout=30)
