import CryptoKit
import Darwin
import Foundation

@MainActor
final class EagleStyleResourceCache {
    private let directory: URL
    private let legacyDirectory: URL
    private let defaults: UserDefaults
    private let fm: FileManager
    private let clearedKey = "eagle.completeStyles.cacheMigration.cleared"
    private let handledPrefix = "eagle.completeStyles.cacheMigration.handled."
    private let recordPrefix = Data("EagleStyleCacheV2\n".utf8)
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
        let record = recordPath(in: directory, key: key)
        if entryExists(record) {
            markHandled(key)
            return verifiedData(at: record, maximumSize: maximumSize)
        }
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
        let record = recordPath(in: directory, key: key)
        for entry in [current.data, current.digest, record] where entryExists(entry) {
            let attributes = try fm.attributesOfItem(atPath: entry.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        // One atomic file keeps the payload and its digest in the same
        // generation. A failed refresh leaves the previous verified entry.
        var encoded = recordPrefix
        encoded.append(contentsOf: digest(data).utf8)
        encoded.append(0x0A)
        encoded.append(data)
        try encoded.write(to: record, options: .atomic)
    }

    func remove(_ url: URL) {
        let key = resourceKey(url)
        markHandled(key)
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return }
        defer { Darwin.close(descriptor) }
        // These names represent cache files. unlinkat never descends into a
        // directory substituted at one of the names, even if it changes now.
        for name in [key + ".entry", key + ".resource", key + ".sha256"] {
            _ = name.withCString { Darwin.unlinkat(descriptor, $0, 0) }
        }
    }

    @discardableResult
    func clear() -> Bool {
        legacyCleared = true
        defaults.set(true, forKey: clearedKey)
        var complete = true
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        if descriptor >= 0 {
            if let stream = Darwin.fdopendir(descriptor) {
                defer { Darwin.closedir(stream) }
                var cacheNames = [String]()
                var stagingNames = [String]()
                while true {
                    errno = 0
                    guard let entry = Darwin.readdir(stream) else {
                        if errno != 0 { complete = false }
                        break
                    }
                    let name = withUnsafePointer(to: &entry.pointee.d_name.0) {
                        String(cString: $0)
                    }
                    if isCacheEntryName(name) { cacheNames.append(name) }
                    if isMigrationDirectoryName(name) { stagingNames.append(name) }
                }
                for name in cacheNames {
                    // The directory descriptor stays pinned for both passes.
                    // unlinkat removes files and links without descending into
                    // an unexpected directory at a cache entry name.
                    if name.withCString({ Darwin.unlinkat(descriptor, $0, 0) }) != 0 && errno != ENOENT {
                        complete = false
                    }
                }
                for name in stagingNames {
                    let stagingDescriptor = name.withCString {
                        Darwin.openat(descriptor, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    }
                    guard stagingDescriptor >= 0 else {
                        if errno != ENOENT { complete = false }
                        continue
                    }
                    for child in ["resource", "sha256"] {
                        if child.withCString({ Darwin.unlinkat(stagingDescriptor, $0, 0) }) != 0 && errno != ENOENT {
                            complete = false
                        }
                    }
                    Darwin.close(stagingDescriptor)
                    // An unexpected child keeps the directory nonempty, so
                    // this removes only an interrupted migration we own.
                    if name.withCString({ Darwin.unlinkat(descriptor, $0, AT_REMOVEDIR) }) != 0 && errno != ENOENT {
                        complete = false
                    }
                }
            } else {
                complete = false
                Darwin.close(descriptor)
            }
        } else if errno != ENOENT {
            complete = false
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            complete = false
        }
        return complete
    }

    private func isCacheEntryName(_ name: String) -> Bool {
        let suffixes = [".entry", ".resource", ".sha256"]
        guard let suffix = suffixes.first(where: { name.hasSuffix($0) }) else { return false }
        let key = name.dropLast(suffix.count).utf8
        return key.count == 64 && key.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    private func isMigrationDirectoryName(_ name: String) -> Bool {
        let prefix = ".migration-"
        return name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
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

    private func recordPath(in folder: URL, key: String) -> URL {
        folder.appendingPathComponent(key + ".entry")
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

    private func verifiedData(at record: URL, maximumSize: Int) -> Data? {
        let headerSize = recordPrefix.count + 65
        guard maximumSize > 0, maximumSize <= Int.max - headerSize,
              isDirectory(record.deletingLastPathComponent()),
              let attributes = try? fm.attributesOfItem(atPath: record.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              size.int64Value > Int64(headerSize),
              size.int64Value <= Int64(maximumSize + headerSize),
              let bytes = try? Data(contentsOf: record, options: .mappedIfSafe),
              bytes.count > headerSize, bytes.count <= maximumSize + headerSize,
              bytes.starts(with: recordPrefix),
              bytes[recordPrefix.count + 64] == 0x0A else { return nil }
        let data = bytes.subdata(in: headerSize..<bytes.count)
        let expected = bytes.subdata(in: recordPrefix.count..<(recordPrefix.count + 64))
        return Data(digest(data).utf8) == expected ? data : nil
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
