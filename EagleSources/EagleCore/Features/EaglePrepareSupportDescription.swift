import Foundation

/// A report label for Prepare admission. Product status and permission to run
/// Prepare differ for unverified iOS 16 tuples and the private kernel-stage lab.
enum EaglePrepareSupportDescription {
    static func text(_ support: EagleSupportAssessment, simulator: Bool) -> String {
        if simulator { return "unavailable [simulator]" }

        let admission: String
        if !support.allowsPrepare {
            admission = "unavailable"
        } else if support.reason == .iphone16IOS185KernelStageLab {
            admission = "kernel-stage-only"
        } else {
            admission = support.status.rawValue
        }
        return "\(admission) [\(support.reason.rawValue)]"
    }
}
