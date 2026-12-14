import Foundation
import Combine
import ImageIO

/// Metadata gates shared by local and downloaded gallery previews. Gallery
/// artwork never needs a full-resolution decode to decide whether to display.
nonisolated enum EagleRemoteMediaValidation {
    static let maximumBytes = 40 * 1024 * 1024
    static let maximumDimension = 8_192
    static let maximumPixels = 32 * 1024 * 1024

    static func localFileIsWithinLimit(_ url: URL) -> Bool {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [
                  .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
              ]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maximumBytes else {
            return false
        }
        return true
    }

    static func imageDataIsWithinLimit(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maximumDimension, height <= maximumDimension,
              width * height <= maximumPixels else { return false }
        return true
    }
}

private final class EagleRemoteMediaCacheEntry {
    let data: Data
    let mimeType: String

    init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

@MainActor
final class EagleRemoteMediaLoader: ObservableObject {
    enum State {
        case loading
        case loaded(Data, String, UUID)
        case failed
    }

    private static let cache: NSCache<NSURL, EagleRemoteMediaCacheEntry> = {
        let cache = NSCache<NSURL, EagleRemoteMediaCacheEntry>()
        // Room for every thumbnail of a gallery, so scrolling back does not download them again.
        cache.countLimit = 80
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    @Published private(set) var state: State = .loading
    private var loadedURL: URL?
    private var generation = UUID()

    func release() {
        generation = UUID()
        loadedURL = nil
        state = .loading
    }

    static func clearCache() { cache.removeAllObjects() }

    func load(_ url: URL, forceRefresh: Bool = false) async {
        if !forceRefresh, loadedURL == url, case .loaded = state {
            return
        }

        loadedURL = url
        let requestGeneration = UUID()
        generation = requestGeneration
        state = .loading

        if !forceRefresh, let cached = Self.cache.object(forKey: url as NSURL) {
            state = .loaded(cached.data, cached.mimeType, requestGeneration)
            return
        }

        for attempt in 0..<2 {
            do {
                try Task.checkCancellation()
                guard generation == requestGeneration else { return }
                if url.isFileURL {
                    guard EagleRemoteMediaValidation.localFileIsWithinLimit(url) else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard EagleRemoteMediaValidation.imageDataIsWithinLimit(data) else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    let type = Self.mimeType(for: url, response: nil)
                    Self.cache.setObject(
                        EagleRemoteMediaCacheEntry(data: data, mimeType: type),
                        forKey: url as NSURL, cost: data.count
                    )
                    guard generation == requestGeneration else { return }
                    state = .loaded(data, type, requestGeneration)
                    return
                }
                var request = URLRequest(url: url)
                request.timeoutInterval = 35
                request.cachePolicy = forceRefresh || attempt > 0
                    ? .reloadIgnoringLocalCacheData
                    : .returnCacheDataElseLoad

                let (file, response) = try await EagleBoundedDownloadedData.fetchFile(
                    request, maximumBytes: EagleRemoteMediaValidation.maximumBytes
                )
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                guard generation == requestGeneration else { return }

                guard
                    let http = response as? HTTPURLResponse,
                    (200..<300).contains(http.statusCode),
                    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                    size > 0, size <= EagleRemoteMediaValidation.maximumBytes
                else {
                    throw URLError(.cannotDecodeContentData)
                }
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                guard EagleRemoteMediaValidation.imageDataIsWithinLimit(data) else {
                    throw URLError(.cannotDecodeContentData)
                }

                let type = Self.mimeType(for: url, response: response)
                Self.cache.setObject(
                    EagleRemoteMediaCacheEntry(data: data, mimeType: type),
                    forKey: url as NSURL, cost: data.count
                )
                guard generation == requestGeneration else { return }
                state = .loaded(data, type, requestGeneration)
                return
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == requestGeneration else { return }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                }
            }
        }

        guard !Task.isCancelled, generation == requestGeneration else { return }
        state = .failed
    }

    private static func mimeType(for url: URL, response: URLResponse?) -> String {
        if let mimeType = response?.mimeType, mimeType.hasPrefix("image/") {
            return mimeType
        }

        switch url.pathExtension.lowercased() {
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "png": return "image/png"
        default: return "image/jpeg"
        }
    }
}
