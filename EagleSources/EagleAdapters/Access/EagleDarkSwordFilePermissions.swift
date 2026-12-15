// File permission calls extracted from DirectoryView.swift and FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Darwin
import Foundation

nonisolated struct EagleDarkSwordFilePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool {
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        return ds_is_ready()
    }

    func changeMode(path: String, mode: UInt16) -> Bool {
        // APFS mode writes use the global DarkSword KRW transport. Reserve it
        // before resolving the vnode so Prepare cannot replace it mid-call.
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        guard ds_is_ready() else { return false }
        return path.withCString { pointer in
            apfs_mod(pointer, mode_t(mode)) == 0
        }
    }

    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        EagleDarkSwordAPFSOwnership().changeOwner(path: path, uid: uid, gid: gid)
    }
}
