#!/usr/bin/env python3
"""Exercise the production MobileGestalt document store on disposable plists."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
screen = (root / "lara/views/tweaks/mobilegestalt/GestaltView.swift").read_text()
assert screen.count("documentStore.loadCurrent()") == 1
assert screen.count("documentStore.originalSnapshot()") == 1
assert screen.count("documentStore.restorationDraft()") == 1
assert "try verifyPlist(restored, targetPath: mgCurrentPath)" in screen
assert "mgCurrentDict = restored" in screen
assert "try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: url)" in screen
assert "SavedGestalt.plist" in screen
assert "mgr." not in screen[:screen.index("#Preview")]

test = r'''
import Foundation
extension String: @retroactive Error {}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Test {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let current = root.appendingPathComponent("current.plist")
        let saved = root.appendingPathComponent("SavedGestalt.plist")
        let original: [String: Any] = [
            "CacheExtra": ["flag": true, "count": 7], "CacheData": Data([0, 1, 255]), "Other": "keep"
        ]
        let originalBytes = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        try originalBytes.write(to: current)
        let store = EagleMobileGestaltDocumentStore(currentURL: current, savedURL: saved)
        let loaded = try store.loadCurrent()
        require(loaded["CacheExtra"] is NSMutableDictionary, "Mutable CacheExtra container")
        _ = try store.originalSnapshot()
        require(try Data(contentsOf: saved) == originalBytes, "First snapshot preserves exact bytes")
        let edited = NSMutableDictionary(dictionary: original)
        (edited["CacheExtra"] as? NSMutableDictionary)?["flag"] = false
        let changed = try PropertyListSerialization.data(fromPropertyList: edited, format: .binary, options: 0)
        try changed.write(to: current)
        let restored = try store.restorationDraft()
        require((restored["CacheExtra"] as? NSMutableDictionary)?["flag"] as? Bool == true,
                "Restoration draft reads original snapshot")
        require(try Data(contentsOf: current) == changed, "Opening draft must not write current file")
        require(try Data(contentsOf: saved) == originalBytes, "Snapshot never overwritten by changed current file")
        _ = try store.originalSnapshot()
        require(try Data(contentsOf: saved) == originalBytes, "Repeated preparation keeps original bytes")
        (restored["CacheExtra"] as? NSMutableDictionary)?["count"] = 99
        require(try Data(contentsOf: saved) == originalBytes, "Mutable draft does not change saved file")
        try FileManager.default.removeItem(at: saved)
        do { _ = try store.restorationDraft(); fatalError("Missing backup accepted") }
        catch let message as String { require(message == "No MobileGestalt file found!", "Missing backup error") }
        do { _ = try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: root.appendingPathComponent("absent")); fatalError("Missing file accepted") }
        catch { }
        let invalid = root.appendingPathComponent("array.plist")
        try PropertyListSerialization.data(fromPropertyList: ["wrong"], format: .binary, options: 0).write(to: invalid)
        do { _ = try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: invalid); fatalError("Array root accepted") }
        catch let message as String { require(message == "Property list root is not a dictionary.", "Root validation error") }
        let brokenBackup = Data("not a plist".utf8)
        try brokenBackup.write(to: saved)
        do { _ = try store.originalSnapshot(); fatalError("Corrupt existing backup accepted") }
        catch { }
        require(try Data(contentsOf: saved) == brokenBackup, "Corrupt backup must not be replaced")
        print("PASS: mutable reads, first snapshot, exact preservation, no write on restore draft, missing/corrupt backup errors")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-gestalt-store-") as directory:
    folder = Path(directory)
    source = folder / "Test.swift"
    source.write_text(test)
    binary = folder / "verify"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library", str(root / "lara/EagleServices/Preferences/EagleMobileGestaltDocumentStore.swift"), str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
