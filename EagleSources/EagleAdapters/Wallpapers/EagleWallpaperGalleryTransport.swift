import CryptoKit
import Foundation

/// Catalog and package I/O for the wallpaper gallery.
nonisolated struct EagleWallpaperGalleryTransport {
    let bundledCatalogURL: @Sendable () -> URL?
    let requestData: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    /// Where the last collection is kept, to open the gallery with while the server answers.
    var savedCatalogURL: @Sendable () -> URL? = { nil }

    static let live = EagleWallpaperGalleryTransport(
        bundledCatalogURL: {
            Bundle.main.url(forResource: "catalog", withExtension: "json",
                            subdirectory: "EaglePrivateWallpapers")
        },
        requestData: { request in
            let limit = request.url == EagleWallpaperCatalogLocation.catalogURL
                ? 1024 * 1024 : EagleTendiesPackage.maximumCompressedSize
            return try await EagleBoundedDownloadedData.fetch(request, maximumBytes: limit)
        },
        savedCatalogURL: {
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("EagleGallery/wallpaper-v1.json")
        }
    )

    /// The collection as it was the last time.
    func saved() -> [EagleWallpaper] {
        guard let url = savedCatalogURL(), let data = try? Data(contentsOf: url), data.count <= 1024 * 1024,
              let remote = try? EagleWallpaperCatalog.decodeRemote(data) else { return [] }
        let bundled = (try? bundledWallpapers()) ?? []
        let localIDs = Set(bundled.map(\.id))
        return bundled + remote.filter { !localIDs.contains($0.id) }
    }

    func fetch(forceRefresh: Bool) async throws -> [EagleWallpaper] {
        let bundled = try bundledWallpapers()
        do {
            let remote = try await fetchRemote(forceRefresh: forceRefresh)
            let localIDs = Set(bundled.map(\.id))
            return bundled + remote.filter { !localIDs.contains($0.id) }
        } catch {
            if !bundled.isEmpty { return bundled }
            throw error
        }
    }

    private func bundledWallpapers() throws -> [EagleWallpaper] {
        guard let url = bundledCatalogURL() else { return [] }
        let data = try Data(contentsOf: url)
        return try EagleWallpaperCatalog.decodeBundled(data)
    }

    private func fetchRemote(forceRefresh: Bool) async throws -> [EagleWallpaper] {
        var request = URLRequest(url: EagleWallpaperCatalogLocation.catalogURL)
        request.timeoutInterval = 30
        if forceRefresh {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }

        let (data, response) = try await requestData(request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw EagleWallpaperError.invalidResponse
        }
        let wallpapers = try EagleWallpaperCatalog.decodeRemote(data)
        if let saved = savedCatalogURL() {
            try? FileManager.default.createDirectory(
                at: saved.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: saved, options: .atomic)
        }
        return wallpapers
    }

    func download(_ wallpaper: EagleWallpaper) async throws -> Data {
        guard let url = wallpaper.downloadURL else { throw URLError(.badURL) }
        let data: Data
        if wallpaper.isBundled {
            guard url.isFileURL else { throw EagleWallpaperError.invalidPackage }
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            let (downloaded, response) = try await requestData(request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw EagleWallpaperError.invalidResponse
            }
            data = downloaded
        }
        guard data.count == wallpaper.byteCount,
              data.count <= EagleTendiesPackage.maximumCompressedSize,
              Data(SHA256.hash(data: data)).map({ String(format: "%02x", $0) }).joined() == wallpaper.sha256.lowercased() else {
            throw EagleWallpaperError.packageIntegrity
        }
        return data
    }
}
