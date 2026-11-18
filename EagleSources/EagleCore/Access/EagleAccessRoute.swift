import Foundation

/// Eagle owns access routing. A route describes what an engine may attempt;
/// it does not claim that the attempt succeeded on a device.
struct EagleAccessContext {
    let version: OperatingSystemVersion
    let machine: String
    let systemBuild: String?
}

enum EagleAccessScope: Equatable {
    case fullPrepare
    case kernelStageOnly
}

struct EagleAccessRoute: Equatable {
    let engineID: String
    let scope: EagleAccessScope
}

struct EagleAccessCandidate {
    let resolve: (EagleAccessContext) -> EagleAccessRoute?
}

enum EagleAccessRouter {
    /// Candidate order is explicit. A later motor can only be selected after its
    /// own compatibility predicate admits the exact device and OS build.
    static func select(
        for context: EagleAccessContext,
        from candidates: [EagleAccessCandidate]
    ) -> EagleAccessRoute? {
        for candidate in candidates {
            if let route = candidate.resolve(context) { return route }
        }
        return nil
    }
}
