import Foundation

/// Readiness is deliberately separate from profile detection. A profile or an
/// upstream demo result never unlocks an Eagle feature by itself.
nonisolated enum EagleTerminusReadiness: String, Sendable {
    case profileOnly
    case kernelDiagnostic
    case springBoardDiagnostic
    case eagleEffectUnavailable

    var title: String {
        switch self {
        case .profileOnly: return "Profile detected"
        case .kernelDiagnostic: return "Kernel diagnostic available"
        case .springBoardDiagnostic: return "SpringBoard diagnostic route"
        case .eagleEffectUnavailable: return "Eagle effect unavailable"
        }
    }
}

/// Upstream PR #15 (ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0) adds the exact
/// iPhone16,2 / 24A446 KRW profile and a Duo RemoteCall milestone. Eagle
/// integrates its kernel diagnostic route, 39-bit proc/task self-identity and
/// SpringBoard preflight, while keeping Prepare and Eagle effects blocked
/// until a bounded, non-retaining session provider is separately validated.
nonisolated enum EagleTerminusPR15Assessment {
    static let profile: EagleTerminusProfile = .iPhone16_2_24A446
    static let machine = "iPhone16,2"
    static let systemBuild = "24A446"
    static let upstreamCommit = "ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0"

    static func matches(machine: String, systemBuild: String?) -> Bool {
        machine == self.machine && systemBuild == self.systemBuild
    }

    static var summary: String {
        "Terminus PR #15 (iPhone16,2 / 24A446) kernel access route is integrated for isolated KRW diagnostics; upstream Duo RemoteCall retains the target exception handler (reboot_required=1), so Prepare and Eagle effects remain unavailable."
    }
}

/// Exact profile snapshot from Terminus 0d8a8480d589a60210fd8b4d599d2b688916bd49
/// plus PR #15 (ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0).
/// Profile presence describes upstream data, not an initialized Eagle engine.
///
/// Sources: sources/krw/target_profile.m and demo/app/demo_target.m.
nonisolated enum EagleTerminusProfile: CaseIterable, Equatable, Sendable {
    case iPad16_1_24B156
    case iPhone16_2_24A446
    case iPhone12_1_24B156
    case iPhone12_3_24B156
    case iPhone12_8_24B156
    case iPhone12_8_24A446
    case iPhone19_2_24A446
    case iPhone19_4_24A94425
    case iPhone19_4_24C65

    var machine: String {
        switch self {
        case .iPad16_1_24B156: return "iPad16,1"
        case .iPhone16_2_24A446: return "iPhone16,2"
        case .iPhone12_1_24B156: return "iPhone12,1"
        case .iPhone12_3_24B156: return "iPhone12,3"
        case .iPhone12_8_24B156, .iPhone12_8_24A446: return "iPhone12,8"
        case .iPhone19_2_24A446: return "iPhone19,2"
        case .iPhone19_4_24A94425, .iPhone19_4_24C65: return "iPhone19,4"
        }
    }

    var systemBuild: String {
        switch self {
        case .iPad16_1_24B156, .iPhone12_1_24B156,
             .iPhone12_3_24B156, .iPhone12_8_24B156:
            return "24B156"
        case .iPhone12_8_24A446, .iPhone16_2_24A446, .iPhone19_2_24A446:
            return "24A446"
        case .iPhone19_4_24A94425:
            return "24A94425"
        case .iPhone19_4_24C65:
            return "24C65"
        }
    }

    /// Both arbitrary mapped read and write flags appear in eight upstream
    /// profiles. The 24C65 entry publishes only PersistentLifecycle.
    var supportsMappedKernelIO: Bool { self != .iPhone19_4_24C65 }

    /// This is the upstream RemoteCall demo's exact-target gate. It does not
    /// establish that Eagle's Dock, Island or Aura effects work on the target.
    var supportsSpringBoardDemo: Bool {
        switch self {
        case .iPhone12_8_24B156, .iPhone16_2_24A446,
             .iPhone19_2_24A446, .iPhone19_4_24A94425:
            return true
        default:
            return false
        }
    }

    /// What Eagle can honestly expose for this exact profile today. These
    /// values describe the diagnostic surface, not a successful Eagle effect.
    var readiness: EagleTerminusReadiness {
        supportsSpringBoardDemo ? .springBoardDiagnostic :
            (supportsMappedKernelIO ? .kernelDiagnostic : .profileOnly)
    }

    var eagleEffectsAvailable: Bool { false }

    static func resolve(for context: EagleAccessContext) -> Self? {
        guard context.version.majorVersion == 27,
              let build = context.systemBuild else { return nil }
        return allCases.first {
            $0.machine == context.machine && $0.systemBuild == build
        }
    }
}
