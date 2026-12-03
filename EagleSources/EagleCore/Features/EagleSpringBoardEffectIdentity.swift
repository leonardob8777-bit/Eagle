import Foundation

/// A persisted theme flag describes a visible effect only while the same
/// SpringBoard process is still running on an admitted renderer release.
nonisolated enum EagleSpringBoardEffectIdentity {
    static func supportsRenderer(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion == 17 || version.majorVersion == 18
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
