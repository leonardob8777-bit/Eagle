import Foundation

/// A persisted theme flag describes a native receipt only while the same
/// SpringBoard process is running on an admitted renderer release. A receipt
/// alone does not prove that the change is visible on a device.
nonisolated enum EagleSpringBoardEffectIdentity {
    enum Surface {
        case island
        case dock
    }

    /// Legacy renderer releases shared by Island and Dock. Keep iOS 16 out of
    /// this broad check: its candidate hosts differ by surface and hardware.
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

    static func supportsRenderer(
        _ version: OperatingSystemVersion,
        surface: Surface,
        modelIdentifier: String
    ) -> Bool {
        if supportsRenderer(version) { return true }
        guard version.majorVersion == 16 else { return false }
        let model = modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        switch surface {
        case .island:
            // These are the only iOS 16 iPhones with native Dynamic Island.
            return model == "iPhone15,2" || model == "iPhone15,3"
        case .dock:
            // The iPad floating Dock has a separate host. A candidate Apply
            // on iPhone must still pass native live-host and access checks.
            return model.hasPrefix("iPhone")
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

    static func isCurrent(
        storedPID: Int,
        currentPID: Int32,
        version: OperatingSystemVersion,
        surface: Surface,
        modelIdentifier: String
    ) -> Bool {
        guard supportsRenderer(
            version, surface: surface, modelIdentifier: modelIdentifier
        ) else {
            return false
        }
        return storedPID > 0 && currentPID > 0 && storedPID == Int(currentPID)
    }
}
