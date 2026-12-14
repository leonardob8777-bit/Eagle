//
//  fetchkcache.swift
//  Eagle
//
//  Created by ruter on 12.05.26.
//

import Darwin
import Foundation

/// XPF, offset initialization, and the app-owned cache pathname share native
/// state. Keep the reservation through an asynchronous Prepare attempt rather
/// than releasing it after offsets_init returns.
nonisolated enum EagleKernelCacheOperation {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var owner: UUID?

    static func tryBegin() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard owner == nil else { return nil }
        let token = UUID()
        owner = token
        return token
    }

    static func finish(_ token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if owner == token { owner = nil }
    }

    static func owns(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return owner == token
    }

    static func tryRun<T>(_ operation: () -> T) -> T? {
        guard let token = tryBegin() else { return nil }
        defer { finish(token) }
        return operation()
    }
}

func syskcpath() -> String? {
    guard let hash = getbmhash() else { return nil }
    return "/private/preboot/\(hash)/System/Library/Caches/com.apple.kernelcaches/kernelcache"
}

func eagleKernelCachePath() -> String? {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
    return docs.appendingPathComponent("kernelcache").path
}

/// Publish only a completed capture. The staging file lives beside the
/// existing cache so rename never needs a cross-volume copy or truncation.
nonisolated enum EagleKernelCachePublication {
    enum ImportResult: Sendable, Equatable {
        case applied
        case appliedWithBackup
        case busy
        case rejected
        case recoveryFailed
    }

    enum CaptureCopyResult: Equatable {
        case complete(Int)
        case sourceReadFailed
        case destinationWriteFailed
        case exceededLimit
    }

    private struct FileIdentity {
        let device: dev_t
        let inode: ino_t
    }

    // Manual import already enforces this limit. A redirected automatic
    // capture must also stop while copying, before it fills app storage.
    static let maximumCacheBytes: Int64 = 1_073_741_824

    static func copyCapture(from source: Int32, to destination: Int32,
                            maximumBytes: Int64 = maximumCacheBytes) -> CaptureCopyResult {
        guard maximumBytes > 0 else { return .exceededLimit }
        var buffer = [UInt8](repeating: 0, count: 0x4000)
        let bufferSize = buffer.count
        var totalBytes: Int64 = 0
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(source, $0.baseAddress, bufferSize)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return .sourceReadFailed
            }
            if count == 0 { return .complete(Int(totalBytes)) }
            guard Int64(count) <= maximumBytes - totalBytes else { return .exceededLimit }
            var written = 0
            while written < count {
                let next = buffer.withUnsafeBytes {
                    Darwin.write(destination, $0.baseAddress!.advanced(by: written), count - written)
                }
                if next < 0 {
                    if errno == EINTR { continue }
                    return .destinationWriteFailed
                }
                guard next > 0 else { return .destinationWriteFailed }
                written += next
            }
            totalBytes += Int64(count)
        }
    }

    static func backupPath(for destinationPath: String) -> String {
        destinationPath + ".eagle-previous"
    }

    /// Keep the old bytes recoverable while removing them from the active
    /// pathname. Native offset initialization can open that pathname before
    /// checking the saved device/build identity.
    static func parkExisting(at destinationPath: String) -> Bool {
        parkExistingAndReport(at: destinationPath) != nil
    }

    /// Returns whether this call actually moved an active file.
    private static func parkExistingAndReport(at destinationPath: String) -> Bool? {
        guard !destinationPath.isEmpty else { return nil }
        var current = stat()
        let found = destinationPath.withCString { Darwin.lstat($0, &current) }
        if found != 0 { return errno == ENOENT ? false : nil }
        let currentType = current.st_mode & mode_t(S_IFMT)
        guard currentType == mode_t(S_IFREG) || currentType == mode_t(S_IFLNK) else { return nil }

        let backup = backupPath(for: destinationPath)
        var previous = stat()
        let backupFound = backup.withCString { Darwin.lstat($0, &previous) }
        if backupFound == 0 { return nil }
        guard errno == ENOENT else { return nil }
        let parked = destinationPath.withCString { from in
            backup.withCString { to in
                Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0
            }
        }
        return parked ? true : nil
    }

    static func discardBackup(for destinationPath: String) -> Bool {
        let backup = backupPath(for: destinationPath)
        return backup.withCString { Darwin.unlink($0) == 0 || errno == ENOENT }
    }

    /// Unlink one exact app-owned name without recursively deleting a folder
    /// or following a final symlink.
    static func removeExactFile(at path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var info = stat()
        let found = path.withCString { Darwin.lstat($0, &info) }
        if found != 0 { return errno == ENOENT }
        let type = info.st_mode & mode_t(S_IFMT)
        guard type == mode_t(S_IFREG) || type == mode_t(S_IFLNK) else { return false }
        return path.withCString { Darwin.unlink($0) == 0 }
    }

    /// The Laboratory reset removes exact app-owned names, including staging
    /// files left by a process crash.
    static func removeStoredCaches(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        var succeeded = true
        for path in [destinationPath, backupPath(for: destinationPath)] {
            if !removeExactFile(at: path) { succeeded = false }
        }

        let destination = URL(fileURLWithPath: destinationPath)
        let parent = destination.deletingLastPathComponent()
        let prefix = destination.lastPathComponent + ".eagle-staging-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else {
            return false
        }
        for name in names where name.hasPrefix(prefix) {
            let identifier = String(name.dropFirst(prefix.count))
            guard identifier.count == 36, UUID(uuidString: identifier) != nil else { continue }
            let path = parent.appendingPathComponent(name).path
            if !removeExactFile(at: path) { succeeded = false }
        }
        return succeeded
    }

    static func publish(
        to destinationPath: String,
        beforePublish: () -> Bool = { true },
        writeStaged: (Int32) -> Int?
    ) -> Bool {
        publishWithReceipt(to: destinationPath, beforePublish: beforePublish,
                           writeStaged: writeStaged) != nil
    }

    private static func publishWithReceipt(
        to destinationPath: String,
        beforePublish: () -> Bool,
        writeStaged: (Int32) -> Int?
    ) -> FileIdentity? {
        guard !destinationPath.isEmpty else { return nil }
        let stagingPath = destinationPath + ".eagle-staging-" + UUID().uuidString
        let descriptor = stagingPath.withCString {
            Darwin.open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard descriptor >= 0 else { return nil }
        defer {
            Darwin.close(descriptor)
            _ = stagingPath.withCString { Darwin.unlink($0) }
        }

        guard let bytesWritten = writeStaged(descriptor), bytesWritten >= 6 else { return nil }
        var status = stat()
        guard Darwin.fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1,
              status.st_size == Int64(bytesWritten),
              Darwin.fsync(descriptor) == 0 else { return nil }
        var magic = [UInt8](repeating: 0, count: 2)
        let magicCount = magic.withUnsafeMutableBytes {
            Darwin.pread(descriptor, $0.baseAddress, 2, 0)
        }
        guard magicCount == 2, magic[0] == 0x30, magic[1] == 0x84,
              beforePublish() else { return nil }
        let published = stagingPath.withCString { from in
            destinationPath.withCString { to in
                Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0
            }
        }
        return published ? FileIdentity(device: status.st_dev, inode: status.st_ino) : nil
    }

    private static func matches(_ identity: FileIdentity, at path: String) -> Bool {
        var status = stat()
        return path.withCString { Darwin.lstat($0, &status) } == 0 &&
            status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            status.st_dev == identity.device && status.st_ino == identity.inode
    }

    private static func undoFailedImport(
        at destinationPath: String,
        identity: FileIdentity,
        parkedPrevious: Bool
    ) -> Bool {
        guard matches(identity, at: destinationPath) else { return false }
        if !parkedPrevious {
            return destinationPath.withCString { Darwin.unlink($0) == 0 }
        }
        let backup = backupPath(for: destinationPath)
        let swapped = destinationPath.withCString { active in
            backup.withCString { previous in
                Darwin.renameatx_np(AT_FDCWD, active, AT_FDCWD, previous, UInt32(RENAME_SWAP)) == 0
            }
        }
        guard swapped, matches(identity, at: backup) else { return false }
        return backup.withCString { Darwin.unlink($0) == 0 }
    }

    /// The source is opened read-only with nonblocking semantics and copied in
    /// bounded chunks. A failed offset resolution restores the parked cache.
    static func importFile(
        from sourceURL: URL,
        to destinationPath: String,
        validatePublished: () -> Bool
    ) -> ImportResult {
        let source = sourceURL.path.withCString { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC) }
        guard source >= 0 else { return .rejected }
        defer { Darwin.close(source) }
        var original = stat()
        guard Darwin.fstat(source, &original) == 0,
              original.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              original.st_size >= 6,
              original.st_size <= maximumCacheBytes else { return .rejected }

        var parkedPrevious = false
        guard let identity = publishWithReceipt(
            to: destinationPath,
            beforePublish: {
                guard let parked = parkExistingAndReport(at: destinationPath) else { return false }
                parkedPrevious = parked
                return true
            },
            writeStaged: { target in
                var buffer = [UInt8](repeating: 0, count: 0x4000)
                var total = 0
                while total < Int(original.st_size) {
                    let requested = min(buffer.count, Int(original.st_size) - total)
                    let count = buffer.withUnsafeMutableBytes {
                        Darwin.read(source, $0.baseAddress, requested)
                    }
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return nil }
                    var written = 0
                    while written < count {
                        let result = buffer.withUnsafeBytes {
                            Darwin.write(target, $0.baseAddress!.advanced(by: written), count - written)
                        }
                        if result < 0 && errno == EINTR { continue }
                        guard result > 0 else { return nil }
                        written += result
                    }
                    total += count
                }
                var extra: UInt8 = 0
                guard Darwin.read(source, &extra, 1) == 0 else { return nil }
                var current = stat()
                guard Darwin.fstat(source, &current) == 0,
                      current.st_dev == original.st_dev,
                      current.st_ino == original.st_ino,
                      current.st_size == original.st_size,
                      current.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
                      current.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec,
                      current.st_ctimespec.tv_sec == original.st_ctimespec.tv_sec,
                      current.st_ctimespec.tv_nsec == original.st_ctimespec.tv_nsec else { return nil }
                return total
            }
        ) else { return .rejected }

        if validatePublished() {
            if parkedPrevious && !discardBackup(for: destinationPath) {
                return .appliedWithBackup
            }
            var previous = stat()
            let backup = backupPath(for: destinationPath)
            return backup.withCString({ Darwin.lstat($0, &previous) }) == 0
                ? .appliedWithBackup : .applied
        }
        return undoFailedImport(at: destinationPath, identity: identity,
                                parkedPrevious: parkedPrevious)
            ? .rejected : .recoveryFailed
    }
}

