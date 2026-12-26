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
        guard !running, !restartRequired,
              let profile, profile.supportsMappedKernelIO,
              EagleAccessComposition.select(for: accessContext) ==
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
            failure = "Another native access or kernelcache operation is running."
            return
        }
        guard let attemptID = EagleTerminusAttemptJournal.begin(profile: profile) else {
            EagleKernelCacheOperation.finish(reservation)
            verified = false
            kernelBase = 0
            failure = "The Terminus attempt checkpoint could not be saved. The kernel check was not started."
            return
        }
        running = true
        verified = false
        failure = nil
        kernelBase = 0
        beginBackgroundTask()

        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Self.performProbe()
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
                self.verified = completedCleanly
                self.restartRequired = outcome.restartRequired || self.backgroundExpired
                let expiration = self.backgroundExpired
                    ? "Background time expired. Fully close and reopen Eagle before another check."
                    : nil
                self.failure = [outcome.failure, expiration]
                    .compactMap { $0 }.joined(separator: " ")
                if self.failure?.isEmpty == true { self.failure = nil }
                self.kernelBase = completedCleanly ? outcome.kernelBase : 0
                if !outcome.restartRequired {
                    EagleTerminusAttemptJournal.finish(
                        attemptID,
                        outcome: completedCleanly ? "verified-and-closed" :
                            (self.backgroundExpired ? "background-expired" : "failed-and-closed"),
                        detail: self.failure
                    )
                }
                if completedCleanly {
                    globallogger.log(String(format:
                        "(terminus) mapped kernel read/write verified and session closed; base 0x%llx",
                        outcome.kernelBase))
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

    nonisolated private static func performProbe() -> Outcome {
        // Reserve the same exclusive native gate used by full Prepare. A
        // regular operation lease permits parallel work and is insufficient
        // for Terminus's process-wide KRW state.
        let token = eagle_rc_lease_try_prepare(nil)
        guard token != 0 else {
            return Outcome(verified: false, restartRequired: false,
                           failure: "Native access is busy or unsafe.", kernelBase: 0)
        }
        guard eagle_rc_lease_old_closed(token),
              eagle_rc_lease_bind_worker(token) else {
            eagle_rc_lease_abort_prepare(token)
            return Outcome(verified: false, restartRequired: false,
                           failure: "Exclusive native access could not start.", kernelBase: 0)
        }

        var status = krw_init(nil)
        // Terminus can stage the exact kernel slide on its first cold run.
        if status == 1 { status = krw_init(nil) }
        var error: String?
        var base: UInt64 = 0
        if status != 0 {
            error = "Initialization returned \(status): \(krw_last_error())"
        } else if !krw_is_ready() {
            error = "Initialization returned without a ready kernel session."
        } else {
            let info = krw_info()
            let mappedIO: UInt64 = (1 << 5) | (1 << 6)
            if info.kernelBase == 0 ||
                (info.capabilities & mappedIO) != mappedIO {
                error = "The active profile did not provide mapped kernel read and write."
            } else {
                base = info.kernelBase
                let proof = krw_run_probe()
                if proof != 0 {
                    error = "Read/write/restore proof returned \(proof): \(krw_last_error())"
                }
            }
        }

        let cleanup = krw_deinit()
        eagle_rc_lease_unbind_worker(token)
        if cleanup != 0 {
            // After worker entry, abort poisons the global gate. No other
            // native work may run with uncertain Terminus cleanup state.
            eagle_rc_lease_abort_prepare(token)
            let detail = "Session cleanup returned \(cleanup): \(krw_last_error())"
            return Outcome(verified: false, restartRequired: true,
                           failure: error.map { "\($0) \(detail)" } ?? detail,
                           kernelBase: 0)
        }
        guard eagle_rc_lease_finish_prepare(token) else {
            return Outcome(verified: false, restartRequired: true,
                           failure: "Exclusive native access could not close. Reopen Eagle.",
                           kernelBase: 0)
        }
        return Outcome(verified: error == nil, restartRequired: false,
                       failure: error, kernelBase: base)
    }
}
