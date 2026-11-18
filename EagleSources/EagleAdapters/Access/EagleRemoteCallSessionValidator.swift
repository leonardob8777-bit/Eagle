import Foundation

#if !DISABLE_REMOTECALL
/// Validates the live transport against the target process before reuse.
/// A stored session alone is never evidence that SpringBoard is still safe
/// to call.
nonisolated struct EagleRemoteCallSessionValidator {
    func issue(_ session: RemoteCall?, process: String) -> String? {
        guard let session else {
            return "missing \(process) RemoteCall object"
        }
        guard session.isHealthy else {
            return session.lastError?.isEmpty == false
                ? session.lastError
                : "\(process) RemoteCall is unhealthy"
        }
        guard !session.lastCallTimedOut else {
            return "\(process) RemoteCall timed out"
        }
        guard session.pid > 0 else {
            return "\(process) RemoteCall has no verified pid"
        }

        let currentPID = process.withCString { pointer in
            Int32(find_process_pid(pointer))
        }
        guard currentPID > 0 else {
            return "\(process) is not running"
        }
        guard currentPID == session.pid else {
            return "\(process) pid changed from \(session.pid) to \(currentPID)"
        }
        return nil
    }
}
#endif
