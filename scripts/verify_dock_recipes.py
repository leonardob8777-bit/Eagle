#!/usr/bin/env python3
"""Exercise production recipe transformation/backup/transaction on real temp files."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
engine = (root / app_source_path("views/new/EagleDockRecipes.swift")).read_text()
colors = (root / app_source_path("views/tweaks/sbcustomizer/SBCustomizerHandler.swift")).read_text()
colors = colors[colors.index("class ColorSwapManager {"):colors.index("// MARK: i actually like this")]
swift = engine + '\nextension String: @retroactive Error {}\n' + colors + r'''
let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let rootURL = URL(fileURLWithPath: CommandLine.arguments[2])
let fm = FileManager.default
func require(_ ok: @autoclosure () -> Bool, _ message: String) {
    if !ok() { print("FAIL: \(message)"); exit(1) }
}
func mustThrow(_ body: () throws -> Void) {
    do { try body(); fatalError("Expected rejection") } catch {}
}
func thrownMessage(_ body: () throws -> Void) -> String {
    do { try body(); fatalError("Expected rejection") } catch { return error.localizedDescription }
}
let originals = try EagleDockRecipes.names.map { try Data(contentsOf: fixtures.appendingPathComponent($0)) }
var metadataOnly = try EagleDockRecipes.plist(originals[0])
metadataOnly["materialSettingsVersion"] = 99
metadataOnly["visualStyleSetVersion"] = 100
metadataOnly["MdC"] = "different padding"
let metadataBytes = try PropertyListSerialization.data(fromPropertyList: metadataOnly, format: .binary, options: 0)
require(try! EagleDockRecipes.visuallyEquivalent(originals[0], metadataBytes), "Version/padding metadata does not prove a visual difference")
require(try! !EagleDockRecipes.equivalent(originals[0], metadataBytes), "Legacy matching must retain version binding")
for scenario in ["repeat", "legacy", "legacy-version-mismatch", "no-op", "partial", "rollback-false-but-restored", "rollback-late-sibling-change", "rollback-unattempted-change", "rollback-failure", "corrupt-backup", "missing-original", "missing-file", "unknown-schema", "unknown-filter-schema", "invalid-blur", "transparent-with-version", "transparent-snapshot", "size-change", "cancel", "external", "identity"] {
    let folder = rootURL.appendingPathComponent(scenario)
    let files = folder.appendingPathComponent("system")
    let backups = folder.appendingPathComponent("backup")
    try fm.createDirectory(at: files, withIntermediateDirectories: true)
    for i in EagleDockRecipes.names.indices { try originals[i].write(to: files.appendingPathComponent(EagleDockRecipes.names[i])) }
    let engine = EagleDockRecipes(directory: files, backupDirectory: backups, identity: "device-build")
    var writes = 0
    var failAt = 0
    var failRecovery = false
    var noop = false
    let writer: (String, Data) -> Bool = { path, data in
        writes += 1
        if noop { return true }
        if writes == failAt || (failRecovery && writes > failAt) {
            try! Data(repeating: 0x41, count: data.count).write(to: URL(fileURLWithPath: path))
            return false
        }
        try! data.write(to: URL(fileURLWithPath: path)); return true
    }
    if ["missing-file", "unknown-schema", "unknown-filter-schema", "invalid-blur"].contains(scenario) {
        let first = files.appendingPathComponent(EagleDockRecipes.names[0])
        if scenario == "missing-file" {
            try fm.removeItem(at: first)
        } else if scenario == "unknown-schema" {
            let unrelated = try PropertyListSerialization.data(
                fromPropertyList: ["unrelated": 1], format: .binary, options: 0)
            try unrelated.write(to: first)
        } else {
            let material: [String: Any] = scenario == "invalid-blur"
                ? ["materialFiltering": ["blurRadius": true]]
                : ["futureOpaqueFill": true]
            let unknown = try PropertyListSerialization.data(
                fromPropertyList: ["baseMaterial": material, "materialSettingsVersion": 1,
                                   "MdC": String(repeating: "#", count: 1_024)], format: .binary, options: 0)
            try unknown.write(to: first)
        }
        mustThrow { try engine.setHidden(true, write: writer) }
        require(writes == 0, "Unknown or missing material does not reach VFS")
        require(!fm.fileExists(atPath: engine.snapshotURL.path), "Unknown material does not create a misleading backup")
    } else if scenario == "transparent-with-version" || scenario == "transparent-snapshot" {
        var entries: [EagleDockRecipes.Entry] = []
        for i in EagleDockRecipes.names.indices {
            var transparent = try EagleDockRecipes.plist(EagleDockRecipes.transparent(originals[i]))
            transparent["materialSettingsVersion"] = 2
            let bytes = try PropertyListSerialization.data(fromPropertyList: transparent, format: .binary, options: 0)
            try bytes.write(to: files.appendingPathComponent(EagleDockRecipes.names[i]))
            entries.append(.init(name: EagleDockRecipes.names[i], original: bytes,
                                 transparent: try EagleDockRecipes.transparent(bytes)))
        }
        if scenario == "transparent-snapshot" {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            let prior = try PropertyListEncoder().encode(EagleDockRecipes.Snapshot(identity: "device-build", entries: entries))
            try prior.write(to: engine.snapshotURL)
            mustThrow { _ = try engine.load() }
            mustThrow { try engine.setHidden(false, write: writer) }
            require((try! Data(contentsOf: engine.snapshotURL)) == prior, "Invalid transparent-original snapshot stays preserved")
        } else {
            mustThrow { try engine.setHidden(true, write: writer) }
            require(!fm.fileExists(atPath: engine.snapshotURL.path), "Never create an original snapshot from transparent+version metadata")
        }
        require(writes == 0, "Already-transparent originals never reach the writer")
    } else if scenario == "repeat" {
        for _ in 0..<12 {
            try engine.setHidden(true, write: writer)
            require(try! engine.state() == .hidden, "Hidden state comes from disk")
            let previous = writes
            try engine.setHidden(true, write: writer)
            require(writes == previous, "Repeated hide makes no redundant writes")
            let reopened = EagleDockRecipes(directory: files, backupDirectory: backups, identity: "device-build")
            require(try! reopened.state() == .hidden, "State survives reopening")
            try reopened.setHidden(false, write: writer)
            require(try! engine.current() == originals, "Restore preserves byte-exact originals")
        }
    } else if scenario == "legacy-version-mismatch" {
        try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        for i in EagleDockRecipes.names.indices {
            try originals[i].write(to: backups.appendingPathComponent(EagleDockRecipes.names[i]))
            var anotherVersion = try EagleDockRecipes.plist(originals[i])
            anotherVersion["materialSettingsVersion"] = 3
            try PropertyListSerialization.data(fromPropertyList: anotherVersion, format: .binary, options: 0)
                .write(to: files.appendingPathComponent(EagleDockRecipes.names[i]))
        }
        mustThrow { try engine.setHidden(true, write: writer) }
        require(writes == 0 && !fm.fileExists(atPath: engine.snapshotURL.path), "Visual equivalence cannot weaken legacy backup version matching")
    } else if scenario == "legacy" {
        try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        for i in EagleDockRecipes.names.indices {
            try originals[i].write(to: backups.appendingPathComponent(EagleDockRecipes.names[i]))
            try EagleDockRecipes.transparent(originals[i]).write(to: files.appendingPathComponent(EagleDockRecipes.names[i]))
        }
        try engine.setHidden(false, write: writer)
        require(try! engine.current() == originals, "Public release backup can restore")
    } else if scenario == "no-op" {
        noop = true
        mustThrow { try engine.setHidden(true, write: writer) }
        require(try! engine.current() == originals, "Silent write cannot announce success")
    } else if scenario.hasPrefix("rollback-") && scenario != "rollback-failure" {
        _ = try engine.prepareSnapshot(current: originals)
        let savedBackup = try Data(contentsOf: engine.snapshotURL)
        let failedForward = scenario == "rollback-unattempted-change" ? 1 : 2
        let compensationWriter: (String, Data) -> Bool = { path, data in
            writes += 1
            if writes == failedForward {
                try! Data(repeating: 0x41, count: data.count).write(to: URL(fileURLWithPath: path))
                if scenario == "rollback-unattempted-change" {
                    try! Data(repeating: 0x42, count: originals[1].count)
                        .write(to: files.appendingPathComponent(EagleDockRecipes.names[1]))
                }
                return false
            }
            try! data.write(to: URL(fileURLWithPath: path))
            if scenario == "rollback-late-sibling-change" && writes == 4 {
                // A later compensation changes an earlier, already-read sibling.
                try! Data(repeating: 0x43, count: originals[1].count)
                    .write(to: files.appendingPathComponent(EagleDockRecipes.names[1]))
            }
            return !(scenario == "rollback-false-but-restored" && writes > failedForward)
        }
        let failure = thrownMessage { try engine.setHidden(true, write: compensationWriter) }
        require(writes == failedForward * 2, "Every attempted target gets compensation even after negative acknowledgements")
        require((try! Data(contentsOf: engine.snapshotURL)) == savedBackup, "Compensation preserves the exact durable backup")
        if scenario == "rollback-false-but-restored" {
            require(try! engine.current() == originals, "Negative rollback acknowledgements still restored exact original bytes")
            require(failure == "Dock write could not be verified", "Exact recovered bytes retain the original failure, not a false incomplete-recovery error")
        } else {
            require(failure.contains("recovery was incomplete"), "The final whole group must match, including a changed sibling or unattempted target")
            require((try! engine.current()) != originals, "The fixture must really leave another group member changed")
        }
    } else if scenario == "partial" || scenario == "rollback-failure" {
        failAt = 2; failRecovery = scenario == "rollback-failure"
        mustThrow { try engine.setHidden(true, write: writer) }
        require(try! engine.load() != nil, "Backup survives failed write/recovery")
        if !failRecovery { require(try! engine.current() == originals, "Partial second write also rolls back") }
        failAt = 0; failRecovery = false
        try engine.setHidden(false, write: writer)
        require(try! engine.current() == originals, "Recovery can be retried")
    } else if scenario == "corrupt-backup" || scenario == "identity" {
        try engine.setHidden(true, write: writer)
        if scenario == "identity" {
            let bad = EagleDockRecipes.Snapshot(identity: "another-build", entries: try engine.load()!.entries)
            try PropertyListEncoder().encode(bad).write(to: engine.snapshotURL)
        } else { try Data("damaged".utf8).write(to: engine.snapshotURL) }
        let before = try engine.current(); let previous = writes
        mustThrow { try engine.setHidden(true, write: writer) }
        require(writes == previous && (try! engine.current()) == before, "Bad backup rejects before writes")
    } else if scenario == "missing-original" {
        for i in EagleDockRecipes.names.indices {
            try EagleDockRecipes.transparent(originals[i]).write(to: files.appendingPathComponent(EagleDockRecipes.names[i]))
        }
        mustThrow { try engine.setHidden(true, write: writer) }
        require(writes == 0, "Never save transparent bytes as original")
    } else if scenario == "size-change" {
        try engine.setHidden(true, write: writer)
        try Data(repeating: 0, count: 8).write(to: files.appendingPathComponent(EagleDockRecipes.names[0]))
        let previous = writes
        mustThrow { try engine.setHidden(false, write: writer) }
        require(writes == previous, "Size mismatch rejects before writing either file")
    } else if scenario == "cancel" {
        mustThrow { try engine.setHidden(true, shouldContinue: { writes == 0 }, write: writer) }
        require(try! engine.current() == originals, "Cancellation after first write restores it")
    } else {
        try engine.setHidden(true, write: writer)
        try Data(repeating: 0x41, count: originals[0].count).write(to: files.appendingPathComponent(EagleDockRecipes.names[0]))
        let previous = writes
        mustThrow { try engine.setHidden(true, write: writer) }
        require(writes == previous, "Unknown external bytes are not overwritten on hide")
        try engine.setHidden(false, write: writer)
        require(try! engine.current() == originals, "Restore repairs interrupted bytes using originals")
    }
    print("PASS: Dock recipes \(scenario)")
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-recipes-qa-") as tmp:
    tmp = Path(tmp)
    code = tmp / "main.swift"
    code.write_text(swift)
    binary = tmp / "verify"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(code), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(root / "OverwriteFiles/SpringboardFiles/BackupFiles/Dock"), str(tmp)], check=True)
