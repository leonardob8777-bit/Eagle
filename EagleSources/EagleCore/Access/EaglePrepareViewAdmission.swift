import Foundation

/// Admission for the app's Prepare screen, including the compatibility steps
/// it can actually perform. A registered kernel engine alone does not supply
/// the screen's file and sandbox preparation pipeline.
nonisolated struct EaglePrepareViewAdmission {
    let route: EagleAccessRoute?
    let fullPrepareBackendRegistered: Bool

    var canStartFullPrepare: Bool {
        guard let route, route.scope == .fullPrepare,
              fullPrepareBackendRegistered else { return false }
        return route.engineID == "darksword" || route.engineID == "lara"
    }

    func canAttemptPrepare(privateKernelStageLab: Bool) -> Bool {
        if canStartFullPrepare { return true }
        return privateKernelStageLab && route?.engineID == "darksword" &&
            route?.scope == .kernelStageOnly
    }

    /// The existing offset/cache flow belongs to the selected and prepared
    /// DarkSword engine. A foreign ready flag cannot grant access to it.
    func canResumeLegacyCompatibility(preparedEngineIdentifier: String?) -> Bool {
        canStartFullPrepare && route?.engineID == "darksword" &&
            preparedEngineIdentifier == route?.engineID
    }
}
