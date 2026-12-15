import CryptoKit
import Darwin
import Foundation

@MainActor
final class EagleStyleResourceCache {
    private let directory: URL
    private let legacyDirectory: URL
    private let defaults: UserDefaults
    private let fm: FileManager
    private let retirement: EagleStyleLegacyRetirement
    private let clearedKey = "eagle.completeStyles.cacheMigration.cleared"
    private let handledPrefix = "eagle.completeStyles.cacheMigration.handled."
    private let recordPrefix = Data("EagleStyleCacheV2\n".utf8)
    private var handledKeys = Set<String>()
    private var legacyCleared = false
    private var retirementBackfilled = false

    init(
        cachesDirectory: URL,
        defaults: UserDefaults,
        fileManager: FileManager = .default,
        retirementDirectory: URL? = nil
    ) {
        directory = cachesDirectory.appendingPathComponent("EagleCompleteStyles", isDirectory: true)
        legacyDirectory = cachesDirectory.appendingPathComponent("LaraCompleteStyles", isDirectory: true)
        self.defaults = defaults
        fm = fileManager
        retirement = EagleStyleLegacyRetirement(
            directory: retirementDirectory ??
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        )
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
        let defaultsCleared = defaults.object(forKey: clearedKey) != nil
        if defaultsCleared && !retirementBackfilled {
            retirementBackfilled = retirement.establish()
        }
        guard !legacyCleared, !handledKeys.contains(key),
              !defaultsCleared,
              defaults.object(forKey: handledPrefix + key) == nil,
              retirement.status() == .absent,
              retirement.itemStatus(for: key) == .absent else { return nil }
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

    func remove(_ url: URL) -> Bool {
        let key = resourceKey(url)
        // Persist the per-resource retirement before removing current files.
        // A dropped preferences write must not import the old Lara copy later.
        guard retirement.establishItem(for: key) else { return false }
        markHandled(key)
        let descriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return errno == ENOENT }
        defer { Darwin.close(descriptor) }
        // These names represent cache files. unlinkat never descends into a
        // directory substituted at one of the names, even if it changes now.
        var complete = true
        for name in [key + ".entry", key + ".resource", key + ".sha256"] {
            if name.withCString({ Darwin.unlinkat(descriptor, $0, 0) }) != 0 && errno != ENOENT {
                complete = false
            }
        }
        return complete
    }

