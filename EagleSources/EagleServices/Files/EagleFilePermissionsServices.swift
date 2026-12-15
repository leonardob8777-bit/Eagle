import Foundation

/// No engine capability means permission mutations remain unavailable.
private nonisolated struct EagleUnavailableFilePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool { false }
    func changeMode(path: String, mode: UInt16) -> Bool { false }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool { false }
}

/// Resolve the permission adapter from the engine selected by Prepare.
@MainActor
enum EagleFilePermissionsServices {
    static var live: any EagleFilePermissionsAccess {
        EagleAccessManager.shared.filePermissionsAccess ?? EagleUnavailableFilePermissions()
    }
}