func fetchkcache() -> Bool {
    guard ds_is_ready(),
          ds_get_our_proc() != 0,
          ds_get_our_task() != 0,
          off_proc_p_fd != 0,
          off_filedesc_fd_ofiles != 0,
          off_fileproc_fp_glob != 0,
          off_fileglob_fg_data != 0,
          off_vnode_v_data != 0,
          off_namecache_nc_vp != 0,
          off_namecache_nc_child_tqe_next != 0 else {
        globallogger.log("(fetchkcache) exploit, self proc/task, or offsets not ready")
        return false
    }

    guard let kcpath = syskcpath() else {
        globallogger.log("(fetchkcache) failed to get kernelcache path")
        return false
    }

    guard let outpath = eagleKernelCachePath() else {
        globallogger.log("(fetchkcache) failed to get output path")
        return false
    }

    let fakeread = "/private/preboot/Cryptexes/OS/System/Library/CoreServices/RestoreVersion.plist"

    var ogvn: UInt64 = 0
    var ogvd: UInt64 = 0

    let redirect = kcpath.withCString { kcCString in
        vn_fileredirect(fakeread, kcCString, &ogvn, &ogvd)
    }
    if !redirect {
        globallogger.log("(fetchkcache) failed to redirect vnode")
        return false
    }
    defer { vn_fileunredirect(ogvn, ogvd) }

    let src = open(fakeread, O_RDONLY)
    if src < 0 {
        globallogger.log("(fetchkcache) failed to open redirected source")
        return false
    }
    defer { close(src) }

    // Keep the previous active cache in place until the redirected copy is
    // complete, synced and recognized as IMG4. Oversize or I/O failure must
    // not park it merely because a capture was attempted.
    let published = EagleKernelCachePublication.publish(
        to: outpath,
        beforePublish: {
            guard EagleKernelCachePublication.parkExisting(at: outpath) else {
                globallogger.log("(fetchkcache) could not park the previous kernelcache")
                return false
            }
            return true
        }
    ) { dst -> Int? in
        switch EagleKernelCachePublication.copyCapture(from: src, to: dst) {
        case .complete(let bytes):
            return bytes
        case .sourceReadFailed:
            globallogger.log("(fetchkcache) failed to read kernelcache")
        case .destinationWriteFailed:
            globallogger.log("(fetchkcache) failed to write kernelcache")
        case .exceededLimit:
            globallogger.log("(fetchkcache) kernelcache exceeds the 1 GiB capture limit")
        }
        return nil
    }
    guard published else {
        globallogger.log("(fetchkcache) kernelcache capture was not published")
        return false
    }
    if !EagleKernelCachePublication.discardBackup(for: outpath) {
        globallogger.log("(fetchkcache) new cache is active; previous backup cleanup failed")
    }

    globallogger.log("(fetchkcache) kernelcache fetch success!")
    return true
}
