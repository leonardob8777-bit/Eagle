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
        let url = URL(fileURLWithPath: path)
        let manager = FileManager.default
        guard maximumSize > 0,
              (try? manager.destinationOfSymbolicLink(atPath: path)) == nil,
              let attributes = try? manager.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= Int64(maximumSize),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        do {
            while data.count <= Int(size) {
                let count = min(1024 * 1024, Int(size) + 1 - data.count)
                guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else { break }
                data.append(chunk)
            }
        } catch {
            return nil
        }
        return data.count == Int(size) ? data : nil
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