    @discardableResult
    func clear() -> Bool {
        // The durable marker is committed before any cache entry is removed.
        // If it cannot be synced, leave existing entries in place and report
        // an incomplete clear instead of allowing legacy data to reappear.
        guard retirement.establish() else { return false }
        retirementBackfilled = true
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

/// A zero-byte tombstone outside Caches. iOS may evict the cache directory,
/// so preferences alone cannot retire the old Lara cache after a clear.
private struct EagleStyleLegacyRetirement {
    enum Status { case absent, present, blocked }
    private enum Directory { case opened(Int32), missing, blocked }

    let directory: URL
    private let name = ".eagle-complete-styles-legacy-retired.v1"
    private let lockName = ".eagle-complete-styles-item.lock"
    private let itemPrefix = ".eagle-complete-styles-item-"
    private let itemSuffix = ".v1"
    private let maximumItemMarkers = 1024
    private let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    func status() -> Status {
        markerStatus(name)
    }

    func itemStatus(for key: String) -> Status {
        guard validKey(key) else { return .blocked }
        return markerStatus(itemName(for: key))
    }

    private func markerStatus(_ markerName: String) -> Status {
        switch openDirectory(create: false) {
        case .missing: return .absent
        case .blocked: return .blocked
        case .opened(let directoryFD):
            defer { Darwin.close(directoryFD) }
            return markerStatus(markerName, in: directoryFD)
        }
    }

    private func markerStatus(_ markerName: String, in directoryFD: Int32) -> Status {
        let descriptor = markerName.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return errno == ENOENT ? .absent : .blocked }
        defer { Darwin.close(descriptor) }
        return isValid(descriptor, named: markerName, in: directoryFD) ? .present : .blocked
    }

    func establish() -> Bool {
        guard case .opened(let directoryFD) = openDirectory(create: true) else { return false }
        defer { Darwin.close(directoryFD) }
        return establishMarker(name, in: directoryFD)
    }

    private func establishMarker(_ markerName: String, in directoryFD: Int32) -> Bool {
        var descriptor = markerName.withCString {
            Darwin.openat(
                directoryFD, $0,
                O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                mode_t(0o600)
            )
        }
        if descriptor < 0 {
            guard errno == EEXIST else { return false }
            descriptor = markerName.withCString {
                Darwin.openat(directoryFD, $0, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            }
        }
        guard descriptor >= 0 else { return false }
        let valid = isValid(descriptor, named: markerName, in: directoryFD)
        let synced = valid && Darwin.fsync(descriptor) == 0
        let closed = Darwin.close(descriptor) == 0
        guard synced, closed, Darwin.fsync(directoryFD) == 0 else { return false }
        return markerStatus(markerName, in: directoryFD) == .present
    }

    func establishItem(for key: String) -> Bool {
        guard validKey(key) else { return false }
        switch status() {
        case .present: return true
        case .blocked: return false
        case .absent: break
        }
        guard case .opened(let directoryFD) = openDirectory(create: true) else { return false }
        defer { Darwin.close(directoryFD) }
        // Two app processes must not both pass the bounded count and publish
        // different markers. A busy lock fails the removal without deleting.
        guard establishMarker(lockName, in: directoryFD) else { return false }
        let lockFD = lockName.withCString {
            Darwin.openat(directoryFD, $0, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard lockFD >= 0 else { return false }
        defer { Darwin.close(lockFD) }
        var advisoryLock = flock()
        advisoryLock.l_type = Int16(F_WRLCK)
        advisoryLock.l_whence = Int16(SEEK_SET)
        guard isValid(lockFD, named: lockName, in: directoryFD),
              Darwin.fcntl(lockFD, F_SETLK, &advisoryLock) == 0 else { return false }

        let item = itemName(for: key)
        switch markerStatus(item, in: directoryFD) {
        case .present: return establishMarker(item, in: directoryFD)
        case .blocked: return false
        case .absent: break
        }
        guard let count = countItemMarkers(in: directoryFD),
              count < maximumItemMarkers else { return false }
        return establishMarker(item, in: directoryFD)
    }

    private func countItemMarkers(in directoryFD: Int32) -> Int? {
        let duplicate = Darwin.fcntl(directoryFD, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)
        guard duplicate >= 0 else { return nil }
        guard let stream = Darwin.fdopendir(duplicate) else {
            Darwin.close(duplicate)
            return nil
        }
        defer { Darwin.closedir(stream) }
        var count = 0
        while true {
            errno = 0
            guard let entry = Darwin.readdir(stream) else { return errno == 0 ? count : nil }
            let entryName = withUnsafePointer(to: &entry.pointee.d_name.0) {
                String(cString: $0)
            }
            guard entryName.hasPrefix(itemPrefix), entryName.hasSuffix(itemSuffix) else { continue }
            let key = String(entryName.dropFirst(itemPrefix.count).dropLast(itemSuffix.count))
            if validKey(key) { count += 1 }
        }
    }

    private func itemName(for key: String) -> String { itemPrefix + key + itemSuffix }

    private func validKey(_ key: String) -> Bool {
        let bytes = key.utf8
        return bytes.count == 64 && bytes.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
        }
    }

    private func openDirectory(create: Bool) -> Directory {
        let parentPath = directory.deletingLastPathComponent().path
        let parent = parentPath.withCString { Darwin.open($0, directoryFlags) }
        guard parent >= 0 else { return .blocked }
        defer { Darwin.close(parent) }

        let component = directory.lastPathComponent
        var descriptor = component.withCString { Darwin.openat(parent, $0, directoryFlags) }
        if descriptor < 0 {
            guard errno == ENOENT else { return .blocked }
            guard create else { return .missing }
            let made = component.withCString { Darwin.mkdirat(parent, $0, mode_t(0o700)) }
            guard made == 0 || errno == EEXIST else { return .blocked }
            if made == 0 && Darwin.fsync(parent) != 0 { return .blocked }
            descriptor = component.withCString { Darwin.openat(parent, $0, directoryFlags) }
        }
        return descriptor >= 0 ? .opened(descriptor) : .blocked
    }

    private func isValid(_ descriptor: Int32, named markerName: String, in directoryFD: Int32) -> Bool {
        var opened = stat()
        var named = stat()
        let namedResult = markerName.withCString {
            Darwin.fstatat(directoryFD, $0, &named, AT_SYMLINK_NOFOLLOW)
        }
        return Darwin.fstat(descriptor, &opened) == 0 &&
            namedResult == 0 &&
            opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            opened.st_mode & mode_t(0o077) == 0 &&
            opened.st_nlink == 1 && opened.st_size == 0 &&
            named.st_dev == opened.st_dev && named.st_ino == opened.st_ino
    }
}
