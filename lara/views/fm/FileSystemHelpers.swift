//
//  FileSystemHelpers.swift
//  lara
//
//  Created by lunginspector on 5/22/26.
//

import Foundation

enum SantanderChown {
    static func chown(path: String, uid: UInt32, gid: UInt32) -> Bool {
        path.withCString {
            apfs_own($0, uid, gid) == 0
        }
    }
}
