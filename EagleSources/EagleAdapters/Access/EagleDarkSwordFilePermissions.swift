// File permission calls extracted from DirectoryView.swift and FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Darwin
import Foundation

nonisolated struct EagleDarkSwordFilePermissions: EagleFilePermissionsAccess {
    func changeMode(path: String, mode: UInt16) -> Bool {
        path.withCString { pointer in
            apfs_mod(pointer, mode_t(mode)) == 0
        }
    }

    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        EagleDarkSwordAPFSOwnership().changeOwner(path: path, uid: uid, gid: gid)
    }
}
