#!/usr/bin/env python3
"""Exercise Liquid Glass snapshot and draft reads on disposable preferences."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen = (root / app_source_path("views/tweaks/liquidglass/LiquidGlassView.swift")).read_text()
assert screen.count("documentStore.loadCurrentPreservingOriginal()") == 1
assert screen.count("documentStore.restorationDraft()") == 2
assert "let gpData = try verifyPlist(restored, targetPath: gpCurrentPath)" in screen
assert "gpCurrentDict = restored" in screen
assert "FileManager.default.copyItem" not in screen
assert "documentStore.isEnabled(in: gpCurrentDict, key: key, defaultValue: defaultValue, enableValue: enable)" in screen
assert "documentStore.setEnabled(enabled, in: gpCurrentDict, key: key, enableValue: enable)" in screen

test = r'''
import Foundation
extension String: @retroactive Error {}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let current = root.appendingPathComponent("GlobalPreferences.plist")
        let saved = root.appendingPathComponent("SavedGlobalPrefs.plist")
        let original: [String: Any] = ["SolariumForceFallback": true, "Other": Data([0, 1, 255])]
        let originalBytes = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        try originalBytes.write(to: current)
        let store = EagleLiquidGlassDocumentStore(currentURL: current, savedURL: saved)
        let loaded = try store.loadCurrentPreservingOriginal()
        require(loaded["SolariumForceFallback"] as? Bool == true, "Current preferences read")
        require(try Data(contentsOf: saved) == originalBytes, "First snapshot keeps exact bytes")
        let permissions = (try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as! NSNumber).intValue
        require(permissions == 0o644, "Saved snapshot keeps historical permissions")
        let modified: [String: Any] = ["SolariumForceFallback": false, "Other": Data([0, 1, 255])]
        let modifiedBytes = try PropertyListSerialization.data(fromPropertyList: modified, format: .binary, options: 0)
        try modifiedBytes.write(to: current)
        _ = try store.loadCurrentPreservingOriginal()
        require(try Data(contentsOf: saved) == originalBytes, "Later load never replaces original")
        let restored = try store.restorationDraft()
        require(restored["SolariumForceFallback"] as? Bool == true, "Restoration reads saved original")
        let oversized = Data(repeating: 1, count: 16 * 1024 * 1024 + 1)
        try oversized.write(to: saved)
        do { _ = try store.restorationDraft(); fatalError("Oversized backup accepted") }
        catch { }
        try originalBytes.write(to: saved)
        restored["SolariumForceFallback"] = false
        require(try Data(contentsOf: saved) == originalBytes, "Draft edit never changes saved file")
        require(try Data(contentsOf: current) == modifiedBytes, "Draft read never writes current file")
        let broken = Data("broken backup".utf8)
        try broken.write(to: saved)
        _ = try store.loadCurrentPreservingOriginal()
        require(try Data(contentsOf: saved) == broken, "Corrupt existing backup is not overwritten")
        do { _ = try store.restorationDraft(); fatalError("Corrupt backup accepted") }
        catch { }
        try FileManager.default.removeItem(at: saved)
        do { _ = try store.restorationDraft(); fatalError("Missing backup accepted") }
        catch let message as String { require(message == "No Global Prefs file found!", "Missing backup error") }
        try FileManager.default.removeItem(at: current)
        do { _ = try store.loadCurrentPreservingOriginal(); fatalError("Missing current accepted") }
        catch { require(!FileManager.default.fileExists(atPath: saved.path), "Missing source does not create snapshot") }
        try oversized.write(to: current)
        do { _ = try store.loadCurrentPreservingOriginal(); fatalError("Oversized current accepted") }
        catch { require(!FileManager.default.fileExists(atPath: saved.path), "Oversized source does not create snapshot") }
        try FileManager.default.removeItem(at: current)
        let draft = NSMutableDictionary(dictionary: ["Unrelated": ["flag": true]])
        require(!store.isEnabled(in: draft, key: "Normal"), "Missing normal key defaults off")
        store.setEnabled(true, in: draft, key: "Normal")
        require(store.isEnabled(in: draft, key: "Normal") && draft["Normal"] as? Bool == true,
                "Normal enabled value is true")
        store.setEnabled(false, in: draft, key: "Normal")
        require(draft["Normal"] == nil && !store.isEnabled(in: draft, key: "Normal"),
                "Disabling normal key removes it")
        require(!store.isEnabled(in: draft, key: "SolariumAllowHDR", defaultValue: true, enableValue: false),
                "Missing inverted key defaults off")
        store.setEnabled(true, in: draft, key: "SolariumAllowHDR", enableValue: false)
        require(store.isEnabled(in: draft, key: "SolariumAllowHDR", defaultValue: true, enableValue: false)
                && draft["SolariumAllowHDR"] as? Bool == false, "Inverted enabled value is false")
        store.setEnabled(false, in: draft, key: "SolariumAllowHDR", enableValue: false)
        require(draft["SolariumAllowHDR"] == nil && !store.isEnabled(in: draft, key: "SolariumAllowHDR", defaultValue: true, enableValue: false),
                "Disabling inverted key restores missing-key default")
        require((draft["Unrelated"] as? [String: Bool])?["flag"] == true, "Unrelated values preserved")
        print("PASS: original snapshot, mutable drafts, corrupt/missing backups, Boolean defaults/inversion/removal and no device writes")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-liquid-glass-store-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(test)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Preferences/EagleLiquidGlassDocumentStore.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
