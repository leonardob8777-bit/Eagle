/// Status shown in the Compatibility Center. Each feature owns its access checks.
nonisolated struct EagleCompatibilityFeatures {
    enum Status: Equatable {
        case requiresPrepare
        case prepareUnavailable
        case checksRequired
        case islandUnavailable
        case experimental
    }

    let prepareAllowed: Bool
    let effectsReady: Bool
    let sandboxReady: Bool
    let canApplyIslandOnDevice: Bool
    let experimentalWallpapers: Bool
    let canAttemptWallpaperInstallation: Bool

    var wallpaperInstallation: Status {
        if experimentalWallpapers {
            return .experimental
        }
        return prepareStatus(ready: canAttemptWallpaperInstallation)
    }

    var effects: Status {
        prepareStatus(ready: effectsReady)
    }

    var islandEffects: Status {
        canApplyIslandOnDevice ? effects : .islandUnavailable
    }

    var passcodeAndWallet: Status {
        prepareStatus(ready: sandboxReady)
    }

    private func prepareStatus(ready: Bool) -> Status {
        if ready {
            return .checksRequired
        }
        return prepareAllowed ? .requiresPrepare : .prepareUnavailable
    }
}
