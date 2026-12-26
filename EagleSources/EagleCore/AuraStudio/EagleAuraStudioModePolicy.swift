import Foundation

/// Aura editor eligibility and stored-mode fallback, with existing feature policy injected.
@MainActor
enum EagleAuraStudioModePolicy {
    static func allows(
        _ mode: EagleAuraStudioMode,
        isIsland: @autoclosure () -> Bool,
        pulseAllowed: () -> Bool,
        rainbowAllowed: () -> Bool
    ) -> Bool {
        switch mode {
        case .glow:
            return true
        case .pulse:
            // Keep the raw mode for existing active profiles and Restore,
            // while removing Pulse from both editors.
            return false
        case .eagle:
            return isIsland()
        case .solidGlow, .eagleDock:
            return !isIsland()
        case .solidRainbow:
            return !isIsland() && rainbowAllowed()
        case .rainbow:
            // Preserve the legacy Island Rainbow separately from Dock's
            // explicitly filled Rainbow mode and its independent profile.
            return isIsland() && rainbowAllowed()
        case .photo, .photoRainbow, .photoInferno, .photoSky, .photoVortex,
             .photoBubblegum, .photoTraffic:
            // Photo styles moved to Island Gallery. Keeping the enum values
            // here lets Aura Studio describe an active Gallery style without
            // exposing a second, conflicting Apply control.
            return false
        case .tint:
            // Keep the implementation available for future validation, but do
            // not expose or reselect Tint in the public Aura Studio build.
            return false
        }
    }

    static func normalizedMode(
        rawValue: Int,
        allows: (EagleAuraStudioMode) -> Bool
    ) -> EagleAuraStudioMode {
        let stored = EagleAuraStudioMode(rawValue: rawValue) ?? .glow
        // Island replaces an editable Pulse draft with Eagle. Dock falls back
        // to Glow; neither path rewrites the recorded active profile.
        if stored == .pulse && allows(.eagle) { return .eagle }
        return allows(stored) ? stored : .glow
    }
}
