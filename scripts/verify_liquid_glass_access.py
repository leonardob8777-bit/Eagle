#!/usr/bin/env python3
"""Verify Liquid Glass access extraction without touching device preferences."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name

from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
reference = "4021d0b"
view_path = app_source_path("views/tweaks/liquidglass/LiquidGlassView.swift")
before = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/liquidglass/LiquidGlassView.swift"], cwd=root, text=True)
substitutions = [
    ("    @EnvironmentObject private var mgr: laramgr", "    let access: EagleLiquidGlassAccess", 1),
    ("guard mgr.sbxready || mgr.vfsready else", "guard access.isReady else", 2),
    ("mgr.lara_overwritefile(target: gpCurrentPath, data: gpData)",
     "access.writePreferences(path: gpCurrentPath, data: gpData)", 2),
    ("LiquidGlassView()", "LiquidGlassView(access: .legacy(manager: laramgr.shared))", 1),
]
for old, new, count in substitutions:
    assert before.count(old) == count, old
    before = before.replace(old, new)
current = (root / view_path).read_text()
assert current.count("    private var documentStore: EagleLiquidGlassDocumentStore {") == 1
property_start = "    private var documentStore: EagleLiquidGlassDocumentStore {"
property_end = "    @State private var gpCurrentDict"
property_body = current.split(property_start, 1)[1].split(property_end, 1)[0]
current = current.replace(property_start + property_body, "    \n", 1)

def mask(source: str, start: str, end: str) -> str:
    assert source.count(start) == 1 and source.count(end) == 1
    body = source.split(start, 1)[1].split(end, 1)[0]
    return source.replace(start + body, start + "<document seam>\n    ", 1)

load_start = "    private func loadGPData()"
load_end = "    // MARK: applying/reloading functions"
old_load = before.split(load_start, 1)[1].split(load_end, 1)[0]
new_load = current.split(load_start, 1)[1].split(load_end, 1)[0]
assert old_load.rsplit("} catch {", 1)[1] == new_load.rsplit("} catch {", 1)[1], "Load alert changed"
before = mask(before, load_start, load_end)
current = mask(current, load_start, load_end)

restore_start = "    func restoreLiquidGlass()"
restore_end = "    // MARK: bindings"
old_restore = before.split(restore_start, 1)[1].split(restore_end, 1)[0]
new_restore = current.split(restore_start, 1)[1].split(restore_end, 1)[0]
assert old_restore.split("do {", 1)[0] == new_restore.split("do {", 1)[0], "Restore readiness gate changed"
assert old_restore.rsplit("} catch {", 1)[1] == new_restore.rsplit("} catch {", 1)[1], "Restore error alert changed"
def write_flow(body: str) -> list[str]:
    start = body.index("let gpData = try verifyPlist(")
    end = body.index('Alertinator.shared.notice(title: "Successfully restored Liquid Glass!"', start)
    return [line.strip() for line in body[start:end].splitlines() if line.strip()]
assert write_flow(old_restore) == write_flow(new_restore), "Restore validation, write or state change altered"
before = mask(before, restore_start, restore_end)
current = mask(current, restore_start, restore_end)
binding_start = "    private func gpKeyBinding("
binding_end = "#Preview {"
old_binding = before.split(binding_start, 1)[1].split(binding_end, 1)[0]
new_binding = current.split(binding_start, 1)[1].split(binding_end, 1)[0]
assert old_binding.count("dumbassToggleThatMakesTheViewUpdate.toggle()") == 2
assert new_binding.count("dumbassToggleThatMakesTheViewUpdate.toggle()") == 1
assert "_ = dumbassToggleThatMakesTheViewUpdate" in new_binding
assert "documentStore.isEnabled(" in new_binding and "documentStore.setEnabled(" in new_binding
before = mask(before, binding_start, binding_end)
current = mask(current, binding_start, binding_end)
assert before == project_previous_manager_name(current), "Liquid Glass UI, apply or other flow changed"
assert "mgr." not in current[:current.index("#Preview")]

host_path = app_source_path("views/tweaks/TweaksView.swift")
host = subprocess.check_output(["git", "show", f"{reference}:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
host = host.replace('VarCleanView()', 'VarCleanView(access: .legacy(manager: mgr))')
host = host.replace('WhitelistView()', 'WhitelistView(access: .legacy(manager: mgr))')
host = host.replace("CustomView(mgr: mgr)", "CustomView(access: .legacy(manager: mgr))")
host = host.replace("SystemColor(mgr: mgr)", "SystemColor(access: .legacy(manager: mgr))")
# Account for the independently verified OTA and Screen Time constructor cuts.
host = host.replace("OTAView(mgr: mgr)", "OTAView(access: .live)")
host = host.replace("ScreenTimeView(mgr: mgr)", "ScreenTimeView(access: .live)")
old = 'NavigationLink("Liquid Glass", destination: LiquidGlassView())'
new = 'NavigationLink("Liquid Glass", destination: LiquidGlassView(access: .legacy(manager: mgr)))'
assert host.count(old) == 1
host = host.replace(old, new)
old_hidden = 'ShowHiddenIconsView(mgr: mgr)'
new_hidden = 'ShowHiddenIconsView(access: .legacy(manager: mgr))'
assert host.count(old_hidden) == 1
assert normalize_tweaks_host(host.replace(old_hidden, new_hidden)) == project_previous_manager_name((root / host_path).read_text()), "Host gate or navigation changed"
print("PASS: Liquid Glass screen/host parity outside access and document seams", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var sbxready = false
    var vfsready = false
    var writes: [(String, Data, Bool)] = []
    var result = (ok: true, message: "recorded")
    func lara_overwritefile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
        return result
    }
}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    @MainActor static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleLiquidGlassAccess.legacy(manager: manager)
        require(!access.isReady && manager.writes.isEmpty, "Construction must not write or claim readiness")
        manager.sbxready = true
        require(access.isReady, "Sandbox readiness must be observed live")
        manager.sbxready = false
        manager.vfsready = true
        require(access.isReady, "VFS readiness must be observed live")
        let payload = Data([0, 1, 255])
        let path = "/tmp/example.plist"
        let success = access.writePreferences(path: path, data: payload)
        require(success.ok && success.message == "recorded", "Success forwarded")
        require(manager.writes.count == 1 && manager.writes[0].0 == path && manager.writes[0].1 == payload && manager.writes[0].2,
                "Path, bytes and existing VFS fallback forwarded")
        manager.result = (false, "denied")
        let failure = access.writePreferences(path: path, data: payload)
        require(!failure.ok && failure.message == "denied" && manager.writes.count == 2,
                "Failure forwarded without retry")
        manager.vfsready = false
        require(!access.isReady && other.writes.isEmpty, "Readiness falls with supplied manager only")
        print("PASS: live readiness, manager isolation, native result and VFS policy")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-liquid-glass-access-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Preferences/EagleLiquidGlassAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
