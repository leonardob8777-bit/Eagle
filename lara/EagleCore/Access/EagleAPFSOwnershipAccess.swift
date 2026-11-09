import Foundation

nonisolated protocol EagleAPFSOwnershipAccess: Sendable {
    func isAPFS(path: String) -> Bool
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool
}
