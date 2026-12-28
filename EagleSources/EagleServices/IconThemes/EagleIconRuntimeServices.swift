import Foundation

/// App composition for the icon feature's existing manager operations.
@MainActor
enum EagleIconRuntimeServices {
    static let live = legacy(manager: EagleAccessManager.shared)

    static func legacy(manager: EagleAccessManager) -> EagleIconRuntimeAccess {
        EagleIconRuntimeAccess(
            prepared: { manager.hasPreparedRemoteCallBackend },
            sandboxReady: { manager.sbxready },
            record: { message in
                manager.log += message + "\n"
                globallogger.log(message)
            },
            quarantine: { manager.quarantineRemoteCall(reason: $0) },
            beginExclusive: { manager.beginExclusiveRemoteCall(label: $0, expectedSession: $1) },
            endExclusive: { manager.endExclusiveRemoteCall(label: $0) },
            prepareSession: { process, timeout, completion in
                manager.prepareFreshRemoteCall(process: process, timeout: timeout, completion: completion)
            }
        )
    }
}
