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

    var wallpaperInstallation: Status {
        if experimentalWallpapers {
            return wallpaperExperimentPaused ? .experimentalPaused : .experimental
        }
        return prepareStatus(ready: canAttemptWallpaperInstallation)
    }

    var dockEffects: Status {
        guard dockEffectsSupportedOS else { return .unsupportedOS }
        return prepareStatus(ready: effectsReady)
    }

    var islandEffects: Status {
        guard islandEffectsSupportedOS else { return .unsupportedOS }
        return canApplyIslandOnDevice
            ? prepareStatus(ready: effectsReady) : .islandUnavailable
    }

    var auraStudio: Status {
        guard dockEffectsSupportedOS ||
                (islandEffectsSupportedOS && canApplyIslandOnDevice) else {
            return .unsupportedOS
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
        return prepareAllowed ? .requiresPrepare : .prepareUnavailable
    }
}
