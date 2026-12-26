import Foundation

/// Any iOS 27 device can ask upstream Terminus to identify its own exact
/// target. Unknown targets get a recorded native rejection, not guessed
/// offsets. Only an exact profile with proven mapped read/write can report
/// verified kernel access.
/// Full Prepare remains unavailable until its file and SpringBoard stages
/// have engine-specific implementations and device validation.
nonisolated enum EagleTerminusKernelRoute {
    static let engineID = "terminus"

    static let candidate = EagleAccessCandidate { context in
        guard context.version.majorVersion == 27,
              isPhysicalIOSDevice(context.machine) else { return nil }
        return EagleAccessRoute(engineID: engineID, scope: .kernelStageOnly)
    }

    private static func isPhysicalIOSDevice(_ machine: String) -> Bool {
        for family in ["iPhone", "iPad", "iPod"] where machine.hasPrefix(family) {
            let components = machine.dropFirst(family.count).split(
                separator: ",", omittingEmptySubsequences: false
            )
            return components.count == 2 &&
                (Int(components[0]) ?? 0) > 0 &&
                (Int(components[1]) ?? 0) > 0
        }
        return false
    }
}
