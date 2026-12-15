#!/usr/bin/env python3
"""Exercise the production MobileGestalt document store on disposable plists."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen = (root / app_source_path("views/tweaks/mobilegestalt/GestaltView.swift")).read_text()
file_screen = (root / app_source_path("views/tweaks/mobilegestalt/GestaltFileView.swift")).read_text()
assert screen.count("documentStore.loadCurrent()") == 1
assert screen.count("documentStore.originalSnapshot()") == 2
assert screen.count("documentStore.restorationDraft()") == 1
assert "try verifyPlist(restored, targetPath: mgCurrentPath)" in screen
assert "mgCurrentDict = restored" in screen
assert "try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: url)" in screen
assert "SavedGestalt.plist" in screen
assert "mgr." not in screen[:screen.index("#Preview")]
assert "GestaltFileView(documentStore: documentStore)" in screen
assert "mgCurrentDict = try documentStore.loadCurrent()" in file_screen
assert "presentShareSheet(with: documentStore.originalExportURL)" in file_screen
assert "documentStore.exportFilesystemSnapshot(to: tempURL)" in file_screen
assert "documentStore.exportCurrentDraft(mgCurrentDict, to: tempURL)" in file_screen
assert "SavedGestalt.plist" not in file_screen
assert "mgCurrentPath" not in file_screen

test = r'''
import Foundation
extension String: @retroactive Error {}
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
final class RefusingLinkFileManager: FileManager {
    override func linkItem(at srcURL: URL, to dstURL: URL) throws {
        throw CocoaError(.fileWriteUnknown)
    }
}
final class CompetingLinkFileManager: FileManager {
    let otherSnapshot: Data
    init(otherSnapshot: Data) { self.otherSnapshot = otherSnapshot; super.init() }
    override func linkItem(at srcURL: URL, to dstURL: URL) throws {
        try otherSnapshot.write(to: dstURL, options: .withoutOverwriting)
        throw CocoaError(.fileWriteFileExists)
    }
}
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
        let failedSaved = root.appendingPathComponent("FailedSavedGestalt.plist")
        let failing = EagleMobileGestaltDocumentStore(
            currentURL: current, savedURL: failedSaved, fileManager: RefusingLinkFileManager()
        )
        do { _ = try failing.originalSnapshot(); fatalError("Failed snapshot publication accepted") }
        catch { }
        require(!FileManager.default.fileExists(atPath: failedSaved.path), "Failed publish exposed a backup")
        require(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy {
            !$0.hasPrefix(".eagle-gestalt-")
        }, "Failed publish left a staging file")
        let rivalSaved = root.appendingPathComponent("RivalSavedGestalt.plist")
        let rivalBytes = try PropertyListSerialization.data(
            fromPropertyList: ["CacheExtra": ["rival": true]], format: .binary, options: 0
        )
        let competing = EagleMobileGestaltDocumentStore(
            currentURL: current, savedURL: rivalSaved,
            fileManager: CompetingLinkFileManager(otherSnapshot: rivalBytes)
        )
        let winner = try competing.originalSnapshot()
        require((winner["CacheExtra"] as? NSMutableDictionary)?["rival"] as? Bool == true,
                "Concurrent complete backup takes priority")
        require(try Data(contentsOf: rivalSaved) == rivalBytes, "Concurrent backup was overwritten")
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
        let oversized = root.appendingPathComponent("oversized.plist")
        try Data(repeating: 1, count: 16 * 1024 * 1024 + 1).write(to: oversized)
        do { _ = try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: oversized); fatalError("Oversized plist accepted") }
        catch { }
        let linked = root.appendingPathComponent("linked.plist")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: current)
        do { _ = try EagleMobileGestaltDocumentStore.loadMutableDictionary(from: linked); fatalError("Symlink source accepted") }
        catch { }
        require(try Data(contentsOf: current) == changed, "Blocked symlink changed its target")
        let artworkFixture: [String: Any] = [
            "CacheExtra": [
                "oPeik/9e8lQWMszEjbPzng": ["ArtworkDeviceSubType": 10, "ArtworkDeviceProductDescription": "Original", "OtherArtwork": "keep"],
                "h9jDsbgj7xIVeIQ8S3/X3Q": "old-model", "OtherFlag": true
            ], "CacheData": Data([9, 8]), "OtherRoot": "keep"
        ]
        let artBytes = try PropertyListSerialization.data(fromPropertyList: artworkFixture, format: .binary, options: 0)
        try artBytes.write(to: current)
        let art = try store.loadCurrent()
        try store.prepareApply(art, productType: "new-model", subtype: 2622, changesName: false, deviceName: "Ignored")
        let extra = art["CacheExtra"] as! NSMutableDictionary
        let artwork = extra["oPeik/9e8lQWMszEjbPzng"] as! NSMutableDictionary
        require(extra["h9jDsbgj7xIVeIQ8S3/X3Q"] as? String == "new-model", "Product type update")
        require(artwork["ArtworkDeviceSubType"] as? Int == 2622, "Subtype update")
        require(artwork["ArtworkDeviceProductDescription"] as? String == "Original", "Name off preserves original")
        require(artwork["OtherArtwork"] as? String == "keep" && extra["OtherFlag"] as? Bool == true,
                "Unrelated nested fields preserved")
        require(art["CacheData"] as? Data == Data([9, 8]) && art["OtherRoot"] as? String == "keep",
                "Unrelated root fields preserved")
        try store.prepareApply(art, productType: "", subtype: 2796, changesName: true, deviceName: "New name")
        require(extra["h9jDsbgj7xIVeIQ8S3/X3Q"] as? String == "new-model", "Empty product type leaves current value")
        require(artwork["ArtworkDeviceSubType"] as? Int == 2796 && artwork["ArtworkDeviceProductDescription"] as? String == "New name",
                "Name on and subtype update")
        require(try Data(contentsOf: current) == artBytes, "Draft preparation does not write the device file")
        let noCache = NSMutableDictionary(dictionary: ["OtherRoot": "keep"])
        do { try store.prepareApply(noCache, productType: "", subtype: 1, changesName: false, deviceName: ""); fatalError("Missing CacheExtra accepted") }
        catch let message as String { require(message == "MobileGestalt is not vaild! Please restart the app.", "Missing CacheExtra error") }
        let noArtwork = NSMutableDictionary(dictionary: ["CacheExtra": NSMutableDictionary(dictionary: ["OtherFlag": true])])
        try store.prepareApply(noArtwork, productType: "", subtype: 1, changesName: true, deviceName: "X")
        require((noArtwork["CacheExtra"] as? NSMutableDictionary)?["oPeik/9e8lQWMszEjbPzng"] == nil,
                "Absent artwork retains historical no-insertion behavior")
        let empty = NSMutableDictionary(dictionary: ["CacheExtra": NSMutableDictionary()])
        do { try store.prepareApply(empty, productType: "", subtype: 1, changesName: false, deviceName: ""); fatalError("Empty CacheExtra accepted") }
        catch let message as String { require(message == "MobileGestalt is not vaild! Please restart the app.", "Empty CacheExtra error") }
        require(store.originalExportURL == saved, "Original export points at the saved snapshot")
        let temporary = root.appendingPathComponent("com.apple.MobileGestalt.plist")
        try Data("stale".utf8).write(to: temporary)
        require(try store.exportFilesystemSnapshot(to: temporary) == temporary, "Filesystem export URL")
        require(try Data(contentsOf: temporary) == artBytes, "Filesystem export preserves source bytes")
        try Data("stale again".utf8).write(to: temporary)
        require(try store.exportCurrentDraft(art, to: temporary) == temporary, "Draft export URL")
        let draftData = try Data(contentsOf: temporary)
        require(draftData.starts(with: Data("bplist".utf8)), "Draft export uses binary plist")
        let draft = try PropertyListSerialization.propertyList(from: draftData, options: [], format: nil) as! [String: Any]
        let draftExtra = draft["CacheExtra"] as! [String: Any]
        let draftArtwork = draftExtra["oPeik/9e8lQWMszEjbPzng"] as! [String: Any]
        require(draftArtwork["ArtworkDeviceSubType"] as? Int == 2796, "Draft export uses in-memory edits")
        require(try Data(contentsOf: current) == artBytes, "Export does not write source plist")
        require(try Data(contentsOf: saved) == brokenBackup, "Export does not replace saved snapshot")
        try FileManager.default.removeItem(at: current)
        do { _ = try store.exportFilesystemSnapshot(to: temporary); fatalError("Missing source exported") }
        catch { require(!FileManager.default.fileExists(atPath: temporary.path), "Stale temporary export removed on source failure") }
        print("PASS: original snapshot, mutable reads, drafts, artwork edits, binary exports, source preservation, missing/corrupt files and validation")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-gestalt-store-") as directory:
    folder = Path(directory)
    source = folder / "Test.swift"
    source.write_text(test)
    binary = folder / "verify"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library", str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")), str(root / app_source_path("EagleServices/Preferences/EagleMobileGestaltDocumentStore.swift")), str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
