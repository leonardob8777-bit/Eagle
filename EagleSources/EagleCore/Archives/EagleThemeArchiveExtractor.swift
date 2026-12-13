import Foundation

/// Shared theme extraction with bounded input and expansion. Packages inside
/// the limits keep the existing metadata filters. Extraction errors stop the
/// import so callers never publish a partially decoded theme.
/// The ZIP reader retains its original attribution in EagleZIPArchive.swift.
nonisolated enum EagleThemeArchiveExtractor {
    static let maximumArchiveBytes = 64 * 1024 * 1024
    private static let maximumEntryBytes: UInt64 = 16 * 1024 * 1024
    private static let maximumExpandedBytes: UInt64 = 128 * 1024 * 1024
    private static let maximumEntries = 4096

    static func extract(
        at source: URL,
        to destination: URL,
        archiveLog: @escaping @Sendable (String) -> Void,
        log: (String) -> Void
    ) throws {
        try FileManager.default.createDirectory(
            at: destination,
            withIntermediateDirectories: true
        )

        let archive = try ZipArchive(
            data: readArchiveData(at: source), log: archiveLog,
            maximumEntries: maximumEntries
        )
        guard archive.entries.count <= maximumEntries else {
            throw ZipError.corruptArchive("Theme archive contains too many entries")
        }
        var remainingExpandedBytes = maximumExpandedBytes
        for entry in archive.entries where !entry.isDirectory {
            let normalizedPath = entry.path.replacingOccurrences(of: "\\", with: "/")
            // These entries are skipped below, so they cannot consume disk or
            // expanded-byte budget for an otherwise valid theme.
            if isArchiveMetadata(normalizedPath) || normalizedPath.contains("..") { continue }
            guard entry.uncompressedSize <= maximumEntryBytes,
                  entry.uncompressedSize <= remainingExpandedBytes else {
                throw ZipError.corruptArchive("Theme archive exceeds the expansion limit")
            }
            remainingExpandedBytes -= entry.uncompressedSize
        }
        log("zip entries: \(archive.entries.count)")

        for entry in archive.entries {
            log("entry: \(entry.path)")

            let normalizedPath = entry.path.replacingOccurrences(of: "\\", with: "/")
            if isArchiveMetadata(normalizedPath) {
                log("skip archive metadata: \(normalizedPath)")
                continue
            }
            let outputURL = destination.appendingPathComponent(normalizedPath)

            log("output: \(outputURL.path)")

            guard !normalizedPath.contains("..") else {
                log("skip path traversal: \(normalizedPath)")
                continue
            }

            if entry.isDirectory {
                do {
                    try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                } catch {
                    log("mkdir fail: \(error.localizedDescription)")
                    throw error
                }

            } else {

                do {
                    try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let extracted = try archive.extract(entry)
                    log("extracted size: \(extracted.count)")

                    try extracted.write(to: outputURL)
                    log("wrote to file")
                } catch {
                    log("extract fail: \(entry.path) to \(error.localizedDescription)")
                    throw error
                }
            }
        }

        log("contents:")

        if let e = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: nil) { for case let fileURL as URL in e { log(fileURL.path) } }
    }

    private static func isArchiveMetadata(_ normalizedPath: String) -> Bool {
        let pathComponents = normalizedPath.split(separator: "/").map(String.init)
        return pathComponents.contains("__MACOSX") ||
            pathComponents.last == ".DS_Store" ||
            pathComponents.last?.hasPrefix("._") == true
    }

    static func readArchiveData(at source: URL, maximumBytes: Int = maximumArchiveBytes) throws -> Data {
        guard maximumBytes > 0 else { throw ZipError.corruptArchive("Invalid theme archive limit") }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maximumBytes else {
            throw ZipError.corruptArchive("Theme archive exceeds 64 MiB or is not a regular file")
        }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        var data = Data()
        data.reserveCapacity(size)
        while true {
            let remaining = maximumBytes - data.count
            let chunk = try handle.read(upToCount: min(64 * 1024, remaining + 1))
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
            guard data.count <= maximumBytes else {
                throw ZipError.corruptArchive("Theme archive exceeds 64 MiB")
            }
        }
        guard data.count == size else {
            throw ZipError.corruptArchive("Theme archive changed while being read")
        }
        return data
    }

    static func copyArchive(
        at source: URL, to destination: URL, maximumBytes: Int = maximumArchiveBytes
    ) throws {
        guard maximumBytes > 0 else { throw ZipError.corruptArchive("Invalid theme archive limit") }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maximumBytes else {
            throw ZipError.corruptArchive("Theme archive exceeds 64 MiB or is not a regular file")
        }
        try Data().write(to: destination, options: .withoutOverwriting)
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var copied = 0
            while true {
                let chunk = try input.read(upToCount: min(64 * 1024, maximumBytes - copied + 1))
                guard let chunk, !chunk.isEmpty else { break }
                guard chunk.count <= maximumBytes - copied else {
                    throw ZipError.corruptArchive("Theme archive exceeds 64 MiB")
                }
                try output.write(contentsOf: chunk)
                copied += chunk.count
            }
            guard copied == size else {
                throw ZipError.corruptArchive("Theme archive changed while being copied")
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}
