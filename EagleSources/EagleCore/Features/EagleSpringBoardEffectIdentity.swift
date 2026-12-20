import Foundation

/// A persisted theme flag describes a visible effect only while the same
/// SpringBoard process is still running on an admitted renderer release.
nonisolated enum EagleSpringBoardEffectIdentity {
    static func supportsRenderer(_ version: OperatingSystemVersion) -> Bool {
        switch version.majorVersion {
        case 17:
            return true
        case 18:
            return version.minorVersion < 7 ||
                (version.minorVersion == 7 && version.patchVersion <= 1)
        case 26:
            // Admission opens a measured native attempt, not a claim that the
            // effect is visible on every device. Prepare and host validation
            // are separate requirements at the executor boundary.
            return version.minorVersion == 0 && version.patchVersion <= 1
        default:
            return false
        }
    }

    static func isCurrent(
        storedPID: Int,
        currentPID: Int32,
        version: OperatingSystemVersion
    ) -> Bool {
        guard supportsRenderer(version) else {
            return false
        }
        return storedPID > 0 && currentPID > 0 && storedPID == Int(currentPID)
    }
}
