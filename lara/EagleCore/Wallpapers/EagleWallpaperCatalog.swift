import Foundation

nonisolated enum EagleWallpaperCatalog {
    private struct Manifest: Decodable {
        let schemaVersion: Int
        let wallpapers: [EagleWallpaper]
    }

    static func decodeBundled(_ data: Data) throws -> [EagleWallpaper] {
        guard data.count <= 1024 * 1024 else { throw EagleWallpaperError.invalidPackage }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.schemaVersion == 1, manifest.wallpapers.count <= 64,
              Set(manifest.wallpapers.map(\.id)).count == manifest.wallpapers.count,
              manifest.wallpapers.allSatisfy({ item in
                  item.isBundled && !item.id.isEmpty &&
                  item.id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) }) &&
                  item.byteCount > 0 && item.byteCount <= EagleTendiesPackage.maximumCompressedSize &&
                  (16...27).contains(item.minimumIOSMajor) &&
                  item.sha256.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil &&
                  item.downloadURL?.isFileURL == true &&
                  item.previewURL?.isFileURL == true &&
                  item.stillPreviewURL?.isFileURL == true &&
                  item.motionPreviewURL?.isFileURL == true
              }) else { throw EagleWallpaperError.invalidPackage }
        return manifest.wallpapers
    }

    static func decodeRemote(_ data: Data) throws -> [EagleWallpaper] {
        guard data.count <= 1024 * 1024 else { throw EagleWallpaperError.invalidResponse }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.schemaVersion == 1,
              manifest.wallpapers.count <= 1000,
              Set(manifest.wallpapers.map(\.id)).count == manifest.wallpapers.count,
              manifest.wallpapers.allSatisfy({ item in
                  !item.id.isEmpty &&
                  item.id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) }) &&
                  item.byteCount > 0 && item.byteCount <= EagleTendiesPackage.maximumCompressedSize &&
                  (16...27).contains(item.minimumIOSMajor) &&
                  item.sha256.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil &&
                  !item.isBundled && item.downloadURL?.scheme == "https" && item.previewURL?.scheme == "https" &&
                  (item.stillPreview == nil || isGalleryPreview(item.stillPreviewURL)) &&
                  (item.motionPreview == nil || isGalleryPreview(item.motionPreviewURL)) &&
                  ((item.foregroundPreview == nil && item.foregroundSha256 == nil && item.foregroundByteCount == nil) ||
                   (item.foregroundPreviewURL?.scheme == "https" &&
                    item.foregroundPreviewURL?.host == "raw.githubusercontent.com" &&
                    item.foregroundPreviewURL?.path.hasPrefix("/leonardob8777-bit/Eagle-Gallery/main/previews/wallpapers/foreground/") == true &&
                    item.foregroundByteCount.map { $0 > 0 && $0 <= 20 * 1024 * 1024 } == true &&
                    item.foregroundSha256?.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil))
              }) else { throw EagleWallpaperError.invalidResponse }
        return manifest.wallpapers
    }

    /// Still and motion previews may only come from Eagle-Gallery's wallpaper previews.
    private static func isGalleryPreview(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "https" && url.host == "raw.githubusercontent.com" &&
            url.path.hasPrefix("/leonardob8777-bit/Eagle-Gallery/main/previews/wallpapers/")
    }
}
