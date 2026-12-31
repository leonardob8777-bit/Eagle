import Foundation
import CoreGraphics
import ImageIO

/// Metadata for an already available digit image. This helper performs no file
/// access and never retains or exports image data. It does not identify the
/// native button background or establish that a cache image is currently shown.
nonisolated enum EaglePasscodeImageDiagnostics {
    static let maximumInputBytes = 8 * 1024 * 1024
    static let maximumDimension = 512
    static let maximumBitmapBytes = maximumDimension * maximumDimension * 4

    struct Bounds: Equatable {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    struct Metadata: Equatable {
        let width: Int
        let height: Int
        let hasAlpha: Bool
        let occupiedPixels: Int
        let opaquePixels: Int
        /// Coordinates refer to the decoded bitmap's rows, not a native view.
        let occupiedBounds: Bounds?
        /// The pixel at (width / 2, height / 2), including even-sized images.
        let centerAlpha: UInt8
        let edgePixels: Int
        let edgeAlphaMinimum: UInt8
        let edgeAlphaMaximum: UInt8
        let edgeAlphaMean: Int

        var logFields: String {
            let bounds = occupiedBounds.map {
                "\($0.x),\($0.y),\($0.width),\($0.height)"
            } ?? "none"
            return "available=1 width=\(width) height=\(height) hasAlpha=\(hasAlpha ? 1 : 0) " +
                "alphaNonzero=\(occupiedPixels) alphaOpaque=\(opaquePixels) pixels=\(width * height) " +
                "alphaBounds=\(bounds) centerAlpha=\(centerAlpha) edgePixels=\(edgePixels) " +
                "edgeAlphaMin=\(edgeAlphaMinimum) edgeAlphaMax=\(edgeAlphaMaximum) edgeAlphaMean=\(edgeAlphaMean)"
        }
    }

    static func analyze(_ data: Data) -> Metadata? {
        guard !data.isEmpty, data.count <= maximumInputBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [
                kCGImageSourceShouldCache: false
              ] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = boundedDimension(properties[kCGImagePropertyPixelWidth]),
              let height = boundedDimension(properties[kCGImagePropertyPixelHeight]),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: false
              ] as CFDictionary),
              image.width == width, image.height == height else { return nil }

        let rowBytes = width * 4
        let bitmapBytes = rowBytes * height
        guard bitmapBytes <= maximumBitmapBytes else { return nil }
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            hasAlpha = true
        default:
            hasAlpha = false
        }
        var pixels = [UInt8](repeating: 0, count: bitmapBytes)
        return pixels.withUnsafeMutableBytes { storage -> Metadata? in
            guard let context = CGContext(
                data: storage.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: rowBytes,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                    CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.setBlendMode(.copy)
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = storage.bindMemory(to: UInt8.self)
            var occupied = 0
            var opaque = 0
            var minimumX = width
            var minimumY = height
            var maximumX = -1
            var maximumY = -1
            var edgePixels = 0
            var edgeSum = 0
            var edgeMinimum: UInt8 = 255
            var edgeMaximum: UInt8 = 0
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = bytes[y * rowBytes + x * 4 + 3]
                    if alpha > 0 {
                        occupied += 1
                        minimumX = min(minimumX, x)
                        minimumY = min(minimumY, y)
                        maximumX = max(maximumX, x)
                        maximumY = max(maximumY, y)
                    }
                    if alpha == 255 { opaque += 1 }
                    if x == 0 || x == width - 1 || y == 0 || y == height - 1 {
                        edgePixels += 1
                        edgeSum += Int(alpha)
                        edgeMinimum = min(edgeMinimum, alpha)
                        edgeMaximum = max(edgeMaximum, alpha)
                    }
                }
            }
            let bounds: Bounds? = occupied == 0 ? nil : Bounds(
                x: minimumX, y: minimumY,
                width: maximumX - minimumX + 1, height: maximumY - minimumY + 1
            )
            return Metadata(
                width: width, height: height, hasAlpha: hasAlpha,
                occupiedPixels: occupied, opaquePixels: opaque,
                occupiedBounds: bounds,
                centerAlpha: bytes[(height / 2) * rowBytes + (width / 2) * 4 + 3],
                edgePixels: edgePixels, edgeAlphaMinimum: edgeMinimum,
                edgeAlphaMaximum: edgeMaximum, edgeAlphaMean: edgeSum / edgePixels
            )
        }
    }

    /// `original` is the stored backup. A legacy backup may predate the current
    /// style; this label does not claim that its pixels are the factory image.
    static func verifiedApplyLines(original: Data, currentBefore: Data, selected: Data) -> [String] {
        [("original", original), ("currentBefore", currentBefore), ("selected", selected)].map { kind, data in
            let fields = analyze(data)?.logFields ?? "available=0"
            return "(eagle.passcode.image-diagnostic) kind=\(kind) \(fields)"
        }
    }

    private static func boundedDimension(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        let dimension = number.doubleValue
        guard dimension.isFinite, dimension >= 1, dimension <= Double(maximumDimension),
              dimension.rounded(.towardZero) == dimension else { return nil }
        return Int(dimension)
    }
}
