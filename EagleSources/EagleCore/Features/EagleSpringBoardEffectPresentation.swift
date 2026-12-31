import Foundation

/// Describes existing access only. It never admits a renderer, opens a native
/// session or treats a prepared transport as a verified visible effect.
nonisolated struct EagleSpringBoardEffectPresentation {
    enum IslandHardware: Equatable { case supported, absent, unknown }

    let simulator: Bool
    let compatibilityChecking: Bool
    let compatibilityUnverified: Bool
    let selectedRendererAvailable: Bool
    let legacyPrepareAllowed: Bool
    let preparedRendererReady: Bool
    let legacyAccessReady: Bool
    let remoteSafetyLocked: Bool
    let legacyDockSupported: Bool
    let legacyIslandSupported: Bool
    let islandHardware: IslandHardware
    let nativeIntegrationPending: Bool

    var dock: EagleCompatibilityFeatures.Status {
        status(legacySupported: legacyDockSupported)
    }

    var island: EagleCompatibilityFeatures.Status {
        guard !simulator else { return .prepareUnavailable }
        switch islandHardware {
        case .absent: return .islandUnavailable
        case .unknown: return .islandHardwareUnverified
        case .supported: return status(legacySupported: legacyIslandSupported)
        }
    }

    var aura: EagleCompatibilityFeatures.Status {
        status(legacySupported: legacyDockSupported ||
            (legacyIslandSupported && islandHardware == .supported))
    }

    private func status(legacySupported: Bool) -> EagleCompatibilityFeatures.Status {
        guard !simulator else { return .prepareUnavailable }
        if remoteSafetyLocked { return .safetyLocked }
        if preparedRendererReady || (legacySupported && legacyAccessReady && legacyPrepareAllowed) {
            return .checksRequired
        }
        if selectedRendererAvailable || (legacySupported && legacyPrepareAllowed) {
            return .requiresPrepare
        }
        if nativeIntegrationPending { return .nativeIntegrationPending }
        if compatibilityChecking { return .checkingCompatibility }
        if compatibilityUnverified { return .compatibilityUnverified }
        return legacySupported ? .prepareUnavailable : .unsupportedOS
    }

    /// Shared by passive snapshots and reports. Availability means that the
    /// existing Apply path can verify its host, not that an effect is visible.
    func diagnosticText(for status: EagleCompatibilityFeatures.Status) -> String {
        if simulator { return "blocked [simulator]" }
        switch status {
        case .checksRequired:
            return "prepared access available; live host checked during Apply; visible result unverified"
        case .requiresPrepare:
            return "renderer route available; requires Prepare; live host and visible effect not checked"
        case .checkingCompatibility:
            return "unknown [compatibility metadata checking]"
        case .compatibilityUnverified:
            return "unknown [compatibility not verified]"
        case .safetyLocked:
            return "blocked [remote safety lock]"
        case .islandUnavailable:
            return "blocked [Island hardware absent]"
        case .islandHardwareUnverified:
            return "unknown [Island hardware not verified]"
        case .nativeIntegrationPending:
            return "blocked [selected access has no connected SpringBoard renderer]"
        case .prepareUnavailable:
            return "blocked [Prepare admission]"
        case .unsupportedOS:
            return "blocked [no admitted renderer for selected access]"
        case .readOnlyFiles:
            return "read access verified; write access not verified"
        case .experimental:
            return "device testing pending"
        case .experimentalPaused:
            return "mutation paused"
        }
    }
}
