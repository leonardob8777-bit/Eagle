import Foundation

/// Upstream mapped-I/O profiles may enter Eagle's isolated Terminus check.
/// Full Prepare remains unavailable until its file and SpringBoard stages
/// have engine-specific implementations and device validation.
nonisolated enum EagleTerminusKernelRoute {
    static let engineID = "terminus"

    static let candidate = EagleAccessCandidate { context in
        guard let profile = EagleTerminusProfile.resolve(for: context),
              profile.supportsMappedKernelIO else { return nil }
        return EagleAccessRoute(engineID: engineID, scope: .kernelStageOnly)
    }
}
