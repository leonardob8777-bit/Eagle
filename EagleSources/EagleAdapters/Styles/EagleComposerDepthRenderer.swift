import CoreGraphics
import CoreImage
import CoreVideo
import UIKit
import Vision

nonisolated enum EagleComposerDepthSubjectKind {
    case person
    case foreground
}

nonisolated struct EagleComposerDepthResult {
    let background: UIImage
    let subject: UIImage
    let composite: UIImage
    let kind: EagleComposerDepthSubjectKind
    let coverage: Double
}

nonisolated enum EagleComposerDepthRenderer {
    private static let ciContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: false
    ])

    static func create(
        maskSource: UIImage,
        styledImage: UIImage,
        intensity: EagleComposerIntensity
    ) -> EagleComposerDepthResult? {
        guard let maskCG = maskSource.composerNormalized.cgImage,
              let styledCG = styledImage.composerNormalized.cgImage else {
            return nil
        }

        let inputExtent = CGRect(
            x: 0,
            y: 0,
            width: styledCG.width,
            height: styledCG.height
        )
        guard let generated = generateMask(from: maskCG),
              let preparedMask = prepare(
                mask: generated.mask,
                for: inputExtent
              ) else {
            return nil
        }

        let statistics = maskStatistics(preparedMask, extent: inputExtent)
        guard statistics.coverage >= 0.025,
              statistics.coverage <= 0.72,
              statistics.unsafeEdgeRatio <= 0.48 else {
            return nil
        }

        let input = CIImage(cgImage: styledCG)
        let clear = CIImage(color: .clear).cropped(to: inputExtent)
        guard let subjectCI = blend(
            foreground: input,
            background: clear,
            mask: preparedMask
        ) else {
            return nil
        }

        let blurRadius: CGFloat
        switch intensity {
        case .soft: blurRadius = 5
        case .balanced: blurRadius = 9
        case .bold: blurRadius = 14
        }
        let backgroundCI = input
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            .cropped(to: inputExtent)

        let compositeCI = subjectCI.composited(over: backgroundCI).cropped(to: inputExtent)
        guard let background = image(from: backgroundCI, extent: inputExtent),
              let subject = image(from: subjectCI, extent: inputExtent),
              let composite = image(from: compositeCI, extent: inputExtent) else {
            return nil
        }

        return EagleComposerDepthResult(
            background: background,
            subject: subject,
            composite: composite,
            kind: generated.kind,
            coverage: statistics.coverage
        )
    }

    private static func generateMask(
        from image: CGImage
    ) -> (mask: CIImage, kind: EagleComposerDepthSubjectKind)? {
        if #available(iOS 17.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            do {
                try handler.perform([request])
                if let observation = request.results?.first,
                   !observation.allInstances.isEmpty {
                    let buffer = try observation.generateScaledMaskForImage(
                        forInstances: observation.allInstances,
                        from: handler
                    )
                    return (CIImage(cvPixelBuffer: buffer), .foreground)
                }
            } catch {
                // Person segmentation below remains available as a safe fallback.
            }
        }

        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
            guard let buffer = request.results?.first?.pixelBuffer else { return nil }
            return (CIImage(cvPixelBuffer: buffer), .person)
        } catch {
            return nil
        }
    }

    private static func prepare(mask: CIImage, for extent: CGRect) -> CIImage? {
        guard mask.extent.width > 0, mask.extent.height > 0 else { return nil }
        let scale = CGAffineTransform(
            scaleX: extent.width / mask.extent.width,
            y: extent.height / mask.extent.height
        )
        return mask
            .transformed(by: scale)
            .cropped(to: extent)
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 1.25])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.1])
            .cropped(to: extent)
    }

    private static func blend(
        foreground: CIImage,
        background: CIImage,
        mask: CIImage
    ) -> CIImage? {
        guard let filter = CIFilter(name: "CIBlendWithMask") else { return nil }
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(background, forKey: kCIInputBackgroundImageKey)
        filter.setValue(mask, forKey: kCIInputMaskImageKey)
        return filter.outputImage
    }

    private static func image(from image: CIImage, extent: CGRect) -> UIImage? {
        guard let cgImage = ciContext.createCGImage(image, from: extent) else { return nil }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    private static func maskStatistics(
        _ mask: CIImage,
        extent: CGRect
    ) -> (coverage: Double, unsafeEdgeRatio: Double) {
        let width = 96
        let height = 96
        var bytes = [UInt8](repeating: 0, count: width * height)
        let sampleExtent = CGRect(x: 0, y: 0, width: width, height: height)
        let sampled = mask
            .transformed(by: CGAffineTransform(
                scaleX: CGFloat(width) / extent.width,
                y: CGFloat(height) / extent.height
            ))
            .cropped(to: sampleExtent)
        ciContext.render(
            sampled,
            toBitmap: &bytes,
            rowBytes: width,
            bounds: sampleExtent,
            format: .L8,
            colorSpace: CGColorSpaceCreateDeviceGray()
        )

        var foreground = 0
        var unsafeEdge = 0
        let edgeWidth = 3
        for y in 0..<height {
            for x in 0..<width {
                guard bytes[y * width + x] > 48 else { continue }
                foreground += 1
                if x < edgeWidth || x >= width - edgeWidth || y >= height - edgeWidth {
                    unsafeEdge += 1
                }
            }
        }
        guard foreground > 0 else { return (0, 1) }
        return (
            Double(foreground) / Double(width * height),
            Double(unsafeEdge) / Double(foreground)
        )
    }
}
