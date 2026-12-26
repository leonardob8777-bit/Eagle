import Foundation

/// Preview-only color and motion calculations; rendering, clock and color reads are supplied by the view.
nonisolated enum EagleAuraStudioPreview {
    static let signatureCycleDuration = 2.4
    static let signatureFrameCount = 48
    static let signatureFramesPerSecond = 20.0
    static let dockRainbowCycleDuration = 4.8
    static let dockRainbowKeyframeCount = 9

    /// The native and preview renderers select the same cached orbital frame.
    static func signaturePhase(at date: Date) -> Double {
        let seconds = date.timeIntervalSinceReferenceDate
        guard seconds.isFinite else { return 0 }
        let remainder = seconds.truncatingRemainder(dividingBy: signatureCycleDuration)
        let phase = (remainder < 0 ? remainder + signatureCycleDuration : remainder) / signatureCycleDuration
        return min(1.0.nextDown, max(0, phase))
    }

    static func signatureFrameIndex(phase: Double) -> Int {
        min(signatureFrameCount - 1, Int(normalizedPhase(phase) * Double(signatureFrameCount)))
    }

    private static func normalizedPhase(_ phase: Double) -> Double {
        guard phase.isFinite else { return 0 }
        let remainder = phase.truncatingRemainder(dividingBy: 1)
        let normalized = remainder < 0 ? remainder + 1 : remainder
        return min(1.0.nextDown, max(0, normalized))
    }

    static func dockRainbowPhase(at date: Date) -> Double {
        let seconds = date.timeIntervalSinceReferenceDate
        guard seconds.isFinite else { return 0 }
        return normalizedPhase(seconds.truncatingRemainder(dividingBy: dockRainbowCycleDuration) /
                               dockRainbowCycleDuration)
    }

    static func dockRainbowColor(
        phase: Double,
        readKeyframe: (Int) -> (red: Double, green: Double, blue: Double)
    ) -> (red: Double, green: Double, blue: Double) {
        let position = normalizedPhase(phase) * Double(dockRainbowKeyframeCount - 1)
        let index = min(Int(position), dockRainbowKeyframeCount - 2)
        let fraction = position - Double(index)
        let first = readKeyframe(index)
        let next = readKeyframe(index + 1)
        func channel(_ first: Double, _ next: Double) -> Double {
            first + (next - first) * fraction
        }
        return (channel(first.red, next.red), channel(first.green, next.green),
                channel(first.blue, next.blue))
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
        case .solidRainbow:
            return dockRainbowPhase(at: now())
        case .photo, .photoRainbow, .photoInferno, .photoSky, .photoVortex,
             .photoBubblegum, .photoTraffic:
            return 0.73
        case .glow, .pulse, .tint, .eagle, .solidGlow, .eagleDock:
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
