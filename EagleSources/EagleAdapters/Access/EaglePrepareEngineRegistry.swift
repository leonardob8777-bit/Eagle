import Foundation

/// Only a full Prepare route may supply the VFS, sandbox and primitive stages.
/// Adding a new candidate requires an explicit engine adapter here.
nonisolated enum EaglePrepareEngineRegistry {
    static func make(for route: EagleAccessRoute) -> (any EaglePrepareEngine)? {
        guard route.scope == .fullPrepare else { return nil }
        switch route.engineID {
        case EagleLegacyDarkSwordRoute.engineID:
            return EagleDarkSwordPrepareEngine()
        case EagleLaraKernelRoute.engineID:
            return EagleLaraPrepareEngine()
        default:
            return nil
        }
    }
}
