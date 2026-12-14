import CoreGraphics
import Foundation
import ImageIO

@main struct Checks {
    static func main() throws {
        precondition(EagleFileImagePreviewDecoder.admissibleDimensions(width: 8_064, height: 6_048))
        precondition(!EagleFileImagePreviewDecoder.admissibleDimensions(width: 10_000, height: 10_000))
        precondition(!EagleFileImagePreviewDecoder.admissibleDimensions(width: 0, height: 2_000))
        precondition(EagleFileImagePreviewDecoder.thumbnail(Data([0, 1, 2, 3])) == nil)
        precondition(EagleFileImagePreviewDecoder.thumbnail(
            Data(count: EagleFileImagePreviewDecoder.maximumInputBytes + 1)
        ) == nil)

        let width = 3_200
        let height = 1_800
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { preconditionFailure("Could not create source image") }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let sourceImage = context.makeImage() else { preconditionFailure("Could not encode source") }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            preconditionFailure("Could not create PNG writer")
        }
        CGImageDestinationAddImage(writer, sourceImage, nil)
        precondition(CGImageDestinationFinalize(writer))
        guard let preview = EagleFileImagePreviewDecoder.thumbnail(output as Data) else {
            preconditionFailure("A valid PNG could not be previewed")
        }
        precondition(preview.width <= EagleFileImagePreviewDecoder.maximumPreviewDimension)
        precondition(preview.height <= EagleFileImagePreviewDecoder.maximumPreviewDimension)
        precondition(preview.width < width && preview.height < height)
        print("PASS: real compressed PNG thumbnail is downsampled; invalid, oversized input and extreme dimensions are rejected")
    }
}
