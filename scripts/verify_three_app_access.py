#!/usr/bin/env python3
"""Check the three-app screen boundary without changing app ownership or xattrs."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from host_access_contract import normalize_tweaks_host, assert_tweaks_host_gate_scope

root = Path(__file__).resolve().parents[1]
path = app_source_path("views/tweaks/AppsView.swift")
before = subprocess.check_output(["git", "show", "90cc723:lara/views/tweaks/AppsView.swift"], cwd=root, text=True)
assert before.count("@EnvironmentObject private var mgr: laramgr") == 1
assert before.count("mgr.sbxready") == 2
assert before.count("mgr.apfsown(path: bundlepath, uid: 501, gid: 501)") == 1
assert before.count("mgr.logmsg(") == 13
expected = before.replace(
    "@EnvironmentObject private var mgr: laramgr", "@ObservedObject var engine: EagleThreeAppAccess"
).replace(
    "mgr.sbxready", "engine.isSandboxReady"
).replace(
    "mgr.apfsown(path: bundlepath, uid: 501, gid: 501)",
    "engine.setOwner(path: bundlepath, uid: 501, gid: 501)"
).replace("mgr.logmsg(", "engine.record(")
assert expected.count("processed += 1") == 2
expected = expected.replace(
    'engine.record("(sbx) removed xattr on: \\(bundlepath)")\n'
    '                        processed += 1\n',
    'engine.record("(sbx) removed xattr on: \\(bundlepath)")\n',
).replace(
    'engine.record("(sbx) xattr already missing: \\(bundlepath)")\n'
    '                            processed += 1\n',
    'engine.record("(sbx) xattr already missing: \\(bundlepath)")\n',
).replace(
    'engine.record("(sbx) verified removal: \\(bundlepath)")\n',
    'engine.record("(sbx) verified removal: \\(bundlepath)")\n'
    '                        processed += 1\n',
).replace(
    'engine.record("(sbx) no eligible app found for xattr test")',
    'engine.record("(sbx) no app processed for xattr test")',
)
assert expected == project_previous_manager_name((root / path).read_text()), \
    "app discovery or xattr flow changed beyond the verified-result counter"
assert expected.count("access(mp, F_OK)") == 2, "Darwin access calls changed"
host = app_source_path("views/tweaks/TweaksView.swift")
before = subprocess.check_output(["git", "show", "90cc723:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True)
assert before.count('NavigationLink("3 App Bypass", destination: AppsView())') == 1
assert normalize_tweaks_host(before.replace(
    'NavigationLink("3 App Bypass", destination: AppsView())',
    'NavigationLink("3 App Bypass", destination: AppsView(engine: .legacy(manager: mgr)))',
)) == project_previous_manager_name((root / host).read_text())
assert_tweaks_host_gate_scope((root / host).read_text())

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    @Published var sbxready = false
    var messages: [String] = []
    var ownerCalls: [(String, UInt32, UInt32)] = []
    var ownerResult = false
    func logmsg(_ message: String) { messages.append(message) }
    func apfsown(path: String, uid: UInt32, gid: UInt32) -> Bool {
        ownerCalls.append((path, uid, gid))
        return ownerResult
    }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let engine = EagleThreeAppAccess.legacy(manager: manager)
        precondition(engine.objectWillChange === manager.objectWillChange)
        precondition(!engine.isSandboxReady)
        manager.sbxready = true
        precondition(engine.isSandboxReady)
        engine.record("xattr missing")
        precondition(manager.messages == ["xattr missing"])
        precondition(!engine.setOwner(path: "/Applications/One.app", uid: 501, gid: 501))
        manager.ownerResult = true
        precondition(engine.setOwner(path: "/Applications/Two.app", uid: 502, gid: 503))
        precondition(manager.ownerCalls.count == 2)
        precondition(manager.ownerCalls[0].0 == "/Applications/One.app")
        precondition(manager.ownerCalls[0].1 == 501 && manager.ownerCalls[0].2 == 501)
        precondition(manager.ownerCalls[1].0 == "/Applications/Two.app")
        precondition(manager.ownerCalls[1].1 == 502 && manager.ownerCalls[1].2 == 503)
        precondition(other.messages.isEmpty && other.ownerCalls.isEmpty)
        print("PASS: three-app observation, readiness, diagnostics and ownership forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-three-app-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Apps/EagleThreeAppAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
