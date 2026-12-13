// PNG icon backup and restore extracted from IconThemeManager.swift.
// Original author: see IconThemeManager.swift and project notices.

import Foundation
import Darwin

nonisolated struct EagleIconBackupFiles {
    private static let maximumIconBytes = 16 * 1024 * 1024

    let directory: URL
    let bundleIdentifier: String
    let version: String

    func backupURL(fileName: String) -> URL {
        directory.appendingPathComponent(bundleIdentifier + "----" + version + "----" + fileName)
    }

    func backedUpURL(fileName: String) -> URL? {
        let newURL = backupURL(fileName: fileName)
        let oldURL = directory.appendingPathComponent(bundleIdentifier + "----" + fileName)

        if Self.entryExists(at: newURL) {
            return newURL
        } else if Self.entryExists(at: oldURL) {
            return oldURL
        }
        return nil
    }

    /// Prepare every icon that the file writer may change. A failed or
    /// incomplete backup stops the caller before it writes any icon for this
    /// app. Existing current and legacy copies keep their original priority.
    func backup(names: [String], bundleURL: URL) throws {
        let fm = FileManager.default
        guard Self.isDirectory(at: directory) else {
            throw Self.backupError(fileName: directory.lastPathComponent)
        }
        for pngIconPath in names {
            let legacyURL = directory.appendingPathComponent(bundleIdentifier + "----" + pngIconPath)
            let newURL = backupURL(fileName: pngIconPath)
            let sourceURL = bundleURL.appendingPathComponent(pngIconPath)

            do {
                guard let source = try Self.readRegularFile(
                    at: sourceURL, allowMissing: true, allowEmpty: false
                ) else { continue }
                if Self.entryExists(at: newURL) {
                    _ = try Self.readRegularFile(at: newURL, allowMissing: false, allowEmpty: false)
                } else if Self.entryExists(at: legacyURL) {
                    guard let legacy = try Self.readRegularFile(
                        at: legacyURL, allowMissing: false, allowEmpty: false
                    ) else { throw CocoaError(.fileReadCorruptFile) }
                    try fm.moveItem(at: legacyURL, to: newURL)
                    guard try Self.readRegularFile(
                        at: newURL, allowMissing: false, allowEmpty: false
                    ) == legacy else { throw CocoaError(.fileReadCorruptFile) }
                } else {
                    // The unique staging file is never selected by restore.
                    // Publish only a complete copy, without replacing a copy
                    // another attempt may have already created.
                    let staging = directory.appendingPathComponent(".backup-" + UUID().uuidString)
                    defer { try? fm.removeItem(at: staging) }
                    try source.write(to: staging, options: .withoutOverwriting)
                    guard try Self.readRegularFile(
                        at: staging, allowMissing: false, allowEmpty: false
                    ) == source else { throw CocoaError(.fileReadCorruptFile) }
                    try Self.publishExclusively(staging, to: newURL)
                    guard try Self.readRegularFile(
                        at: newURL, allowMissing: false, allowEmpty: false
                    ) == source,
                    try Self.readRegularFile(
                        at: sourceURL, allowMissing: false, allowEmpty: false
                    ) == source else { throw CocoaError(.fileReadCorruptFile) }
                }
            } catch {
                throw Self.backupError(fileName: pngIconPath, underlying: error)
            }
        }
    }

    func restore(
        names: [String],
        bundleURL: URL,
        write: (String, Data) -> (ok: Bool, message: String)
    ) throws {
        for iconName in names {
            guard let originalURL = backedUpURL(fileName: iconName) else { continue }
            let iconURL = bundleURL.appendingPathComponent(iconName)
            guard let data = try Self.readRegularFile(
                at: originalURL, allowMissing: false, allowEmpty: false
            ) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let previous = try Self.readRegularFile(at: iconURL, allowMissing: true, allowEmpty: true)
            let result = write(iconURL.path, data)
            let observed: Data?
            let observedSafely: Bool
            do {
                observed = try Self.readRegularFile(at: iconURL, allowMissing: true, allowEmpty: true)
                observedSafely = true
            } catch {
                observed = nil
                observedSafely = false
            }
            if result.ok && observedSafely && observed == data { continue }

            // A writer can report success after a no-op or a short write. If
            // the previous bytes are still present, no recovery write is
            // needed. Otherwise, restore them and verify that separately.
            var recovered = observedSafely && observed == previous
            if !recovered, let previous, Self.isRegularFile(at: iconURL) {
                let rollback = write(iconURL.path, previous)
                recovered = rollback.ok &&
                    (try? Self.readRegularFile(at: iconURL, allowMissing: false, allowEmpty: true)) == previous
            }
            let detail = !result.ok && recovered
                ? result.message
                : recovered
                    ? "The original icon was not verified. The previous image is preserved."
                    : "The original icon and recovery could not be verified. Its backup is retained."
            throw NSError(domain: "IconThemer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "\(bundleIdentifier): \(detail)"
            ])
        }
    }

    private static func entryExists(at url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0
    }

    private static func isRegularFile(at url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0 &&
            info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
    }

    private static func isDirectory(at url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) } == 0 &&
            info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
    }

    private static func publishExclusively(_ source: URL, to destination: URL) throws {
        let status = source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                renamex_np(from, to, UInt32(RENAME_EXCL))
            }
        }
        guard status == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    private static func backupError(fileName: String, underlying: Error? = nil) -> NSError {
        var info: [String: Any] = [
            NSLocalizedDescriptionKey: "Could not save a verified original icon for \(fileName). No icons were changed for this app."
        ]
        if let underlying { info[NSUnderlyingErrorKey] = underlying }
        return NSError(domain: "IconThemer", code: 18, userInfo: info)
    }

    private static func readRegularFile(
        at url: URL, allowMissing: Bool, allowEmpty: Bool
    ) throws -> Data? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard descriptor >= 0 else {
            if allowMissing && errno == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { _ = Darwin.close(descriptor) }

        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_size >= (allowEmpty ? 0 : 1),
              before.st_size <= maximumIconBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var bytes = Data(count: Int(before.st_size))
        let complete = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let start = buffer.baseAddress else { return buffer.count == 0 }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(descriptor, start.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if count == 0 { return false }
                offset += count
            }
            return true
        }
        guard complete else { throw CocoaError(.fileReadCorruptFile) }
        var after = stat()
        guard Darwin.fstat(descriptor, &after) == 0,
              after.st_dev == before.st_dev,
              after.st_ino == before.st_ino,
              after.st_size == before.st_size,
              after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes
    }
}
