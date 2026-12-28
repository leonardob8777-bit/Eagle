import Foundation

/// A route admits an attempt, never an already-working effect. Known physical
/// checks can bootstrap their signed profile download; other targets require
/// a matching signed profile already validated by lara's existing cache API.
/// Native entry, compatibility, VFS and sandbox still verify the live session.
nonisolated enum EagleLaraKernelRoute {
    static let engineID = "lara"

    @MainActor static let candidate = EagleAccessCandidate { context in
        guard context.version.majorVersion == 27,
              isPhysicalDevice(context.machine),
              let build = context.systemBuild?.trimmingCharacters(in: .whitespacesAndNewlines),
              validBuildIdentifier(build),
              EagleTerminusProfile.resolve(for: context) == nil else { return nil }

        switch (context.machine, build) {
        case ("iPhone17,2", "24B156"), ("iPhone19,3", "24A446"),
             ("iPhone14,3", "24B119"), ("iPhone19,7", "24A446"),
             ("iPhone15,5", "24A446"), ("iPhone14,7", "24B5099f"):
            return EagleAccessRoute(engineID: engineID, scope: .fullPrepare)
        default:
            // This API verifies the exact cached signature, payload and identity
            // without applying offsets. Selection performs no network request.
            return context.machine.withCString { machine in
                build.withCString { systemBuild in
                    lara_profile_supported(machine, systemBuild)
                        ? EagleAccessRoute(engineID: engineID, scope: .fullPrepare) : nil
                }
            }
        }
    }

    private static func isPhysicalDevice(_ machine: String) -> Bool {
        for family in ["iPhone", "iPad", "iPod"] where machine.hasPrefix(family) {
            let parts = machine.dropFirst(family.count).split(separator: ",", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy {
                !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && (Int($0) ?? 0) > 0
            }
        }
        return false
    }

    private static func validBuildIdentifier(_ build: String) -> Bool {
        let bytes = Array(build.utf8)
        return (4...32).contains(bytes.count) && bytes.prefix(2).allSatisfy { (48...57).contains($0) } &&
            bytes.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }
}
