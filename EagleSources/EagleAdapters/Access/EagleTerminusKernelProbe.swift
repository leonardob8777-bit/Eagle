import Combine
import Foundation
import UIKit

/// A separate, bounded Terminus check. It never publishes Eagle's full
/// Prepare flags or leaves a kernel session open for unrelated features.
@MainActor
final class EagleTerminusKernelProbe: ObservableObject {
    static let shared = EagleTerminusKernelProbe()

    @Published private(set) var running = false
    @Published private(set) var verified = false
    @Published private(set) var restartRequired = false
    @Published private(set) var failure: String?
    @Published private(set) var kernelBase: UInt64 = 0
    @Published private(set) var capabilityReport: String?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundExpired = false
    private var activeRunID: UUID?

    private var accessContext: EagleAccessContext {
        EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(),
            systemBuild: eagleSystemBuild()
        )
    }

    var profile: EagleTerminusProfile? {
        EagleTerminusProfile.resolve(for: accessContext)
    }

    func run() {
        let context = accessContext
        let exactProfile = EagleTerminusProfile.resolve(for: context)
        guard !running, !restartRequired,
              EagleAccessComposition.select(for: context) ==
                EagleAccessRoute(engineID: EagleTerminusKernelRoute.engineID,
                                 scope: .kernelStageOnly) else { return }
        guard !EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot() else {
            restartRequired = true
            failure = "A previous Terminus check did not confirm cleanup on this boot. Reboot before retrying."
            return
        }
        guard let reservation = EagleKernelCacheOperation.tryBegin() else {
            verified = false
            kernelBase = 0
            capabilityReport = nil
            failure = "Another native access or kernelcache operation is running."
            return
        }
        guard let attemptID = EagleTerminusAttemptJournal.begin(context: context) else {
            EagleKernelCacheOperation.finish(reservation)
            verified = false
            kernelBase = 0
            capabilityReport = nil
            failure = "The Terminus attempt checkpoint could not be saved. The kernel check was not started."
            return
        }
        running = true
        verified = false
        failure = nil
        kernelBase = 0
        capabilityReport = nil
        beginBackgroundTask()

        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Self.performProbe(hasExactProfile: exactProfile != nil)
            DispatchQueue.main.async {
                self.activeRunID = nil
                // An uncertain native teardown owns this reservation until
                // process exit, so no cache/Prepare worker can start behind it.
                if !outcome.restartRequired {
                    EagleKernelCacheOperation.finish(reservation)
                }
                self.endBackgroundTask()
                self.running = false
                let completedCleanly = outcome.verified && !self.backgroundExpired
                let reportedCleanly = outcome.capabilityReport != nil &&
                    outcome.failure == nil && !self.backgroundExpired
                self.verified = completedCleanly
                self.restartRequired = outcome.restartRequired || self.backgroundExpired
                let expiration = self.backgroundExpired
                    ? "Background time expired. Fully close and reopen Eagle before another check."
                    : nil
                self.failure = [outcome.failure, expiration]
                    .compactMap { $0 }.joined(separator: " ")
                if self.failure?.isEmpty == true { self.failure = nil }
                self.kernelBase = (completedCleanly || reportedCleanly)
                    ? outcome.kernelBase : 0
                self.capabilityReport = reportedCleanly
                    ? outcome.capabilityReport : nil
                if !outcome.restartRequired {
                    let journalOutcome: String
                    if completedCleanly {
                        journalOutcome = "verified-and-closed"
                    } else if reportedCleanly {
                        journalOutcome = "capabilities-only-and-closed"
                    } else if self.backgroundExpired {
                        journalOutcome = "background-expired"
                    } else if exactProfile == nil,
                              let status = outcome.nativeInitStatus, status != 0 {
                        journalOutcome = "unprofiled-native-rejected-and-closed"
                    } else {
                        journalOutcome = "failed-and-closed"
                    }
                    EagleTerminusAttemptJournal.finish(
                        attemptID,
                        outcome: journalOutcome,
                        detail: self.failure ?? self.capabilityReport
                    )
                }
                if completedCleanly {
                    globallogger.log(String(format:
                        "(terminus) mapped kernel read/write verified and session closed; base 0x%llx",
                        outcome.kernelBase))
                } else if let report = self.capabilityReport {
                    globallogger.log("(terminus) \(report)")
                } else if let failure = self.failure {
                    globallogger.log("(terminus) kernel check failed: \(failure)")
                }
            }
        }
    }

    private struct Outcome: Sendable {
        let verified: Bool
        let restartRequired: Bool
        let failure: String?
        let kernelBase: UInt64
        let capabilityReport: String?
        let nativeInitStatus: Int?
    }

    private func beginBackgroundTask() {
        backgroundExpired = false
        let runID = UUID()
        activeRunID = runID
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Terminus kernel check"
        ) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.running, self.activeRunID == runID else { return }
                self.backgroundExpired = true
                self.failure = "Background time expired during the kernel check. Keep Eagle open until cleanup finishes."
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    nonisolated private static func performProbe(hasExactProfile: Bool) -> Outcome {
        // Reserve the same exclusive native gate used by full Prepare. A
        // regular operation lease permits parallel work and is insufficient
        // for Terminus's process-wide KRW state.
        let token = eagle_rc_lease_try_prepare(nil)
        guard token != 0 else {
            return Outcome(verified: false, restartRequired: false,
                           failure: "Native access is busy or unsafe.", kernelBase: 0,
                           capabilityReport: nil, nativeInitStatus: nil)
        }
        guard eagle_rc_lease_old_closed(token),
              eagle_rc_lease_bind_worker(token) else {
            eagle_rc_lease_abort_prepare(token)
            return Outcome(verified: false, restartRequired: true,
                           failure: "Exclusive native access could not start safely. Reboot before another native attempt.", kernelBase: 0,
                           capabilityReport: nil, nativeInitStatus: nil)
        }

        var status = krw_init(nil)
        // Terminus can stage the exact kernel slide on its first cold run.
        if status == 1 { status = krw_init(nil) }
        var error: String?
        var base: UInt64 = 0
        var capabilityReport: String?
        var proofPassed = false
        var scratchRestoreUncertain = false
        if status != 0 {
            let rejection = krw_last_error()
            error = hasExactProfile
                ? "Initialization returned \(status): \(rejection)"
                : "Terminus rejected this unprofiled target (\(status)): \(rejection). Kernel access was not attempted."
        } else if !krw_is_ready() {
            error = "Initialization returned without a ready kernel session."
        } else {
            let info = krw_info()
            let mappedIO: UInt64 = (1 << 5) | (1 << 6)
            base = info.kernelBase
            if !hasExactProfile {
                capabilityReport = String(format:
                    "Terminus initialized an unlisted target; runtime capabilities 0x%llx. Mapped read/write proof was skipped because the pinned upstream table has no exact profile. No Eagle effects were activated.",
                    info.capabilities)
            } else if (info.capabilities & mappedIO) != mappedIO {
                capabilityReport = String(format:
                    "Profile initialized; runtime capabilities 0x%llx. Mapped kernel read/write is unavailable on this build. No Eagle effects were activated.",
                    info.capabilities)
            } else if info.kernelBase == 0 {
                error = "The kernel base was unavailable after initialization."
            } else {
                let proof = krw_run_probe()
                if proof != 0 {
                    // The proof includes a scratch write and restore. A
                    // failure cannot establish that the original value was
                    // restored, even if transport teardown succeeds.
                    scratchRestoreUncertain = true
                    error = "Read/write/restore proof returned \(proof): \(krw_last_error())"
                } else {
                    proofPassed = true
                    capabilityReport = String(format:
                        "Runtime capabilities 0x%llx; mapped read/write/restore proof passed.",
                        info.capabilities)
                }
            }
        }

        let cleanup = krw_deinit()
        eagle_rc_lease_unbind_worker(token)
        if cleanup != 0 || scratchRestoreUncertain {
            // After worker entry, abort poisons the global gate. No other
            // native work may run with uncertain scratch or cleanup state.
            eagle_rc_lease_abort_prepare(token)
            let detail = cleanup != 0
                ? "Session cleanup returned \(cleanup): \(krw_last_error())"
                : "Scratch restoration was not verified; reboot before another native attempt."
            return Outcome(verified: false, restartRequired: true,
                           failure: error.map { "\($0) \(detail)" } ?? detail,
                           kernelBase: 0, capabilityReport: nil,
                           nativeInitStatus: Int(status))
        }
        guard eagle_rc_lease_finish_prepare(token) else {
            return Outcome(verified: false, restartRequired: true,
                           failure: "Exclusive native access could not close. Reopen Eagle.",
                           kernelBase: 0, capabilityReport: nil,
                           nativeInitStatus: Int(status))
        }
        return Outcome(verified: error == nil && proofPassed,
                       restartRequired: false, failure: error, kernelBase: base,
                       capabilityReport: capabilityReport,
                       nativeInitStatus: Int(status))
    }
}
