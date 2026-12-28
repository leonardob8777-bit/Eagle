import Foundation

/// Describes the selected Prepare provider without treating an upstream target
/// profile or an isolated kernel check as a working Eagle feature transport.
nonisolated struct EagleProviderFeatureAdmission {
    enum Provider: Equatable {
        case darkSword
        case lara
        case terminus
        case none
    }

    enum IslandHardware: String {
        case supported
        case unsupported
        case unknown
    }

    /// Upstream evidence for an Island investigation, never Apply admission.
    enum IslandCandidate: String {
        case notTerminus = "not-terminus"
        case noIslandHardware = "no-island-hardware"
        case hardwareUnverified = "hardware-unverified"
        case generalDiagnosis = "general-diagnosis-no-profile"
        case profileWithoutMappedKernelIO = "profile-no-mapped-krw"
        case mappedKernelProfile = "profile-mapped-krw-no-demo"
        case mappedKernelAndSpringBoardDemo = "profile-mapped-krw-and-demo"
    }

    let provider: Provider
    let version: OperatingSystemVersion
    let routeScope: EagleAccessScope?
    let terminusProfile: EagleTerminusProfile?
    let fullPrepareBackendRegistered: Bool

    static func assess(
        context: EagleAccessContext,
        route: EagleAccessRoute?,
        fullPrepareBackendRegistered: Bool
    ) -> Self {
        let profile = EagleTerminusProfile.resolve(for: context)
        let provider: Provider
        switch route?.engineID {
        case "darksword": provider = .darkSword
        case "lara": provider = .lara
        case "terminus": provider = .terminus
        default: provider = profile == nil ? .none : .terminus
        }
        return Self(
            provider: provider,
            version: context.version,
            routeScope: route?.scope,
            terminusProfile: provider == .terminus ? profile : nil,
            fullPrepareBackendRegistered: fullPrepareBackendRegistered
        )
    }

    var canStartFullPrepare: Bool {
        routeScope == .fullPrepare && fullPrepareBackendRegistered
    }

    var canRunKernelCheck: Bool {
        provider == .terminus && routeScope == .kernelStageOnly
    }

    /// Upstream's demo target is evidence for a candidate investigation only.
    /// It does not grant Eagle's SpringBoard remote-call capability.
    var hasUpstreamSpringBoardDemo: Bool {
        terminusProfile?.supportsSpringBoardDemo == true
    }

    func islandCandidate(hardware: IslandHardware) -> IslandCandidate {
        guard provider == .terminus, version.majorVersion == 27 else {
            return .notTerminus
        }
        switch hardware {
        case .unsupported: return .noIslandHardware
        case .unknown: return .hardwareUnverified
        case .supported: break
        }
        guard let terminusProfile else { return .generalDiagnosis }
        guard terminusProfile.supportsMappedKernelIO else {
            return .profileWithoutMappedKernelIO
        }
        return terminusProfile.supportsSpringBoardDemo
            ? .mappedKernelAndSpringBoardDemo : .mappedKernelProfile
    }

    /// `readyCapabilities` must come from live, verified Eagle transports.
    /// A kernel-only route may still use Card or Passcode through a separately
    /// verified file provider, but cannot borrow native Prepare capabilities.
    @MainActor func admits(
        _ feature: EagleFeature,
        readyCapabilities: Set<EagleCapability>
    ) -> Bool {
        let available = canStartFullPrepare
            ? readyCapabilities
            : readyCapabilities.intersection([.verifiedCardFiles, .verifiedPasscodeCache])
        return feature.supportedCapabilityPaths.contains { $0.isSubset(of: available) }
    }
}
