#!/usr/bin/env python3
"""Check the MobileGestalt access boundary on temporary files and fake writes.

The exact pre-cut screens are retained except for counted access substitutions.
No device, system cache, native engine or respring is executed.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from manager_name_test_support import require_no_manager_dependency

from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = "e81f1b3ea2180f572605821a09aff89c3d0bd57e"
view_path = app_source_path("views/tweaks/mobilegestalt/GestaltView.swift")
substitutions = [
    ("    let mgr: laramgr", "    let access: EagleMobileGestaltAccess", 1),
    ("mgr.lara_overwritefile(target: mgCurrentPath, data: mgData, fallback_vfs: false)",
     "access.writeCache(path: mgCurrentPath, data: mgData)", 1),
    ("mgr.respring()", "access.respring()", 1),
    ("mgr.getplistvalue(path: path, key: key)", "access.getPreference(path: path, key: key)", 1),
    ("mgr.setplistvalue(", "access.setPreference(", 2),
    ("GestaltView(mgr: laramgr.shared)", "GestaltView(access: .legacy(manager: laramgr.shared))", 1),
    ("GestaltFileView()", "GestaltFileView(documentStore: documentStore)", 1),
]
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/mobilegestalt/GestaltView.swift"], cwd=root, text=True)
for old, new, count in substitutions:
    assert before.count(old) == count, old
    before = before.replace(old, new)
current = (root / view_path).read_text()
assert "    let access: EagleMobileGestaltAccess\n" in current
assert "    let access: EagleMobileGestaltAccess\n" in before
current = current.replace(
    "    let access: EagleMobileGestaltAccess\n" + current.split("    let access: EagleMobileGestaltAccess\n", 1)[1].split("    @State private var mgCurrentDict", 1)[0],
    "    let access: EagleMobileGestaltAccess\n", 1,
)
seams = [
    ("    private func loadCurrentGestalt()", "    private func prepareGestaltData()"),
    ("    private func prepareGestaltData()", "    <document apply seam>"),
    ("    private func restoreGestalt()", "    func isDeviceNotBroke()"),
    ("func loadMutablePlistDictionary(", "func verifyPlist("),
]
apply_start = "    private func vaildateCacheExtra("
apply_end = "    private func restoreGestalt()"
old_apply = before.split(apply_start, 1)[1].split(apply_end, 1)[0]
new_apply_start = "    private func applyGestalt()"
new_apply = current.split(new_apply_start, 1)[1].split(apply_end, 1)[0]
assert old_apply[old_apply.index("            // bro please dont bootloop"): ] == new_apply[new_apply.index("            // bro please dont bootloop"): ], "Write, alert or error behavior changed"
before = before.replace(apply_start + old_apply, "    <document apply seam>\n", 1)
current = current.replace(new_apply_start + new_apply, "    <document apply seam>\n", 1)
for start, end in seams:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    if start == "    private func prepareGestaltData()":
        assert old_body[old_body.index("            let cacheExtra ="): ] == new_body[new_body.index("            let cacheExtra ="): ], "Presentation defaults changed"
    before = before.replace(start + old_body, start + "<document store seam>\n", 1)
    current = current.replace(start + new_body, start + "<document store seam>\n", 1)
validation_start = "func verifyPlist("
assert before.count(validation_start) == current.count(validation_start) == 1
before = before.split(validation_start, 1)[0] + validation_start + "<validation seam>\n"
current = current.split(validation_start, 1)[0] + validation_start + "<validation seam>\n"
assert project_previous_manager_name(current) == before, "Unexpected UI, apply, preference or restore confirmation change"
screen = current[:current.index("#Preview")]
require_no_manager_dependency(screen)
assert "mgr." not in screen
host_path = app_source_path("views/tweaks/TweaksView.swift")
host = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
host = host.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
host = host.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
host = host.replace("CustomView(mgr: mgr)", "CustomView(access: .legacy(manager: mgr))")
host = host.replace("SystemColor(mgr: mgr)", "SystemColor(access: .legacy(manager: mgr))")
# Account for the independently verified OTA and Screen Time constructor cuts.
host = host.replace("OTAView(mgr: mgr)", "OTAView(access: .live)")
host = host.replace("ScreenTimeView(mgr: mgr)", "ScreenTimeView(access: .live)")
assert host.count("GestaltView(mgr: mgr)") == 1
assert host.count('LiquidGlassView()') == 1
assert host.count('ShowHiddenIconsView(mgr: mgr)') == 1
host = host.replace("GestaltView(mgr: mgr)", "GestaltView(access: .legacy(manager: mgr))")
host = host.replace('LiquidGlassView()', 'LiquidGlassView(access: .legacy(manager: mgr))')
host = host.replace('ShowHiddenIconsView(mgr: mgr)', 'ShowHiddenIconsView(access: .legacy(manager: mgr))')
assert normalize_tweaks_host(host) == project_previous_manager_name((root / host_path).read_text())
print("PASS: screen/host parity outside access, document and validation seams; write and confirmation unchanged", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var writes: [(String, Data, Bool)] = []
    var restarts = 0
    var result = (ok: true, message: "recorded")
    func lara_overwritefile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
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
        require(try Data(contentsOf: local) == originalBytes, "Fake writes must not modify fixture")
        require(!FileManager.default.fileExists(atPath: missing.path), "No real system writes")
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
        str(root / app_source_path("EagleServices/Preferences/EaglePropertyListService.swift")),
        str(root / app_source_path("EagleServices/Preferences/EagleMobileGestaltAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
