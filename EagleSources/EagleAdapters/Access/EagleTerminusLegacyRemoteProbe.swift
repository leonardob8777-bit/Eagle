import Combine
import Foundation
import UIKit

/// An isolated SpringBoard transport proof for the one exact legacy
/// RemoteCall route in Terminus. It does not publish Prepare or Apply flags.
@MainActor
final class EagleTerminusLegacyRemoteProbe: ObservableObject {
    static let shared = EagleTerminusLegacyRemoteProbe()

    @Published private(set) var running = false
    @Published private(set) var verified = false
    @Published private(set) var restartRequired = false
    @Published private(set) var failure: String?
    @Published private(set) var resultSummary: String?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundExpired = false
    private var activeRunID: UUID?

    private init() {}

    var isExactCandidate: Bool {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        return EagleTerminusProfile.resolve(for: context) == .iPhone12_8_24B156
    }

    func run() {
        guard isExactCandidate, !running, !restartRequired,
              !EagleTerminusKernelProbe.shared.running else { return }
        guard !EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot(kind: .remote) else {
            restartRequired = true
            failure = "A previous Terminus SpringBoard test did not confirm cleanup on this boot. Reboot before retrying."
            return
        }
        guard let attemptID = EagleTerminusAttemptJournal.begin(
            profile: .iPhone12_8_24B156, kind: .remote
        ) else {
            failure = "The SpringBoard test checkpoint could not be saved. No native work started."
            return
        }
        running = true
        verified = false
        failure = nil
        resultSummary = nil
        beginBackgroundTask()

        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Self.perform(attemptID: attemptID)
            DispatchQueue.main.async {
                self.activeRunID = nil
                self.endBackgroundTask()
                self.running = false
                self.verified = outcome.verified && !self.backgroundExpired
                self.restartRequired = outcome.restartRequired || self.backgroundExpired
                self.resultSummary = outcome.summary
                self.failure = outcome.failure ?? (self.backgroundExpired
                    ? "The test exceeded background time. Fully close Eagle before retrying."
                    : nil)
                if !outcome.cleanupUncertain {
                    EagleTerminusAttemptJournal.finish(
                        attemptID,
                        outcome: self.verified ? "remote-proof-verified-and-closed" :
                            (self.backgroundExpired ? "background-expired-and-closed" :
                                "remote-proof-failed-and-closed"),
                        detail: outcome.summary,
                        kind: .remote
                    )
                }
                globallogger.log("(terminus-remote) \(outcome.summary)")
            }
        }
    }

    private struct Outcome: Sendable {
        let verified: Bool
        let cleanupUncertain: Bool
        let restartRequired: Bool
        let summary: String
        let failure: String?
    }

    nonisolated private static func perform(attemptID: String) -> Outcome {
        EagleTerminusAttemptJournal.mark(
            attemptID, stage: "starting-kernel-session", kind: .remote
        )
        let start = EagleTerminusKernelSession.shared.start()
        guard case .success(let kernelInfo) = start else {
            let blockedByPreviousAttempt: Bool
            if case .failure(.quarantined) = start {
                blockedByPreviousAttempt = true
            } else {
                blockedByPreviousAttempt = false
            }
            return Outcome(
                verified: false, cleanupUncertain: false,
                restartRequired: blockedByPreviousAttempt,
                summary: "Terminus KRW session did not start: \(start)",
                failure: "Terminus kernel access was unavailable. Share the diagnostic report."
            )
        }
        let mappedIO: UInt64 = (1 << 5) | (1 << 6)
        guard kernelInfo.capabilities & mappedIO == mappedIO,
              kernelInfo.mappedIOVerified else {
            let stopped = stopKernelSession()
            let clean = { if case .success = stopped { return true }; return false }()
            return Outcome(
                verified: false, cleanupUncertain: !clean,
                restartRequired: !clean,
                summary: String(format:
                    "KRW capabilities 0x%llx mappedIOVerified=%d; stop=%@",
                    kernelInfo.capabilities, kernelInfo.mappedIOVerified ? 1 : 0,
                    String(describing: stopped)),
                failure: "This profile did not verify mapped kernel access."
            )
        }

        EagleTerminusAttemptJournal.mark(
            attemptID, stage: "self-identity-running", kind: .remote
        )
        let identity = EagleTerminusReadOwnProcTask()
        let identityStage = String(cString: identity.stage)
        let identitySummary = "selfIdentityStatus=\(identity.status) " +
            "selfIdentityStage=\(identityStage) selfIdentityReads=\(identity.readCount)"
        guard identity.status == EagleTerminusSelfIdentityOK else {
            let stopped = stopKernelSession()
            let clean = { if case .success = stopped { return true }; return false }()
            return Outcome(
                verified: false, cleanupUncertain: !clean,
                restartRequired: !clean,
                summary: "\(identitySummary) kernelStop=\(stopped)",
                failure: "Terminus could not verify its own proc/task chain. Share the diagnostic report."
            )
        }
        EagleTerminusAttemptJournal.mark(
            attemptID, stage: "self-identity-verified", kind: .remote
        )

        EagleTerminusAttemptJournal.mark(
            attemptID, stage: "springboard-proof-running", kind: .remote
        )
        // Begin, every call/read and End execute synchronously on this same
        // worker. The native proof does not mutate any visible view.
        let proof = EagleTerminusLegacyRemoteRunProof()
        let stageName = proofStageName(proof.stage)
        EagleTerminusAttemptJournal.mark(
            attemptID, stage: "springboard-proof-returned-\(stageName)", kind: .remote
        )

        let stopped = stopKernelSession()
        let kernelClosed = { if case .success = stopped { return true }; return false }()
        if kernelClosed {
            EagleTerminusAttemptJournal.mark(
                attemptID, stage: "kernel-session-closed", kind: .remote
            )
        }
        let nativePassed = proof.status == 0 && proof.stage == 8 &&
            proof.zeroReturnVerified && proof.nonzeroReadVerified &&
            proof.zeroReadVerified && proof.cleanupConfirmed
        let summary = "\(identitySummary) SpringBoard PID=\(proof.springBoardPID) stage=\(stageName) " +
            "status=\(proof.status) budgetExpired=\(proof.budgetExpired) " +
            "zeroReturn=\(proof.zeroReturnVerified) " +
            "nonzeroRead=\(proof.nonzeroReadVerified) zeroRead=\(proof.zeroReadVerified) " +
            "remoteClosed=\(proof.cleanupConfirmed) kernelStop=\(stopped)"
        let verified = nativePassed && kernelClosed
        let uncertain = (proof.status == 7 && !proof.cleanupConfirmed) || !kernelClosed
        return Outcome(
            verified: verified,
            cleanupUncertain: uncertain,
            restartRequired: uncertain,
            summary: summary,
            failure: verified ? nil : "Terminus SpringBoard transport was not verified. Share the diagnostic report."
        )
    }

    nonisolated private static func proofStageName(_ code: Int32) -> String {
        let names = ["begin", "pid", "allocation", "zero-return", "nonzero-read",
                     "zero-read", "free", "end", "complete"]
        return names.indices.contains(Int(code)) ? names[Int(code)] : "unknown-\(code)"
    }

    nonisolated private static func stopKernelSession()
        -> Result<Void, EagleTerminusKernelSessionError> {
        for attempt in 0..<10 {
            let result = EagleTerminusKernelSession.shared.stop()
            if case .failure(.busy) = result, attempt < 9 {
                // Passive report preflight can hold a brief native operation
                // lease. Wait for it to leave before judging cleanup unsafe.
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            if case .failure = result {
                // A remote proof that cannot close its KRW owner must not
                // leave the native gate available for unrelated operations.
                eagle_rc_lease_quarantine()
            }
            return result
        }
        eagle_rc_lease_quarantine()
        return .failure(.busy)
    }

    private func beginBackgroundTask() {
        backgroundExpired = false
        let runID = UUID()
        activeRunID = runID
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Terminus SpringBoard transport check"
        ) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.running, self.activeRunID == runID else { return }
                self.backgroundExpired = true
                self.failure = "Background time expired during the SpringBoard test. Keep Eagle open until cleanup finishes."
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
