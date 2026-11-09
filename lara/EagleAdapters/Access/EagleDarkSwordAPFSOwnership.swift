import Darwin
import Foundation

nonisolated struct EagleDarkSwordAPFSOwnership: EagleAPFSOwnershipAccess {
    func isAPFS(path: String) -> Bool {
        var status = statfs()
        guard path.withCString({ statfs($0, &status) }) == 0 else {
            return false
        }
        let fileSystemName = status.f_fstypename
        return withUnsafePointer(to: fileSystemName) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: fileSystemName)) {
                String(cString: $0) == "apfs"
            }
        }
    }

    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        path.withCString { pointer in
            apfs_own(pointer, uid_t(uid), gid_t(gid)) == 0
        }
    }
}
