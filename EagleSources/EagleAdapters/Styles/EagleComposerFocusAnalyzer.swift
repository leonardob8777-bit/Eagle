import CoreGraphics
import Foundation
import UIKit
import Vision

nonisolated struct EagleComposerFocusProfile {
    let focusPoint: CGPoint
    let importantRegion: CGRect
    let faceRegions: [CGRect]
    let attentionConfidence: Float
    let qualityScore: Double

    var faceCount: Int { faceRegions.count }

    var outputFocusPoint: CGPoint {
        CGPoint(x: focusPoint.x, y: faceCount > 0 ? 0.58 : 0.54)
    }

}

nonisolated enum EagleComposerFocusAnalyzer {
    static func analyze(_ sourceImage: UIImage) -> EagleComposerFocusProfile {
        let image = sourceImage.composerNormalized
        guard let cgImage = image.cgImage else {
            return fallbackProfile(for: image)
        }

        let attentionRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let faceRequest = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try? handler.perform([attentionRequest, faceRequest])

        let attentionObservation = attentionRequest.results?.first
        let attentionRegion = attentionObservation?
            .salientObjects?
            .max(by: { $0.confidence < $1.confidence })
            .map { topLeftRect($0.boundingBox) }

        let faces = (faceRequest.results ?? [])
            .filter { $0.confidence >= 0.35 }
            .map { topLeftRect($0.boundingBox) }

        let faceRegion = faces.reduce(nil as CGRect?) { partial, face in
            partial?.union(face) ?? face
        }
        let important = clipped(faceRegion ?? attentionRegion ?? CGRect(x: 0.25, y: 0.22, width: 0.5, height: 0.56))

        let attentionCenter = center(of: attentionRegion ?? important)
        let focus: CGPoint
        if let faceRegion {
            let faceCenter = center(of: faceRegion)
            focus = CGPoint(
                x: faceCenter.x * 0.76 + attentionCenter.x * 0.24,
                y: faceCenter.y * 0.76 + attentionCenter.y * 0.24
            )
        } else {
            focus = attentionCenter
        }

        return EagleComposerFocusProfile(
            focusPoint: clipped(focus),
            importantRegion: important,
            faceRegions: faces,
            attentionConfidence: attentionObservation?.confidence ?? 0,
            qualityScore: visualQuality(of: cgImage)
        )
    }

    static func videoFrameScore(_ image: UIImage) -> Double {
        let profile = analyze(image)
        let faceBonus = min(Double(profile.faceCount) * 0.12, 0.30)
        let attentionBonus = Double(profile.attentionConfidence) * 0.12
        let edgePenalty = importantRegionEdgePenalty(profile.importantRegion)
        return profile.qualityScore + faceBonus + attentionBonus - edgePenalty
    }

    private static func fallbackProfile(for image: UIImage) -> EagleComposerFocusProfile {
        let score: Double
        if let cgImage = image.cgImage {
            score = visualQuality(of: cgImage)
        } else {
            score = 0.5
        }
        return EagleComposerFocusProfile(
            focusPoint: CGPoint(x: 0.5, y: 0.5),
            importantRegion: CGRect(x: 0.25, y: 0.22, width: 0.5, height: 0.56),
            faceRegions: [],
            attentionConfidence: 0,
            qualityScore: score
        )
    }

    private static func visualQuality(of image: CGImage) -> Double {
        let width = 64
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.5 }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var luminances = [Double](repeating: 0, count: width * height)
        var sum = 0.0
        for pixel in 0..<(width * height) {
            let offset = pixel * 4
            let value = (
                Double(pixels[offset]) * 0.2126 +
                Double(pixels[offset + 1]) * 0.7152 +
                Double(pixels[offset + 2]) * 0.0722
            ) / 255
            luminances[pixel] = value
            sum += value
        }

        let mean = sum / Double(luminances.count)
        let variance = luminances.reduce(0) { $0 + pow($1 - mean, 2) } / Double(luminances.count)
        var edgeEnergy = 0.0
        var edgeSamples = 0
        for y in 1..<height {
            for x in 1..<width {
                let index = y * width + x
                edgeEnergy += abs(luminances[index] - luminances[index - 1])
                edgeEnergy += abs(luminances[index] - luminances[index - width])
                edgeSamples += 2
            }
        }
        let sharpness = edgeSamples > 0 ? edgeEnergy / Double(edgeSamples) : 0
        let exposure = max(0, 1 - abs(mean - 0.52) * 1.55)
        let contrast = min(1, sqrt(variance) * 4.2)
        let detail = min(1, sharpness * 7.5)
        return exposure * 0.34 + contrast * 0.28 + detail * 0.38
    }

    private static func importantRegionEdgePenalty(_ rect: CGRect) -> Double {
        let left = max(0, 0.035 - rect.minX)
        let right = max(0, rect.maxX - 0.965)
        let top = max(0, 0.035 - rect.minY)
        let bottom = max(0, rect.maxY - 0.965)
        return Double(left + right + top + bottom) * 1.8
    }

    private static func topLeftRect(_ visionRect: CGRect) -> CGRect {
        clipped(CGRect(
            x: visionRect.minX,
            y: 1 - visionRect.maxY,
            width: visionRect.width,
            height: visionRect.height
        ))
    }

    private static func center(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private static func clipped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(0.98, max(0.02, point.x)),
            y: min(0.98, max(0.02, point.y))
        )
    }

    private static func clipped(_ rect: CGRect) -> CGRect {
        let x = min(1, max(0, rect.minX))
        let y = min(1, max(0, rect.minY))
        return CGRect(
            x: x,
            y: y,
            width: min(1 - x, max(0, rect.width)),
            height: min(1 - y, max(0, rect.height))
        )
    }
}

extension UIImage {
    nonisolated var composerNormalized: UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
