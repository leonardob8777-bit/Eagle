#!/usr/bin/env python3
"""Verify dirtyZero access forwarding without touching a device file."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from host_access_contract import normalize_tweaks_host

root = Path(__file__).resolve().parents[1]
path = app_source_path("views/tweaks/dirtyZero/dirtyZeroView.swift")
before = subprocess.check_output(
    ["git", "show", "baf12ed:lara/views/tweaks/dirtyZero/dirtyZeroView.swift"], cwd=root, text=True
)
for old, new, count in [
    ("@EnvironmentObject private var mgr: laramgr", "@ObservedObject var access: EagleDirtyZeroAccess", 1),
    ("mgr.vfsready", "access.isVFSReady", 1),
    ("mgr.vfszeropage(at: path, dumb: true)", "access.zero(at: path, fullFile: true)", 1),
    ("mgr.respring()", "access.requestRespring()", 2),
]:
    assert before.count(old) == count, old
    before = before.replace(old, new)
assert before == project_previous_manager_name((root / path).read_text()), "dirtyZero selection, UI or error flow changed"
host = app_source_path("views/tweaks/TweaksView.swift")
before = subprocess.check_output(
    ["git", "show", "baf12ed:lara/views/tweaks/TweaksView.swift"], cwd=root, text=True
)
assert before.count('NavigationLink("dirtyZero", destination: dirtyZeroView())') == 1
assert normalize_tweaks_host(before.replace(
    'NavigationLink("dirtyZero", destination: dirtyZeroView())',
    'NavigationLink("dirtyZero", destination: dirtyZeroView(access: .legacy(manager: mgr)))',
)) == project_previous_manager_name((root / host).read_text())

swift = r'''
import Combine
import Foundation

final class EagleAccessManager: ObservableObject {
    @Published var vfsready = false
    var writes: [(String, Bool)] = []
    var restarts = 0
    var writeResult = false
    func vfszeropage(at path: String, dumb: Bool) -> Bool {
        writes.append((path, dumb))
        return writeResult
    }
    func respring() { restarts += 1 }
}

@main struct Checks {
    static func main() {
        let manager = EagleAccessManager()
        let other = EagleAccessManager()
        let access = EagleDirtyZeroAccess.legacy(manager: manager)
        precondition(access.objectWillChange === manager.objectWillChange)
        precondition(!access.isVFSReady)
        manager.vfsready = true
        precondition(access.isVFSReady)
        precondition(!access.zero(at: "/first", fullFile: true))
        manager.writeResult = true
        precondition(access.zero(at: "/second", fullFile: false))
        precondition(manager.writes.count == 2)
        precondition(manager.writes[0].0 == "/first" && manager.writes[0].1)
        precondition(manager.writes[1].0 == "/second" && !manager.writes[1].1)
        access.requestRespring()
        precondition(manager.restarts == 1)
        precondition(other.writes.isEmpty && other.restarts == 0)
        print("PASS: dirtyZero readiness, full-file flag, result and respring forwarding")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-dirty-zero-access-") as directory:
    folder = Path(directory)
    source = folder / "Checks.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Files/EagleDirtyZeroAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
