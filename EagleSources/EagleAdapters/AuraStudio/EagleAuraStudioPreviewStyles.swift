import SwiftUI

/// Existing SwiftUI shape styles; draft mode/color reads remain supplied by the screen.
@MainActor
struct EagleAuraStudioPreviewStyles {
    let mode: (EagleAuraStudioTarget) -> EagleAuraStudioMode
    let color: (EagleAuraStudioTarget) -> Color
    let tintFillColor: () -> Color

    /// Vector counterpart of Eagle's native CAShapeLayer animation. All
    /// dimensions scale from the approved 134x44 capsule without resizing it.
    func signatureCapsule(size: CGSize, phase: Double) -> some View {
        let scale = size.height / 44
        let width = EagleAuraStudioPreview.signatureStrokeWidth * scale
        // This capsule is a little longer than the native one. The strokes are fitted to its whole edge, a round
        // number of times, so that they meet where it closes instead of being cut there.
        let edge = 2 * (size.width - size.height) + .pi * (size.height - width)
        let period = EagleAuraStudioPreview.signatureDashPeriod * scale
        let fit = scale * edge / (max(1, (edge / period).rounded()) * period)
        let dash = EagleAuraStudioPreview.signatureDashPattern.map { $0 * fit }
        let dashPhase = EagleAuraStudioPreview.signatureDashPhase(phase: phase) * fit
        let body = Color(white: EagleAuraStudioPreview.signatureBodyWhite(phase: phase))
        let light = Color(white: EagleAuraStudioPreview.signatureStrokeWhite(phase: phase))
        return ZStack {
            Capsule()
                .fill(body)
            Capsule()
                .strokeBorder(.black, lineWidth: width)
            Capsule()
                .strokeBorder(light, style: StrokeStyle(
                    lineWidth: width,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: dash,
                    dashPhase: dashPhase
                ))
                .shadow(color: .white.opacity(0.75), radius: 3 * scale)
        }
        .frame(width: size.width, height: size.height)
    }

    func previewRingStyle(for target: EagleAuraStudioTarget) -> AnyShapeStyle {
        let mode = mode(target)
        if mode == .eagle {
            return AnyShapeStyle(LinearGradient(
                colors: [.black, .white, .black],
                startPoint: .leading,
                endPoint: .trailing
            ))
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
            return AnyShapeStyle(Color(white: EagleAuraStudioPreview.signatureBodyWhite(phase: 0)))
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
        case .pulse,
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
