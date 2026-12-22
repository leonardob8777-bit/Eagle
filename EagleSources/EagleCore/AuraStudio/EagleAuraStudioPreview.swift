import Foundation

/// Preview-only color and motion calculations; rendering, clock and color reads are supplied by the view.
nonisolated enum EagleAuraStudioPreview {
    static let signatureCycleDuration = 2.4
    static let signatureDashPattern: [CGFloat] = [60, 92]
    static let signatureDashPeriod: CGFloat = 152
    static let signatureStrokeWidth: CGFloat = 3

    /// Matches the continuous native color and dash animations. Eagle does not
    /// use the Rainbow hue clock or a sequence of raster frames.
    static func signaturePhase(at date: Date) -> Double {
        let seconds = date.timeIntervalSinceReferenceDate
        guard seconds.isFinite else { return 0 }
        let remainder = seconds.truncatingRemainder(dividingBy: signatureCycleDuration)
        let phase = (remainder < 0 ? remainder + signatureCycleDuration : remainder) / signatureCycleDuration
        return min(1.0.nextDown, max(0, phase))
    }

    static func signatureBodyWhite(phase: Double) -> Double {
        1.0 / 3.0 + signatureTriangle(phase: phase) / 6.0
    }

    static func signatureStrokeWhite(phase: Double) -> Double {
        1.0 - signatureTriangle(phase: phase) / 3.0
    }

    static func signatureDashPhase(phase: Double) -> CGFloat {
        -signatureDashPeriod * CGFloat(signatureNormalizedPhase(phase))
    }

    private static func signatureNormalizedPhase(_ phase: Double) -> Double {
        guard phase.isFinite else { return 0 }
        let remainder = phase.truncatingRemainder(dividingBy: 1)
        let normalized = remainder < 0 ? remainder + 1 : remainder
        return min(1.0.nextDown, max(0, normalized))
    }

    private static func signatureTriangle(phase: Double) -> Double {
        let position = signatureNormalizedPhase(phase)
        return position <= 0.5 ? position * 2 : (1 - position) * 2
    }

    static func compactIslandSize(
        readLogicalWidth: () -> CGFloat,
        readCompactWidth: () -> CGFloat,
        readCompactHeight: () -> CGFloat
    ) -> CGSize {
        let logicalWidth = max(readLogicalWidth(), 1)
        let canvasWidth: CGFloat = 318
        let scaledWidth = readCompactWidth() /
            logicalWidth * canvasWidth
        let aspect = readCompactHeight() /
            max(readCompactWidth(), 1)
        let width = max(96, min(122, scaledWidth))
        return CGSize(width: width, height: max(31, width * aspect))
    }

    static func tintFill<Color>(
        readRed: () -> Double,
        readGreen: () -> Double,
        readBlue: () -> Double,
        makeColor: (Double, Double, Double) -> Color
    ) -> Color {
        let red = readRed()
        let green = readGreen()
        let blue = readBlue()
        let brightest = max(red, max(green, blue))
        let scale = brightest > (112.0 / 255.0)
            ? (112.0 / 255.0) / brightest
            : 1.0
        return makeColor(
            red * scale,
            green * scale,
            blue * scale
        )
    }

    static func spectrumHue(for mode: EagleAuraStudioMode, now: () -> Date) -> Double {
        switch mode {
        case .rainbow:
            return spectrumPhase(at: now())
        case .photo, .photoRainbow, .photoInferno, .photoSky, .photoVortex,
             .photoBubblegum, .photoTraffic:
            return 0.73
        case .glow, .pulse, .tint, .eagle:
            return 0
        }
    }

    static func spectrumPhase(at date: Date) -> Double {
        let cycles = date.timeIntervalSinceReferenceDate / 5.2
        return cycles - floor(cycles)
    }

    static func pulseLevel(at date: Date) -> Double {
        let cycles = date.timeIntervalSinceReferenceDate / 2.3
        let phase = cycles - floor(cycles)
        let wave = 0.5 - (0.5 * cos(phase * 2 * Double.pi))
        return 0.58 + (0.42 * wave)
    }
}
