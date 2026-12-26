import Foundation

/// Local slider values and ordinary opacity arguments; no rendering or access session.
nonisolated enum EagleAuraShadowIntensity {
    static func unit(_ value: Double, fallback: Double = 1) -> Double {
        let finiteFallback = fallback.isFinite ? fallback : 1
        return min(1, max(0, value.isFinite ? value : finiteFallback))
    }

    static func percent(_ value: Double, fallback: Double = 1) -> Int32 {
        Int32((unit(value, fallback: fallback) * 100).rounded())
    }

    /// Preserve the selected preset's old shadow opacity when creating the
    /// slider draft. Existing applied profiles remain independent of this value.
    static func legacyIconUnit(preset: Int, style: Int) -> Double {
        let index = (1...3).contains(preset) ? preset - 1 : 1
        let values = style == 2 ? [0.54, 0.76, 0.94] : [0.48, 0.72, 0.92]
        return values[index]
    }
}
