import Foundation

#if !DISABLE_REMOTECALL
/// Transitional native transport adapter. Lifecycle ordering and safety
/// locking remain in the manager until their state can move together.
nonisolated struct EagleRemoteCallFactory {
    func make(process: String, migbypass: Bool) -> RemoteCall? {
        RemoteCall(process: process, useMigFilterBypass: migbypass)
    }

    func lastError() -> String? {
        RemoteCall.lastInitError()
    }

    func wakeIfNeeded(
        session: RemoteCall,
        serviceName: String,
        framework: String?,
        process: String
    ) {
        if process.withCString({ proc_find_by_name($0) == 0 }) {
            wake_up_daemon(session, serviceName, framework)
            sleep(1)
        }
    }

    func transferKRWToLaunchd() -> Bool {
        transfer_krw_to_launchd()
    }
}
#endif
