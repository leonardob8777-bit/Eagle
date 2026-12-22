import CryptoKit
import Foundation

@main
enum MigrationDataPolicyChecks {
    private static let source = "/var/mobile/Containers/Data/Application/OLD-EAGLE"
    private static let target = "/var/mobile/Containers/Data/Application/NEW-EAGLE"

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("eagle-data-policy-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try preferences()
        try files(root)
        try malformedReceipts(root)
        try malformedGuardian(root)
        print("PASS: portable preferences, home aliases, original bytes, Wallet receipts and Guardian metadata survive migration; malformed trust is rejected")
    }

    private static func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func preferences() throws {
        let fonts = try JSONSerialization.data(withJSONObject: [[
            "name": "Original Font", "path": "/private" + source + "/Documents/Custom/font.ttf"
        ]])
        let opaque = Data(("user image bytes " + source).utf8)
        let prefs: [String: Any] = [
            "eagle.interfaceLanguage": "es",
            "eagle.wallet.themes.favorites.v1": ["theme-1", "theme-2"],
            "eagle.completeStyles.wallpaperPaths": ["/var/mobile/Library/keep", source + "/Documents/local"],
            "customfonts": fonts,
            "other.path": URL(fileURLWithPath: source + "/Documents/a b.png").absoluteString,
            "opaque": opaque,
            "eagle.engine.preferences.v1": Data("do not import offsets".utf8),
            "lara.offset.address": 42,
            "eagle.sbx.issuedToken": "do not transfer access",
            "eagle.auraStudio.activeSpringBoardPID": 234,
            "eagle.prepare.ready": true,
            "lara.kernprocoff": 123,
            "lara.allprocoff": 124,
            "lara.rootvnodeoff": 125,
            "lara.kernelcache_path": source + "/Documents/kernelcache",
            "lara.kernelcache_size": 1024,
            "lara.kernproc_size": 1024,
            "lara.mac_proc_enforce_off": 126,
            "lara.kernelcache.runtime_identity": Data("old access".utf8),
            "lara.t1sz_boot": 16,
            "eagle.files.securityScopedBookmark": Data("old permission".utf8),
            "eagle.scenes.pendingShortcut": "queued in previous installation",
            "eagle.scenes.pendingMoment": true,
        ]
        let result = try EagleMigrationDataPolicy.portablePreferences(prefs, sourceHome: source, targetHome: target)
        precondition(result["eagle.interfaceLanguage"] as? String == "es")
        precondition(result["eagle.wallet.themes.favorites.v1"] as? [String] == ["theme-1", "theme-2"])
        precondition(result["eagle.completeStyles.wallpaperPaths"] as? [String] ==
                     ["/var/mobile/Library/keep", target + "/Documents/local"])
        precondition(result["opaque"] as? Data == opaque, "Original binary data was interpreted as text")
        precondition(result["other.path"] as? String == URL(fileURLWithPath: target + "/Documents/a b.png").absoluteString)
        let remappedFonts = try JSONSerialization.jsonObject(with: result["customfonts"] as! Data) as! [[String: String]]
        precondition(remappedFonts.first?["path"] == target + "/Documents/Custom/font.ttf")
        for key in ["eagle.engine.preferences.v1", "lara.offset.address", "eagle.sbx.issuedToken",
                    "eagle.auraStudio.activeSpringBoardPID", "eagle.prepare.ready",
                    "lara.kernprocoff", "lara.allprocoff", "lara.rootvnodeoff", "lara.kernelcache_path",
                    "lara.kernelcache_size", "lara.kernproc_size", "lara.mac_proc_enforce_off",
                    "lara.kernelcache.runtime_identity", "lara.t1sz_boot", "eagle.files.securityScopedBookmark",
                    "eagle.scenes.pendingShortcut", "eagle.scenes.pendingMoment"] {
            precondition(result[key] == nil, "Runtime capability followed the new app identity")
        }
        try rejects {
            _ = try EagleMigrationDataPolicy.portablePreferences(
                ["path": source + "/Documents/../escape"], sourceHome: source, targetHome: target
            )
        }
        try rejects {
            _ = try EagleMigrationDataPolicy.portablePreferences(
                ["customfonts": Data("invalid JSON".utf8)], sourceHome: source, targetHome: target
            )
        }
    }

