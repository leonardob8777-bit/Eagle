import Darwin
import Foundation

/// Local file preparation for Custom Overwrite, independent of the native writer.
nonisolated enum EagleCustomOverwriteFiles {
    static let maximumSourceSize = 8 * 1024 * 1024

    enum SourceError: LocalizedError {
        case invalidSource

        var errorDescription: String? {
            "Choose a regular file between 1 byte and 8 MB."
        }
    }

    struct ImportedSource {
        let path: String
        let name: String
    }

    static func validatedTargetPath(_ target: String) -> String? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        guard normalized != "/",
              !normalized.contains("/../"),
              !normalized.hasSuffix("/..") else {
            return nil
        }
        return normalized
    }

    static func sourceExists(atPath path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var info = stat()
        guard path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) &&
            info.st_size > 0 && info.st_size <= Int64(maximumSourceSize)
    }

    static func readCompleteSource(atPath path: String, maximumSize: Int) -> Data? {
        guard maximumSize > 0, maximumSize <= maximumSourceSize else { return nil }
        let descriptor = path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }

        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_size > 0, info.st_size <= Int64(maximumSize) else { return nil }

        var data = Data(count: Int(info.st_size))
        let complete = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.read(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard complete else { return nil }

        var extra: UInt8 = 0
        while true {
            let count = Darwin.read(descriptor, &extra, 1)
            if count < 0 && errno == EINTR { continue }
            guard count == 0 else { return nil }
            break
        }
        var finalInfo = stat()
        guard Darwin.fstat(descriptor, &finalInfo) == 0,
              finalInfo.st_dev == info.st_dev,
              finalInfo.st_ino == info.st_ino,
              finalInfo.st_size == info.st_size,
              finalInfo.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              finalInfo.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
              finalInfo.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              finalInfo.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else { return nil }
        return data
    }

    static func importSource(
        _ url: URL,
        directory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
        maximumSize: Int = maximumSourceSize
    ) throws -> ImportedSource {
        let fm = FileManager.default
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard maximumSize > 0, maximumSize <= maximumSourceSize,
              let data = readCompleteSource(atPath: url.path, maximumSize: maximumSize) else {
            throw SourceError.invalidSource
        }
        let dest = directory.appendingPathComponent("customwrite-\(UUID().uuidString)")
        guard !fm.fileExists(atPath: dest.path) else { throw SourceError.invalidSource }
        try data.write(to: dest, options: .atomic)
        guard readCompleteSource(atPath: dest.path, maximumSize: maximumSize) == data else {
            try? fm.removeItem(at: dest)
            throw SourceError.invalidSource
        }
        return ImportedSource(path: dest.path, name: url.lastPathComponent)
    }
}

/// The staged source remains alive until an in-flight overwrite finishes,
/// even if the view is dismissed or a new source is selected.
@MainActor
final class EagleCustomOverwriteSourceStore {
    private var current: URL?
    private var retired: [URL] = []
    private var writing = false
    private(set) var isClosed = false

    func adopt(_ url: URL) {
        if let current { retire(current) }
        current = url
        isClosed = false
    }

    func beginWrite() -> String? {
        guard !writing, !isClosed, let current,
              EagleCustomOverwriteFiles.sourceExists(atPath: current.path) else { return nil }
        writing = true
        return current.path
    }

    func finishWrite() {
        writing = false
        cleanupRetired()
        if isClosed, let current {
            try? FileManager.default.removeItem(at: current)
            self.current = nil
        }
    }

    func close() {
        isClosed = true
        if let current { retire(current) }
        current = nil
        if !writing { cleanupRetired() }
    }

    private func retire(_ url: URL) {
        retired.append(url)
        if !writing { cleanupRetired() }
    }

    private func cleanupRetired() {
        for url in retired { try? FileManager.default.removeItem(at: url) }
        retired.removeAll()
    }
}
