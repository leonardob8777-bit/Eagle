import SwiftUI
import UIKit

/// Existing SwiftUI shape styles; draft mode/color reads remain supplied by the screen.
@MainActor
struct EagleAuraStudioPreviewStyles {
    let mode: (EagleAuraStudioTarget) -> EagleAuraStudioMode
    let color: (EagleAuraStudioTarget) -> Color
    let tintFillColor: () -> Color

    /// Uses the same cached white-capsule and black-thread image as the native
    /// contents animation, scaled from its approved 134x44 geometry.
    func signatureCapsule(size: CGSize, phase: Double, shadowUnit: Double = 1) -> some View {
        let scale = size.height / 44
        let frame = EagleAuraSignatureFrameAtPhase(phase)
        return Image(uiImage: frame)
            .resizable()
            .interpolation(.high)
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.85 * EagleAuraShadowIntensity.unit(shadowUnit)), radius: 14 * scale)
    }

    /// The parent supplies a preview with the stock Dock's aspect ratio. Recover
    /// its logical reference size so both cached images use the native mask.
    func dockSignature(size: CGSize, phase: Double, shadowUnit: Double = 1) -> some View {
        let scale = max(size.height / 102.3333333333, 0.001)
        let referenceSize = CGSize(width: max(size.width / scale, 1), height: 102.3333333333)
        let body = EagleDockSignatureBodyImage(referenceSize, 40, true)
        let dots = EagleDockSignatureFrameAtPhase(referenceSize, 40, true, phase)
        return ZStack {
            if let body {
                Image(uiImage: body)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: 40 * scale, style: .continuous)
                    .fill(.white)
            }
            if let dots {
                Image(uiImage: dots)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.85 * EagleAuraShadowIntensity.unit(shadowUnit)), radius: 14 * scale)
    }

    func dockPaletteColor(phase: Double) -> Color {
        // Dock uses these named colors in SpringBoard. Resolve them for the
        // preview's traits rather than freezing another RGB palette here.
        let palette: [UIColor] = [
            .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemCyan,
            .systemBlue, .systemPurple, .systemRed, .systemRed,
        ]
        return Color(uiColor: UIColor { traits in
            let rgb = EagleAuraStudioPreview.dockRainbowColor(phase: phase) { index in
                let resolved = palette[index].resolvedColor(with: traits)
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                _ = resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                return (Double(red), Double(green), Double(blue))
            }
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }

    func dockFillStyle(for mode: EagleAuraStudioMode, phase: Double = 0) -> AnyShapeStyle {
        switch mode {
        case .solidGlow:
            return AnyShapeStyle(color(.dock))
        case .solidRainbow:
            return AnyShapeStyle(dockPaletteColor(phase: phase))
        case .eagleDock:
            return AnyShapeStyle(Color.white)
        default:
            return AnyShapeStyle(Color.clear)
        }
    }

    func previewRingStyle(for target: EagleAuraStudioTarget) -> AnyShapeStyle {
        let mode = mode(target)
        if mode == .eagle || mode == .eagleDock {
            return AnyShapeStyle(Color.white)
        }
        if mode == .solidRainbow {
            return AnyShapeStyle(dockPaletteColor(phase: 0))
        }
        if mode == .rainbow {
            return AnyShapeStyle(LinearGradient(
                colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink],
                startPoint: .leading,
                endPoint: .trailing
            ))
        }
        return AnyShapeStyle(color(target))
    }

    func islandPreviewFillStyle(for mode: EagleAuraStudioMode) -> AnyShapeStyle {
        switch mode {
        case .glow:
            return AnyShapeStyle(color(.island))
        case .eagle:
            return AnyShapeStyle(Color.white)
        case .tint:
            return AnyShapeStyle(tintFillColor())
        case .rainbow:
            return AnyShapeStyle(LinearGradient(
                colors: [
                    Color.pink,
                    Color.orange,
                    Color.cyan,
                    Color.purple,
                ],
                startPoint: .leading,
                endPoint: .trailing
            ))
        case .pulse, .solidGlow, .solidRainbow, .eagleDock,
             .photo, .photoRainbow, .photoInferno, .photoSky, .photoVortex,
             .photoBubblegum, .photoTraffic:
            return AnyShapeStyle(Color.black)
        }
    }

    func islandRingStyle(for mode: EagleAuraStudioMode, angle: Double) -> AnyShapeStyle {
        switch mode {
        case .eagle:
            return AnyShapeStyle(Color.white)
        case .rainbow:
            return AnyShapeStyle(AngularGradient(
                colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                center: .center,
                angle: .degrees(angle)
            ))
        case .photo, .photoRainbow, .photoInferno, .photoSky, .photoVortex,
             .photoBubblegum, .photoTraffic:
            // The real preview is the bundled transparent PNG. This fallback
            // style is used only by shared shape helpers.
            return AnyShapeStyle(Color.purple)
        case .solidGlow, .solidRainbow, .eagleDock:
            return AnyShapeStyle(Color.black)
        case .glow, .pulse, .tint:
            return AnyShapeStyle(color(.island))
        }
    }

    func islandFillStyle(for mode: EagleAuraStudioMode, angle: Double) -> AnyShapeStyle {
        guard mode == .rainbow else {
            return islandPreviewFillStyle(for: mode)
        }
        return AnyShapeStyle(AngularGradient(
            colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
            center: .center,
            angle: .degrees(angle)
        ))
    }
}
