import Darwin
import Foundation

/// Shares only an exact-build kernelcache that Terminus has already cached.
/// This never downloads an image or touches the native KRW session.
nonisolated enum EagleTerminusKernelcacheExport {
    enum ExportError: Error {
        case cacheUnavailable
        case invalidCache
        case changedDuringCopy
        case io(Int32)
    }

    private static let minimumSize: Int64 = 1 << 20
    private static let maximumSize: Int64 = 512 << 20

    static func hasCachedImage(
        for profile: EagleTerminusProfile,
        cachesDirectory: URL? = nil
    ) -> Bool {
        guard let source = try? openSource(
            for: profile, cachesDirectory: cachesDirectory
        ) else { return false }
        Darwin.close(source.fd)
        return true
    }

    /// Copies from an already opened, regular cache file into a private,
    /// unique export directory. ShareLink receives the stable copy rather
    /// than the path Terminus may replace during a later probe.
    static func makeShareCopy(
        for profile: EagleTerminusProfile,
        cachesDirectory: URL? = nil,
        exportDirectory: URL? = nil
    ) throws -> URL {
        let source = try openSource(for: profile, cachesDirectory: cachesDirectory)
        defer { Darwin.close(source.fd) }

        let manager = FileManager.default
        let exports = exportDirectory ?? manager.temporaryDirectory
        let folder = exports.appendingPathComponent(
            "EagleTerminusExport-\(UUID().uuidString)", isDirectory: true
        )
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        let destination = folder.appendingPathComponent(filename(for: profile))
        var published = false
        defer { if !published { try? manager.removeItem(at: folder) } }
        let output = destination.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        }
        guard output >= 0 else { throw ExportError.io(errno) }
        defer { Darwin.close(output) }

        var copied: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while copied < source.info.st_size {
            let remaining = Int(min(Int64(buffer.count), source.info.st_size - copied))
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(source.fd, bytes.baseAddress, remaining)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw ExportError.io(errno)
            }
            guard count > 0 else { throw ExportError.changedDuringCopy }
            var written = 0
            while written < count {
                let result = buffer.withUnsafeBytes { bytes in
                    Darwin.write(output, bytes.baseAddress!.advanced(by: written), count - written)
                }
                if result < 0 {
                    if errno == EINTR { continue }
                    throw ExportError.io(errno)
                }
                guard result > 0 else { throw ExportError.io(EIO) }
                written += result
            }
            copied += Int64(count)
        }
        var after = stat()
        guard fstat(source.fd, &after) == 0 else { throw ExportError.io(errno) }
        guard after.st_ino == source.info.st_ino,
              after.st_dev == source.info.st_dev,
              after.st_size == source.info.st_size,
              after.st_mtimespec.tv_sec == source.info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == source.info.st_mtimespec.tv_nsec else {
            throw ExportError.changedDuringCopy
        }
        guard fsync(output) == 0 else { throw ExportError.io(errno) }
        published = true
        return destination
    }

    private struct Source {
        let fd: Int32
        let info: stat
    }

    private static func openSource(
        for profile: EagleTerminusProfile,
        cachesDirectory: URL?
    ) throws -> Source {
        let caches = try cachesDirectory ?? FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        let directory = caches.appendingPathComponent("Kernelcaches", isDirectory: true)
        let directoryFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryFD >= 0 else { throw ExportError.cacheUnavailable }
        defer { Darwin.close(directoryFD) }
        let fd = filename(for: profile).withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard fd >= 0 else { throw ExportError.cacheUnavailable }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size >= minimumSize,
              info.st_size <= maximumSize else {
            Darwin.close(fd)
            throw ExportError.invalidCache
        }
        return Source(fd: fd, info: info)
    }

    private static func filename(for profile: EagleTerminusProfile) -> String {
        // These values come only from EagleTerminusProfile's fixed enum and
        // reproduce KRWTargetProfileName in pinned target_profile.m.
        "kernelcache.\(profile.machine.lowercased())-\(profile.systemBuild).im4p"
    }
}
