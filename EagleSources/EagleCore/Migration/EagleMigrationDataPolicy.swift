import CryptoKit
import Darwin
import Foundation

/// Data-only policy for a transfer between Eagle identities. It never grants
/// access, touches a system target or interprets original artwork as metadata.
nonisolated enum EagleMigrationDataPolicy {
    static let legacyBundleIdentifier = "com.leonardobaptiste.laracustom"
    static let bundleIdentifier = "app.eagle.personalization"

    enum Failure: Error, Equatable {
        case invalidHome
        case invalidPreferences
        case unsafePath
        case corruptRecord(String)
        case metadataTooLarge(String)
        case receiptCollision
    }

    private static let maximumMetadataBytes = 256 * 1024 * 1024
    private static let maximumReceiptBytes = 1024
    private static let walletRoot = "Library/Application Support/EagleHotd0gCardOriginals/"
    private static let receiptsRoot = "Library/Application Support/EagleWalletBackupReceipts"

    private struct WalletReceipt: Decodable {
        struct Identity: Decodable { let device: UInt64; let inode: UInt64 }
        let version: Int
        let path: String
        let byteCount: Int
        let sha256: String
        let sourcePath: String?
        let sourceIdentity: Identity?
    }

    private struct GuardianRecord: Decodable {
        struct Entry: Decodable { let path: String; let byteCount: Int; let digest: String }
        let formatVersion: Int
        let id: UUID
        let createdAt: Date
        let title: String
        let components: [String]
        let snapshotPayload: Data
        let snapshotDigest: String
        let manifest: [Entry]
    }

    /// Preserve only values stored by this application, not merged/global
    /// defaults. Runtime capabilities and offsets cannot follow a new identity.
    static func portablePreferences(
        _ domain: [String: Any], sourceHome: String, targetHome: String
    ) throws -> [String: Any] {
        let homes = try Homes(source: sourceHome, target: targetHome)
        guard PropertyListSerialization.propertyList(domain, isValidFor: .binary) else {
            throw Failure.invalidPreferences
        }
        var result: [String: Any] = [:]
        for (key, value) in domain where !isRuntimePreference(key) {
            if key == "customfonts" {
                guard let data = value as? Data,
                      var fonts = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    throw Failure.invalidPreferences
                }
                for index in fonts.indices {
                    guard let path = fonts[index]["path"] as? String,
                          fonts[index]["name"] is String else { throw Failure.invalidPreferences }
                    fonts[index]["path"] = try homes.remap(path)
                }
                result[key] = try JSONSerialization.data(withJSONObject: fonts, options: [.sortedKeys])
            } else {
                result[key] = try remapPropertyList(value, homes: homes, depth: 0)
            }
        }
        guard PropertyListSerialization.propertyList(result, isValidFor: .binary) else {
            throw Failure.invalidPreferences
        }
        return result
    }

    /// The caller has already extracted and verified a private staging tree.
    /// Only known metadata is rewritten. Original PNGs, movies, fonts and
    /// binary fields in snapshots remain byte-for-byte copies.
    static func remapStagedFiles(
        at snapshot: URL, sourceHome: String, targetHome: String
    ) throws {
        let homes = try Homes(source: sourceHome, target: targetHome)
        try requireDirectory(snapshot)
        try remapWalletReceipts(snapshot, homes: homes)
        for root in ["EagleCompleteStyles", "LaraCompleteStyles"] {
            for name in ["LastChange.plist", "PendingChange.plist", "OriginalPasscode.plist"] {
                let relative = "Library/Application Support/\(root)/\(name)"
                guard let url = try existingFile(relative, in: snapshot),
                      try containsSourceHome(url, homes: homes) else { continue }
                let data = try metadata(at: url)
                let original = try PropertyListSerialization.propertyList(from: data, format: nil)
                let updated = try remapSnapshot(original, homes: homes)
                if !plistEqual(original, updated) {
                    let encoded = try PropertyListSerialization.data(
                        fromPropertyList: updated, format: .binary, options: 0
                    )
                    try encoded.write(to: url, options: .atomic)
                }
            }
        }
        let guardian = "Library/Application Support/Eagle/Guardian"
        if let directory = try existingDirectory(guardian, in: snapshot) {
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where url.pathExtension == "guardian" {
                guard try existingFile(guardian + "/" + url.lastPathComponent, in: snapshot) != nil,
                      try containsSourceHome(url, homes: homes) else { continue }
                try remapGuardian(url, homes: homes)
            }
        }
    }

    /// Counts metadata referring to backups that remain outside Eagle's
    /// container. No external bytes are read or copied by this policy.
    static func externalWalletReferenceCount(in snapshot: URL, sourceHome: String) throws -> Int {
        let homes = try Homes(source: sourceHome, target: sourceHome)
        try requireDirectory(snapshot)
        guard let directory = try existingDirectory(receiptsRoot, in: snapshot) else { return 0 }
        var count = 0
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where url.pathExtension == "json" {
            let record = try receipt(at: url)
            guard let path = record["path"] as? String else { throw Failure.corruptRecord(url.lastPathComponent) }
            if try homes.relative(path) == nil { count += 1 }
        }
        return count
    }

    private static func isRuntimePreference(_ key: String) -> Bool {
        let lower = key.lowercased()
        let exact: Set<String> = [
            "eagle.engine.preferences.v1", "eagle.sbx.issuedtoken", "lara.sbx.issuedtoken",
            "sbxready", "kfdready", "vfsready", "prepared", "kernelbase", "kernelslide",
            "eagle.posterboard.prepareduuid", "eagle.posterboard.saveduuid",
            "eagle.scenes.pendingshortcut", "eagle.scenes.pendingmoment",
            // Otherwise the first launch could rebuild the omitted engine
            // store from these historical values and revive stale offsets.
            "lara.kernprocoff", "lara.allprocoff", "lara.rootvnodeoff",
            "lara.kernelcache_path", "lara.kernelcache_size", "lara.kernproc_size",
            "lara.mac_proc_enforce_off", "lara.kernelcache.runtime_identity", "lara.t1sz_boot",
        ]
        if exact.contains(lower) || lower.hasPrefix("apple") || lower.hasPrefix("ns") ||
            lower.hasPrefix("com.apple.") || lower.hasPrefix("lara.offset.") ||
            lower.hasPrefix("eagle.offset.") || lower.hasPrefix("eagle.engine.") ||
            lower.hasPrefix("eagle.prepare.") || lower.hasPrefix("eagle.remotecall.") {
            return true
        }
        return lower.contains("springboardpid") || lower.hasSuffix(".sessiontoken") ||
            lower.hasSuffix(".accesstoken") || lower.hasSuffix(".sandboxextension") ||
            lower == "bookmark" || lower.hasSuffix(".bookmark") ||
            lower.hasSuffix(".bookmarkdata") || lower.hasSuffix(".securityscopedbookmark") ||
            lower.hasSuffix(".ready") || lower.hasSuffix(".prepared")
    }

    private struct Homes {
        let source: String
        let target: String
        let aliases: [String]

        init(source: String, target: String) throws {
            for home in [source, target] {
                guard home.hasPrefix("/"), home != "/", !home.contains("\0"),
                      !home.hasSuffix("/"),
                      URL(fileURLWithPath: home).standardizedFileURL.path == home else {
                    throw Failure.invalidHome
                }
            }
            self.source = source
            self.target = target
            if source.hasPrefix("/var/") { aliases = [source, "/private" + source] }
            else if source.hasPrefix("/private/var/") { aliases = [source, String(source.dropFirst(8))] }
            else { aliases = [source] }
        }

        func relative(_ path: String) throws -> String? {
            for home in aliases {
                if path == home { return "" }
                guard path.hasPrefix(home + "/") else { continue }
                let relative = String(path.dropFirst(home.count + 1))
                try EagleMigrationDataPolicy.requireRelative(relative)
                return relative
            }
            return nil
        }

        func remap(_ value: String) throws -> String {
            if let relative = try relative(value) {
                return relative.isEmpty ? target : target + "/" + relative
            }
            if value.hasPrefix("file:"), let url = URL(string: value), url.isFileURL,
               url.host == nil || url.host == "" || url.host == "localhost",
               let relative = try relative(url.path) {
                return URL(fileURLWithPath: relative.isEmpty ? target : target + "/" + relative).absoluteString
            }
            return value
        }
    }

    private static func remapPropertyList(_ value: Any, homes: Homes, depth: Int) throws -> Any {
        guard depth <= 64 else { throw Failure.invalidPreferences }
        if let string = value as? String { return try homes.remap(string) }
        if let array = value as? [Any] {
            return try array.map { try remapPropertyList($0, homes: homes, depth: depth + 1) }
        }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, entry) in dictionary {
                let mapped = try homes.remap(key)
                guard result[mapped] == nil else { throw Failure.invalidPreferences }
                result[mapped] = try remapPropertyList(entry, homes: homes, depth: depth + 1)
            }
            return result
        }
        return value // Opaque Data and original artwork are never decoded here.
    }

    private static func remapSnapshot(_ original: Any, homes: Homes) throws -> Any {
        if let entries = original as? [[String: Any]] {
            return try entries.map { try remapFileEntry($0, homes: homes) }
        }
        guard var record = original as? [String: Any] else { throw Failure.corruptRecord("snapshot") }
        for key in ["passcodeFiles", "wallpaperFilesToRestore"] {
            if let raw = record[key] {
                guard let entries = raw as? [[String: Any]] else { throw Failure.corruptRecord(key) }
                record[key] = try entries.map { try remapFileEntry($0, homes: homes) }
            }
        }
        if let raw = record["cardFile"] {
            guard let entry = raw as? [String: Any] else { throw Failure.corruptRecord("cardFile") }
            record["cardFile"] = try remapFileEntry(entry, homes: homes)
        }
        for key in ["installedWallpaperPaths", "wallpaperDirectoriesToRestore"] {
            if let raw = record[key] {
                guard let paths = raw as? [String] else { throw Failure.corruptRecord(key) }
                record[key] = try paths.map { try homes.remap($0) }
            }
        }
        return record
    }

    private static func remapFileEntry(_ original: [String: Any], homes: Homes) throws -> [String: Any] {
        guard let path = original["path"] as? String, original["data"] is Data else {
            throw Failure.corruptRecord("file snapshot")
        }
        var entry = original
        entry["path"] = try homes.remap(path)
        return entry
    }

    private static func remapGuardian(_ url: URL, homes: Homes) throws {
        let original = try metadata(at: url)
        guard let decoded = try? PropertyListDecoder().decode(GuardianRecord.self, from: original),
              decoded.formatVersion == 1,
              UUID(uuidString: url.deletingPathExtension().lastPathComponent) == decoded.id,
              var checkpoint = try PropertyListSerialization.propertyList(from: original, format: nil) as? [String: Any],
              decoded.snapshotDigest == digest(decoded.snapshotPayload),
              let manifest = checkpoint["manifest"] as? [[String: Any]],
              let snapshot = try PropertyListSerialization.propertyList(from: decoded.snapshotPayload, format: nil) as? [String: Any] else {
            throw Failure.corruptRecord(url.lastPathComponent)
        }
        let files = try snapshotFiles(snapshot)
        guard files.count <= 576, Set(files.map { $0.path }).count == files.count,
              manifest.count == files.count else { throw Failure.corruptRecord(url.lastPathComponent) }
        var expected: [String: (Int, String)] = [:]
        for entry in manifest {
            guard let path = entry["path"] as? String,
                  let size = entry["byteCount"] as? Int,
                  let sha = entry["digest"] as? String,
                  expected[path] == nil else { throw Failure.corruptRecord("Guardian manifest") }
            expected[path] = (size, sha)
        }
        for file in files {
            guard !file.data.isEmpty, file.data.count <= 64 * 1024 * 1024,
                  expected[file.path]?.0 == file.data.count,
                  expected[file.path]?.1 == digest(file.data) else { throw Failure.corruptRecord("Guardian manifest") }
        }
        let updated = try remapSnapshot(snapshot, homes: homes)
        guard !plistEqual(snapshot, updated) else { return }
        let mappedPaths = try files.map { try homes.remap($0.path) }
        guard Set(mappedPaths).count == files.count else { throw Failure.corruptRecord("Guardian path collision") }
        let updatedPayload = try PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
        checkpoint["snapshotPayload"] = updatedPayload
        checkpoint["snapshotDigest"] = digest(updatedPayload)
        checkpoint["manifest"] = try manifest.map { entry in
            var updated = entry
            updated["path"] = try homes.remap(entry["path"] as! String)
            return updated
        }
        try PropertyListSerialization.data(fromPropertyList: checkpoint, format: .binary, options: 0)
            .write(to: url, options: .atomic)
    }

    private static func snapshotFiles(_ snapshot: [String: Any]) throws -> [(path: String, data: Data)] {
        var entries: [[String: Any]] = []
        for key in ["passcodeFiles", "wallpaperFilesToRestore"] {
            if let value = snapshot[key] {
                guard let files = value as? [[String: Any]] else { throw Failure.corruptRecord(key) }
                entries += files
            }
        }
        if let value = snapshot["cardFile"] {
            guard let entry = value as? [String: Any] else { throw Failure.corruptRecord("cardFile") }
            entries.append(entry)
        }
        return try entries.map {
            guard let path = $0["path"] as? String, let data = $0["data"] as? Data else {
                throw Failure.corruptRecord("file snapshot")
            }
            return (path, data)
        }
    }

    private static func remapWalletReceipts(_ snapshot: URL, homes: Homes) throws {
        guard let directory = try existingDirectory(receiptsRoot, in: snapshot) else { return }
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where url.pathExtension == "json" {
            _ = try existingFile(receiptsRoot + "/" + url.lastPathComponent, in: snapshot)
            var record = try receipt(at: url)
            let path = record["path"] as! String
            guard url.lastPathComponent == digest(Data(path.utf8)) + ".json" else {
                throw Failure.corruptRecord(url.lastPathComponent)
            }
            guard let relative = try homes.relative(path) else { continue }
            if let sourcePath = record["sourcePath"] as? String,
               try homes.relative(sourcePath) != nil {
                // Copying an app-container target gives it a new inode. Do
                // not turn the old sourceIdentity into trust for that copy.
                throw Failure.corruptRecord("Wallet source identity belongs to the old container")
            }
            guard relative.hasPrefix(walletRoot),
                  let original = try existingFile(relative, in: snapshot) else { throw Failure.corruptRecord("Wallet original") }
            let bytes = try EagleBoundedDownloadedData.read(at: original, maximumBytes: 16 * 1024 * 1024)
            guard record["byteCount"] as? Int == bytes.count,
                  record["sha256"] as? String == digest(bytes) else { throw Failure.corruptRecord("Wallet original") }
            let newPath = try homes.remap(path)
            if newPath == path { continue }
            record["path"] = newPath
            let destination = directory.appendingPathComponent(digest(Data(newPath.utf8)) + ".json")
            guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.receiptCollision }
            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            guard data.count <= maximumReceiptBytes else { throw Failure.metadataTooLarge("Wallet receipt") }
            try data.write(to: destination, options: .withoutOverwriting)
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func receipt(at url: URL) throws -> [String: Any] {
        let data = try EagleBoundedDownloadedData.read(at: url, maximumBytes: maximumReceiptBytes)
        guard let decoded = try? JSONDecoder().decode(WalletReceipt.self, from: data),
              let record = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              decoded.version == 1 || decoded.version == 2,
              decoded.path.hasPrefix("/"), !decoded.path.contains("\0"),
              decoded.byteCount > 0, decoded.sha256.count == 64,
              decoded.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              url.lastPathComponent == digest(Data(decoded.path.utf8)) + ".json",
              (decoded.version == 1
               ? decoded.sourcePath == nil && decoded.sourceIdentity == nil
               : decoded.sourcePath?.hasPrefix("/") == true &&
                 decoded.sourceIdentity?.inode != nil && decoded.sourceIdentity?.inode != 0) else {
            throw Failure.corruptRecord(url.lastPathComponent)
        }
        return record
    }

    private static func requireRelative(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.contains("\0"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Failure.unsafePath }
    }

    private static func requireDirectory(_ url: URL) throws {
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw Failure.unsafePath }
    }

    private static func existingDirectory(_ relative: String, in snapshot: URL) throws -> URL? {
        try requireRelative(relative)
        var url = snapshot
        for component in relative.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: true)
            var info = stat()
            if Darwin.lstat(url.path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw Failure.unsafePath
            }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw Failure.unsafePath }
        }
        return url
    }

    private static func existingFile(_ relative: String, in snapshot: URL) throws -> URL? {
        try requireRelative(relative)
        let parts = relative.split(separator: "/").map(String.init)
        let directory: URL
        if parts.count == 1 { directory = snapshot }
        else {
            guard let parent = try existingDirectory(parts.dropLast().joined(separator: "/"), in: snapshot) else { return nil }
            directory = parent
        }
        let url = directory.appendingPathComponent(parts.last!)
        var info = stat()
        if Darwin.lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw Failure.unsafePath
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else { throw Failure.unsafePath }
        return url
    }

    /// Stream the immutable staging file to avoid decoding a large recovery
    /// blob that contains no references to the old container. ASCII and UTF16
    /// plist representations are both considered; binary image fields stay opaque.
    private static func containsSourceHome(_ url: URL, homes: Homes) throws -> Bool {
        let patterns = homes.aliases.flatMap { home -> [Data] in
            [Data(home.utf8), home.data(using: .utf16BigEndian)!, home.data(using: .utf16LittleEndian)!]
        }
        let overlap = patterns.map(\.count).max() ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var tail = Data()
        while let next = try handle.read(upToCount: 64 * 1024), !next.isEmpty {
            tail.append(next)
            if patterns.contains(where: { tail.range(of: $0) != nil }) { return true }
            tail = Data(tail.suffix(overlap))
        }
        return false
    }

    private static func metadata(at url: URL) throws -> Data {
        do { return try EagleBoundedDownloadedData.read(at: url, maximumBytes: maximumMetadataBytes) }
        catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw Failure.metadataTooLarge(url.lastPathComponent)
        }
    }

    private static func plistEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        (lhs as AnyObject).isEqual(rhs)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
