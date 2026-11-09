import Foundation

#if !DISABLE_REMOTECALL
@MainActor
protocol EagleRemoteCallExclusiveHost: AnyObject, Sendable {
    var rcready: Bool { get set }
    var rcrunning: Bool { get set }
    var rcLastError: String? { get set }
    func logmsg(_ message: String)
}

/// Verifies ownership before touching the native session. A mismatched or
/// duplicate completion never releases another operation's reservation.
@MainActor
struct EagleRemoteCallExclusiveCoordinator {
    private let validator = EagleRemoteCallSessionValidator()

    func begin(
        label: String,
        expectedSession: RemoteCall,
        admission: EagleRemoteCallAdmission,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallExclusiveHost,
        isAppActive: Bool
    ) -> Bool {
        precondition(Thread.isMainThread)
        guard !admission.fileOperationInProgress else { return false }
        guard isAppActive else { return false }
        // Awaiting preparation yields the main actor. Another caller may have
        // replaced (and destroyed) that session before this caller resumes.
        // Compare identity before reading any native session properties.
        guard let session = store.session, session === expectedSession,
              host.rcready, admission.allowsExclusiveCall else {
            return false
        }
        if let issue = validator.issue(session, process: "SpringBoard") {
            host.rcLastError = issue
            host.rcready = false
            host.logmsg("remote call operation rejected: \(issue)")
            return false
        }
        guard store.beginExclusiveCall(label: label) else { return false }
        host.rcrunning = true
        host.logmsg("remote call operation started: \(label)")
        return true
    }

    func end(
        label: String,
        store: EagleRemoteCallSessionStore,
        host: any EagleRemoteCallExclusiveHost
    ) {
        precondition(Thread.isMainThread)
        switch store.endExclusiveCall(label: label) {
        case .notRunning:
            host.logmsg("ignored duplicate remote call completion: \(label)")
            return
        case .labelMismatch(let active):
            host.logmsg(
                "remote call completion label mismatch: " +
                "active=\(active ?? "none"), finishing=\(label)"
            )
            return
        case .finished:
            break
        }
        host.rcrunning = false
        host.logmsg("remote call operation finished: \(label)")
    }
}
#endif
