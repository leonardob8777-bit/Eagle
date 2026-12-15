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

nonisolated func syskcpath(record: (String) -> Void) -> String? {
    guard let hash = eagleBootManifestHash(in: "/private/preboot", record: record) else { return nil }
    return "/private/preboot/\(hash)/System/Library/Caches/com.apple.kernelcaches/kernelcache"
}

// Resolves an app-owned URL without accessing UI or mutable native state.
// Kernelcache capture calls this from its reserved background worker.
nonisolated func eagleKernelCachePath() -> String? {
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

    struct FileIdentity: Sendable {
        let device: dev_t
        let inode: ino_t
    }

    enum CaptureParkingReceipt: Sendable {
        case noPrevious
        case parked(FileIdentity)
        /// A rename parked a file, but its inode did not match the observed
        /// active file. Preserve the backup and require explicit recovery.
        case uncertainParked
        /// The previously observed active inode disappeared without a rename
        /// performed by this capture. Its preservation cannot be proved.
        case uncertainUnparked
    }

    enum ImportParkingReceipt: Sendable {
        case noPrevious
        case parked(FileIdentity)
        /// A file was parked, but it was not the previously observed inode.
        case uncertainParked
        /// The observed active inode disappeared before this import parked it.
        case uncertainUnparked
    }

    enum PublicationResult {
        case published(FileIdentity)
        case rejected
        /// A rename succeeded, but its target was not the staged descriptor.
        /// Preserve any backup and require recovery instead of claiming Apply.
        case uncertain
    }

    enum CaptureFinalization: Equatable {
        case validated
        case validatedWithBackup
        case notPublished
        /// Do not discard a parked cache when offsets fail or ownership of
        /// the published pathname cannot be proved after validation.
        case recoveryRequired
    }

    /// A failed capture may outlive the name it created. Do not remove a
    /// different file that appeared at the same staging pathname.
    private static func removeOwnedStaging(at path: String, identity: FileIdentity) {
        var current = stat()
        guard path.withCString({ Darwin.lstat($0, &current) }) == 0,
              current.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              current.st_nlink == 1,
              current.st_dev == identity.device,
              current.st_ino == identity.inode else { return }
        _ = path.withCString { Darwin.unlink($0) }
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

    /// Treat an unreadable backup path as occupied. A cleanup action must not
    /// infer that it is safe to discard an older copy from a failed lookup.
    static func backupMayExist(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return true }
        var previous = stat()
        let found = backupPath(for: destinationPath).withCString { Darwin.lstat($0, &previous) }
        return found == 0 || errno != ENOENT
    }

    enum CapturePreflightStatus: Equatable {
        case permitted
        case blockedPath
        case blockedBackup
    }

    static func capturePreflightStatus(at destinationPath: String) -> CapturePreflightStatus {
        if preflightCapturePaths(at: destinationPath) { return .permitted }
        return backupMayExist(at: destinationPath) ? .blockedBackup : .blockedPath
    }

    /// Avoid touching the vnode when the app-owned destination cannot be
    /// parked. This is only a read-only preflight: parkExistingForCapture
    /// repeats the checks just before publication because paths can change.
    static func preflightCapturePaths(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        var current = stat()
        let found = destinationPath.withCString { Darwin.lstat($0, &current) }
        if found == 0 {
            let type = current.st_mode & mode_t(S_IFMT)
            guard type == mode_t(S_IFREG) || type == mode_t(S_IFLNK) else { return false }
        } else {
            guard errno == ENOENT else { return false }
        }

        let backup = backupPath(for: destinationPath)
        var previous = stat()
        let backupFound = backup.withCString { Darwin.lstat($0, &previous) }
        return backupFound != 0 && errno == ENOENT
    }

    /// Keep the old bytes recoverable while removing them from the active
    /// pathname. Native offset initialization can open that pathname before
    /// checking the saved device/build identity.
    static func parkExisting(at destinationPath: String) -> Bool {
        guard let receipt = parkExistingForCapture(at: destinationPath) else { return false }
        switch receipt {
        case .noPrevious, .parked: return true
        case .uncertainParked, .uncertainUnparked: return false
        }
    }

    /// An automatic capture owns a backup only when this call parked the
    /// active file. Keep that receipt through publication so a backup created
    /// after the absent-path check cannot be discarded as ours.
    static func parkExistingForCapture(at destinationPath: String) -> CaptureParkingReceipt? {
        parkExistingForCapture(at: destinationPath, afterObservation: {})
    }

    /// The hook lets a file fixture replace the pathname at the same point
    /// where another writer can race the two actual lstat calls.
    static func parkExistingForCapture(at destinationPath: String,
                                       afterObservation: () -> Void) -> CaptureParkingReceipt? {
        guard !destinationPath.isEmpty else { return nil }
        var before = stat()
        let foundActive = destinationPath.withCString { Darwin.lstat($0, &before) }
        let original: FileIdentity?
        if foundActive == 0 {
            let type = before.st_mode & mode_t(S_IFMT)
            guard type == mode_t(S_IFREG) || type == mode_t(S_IFLNK) else { return nil }
            original = FileIdentity(device: before.st_dev, inode: before.st_ino)
        } else {
            guard errno == ENOENT else { return nil }
            original = nil
        }

        afterObservation()
        guard let parked = parkExistingAndReport(at: destinationPath) else {
            if let original, !matchesBackup(original, at: destinationPath) {
                return .uncertainUnparked
            }
            return nil
        }
        if parked {
            // The active pathname could have changed between the two lstat
            // calls. If it did, leave the newly parked backup for recovery.
            guard let original, matchesBackup(original, at: backupPath(for: destinationPath)) else {
                return .uncertainParked
            }
            return .parked(original)
        }
        guard original == nil else { return .uncertainUnparked }

        // No active file was moved. Any backup already present belongs to an
        // earlier operation, so automatic capture must reject it.
        let backup = backupPath(for: destinationPath)
        var previous = stat()
        let found = backup.withCString { Darwin.lstat($0, &previous) }
        return found != 0 && errno == ENOENT ? .noPrevious : nil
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

    /// Manual import may publish when the active name is absent and an older
    /// recovery copy is already parked. It must never claim that older copy as
    /// its own. If the active inode changes while parking, retain the moved
    /// file and report an uncertain recovery state.
    static func parkExistingForImport(at destinationPath: String) -> ImportParkingReceipt? {
        parkExistingForImport(at: destinationPath, afterObservation: {})
    }

    static func parkExistingForImport(at destinationPath: String,
                                      afterObservation: () -> Void) -> ImportParkingReceipt? {
        guard !destinationPath.isEmpty else { return nil }
        var before = stat()
        let found = destinationPath.withCString { Darwin.lstat($0, &before) }
        let observed: FileIdentity?
        if found == 0 {
            let type = before.st_mode & mode_t(S_IFMT)
            guard type == mode_t(S_IFREG) || type == mode_t(S_IFLNK) else { return nil }
            observed = FileIdentity(device: before.st_dev, inode: before.st_ino)
        } else {
            guard errno == ENOENT else { return nil }
            observed = nil
        }

        afterObservation()
        guard let parked = parkExistingAndReport(at: destinationPath) else {
            if let observed, !matchesBackup(observed, at: destinationPath) {
                return .uncertainUnparked
            }
            return nil
        }
        if parked {
            guard let observed,
                  matchesBackup(observed, at: backupPath(for: destinationPath)) else {
                return .uncertainParked
            }
            return .parked(observed)
        }
        // A disappearance between observations is not a backup we own.
        guard observed == nil else { return .uncertainUnparked }
        return .noPrevious
    }

    private static func matchesBackup(_ identity: FileIdentity, at path: String) -> Bool {
        var current = stat()
        return path.withCString { Darwin.lstat($0, &current) } == 0 &&
            current.st_dev == identity.device && current.st_ino == identity.inode
    }

    /// The pathname check narrows accidental deletion after substitution.
    /// POSIX unlink has no atomic compare-and-delete by inode, so a concurrent
    /// replacement after this check still requires a stronger transaction.
    private static func discardParkedBackup(for destinationPath: String,
                                            identity: FileIdentity) -> Bool {
        let backup = backupPath(for: destinationPath)
        guard matchesBackup(identity, at: backup) else { return false }
        return backup.withCString { Darwin.unlink($0) == 0 }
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

    /// The Laboratory reset removes the active cache and staging files left
    /// by a process crash. A parked previous cache may be the only recoverable
    /// copy, so this operation never unlinks its name.
    static func removeStoredCaches(at destinationPath: String) -> Bool {
        guard !destinationPath.isEmpty else { return false }
        guard !backupMayExist(at: destinationPath) else { return false }
        var succeeded = true
        for path in [destinationPath] {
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
        // A concurrent writer can create a backup after the initial check.
        // Never claim a complete reset while one is present.
        return succeeded && !backupMayExist(at: destinationPath)
    }

    static func publish(
        to destinationPath: String,
        beforePublish: () -> Bool = { true },
        writeStaged: (Int32) -> Int?
    ) -> Bool {
        if case .published = publishWithReceipt(
            to: destinationPath, beforePublish: beforePublish, writeStaged: writeStaged
        ) { return true }
        return false
    }

    static func publishWithReceipt(
        to destinationPath: String,
        beforePublish: () -> Bool,
        writeStaged: (Int32) -> Int?
    ) -> PublicationResult {
        guard !destinationPath.isEmpty else { return .rejected }
        let stagingPath = destinationPath + ".eagle-staging-" + UUID().uuidString
        let descriptor = stagingPath.withCString {
            Darwin.open($0, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard descriptor >= 0 else { return .rejected }
        var created = stat()
        guard Darwin.fstat(descriptor, &created) == 0,
              created.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              created.st_nlink == 1 else {
            // Without a descriptor identity, ownership of the name cannot be
            // proved. A later explicit reset can inspect this abandoned stage.
            _ = Darwin.close(descriptor)
            return .rejected
        }
        let stagingIdentity = FileIdentity(device: created.st_dev, inode: created.st_ino)
        defer {
            removeOwnedStaging(at: stagingPath, identity: stagingIdentity)
            _ = Darwin.close(descriptor)
        }

        guard let bytesWritten = writeStaged(descriptor), bytesWritten >= 6 else { return .rejected }
        var status = stat()
        guard Darwin.fstat(descriptor, &status) == 0,
              status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              status.st_nlink == 1,
              status.st_size == Int64(bytesWritten),
              Darwin.fsync(descriptor) == 0 else { return .rejected }
        var magic = [UInt8](repeating: 0, count: 2)
        let magicCount = magic.withUnsafeMutableBytes {
            Darwin.pread(descriptor, $0.baseAddress, 2, 0)
        }
        // The writer validated the descriptor, but rename publishes a name.
        // Reject an already substituted stage before parking the old cache,
        // then recheck after that potentially long operation.
        guard magicCount == 2, magic[0] == 0x30, magic[1] == 0x84,
              matches(stagingIdentity, at: stagingPath),
              beforePublish() else { return .rejected }
        guard matches(stagingIdentity, at: stagingPath) else { return .rejected }
        let published = stagingPath.withCString { from in
            destinationPath.withCString { to in
                Darwin.renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0
            }
        }
        guard published else { return .rejected }
        return matches(stagingIdentity, at: destinationPath)
            ? .published(stagingIdentity) : .uncertain
    }

    static func matches(_ identity: FileIdentity, at path: String) -> Bool {
        var status = stat()
        return path.withCString { Darwin.lstat($0, &status) } == 0 &&
            status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) &&
            status.st_nlink == 1 &&
            status.st_dev == identity.device && status.st_ino == identity.inode
    }

    /// Resolve offsets while the capture's publication receipt and parking
    /// decision are still owned by the caller. On failure a parked backup is
    /// left recoverable; no path-only cleanup is attempted.
    static func finishCapture(
        _ publication: PublicationResult,
        at destinationPath: String,
        parking: CaptureParkingReceipt,
        validatePublished: () -> Bool
    ) -> CaptureFinalization {
        let identity: FileIdentity
        switch publication {
        case .published(let receipt): identity = receipt
        case .rejected:
            if case .noPrevious = parking { return .notPublished }
            return .recoveryRequired
        case .uncertain: return .recoveryRequired
        }
        switch parking {
        case .uncertainParked, .uncertainUnparked: return .recoveryRequired
        case .noPrevious, .parked: break
        }
        guard matches(identity, at: destinationPath) else { return .recoveryRequired }
        guard validatePublished() else { return .recoveryRequired }
        guard matches(identity, at: destinationPath) else { return .recoveryRequired }
        if case .parked(let identity) = parking {
            guard discardParkedBackup(for: destinationPath, identity: identity) else {
                return .validatedWithBackup
            }
        }
        return .validated
    }

    private static func undoFailedImport(
        at destinationPath: String,
        identity: FileIdentity,
        parking: ImportParkingReceipt
    ) -> Bool {
        guard matches(identity, at: destinationPath) else { return false }
        switch parking {
        case .uncertainParked, .uncertainUnparked:
            return false
        case .noPrevious:
            return destinationPath.withCString { Darwin.unlink($0) == 0 }
        case .parked(let previousIdentity):
            let backup = backupPath(for: destinationPath)
            // RENAME_SWAP operates on names. A callback may have substituted
            // the backup; never install it as the active cache by assumption.
            guard matchesBackup(previousIdentity, at: backup) else { return false }
            let swapped = destinationPath.withCString { active in
                backup.withCString { previous in
                    Darwin.renameatx_np(AT_FDCWD, active, AT_FDCWD, previous, UInt32(RENAME_SWAP)) == 0
                }
            }
            guard swapped,
                  matchesBackup(previousIdentity, at: destinationPath),
                  matches(identity, at: backup) else { return false }
            guard discardParkedBackup(for: destinationPath, identity: identity) else { return false }
            return matchesBackup(previousIdentity, at: destinationPath)
        }
    }

    /// The source is opened read-only with nonblocking semantics and copied in
    /// bounded chunks. A failed offset resolution restores the parked cache.
    static func importFile(
        from sourceURL: URL,
        to destinationPath: String,
        afterParkingObservation: () -> Void = {},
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

        var parking: ImportParkingReceipt = .noPrevious
        let publication = publishWithReceipt(
            to: destinationPath,
            beforePublish: {
                guard let receipt = parkExistingForImport(
                    at: destinationPath, afterObservation: afterParkingObservation
                ) else { return false }
                parking = receipt
                switch receipt {
                case .noPrevious, .parked: return true
                case .uncertainParked, .uncertainUnparked: return false
                }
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
        )
        let identity: FileIdentity
        switch publication {
        case .published(let receipt): identity = receipt
        case .rejected:
            if case .noPrevious = parking { return .rejected }
            return .recoveryFailed
        case .uncertain: return .recoveryFailed
        }

        if validatePublished() {
            // Validation may be slow and may itself observe a later occupant.
            // Never discard the parked cache after a changed active inode.
            guard matches(identity, at: destinationPath) else { return .recoveryFailed }
            switch parking {
            case .uncertainParked, .uncertainUnparked:
                return .recoveryFailed
            case .parked(let previousIdentity):
                let backup = backupPath(for: destinationPath)
                guard matchesBackup(previousIdentity, at: backup) else { return .recoveryFailed }
                if !discardParkedBackup(for: destinationPath, identity: previousIdentity) {
                    return matches(identity, at: destinationPath) &&
                           matchesBackup(previousIdentity, at: backup)
                        ? .appliedWithBackup : .recoveryFailed
                }
                // This import owned the parked pathname. A new occupant after
                // unlink is not the original backup and cannot be reported as
                // a harmless retained copy.
                return matches(identity, at: destinationPath) &&
                       !backupMayExist(at: destinationPath)
                    ? .applied : .recoveryFailed
            case .noPrevious:
                var previous = stat()
                let backup = backupPath(for: destinationPath)
                let found = backup.withCString { Darwin.lstat($0, &previous) }
                let backupAbsent = found != 0 && errno == ENOENT
                guard matches(identity, at: destinationPath) else { return .recoveryFailed }
                if found == 0 { return .appliedWithBackup }
                return backupAbsent ? .applied : .recoveryFailed
            }
        }
        return undoFailedImport(at: destinationPath, identity: identity,
                                parking: parking)
            ? .rejected : .recoveryFailed
    }
}

/// A missing engine capability fails closed. The caller retains the shared
/// cache reservation through capture and offset resolution. The engine owns
/// the publication receipt until the validation callback returns.
nonisolated func fetchkcache(capture: (any EagleKernelCacheCaptureAccess)?,
                 reservation: UUID,
                 validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult {
    guard EagleKernelCacheOperation.owns(reservation), let capture else { return .failed }
    let result = capture.captureKernelCache(validatePublished: validatePublished)
    if result == .recoveryRequired {
        // Validation can have persisted offsets before a final inode check
        // discovers that the published path changed. Keep preferences from
        // naming an unverified cache after the reservation is released.
        eagle_clear_cached_kernelcache_preferences()
    }
    return result
}
