import Foundation

nonisolated protocol EagleFilePermissionsAccess: Sendable {
    func isReadyForPermission() -> Bool
    func changeMode(path: String, mode: UInt16) -> Bool
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool
}
