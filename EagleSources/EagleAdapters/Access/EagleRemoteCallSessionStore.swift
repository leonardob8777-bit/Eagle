import Foundation

struct EagleRemoteCallDaemonRequest {
    let serviceName: String
    let framework: String?
    let process: String
    let migbypass: Bool
    let completion: ((RemoteCall?) -> Void)?
}

enum EagleRemoteCallExclusiveEnd: Equatable {
    case finished
    case notRunning
    case labelMismatch(active: String?)
}

/// Owns the live RemoteCall object and its serialized lifecycle state.
/// UI-facing readiness and error values remain in the manager while callers
/// migrate, but the manager no longer stores or independently sequences the
/// native transport.
@MainActor
final class EagleRemoteCallSessionStore {
    private(set) var session: RemoteCall?
    // Failed native teardown may leave exception ports attached. Retain such
    // objects until process exit without exposing them as callable sessions.
    private(set) var quarantinedSessions: [RemoteCall] = []
    private(set) var generation: UInt64 = 0
    private(set) var freshSessionInFlight = false
    private(set) var nativeCallInFlight = false
    private(set) var nativeCallLabel: String?
    private(set) var daemonRunning = false
    private var daemonQueue: [EagleRemoteCallDaemonRequest] = []
    private var freshSessionCancellation: ((String) -> Void)?

    @discardableResult
    func advanceGeneration() -> UInt64 {
        generation &+= 1
        return generation
    }

    func isCurrent(generation candidate: UInt64) -> Bool {
        generation == candidate
    }

    func replaceSession(_ replacement: RemoteCall?) {
        session = replacement
    }

    func retainQuarantinedSession(_ failed: RemoteCall) {
        if !quarantinedSessions.contains(where: { $0 === failed }) {
            quarantinedSessions.append(failed)
        }
    }

    @discardableResult
    func detachSession() -> RemoteCall? {
        let detached = session
        session = nil
        return detached
    }

    func resetTransientLifecycle() {
        freshSessionInFlight = false
        freshSessionCancellation = nil
        nativeCallInFlight = false
        nativeCallLabel = nil
    }

    func beginFreshSession() {
        precondition(!freshSessionInFlight)
        freshSessionInFlight = true
    }

    func endFreshSession() {
        freshSessionInFlight = false
        freshSessionCancellation = nil
    }

    func registerFreshSessionCancellation(_ cancellation: @escaping (String) -> Void) {
        precondition(freshSessionInFlight && freshSessionCancellation == nil)
        freshSessionCancellation = cancellation
    }

    /// Detach before publishing cancellation: the callback may synchronously
    /// reenter the facade, but must never be delivered for another attempt.
    func takeFreshSessionCancellation() -> ((String) -> Void)? {
        let cancellation = freshSessionCancellation
        freshSessionCancellation = nil
        return cancellation
    }

    func beginExclusiveCall(label: String) -> Bool {
        guard !nativeCallInFlight else { return false }
        nativeCallInFlight = true
        nativeCallLabel = label
        return true
    }

    func endExclusiveCall(label: String) -> EagleRemoteCallExclusiveEnd {
        guard nativeCallInFlight else { return .notRunning }
        guard nativeCallLabel == label else {
            return .labelMismatch(active: nativeCallLabel)
        }
        nativeCallInFlight = false
        nativeCallLabel = nil
        return .finished
    }

    func beginDaemon() {
        precondition(!daemonRunning)
        daemonRunning = true
    }

    func endDaemon() {
        daemonRunning = false
    }

    func enqueueDaemon(_ request: EagleRemoteCallDaemonRequest) {
        daemonQueue.append(request)
    }

    func dequeueDaemon() -> EagleRemoteCallDaemonRequest? {
        guard !daemonQueue.isEmpty else { return nil }
        return daemonQueue.removeFirst()
    }
}
