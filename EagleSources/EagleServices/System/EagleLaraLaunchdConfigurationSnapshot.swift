import Foundation

/// Captured on the manager's actor before dispatching work. A replacement
/// Prepare invalidates this native generation before any old snapshot can run.
nonisolated struct EagleLaraLaunchdConfigurationSnapshot: Sendable {
    let engine: any EaglePrepareEngine
    let nativeGeneration: UInt64
    let begin: @Sendable (UInt64) -> Bool
    let end: @Sendable () -> Void
    let backup: EagleLaunchdConfigurationBackup

    private func withSession<T>(unavailable: T, _ operation: () -> T) -> T {
        guard begin(nativeGeneration) else { return unavailable }
        defer { end() }
        return EagleVFSOperationGate.withLock {
            guard engine.identifier == "lara",
                  let compatibility = engine as? any EaglePrepareCompatibilityAccess,
                  compatibility.verifyCompatibilityData(), engine.verifyVFS(returnCode: 0)
            else { return unavailable }
            return operation()
        }
    }

    private func readComplete() -> Data? {
        let path = EagleLaunchdConfigurationFileTransaction.targetPath
        let size = engine.fileSize(path: path)
        guard size > 0, size <= EagleLaunchdConfigurationFileTransaction.maximumBytes,
              let data = engine.readFile(path: path, maxSize: Int(size)),
              data.count == size, engine.fileSize(path: path) == size else { return nil }
        return data
    }

    func readConfiguration(labels: [String]) -> EagleLaunchdConfigurationState? {
        withSession(unavailable: nil) {
            guard let data = readComplete() else { return nil }
            return EagleLaunchdConfigurationFileTransaction.configuration(data, labels: labels)
        }
    }

    func readBackupState() -> EagleFileExistenceState {
        withSession(unavailable: .unavailable) { backup.state() }
    }

    func setDisabled(_ disabled: Bool, labels: [String]) -> Bool {
        withSession(unavailable: false) {
            EagleVFSOperationGate.withMutation {
                let outcome = EagleLaunchdConfigurationFileTransaction.apply(
                    labels: labels, disabled: disabled,
                    io: .init(
                        readComplete: { readComplete() },
                        writeComplete: {
                            engine.writeFile(
                                path: EagleLaunchdConfigurationFileTransaction.targetPath, data: $0
                            )
                        },
                        persistBackup: { backup.persist($0) }
                    )
                )
                print("(lara launchd) configuration transaction: \(outcome); reboot required after a verified change")
                return outcome.succeeded
            }
        }
    }
}
