// File metadata reads extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation
import UniformTypeIdentifiers

nonisolated enum EagleFileMetadata {
    static func read(path: String) -> EagleFileInformation {
        let fm = FileManager.default
        var info = EagleFileInformation(
            fileExists: false,
            kind: "",
            uttype: "",
            size: 0,
            created: "",
            modified: "",
            isSymlink: false,
            posixPerms: "",
            owner: "",
            group: "",
            readable: false,
            writable: false,
            executable: false
        )

        // check if file exists & get type
        var isdir = ObjCBool(false)
        let exists = fm.fileExists(atPath: path, isDirectory: &isdir)

        if exists {
            info.fileExists = exists
            info.kind = isdir.boolValue ? "directory" : "file"
        }

        // get particular file info
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.contentTypeKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey, .isSymbolicLinkKey]

        if let values = try? url.resourceValues(forKeys: keys) {
            if let type = values.contentType {
                info.uttype = type.identifier
            }
            if let size = values.fileSize {
                info.size = size
            }
            if let created = values.creationDate {
                info.created = created.description
            }
            if let modified = values.contentModificationDate {
                info.modified = modified.description
            }
            if let sym = values.isSymbolicLink {
                info.isSymlink = sym
            }
        }

        // now get permissions
        if let attrs = try? fm.attributesOfItem(atPath: path) {
            if let perms = attrs[.posixPermissions] as? NSNumber {
                info.posixPerms = String(format: "%04o", perms.intValue)
            }
            if let owner = attrs[.ownerAccountName] as? String {
                info.owner = owner
            }
            if let group = attrs[.groupOwnerAccountName] as? String {
                info.group = group
            }
        }

        info.readable = fm.isReadableFile(atPath: path)
        info.writable = fm.isWritableFile(atPath: path)
        info.executable = fm.isExecutableFile(atPath: path)

        return info
    }
}
