import Foundation

/// Feature boundary for OTA configuration readback and the existing native action.
nonisolated struct EagleOTASettingsAccess: Sendable {
    let readConfiguration: @Sendable () -> EagleLaunchdConfigurationState?
    let setDisabled: @Sendable (Bool) -> Bool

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
