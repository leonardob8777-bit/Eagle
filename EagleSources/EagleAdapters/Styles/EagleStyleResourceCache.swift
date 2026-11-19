import CryptoKit
import Foundation

@MainActor
final class EagleStyleResourceCache {
    private let directory: URL
    private let legacyDirectory: URL
    private let defaults: UserDefaults
    private let fm: FileManager
    private let clearedKey = "eagle.completeStyles.cacheMigration.cleared"
    private let handledPrefix = "eagle.completeStyles.cacheMigration.handled."
    private var handledKeys = Set<String>()
    private var legacyCleared = false

    init(cachesDirectory: URL, defaults: UserDefaults, fileManager: FileManager = .default) {
        directory = cachesDirectory.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
        legacyDirectory = cachesDirectory.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        self.defaults = defaults
        fm = fileManager
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func verifiedData(for url: URL, maximumSize: Int) -> Data? {
        let key = resourceKey(url)
        let current = paths(in: directory, key: key)
        if entryExists(current.data) || entryExists(current.digest) {
            markHandled(key)
            return verifiedData(at: current, maximumSize: maximumSize)
        }
        guard !legacyCleared, !handledKeys.contains(key),
              defaults.object(forKey: clearedKey) == nil,
              defaults.object(forKey: handledPrefix + key) == nil else { return nil }
        // One lazy import per resource. Removal, refresh and cache eviction must
        // not bring an older copy back after this resource has been handled.
        markHandled(key)
        guard let data = verifiedData(
            at: paths(in: legacyDirectory, key: key), maximumSize: maximumSize
        ) else { return nil }
        try? importLegacy(data, to: current)
        return verifiedData(at: current, maximumSize: maximumSize)
    }

    func store(_ data: Data, for url: URL) throws {
        let key = resourceKey(url)
        markHandled(key)
        guard isDirectory(directory) else { throw CocoaError(.fileWriteUnknown) }
        let current = paths(in: directory, key: key)
        for entry in [current.data, current.digest] where entryExists(entry) {
            let attributes = try fm.attributesOfItem(atPath: entry.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        do {
            try data.write(to: current.data, options: .atomic)
            try digest(data).write(to: current.digest, atomically: true, encoding: .utf8)
        } catch {
            try? fm.removeItem(at: current.data)
            try? fm.removeItem(at: current.digest)
            throw error
        }
    }

    func remove(_ url: URL) {
        let key = resourceKey(url)
        markHandled(key)
        guard isDirectory(directory) else { return }
        let current = paths(in: directory, key: key)
        try? fm.removeItem(at: current.data)
        try? fm.removeItem(at: current.digest)
    }

    func clear() {
        legacyCleared = true
        defaults.set(true, forKey: clearedKey)
        try? fm.removeItem(at: directory)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func markHandled(_ key: String) {
        handledKeys.insert(key)
        if defaults.object(forKey: handledPrefix + key) == nil {
            defaults.set(true, forKey: handledPrefix + key)
        }
    }

    private func resourceKey(_ url: URL) -> String {
        digest(Data(url.absoluteString.utf8))
    }

    private func paths(in folder: URL, key: String) -> (data: URL, digest: URL) {
        (folder.appendingPathComponent(key + ".resource"), folder.appendingPathComponent(key + ".sha256"))
    }

    private func entryExists(_ url: URL) -> Bool {
        do {
            _ = try fm.attributesOfItem(atPath: url.path)
            return true
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return false
        } catch {
            return true
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }

    private func verifiedData(at pair: (data: URL, digest: URL), maximumSize: Int) -> Data? {
        guard maximumSize > 0, isDirectory(pair.data.deletingLastPathComponent()),
              let attributes = try? fm.attributesOfItem(atPath: pair.data.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.int64Value > 0,
              size.int64Value <= Int64(maximumSize),
              let digestAttributes = try? fm.attributesOfItem(atPath: pair.digest.path),
              digestAttributes[.type] as? FileAttributeType == .typeRegular,
              (digestAttributes[.size] as? NSNumber)?.intValue == 64,
              let data = try? Data(contentsOf: pair.data, options: .mappedIfSafe),
              !data.isEmpty, data.count <= maximumSize,
              let expected = try? String(contentsOf: pair.digest, encoding: .utf8),
              digest(data) == expected else { return nil }
        return data
    }

    private func importLegacy(_ data: Data, to pair: (data: URL, digest: URL)) throws {
        guard isDirectory(directory) else { throw CocoaError(.fileWriteUnknown) }
        let staging = directory.appendingPathComponent(".migration-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? fm.removeItem(at: staging) }
        let stagedData = staging.appendingPathComponent("resource")
        let stagedDigest = staging.appendingPathComponent("sha256")
        let expectedDigest = digest(data)
        try data.write(to: stagedData, options: .withoutOverwriting)
        try Data(expectedDigest.utf8).write(to: stagedDigest, options: .withoutOverwriting)
        guard try Data(contentsOf: stagedData, options: .mappedIfSafe) == data,
              try String(contentsOf: stagedDigest, encoding: .utf8) == expectedDigest else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Both files are complete before publication; link never replaces a
        // concurrent destination. Only a verified final pair can be used.
        try fm.linkItem(at: stagedData, to: pair.data)
        try fm.linkItem(at: stagedDigest, to: pair.digest)
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
