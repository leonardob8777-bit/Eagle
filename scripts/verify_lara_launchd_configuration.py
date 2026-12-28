#!/usr/bin/env python3
"""Exercise Lara launchd-file transactions using temporary files and engine mocks.

No native engine is linked and the mock maps only disabled.plist's expected
logical path to an app-owned temporary file. Host launchd and preferences are
never opened or changed. DarkSword's global entry points are recording stubs.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    'EagleCore/Access/EagleVFSReadAccess.swift',
    'EagleCore/Access/EagleVFSWriteAccess.swift',
    'EagleCore/Access/EagleKernelPrimitiveAccess.swift',
    'EagleCore/Access/EagleSandboxTokenAccess.swift',
    'EagleCore/Access/EagleAPFSOwnershipAccess.swift',
    'EagleCore/Access/EagleFilePermissionsAccess.swift',
    'EagleCore/Access/EaglePrepareEngine.swift',
    'EagleCore/Access/EagleVFSOperationGate.swift',
    'EagleCore/Access/EagleLaunchdConfigurationFileTransaction.swift',
    'classes/EagleLaunchdConfigurationState.swift',
    'EagleServices/System/EagleLaunchdConfigurationBackup.swift',
    'EagleServices/System/EagleLaraLaunchdConfigurationSnapshot.swift',
    'EagleServices/System/EagleOTASettingsAccess.swift',
    'EagleServices/System/EagleScreenTimeSettingsAccess.swift',
    'EagleServices/System/EagleSelectedLaunchdSettingsAccess.swift',
]

FIXTURE = r'''
import Darwin
import Foundation

nonisolated(unsafe) var darkSwordCalls = 0
nonisolated func ota_set_disabled(_ disabled: Bool) -> Bool { darkSwordCalls += 1; return true }
nonisolated func screentime_disable(_ a: Bool, _ u: Bool, _ h: Bool, _ f: Bool) -> Bool {
    darkSwordCalls += 1; return true
}
nonisolated func screentime_enable() -> Bool { darkSwordCalls += 1; return true }

@MainActor final class EagleAccessManager {
    var preparedEngineIdentifier: String?
    var snapshot: EagleLaraLaunchdConfigurationSnapshot?
    func laraLaunchdConfigurationSnapshot() -> EagleLaraLaunchdConfigurationSnapshot? { snapshot }
}

nonisolated final class Lease: @unchecked Sendable {
    var generation: UInt64 = 7
    var depth = 0
    var begins = 0
    var ends = 0
    func begin(_ expected: UInt64) -> Bool {
        guard expected == generation else { return false }
        depth += 1; begins += 1; return true
    }
    func end() { depth -= 1; ends += 1; precondition(depth >= 0) }
    func tryReplace() -> Bool { depth == 0 }
}
nonisolated struct Tokens: EagleSandboxTokenAccess {
    func tokenAddress(pid: Int32) -> UInt64? { nil }
    func copyToken(pid: Int32) -> String? { nil }
    func issueToken(extensionClass: String, path: String) -> String? { nil }
    func elevate() {}
}
nonisolated struct Owners: EagleAPFSOwnershipAccess {
    func isAPFS(path: String) -> Bool { false }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool { false }
}
nonisolated final class Engine: EaglePrepareEngine, EaglePrepareCompatibilityAccess, @unchecked Sendable {
    var identifier = "lara"
    let sandboxTokens: any EagleSandboxTokenAccess = Tokens()
    let apfsOwnership: any EagleAPFSOwnershipAccess = Owners()
    let file: URL
    let lease: Lease
    var reads = 0
    var writes = 0
    var compatible = true
    var vfs = true
    var partialNext = false
    var corruptNext = false
    var shortRead = false
    var rejectRollback = false
    private var refuseWrites = false
    init(file: URL, lease: Lease) { self.file = file; self.lease = lease }
    func check(_ path: String) {
        precondition(path == EagleLaunchdConfigurationFileTransaction.targetPath)
        precondition(lease.depth > 0 && !lease.tryReplace(), "Engine escaped the whole-transaction lease")
    }
    func readFile(path: String, maxSize: Int) -> Data? {
        check(path); reads += 1
        guard let data = try? Data(contentsOf: file), data.count <= maxSize else { return nil }
        return shortRead ? Data(data.dropLast()) : data
    }
    func fileSize(path: String) -> Int64 {
        check(path)
        return Int64((try? Data(contentsOf: file).count) ?? -1)
    }
    func writeFile(path: String, data: Data) -> Bool {
        check(path); writes += 1
        guard !refuseWrites, let current = try? Data(contentsOf: file), current.count == data.count else { return false }
        if partialNext || corruptNext {
            let reported = corruptNext
            partialNext = false; corruptNext = false
            var bad = current
            bad[0] = 0
            try! bad.write(to: file)
            if rejectRollback { refuseWrites = true }
            return reported
        }
        try! data.write(to: file)
        return true
    }
    func verifyCompatibilityData() -> Bool { precondition(lease.depth > 0); return compatible }
    func verifyVFS(returnCode: Int32) -> Bool { precondition(lease.depth > 0); return vfs }
    func configureCallbacks(log: @escaping (String) -> Void, progress: @escaping (Double) -> Void) {}
    func configureVFSCallbacks(log: @escaping (String) -> Void, progress: @escaping (Double) -> Void) {}
    func configureSandboxCallback(log: @escaping (String) -> Void) {}
    func enterNative() -> Int32 { fatalError("Native entry is forbidden in this fixture") }
    func verifyNativeEntry(returnCode: Int32) -> EaglePrepareNativeResult { .failed }
    func initializeVFS() -> Int32 { -1 }
    func openSandbox() -> Int32 { -1 }
    func verifySandbox(returnCode: Int32) -> Bool { false }
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func overwriteFile(target: String, source: String) -> Int32 { -1 }
    func zeroFile(path: String, entireFile: Bool) -> Int32 { -1 }
    func read64(address: UInt64) -> UInt64 { 0 }
    func read32(address: UInt64) -> UInt32 { 0 }
    func write64(address: UInt64, value: UInt64) {}
    func write32(address: UInt64, value: UInt32) {}
    func currentKernelBase() -> UInt64 { 0 }
    func currentProcessAddress() -> UInt64 { 0 }
    func currentTaskAddress() -> UInt64 { 0 }
}

nonisolated final class TestFile: @unchecked Sendable {
    let folder: URL
    let file: URL
    let original: Data
    let lease = Lease()
    let engine: Engine
    let backup: EagleLaunchdConfigurationBackup
    let snapshot: EagleLaraLaunchdConfigurationSnapshot
    init(data: Data? = nil, backupRootIsFile: Bool = false) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("eagle-launchd-test-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("disabled.plist")
        original = data ?? TestFile.padded(["other.flag": true, "other.nested": ["keep": "value", "number": 42]])
        try! original.write(to: file)
        engine = Engine(file: file, lease: lease)
        let root = folder.appendingPathComponent("backups")
        if backupRootIsFile { try! Data([1]).write(to: root) }
        backup = .init(root: root, machine: "iPhone14,3", build: "24B119")
        let nativeLease = lease
        snapshot = .init(engine: engine, nativeGeneration: nativeLease.generation,
                         begin: { nativeLease.begin($0) }, end: { nativeLease.end() }, backup: backup)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    static func padded(_ dictionary: [String: Any]) -> Data {
        var data = try! PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        precondition(data.count < 8192)
        data.append(Data(repeating: 0x0a, count: 8192 - data.count))
        return data
    }
    func current() -> Data { try! Data(contentsOf: file) }
    func dictionary() -> [String: Any] { EagleLaunchdConfigurationFileTransaction.dictionary(current())! }
    func assertBalanced() { precondition(lease.depth == 0 && lease.begins == lease.ends) }
}

nonisolated final class ExternalEdit: @unchecked Sendable {
    let file: TestFile
    let external: Data
    var reads = 0
    var writes = 0
    init() {
        file = TestFile()
        external = TestFile.padded(["other.flag": false, "external.edit": "preserve"])
    }
    func read() -> Data? {
        reads += 1
        if reads == 2 { try! external.write(to: file.file) }
        return file.current()
    }
    func write(_ data: Data) -> Bool { writes += 1; try! data.write(to: file.file); return true }
}

@main struct Checks {
    @MainActor static func main() {
        let otaLabels = EagleLaunchdConfigurationFileTransaction.otaLabels
        let stLabels = EagleLaunchdConfigurationFileTransaction.screenTimeLabels
        precondition(otaLabels == ["com.apple.mobile.softwareupdated", "com.apple.OTATaskingAgent", "com.apple.softwareupdateservicesd", "com.apple.mobile.NRDUpdated"])
        precondition(stLabels == ["com.apple.ScreenTimeAgent", "com.apple.UsageTrackingAgent", "com.apple.homed", "com.apple.familycircled"])
        let manager = EagleAccessManager()
        manager.preparedEngineIdentifier = "terminus"
        precondition(!EagleOTASettingsAccess.selected(manager: manager).setDisabled(true))
        precondition(!EagleScreenTimeSettingsAccess.selected(manager: manager).disable(true, true, false, false))
        manager.preparedEngineIdentifier = "lara"
        precondition(EagleOTASettingsAccess.selected(manager: manager).readConfiguration() == nil)
        precondition(!EagleScreenTimeSettingsAccess.selected(manager: manager).enable())
        precondition(darkSwordCalls == 0)

        let file = TestFile()
        manager.snapshot = file.snapshot
        let ota = EagleOTASettingsAccess.selected(manager: manager)
        let screenTime = EagleScreenTimeSettingsAccess.selected(manager: manager)
        precondition(ota.usesLaraConfigurationFiles && screenTime.usesLaraConfigurationFiles)
        precondition(ota.readConfiguration() == .configuredEnabled)
        precondition(screenTime.readBackupState() == .notFound)
        precondition(ota.setDisabled(true) && ota.readConfiguration() == .configuredDisabled)
        precondition(file.current().count == file.original.count)
        precondition(file.dictionary()["other.flag"] as? Bool == true)
        precondition((file.dictionary()["other.nested"] as? [String: Any])?["keep"] as? String == "value")
        precondition(screenTime.readBackupState() == .found)
        let backupDirectory = file.backup.root.appendingPathComponent("iPhone14,3-24B119")
        let backups = try! FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)
        precondition(backups.count == 1 && (try! Data(contentsOf: backups[0])) == file.original)
        let anotherBuild = EagleLaunchdConfigurationBackup(root: file.backup.root, machine: "iPhone14,3", build: "other")
        precondition(anotherBuild.state() == .notFound)
        precondition(ota.setDisabled(false))
        precondition(otaLabels.allSatisfy { file.dictionary()[$0] == nil })
        file.assertBalanced()

        // Every Screen Time selection changes only its selected allowlisted keys.
        for mask in 0..<16 {
            let candidate = TestFile()
            manager.snapshot = candidate.snapshot
            let access = EagleScreenTimeSettingsAccess.selected(manager: manager)
            let flags = (0..<4).map { mask & (1 << $0) != 0 }
            precondition(access.disable(flags[0], flags[1], flags[2], flags[3]) == (mask != 0))
            for index in 0..<4 {
                precondition((candidate.dictionary()[stLabels[index]] as? Bool == true) == flags[index])
            }
            precondition(access.enable())
            precondition(stLabels.allSatisfy { candidate.dictionary()[$0] == nil })
            candidate.assertBalanced()
        }
        // A captured snapshot cannot operate after native generation changes.
        let stale = TestFile()
        stale.lease.generation += 1
        precondition(stale.snapshot.readConfiguration(labels: otaLabels) == nil)
        precondition(!stale.snapshot.setDisabled(true, labels: otaLabels))
        precondition(stale.engine.reads == 0 && stale.engine.writes == 0)
        for invalid in ["profile", "vfs", "provider"] {
            let candidate = TestFile()
            if invalid == "profile" { candidate.engine.compatible = false }
            if invalid == "vfs" { candidate.engine.vfs = false }
            if invalid == "provider" { candidate.engine.identifier = "darksword" }
            precondition(!candidate.snapshot.setDisabled(true, labels: otaLabels))
            precondition(candidate.engine.writes == 0 && candidate.current() == candidate.original)
            candidate.assertBalanced()
        }
        let noBackup = TestFile(backupRootIsFile: true)
        precondition(!noBackup.snapshot.setDisabled(true, labels: otaLabels))
        precondition(noBackup.engine.writes == 0 && noBackup.current() == noBackup.original)
        let shortRead = TestFile()
        shortRead.engine.shortRead = true
        precondition(!shortRead.snapshot.setDisabled(true, labels: otaLabels))
        precondition(shortRead.engine.writes == 0 && shortRead.current() == shortRead.original)
        let race = ExternalEdit()
        precondition(EagleLaunchdConfigurationFileTransaction.apply(
            labels: otaLabels, disabled: true,
            io: .init(readComplete: { race.read() }, writeComplete: { race.write($0) },
                      persistBackup: { race.file.backup.persist($0) })
        ) == .rejected)
        precondition(race.writes == 0 && race.file.current() == race.external,
                     "A configuration changed since backup must remain untouched")
        for reportSuccess in [false, true] {
            let candidate = TestFile()
            candidate.engine.partialNext = !reportSuccess
            candidate.engine.corruptNext = reportSuccess
            precondition(!candidate.snapshot.setDisabled(true, labels: otaLabels))
            precondition(candidate.engine.writes == 2 && candidate.current() == candidate.original)
            precondition(candidate.snapshot.readBackupState() == .found)
            candidate.assertBalanced()
        }
        let failedRollback = TestFile()
        failedRollback.engine.partialNext = true
        failedRollback.engine.rejectRollback = true
        precondition(!failedRollback.snapshot.setDisabled(true, labels: otaLabels))
        precondition(failedRollback.current() != failedRollback.original)
        precondition(failedRollback.snapshot.readBackupState() == .found)
        failedRollback.assertBalanced()

        for invalid in [Data("not a plist".utf8), Data(),
                        try! PropertyListSerialization.data(fromPropertyList: ["array"], format: .xml, options: 0),
                        Data(repeating: 0x20, count: 16 * 1024 * 1024 + 1)] {
            let candidate = TestFile(data: invalid)
            precondition(!candidate.snapshot.setDisabled(true, labels: otaLabels))
            precondition(candidate.engine.writes == 0)
        }
        precondition(!file.snapshot.setDisabled(true, labels: ["com.apple.not.allowed"]))
        precondition(!file.snapshot.setDisabled(true, labels: [otaLabels[0], otaLabels[0]]))
        let binary = try! PropertyListSerialization.data(fromPropertyList: [otaLabels[0]: false, "other": "value"], format: .binary, options: 0)
        let exact = EagleLaunchdConfigurationFileTransaction.replacement(binary, labels: [otaLabels[0]], disabled: true)!
        precondition(exact.count == binary.count && EagleLaunchdConfigurationFileTransaction.dictionary(exact)?[otaLabels[0]] as? Bool == true)
        let smallBinary = try! PropertyListSerialization.data(fromPropertyList: ["other": "value"], format: .binary, options: 0)
        precondition(EagleLaunchdConfigurationFileTransaction.replacement(smallBinary, labels: otaLabels, disabled: true) == nil)
        precondition(EagleLaunchdConfigurationFileTransaction.replacement(exact, labels: [otaLabels[0]], disabled: false) == nil,
                     "A shorter binary plist must not receive invalid trailing padding")
        precondition(darkSwordCalls == 0)
        manager.preparedEngineIdentifier = "darksword"
        precondition(!EagleOTASettingsAccess.selected(manager: manager).usesLaraConfigurationFiles)
        precondition(EagleOTASettingsAccess.selected(manager: manager).setDisabled(true))
        precondition(EagleScreenTimeSettingsAccess.selected(manager: manager).enable())
        precondition(darkSwordCalls == 2)
        print("PASS: selected provider isolation, exact labels/16 selections, full lease/readback, durable per-target backups, stale generation rejection, XML/binary validity, size/schema bounds and verified rollback using temporary files")
    }
}
'''

def main():
    manager = (ROOT / 'EagleSources/classes/EagleAccessManager.swift').read_text()
    method = manager.split('func laraLaunchdConfigurationSnapshot()', 1)[1].split('\n    func installPrepareAttempt', 1)[0]
    for guard in ['dsready, hasOffsets, vfsready, sbxready', 'prepareEngine.identifier == "lara"',
                  'route.engineID == prepareEngine.identifier', 'route.scope == .fullPrepare',
                  'eagle_rc_lease_snapshot_generation', 'eagle_rc_lease_begin_operation_if_generation']:
        assert guard in method, guard
    selected = (ROOT / 'EagleSources/EagleServices/System/EagleSelectedLaunchdSettingsAccess.swift').read_text()
    assert 'preparedEngineIdentifier == "darksword" { return .live }' in selected
    for forbidden in ['ota_set_disabled(', 'screentime_disable(', 'screentime_enable(', 'RemoteCall(']:
        assert forbidden not in selected
    with tempfile.TemporaryDirectory(prefix='eagle-lara-launchd-') as directory:
        path = Path(directory)
        source = path / 'Check.swift'
        source.write_text(FIXTURE)
        binary = path / 'verify'
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library',
                        '-default-isolation', 'MainActor', '-strict-concurrency=complete', '-warnings-as-errors',
                        *(str(ROOT / 'EagleSources' / s) for s in SOURCES), str(source), '-o', str(binary)],
                       check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)

if __name__ == '__main__':
    main()
