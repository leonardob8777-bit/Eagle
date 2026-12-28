import Foundation

/// Choose once on the manager actor before the screen dispatches a worker.
/// Unknown or incomplete providers remain unavailable; they cannot borrow DS.
extension EagleOTASettingsAccess {
    @MainActor static func selected(manager: EagleAccessManager) -> Self {
        if manager.preparedEngineIdentifier == "darksword" { return .live }
        let isLara = manager.preparedEngineIdentifier == "lara"
        guard isLara, let snapshot = manager.laraLaunchdConfigurationSnapshot() else {
            return Self(readConfiguration: { nil }, setDisabled: { _ in false },
                        usesLaraConfigurationFiles: isLara)
        }
        return Self(
            readConfiguration: {
                snapshot.readConfiguration(labels: EagleLaunchdConfigurationFileTransaction.otaLabels)
            },
            setDisabled: {
                snapshot.setDisabled($0, labels: EagleLaunchdConfigurationFileTransaction.otaLabels)
            },
            usesLaraConfigurationFiles: true
        )
    }
}

extension EagleScreenTimeSettingsAccess {
    @MainActor static func selected(manager: EagleAccessManager) -> Self {
        if manager.preparedEngineIdentifier == "darksword" { return .live }
        let isLara = manager.preparedEngineIdentifier == "lara"
        guard isLara, let snapshot = manager.laraLaunchdConfigurationSnapshot() else {
            return Self(
                readConfiguration: { nil }, readBackupState: { .unavailable },
                disable: { _, _, _, _ in false }, enable: { false },
                usesLaraConfigurationFiles: isLara
            )
        }
        return Self(
            readConfiguration: {
                snapshot.readConfiguration(labels:
                    Array(EagleLaunchdConfigurationFileTransaction.screenTimeLabels.prefix(2)))
            },
            readBackupState: { snapshot.readBackupState() },
            disable: { agent, usage, homed, family in
                let flags = [agent, usage, homed, family]
                let labels = zip(EagleLaunchdConfigurationFileTransaction.screenTimeLabels, flags)
                    .compactMap { $0.1 ? $0.0 : nil }
                return snapshot.setDisabled(true, labels: labels)
            },
            enable: {
                snapshot.setDisabled(false,
                    labels: EagleLaunchdConfigurationFileTransaction.screenTimeLabels)
            },
            usesLaraConfigurationFiles: true
        )
    }
}
