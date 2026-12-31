#!/usr/bin/env python3
"""Verify MobileGestalt's full read, verified cache write and reset order."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import require_no_manager_dependency

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/mobilegestalt/GestaltView.swift")).read_text()
access = (root / app_source_path("EagleServices/Preferences/EagleMobileGestaltAccess.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert view.count("access.writeVerifiedCache(") == 2
assert view.count("access.readCompleteCache(") == 2
assert "if restoreGestalt() {" in view
assert "let failures = resetnugget()" in view
assert "Reset incomplete" in view
assert "if !result.ok { failures.append(" in view
binding = view[view.index("private func nuggetbinding(") : view.index("private func resetnugget()")]
assert "force: enabled" in binding
assert binding.index('if key == "SBSuppressDynamicIslandCompletely"') < binding.index("access.setVerifiedIslandSuppression(")
assert binding.index("access.setPreference(") < binding.index("if result.ok {") < binding.index("nuggetValues[key] = enabled")
reset = view[view.index("private func resetnugget()") :]
assert "force: false" in reset and "force: true" not in reset
assert "access.setVerifiedIslandSuppression(" in reset
assert "access.writeCache(path: mgCurrentPath" not in view
assert "EagleVerifiedFileTransaction.run(" in access
assert 'GestaltView(access: .legacy(manager: mgr))' in host
require_no_manager_dependency(view[:view.index("#Preview")])
print("PASS: MobileGestalt cache verification and reset order", flush=True)

swift = r'''
import Foundation
nonisolated struct UnusedVFS: EagleVFSReadAccess {
    func listDirectory(path: String) -> EagleVFSListResult { fatalError("No generic VFS reads") }
    func readFile(path: String, maxSize: Int) -> Data? { fatalError("No generic VFS reads") }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { fatalError("No generic VFS reads") }
    func fileSize(path: String) -> Int64 { fatalError("No generic VFS reads") }
}
nonisolated enum EagleSandboxFileWriter {
    static func isUnsafeTargetFailure(_ result: (ok: Bool, message: String)) -> Bool {
        !result.ok && result.message.hasPrefix("unsafe target:")
    }
    static func knownUnsafeTarget(path: String) -> Bool { false }
}
@MainActor final class EagleAccessManager {
    var sbxready = true
    var writes: [(String, Data, Bool)] = []
    var restarts = 0
    var result = (ok: true, message: "recorded")
    var writeToDisk = false
    var partialNext = false
    var dropRecoveryAfterPartial = false
    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        .init(engine: UnusedVFS(), isVFSReady: false,
              nativeReservation: .init(generation: 1, begin: { $0 == 1 }, end: {}))
    }
    func overwriteFile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
        if writeToDisk && result.ok {
            let bytes = partialNext ? Data("part".utf8) : data
            if partialNext && dropRecoveryAfterPartial {
                writeToDisk = false
                dropRecoveryAfterPartial = false
            }
            partialNext = false
            try? bytes.write(to: URL(fileURLWithPath: target))
        }
        return result
    }
    func respring() { restarts += 1 }
}
func require(_ condition: Bool, _ message: String) {
    precondition(condition, message)
}
@main struct Tests {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let local = folder.appendingPathComponent("preferences.plist")
        let missing = folder.appendingPathComponent("missing.plist")
        let original: [String: Any] = ["keep": Data([1, 2]), "enabled": true, "nested": ["integer": 7]]
        let originalBytes = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        try originalBytes.write(to: local)
        let manager = EagleAccessManager()
        let unrelated = EagleAccessManager()
        let access = EagleMobileGestaltAccess.legacy(manager: manager)
        require(manager.writes.isEmpty && manager.restarts == 0, "Composition must have no side effects")
        let read = access.getPreference(path: local.path, key: "enabled")
        require(read.ok && (read.value as? Bool) == true, "Preference read")
        require(!access.getPreference(path: local.path, key: "absent").ok, "Missing key")
        require(!access.getPreference(path: missing.path, key: "enabled").ok, "Missing file")
        require(manager.writes.isEmpty && manager.restarts == 0, "Reads must not write or restart")
        let payload = Data([3, 4, 5])
        let result = access.writeCache(path: missing.path, data: payload)
        require(result.ok && result.message == "recorded", "Native write result")
        require(manager.writes.count == 1 && manager.writes[0].0 == missing.path && manager.writes[0].1 == payload && !manager.writes[0].2, "Cache must disable VFS fallback and preserve path/data")
        manager.result = (false, "denied")
        let denied = access.writeCache(path: local.path, data: payload)
        require(!denied.ok && denied.message == "denied" && !manager.writes[1].2, "Cache denial preserved")
        manager.result = (true, "recorded")
        let set = access.setPreference(path: local.path, key: ("enabled", false), force: true)
        require(set.ok, "Preference write")
        let write = manager.writes.last!
        require(write.0 == local.path && write.2, "Ancillary preference must retain VFS fallback")
        let changed = try PropertyListSerialization.propertyList(from: write.1, options: [], format: nil) as! [String: Any]
        require((changed["enabled"] as? Bool) == false && (changed["keep"] as? Data) == Data([1, 2]), "Preserve unedited keys and types")
        require((changed["nested"] as? [String: Int]) == ["integer": 7], "Preserve nested keys")
        _ = access.setPreference(path: local.path, key: ("enabled", nil), force: true)
        let removed = try PropertyListSerialization.propertyList(from: manager.writes.last!.1, options: [], format: nil) as! [String: Any]
        require(removed["enabled"] == nil && removed["keep"] != nil, "Nil removes only requested preference")
        let count = manager.writes.count
        require(!access.setPreference(path: missing.path, key: ("new", true)).ok && manager.writes.count == count, "Missing file without force must not reach writer")
        require(access.setPreference(path: missing.path, key: ("new", true), force: true).ok, "Force behavior retained")
        require(manager.writes.last!.2, "Force must preserve fallback")
        manager.result = (false, "denied")
        let failedPreference = access.setPreference(path: local.path, key: ("enabled", true))
        require(!failedPreference.ok && failedPreference.message == "overwrite failed: denied", "Preference failure result")
        require(manager.restarts == 0, "No automatic respring after success or failure")
        access.respring()
        require(manager.restarts == 1 && unrelated.restarts == 0 && unrelated.writes.isEmpty, "Explicit respring uses supplied manager only")
        manager.result = (true, "recorded")
        manager.writeToDisk = true
        manager.partialNext = true
        let partial = access.writeVerifiedCache(
            path: local.path, previous: originalBytes,
            desired: Data("next".utf8), maximumSize: 16 * 1024 * 1024
        )
        require(partial == .recovered && (try! Data(contentsOf: local)) == originalBytes,
                "Partial MobileGestalt write must recover previous bytes")
        let verified = access.writeVerifiedCache(
            path: local.path, previous: originalBytes,
            desired: Data("next".utf8), maximumSize: 16 * 1024 * 1024
        )
        require(verified == .applied && (try! Data(contentsOf: local)) == Data("next".utf8),
                "MobileGestalt readback confirms written bytes")
        let restored = access.writeVerifiedCache(
            path: local.path, previous: Data("next".utf8),
            desired: originalBytes, maximumSize: 16 * 1024 * 1024
        )
        require(restored == .applied, "Verified cache restoration")
        require(try Data(contentsOf: local) == originalBytes, "Fake writes must not modify fixture")
        require(!FileManager.default.fileExists(atPath: missing.path), "No real system writes")
        let islandKey = "SBSuppressDynamicIslandCompletely"
        let islandEnabled = access.setVerifiedIslandSuppression(path: local.path, enabled: true)
        require(islandEnabled.ok, "Island preference must be read back")
        let applied = try PropertyListSerialization.propertyList(from: Data(contentsOf: local), options: [], format: nil) as! [String: Any]
        require((applied[islandKey] as? Bool) == true && applied["keep"] != nil,
                "Island write must preserve unrelated preferences")
        let islandDisabled = access.setVerifiedIslandSuppression(path: local.path, enabled: false)
        let bytesAfterDisable = try Data(contentsOf: local)
        let resetPlist = try PropertyListSerialization.propertyList(from: bytesAfterDisable, options: [], format: nil) as! [String: Any]
        require(islandDisabled.ok && resetPlist[islandKey] == nil && resetPlist["keep"] != nil &&
                (resetPlist["nested"] as? [String: Int]) == ["integer": 7],
                "Island reset must remove only its key and preserve unrelated values")

        manager.writeToDisk = false
        let acceptedNoOp = access.setVerifiedIslandSuppression(path: local.path, enabled: true)
        let bytesAfterNoOp = try Data(contentsOf: local)
        require(!acceptedNoOp.ok && bytesAfterNoOp == bytesAfterDisable,
                "Accepted but ineffective write must not report success")
        manager.writeToDisk = true
        manager.partialNext = true
        let partialIsland = access.setVerifiedIslandSuppression(path: local.path, enabled: true)
        let bytesAfterRecovery = try Data(contentsOf: local)
        require(!partialIsland.ok && partialIsland.message.contains("restored") &&
                bytesAfterRecovery == bytesAfterDisable,
                "Partial Island write must restore exact original plist bytes")

        manager.partialNext = true
        manager.dropRecoveryAfterPartial = true
        let lostRecovery = access.setVerifiedIslandSuppression(path: local.path, enabled: true)
        require(!lostRecovery.ok && lostRecovery.message.contains("could not be verified"),
                "Failed rollback must be reported as unverified")
        try bytesAfterDisable.write(to: local)
        manager.writeToDisk = true

        let malformedURL = folder.appendingPathComponent("malformed.plist")
        let malformed = try PropertyListSerialization.data(
            fromPropertyList: [islandKey: 1], format: .binary, options: 0)
        try malformed.write(to: malformedURL)
        let writesBeforeMalformed = manager.writes.count
        require(!access.setVerifiedIslandSuppression(path: malformedURL.path, enabled: true).ok &&
                manager.writes.count == writesBeforeMalformed,
                "Non-Boolean Island value must fail before writing")

        let writesBeforeMissing = manager.writes.count
        require(access.setVerifiedIslandSuppression(path: missing.path, enabled: false).ok &&
                manager.writes.count == writesBeforeMissing,
                "Reset of absent Island domain must be a no-op")
        manager.writeToDisk = false
        require(!access.setVerifiedIslandSuppression(path: missing.path, enabled: true).ok &&
                !FileManager.default.fileExists(atPath: missing.path),
                "Accepted but absent new domain must not report success")
        manager.writeToDisk = true
        require(access.setVerifiedIslandSuppression(path: missing.path, enabled: true).ok,
                "New Island domain remains creatable with exact readback")
        print("PASS: injected manager, cache/fallback separation, preference preservation/removal/force, failure forwarding and explicit-only respring")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-mobilegestalt-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Access/EagleVFSReadAccess.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSWriteAccess.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileBrowserReadReservation.swift")),
        str(root / app_source_path("EagleServices/Files/EagleFileBrowserReadWorker.swift")),
        str(root / app_source_path("EagleServices/Files/EagleVerifiedFileTransaction.swift")),
        str(root / app_source_path("EagleServices/Preferences/EaglePropertyListService.swift")),
        str(root / app_source_path("EagleServices/Preferences/EagleMobileGestaltAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
