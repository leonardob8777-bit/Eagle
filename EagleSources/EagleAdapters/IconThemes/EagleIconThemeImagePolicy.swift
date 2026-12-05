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
