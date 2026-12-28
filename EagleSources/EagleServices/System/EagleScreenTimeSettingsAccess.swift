import Foundation

/// Feature boundary for Screen Time readback and the existing native actions.
nonisolated struct EagleScreenTimeSettingsAccess: Sendable {
    let readConfiguration: @Sendable () -> EagleLaunchdConfigurationState?
    let readBackupState: @Sendable () -> EagleFileExistenceState
    let disable: @Sendable (_ agent: Bool, _ usage: Bool, _ homed: Bool, _ family: Bool) -> Bool
    let enable: @Sendable () -> Bool
    let usesLaraConfigurationFiles: Bool

    init(
        readConfiguration: @escaping @Sendable () -> EagleLaunchdConfigurationState?,
        readBackupState: @escaping @Sendable () -> EagleFileExistenceState,
        disable: @escaping @Sendable (Bool, Bool, Bool, Bool) -> Bool,
        enable: @escaping @Sendable () -> Bool,
        usesLaraConfigurationFiles: Bool = false
    ) {
        self.readConfiguration = readConfiguration
        self.readBackupState = readBackupState
        self.disable = disable
        self.enable = enable
        self.usesLaraConfigurationFiles = usesLaraConfigurationFiles
    }

    static let live = EagleScreenTimeSettingsAccess(
        readConfiguration: {
            EagleLaunchdConfigurationReader.read(labels: [
                "com.apple.ScreenTimeAgent",
                "com.apple.UsageTrackingAgent",
            ])
        },
        readBackupState: {
            EagleLaunchdConfigurationReader.fileExistence(
                atPath: "/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist.bak"
            )
        },
        disable: { agent, usage, homed, family in
            screentime_disable(agent, usage, homed, family)
        },
        enable: { screentime_enable() }
    )
}
