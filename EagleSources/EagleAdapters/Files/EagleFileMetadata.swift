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

    static func unreadableDetails(path: String) -> String {
        let fm = FileManager.default
        var lines: [String] = []

        var isdir = ObjCBool(false)
        let exists = fm.fileExists(atPath: path, isDirectory: &isdir)
        lines.append("Exists: \(exists ? "yes" : "no")")
        if exists {
            lines.append("Kind: \(isdir.boolValue ? "directory" : "regular item")")
        }

        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.contentTypeKey, .isSymbolicLinkKey, .isAliasFileKey, .fileSizeKey]
        if let values = try? url.resourceValues(forKeys: keys) {
            if let type = values.contentType {
                lines.append("UTType: \(type.identifier)")
            }
            if let size = values.fileSize {
                lines.append("Size: \(size) bytes")
            }
            if let sym = values.isSymbolicLink {
                lines.append("Symlink: \(sym ? "yes" : "no")")
            }
            if values.isSymbolicLink == true,
               let target = try? fm.destinationOfSymbolicLink(atPath: path) {
                lines.append("Symlink target: \(target)")
            }
            if let alias = values.isAliasFile {
                lines.append("Alias file: \(alias ? "yes" : "no")")
            }
        }

        if let attrs = try? fm.attributesOfItem(atPath: path) {
            if let filetype = attrs[.type] as? FileAttributeType {
                lines.append("File attribute type: \(filetype.rawValue)")
            }
            if let owner = attrs[.ownerAccountName] as? String {
                lines.append("Owner: \(owner)")
            }
            if let group = attrs[.groupOwnerAccountName] as? String {
                lines.append("Group: \(group)")
            }
            if let perms = attrs[.posixPermissions] as? NSNumber {
                lines.append(String(format: "POSIX perms: %04o", perms.intValue))
            }
        }

        lines.append("Readable: \(fm.isReadableFile(atPath: path) ? "yes" : "no")")
        lines.append("Writable: \(fm.isWritableFile(atPath: path) ? "yes" : "no")")
        lines.append("Executable: \(fm.isExecutableFile(atPath: path) ? "yes" : "no")")
        return lines.joined(separator: "\n")
    }
}
