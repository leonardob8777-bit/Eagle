import Darwin
import Foundation

/// File-scoped companion to DarkSword. It never reports kernel or SpringBoard readiness.
/// Calls can wait for an XPC reply and belong on a worker, not the main thread.
nonisolated final class EagleHotd0gTransport: @unchecked Sendable {
    static let shared = EagleHotd0gTransport()

    struct Failure: LocalizedError, Sendable {
        let stage: String
        let code: Int32?

        var errorDescription: String? {
            if let code {
                return "File access failed at \(stage) (errno \(code))."
            }
            return "File access failed at \(stage)."
        }
    }

    struct FileIdentity: Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    private let lock = NSRecursiveLock()
    private var configured = false
    private var grantedDirectories: Set<String> = []
    private var activeScopeURL: URL?
    private var currentGeneration: UInt64 = 0
    #if EAGLE_HOTD0G_TEST
    // Host fixtures exercise the real path and file guards against disposable
    // files. Production builds never read a root override from the environment.
    private static let library = ProcessInfo.processInfo.environment["EAGLE_HOTD0G_TEST_ROOT"]!
    #else
    private static let library = "/private/var/mobile/Library"
    #endif
    private static let caches = library + "/Caches"
    private static let passes = library + "/Passes"
    private static let absoluteMaximum = 32 * 1_048_576
    #if EAGLE_HOTD0G_TEST
    // Simulates an interrupted short write without changing production code paths.
    static var testWriteLimit: Int?
    #endif

    private init() {}

    var hasCarrier: Bool {
        lock.lock(); defer { lock.unlock() }
        return configured
    }

    /// A generation identifies the carrier used by a multi-file operation.
    /// Recheck it before each next file and before rollback/restore.
    var generation: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return currentGeneration
    }

    /// Accepts only a bounded FileProvider bookmark. This does not connect to XPC.
    func setCarrier(bookmark: Data) throws {
        lock.lock(); defer { lock.unlock() }
        guard !bookmark.isEmpty, bookmark.count <= 128 * 1024 else {
            throw Failure(stage: "carrier-size", code: nil)
        }
        #if EAGLE_HOTD0G_TEST
        let candidateScope: URL? = nil
        #else
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.isFileURL, url.startAccessingSecurityScopedResource() else {
            throw Failure(stage: "carrier-scope", code: nil)
        }
        let candidateScope: URL? = url
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            url.stopAccessingSecurityScopedResource()
            throw Failure(stage: "carrier-directory", code: nil)
        }
        #endif
        let status = hd_carrier_status_for_bookmark(bookmark)
        let fpid = (status["fpid"] as? String) ?? ""
        guard Self.boolean(status["hasFpid"]), Self.isLocalCarrier(fpid) else {
            candidateScope?.stopAccessingSecurityScopedResource()
            throw Failure(stage: "carrier-file-provider", code: nil)
        }
        hd_set_carrier(bookmark)
        let previousScope = activeScopeURL
        activeScopeURL = candidateScope
        previousScope?.stopAccessingSecurityScopedResource()
        grantedDirectories.removeAll()
        configured = true
        currentGeneration &+= 1
    }

    /// New grants are refused after clearing. The native bridge releases the
    /// handles it owns; it cannot revoke access another component may hold.
    func clearCarrier() {
        lock.lock(); defer { lock.unlock() }
        hd_set_carrier(nil)
        activeScopeURL?.stopAccessingSecurityScopedResource()
        activeScopeURL = nil
        grantedDirectories.removeAll()
        configured = false
        currentGeneration &+= 1
    }

    /// Deliberately omits bundle IDs, paths and token material from reports.
    func signingDiagnosis() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        let info = hd_signing_info()
        let appID = (info["applicationIdentifier"] as? String) ?? ""
        return [
            "applicationIdentifierPresent": appID.isEmpty ? "false" : "true",
            "bundleMismatch": Self.boolean(info["bundleMismatch"]) ? "true" : "false",
            "profilePresent": Self.boolean(info["profilePresent"]) ? "true" : "false",
            "siriEntitlement": (info["siriEntitlement"] as? String) ?? "unknown",
            "carrierConfigured": configured ? "true" : "false"
        ]
    }

    func grantDirectory(path: String, expectedGeneration: UInt64? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonical(path)
        guard configured else { throw Failure(stage: "carrier-not-configured", code: nil) }
        guard Self.mayGrantDirectory(canonical) else {
            throw Failure(stage: "directory-outside-feature", code: nil)
        }
        if grantedDirectories.contains(canonical),
           let fd = try? Self.openCheckedDirectory(canonical) {
            _ = Darwin.close(fd)
            return
        }
        grantedDirectories.remove(canonical)
        // If another feature already has ordinary access, no extra extension
        // should be consumed merely to confirm this directory is reachable.
        if let fd = try? Self.openCheckedDirectory(canonical) {
            _ = Darwin.close(fd)
            grantedDirectories.insert(canonical)
            return
        }
        let result = hd_grant_path(canonical)
        guard Self.boolean(result["ok"]) else { throw Self.nativeFailure(result, stage: "grant") }
        let fd = try Self.openCheckedDirectory(canonical)
        _ = Darwin.close(fd)
        grantedDirectories.insert(canonical)
    }

    func listDirectory(path: String, maxEntries: Int,
                       expectedGeneration: UInt64? = nil) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonical(path)
        guard maxEntries > 0, maxEntries <= 4_096, Self.mayListDirectory(canonical) else {
            throw Failure(stage: "listing-outside-feature", code: nil)
        }
        try grantDirectory(path: canonical, expectedGeneration: expectedGeneration)
        let fd = try Self.openCheckedDirectory(canonical)
        guard let directory = fdopendir(fd) else {
            let code = errno
            _ = Darwin.close(fd)
            throw Failure(stage: "list-open", code: code)
        }
        defer { _ = closedir(directory) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw Failure(stage: "list-read", code: errno) }
                break
            }
            guard let name = withUnsafePointer(to: entry.pointee.d_name, {
                $0.withMemoryRebound(to: CChar.self, capacity: 256) {
                    String(validatingCString: $0)
                }
            }) else { throw Failure(stage: "list-name", code: nil) }
            if name == "." || name == ".." { continue }
            guard names.count < maxEntries else { throw Failure(stage: "listing-limit", code: nil) }
            names.append(name)
        }
        return names.sorted()
    }

    func fileSize(path: String, expectedGeneration: UInt64? = nil) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonicalFile(path)
        try grantDirectory(path: (canonical as NSString).deletingLastPathComponent,
                           expectedGeneration: expectedGeneration)
        let fd = try Self.openCheckedFile(canonical, flags: O_RDONLY)
        defer { _ = Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.isRegular(info), info.st_size >= 0 else {
            throw Failure(stage: "file-size", code: errno)
        }
        return info.st_size
    }

    /// Reads the identity of a regular target without requiring nonempty data.
    /// Receipts can bind a later recovery write to this exact inode.
    func fileIdentity(path: String, expectedGeneration: UInt64? = nil) throws -> FileIdentity {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonicalFile(path)
        try grantDirectory(path: (canonical as NSString).deletingLastPathComponent,
                           expectedGeneration: expectedGeneration)
        let fd = try Self.openCheckedFile(canonical, flags: O_RDONLY)
        defer { _ = Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.isRegular(info), info.st_size >= 0 else {
            throw Failure(stage: "file-identity", code: errno)
        }
        try Self.requirePathIdentity(canonical, matches: info)
        return Self.identity(of: info)
    }

    /// Returns the complete bytes of one existing regular file or throws.
    func readExact(path: String, maxBytes: Int,
                   expectedGeneration: UInt64? = nil, allowEmpty: Bool = false,
                   expectedIdentity: FileIdentity? = nil) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonicalFile(path)
        guard maxBytes > 0, maxBytes <= Self.absoluteMaximum else {
            throw Failure(stage: "read-limit", code: nil)
        }
        try grantDirectory(path: (canonical as NSString).deletingLastPathComponent,
                           expectedGeneration: expectedGeneration)
        let fd = try Self.openCheckedFile(canonical, flags: O_RDONLY)
        defer { _ = Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.isRegular(info),
              info.st_size >= 0, (allowEmpty || info.st_size > 0),
              info.st_size <= Int64(maxBytes) else {
            throw Failure(stage: "read-size", code: nil)
        }
        if let expectedIdentity {
            guard Self.identity(of: info) == expectedIdentity else {
                throw Failure(stage: "read-identity", code: nil)
            }
            try Self.requirePathIdentity(canonical, matches: info)
        }
        let count = Int(info.st_size)
        var data = Data(count: count)
        let received = data.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var offset = 0
            while offset < count {
                let n = Darwin.read(fd, base.advanced(by: offset), count - offset)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return offset }
                offset += n
            }
            return offset
        }
        guard received == count else { throw Failure(stage: "read-incomplete", code: nil) }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_dev == info.st_dev,
              after.st_ino == info.st_ino, after.st_size == info.st_size else {
            throw Failure(stage: "read-changed", code: nil)
        }
        if expectedIdentity != nil { try Self.requirePathIdentity(canonical, matches: info) }
        return data
    }

    /// Replaces bytes in an existing regular file only. The feature must have
    /// persisted its original before calling this method; it owns rollback.
    func overwriteExisting(path: String, data: Data, maxBytes: Int,
                           expectedGeneration: UInt64? = nil,
                           allowEmptyTarget: Bool = false,
                           expectedIdentity: FileIdentity? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonicalFile(path)
        guard !data.isEmpty, maxBytes > 0, maxBytes <= Self.absoluteMaximum,
              data.count <= maxBytes else { throw Failure(stage: "write-limit", code: nil) }
        guard !allowEmptyTarget || expectedIdentity != nil else {
            throw Failure(stage: "write-identity-required", code: nil)
        }
        try grantDirectory(path: (canonical as NSString).deletingLastPathComponent,
                           expectedGeneration: expectedGeneration)
        let fd = try Self.openCheckedFile(canonical, flags: O_WRONLY)
        var closeNeeded = true
        defer { if closeNeeded { _ = Darwin.close(fd) } }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.isRegular(info),
              info.st_size >= 0, (allowEmptyTarget || info.st_size > 0),
              info.st_size <= Int64(maxBytes) else {
            throw Failure(stage: "write-target", code: nil)
        }
        if let expectedIdentity, Self.identity(of: info) != expectedIdentity {
            throw Failure(stage: "write-identity", code: nil)
        }
        try Self.requirePathIdentity(canonical, matches: info)
        let written = data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var offset = 0
            while offset < raw.count {
                var count = raw.count - offset
                #if EAGLE_HOTD0G_TEST
                if let limit = Self.testWriteLimit {
                    count = min(count, max(0, limit - offset))
                }
                #endif
                if count == 0 { return offset }
                let n = Darwin.pwrite(fd, base.advanced(by: offset), count, off_t(offset))
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return offset }
                offset += n
            }
            return offset
        }
        guard written == data.count else { throw Failure(stage: "write-incomplete", code: errno) }
        // Preserve a nonempty, recoverable target until every new byte is written.
        // The original is already persisted by the caller before this mutation.
        guard ftruncate(fd, off_t(data.count)) == 0 else {
            throw Failure(stage: "truncate", code: errno)
        }
        guard fsync(fd) == 0 else { throw Failure(stage: "fsync", code: errno) }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_dev == info.st_dev,
              after.st_ino == info.st_ino, after.st_size == off_t(data.count) else {
            throw Failure(stage: "write-changed", code: nil)
        }
        try Self.requirePathIdentity(canonical, matches: info)
        closeNeeded = false
        guard Darwin.close(fd) == 0 else { throw Failure(stage: "close", code: errno) }
        guard try readExact(path: canonical, maxBytes: maxBytes,
                            expectedGeneration: expectedGeneration,
                            expectedIdentity: Self.identity(of: info)) == data else {
            throw Failure(stage: "write-readback", code: nil)
        }
        try Self.requirePathIdentity(canonical, matches: info)
    }

    /// Checks an existing target's write capability without changing bytes.
    func canOverwriteExisting(path: String, maxBytes: Int = 32 * 1_048_576,
                              expectedGeneration: UInt64? = nil,
                              allowEmptyTarget: Bool = false,
                              expectedIdentity: FileIdentity? = nil) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        try requireGeneration(expectedGeneration)
        let canonical = try Self.canonicalFile(path)
        guard maxBytes > 0, maxBytes <= Self.absoluteMaximum else {
            throw Failure(stage: "write-probe-limit", code: nil)
        }
        guard !allowEmptyTarget || expectedIdentity != nil else {
            throw Failure(stage: "write-probe-identity-required", code: nil)
        }
        try grantDirectory(path: (canonical as NSString).deletingLastPathComponent,
                           expectedGeneration: expectedGeneration)
        guard let fd = try? Self.openCheckedFile(canonical, flags: O_WRONLY) else { return false }
        defer { _ = Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.isRegular(info),
              info.st_size >= 0, (allowEmptyTarget || info.st_size > 0),
              info.st_size <= Int64(maxBytes),
              expectedIdentity == nil || Self.identity(of: info) == expectedIdentity else {
            return false
        }
        if expectedIdentity != nil {
            return (try? Self.requirePathIdentity(canonical, matches: info)) != nil
        }
        return true
    }

    private func requireGeneration(_ expected: UInt64?) throws {
        if let expected, expected != currentGeneration {
            throw Failure(stage: "carrier-generation", code: nil)
        }
    }

    private static func boolean(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        return value as? Bool ?? false
    }

    private static func isLocalCarrier(_ fpid: String) -> Bool {
        let parts = fpid.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count >= 4 && parts[0] == "fp:" && !parts[1].isEmpty &&
            parts[2] == "com.apple.FileProvider.LocalStorage"
    }

    private static func nativeFailure(_ result: [String: Any], stage: String) -> Failure {
        let reason = (result["stage"] as? String) ?? stage
        let safe = reason.utf8.count <= 48 ? reason : stage
        return Failure(stage: safe, code: (result["errnoValue"] as? NSNumber)?.int32Value)
    }

    private static func canonical(_ path: String) throws -> String {
        let normalized = path.hasPrefix("/var/") ? "/private" + path : path
        guard normalized.utf8.count <= 1_024, !normalized.utf8.contains(0),
              normalized.hasPrefix(library),
              !normalized.hasSuffix("/"),
              !normalized.contains("//") else { throw Failure(stage: "path", code: nil) }
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard components.first?.isEmpty == true,
              components.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw Failure(stage: "path-components", code: nil)
        }
        return normalized
    }

    private static func isTelephonyDirectory(_ path: String) -> Bool {
        let prefix = caches + "/"
        guard path.hasPrefix(prefix) else { return false }
        let components = path.dropFirst(prefix.count).split(separator: "/")
        guard let root = components.first, components.count <= 7,
              root.utf8.count <= 64, root.hasPrefix("TelephonyUI-") else { return false }
        let generation = root.dropFirst("TelephonyUI-".count)
        guard !generation.isEmpty, generation.first != "0",
              generation.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              generation.count > 1 || generation.first == "8" || generation.first == "9" else {
            return false
        }
        // Six descendants cover the cache layouts found by the Passcode probe.
        // No arbitrary upper generation bound should close future iOS layouts.
        return components.dropFirst().allSatisfy { !$0.isEmpty && $0.utf8.count <= 64 }
    }

    private static func isCardsDirectory(_ path: String) -> Bool {
        path == passes + "/Cards" || path.hasPrefix(passes + "/Cards/") ||
            path == passes + "/Passes/Cards" || path.hasPrefix(passes + "/Passes/Cards/")
    }

    private static func mayGrantDirectory(_ path: String) -> Bool {
        path == caches || isTelephonyDirectory(path) || isCardsDirectory(path)
    }

    private static func mayListDirectory(_ path: String) -> Bool {
        path == caches || isTelephonyDirectory(path) || isCardsDirectory(path)
    }

    private static func canonicalFile(_ path: String) throws -> String {
        let canonical = try canonical(path)
        let parent = (canonical as NSString).deletingLastPathComponent
        let leaf = (canonical as NSString).lastPathComponent
        let passcodeFile = isTelephonyDirectory(parent) && leaf.lowercased().hasSuffix(".png")
        guard passcodeFile || isCardsDirectory(parent) else {
            throw Failure(stage: "file-outside-feature", code: nil)
        }
        return canonical
    }

    private static func isRegular(_ info: stat) -> Bool {
        info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
    }

    private static func identity(of info: stat) -> FileIdentity {
        FileIdentity(device: UInt64(truncatingIfNeeded: info.st_dev),
                     inode: UInt64(truncatingIfNeeded: info.st_ino))
    }

    /// Keep the opened inode tied to the intended pathname across mutation and
    /// readback. A replacement or symlink must not be accepted as our target.
    private static func requirePathIdentity(_ path: String, matches original: stat) throws {
        let parent = (path as NSString).deletingLastPathComponent
        let leaf = (path as NSString).lastPathComponent
        let dirfd = try openCheckedDirectory(parent)
        defer { _ = Darwin.close(dirfd) }
        var named = stat()
        let result = leaf.withCString { fstatat(dirfd, $0, &named, AT_SYMLINK_NOFOLLOW) }
        guard result == 0, isRegular(named), named.st_dev == original.st_dev,
              named.st_ino == original.st_ino else {
            throw Failure(stage: "write-identity", code: result == 0 ? nil : errno)
        }
    }

    /// Pin each directory component while walking from the root. A caller
    /// cannot redirect an intermediate component through a symlink.
    private static func openCheckedDirectory(_ path: String) throws -> Int32 {
        let parts = path.split(separator: "/")
        var fd = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure(stage: "directory-root", code: errno) }
        for part in parts {
            let next = part.withCString {
                Darwin.openat(fd, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            let code = errno
            _ = Darwin.close(fd)
            guard next >= 0 else { throw Failure(stage: "directory-open", code: code) }
            fd = next
        }
        return fd
    }

    private static func openCheckedFile(_ path: String, flags: Int32) throws -> Int32 {
        let parent = (path as NSString).deletingLastPathComponent
        let leaf = (path as NSString).lastPathComponent
        let dirfd = try openCheckedDirectory(parent)
        defer { _ = Darwin.close(dirfd) }
        let fd = leaf.withCString {
            Darwin.openat(dirfd, $0, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else { throw Failure(stage: "file-open", code: errno) }
        var info = stat()
        guard fstat(fd, &info) == 0, isRegular(info) else {
            _ = Darwin.close(fd)
            throw Failure(stage: "file-type", code: nil)
        }
        return fd
    }
}
