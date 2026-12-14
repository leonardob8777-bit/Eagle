import Foundation
import ImageIO

#if canImport(UIKit)
import UIKit
#endif

/// A file-browser preview only. Keep the original bytes for export or editing.
nonisolated enum EagleFileImagePreviewDecoder {
    static let maximumInputBytes = 8 * 1024 * 1024
    static let maximumSourcePixels: Int64 = 64 * 1024 * 1024
    static let maximumPreviewDimension = 2_048

    static func admissibleDimensions(width: Int64, height: Int64) -> Bool {
        width > 0 && height > 0 &&
            width <= maximumSourcePixels / height
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard !data.isEmpty, data.count <= maximumInputBytes else { return nil }
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.int64Value,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.int64Value,
              admissibleDimensions(width: width, height: height) else { return nil }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPreviewDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              image.width > 0, image.height > 0,
              image.width <= maximumPreviewDimension,
              image.height <= maximumPreviewDimension else { return nil }
        return image
    }

    #if canImport(UIKit)
    static func decode(_ data: Data) -> UIImage? {
        guard let image = thumbnail(data) else { return nil }
        return UIImage(cgImage: image)
    }
    #endif
}
