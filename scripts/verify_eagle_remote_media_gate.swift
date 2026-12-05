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
        print("PASS: real Dock art loads; malformed, oversized, wide and symlink previews fail closed")
    }
}
