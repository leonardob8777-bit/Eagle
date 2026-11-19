#!/usr/bin/env python3
"""Check Hidden Icons access without clearing a SpringBoard database."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from manager_name_test_support import require_no_manager_dependency

from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = "441e208"
view_path = app_source_path("views/tweaks/ShowHiddenIconsView.swift")
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/ShowHiddenIconsView.swift"], cwd=root, text=True)
substitutions = [
    ('    private let key = "SBIconVisibility"\n    private let path = fileloc.globalprefs.rawValue\n\n', '', 1),
    ('access.getPreference(path: path, key: key)', 'access.getVisibilityPreference()', 1),
    ('access.setPreference(\n            path: path,\n            key: (key, enabled ? true : nil),\n            force: true\n        )', 'access.setVisibilityPreference(enabled)', 1),
    ('        let dbPaths = [\n            "/var/mobile/Library/FrontBoard/applicationState.db",\n            "/var/mobile/Library/FrontBoard/applicationState.db-wal",\n            "/var/mobile/Library/FrontBoard/applicationState.db-shm",\n        ]\n\n', '', 1),
    ('for dbPath in dbPaths {\n            let result = access.clearApplicationStateFile(path: dbPath)',
     'for (dbPath, result) in access.clearApplicationStateDatabase() {', 1),
]
for old, new, count in substitutions:
    assert before.count(old) == count, old
    before = before.replace(old, new)
current = (root / view_path).read_text()
assert project_previous_manager_name(current) == before, "Hidden Icons UI, confirmation or error handling changed"
require_no_manager_dependency(current[:current.index("#Preview")])
host_path = app_source_path("views/tweaks/TweaksView.swift")
host = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
host = host.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
host = host.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
host = host.replace("CustomView(mgr: mgr)", "CustomView(access: .legacy(manager: mgr))")
host = host.replace("SystemColor(mgr: mgr)", "SystemColor(access: .legacy(manager: mgr))")
# Account for the independently verified OTA and Screen Time constructor cuts.
host = host.replace("OTAView(mgr: mgr)", "OTAView(access: .live)")
host = host.replace("ScreenTimeView(mgr: mgr)", "ScreenTimeView(access: .live)")
assert host.count('ShowHiddenIconsView(access: .legacy(manager: mgr))') == 1
assert normalize_tweaks_host(host) == project_previous_manager_name((root / host_path).read_text()), "Hidden Icons host gate changed"
service = (root / app_source_path("EagleServices/Preferences/EagleHiddenIconsAccess.swift")).read_text()
assert 'fileloc' not in current and 'fileloc' not in service
assert '"/var/Managed Preferences/mobile/.GlobalPreferences.plist"' in service
for suffix in ("", "-wal", "-shm"):
    assert f'"/var/mobile/Library/FrontBoard/applicationState.db{suffix}"' in service
print("PASS: exact Hidden Icons screen/host parity outside Eagle target substitutions", flush=True)

swift = r'''
import Combine
import Foundation
@MainActor final class EagleAccessManager: ObservableObject {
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
        let manager = EagleAccessManager()
        let unrelated = EagleAccessManager()
        let dbPaths = ["applicationState.db", "applicationState.db-wal", "applicationState.db-shm"]
            .map { root.appendingPathComponent($0).path }
        let targets = EagleHiddenIconsTargets(
            preferencePath: plist.path, preferenceKey: "SBIconVisibility", databasePaths: dbPaths)
        let access = EagleHiddenIconsAccess.legacy(manager: manager, targets: targets)
        let live = EagleHiddenIconsTargets.live
        require(live.preferencePath == "/var/Managed Preferences/mobile/.GlobalPreferences.plist" &&
                live.preferenceKey == "SBIconVisibility", "Live preference target preserved")
        require(live.databasePaths == [
            "/var/mobile/Library/FrontBoard/applicationState.db",
            "/var/mobile/Library/FrontBoard/applicationState.db-wal",
            "/var/mobile/Library/FrontBoard/applicationState.db-shm",
        ], "Live DB targets and order preserved")
        require(!access.isReady && manager.writes.isEmpty, "Construction must not write or claim readiness")
        require(access.objectWillChange === manager.objectWillChange, "Existing observation publisher forwarded")
        manager.sbxready = true
        require(access.isReady, "Sandbox readiness observed live")
        manager.sbxready = false
        manager.vfsready = true
        require(access.isReady, "VFS readiness observed live")
        manager.vfsready = false
        require(!access.isReady, "Readiness can fall")
        let read = access.getVisibilityPreference()
        require(read.ok && read.value as? Bool == true && manager.writes.isEmpty, "Preference read does not write")
        let removed = access.setVisibilityPreference(false)
        require(removed.ok && manager.writes.count == 1, "Preference removal reaches writer once")
        require(manager.writes[0].0 == plist.path && manager.writes[0].2, "Preference keeps VFS fallback")
        let changed = try PropertyListSerialization.propertyList(from: manager.writes[0].1, options: [], format: nil) as! [String: Any]
        require(changed["SBIconVisibility"] == nil && changed["Unrelated"] as? Data == Data([1, 2]),
                "Removal preserves other values")
        let added = access.setVisibilityPreference(true)
        require(added.ok && manager.writes.count == 2, "Enable value forwarded")
        let enabled = try PropertyListSerialization.propertyList(from: manager.writes[1].1, options: [], format: nil) as! [String: Any]
        require(enabled["SBIconVisibility"] as? Bool == true, "Enable writes true")
        require(manager.writes.count == 2, "Database is never cleared automatically")
        let cleared = access.clearApplicationStateDatabase()
        require(cleared.count == 3 && cleared.allSatisfy { $0.result.ok } && manager.writes.count == 5,
                "Explicit database clear forwards all three writes")
        for (index, path) in dbPaths.enumerated() {
            require(cleared[index].path == path && manager.writes[index + 2].0 == path &&
                    manager.writes[index + 2].1.isEmpty && manager.writes[index + 2].2,
                    "Database clear forwards ordered path, zero bytes and fallback")
        }
        manager.result = (false, "denied")
        let denied = access.clearApplicationStateDatabase()
        require(denied.count == 3 && denied.allSatisfy { !$0.result.ok && $0.result.message == "denied" } &&
                manager.writes.count == 8, "Database failures forwarded without retry")
        require(unrelated.writes.isEmpty, "Supplied manager isolated")
        let unchanged = try Data(contentsOf: plist)
        require(unchanged == originalBytes && dbPaths.allSatisfy { !FileManager.default.fileExists(atPath: $0) },
                "Fake writer never changes temporary files")
        print("PASS: live readiness, target paths, plist preservation, VFS policy, explicit-only ordered DB clear and failures")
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
        str(root / app_source_path("EagleServices/Preferences/EaglePropertyListService.swift")),
        str(root / app_source_path("EagleServices/Preferences/EagleHiddenIconsAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
