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
        guard destination.isFileURL else { throw CocoaError(.fileWriteInvalidFileName) }
        // All current callers stage under the app's private temporary root.
        // Walk from that trusted directory, rather than opening the final
        // destination by path: an ancestor symlink would otherwise be
        // followed before O_NOFOLLOW could inspect the final component.
        let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL
        let destinationPath = destination.standardizedFileURL.path
        let rootPath = temporaryRoot.path
        guard destinationPath.hasPrefix(rootPath + "/") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let relative = String(destinationPath.dropFirst(rootPath.count + 1))
        let destinationComponents = relative.split(
            separator: "/", omittingEmptySubsequences: false
        ).map(String.init)
        guard !destinationComponents.isEmpty,
              destinationComponents.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." &&
                  !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let temporaryDescriptor = temporaryRoot.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard temporaryDescriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(temporaryDescriptor) }
        let rootDescriptor = try openContainedDirectory(
            root: temporaryDescriptor, components: destinationComponents
        )
        defer { _ = Darwin.close(rootDescriptor) }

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
            // FileManager previously accepted repeated separators and `.` in
            // ordinary ZIP names. Collapse those harmless components before
            // the descriptor walk, while refusing absolute and parent paths.
            let components = normalizedPath.split(separator: "/")
                .map(String.init).filter { $0 != "." }
            let outputURL = destination.appendingPathComponent(normalizedPath)
            log("output: \(outputURL.path)")
            guard !normalizedPath.hasPrefix("/"), !normalizedPath.contains(".."),
                  !components.isEmpty,
                  components.allSatisfy({ !$0.isEmpty &&
                      !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }) else {
                log("skip path traversal: \(normalizedPath)")
                continue
            }

            if entry.isDirectory {
                do {
                    let directory = try openContainedDirectory(root: rootDescriptor, components: components)
                    _ = Darwin.close(directory)
                } catch {
                    log("mkdir fail: \(error.localizedDescription)")
                    throw error
                }

            } else {

                do {
                    let extracted = try archive.extract(entry)
                    log("extracted size: \(extracted.count)")
                    let parent = try openContainedDirectory(
                        root: rootDescriptor, components: Array(components.dropLast())
                    )
                    defer { _ = Darwin.close(parent) }
                    try writeContainedFile(extracted, name: components[components.count - 1], parent: parent)
                    log("wrote to file")
                } catch {
                    log("extract fail: \(entry.path) to \(error.localizedDescription)")
                    throw error
                }
            }
        }

        // Each accepted output was logged above. Reopening the destination by
        // path for a final listing could follow an ancestor swapped after the
        // descriptor-anchored extraction and disclose unrelated filenames.
    }

    private static func openContainedDirectory(root: Int32, components: [String]) throws -> Int32 {
        var current = Darwin.dup(root)
        guard current >= 0 else { throw CocoaError(.fileWriteUnknown) }
        do {
            for component in components {
                var next = component.withCString {
                    Darwin.openat(current, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                if next < 0, errno == ENOENT {
                    let created = component.withCString { Darwin.mkdirat(current, $0, mode_t(0o755)) }
                    guard created == 0 || errno == EEXIST else { throw CocoaError(.fileWriteUnknown) }
                    next = component.withCString {
                        Darwin.openat(current, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    }
                }
                guard next >= 0 else { throw CocoaError(.fileWriteUnknown) }
                _ = Darwin.close(current)
                current = next
            }
            return current
        } catch {
            _ = Darwin.close(current)
            throw error
        }
    }

    private static func writeContainedFile(_ data: Data, name: String, parent: Int32) throws {
        // Publish by directory descriptor. renameat replaces an existing leaf
        // entry (including a symlink) without following it, preserving the
        // previous ZIP duplicate-entry behavior inside the extraction root.
        let temporaryName = ".EagleTheme-\(UUID().uuidString)"
        var descriptor = temporaryName.withCString {
            Darwin.openat(parent, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o666))
        }
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { if descriptor >= 0 { _ = Darwin.close(descriptor) } }
        var published = false
        defer {
            if !published {
                _ = temporaryName.withCString { Darwin.unlinkat(parent, $0, 0) }
            }
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: written), bytes.count - written)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
                written += count
            }
        }
        guard Darwin.close(descriptor) == 0 else {
            descriptor = -1
            throw CocoaError(.fileWriteUnknown)
        }
        descriptor = -1
        let moved = temporaryName.withCString { source in
            name.withCString { target in Darwin.renameat(parent, source, parent, target) }
        }
        guard moved == 0 else { throw CocoaError(.fileWriteUnknown) }
        published = true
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
