import Foundation

extension EagleFeaturePolicy {
    /// Resolves a saved Scene Aura profile at the moment it is about to reach
    /// SpringBoard. Scenes can outlive a feature-channel change, so filtering
    /// only the editor would let an older pending/imported Scene bypass the
    /// current policy.
    static func allowsSceneAura(
        _ mode: EagleSceneAuraMode,
        target: EagleSceneAuraTarget,
        channel: EagleReleaseChannel = persistedChannel(),
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Bool {
        switch mode {
        case .glow:
            return allows(target == .island ? .islandGlow : .dockGlow, channel: channel)
        case .pulse:
            return allows(.auraPulse, channel: channel)
        case .eagle:
            return target == .island && allows(.islandGlow, channel: channel)
        case .rainbow:
            return target == .island &&
                allows(.auraRainbow, channel: channel)
        case .tint:
            return target == .island &&
                operatingSystemVersion.majorVersion == 18 &&
                allows(.islandTint, channel: channel)
        }
    }
}
