import CryptoKit
import Foundation
import UIKit

@MainActor
struct EagleWallpaperShareService {
    let requestData: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let outputDirectory: () -> URL

    static let live = EagleWallpaperShareService(
        requestData: { try await URLSession.shared.data(for: $0) },
        outputDirectory: {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Eagle Wallpapers", isDirectory: true)
        }
    )

    func prepare(_ wallpaper: EagleWallpaper) async throws -> URL {
        // The still image when there is one: the preview itself may be an animated GIF.
        guard let url = wallpaper.stillPreviewURL ?? wallpaper.previewURL else {
            throw URLError(.badURL)
        }
        if wallpaper.isBundled {
            guard url.isFileURL else { throw URLError(.badURL) }
        } else {
            guard url.scheme == "https",
                  url.host == "raw.githubusercontent.com",
                  url.path.hasPrefix("/leonardob8777-bit/Eagle-Gallery/main/previews/wallpapers/") else {
                throw URLError(.badURL)
            }
        }
        let backgroundData = try await downloadPNG(from: url)
        guard let background = UIImage(data: backgroundData) else {
            throw EagleWallpaperError.invalidResponse
        }
        var imageData = backgroundData
        if let foregroundURL = wallpaper.foregroundPreviewURL {
            guard let expectedSize = wallpaper.foregroundByteCount,
                  let expectedSHA = wallpaper.foregroundSha256 else {
                throw EagleWallpaperError.invalidResponse
            }
            let foregroundData = try await downloadPNG(from: foregroundURL)
            guard foregroundData.count == expectedSize,
                  Data(SHA256.hash(data: foregroundData)).map({ String(format: "%02x", $0) }).joined() == expectedSHA.lowercased(),
                  let foreground = UIImage(data: foregroundData),
                  foreground.size == background.size else {
                throw EagleWallpaperError.invalidResponse
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let combined = UIGraphicsImageRenderer(size: background.size, format: format).image { _ in
                background.draw(in: CGRect(origin: .zero, size: background.size))
                foreground.draw(in: CGRect(origin: .zero, size: background.size))
            }
            guard let combinedPNG = combined.pngData() else {
                throw EagleWallpaperError.invalidResponse
            }
            imageData = combinedPNG
        }
        let directory = outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(wallpaper.id + ".png")
        try imageData.write(to: destination, options: .atomic)
        return destination
    }

    private func downloadPNG(from url: URL) async throws -> Data {
        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (downloaded, response) = try await requestData(request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw EagleWallpaperError.invalidResponse
            }
            data = downloaded
        }
        guard data.count <= 20 * 1024 * 1024,
              data.starts(with: [0x89, 0x50, 0x4E, 0x47]),
              UIImage(data: data) != nil else {
            throw EagleWallpaperError.invalidResponse
        }
        return data
    }
}
