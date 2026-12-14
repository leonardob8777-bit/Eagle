import CoreGraphics
import Foundation
import UIKit

nonisolated enum EagleComposerError: LocalizedError {
    case unsupportedSelection
    case photoTooLarge
    case videoTooLarge
    case videoFrameFailed
    case paletteFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedSelection:
            return EagleLocalization.text(en: "Eagle could not read that photo or video. Try another item.", es: "Eagle no pudo leer esa foto o video. Prueba con otro elemento.")
        case .photoTooLarge:
            return EagleLocalization.text(en: "Choose a photo of 512 MB or less.", es: "Elige una foto de 512 MB o menos.")
        case .videoTooLarge:
            return EagleLocalization.text(en: "Choose a video of 512 MB or less.", es: "Elige un video de 512 MB o menos.")
        case .videoFrameFailed:
            return EagleLocalization.text(en: "A frame could not be extracted from the video.", es: "No se pudo obtener un fotograma del video.")
        case .paletteFailed:
            return EagleLocalization.text(en: "The image does not contain enough color information.", es: "La imagen no contiene suficiente información de color.")
        }
    }
}

nonisolated struct EagleCompositionAssets {
    let wallpaper: UIImage
    let wallpaperBackground: UIImage
    let floatingSubject: UIImage?
    let centeredWallpaper: UIImage
    let card: UIImage
    let passcodeImages: [String: Data]
    let depthKind: EagleComposerDepthSubjectKind?
    let depthCoverage: Double

    var cardData: Data? { card.pngData() }

    var passcodePreviewImages: [String: UIImage] {
        passcodeImages.reduce(into: [:]) { result, item in
            result[item.key] = UIImage(data: item.value)
        }
    }
}

