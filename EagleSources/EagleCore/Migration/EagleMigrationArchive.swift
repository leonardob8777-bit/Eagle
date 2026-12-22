import CryptoKit
import Darwin
import Foundation

/// A bounded transport for files already snapshotted inside Eagle's container.
/// The ZIP only contains opaque chunks; user paths live in a checked manifest.
nonisolated enum EagleMigrationArchive {
    struct Chunk: Codable, Sendable, Equatable {
        let name: String
        let size: Int64
        let sha256: String
    }

    struct FileRecord: Codable, Sendable, Equatable {
        let path: String
        let size: Int64
        let sha256: String
        let chunks: [Chunk]
    }

    struct Manifest: Codable, Sendable, Equatable {
        let version: Int
        let sourceIdentifier: String
        let sourceHome: String
        let createdAt: Date
        let directories: [String]
        let files: [FileRecord]
    }

    enum Failure: Error, LocalizedError {
        case invalidSnapshot, sourceChanged, invalidPackage, limitExceeded, destinationExists

        var errorDescription: String? {
            switch self {
            case .invalidSnapshot: "The migration snapshot contains an unsupported file or path."
            case .sourceChanged: "The migration source changed while it was being copied."
            case .invalidPackage: "The migration package is incomplete, damaged or unsupported."
            case .limitExceeded: "The migration package exceeds its storage or entry limits."
            case .destinationExists: "The migration destination already exists."
            }
        }
    }

    static let maximumBytes: Int64 = 3 * 1_024 * 1_024 * 1_024
    static let maximumChunkBytes = 64 * 1_024 * 1_024
    static let maximumManifestBytes = 8 * 1_024 * 1_024
    private static let maximumFiles = 16_384
    private static let maximumDirectories = 16_384
    private static let maximumChunks = 32_768
    private static let manifestName = "Manifest.json"
    private static let payloadDirectory = "Payloads"
    private static let requiredDirectories: Set<String> = [
        "Documents", "Library", "Library/Application Support", "Library/Caches"
    ]

    private struct Receipt: Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let links: nlink_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            mode = info.st_mode
            links = info.st_nlink
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }

        var isDirectory: Bool { mode & mode_t(S_IFMT) == mode_t(S_IFDIR) }
    }

    static func write(
        snapshot: URL, sourceIdentifier: String, sourceHome: String, to destination: URL
    ) throws -> Manifest {
        try Task.checkCancellation()
        guard validIdentifier(sourceIdentifier), validHome(sourceHome),
              snapshot.isFileURL, destination.isFileURL else { throw Failure.invalidSnapshot }
        try requireAbsent(destination)
        let before = try inventory(snapshot)
        let stage = try makeStage(beside: destination)
        defer { try? FileManager.default.removeItem(at: stage) }
        let payload = stage.appendingPathComponent(payloadDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: false)
        var records: [FileRecord] = []
        for path in before.keys.sorted() {
            try Task.checkCancellation()
            guard let receipt = before[path], !receipt.isDirectory else { continue }
            records.append(try copyIntoChunks(
                source: snapshot.appendingPathComponent(path), path: path,
                expected: receipt, payload: payload
            ))
        }
        let manifest = Manifest(
            version: 1, sourceIdentifier: sourceIdentifier, sourceHome: sourceHome,
            createdAt: Date(),
            directories: before.keys.filter { before[$0]!.isDirectory }.sorted(), files: records
        )
        try validate(manifest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let manifestData = try encoder.encode(manifest)
        guard manifestData.count <= maximumManifestBytes else { throw Failure.limitExceeded }
        try manifestData.write(to: stage.appendingPathComponent(manifestName), options: .withoutOverwriting)
        guard try inventory(snapshot) == before else { throw Failure.sourceChanged }

        // The shared writer is streaming and remains unchanged. Its staging
        // tree only contains non-hidden opaque names and the manifest.
        let archive = destination.deletingLastPathComponent().appendingPathComponent(
            ".EagleMigrationPackage-\(UUID().uuidString)"
        )
        defer { try? FileManager.default.removeItem(at: archive) }
        try createZipArchive(fromDirectory: stage, to: archive, log: { _ in })
        try synchronizeFile(archive)
        guard try inventory(snapshot) == before else { throw Failure.sourceChanged }
        try Task.checkCancellation()
        try publishExclusively(archive, to: destination)
        return manifest
    }

    static func extract(from package: URL, to destination: URL) throws -> Manifest {
        try Task.checkCancellation()
        guard package.isFileURL, destination.isFileURL else { throw Failure.invalidPackage }
        try requireAbsent(destination)
        let input = try MappedInput(source: package, beside: destination)
        let data = input.data
        try validateZIPEnvelope(data)
        let archive = try ZipArchive(data: data, log: { _ in }, maximumEntries: maximumChunks + 2)
        var entries: [String: ZipEntry] = [:]
        for entry in archive.entries {
            guard entries[entry.path] == nil, entry.compressionMethod == 0,
                  entry.compressedSize == entry.uncompressedSize else { throw Failure.invalidPackage }
            entries[entry.path] = entry
        }
        guard let manifestEntry = entries[manifestName], !manifestEntry.isDirectory,
              manifestEntry.uncompressedSize > 0,
              manifestEntry.uncompressedSize <= maximumManifestBytes else { throw Failure.invalidPackage }
        let manifest = try JSONDecoder().decode(Manifest.self, from: archive.extract(manifestEntry))
        try validate(manifest)
        let expectedNames = Set([manifestName, payloadDirectory + "/"] +
            manifest.files.flatMap { $0.chunks.map(\.name) })
        guard Set(entries.keys) == expectedNames,
              let payloadEntry = entries[payloadDirectory + "/"], payloadEntry.isDirectory,
              payloadEntry.uncompressedSize == 0 else { throw Failure.invalidPackage }
        for file in manifest.files {
            for chunk in file.chunks {
                guard let entry = entries[chunk.name], !entry.isDirectory,
                      entry.uncompressedSize == UInt64(chunk.size) else { throw Failure.invalidPackage }
            }
        }

        let stage = try makeStage(beside: destination)
        defer { try? FileManager.default.removeItem(at: stage) }
        for directory in manifest.directories.sorted(by: { $0.count < $1.count }) {
            try FileManager.default.createDirectory(
                at: stage.appendingPathComponent(directory), withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let chunkTemporary = stage.appendingPathComponent(".MigrationChunk-\(UUID().uuidString)")
        for file in manifest.files {
            try Task.checkCancellation()
            let output = stage.appendingPathComponent(file.path)
            let outputDescriptor = Darwin.open(
                output.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                mode_t(0o600)
            )
            guard outputDescriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
            var outputOpen = true
            do {
                var hasher = SHA256()
                var total: Int64 = 0
                for chunk in file.chunks {
                    guard let entry = entries[chunk.name] else { throw Failure.invalidPackage }
                    try archive.extract(entry, to: chunkTemporary)
                    try input.discard(offset: Int(entry.dataOffset), count: Int(entry.compressedSize))
                    let result = try appendChunk(
                        chunkTemporary, to: outputDescriptor, expected: chunk.size, wholeHasher: &hasher
                    )
                    guard result == chunk.sha256 else { throw Failure.invalidPackage }
                    try FileManager.default.removeItem(at: chunkTemporary)
                    total += chunk.size
                }
                guard total == file.size, hex(hasher.finalize()) == file.sha256,
                      Darwin.fsync(outputDescriptor) == 0 else { throw Failure.invalidPackage }
                let closed = Darwin.close(outputDescriptor)
                outputOpen = false
                guard closed == 0 else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                if outputOpen { _ = Darwin.close(outputDescriptor) }
                throw error
            }
        }
        try Task.checkCancellation()
        try publishExclusively(stage, to: destination)
        return manifest
    }

    private static func inventory(_ root: URL) throws -> [String: Receipt] {
        var rootInfo = stat()
        guard Darwin.lstat(root.path, &rootInfo) == 0,
              rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { throw Failure.invalidSnapshot }
        var error: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: [],
            errorHandler: { _, failure in error = failure; return false }
        ) else { throw Failure.invalidSnapshot }
        let prefix = root.standardizedFileURL.path + "/"
        var result: [String: Receipt] = [:]
        var folded = Set<String>()
        var total: Int64 = 0
        var fileCount = 0
        var directoryCount = 0
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let absolute = url.standardizedFileURL.path
            guard absolute.hasPrefix(prefix) else { throw Failure.invalidSnapshot }
            let relative = String(absolute.dropFirst(prefix.count))
            var info = stat()
            guard Darwin.lstat(url.path, &info) == 0 else { throw Failure.sourceChanged }
            let receipt = Receipt(info)
            let regular = info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
            guard receipt.isDirectory || (regular && info.st_nlink == 1 && info.st_size >= 0),
                  validPath(relative, directory: receipt.isDirectory),
                  folded.insert(fold(relative)).inserted else { throw Failure.invalidSnapshot }
            if receipt.isDirectory { directoryCount += 1 } else {
                fileCount += 1
                guard Int64(info.st_size) <= maximumBytes - total else { throw Failure.limitExceeded }
                total += Int64(info.st_size)
            }
            guard fileCount <= maximumFiles, directoryCount <= maximumDirectories else {
                throw Failure.limitExceeded
            }
            result[relative] = receipt
        }
        if let error { throw error }
        guard requiredDirectories.isSubset(of: Set(result.filter { $0.value.isDirectory }.keys)),
              result["Preferences.plist"]?.isDirectory == false else { throw Failure.invalidSnapshot }
        return result
    }

    private static func copyIntoChunks(
        source: URL, path: String, expected: Receipt, payload: URL
    ) throws -> FileRecord {
        let descriptor = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw Failure.sourceChanged }
        defer { _ = Darwin.close(descriptor) }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0, Receipt(info) == expected else {
            throw Failure.sourceChanged
        }
        var remaining = Int64(expected.size)
        var wholeHasher = SHA256()
        var chunks: [Chunk] = []
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while remaining > 0 {
            let size = min(remaining, Int64(maximumChunkBytes))
            let name = UUID().uuidString + ".bin"
            let target = payload.appendingPathComponent(name)
            let output = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            guard output >= 0 else { throw CocoaError(.fileWriteUnknown) }
            var chunkHasher = SHA256()
            var outputOpen = true
            do {
                var copied: Int64 = 0
                while copied < size {
                    try Task.checkCancellation()
                    let wanted = min(buffer.count, Int(size - copied))
                    let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, wanted) }
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { throw Failure.sourceChanged }
                    let data = Data(buffer.prefix(count))
                    wholeHasher.update(data: data)
                    chunkHasher.update(data: data)
                    try writeAll(data, to: output)
                    copied += Int64(count)
                }
                let closed = Darwin.close(output)
                outputOpen = false
                guard closed == 0 else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                if outputOpen { _ = Darwin.close(output) }
                throw error
            }
            chunks.append(Chunk(name: payloadDirectory + "/" + name, size: size, sha256: hex(chunkHasher.finalize())))
            guard chunks.count <= maximumChunks else { throw Failure.limitExceeded }
            remaining -= size
        }
        var extra: UInt8 = 0
        var last: Int
        repeat { last = Darwin.read(descriptor, &extra, 1) } while last < 0 && errno == EINTR
        guard last == 0, Darwin.fstat(descriptor, &info) == 0, Receipt(info) == expected else {
            throw Failure.sourceChanged
        }
        return FileRecord(path: path, size: Int64(expected.size), sha256: hex(wholeHasher.finalize()), chunks: chunks)
    }

    private static func appendChunk(
        _ source: URL, to output: Int32, expected: Int64, wholeHasher: inout SHA256
    ) throws -> String {
        let descriptor = Darwin.open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw Failure.invalidPackage }
        defer { _ = Darwin.close(descriptor) }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_nlink == 1, before.st_size == expected else { throw Failure.invalidPackage }
        var consumed: Int64 = 0
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while consumed < expected {
            try Task.checkCancellation()
            let wanted = min(buffer.count, Int(expected - consumed))
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, wanted) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw Failure.invalidPackage }
            let data = Data(buffer.prefix(count))
            hasher.update(data: data)
            wholeHasher.update(data: data)
            try writeAll(data, to: output)
            consumed += Int64(count)
        }
        var after = stat()
        guard Darwin.fstat(descriptor, &after) == 0, Receipt(before) == Receipt(after) else {
            throw Failure.invalidPackage
        }
        return hex(hasher.finalize())
    }

    private static func validate(_ manifest: Manifest) throws {
        guard manifest.version == 1, validIdentifier(manifest.sourceIdentifier), validHome(manifest.sourceHome),
              manifest.createdAt.timeIntervalSince1970.isFinite,
              manifest.files.count <= maximumFiles,
              manifest.directories.count <= maximumDirectories else { throw Failure.invalidPackage }
        var paths = Set<String>()
        var folded = Set<String>()
        for directory in manifest.directories {
            try Task.checkCancellation()
            guard validPath(directory, directory: true), paths.insert(directory).inserted,
                  folded.insert(fold(directory)).inserted else { throw Failure.invalidPackage }
        }
        let directories = paths
        guard requiredDirectories.isSubset(of: directories) else { throw Failure.invalidPackage }
        var chunks = Set<String>()
        var total: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            guard validPath(file.path, directory: false), paths.insert(file.path).inserted,
                  folded.insert(fold(file.path)).inserted, file.size >= 0,
                  file.size <= maximumBytes - total, validDigest(file.sha256) else { throw Failure.invalidPackage }
            total += file.size
            var bytes: Int64 = 0
            for (index, chunk) in file.chunks.enumerated() {
                try Task.checkCancellation()
                guard validChunkName(chunk.name), chunks.insert(chunk.name).inserted,
                      chunks.count <= maximumChunks, chunk.size > 0,
                      chunk.size <= Int64(maximumChunkBytes), chunk.size <= file.size - bytes,
                      (index == file.chunks.count - 1 || chunk.size == maximumChunkBytes),
                      validDigest(chunk.sha256) else { throw Failure.invalidPackage }
                bytes += chunk.size
            }
            guard bytes == file.size, (file.size == 0) == file.chunks.isEmpty else { throw Failure.invalidPackage }
        }
        guard manifest.files.contains(where: { $0.path == "Preferences.plist" }) else { throw Failure.invalidPackage }
        for path in paths {
            try Task.checkCancellation()
            let components = path.split(separator: "/")
            if components.count > 1 {
                for end in 1..<components.count {
                    guard directories.contains(components[..<end].joined(separator: "/")) else {
                        throw Failure.invalidPackage
                    }
                }
            }
        }
    }

    private static func validPath(_ path: String, directory: Bool) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 4_096, !path.hasPrefix("/"), !path.contains("\\"),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count <= 64,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }) else { return false }
        if directory && requiredDirectories.contains(path) { return true }
        if !directory && path == "Preferences.plist" { return true }
        return ["Documents/", "Library/Application Support/", "Library/Caches/"].contains(where: path.hasPrefix)
    }

    private struct MappedInput {
        let data: Data
        private let address: UnsafeMutableRawPointer
        private let length: Int
        private let descriptor: Int32

        init(source: URL, beside destination: URL) throws {
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(
                ".EagleMigrationInput-\(UUID().uuidString)"
            )
            let identity = try EagleBoundedDownloadedData.copyLocalFile(
                source, to: temporary, maximumBytes: Int(maximumBytes)
            )
            defer { identity.removeIfOwned(at: temporary) }
            let opened = Darwin.open(temporary.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard opened >= 0 else { throw Failure.invalidPackage }
            var ownsDescriptor = false
            defer { if !ownsDescriptor { _ = Darwin.close(opened) } }
            var info = stat()
            guard Darwin.fstat(opened, &info) == 0, info.st_size >= 22,
                  info.st_size <= maximumBytes,
                  EagleOwnedFileIdentity(info) == identity,
                  identity.removeIfOwned(at: temporary),
                  let mapped = Darwin.mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, opened, 0),
                  mapped != MAP_FAILED else { throw Failure.invalidPackage }
            address = mapped
            length = Int(info.st_size)
            descriptor = opened
            ownsDescriptor = true
            data = Data(bytesNoCopy: mapped, count: length, deallocator: .custom { pointer, count in
                _ = Darwin.munmap(pointer, count)
                _ = Darwin.close(opened)
            })
        }

        func discard(offset: Int, count: Int) throws {
            // This is our read-only file mapping, never an arbitrary Data
            // allocation. Discard consumed pages to bound RSS on GiB packages.
            let page = Int(Darwin.getpagesize())
            let start = offset / page * page
            let end = min(length, ((offset + count + page - 1) / page) * page)
            guard end > start else { return }
            // Darwin's MADV_DONTNEED is advisory and retained a GiB of clean
            // pages in the regression fixture. Replacing this exact owned,
            // read-only slice with the same file mapping releases residency
            // while keeping all Data addresses and future reads valid.
            let mapped = Darwin.mmap(
                address.advanced(by: start), end - start, PROT_READ,
                MAP_PRIVATE | MAP_FIXED, descriptor, off_t(start)
            )
            guard mapped != MAP_FAILED else { throw CocoaError(.fileReadUnknown) }
        }
    }

    /// This format uses the shared writer's ZIP32/STORED dialect only. Check
    /// the metadata which ZipEntry deliberately does not expose: a central
    /// symlink attribute must not masquerade as a regular migration payload.
    private static func validateZIPEnvelope(_ data: Data) throws {
        guard data.count >= 22 else { throw Failure.invalidPackage }
        let end = data.count - 22
        guard data.scan(at: end) as UInt32 == 0x06054b50,
              data.scan(at: end + 4) as UInt16 == 0,
              data.scan(at: end + 6) as UInt16 == 0,
              data.scan(at: end + 20) as UInt16 == 0 else { throw Failure.invalidPackage }
        let count = Int(data.scan(at: end + 10) as UInt16)
        let centralSize = Int(data.scan(at: end + 12) as UInt32)
        let centralOffset = Int(data.scan(at: end + 16) as UInt32)
        guard count > 0, count <= maximumChunks + 2,
              Int(data.scan(at: end + 8) as UInt16) == count,
              centralOffset <= end, centralSize == end - centralOffset else { throw Failure.invalidPackage }
        var cursor = centralOffset
        var localCursor = 0
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor <= end, end - cursor >= 46,
                  data.scan(at: cursor) as UInt32 == 0x02014b50,
                  data.scan(at: cursor + 8) as UInt16 == 1 << 11,
                  data.scan(at: cursor + 10) as UInt16 == 0,
                  data.scan(at: cursor + 30) as UInt16 == 0,
                  data.scan(at: cursor + 32) as UInt16 == 0,
                  data.scan(at: cursor + 34) as UInt16 == 0 else { throw Failure.invalidPackage }
            let length = Int(data.scan(at: cursor + 28) as UInt16)
            guard length > 0, length <= 64, length <= end - cursor - 46 else { throw Failure.invalidPackage }
            let nameData = data.subdata(in: cursor + 46..<cursor + 46 + length)
            guard let name = String(data: nameData, encoding: .utf8),
                  name == manifestName || name == payloadDirectory + "/" || validChunkName(name) else {
                throw Failure.invalidPackage
            }
            let attributes = data.scan(at: cursor + 38) as UInt32
            guard attributes == (name.hasSuffix("/") ? 0x41ED0000 : 0x81A40000) else {
                throw Failure.invalidPackage
            }
            let compressed = data.scan(at: cursor + 20) as UInt32
            let uncompressed = data.scan(at: cursor + 24) as UInt32
            let checksum = data.scan(at: cursor + 16) as UInt32
            guard compressed == uncompressed,
                  Int(data.scan(at: cursor + 42) as UInt32) == localCursor,
                  localCursor <= centralOffset, centralOffset - localCursor >= 30,
                  data.scan(at: localCursor) as UInt32 == 0x04034b50,
                  data.scan(at: localCursor + 6) as UInt16 == 1 << 11,
                  data.scan(at: localCursor + 8) as UInt16 == 0,
                  data.scan(at: localCursor + 14) as UInt32 == checksum,
                  data.scan(at: localCursor + 18) as UInt32 == compressed,
                  data.scan(at: localCursor + 22) as UInt32 == uncompressed,
                  Int(data.scan(at: localCursor + 26) as UInt16) == length,
                  data.scan(at: localCursor + 28) as UInt16 == 0,
                  length <= centralOffset - localCursor - 30 else { throw Failure.invalidPackage }
            guard data.subdata(in: localCursor + 30..<localCursor + 30 + length) == nameData else {
                throw Failure.invalidPackage
            }
            let payloadOffset = localCursor + 30 + length
            guard Int(compressed) <= centralOffset - payloadOffset else { throw Failure.invalidPackage }
            localCursor = payloadOffset + Int(compressed)
            cursor += 46 + length
        }
        guard cursor == end, localCursor == centralOffset else { throw Failure.invalidPackage }
    }

    private static func validHome(_ home: String) -> Bool {
        guard home.hasPrefix("/"), home != "/", home.utf8.count <= 4_096, !home.hasSuffix("/"),
              !home.contains("\\"), !home.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        return home.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func validIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 255 && value.contains(".") &&
            value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || $0 == 45 || $0 == 46 }
    }

    private static func validChunkName(_ value: String) -> Bool {
        guard value.hasPrefix(payloadDirectory + "/"), value.hasSuffix(".bin") else { return false }
        let raw = String(value.dropFirst(payloadDirectory.count + 1).dropLast(4))
        return UUID(uuidString: raw)?.uuidString == raw
    }

    private static func validDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func fold(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func requireAbsent(_ url: URL) throws {
        var info = stat()
        let result = Darwin.lstat(url.path, &info)
        if result == 0 { throw Failure.destinationExists }
        guard errno == ENOENT else { throw CocoaError(.fileReadUnknown) }
    }

    private static func makeStage(beside destination: URL) throws -> URL {
        let stage = destination.deletingLastPathComponent().appendingPathComponent(
            ".EagleMigration-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return stage
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var position = 0
            while position < bytes.count {
                try Task.checkCancellation()
                let count = Darwin.write(descriptor, base.advanced(by: position), bytes.count - position)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
                position += count
            }
        }
    }

    private static func synchronizeFile(_ url: URL) throws {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { _ = Darwin.close(descriptor) }
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1,
              info.st_size > 0, info.st_size <= maximumBytes,
              Darwin.fsync(descriptor) == 0 else { throw Failure.limitExceeded }
    }

    private static func publishExclusively(_ source: URL, to destination: URL) throws {
        let result = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                Darwin.renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { throw Failure.destinationExists }
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
