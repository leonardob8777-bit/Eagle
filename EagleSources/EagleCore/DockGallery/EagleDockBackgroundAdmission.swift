import Foundation

/// Admission for the existing pair of Dock material recipes only. Candidate
/// admission can offer Prepare; writing requires the selected live provider.
/// The recipe transaction still validates the actual files and backups.
nonisolated struct EagleDockBackgroundAdmission {
    let legacyAllowsRecipes: Bool
    let route: EagleAccessRoute?
    let fullPrepareBackendRegistered: Bool
    let preparedEngineIdentifier: String?
    let kernelReady: Bool
    let compatibilityReady: Bool
    let vfsReady: Bool
    let sandboxReady: Bool

    var requiresPreparedLara: Bool {
        route?.engineID == "lara" || preparedEngineIdentifier == "lara"
    }

    var canOfferPrepare: Bool {
        if requiresPreparedLara {
            return route?.engineID == "lara" && route?.scope == .fullPrepare &&
                fullPrepareBackendRegistered
        }
        return legacyAllowsRecipes
    }

    /// Legacy recipes may initialize VFS after this check, as before. Lara's
    /// opt-in is limited to a completely prepared, matching provider session.
    var canStartOperation: Bool {
        guard canOfferPrepare, kernelReady, compatibilityReady else { return false }
        if requiresPreparedLara {
            return preparedEngineIdentifier == "lara" && vfsReady && sandboxReady
        }
        return true
    }

    var canWrite: Bool { canStartOperation && vfsReady }
}
