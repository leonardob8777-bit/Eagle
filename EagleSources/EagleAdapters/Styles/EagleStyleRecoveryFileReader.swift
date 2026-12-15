import Darwin
import Foundation

nonisolated struct EagleStyleRecoveryReadError: LocalizedError {
    let underlying: Error

    var errorDescription: String? { underlying.localizedDescription }
}

nonisolated enum EagleStyleRecoveryFileReader {
    // An Undo checkpoint can include the bounded 192 MiB wallpaper rescue,
    // Passcode variants and the current Card image in one binary plist.
    // Keep ample room for existing checkpoints while rejecting implausible
    // files before allocating their claimed size.
    private static let maximumRecoveryBytes = 1_024 * 1_024 * 1_024
    // A begun style adds component names and up to 64 fixed-root PosterBoard
    // destinations after the first backup. Keep that growth inside the cap.
    static let pendingProgressReserveBytes = 1 * 1_024 * 1_024

    static func requirePayloadFits<S: Sequence>(
        _ payloads: S, reserveBytes: Int = 0
    ) throws where S.Element == Data {
        let limit = try writableLimit(reserveBytes: reserveBytes)
        var total = 0
        for data in payloads {
            let (next, overflow) = total.addingReportingOverflow(data.count)
            guard !overflow, next <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            total = next
        }
    }

    static func requireEncodedFits(_ data: Data, reserveBytes: Int = 0) throws {
        guard data.count <= (try writableLimit(reserveBytes: reserveBytes)) else {
            throw URLError(.dataLengthExceedsMaximum)
        }
    }

    private static func writableLimit(reserveBytes: Int) throws -> Int {
        guard reserveBytes >= 0, reserveBytes < maximumRecoveryBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        return maximumRecoveryBytes - reserveBytes
    }

    static func hasEntry(at url: URL, fileManager: FileManager = .default) throws -> Bool {
        try validateParent(of: url, fileManager: fileManager)
        do {
            _ = try fileManager.attributesOfItem(atPath: url.path)
            return true
        } catch let error as NSError where isMissing(error) {
            return false
        }
    }

    static func readDataIfPresent(
        at url: URL, fileManager: FileManager = .default
    ) throws -> Data? {
        do {
            try validateParent(of: url, fileManager: fileManager)
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try fileManager.attributesOfItem(atPath: url.path)
            } catch let error as NSError where isMissing(error) {
                return nil
            }
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadUnknown)
            }
            // Open the immediate recovery directory without following a
            // replacement link, then open the observed entry relative to it.
            let parent = url.deletingLastPathComponent()
            let directory = Darwin.open(
                parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
            )
            guard directory >= 0 else { throw CocoaError(.fileReadUnknown) }
            defer { _ = Darwin.close(directory) }
            var openedParent = stat()
            var namedParent = stat()
            guard Darwin.fstat(directory, &openedParent) == 0,
                  Darwin.lstat(parent.path, &namedParent) == 0,
                  namedParent.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  namedParent.st_dev == openedParent.st_dev,
                  namedParent.st_ino == openedParent.st_ino else {
                throw CocoaError(.fileReadUnknown)
            }
            let descriptor = Darwin.openat(
                directory, url.lastPathComponent,
                O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
            )
            guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
            defer { _ = Darwin.close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
                throw CocoaError(.fileReadUnknown)
            }
            // An atomic writer may replace the observed pathname. Do not
            // silently read a different recovery record in that interval.
            if let inode = attributes[.systemFileNumber] as? NSNumber,
               let device = attributes[.systemNumber] as? NSNumber,
               (inode.uint64Value != UInt64(info.st_ino) ||
                device.uint64Value != UInt64(info.st_dev)) {
                throw CocoaError(.fileReadUnknown)
            }
            if let length = attributes[.size] as? NSNumber,
               length.int64Value != info.st_size {
                throw CocoaError(.fileReadUnknown)
            }
            let data = try EagleBoundedDownloadedData.readMapped(
                descriptor: descriptor, maximumBytes: maximumRecoveryBytes
            )
            var after = stat()
            var named = stat()
            var currentParent = stat()
            guard Darwin.fstat(descriptor, &after) == 0,
                  Darwin.fstatat(directory, url.lastPathComponent, &named, AT_SYMLINK_NOFOLLOW) == 0,
                  Darwin.lstat(parent.path, &currentParent) == 0,
                  after.st_dev == info.st_dev, after.st_ino == info.st_ino,
                  after.st_mode == info.st_mode, after.st_nlink == info.st_nlink,
                  after.st_size == info.st_size,
                  after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
                  after.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                  after.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec,
                  named.st_dev == info.st_dev, named.st_ino == info.st_ino,
                  named.st_mode == info.st_mode, named.st_nlink == info.st_nlink,
                  named.st_size == info.st_size,
                  named.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                  named.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
                  named.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                  named.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec,
                  currentParent.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  currentParent.st_dev == openedParent.st_dev,
                  currentParent.st_ino == openedParent.st_ino else {
                throw CocoaError(.fileReadUnknown)
            }
            return data
        } catch {
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    static func read<Value: Decodable>(
        _ type: Value.Type, at url: URL, fileManager: FileManager = .default
    ) throws -> Value? {
        guard let data = try readDataIfPresent(at: url, fileManager: fileManager) else { return nil }
        return try decode(type, from: data)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do {
            return try PropertyListDecoder().decode(type, from: data)
        } catch {
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    private static func validateParent(of url: URL, fileManager: FileManager) throws {
        let parent = url.deletingLastPathComponent()
        guard parent != url else { return }
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: parent.path)
        } catch let error as NSError where isMissing(error) {
            // A missing child under a dangling directory link is not absence.
            try validateParent(of: parent, fileManager: fileManager)
            return
        }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    private static func isMissing(_ error: NSError) -> Bool {
        error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
    }
}
