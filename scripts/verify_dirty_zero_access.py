#!/usr/bin/env python3
"""Verify dirtyZero access forwarding without touching a device file."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/dirtyZero/dirtyZeroView.swift")).read_text()
catalog = (root / app_source_path("views/tweaks/dirtyZero/dirtyZeroTweakArray.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert "@ObservedObject var access: EagleDirtyZeroAccess" in view
assert "guard !isunsupported() else" in view
assert "guard access.isVFSReady else" in view
assert "TweakArray.eligibleSelections(" in view
assert "for tweak in tweaks" in view and "for path in tweak.paths" in view
assert "access.zero(at: path, fullFile: true)" in view
assert "access.requestRespring()" in view
assert "mgr." not in view
assert "static func eligibleSelections(" in catalog
assert "selected.contains(" in catalog and "!tweak.paths.isEmpty" in catalog
assert 'section.name != "Risky Tweaks" || allowRisky' in catalog
assert 'dirtyZeroView(access: .legacy(manager: mgr))' in host
print("PASS: dirtyZero apply uses admitted engine and canonical eligible catalog", flush=True)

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
