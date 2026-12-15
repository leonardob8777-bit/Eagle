import Foundation
import CoreGraphics
import ImageIO

@main
enum RemoteMediaGateChecks {
    @MainActor
    static func main() async throws {
        let artwork = URL(fileURLWithPath: CommandLine.arguments[1])
        let realData = try Data(contentsOf: artwork)
        precondition(EagleRemoteMediaValidation.localFileIsWithinLimit(artwork))
        precondition(EagleRemoteMediaValidation.imageDataIsWithinLimit(realData))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-remote-media-gate-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        // This PNG has an ImageIO frame count of one, but its patched 50k x 50k
        // header has no usable pixel metadata. The old count-only gate accepted it.
        let malformed = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAw1AAAMNQCAIAAADEzaqdAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
        )!
        let imageSource = CGImageSourceCreateWithData(malformed as CFData, nil)!
        precondition(CGImageSourceGetCount(imageSource) == 1)
        precondition(!EagleRemoteMediaValidation.imageDataIsWithinLimit(malformed))
        let malformedURL = root.appendingPathComponent("malformed.png")
        try malformed.write(to: malformedURL)

        // Valid, very wide PNG: compressed bytes are small, but decoding a
        // gallery preview at this dimension would exceed the preview policy.
        let context = CGContext(
            data: nil, width: EagleRemoteMediaValidation.maximumDimension + 1,
            height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: 1))
        let wideData = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            wideData, "public.png" as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        precondition(!EagleRemoteMediaValidation.imageDataIsWithinLimit(wideData as Data))

        let oversized = root.appendingPathComponent("oversized.png")
        FileManager.default.createFile(atPath: oversized.path, contents: nil)
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(EagleRemoteMediaValidation.maximumBytes + 1))
        try handle.close()
        precondition(!EagleRemoteMediaValidation.localFileIsWithinLimit(oversized))

        let link = root.appendingPathComponent("artwork-link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: artwork)
        precondition(!EagleRemoteMediaValidation.localFileIsWithinLimit(link))

        let loader = EagleRemoteMediaLoader()
        await loader.load(artwork)
        guard case .loaded(let loaded, _, _) = loader.state, loaded == realData else {
            preconditionFailure("Real bundled Dock artwork stopped loading")
        }
        await loader.load(malformedURL)
        guard case .failed = loader.state else {
            preconditionFailure("Malformed image was reported as ready")
        }
        await loader.load(oversized)
        guard case .failed = loader.state else {
            preconditionFailure("Oversized local file was accepted")
        }
        await loader.load(link)
        guard case .failed = loader.state else {
            preconditionFailure("Local symlink was accepted")
        }

        // A 20 MP image is intentionally much larger than a grid cell. Its
        // compressed bytes fit the thumbnail input cap, and ImageIO must
        // return a bitmap no wider than the grid's 512 px decode limit.
        let largeContext = CGContext(
            data: nil, width: 5_000, height: 4_000, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        largeContext.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        largeContext.fill(CGRect(x: 0, y: 0, width: 5_000, height: 4_000))
        let largePNG = NSMutableData()
        let largeDestination = CGImageDestinationCreateWithData(
            largePNG, "public.png" as CFString, 1, nil
        )!
        CGImageDestinationAddImage(largeDestination, largeContext.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(largeDestination))
        let largeData = largePNG as Data
        precondition(largeData.count < EagleRemoteMediaValidation.maximumThumbnailBytes)
        let largeURL = root.appendingPathComponent("large.png")
        try largeData.write(to: largeURL)
        await loader.load(largeURL, profile: .thumbnail)
        guard case .loadedThumbnail(let thumbnail, _) = loader.state,
              thumbnail.width <= 512, thumbnail.height <= 512 else {
            preconditionFailure("20 MP grid image was decoded at original size or rejected")
        }
        await loader.load(largeURL, profile: .full)
        guard case .loaded(let fullData, _, _) = loader.state, fullData == largeData else {
            preconditionFailure("Full preview changed after thumbnail cache population")
        }
        await loader.load(largeURL, profile: .thumbnail)
        guard case .loadedThumbnail(let cachedThumbnail, _) = loader.state,
              cachedThumbnail.width <= 512, cachedThumbnail.height <= 512 else {
            preconditionFailure("Full-to-thumbnail profile switch bypassed downsampling")
        }

        // The full preview may cache a valid source larger than the grid's
        // 4 MiB input cap. A later thumbnail must reject that cache hit before
        // attempting any decode at the original resolution.
        var paddedData = largeData
        paddedData.append(Data(repeating: 0, count:
            EagleRemoteMediaValidation.maximumThumbnailBytes + 1 - largeData.count))
        precondition(EagleRemoteMediaValidation.imageDataIsWithinLimit(paddedData))
        let paddedURL = root.appendingPathComponent("full-only.png")
        try paddedData.write(to: paddedURL)
        await loader.load(paddedURL, profile: .full)
        guard case .loaded = loader.state else {
            preconditionFailure("Valid full preview was rejected")
        }
        await loader.load(paddedURL, profile: .thumbnail)
        guard case .failed = loader.state else {
            preconditionFailure("Oversized full cache entry bypassed thumbnail input cap")
        }

        print("PASS: remote media gate and 20 MP thumbnail downsample; full cache cannot bypass 4 MiB grid cap")
    }
}
