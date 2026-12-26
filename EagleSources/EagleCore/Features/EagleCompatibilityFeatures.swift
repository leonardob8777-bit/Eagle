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

    var wallpaperInstallation: Status {
        if experimentalWallpapers {
            return wallpaperExperimentPaused ? .experimentalPaused : .experimental
        }
        return prepareStatus(ready: canAttemptWallpaperInstallation)
    }

    var dockEffects: Status {
        guard dockEffectsSupportedOS else {
            return terminusIntegrationPending ? .nativeIntegrationPending : .unsupportedOS
        }
        return prepareStatus(ready: effectsReady)
    }

    var islandEffects: Status {
        if islandHardwareAbsent { return .islandUnavailable }
        guard islandEffectsSupportedOS else {
            return terminusIntegrationPending ? .nativeIntegrationPending : .unsupportedOS
        }
        return canApplyIslandOnDevice
            ? prepareStatus(ready: effectsReady) : .islandUnavailable
    }

    var auraStudio: Status {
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
        prepareStatus(ready: walletMutationReady)
    }

    private func prepareStatus(ready: Bool) -> Status {
        if ready {
            return .checksRequired
        }
        if prepareAllowed { return .requiresPrepare }
        return terminusIntegrationPending ? .nativeIntegrationPending : .prepareUnavailable
    }
}