nonisolated enum EagleCompositionRenderer {
    static func render(
        analysis: EagleComposerAnalysis,
        intensity: EagleComposerIntensity,
        wallpaperSize: CGSize
    ) throws -> EagleCompositionAssets {
        let focusedBase = renderWallpaperBase(analysis: analysis, target: wallpaperSize, usesSmartFocus: true)
        let focusedWallpaper = styleWallpaper(
            focusedBase,
            analysis: analysis,
            intensity: intensity
        )
        let centeredBase = renderWallpaperBase(analysis: analysis, target: wallpaperSize, usesSmartFocus: false)
        let centeredWallpaper = styleWallpaper(
            centeredBase,
            analysis: analysis,
            intensity: intensity
        )
        let depth = EagleComposerDepthRenderer.create(
            maskSource: focusedBase,
            styledImage: focusedWallpaper,
            intensity: intensity
        )
        let card = renderCard(analysis: analysis, intensity: intensity)
        let digits = renderDigits(analysis: analysis, intensity: intensity)
        guard digits.count == 10 else { throw EagleComposerError.paletteFailed }
        return EagleCompositionAssets(
            wallpaper: depth?.composite ?? focusedWallpaper,
            wallpaperBackground: depth?.background ?? focusedWallpaper,
            floatingSubject: depth?.subject,
            centeredWallpaper: centeredWallpaper,
            card: card,
            passcodeImages: digits,
            depthKind: depth?.kind,
            depthCoverage: depth?.coverage ?? 0
        )
    }

    private static func renderWallpaperBase(
        analysis: EagleComposerAnalysis,
        target: CGSize,
        usesSmartFocus: Bool
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            drawAspectFill(
                analysis.sourceImage,
                in: CGRect(origin: .zero, size: target),
                focus: usesSmartFocus ? analysis.smartFocus.focusPoint : CGPoint(x: 0.5, y: 0.5),
                outputFocus: usesSmartFocus ? analysis.smartFocus.outputFocusPoint : CGPoint(x: 0.5, y: 0.5)
            )
        }
    }

    private static func styleWallpaper(
        _ base: UIImage,
        analysis: EagleComposerAnalysis,
        intensity: EagleComposerIntensity
    ) -> UIImage {
        let target = base.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            base.draw(in: CGRect(origin: .zero, size: target))
            let cg = context.cgContext

            cg.setFillColor(analysis.tones[0].uiColor.withAlphaComponent(intensity.overlayAlpha).cgColor)
            cg.fill(CGRect(origin: .zero, size: target))

            drawVerticalGradient(
                in: cg,
                rect: CGRect(origin: .zero, size: target),
                colors: [
                    UIColor.black.withAlphaComponent(0.48),
                    UIColor.clear,
                    analysis.tones[0].uiColor.withAlphaComponent(0.26 + intensity.overlayAlpha)
                ],
                locations: [0, 0.38, 1]
            )
            drawMotif(
                analysis.matchedPack.motif,
                in: CGRect(origin: .zero, size: target),
                color: analysis.tones[2].uiColor.withAlphaComponent(intensity.accentAlpha),
                context: cg
            )
        }
    }

    private static func renderCard(
        analysis: EagleComposerAnalysis,
        intensity: EagleComposerIntensity
    ) -> UIImage {
        let target = CGSize(width: 1016, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            let rect = CGRect(origin: .zero, size: target)
            drawAspectFill(
                analysis.sourceImage,
                in: rect,
                focus: analysis.smartFocus.focusPoint,
                outputFocus: CGPoint(x: 0.58, y: 0.52)
            )
            let cg = context.cgContext
            drawHorizontalGradient(
                in: cg,
                rect: rect,
                colors: [
                    analysis.tones[0].uiColor.withAlphaComponent(0.84),
                    analysis.tones[1].uiColor.withAlphaComponent(0.20 + intensity.overlayAlpha),
                    UIColor.clear
                ],
                locations: [0, 0.52, 1]
            )
            drawMotif(
                analysis.matchedPack.motif,
                in: rect,
                color: analysis.tones[2].uiColor.withAlphaComponent(intensity.accentAlpha + 0.08),
                context: cg
            )
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.18).cgColor)
            cg.setLineWidth(2)
            cg.stroke(rect.insetBy(dx: 24, dy: 24))
        }
    }

    private static func renderDigits(
        analysis: EagleComposerAnalysis,
        intensity: EagleComposerIntensity
    ) -> [String: Data] {
        let target = CGSize(width: 202, height: 202)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        var images: [String: Data] = [:]

        for value in 0...9 {
            let rendered = UIGraphicsImageRenderer(size: target, format: format).image { context in
                let circle = CGRect(x: 8, y: 8, width: 186, height: 186)
                let cg = context.cgContext
                cg.saveGState()
                cg.addEllipse(in: circle)
                cg.clip()
                drawAspectFill(
                    analysis.sourceImage,
                    in: circle,
                    focus: analysis.smartFocus.focusPoint,
                    outputFocus: CGPoint(x: 0.5, y: 0.5)
                )
                cg.setFillColor(analysis.tones[0].uiColor.withAlphaComponent(0.58 + intensity.overlayAlpha).cgColor)
                cg.fill(circle)
                drawVerticalGradient(
                    in: cg,
                    rect: circle,
                    colors: [
                        analysis.tones[2].uiColor.withAlphaComponent(intensity.accentAlpha),
                        UIColor.black.withAlphaComponent(0.44)
                    ],
                    locations: [0, 1]
                )
                cg.restoreGState()

                cg.setStrokeColor(analysis.tones[2].uiColor.withAlphaComponent(0.88).cgColor)
                cg.setLineWidth(intensity == .bold ? 6 : 4)
                cg.strokeEllipse(in: circle.insetBy(dx: 2, dy: 2))

                let text = String(value) as NSString
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 86, weight: intensity == .soft ? .medium : .semibold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph,
                    .shadow: {
                        let shadow = NSShadow()
                        shadow.shadowColor = UIColor.black.withAlphaComponent(0.48)
                        shadow.shadowBlurRadius = 7
                        shadow.shadowOffset = CGSize(width: 0, height: 2)
                        return shadow
                    }()
                ]
                let textRect = CGRect(x: 0, y: 49, width: target.width, height: 108)
                text.draw(in: textRect, withAttributes: attributes)
            }
            if let data = rendered.pngData() {
                images[String(value)] = data
            }
        }
        return images
    }

    private static func drawAspectFill(
        _ image: UIImage,
        in rect: CGRect,
        focus: CGPoint = CGPoint(x: 0.5, y: 0.5),
        outputFocus: CGPoint = CGPoint(x: 0.5, y: 0.5)
    ) {
        let source = image.size
        guard source.width > 0, source.height > 0 else { return }
        let scale = max(rect.width / source.width, rect.height / source.height)
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        let desiredX = rect.minX + rect.width * outputFocus.x - size.width * focus.x
        let desiredY = rect.minY + rect.height * outputFocus.y - size.height * focus.y
        let x = min(rect.minX, max(rect.maxX - size.width, desiredX))
        let y = min(rect.minY, max(rect.maxY - size.height, desiredY))
        image.draw(in: CGRect(
            x: x,
            y: y,
            width: size.width,
            height: size.height
        ))
    }

    private static func drawVerticalGradient(
        in context: CGContext,
        rect: CGRect,
        colors: [UIColor],
        locations: [CGFloat]
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map(\.cgColor) as CFArray,
            locations: locations
        ) else { return }
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.minY),
            end: CGPoint(x: rect.midX, y: rect.maxY),
            options: []
        )
    }

    private static func drawHorizontalGradient(
        in context: CGContext,
        rect: CGRect,
        colors: [UIColor],
        locations: [CGFloat]
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map(\.cgColor) as CFArray,
            locations: locations
        ) else { return }
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.midY),
            end: CGPoint(x: rect.maxX, y: rect.midY),
            options: []
        )
    }

    private static func drawMotif(
        _ motif: CompleteStyleMotif,
        in rect: CGRect,
        color: UIColor,
        context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineCap(.round)

        switch motif {
        case .orbit, .bubbles:
            for index in 0..<5 {
                let diameter = rect.width * (0.20 + CGFloat(index) * 0.12)
                let x = rect.maxX - diameter * (0.72 + CGFloat(index) * 0.05)
                let y = rect.minY + rect.height * 0.54 + CGFloat(index) * 34
                context.setLineWidth(index == 0 ? 5 : 2)
                context.strokeEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
            }
        case .ribbons, .prism:
            for index in 0..<4 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: rect.minX - 80, y: rect.height * 0.58 + CGFloat(index) * 74))
                path.addCurve(
                    to: CGPoint(x: rect.maxX + 80, y: rect.height * 0.44 + CGFloat(index) * 58),
                    controlPoint1: CGPoint(x: rect.width * 0.32, y: rect.height * 0.88),
                    controlPoint2: CGPoint(x: rect.width * 0.68, y: rect.height * 0.18)
                )
                path.lineWidth = CGFloat(5 + index * 3)
                color.withAlphaComponent(color.cgColor.alpha * (1 - CGFloat(index) * 0.15)).setStroke()
                path.stroke()
            }
        case .grid, .circuit:
            context.setLineWidth(2)
            let spacing = max(54, rect.width / 10)
            for x in stride(from: rect.minX, through: rect.maxX, by: spacing) {
                context.move(to: CGPoint(x: x, y: rect.height * 0.58))
                context.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            for y in stride(from: rect.height * 0.58, through: rect.maxY, by: spacing) {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            context.strokePath()
        }
    }
}

extension CompleteStyleTone {
    nonisolated var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}
