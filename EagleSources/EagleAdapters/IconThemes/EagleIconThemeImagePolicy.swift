import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A theme icon is copied only after its encoded size and decoded dimensions
/// are known. Large source photos belong to the separate single-icon flow.
nonisolated enum EagleIconThemeImagePolicy {
    private static let maximumBytes = 16 * 1024 * 1024
    private static let maximumDimension = 4096
    private static let maximumPixels = 16 * 1024 * 1024

    static func validatedPNGData(at url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ]), values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maximumBytes,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var data = Data()
        data.reserveCapacity(size)
        do {
            while true {
                let chunk = try handle.read(upToCount: min(64 * 1024, maximumBytes - data.count + 1))
                guard let chunk, !chunk.isEmpty else { break }
                data.append(chunk)
                guard data.count <= maximumBytes else { return nil }
            }
        } catch { return nil }
        guard data.count == size,
              let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ), let type = CGImageSourceGetType(source),
              type as String == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maximumDimension, height <= maximumDimension,
              width <= maximumPixels / height else { return nil }
        return data
    }
}

/// Normalize a user-selected icon before retaining it in the app picker or
/// writing it into My Icons. ImageIO reduces the source to the pixels needed
/// by an app icon without first decoding a full-resolution UIImage.
nonisolated enum EagleSingleIconArtwork {
    static let maximumInputBytes = 64 * 1024 * 1024
    static let maximumOutputBytes = 8 * 1024 * 1024
    static let maximumSourcePixels: Int64 = 100_000_000
    static let maximumDimension = 1024

    static func preparedPNG(at url: URL) -> Data? {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [
                  .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
              ]), values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maximumInputBytes,
              let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        return normalizedPNG(from: source)
    }

    static func normalizedPNG(data: Data) -> Data? {
        guard !data.isEmpty, data.count <= maximumInputBytes,
              let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        return normalizedPNG(from: source)
    }

    private static func normalizedPNG(from source: CGImageSource) -> Data? {
        guard CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              UTType(type as String)?.conforms(to: .image) == true,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              Int64(width) <= maximumSourcePixels / Int64(height) else { return nil }
        // A 16-bit RGBA PNG can exceed 8 MiB even at 1024 square pixels.
        // Retry smaller thumbnails instead of rejecting a valid icon.
        for dimension in [maximumDimension, 768, 512] {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: dimension
            ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                  max(image.width, image.height) <= dimension else { continue }
            let output = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(
                output, UTType.png.identifier as CFString, 1, nil
            ) else { return nil }
            CGImageDestinationAddImage(writer, image, nil)
            guard CGImageDestinationFinalize(writer) else { continue }
            if output.length > 0 && output.length <= maximumOutputBytes {
                return output as Data
            }
        }
        return nil
    }
}
