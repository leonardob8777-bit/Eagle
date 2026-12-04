import Foundation

/// Snapshot of the serialized RemoteCall lifecycle. This is a decision
/// model; the manager still owns the live session and updates the fields.
nonisolated struct EagleRemoteCallAdmission {
    let fileOperationInProgress: Bool
    let remoteRunning: Bool
    let freshSessionInFlight: Bool
    let nativeCallInFlight: Bool
    let safetyLocked: Bool

    var allowsPrepare: Bool {
        !remoteRunning && !freshSessionInFlight &&
        !nativeCallInFlight && !safetyLocked
    }

    var allowsFreshSession: Bool {
        !fileOperationInProgress && !freshSessionInFlight &&
        !remoteRunning && !nativeCallInFlight
    }

    var allowsExclusiveCall: Bool {
        !fileOperationInProgress && !remoteRunning &&
        !nativeCallInFlight && !safetyLocked
    }

    var allowsDestroy: Bool {
        !remoteRunning && !freshSessionInFlight &&
        !nativeCallInFlight && !safetyLocked
    }

    var allowsPersistenceTransfer: Bool {
        !fileOperationInProgress && !remoteRunning &&
        !freshSessionInFlight && !nativeCallInFlight && !safetyLocked
    }
}
