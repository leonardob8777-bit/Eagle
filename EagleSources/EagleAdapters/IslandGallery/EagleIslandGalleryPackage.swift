import Foundation
import UIKit
import CryptoKit
import Darwin

/// Reject unexpected PNG dimensions before asking ImageIO to inspect a frame.
/// The decoder still validates the complete PNG after this cheap header gate.
nonisolated enum EagleIslandPNGHeader {
    static func isExpectedFrame(_ data: Data) -> Bool {
        guard data.count >= 33 else { return false }
        // PNG signature, the required 13-byte first IHDR, width 1200 and height 500.
        let expected: [UInt8] = [
            0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
            0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x04, 0xb0, 0x00, 0x00, 0x01, 0xf4,
        ]
        return data.starts(with: expected)
    }
}

/// Read the exact bounded file that will be hashed and decoded. Keeping the
/// directory descriptor avoids adopting a replacement cache directory while
/// validating its frames.
nonisolated enum EagleIslandVerifiedFrameReader {
    static func readFrame(directoryFD: Int32, index: Int) -> Data? {
        guard (1...17).contains(index) else { return nil }
        let name = String(format: "frame%02d.png", index)
        let descriptor = name.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var opened = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              (opened.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              opened.st_nlink == 1,
              opened.st_size > 0,
              opened.st_size <= 2 * 1024 * 1024 else { return nil }
        let expected = Int(opened.st_size)
        var data = Data()
        data.reserveCapacity(expected)
        var buffer = [UInt8](repeating: 0, count: min(expected, 64 * 1024))
        while data.count < expected {
            let remaining = min(buffer.count, expected - data.count)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, remaining)
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
        var extra: UInt8 = 0
        let extraCount: Int
        while true {
            let result = Darwin.read(descriptor, &extra, 1)
            if result < 0 && errno == EINTR { continue }
            extraCount = result
            break
        }
        var finished = stat()
        guard extraCount == 0,
              Darwin.fstat(descriptor, &finished) == 0,
              finished.st_dev == opened.st_dev,
              finished.st_ino == opened.st_ino,
              finished.st_nlink == 1,
              finished.st_size == expected else { return nil }
        return data
    }
}

nonisolated struct EagleIslandLiveFrameReceipt: Sendable {
    let directory: URL
    let frameSHA256: [String]

    var digestString: String? {
        guard frameSHA256.count == 17,
              frameSHA256.allSatisfy({ value in
                  value.utf8.count == 64 && value.utf8.allSatisfy({ byte in
                      (48...57).contains(byte) || (97...102).contains(byte)
                  })
              }) else { return nil }
        return frameSHA256.joined()
    }
}

/// Owns Island package preparation, verified frame caching and staged extraction.
/// Keeps the detached worker and forwards cancellation without changing native applying.
nonisolated enum EagleIslandGalleryPackage {
    enum CacheCommitError: Error {
        case recoveryFailed(backup: URL, original: Error, recovery: Error)
    }

    static func prepare(
        theme: EagleIslandGalleryTheme? = nil,
        fileManager: @escaping @Sendable () -> FileManager = { .default },
        fetch: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await EagleBoundedDownloadedData.fetch($0, maximumBytes: 32 * 1024)
        },
        downloadPackage: @escaping @Sendable (URLRequest, Int) async throws -> (URL, URLResponse) = {
            try await EagleBoundedDownloadedData.fetchFile($0, maximumBytes: $1)
        },
        log: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        try await prepareVerified(
            theme: theme, fileManager: fileManager, fetch: fetch,
            downloadPackage: downloadPackage, log: log
        ).directory
    }

    static func prepareVerified(
        theme: EagleIslandGalleryTheme? = nil,
        fileManager: @escaping @Sendable () -> FileManager = { .default },
        fetch: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await EagleBoundedDownloadedData.fetch($0, maximumBytes: 32 * 1024)
        },
        downloadPackage: @escaping @Sendable (URLRequest, Int) async throws -> (URL, URLResponse) = {
            try await EagleBoundedDownloadedData.fetchFile($0, maximumBytes: $1)
        },
        log: @escaping @Sendable (String) -> Void
    ) async throws -> EagleIslandLiveFrameReceipt {
        // PNG validation and ZIP extraction must not stall the gallery UI.
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let fm = fileManager()
            let root = try fm.url(for: .cachesDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: true)
                .appendingPathComponent("EagleGallery/Island", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            if let theme, !theme.isSupported { throw URLError(.cannotParseResponse) }
            let themeID = theme?.id ?? "singularity-live"
            let savedManifest = root.appendingPathComponent("\(themeID)-v1.json")
            let manifestURL = URL(string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/catalogs/island-live-v1.json")!
            var request = URLRequest(url: manifestURL)
            request.timeoutInterval = 20
            let manifestData: Data
            if let theme {
                manifestData = try JSONEncoder().encode(theme.manifest)
            } else { do {
                let (data, response) = try await fetch(request)
                guard let response = response as? HTTPURLResponse,
                      response.statusCode == 200, data.count <= 32 * 1024 else {
                    throw URLError(.badServerResponse)
                }
                manifestData = data
            } catch {
                manifestData = try EagleIslandGalleryCatalogLoader.readCachedCatalog(
                    at: savedManifest, maximumBytes: 32 * 1024
                )
            } }
            let manifest = try JSONDecoder().decode(EagleIslandGalleryManifest.self, from: manifestData)
            try Task.checkCancellation()
            guard manifest.isSupported, manifest.id == themeID else { throw URLError(.cannotParseResponse) }
            let destination = root.appendingPathComponent("\(manifest.id)-v\(manifest.version)", isDirectory: true)
            if validFrames(in: destination, manifest: manifest) {
                return EagleIslandLiveFrameReceipt(directory: destination,
                                                   frameSHA256: manifest.frameSHA256)
            }

            request = URLRequest(url: manifest.packageURL)
            request.timeoutInterval = 90
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (download, response) = try await downloadPackage(request, manifest.byteCount)
            defer { try? fm.removeItem(at: download) }
            try Task.checkCancellation()
            let size = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let response = response as? HTTPURLResponse,
                  response.statusCode == 200, size == manifest.byteCount else {
                throw URLError(.badServerResponse)
            }
            let data = try Data(contentsOf: download, options: .mappedIfSafe)
            guard digest(data) == manifest.sha256 else { throw URLError(.secureConnectionFailed) }
            let archive = try ZipArchive(data: data, log: log)
            let expected = Set((1...17).map { String(format: "frame%02d.png", $0) })
            let entries = archive.entries
            guard entries.count == 17, Set(entries.map(\.path)) == expected,
                  entries.allSatisfy({ !$0.isDirectory && $0.uncompressedSize > 0 && $0.uncompressedSize <= 2 * 1024 * 1024 }) else {
                throw URLError(.cannotDecodeContentData)
            }
            let staging = root.appendingPathComponent(".island-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }
            for entry in entries {
                try Task.checkCancellation()
                try autoreleasepool {
                    try archive.extract(entry).write(to: staging.appendingPathComponent(entry.path), options: .atomic)
                }
            }
            guard validFrames(in: staging, manifest: manifest) else { throw URLError(.cannotDecodeContentData) }
            try Task.checkCancellation()
            // Keep the old cache recoverable until the staged frames are in
            // place. A failed move must not turn an offline Gallery into an
            // empty one. The backup stays intact if recovery itself fails.
            var backup: URL?
            if fm.fileExists(atPath: destination.path) {
                let previous = root.appendingPathComponent(
                    ".previous-\(themeID)-\(UUID().uuidString)", isDirectory: true
                )
                try fm.moveItem(at: destination, to: previous)
                backup = previous
            }
            do {
                try fm.moveItem(at: staging, to: destination)
            } catch {
                if let previous = backup {
                    do {
                        try fm.moveItem(at: previous, to: destination)
                    } catch let recovery {
                        throw CacheCommitError.recoveryFailed(
                            backup: previous, original: error, recovery: recovery
                        )
                    }
                }
                throw error
            }
            do {
                try manifestData.write(to: savedManifest, options: .atomic)
            } catch {
                if let previous = backup {
                    do {
                        try fm.moveItem(at: destination, to: staging)
                        try fm.moveItem(at: previous, to: destination)
                    } catch let recovery {
                        throw CacheCommitError.recoveryFailed(
                            backup: previous, original: error, recovery: recovery
                        )
                    }
                }
                throw error
            }
            if let backup { try? fm.removeItem(at: backup) }
            return EagleIslandLiveFrameReceipt(directory: destination,
                                               frameSHA256: manifest.frameSHA256)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func validFrames(in directory: URL, manifest: EagleIslandGalleryManifest) -> Bool {
        let directoryFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryFD >= 0 else { return false }
        defer { _ = Darwin.close(directoryFD) }
        return (1...17).allSatisfy { index in
            autoreleasepool {
            guard let data = EagleIslandVerifiedFrameReader.readFrame(
                      directoryFD: directoryFD, index: index
                  ),
                  digest(data) == manifest.frameSHA256[index - 1],
                  EagleIslandPNGHeader.isExpectedFrame(data),
                  let image = UIImage(data: data)?.cgImage else { return false }
            return image.width == 1200 && image.height == 500
            }
        }
    }
}
