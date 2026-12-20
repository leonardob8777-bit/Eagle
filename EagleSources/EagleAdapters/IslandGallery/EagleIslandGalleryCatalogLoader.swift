import Darwin
import Foundation

/// Owns Island catalog transport, validation and disk fallback outside the media facade.
/// Default ports retain the public cache location and shared network session.
nonisolated enum EagleIslandGalleryCatalogLoader {
    static func loadCatalog(
        force: Bool = false,
        fileManager: FileManager = .default,
        fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await EagleBoundedDownloadedData.fetch($0, maximumBytes: 2 * 1024 * 1024)
        }
    ) async throws -> EagleIslandGalleryCatalogResult<EagleIslandGalleryTheme> {
        let fm = fileManager
        let saved: URL?
        do {
            let root = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("EagleGallery/Island", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            saved = root.appendingPathComponent("island-gallery-v1.json")
        } catch {
            // A cache failure must not prevent a valid network catalog from loading.
            saved = nil
        }
        var request = URLRequest(url: URL(string: "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/catalogs/island-gallery-v1.json")!)
        request.timeoutInterval = 25
        request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        do {
            let (data, response) = try await fetch(request)
            guard let response = response as? HTTPURLResponse,
                  response.statusCode == 200, data.count <= 2 * 1024 * 1024 else { throw URLError(.badServerResponse) }
            let catalog = try JSONDecoder().decode(EagleIslandGalleryCatalog.self, from: data)
            guard catalog.isSupported else { throw URLError(.cannotParseResponse) }
            if let saved {
                // The validated response remains usable if persistence fails.
                try? data.write(to: saved, options: .atomic)
            }
            return EagleIslandGalleryCatalogResult(themes: catalog.themes, source: .network)
        } catch {
            if Task.isCancelled { throw error }
            guard let saved else { throw error }
            let data = try readCachedCatalog(at: saved, maximumBytes: 2 * 1024 * 1024)
            guard data.count <= 2 * 1024 * 1024 else { throw URLError(.cannotParseResponse) }
            let catalog = try JSONDecoder().decode(EagleIslandGalleryCatalog.self, from: data)
            guard catalog.isSupported else { throw URLError(.cannotParseResponse) }
            return EagleIslandGalleryCatalogResult(themes: catalog.themes, source: .cache)
        }
    }

    static func readCachedCatalog(at url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw URLError(.cannotParseResponse) }
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT: throw CocoaError(.fileReadNoSuchFile)
            case EACCES, EPERM: throw CocoaError(.fileReadNoPermission)
            default: throw CocoaError(.fileReadUnknown)
            }
        }
        defer { Darwin.close(descriptor) }

        var original = stat()
        guard Darwin.fstat(descriptor, &original) == 0,
              original.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              original.st_nlink == 1,
              original.st_size >= 0 else { throw CocoaError(.fileReadUnknown) }
        guard original.st_size <= Int64(maximumBytes) else {
            throw URLError(.cannotParseResponse)
        }
        let length = Int(original.st_size)
        var bytes = [UInt8](repeating: 0, count: length)
        var offset = 0
        while offset < length {
            let count = bytes.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress!.advanced(by: offset), length - offset)
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw CocoaError(.fileReadUnknown) }
            offset += count
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0 else {
            throw CocoaError(.fileReadUnknown)
        }
        var current = stat()
        guard Darwin.fstat(descriptor, &current) == 0,
              current.st_dev == original.st_dev,
              current.st_ino == original.st_ino,
              current.st_size == original.st_size else {
            throw CocoaError(.fileReadUnknown)
        }
        return Data(bytes)
    }
}
