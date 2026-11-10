#!/usr/bin/env python3
"""Check Hidden Icons access without clearing a SpringBoard database."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
reference = "3ce1850"
view_path = "lara/views/tweaks/ShowHiddenIconsView.swift"
before = subprocess.check_output(["git", "show", f"{reference}:{view_path}"], cwd=root, text=True)
substitutions = [
    ("@ObservedObject var mgr: laramgr", "@ObservedObject var access: EagleHiddenIconsAccess", 1),
    ("mgr.sbxready || mgr.vfsready", "access.isReady", 1),
    ("mgr.getplistvalue(path: path, key: key)", "access.getPreference(path: path, key: key)", 1),
    ("mgr.setplistvalue(", "access.setPreference(", 1),
    ("mgr.lara_overwritefile(target: dbPath, data: Data())", "access.clearApplicationStateFile(path: dbPath)", 1),
    ("ShowHiddenIconsView(mgr: laramgr.shared)", "ShowHiddenIconsView(access: .legacy(manager: laramgr.shared))", 1),
]
for old, new, count in substitutions:
    assert before.count(old) == count, old
    before = before.replace(old, new)
current = (root / view_path).read_text()
assert current == before, "Hidden Icons UI, confirmation, paths or error handling changed"
assert "laramgr" not in current[:current.index("#Preview")]
host_path = "lara/views/tweaks/TweaksView.swift"
host = subprocess.check_output(["git", "show", f"{reference}:{host_path}"], cwd=root, text=True)
old = 'ShowHiddenIconsView(mgr: mgr)'
new = 'ShowHiddenIconsView(access: .legacy(manager: mgr))'
assert host.count(old) == 1
assert host.replace(old, new) == (root / host_path).read_text(), "Hidden Icons host gate changed"
assert current.count('"/var/mobile/Library/FrontBoard/applicationState.db"') == 1
assert current.count('"/var/mobile/Library/FrontBoard/applicationState.db-wal"') == 1
assert current.count('"/var/mobile/Library/FrontBoard/applicationState.db-shm"') == 1
print("PASS: exact Hidden Icons screen/host parity outside access substitutions", flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class laramgr: ObservableObject {
    @Published var sbxready = false
    @Published var vfsready = false
    var writes: [(String, Data, Bool)] = []
    var result = (ok: true, message: "recorded")
    func lara_overwritefile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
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
        let manager = laramgr()
        let unrelated = laramgr()
        let access = EagleHiddenIconsAccess.legacy(manager: manager)
        require(!access.isReady && manager.writes.isEmpty, "Construction must not write or claim readiness")
        require(access.objectWillChange === manager.objectWillChange, "Existing observation publisher forwarded")
        manager.sbxready = true
        require(access.isReady, "Sandbox readiness observed live")
        manager.sbxready = false
        manager.vfsready = true
        require(access.isReady, "VFS readiness observed live")
        manager.vfsready = false
        require(!access.isReady, "Readiness can fall")
        let read = access.getPreference(path: plist.path, key: "SBIconVisibility")
        require(read.ok && read.value as? Bool == true && manager.writes.isEmpty, "Preference read does not write")
        let removed = access.setPreference(path: plist.path, key: ("SBIconVisibility", nil), force: true)
        require(removed.ok && manager.writes.count == 1, "Preference removal reaches writer once")
        require(manager.writes[0].0 == plist.path && manager.writes[0].2, "Preference keeps VFS fallback")
        let changed = try PropertyListSerialization.propertyList(from: manager.writes[0].1, options: [], format: nil) as! [String: Any]
        require(changed["SBIconVisibility"] == nil && changed["Unrelated"] as? Data == Data([1, 2]),
                "Removal preserves other values")
        let added = access.setPreference(path: plist.path, key: ("SBIconVisibility", true), force: true)
        require(added.ok && manager.writes.count == 2, "Enable value forwarded")
        let enabled = try PropertyListSerialization.propertyList(from: manager.writes[1].1, options: [], format: nil) as! [String: Any]
        require(enabled["SBIconVisibility"] as? Bool == true, "Enable writes true")
        let dbPath = root.appendingPathComponent("applicationState.db").path
        require(manager.writes.count == 2, "Database is never cleared automatically")
        let cleared = access.clearApplicationStateFile(path: dbPath)
        require(cleared.ok && manager.writes.count == 3, "Explicit database clear forwards one write")
        require(manager.writes[2].0 == dbPath && manager.writes[2].1.isEmpty && manager.writes[2].2,
                "Database clear forwards exact path, zero bytes and fallback")
        manager.result = (false, "denied")
        let denied = access.clearApplicationStateFile(path: dbPath)
        require(!denied.ok && denied.message == "denied" && manager.writes.count == 4,
                "Database clear failure forwarded without retry")
        require(unrelated.writes.isEmpty, "Supplied manager isolated")
        let unchanged = try Data(contentsOf: plist)
        require(unchanged == originalBytes && !FileManager.default.fileExists(atPath: dbPath),
                "Fake writer never changes temporary files")
        print("PASS: live readiness, plist preservation, VFS policy, explicit-only DB clear and failure forwarding")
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
        str(root / "lara/EagleServices/Preferences/EaglePropertyListService.swift"),
        str(root / "lara/EagleServices/Preferences/EagleHiddenIconsAccess.swift"),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
