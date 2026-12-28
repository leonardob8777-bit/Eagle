import Foundation

/// Transitional adapter for Eagle's existing DarkSword Prepare implementation.
/// The selector is Eagle-owned; native DarkSword execution lives in its engine adapter.
enum EagleLegacyDarkSwordRoute {
    nonisolated static let engineID = "darksword"

    static let candidate = EagleAccessCandidate { context in
        let assessment = eagleSupportAssessment(
            version: context.version,
            machine: context.machine,
            systemBuild: context.systemBuild
        )
        guard assessment.allowsPrepare else { return nil }

        let executionRoute = eaglePrepareExecutionRoute(
            version: context.version,
            machine: context.machine,
            systemBuild: context.systemBuild
        )
        let scope: EagleAccessScope = executionRoute == .a18KernelStageLab
            ? .kernelStageOnly : .fullPrepare
        return EagleAccessRoute(engineID: engineID, scope: scope)
    }
}

enum EagleAccessComposition {
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? {
        EagleAccessRouter.select(for: context, from: [
            EagleLegacyDarkSwordRoute.candidate,
            EagleLaraKernelRoute.candidate,
            EagleTerminusKernelRoute.candidate
        ])
    }
}
