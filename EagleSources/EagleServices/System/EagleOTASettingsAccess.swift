import Foundation

/// Feature boundary for OTA configuration readback and the existing native action.
nonisolated struct EagleOTASettingsAccess: Sendable {
    let readConfiguration: @Sendable () -> EagleLaunchdConfigurationState?
    let setDisabled: @Sendable (Bool) -> Bool
    let usesLaraConfigurationFiles: Bool

    init(
        readConfiguration: @escaping @Sendable () -> EagleLaunchdConfigurationState?,
        setDisabled: @escaping @Sendable (Bool) -> Bool,
        usesLaraConfigurationFiles: Bool = false
    ) {
        self.readConfiguration = readConfiguration
        self.setDisabled = setDisabled
        self.usesLaraConfigurationFiles = usesLaraConfigurationFiles
    }

    static let live = EagleOTASettingsAccess(
        readConfiguration: {
            EagleLaunchdConfigurationReader.read(labels: [
                "com.apple.mobile.softwareupdated",
                "com.apple.OTATaskingAgent",
                "com.apple.softwareupdateservicesd",
                "com.apple.mobile.NRDUpdated",
            ])
        },
        setDisabled: { disabled in ota_set_disabled(disabled) }
    )
}
