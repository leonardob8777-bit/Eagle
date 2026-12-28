import Foundation

/// Legacy kernelcache and offset editors belong to DarkSword's compatibility
/// store. A foreign prepared flag must never grant admission to those tools.
nonisolated enum EagleLegacyEngineToolAdmission {
    static func allowsKernelCacheTools(
        route: EagleAccessRoute?, preparedEngineIdentifier: String?
    ) -> Bool {
        route?.engineID == "darksword" &&
            (preparedEngineIdentifier == nil || preparedEngineIdentifier == "darksword")
    }
}
