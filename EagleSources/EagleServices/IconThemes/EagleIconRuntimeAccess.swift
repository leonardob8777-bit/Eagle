import Foundation

/// Readiness and session requests used by the icon feature. The current
/// engine retains ownership of admission, quarantine and native execution.
@MainActor
final class EagleIconRuntimeAccess {
    typealias Completion = (RemoteCall?, String?) -> Void

    private let prepared: () -> Bool
    private let sandboxReady: () -> Bool
    private let recordDiagnostic: (String) -> Void
    private let quarantineSession: (String) -> Void
    private let beginSession: (String, RemoteCall) -> Bool
    private let endSession: (String) -> Void
    private let prepare: (String, TimeInterval, @escaping Completion) -> Void

    var isPrepared: Bool { prepared() }
    var isSandboxReady: Bool { sandboxReady() }

    init(
        prepared: @escaping () -> Bool,
        sandboxReady: @escaping () -> Bool,
        record: @escaping (String) -> Void,
        quarantine: @escaping (String) -> Void,
        beginExclusive: @escaping (String, RemoteCall) -> Bool,
        endExclusive: @escaping (String) -> Void,
        prepareSession: @escaping (String, TimeInterval, @escaping Completion) -> Void
    ) {
        self.prepared = prepared
        self.sandboxReady = sandboxReady
        self.recordDiagnostic = record
        self.quarantineSession = quarantine
        self.beginSession = beginExclusive
        self.endSession = endExclusive
        self.prepare = prepareSession
    }

    func record(_ message: String) {
        recordDiagnostic(message)
    }

    // Preserve inline delivery on main and one main-queue handoff from
    // background work before entering the actor-isolated callback.
    nonisolated func quarantine(reason: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.quarantineSession(reason)
            }
            return
        }
        MainActor.assumeIsolated {
            quarantineSession(reason)
        }
    }

    func beginExclusive(label: String, expectedSession: RemoteCall) -> Bool {
        beginSession(label, expectedSession)
    }

    func endExclusive(label: String) {
        endSession(label)
    }

    func prepareSession(process: String, timeout: TimeInterval, completion: @escaping Completion) {
        prepare(process, timeout, completion)
    }
}
