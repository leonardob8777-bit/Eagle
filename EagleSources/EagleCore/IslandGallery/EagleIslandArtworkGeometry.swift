import CoreGraphics
import Foundation

/// Presentation geometry shared by Gallery artwork and Aura's decorative outline.
/// These sizes do not resize Apple's aperture or its live content.
nonisolated enum EagleIslandArtworkGeometry {
    static let artworkScale: CGFloat = 1.40
    static let auraPreviewStrokeWidth: CGFloat = 8
    static let auraPreviewHaloWidth: CGFloat = 16
    static let auraPreviewBlurRadius: CGFloat = 12

    static func stageSize(availableWidth: CGFloat) -> CGSize {
        let width = availableWidth.isFinite ? availableWidth : 0
        return CGSize(width: min(max(width - 145, 126), 210), height: 68)
    }

    static func auraArtworkStageSize(availableWidth: CGFloat) -> CGSize {
        // Use Gallery's full-size stage, rather than shrinking Aura a second
        // time after its card padding. Leave room for the outer light on
        // narrower displays and keep the same artwork proportions.
        let reference = stageSize(availableWidth: 355)
        let referenceScale = max(reference.width / 1200, reference.height / 500) * artworkScale
        let referenceCapsuleWidth = 920 * referenceScale
        let width = availableWidth.isFinite ? availableWidth : 320
        let capsuleWidth = min(referenceCapsuleWidth, max(126, width - 32))
        let fit = capsuleWidth / referenceCapsuleWidth
        return CGSize(width: reference.width * fit, height: reference.height * fit)
    }

    static func auraCapsuleSize(availableWidth: CGFloat) -> CGSize {
        let stage = auraArtworkStageSize(availableWidth: availableWidth)
        // Starlight's main capsule occupies 920 x 286 pixels in its 1200 x 500
        // transparent artwork. Match that contour, rather than the empty canvas.
        // Gallery fills its stage, then scales the artwork without clipping it.
        let scale = max(stage.width / 1200, stage.height / 500) * artworkScale
        return CGSize(width: 920 * scale, height: 286 * scale)
    }
}
