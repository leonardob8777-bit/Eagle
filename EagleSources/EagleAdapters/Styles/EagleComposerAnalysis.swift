import CoreGraphics
import Foundation
import UIKit

nonisolated struct EagleComposerAnalysis {
    let sourceImage: UIImage
    let sourceKind: EagleComposerSourceKind
    let tones: [CompleteStyleTone]
    let matchedPack: CompleteStylePack
    let smartFocus: EagleComposerFocusProfile

    @MainActor
    static func analyze(
        _ image: UIImage,
        sourceKind: EagleComposerSourceKind
    ) throws -> EagleComposerAnalysis {
        let normalized = image.composerNormalized
        guard let cgImage = normalized.cgImage,
              let palette = EagleComposerPaletteExtractor.palette(for: cgImage) else {
            throw EagleComposerError.paletteFailed
        }
        return EagleComposerAnalysis(
            sourceImage: normalized,
            sourceKind: sourceKind,
            tones: palette.tones,
            matchedPack: palette.matchedPack,
            smartFocus: EagleComposerFocusAnalyzer.analyze(normalized)
        )
    }

    static func restore(from match: EagleSavedComposition) -> EagleComposerAnalysis? {
        guard let image = UIImage(data: match.thumbnail),
              let pack = CompleteStylePack.all.first(where: { $0.id == match.matchedPackID }),
              match.tones.count >= 3 else { return nil }
        return EagleComposerAnalysis(
            sourceImage: image,
            sourceKind: match.sourceKind,
            tones: Array(match.tones.prefix(3)).map(\.tone),
            matchedPack: pack,
            smartFocus: EagleComposerFocusAnalyzer.analyze(image)
        )
    }

    func savedComposition(intensity: EagleComposerIntensity) throws -> EagleSavedComposition {
        guard let thumbnail = sourceImage.composerThumbnailData else {
            throw EagleComposerError.paletteFailed
        }
        return EagleSavedComposition(
            id: UUID(),
            createdAt: Date(),
            name: EagleLocalization.text(
                en: "Composer · \(EagleLocalization.localized(matchedPack.name))",
                es: "Composer · \(EagleLocalization.localized(matchedPack.name))"
            ),
            sourceKind: sourceKind,
            matchedPackID: matchedPack.id,
            intensityRawValue: intensity.rawValue,
            tones: tones.map(EagleComposerStoredTone.init),
            thumbnail: thumbnail
        )
    }
}

private extension UIImage {
    nonisolated var composerThumbnailData: Data? {
        let maximum: CGFloat = 1600
        let scale = min(1, maximum / max(size.width, size.height))
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }.jpegData(compressionQuality: 0.88)
    }
}
