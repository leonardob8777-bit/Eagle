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
        // Used by File Manager, icon themes and Three App Limit. All require
        // the same native session through vnode lookup and verified mutation.
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        guard ds_is_ready() else { return false }
        return path.withCString { pointer in
            apfs_own(pointer, uid_t(uid), gid_t(gid)) == 0
        }
    }
}
