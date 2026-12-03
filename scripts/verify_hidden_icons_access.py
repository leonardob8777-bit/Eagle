#!/usr/bin/env python3
"""Check Hidden Icons preference transaction and fail-closed database rebuild."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/ShowHiddenIconsView.swift")).read_text()
service = (root / app_source_path("EagleServices/Preferences/EagleHiddenIconsAccess.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
require_no_manager_dependency(view[:view.index("#Preview")])
assert 'ShowHiddenIconsView(access: .legacy(manager: mgr))' in host
assert 'EagleVerifiedFileTransaction.run(' in service
assert 'force: true' not in service
assert '!access.canSafelyRebuildApplicationStateDatabase' in view
assert 'guard access.canSafelyRebuildApplicationStateDatabase else' in view
assert 'overwrite(path, Data(), true)' not in service
for suffix in ("", "-wal", "-shm"):
    assert f'"/var/mobile/Library/FrontBoard/applicationState.db{suffix}"' in service
print("PASS: Hidden Icons verified preference and disabled unverified DB clear", flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, Data, Bool)] = []
    var result = (ok: true, message: "recorded")
    var partialNext = false
    var remotePath: String?
    var remoteData: Data?
    var remoteSizeOffset: Int64 = 0
    func vfssize(path: String) -> Int64 {
        path == remotePath ? (remoteData.map { Int64($0.count) + remoteSizeOffset } ?? -1) : -1
    }
    func vfsread(path: String, maxSize: Int) -> Data? {
        path == remotePath ? remoteData : nil
    }
    func overwriteFile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
        guard result.ok else { return result }
        let bytes = partialNext ? Data("partial".utf8) : data
        partialNext = false
        if target == remotePath { remoteData = bytes }
        else { try? bytes.write(to: URL(fileURLWithPath: target)) }
        return result
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let plist = root.appendingPathComponent("GlobalPreferences.plist")
        let original: [String: Any] = ["SBIconVisibility": true, "Unrelated": Data([1, 2])]
        let originalBytes = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        try originalBytes.write(to: plist)
        let dbPaths = ["applicationState.db", "applicationState.db-wal", "applicationState.db-shm"]
            .map { root.appendingPathComponent($0).path }
        for path in dbPaths { try Data("database".utf8).write(to: URL(fileURLWithPath: path)) }
        let targets = EagleHiddenIconsTargets(
            preferencePath: plist.path, preferenceKey: "SBIconVisibility", databasePaths: dbPaths)
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleHiddenIconsAccess.legacy(manager: manager, targets: targets)
        require(!access.isReady && !access.canSafelyRebuildApplicationStateDatabase && manager.writes.isEmpty,
                "Construction is read-only and DB clear is unavailable")
        require(access.objectWillChange === manager.objectWillChange, "Observation forwarded")
        manager.sbxready = true
        require(access.isReady, "Sandbox readiness observed live")
        manager.sbxready = false
        manager.vfsready = true
        require(access.isReady, "VFS readiness observed live")
        let read = access.getVisibilityPreference()
        require(read.ok && read.value as? Bool == true, "Original visibility read")
        require(access.setVisibilityPreference(true).ok && manager.writes.isEmpty,
                "Already enabled is a no-op")
        let removed = access.setVisibilityPreference(false)
        require(removed.ok && manager.writes.count == 1 && manager.writes[0].2,
                "Removal uses one verified VFS-fallback write")
        require(access.getVisibilityPreference().value == nil, "Removal readback")
        require(access.setVisibilityPreference(false).ok && manager.writes.count == 1,
                "Already removed is a no-op")
        let afterRemoval = try Data(contentsOf: plist)
        let changed = try PropertyListSerialization.propertyList(from: afterRemoval, options: [], format: nil) as! [String: Any]
        require(changed["Unrelated"] as? Data == Data([1, 2]), "Unrelated preference preserved")
        let added = access.setVisibilityPreference(true)
        require(added.ok && access.getVisibilityPreference().value as? Bool == true,
                "Enabled value readback")
        let beforeFault = try Data(contentsOf: plist)
        manager.partialNext = true
        let partial = access.setVisibilityPreference(false)
        let afterPartial = try Data(contentsOf: plist)
        require(!partial.ok && partial.message.contains("restored") &&
                afterPartial == beforeFault,
                "Partial write recovers immediately previous plist")
        manager.result = (false, "denied")
        let denied = access.setVisibilityPreference(false)
        let afterDenied = try Data(contentsOf: plist)
        require(!denied.ok && afterDenied == beforeFault,
                "Rejected write leaves original intact")
        let beforeDatabaseCalls = manager.writes.count
        let blocked = access.clearApplicationStateDatabase()
        require(blocked.count == 3 && blocked.allSatisfy { !$0.result.ok } &&
                manager.writes.count == beforeDatabaseCalls,
                "DB rebuild cannot reach writer")
        for path in dbPaths {
            require(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("database".utf8),
                    "Database fixture remains intact")
        }
        try Data("broken".utf8).write(to: plist)
        let beforeInvalid = manager.writes.count
        require(!access.setVisibilityPreference(true).ok && manager.writes.count == beforeInvalid,
                "Invalid original plist rejected before write")
        for wrongValue in ["unexpected" as Any, 1 as Any] {
            let wrongType: [String: Any] = ["SBIconVisibility": wrongValue, "Unrelated": Data([1, 2])]
            let wrongBytes = try PropertyListSerialization.data(fromPropertyList: wrongType, format: .binary, options: 0)
            try wrongBytes.write(to: plist)
            let afterWrongType = try Data(contentsOf: plist)
            require(!access.getVisibilityPreference().ok && !access.setVisibilityPreference(true).ok &&
                    manager.writes.count == beforeInvalid && afterWrongType == wrongBytes,
                    "Unexpected preference type remains untouched")
        }
        try originalBytes.write(to: plist)
        let remote = EagleAccessManager()
        remote.remotePath = root.appendingPathComponent("remote.plist").path
        remote.remoteData = originalBytes
        let remoteTargets = EagleHiddenIconsTargets(
            preferencePath: remote.remotePath!, preferenceKey: "SBIconVisibility", databasePaths: dbPaths)
        let remoteAccess = EagleHiddenIconsAccess.legacy(manager: remote, targets: remoteTargets)
        require(remoteAccess.setVisibilityPreference(false).ok && remote.writes.count == 1 &&
                remote.writes[0].2 && remoteAccess.getVisibilityPreference().value == nil,
                "Complete VFS fallback preserves unrelated preferences")
        remote.remoteSizeOffset = 1
        require(!remoteAccess.getVisibilityPreference().ok && !remoteAccess.setVisibilityPreference(true).ok &&
                remote.writes.count == 1,
                "Inconsistent VFS size cannot authorize a write")
        require(other.writes.isEmpty, "Unrelated manager isolated")
        print("PASS: preference readback, recovery, VFS fallback, invalid input and blocked DB clear")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-hidden-icons-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Files/EagleVerifiedFileTransaction.swift")),
        str(root / app_source_path("EagleServices/Preferences/EagleHiddenIconsAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
