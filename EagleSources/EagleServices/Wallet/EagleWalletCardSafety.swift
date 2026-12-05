import CoreGraphics
import Foundation
import ImageIO

/// Decode only the dimensions needed for a Wallet card. A small compressed
/// file can otherwise expand into a very large bitmap before PNG encoding.
enum EagleWalletCardArtworkDecoder {
    static let maximumDimension = 2048
    static let maximumSourcePixels: Int64 = 100_000_000

    static func decode(
        _ data: Data,
        maximumDimension: Int = maximumDimension,
        maximumSourcePixels: Int64 = maximumSourcePixels
    ) -> CGImage? {
        guard !data.isEmpty, data.count <= EagleWalletCardImportReader.maximumSize,
              maximumDimension > 0, maximumSourcePixels > 0,
              let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              Int64(width) <= maximumSourcePixels / Int64(height) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              max(image.width, image.height) <= maximumDimension else { return nil }
        return image
    }

    static func acceptsEncodedArtwork(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= EagleWalletCardImportReader.maximumSize
    }
}

/// Read a copied document-picker file without allowing an oversized import to
/// allocate an unbounded Data value before CardView can validate the image.
enum EagleWalletCardImportReader {
    enum Result {
        case loaded(Data)
        case tooLarge
        case unreadable
    }

    static let maximumSize = 16 * 1024 * 1024

    static func read(_ url: URL, maximumSize: Int = maximumSize) -> Result {
        guard maximumSize > 0 else { return .unreadable }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unreadable }
        defer { try? handle.close() }

        var data = Data()
        do {
            while true {
                let remaining = maximumSize - data.count
                let chunk = try handle.read(upToCount: min(64 * 1024, remaining + 1))
                guard let chunk, !chunk.isEmpty else { break }
                data.append(chunk)
                if data.count > maximumSize { return .tooLarge }
            }
        } catch {
            return .unreadable
        }
        return data.isEmpty ? .unreadable : .loaded(data)
    }
}

/// Map only the card bundle's extension. Changing every "pkpass" component in
/// an ancestor can select an unrelated folder for cache deletion.
enum EagleWalletCardCachePath {
    static func path(for cardDirectory: String) -> String {
        let url = URL(fileURLWithPath: cardDirectory, isDirectory: true)
        if url.pathExtension.lowercased() == "pkpass" {
            return url.deletingPathExtension().appendingPathExtension("cache").path
        }
        return cardDirectory + ".cache"
    }
}
