#!/usr/bin/env python3
"""Verify Liquid Glass's complete read and verified write boundary."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/liquidglass/LiquidGlassView.swift")).read_text()
access = (root / app_source_path("EagleServices/Preferences/EagleLiquidGlassAccess.swift")).read_text()
host = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert view.count("access.writeVerifiedPreferences(") == 2
assert view.count("access.readCompletePreferences(") == 2
assert "documentStore.restorationDraft()" in view
assert "case .recoveryUnverified:" in view
assert "EagleVerifiedFileTransaction.run(" in access
assert 'LiquidGlassView(access: .legacy(manager: mgr))' in host
assert "mgr." not in view[:view.index("#Preview")]
print("PASS: Liquid Glass apply and restore require full readback and recovery", flush=True)

swift = r'''
import Foundation
@MainActor final class EagleAccessManager {
    var sbxready = false
    var vfsready = false
    var writes: [(String, Data, Bool)] = []
    var result = (ok: true, message: "recorded")
    var fileData = Data("old".utf8)
    var partialNext = false
    func vfssize(path: String) -> Int64 { Int64(fileData.count) }
    func vfsread(path: String, maxSize: Int) -> Data? { fileData }
    func overwriteFile(target: String, data: Data, fallback_vfs: Bool) -> (ok: Bool, message: String) {
        writes.append((target, data, fallback_vfs))
        if partialNext {
            partialNext = false
            fileData = Data("part".utf8)
            return (true, "partial")
        }
        if result.ok { fileData = data }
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
        manager.result = (true, "recorded")
        manager.fileData = Data("old".utf8)
        require(access.readCompletePreferences(path: path, maximumSize: 2) == nil,
                "Oversized VFS preference rejected")
        require(access.readCompletePreferences(path: path, maximumSize: 16) == manager.fileData,
                "Full VFS preference read")
        manager.partialNext = true
        let previous = manager.fileData
        let recovered = access.writeVerifiedPreferences(
            path: path, previous: previous, desired: Data("new".utf8), maximumSize: 16
        )
        require(recovered == .recovered && manager.fileData == previous,
                "Partial preference write must restore previous bytes")
        let applied = access.writeVerifiedPreferences(
            path: path, previous: previous, desired: Data("new".utf8), maximumSize: 16
        )
        require(applied == .applied && manager.fileData == Data("new".utf8),
                "Verified preference write applies desired bytes")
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
        str(root / app_source_path("EagleServices/Files/EagleVerifiedFileTransaction.swift")),
        str(root / app_source_path("EagleServices/Preferences/EagleLiquidGlassAccess.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
