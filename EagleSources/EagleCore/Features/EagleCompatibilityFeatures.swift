/// Status shown in the Compatibility Center. Each feature owns its access checks.
nonisolated struct EagleCompatibilityFeatures {
    enum Status: Equatable {
        case requiresPrepare
        case prepareUnavailable
        case checksRequired
        case unsupportedOS
        case islandUnavailable
        case experimental
        case experimentalPaused
        case nativeIntegrationPending
        case checkingCompatibility
        case compatibilityUnverified
        case islandHardwareUnverified
        case safetyLocked
        case readOnlyFiles
    }

    let prepareAllowed: Bool
    let effectsReady: Bool
    let dockEffectsSupportedOS: Bool
    let islandEffectsSupportedOS: Bool
    let passcodeReady: Bool
    let walletMutationReady: Bool
    let canApplyIslandOnDevice: Bool
    let experimentalWallpapers: Bool
    let wallpaperExperimentPaused: Bool
    let canAttemptWallpaperInstallation: Bool
    var terminusIntegrationPending = false
    var islandHardwareAbsent = false
    /// Presentation receipts from the currently selected/prepared transport.
    /// These are display overrides, never authorization for native effects.
    var dockPresentation: Status? = nil
    var islandPresentation: Status? = nil
    var auraPresentation: Status? = nil
    var walletDiscoveryReady = false

    var wallpaperInstallation: Status {
        if experimentalWallpapers {
            return wallpaperExperimentPaused ? .experimentalPaused : .experimental
        }
        return prepareStatus(ready: canAttemptWallpaperInstallation)
    }

    var dockEffects: Status {
        if let dockPresentation { return dockPresentation }
        guard dockEffectsSupportedOS else {
            return terminusIntegrationPending ? .nativeIntegrationPending : .unsupportedOS
        }
        return prepareStatus(ready: effectsReady)
    }

    var islandEffects: Status {
        if islandHardwareAbsent { return .islandUnavailable }
        if let islandPresentation { return islandPresentation }
        guard islandEffectsSupportedOS else {
            return terminusIntegrationPending ? .nativeIntegrationPending : .unsupportedOS
        }
        return canApplyIslandOnDevice
            ? prepareStatus(ready: effectsReady) : .islandUnavailable
    }

    var auraStudio: Status {
        if let auraPresentation { return auraPresentation }
        guard dockEffectsSupportedOS ||
                (islandEffectsSupportedOS && canApplyIslandOnDevice) else {
            return terminusIntegrationPending ? .nativeIntegrationPending : .unsupportedOS
        }
        return prepareStatus(ready: effectsReady)
    }

    var passcodeThemes: Status {
        prepareStatus(ready: passcodeReady)
    }

    var walletArtwork: Status {
        if walletDiscoveryReady && !walletMutationReady { return .readOnlyFiles }
        return prepareStatus(ready: walletMutationReady)
    }

    private func prepareStatus(ready: Bool) -> Status {
        if ready {
            return .checksRequired
        }
        if prepareAllowed { return .requiresPrepare }
        return terminusIntegrationPending ? .nativeIntegrationPending : .prepareUnavailable
    }
}
