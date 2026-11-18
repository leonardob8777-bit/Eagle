import Foundation

nonisolated struct EaglePasscodeBackupLocations {
    let currentDirectory: URL
    let legacyDirectory: URL

    static let live = EaglePasscodeBackupLocations(
        currentDirectory: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EaglePasscode", isDirectory: true)
            .appendingPathComponent("Originals", isDirectory: true),
        legacyDirectory: URL(
            fileURLWithPath: "/var/mobile/.DO-NOT-DELETE-lara/PasscodeThemes",
            isDirectory: true
        ).appendingPathComponent("Originals", isDirectory: true)
    )

    func currentURL(for targetPath: String) -> URL {
        currentDirectory.appendingPathComponent(backupFilename(for: targetPath))
    }

    func legacyURL(for targetPath: String) -> URL {
        legacyDirectory.appendingPathComponent(backupFilename(for: targetPath))
    }

    private func backupFilename(for targetPath: String) -> String {
        targetPath.replacingOccurrences(of: "/", with: "_")
    }
}
