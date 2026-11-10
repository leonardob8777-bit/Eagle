#!/usr/bin/env python3
"""Verify Liquid Glass access extraction without touching device preferences."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
reference = "4021d0b"
view_path = "lara/views/tweaks/liquidglass/LiquidGlassView.swift"
before = subprocess.check_output(["git", "show", f"{reference}:{view_path}"], cwd=root, text=True)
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
assert before == current, "Liquid Glass backup, serialization, alerts or restore flow changed"
assert "mgr." not in current[:current.index("#Preview")]

host_path = "lara/views/tweaks/TweaksView.swift"
host = subprocess.check_output(["git", "show", f"{reference}:{host_path}"], cwd=root, text=True)
old = 'NavigationLink("Liquid Glass", destination: LiquidGlassView())'
new = 'NavigationLink("Liquid Glass", destination: LiquidGlassView(access: .legacy(manager: mgr)))'
assert host.count(old) == 1
assert host.replace(old, new) == (root / host_path).read_text(), "Host gate or navigation changed"
print("PASS: exact Liquid Glass screen/host parity outside access substitutions", flush=True)

swift = r'''
import Foundation
@MainActor final class laramgr {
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
        let manager = laramgr()
        let other = laramgr()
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
        str(root / "lara/EagleServices/Preferences/EagleLiquidGlassAccess.swift"),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
