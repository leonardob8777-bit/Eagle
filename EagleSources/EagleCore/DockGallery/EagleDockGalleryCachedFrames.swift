import Darwin
import Foundation

/// Owns cached-frame traversal and reads outside the Gallery screen.
/// The app supplies synchronous image validation in the original actor context.
@MainActor
enum EagleDockGalleryCachedFrames {
    typealias Read = @MainActor @Sendable (URL, Data.ReadingOptions) throws -> Data
    typealias ValidateFrame = @MainActor @Sendable (Data, EagleDockGalleryTheme) -> Bool

    private static let maximumFrameBytes = 16 * 1024 * 1024
    private static let maximumTotalBytes = 64 * 1024 * 1024

    /// Production cache hits use the same per-frame and aggregate bounds as
    /// the Apply receipt. All frames are read through one pinned directory FD.
    static func areValid(
        in directory: URL,
        theme: EagleDockGalleryTheme,
        validateFrame: ValidateFrame
    ) -> Bool {
        guard theme.isSupportedPackage,
              let directoryFD = openDirectory(directory) else { return false }
        defer { _ = Darwin.close(directoryFD) }
        var originalDirectory = stat()
        guard fstat(directoryFD, &originalDirectory) == 0 else { return false }

        var total = 0
        for index in 1...theme.frameCount {
            guard let data = readFrame(
                index, from: directoryFD, remainingTotal: maximumTotalBytes - total
            ) else { return false }
            total += data.count
            guard validateFrame(data, theme) else { return false }
        }
        // A rename during validation must not make an old directory look like
        // a valid cache hit at the URL returned to the caller.
        guard let currentFD = openDirectory(directory) else { return false }
        defer { _ = Darwin.close(currentFD) }
        var currentDirectory = stat()
        return fstat(currentFD, &currentDirectory) == 0 &&
            currentDirectory.st_dev == originalDirectory.st_dev &&
            currentDirectory.st_ino == originalDirectory.st_ino
    }

    private static func openDirectory(_ directory: URL) -> Int32? {
        guard directory.isFileURL else { return nil }
        let fd = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            _ = Darwin.close(fd)
            return nil
        }
        return fd
    }

    private static func readFrame(
        _ index: Int, from directoryFD: Int32, remainingTotal: Int
    ) -> Data? {
        let name = String(format: "frame%02d.png", index)
        let frameFD = name.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard frameFD >= 0 else { return nil }
        defer { _ = Darwin.close(frameFD) }
        var initial = stat()
        guard fstat(frameFD, &initial) == 0,
              initial.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              initial.st_nlink == 1,
              initial.st_size > 0,
              initial.st_size <= off_t(maximumFrameBytes),
              initial.st_size <= off_t(remainingTotal) else { return nil }

        var data = Data(capacity: Int(initial.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < Int(initial.st_size) {
            let amount = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(frameFD, bytes.baseAddress, min(bytes.count, Int(initial.st_size) - data.count))
            }
            if amount < 0 && errno == EINTR { continue }
            guard amount > 0 else { return nil }
            data.append(contentsOf: buffer.prefix(amount))
        }
        var beyond: UInt8 = 0
        var extra: Int
        repeat { extra = Darwin.read(frameFD, &beyond, 1) }
        while extra < 0 && errno == EINTR
        guard extra == 0 else { return nil }

        var final = stat()
        guard fstat(frameFD, &final) == 0,
              final.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              final.st_nlink == 1,
              final.st_dev == initial.st_dev,
              final.st_ino == initial.st_ino,
              final.st_size == initial.st_size,
              final.st_mtimespec.tv_sec == initial.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == initial.st_mtimespec.tv_nsec,
              final.st_ctimespec.tv_sec == initial.st_ctimespec.tv_sec,
              final.st_ctimespec.tv_nsec == initial.st_ctimespec.tv_nsec else { return nil }
        return data
    }

    /// The injected path retains the public 1/17-frame callback contract.
    static func areValid(
        in directory: URL,
        theme: EagleDockGalleryTheme,
        read: Read,
        validateFrame: ValidateFrame
    ) -> Bool {
        guard theme.isSupportedPackage else { return false }
        return (1...theme.frameCount).allSatisfy { index in
            let url = directory.appendingPathComponent(String(format: "frame%02d.png", index))
            guard let data = try? read(url, .mappedIfSafe) else { return false }
            return validateFrame(data, theme)
        }
    }
}