    private static func create(_ data: Data, relative: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    private static func plist(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    private static func walletReceipt(
        path: String, bytes: Data, in root: URL, version: Int = 2,
        sourcePath: String = "/private/var/mobile/Library/Passes/card.png"
    ) throws -> URL {
        var value: [String: Any] = [
            "version": version, "path": path, "byteCount": bytes.count, "sha256": sha(bytes)
        ]
        if version == 2 {
            value["sourcePath"] = sourcePath
            value["sourceIdentity"] = ["device": 1, "inode": 2]
        }
        return try create(
            JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
            relative: "Library/Application Support/EagleWalletBackupReceipts/" + sha(Data(path.utf8)) + ".json",
            in: root
        )
    }

    private static func checkpoint(_ snapshot: [String: Any], id: UUID) throws -> [String: Any] {
        var entries = snapshot["passcodeFiles"] as? [[String: Any]] ?? []
        if let card = snapshot["cardFile"] as? [String: Any] { entries.append(card) }
        let payload = try plist(snapshot)
        return [
            "formatVersion": 1, "id": id.uuidString, "createdAt": Date(),
            "title": "Original checkpoint", "components": ["passcode"],
            "snapshotPayload": payload, "snapshotDigest": sha(payload),
            "manifest": entries.map { entry -> [String: Any] in
                let bytes = entry["data"] as! Data
                return ["path": entry["path"]!, "byteCount": bytes.count, "digest": sha(bytes)]
            },
        ]
    }

    private static func files(_ parent: URL) throws {
        let root = parent.appendingPathComponent("valid")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let artwork = Data(("original bytes " + source).utf8)
        let backupRelative = "Library/Application Support/EagleHotd0gCardOriginals/" + String(repeating: "a", count: 64) + ".backup"
        let backup = try create(artwork, relative: backupRelative, in: root)
        let oldReceipt = try walletReceipt(path: source + "/" + backupRelative, bytes: artwork, in: root)
        let externalPath = "/private/var/mobile/Library/Passes/external.png.backup"
        let externalReceipt = try walletReceipt(path: externalPath, bytes: artwork, in: root, version: 1)
        let externalBytes = try Data(contentsOf: externalReceipt)
        let externalCount = try EagleMigrationDataPolicy.externalWalletReferenceCount(in: root, sourceHome: source)
        precondition(externalCount == 1)

        let file: [String: Any] = ["path": "/private" + source + "/Documents/original.png", "data": artwork]
        let snapshot: [String: Any] = [
            "createdAt": Date(), "passcodeFiles": [file], "installedWallpaperPaths": ["/var/mobile/Library/keep"],
            "changedComponents": ["passcode"],
        ]
        let undoURL = try create(try plist(snapshot), relative: "Library/Application Support/EagleCompleteStyles/LastChange.plist", in: root)
        let id = UUID()
        let guardianURL = try create(try plist(try checkpoint(snapshot, id: id)), relative: "Library/Application Support/Eagle/Guardian/" + id.uuidString + ".guardian", in: root)
        // An opaque snapshot has source-looking text in original image bytes,
        // but only external metadata paths. It must remain byte-for-byte equal.
        let externalSnapshot: [String: Any] = [
            "createdAt": Date(), "passcodeFiles": [["path": "/var/mobile/Library/original.png", "data": artwork]],
            "installedWallpaperPaths": [], "changedComponents": ["passcode"],
        ]
        let externalSnapshotBytes = try plist(externalSnapshot)
        let untouched = try create(externalSnapshotBytes, relative: "Library/Application Support/LaraCompleteStyles/PendingChange.plist", in: root)

        try EagleMigrationDataPolicy.remapStagedFiles(at: root, sourceHome: source, targetHome: target)
        let originalAfter = try Data(contentsOf: backup)
        precondition(originalAfter == artwork)
        precondition(!FileManager.default.fileExists(atPath: oldReceipt.path))
        let newReceipt = oldReceipt.deletingLastPathComponent().appendingPathComponent(sha(Data((target + "/" + backupRelative).utf8)) + ".json")
        let moved = try JSONSerialization.jsonObject(with: Data(contentsOf: newReceipt)) as! [String: Any]
        precondition(moved["path"] as? String == target + "/" + backupRelative)
        precondition(moved["sha256"] as? String == sha(artwork))
        precondition(moved["sourcePath"] as? String == "/private/var/mobile/Library/Passes/card.png")
        let externalAfter = try Data(contentsOf: externalReceipt)
        precondition(externalAfter == externalBytes, "Migration rewrote an external receipt")
        let untouchedAfter = try Data(contentsOf: untouched)
        precondition(untouchedAfter == externalSnapshotBytes, "Original payload text was rewritten")
        let undo = try PropertyListSerialization.propertyList(from: Data(contentsOf: undoURL), format: nil) as! [String: Any]
        let undoFile = (undo["passcodeFiles"] as! [[String: Any]])[0]
        precondition(undoFile["path"] as? String == target + "/Documents/original.png")
        precondition(undoFile["data"] as? Data == artwork)
        let guardian = try PropertyListSerialization.propertyList(from: Data(contentsOf: guardianURL), format: nil) as! [String: Any]
        let payload = guardian["snapshotPayload"] as! Data
        precondition(guardian["snapshotDigest"] as? String == sha(payload))
        let guardianSnapshot = try PropertyListSerialization.propertyList(from: payload, format: nil) as! [String: Any]
        let guardianFile = (guardianSnapshot["passcodeFiles"] as! [[String: Any]])[0]
        precondition(guardianFile["path"] as? String == target + "/Documents/original.png")
        precondition(guardianFile["data"] as? Data == artwork)
        let manifest = guardian["manifest"] as! [[String: Any]]
        precondition(manifest[0]["path"] as? String == target + "/Documents/original.png")
        precondition(manifest[0]["digest"] as? String == sha(artwork))
    }

    private static func malformedReceipts(_ parent: URL) throws {
        let root = parent.appendingPathComponent("corrupt-receipt")
        let bytes = Data("original".utf8)
        let relative = "Library/Application Support/EagleHotd0gCardOriginals/" + String(repeating: "b", count: 64) + ".backup"
        let backup = try create(bytes, relative: relative, in: root)
        _ = try walletReceipt(path: source + "/" + relative, bytes: Data("wrong".utf8), in: root)
        try rejects { try EagleMigrationDataPolicy.remapStagedFiles(at: root, sourceHome: source, targetHome: target) }
        let after = try Data(contentsOf: backup)
        precondition(after == bytes, "Rejecting a receipt changed original artwork")

        let sourcePinRoot = parent.appendingPathComponent("source-pin")
        _ = try create(bytes, relative: relative, in: sourcePinRoot)
        _ = try walletReceipt(path: source + "/" + relative, bytes: bytes, in: sourcePinRoot,
                              sourcePath: source + "/Documents/source.png")
        try rejects { try EagleMigrationDataPolicy.remapStagedFiles(at: sourcePinRoot, sourceHome: source, targetHome: target) }

        let linkRoot = parent.appendingPathComponent("linked-root")
        try FileManager.default.createDirectory(at: linkRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkRoot.appendingPathComponent("Library"), withDestinationURL: root.appendingPathComponent("Library"))
        try rejects { try EagleMigrationDataPolicy.remapStagedFiles(at: linkRoot, sourceHome: source, targetHome: target) }
    }

    private static func malformedGuardian(_ parent: URL) throws {
        let root = parent.appendingPathComponent("corrupt-guardian")
        let id = UUID()
        let snapshot: [String: Any] = [
            "passcodeFiles": [["path": source + "/Documents/original", "data": Data("original".utf8)]],
            "installedWallpaperPaths": [], "changedComponents": ["passcode"],
        ]
        var guardian = try checkpoint(snapshot, id: id)
        guardian["snapshotDigest"] = String(repeating: "0", count: 64)
        let original = try plist(guardian)
        let url = try create(original, relative: "Library/Application Support/Eagle/Guardian/" + id.uuidString + ".guardian", in: root)
        try rejects { try EagleMigrationDataPolicy.remapStagedFiles(at: root, sourceHome: source, targetHome: target) }
        let after = try Data(contentsOf: url)
        precondition(after == original, "Invalid Guardian data was rewritten as trusted")
    }

    private static func rejects(_ operation: () throws -> Void) throws {
        do { try operation() }
        catch { return }
        preconditionFailure("An invalid migration was accepted")
    }
}
