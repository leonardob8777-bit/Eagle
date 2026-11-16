//
//  FileSystemHelpers.swift
//  lara
//
//  Created by lunginspector on 5/22/26.
//

import Foundation
import UniformTypeIdentifiers

enum SantanderChown {
    static func chown(path: String, uid: UInt32, gid: UInt32) -> Bool {
        path.withCString {
            apfs_own($0, uid, gid) == 0
        }
    }
}

enum santanderfs {
    static func clearImmutableIfPossible(atPath path: String) {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 16 else {
            return
        }
        do {
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path)
        } catch {
            // Some files do not expose the immutable flag to this process; keep the original operation error.
        }
    }

    static func removeItemClearingImmutable(atPath path: String) throws {
        clearImmutableIfPossible(atPath: path)
        try FileManager.default.removeItem(atPath: path)
    }

    static func listdir(item: santanderitem, readsbx: Bool) -> EagleDirectoryListing {
        guard item.isdir else { return EagleDirectoryListing(items: [], empty: "Not a directory.") }

        if readsbx {
            return listsbx(item: item)
        }

        let access = EagleFileManagerAccess.live
        guard access.isVFSReady else {
            return EagleDirectoryListing(items: [], empty: "VFS not ready.")
        }
        guard let entries = access.list(at: item.path) else {
            return EagleDirectoryListing(items: [], empty: "Unable to list directory.")
        }

        let items = entries.map { entry in
            let full = item.path == "/" ? "/" + entry.name : item.path + "/" + entry.name
            return santanderitem(path: full, isdir: entry.isDir)
        }

        return EagleDirectoryListing(items: items, empty: items.isEmpty ? "Directory is empty." : nil)
    }

    static func listsbx(item: santanderitem) -> EagleDirectoryListing {
        EagleSandboxDirectoryListing.list(
            item: item,
            displayMode: {
                EagleFileManagerAppsDisplayMode(rawValue: UserDefaults.standard.string(forKey: "selectedFMAppsDisplayMode") ?? "") ?? .appName
            },
            applicationNames: { appnamecache() },
            applicationName: { bundleappname(at: $0) },
            containerIdentifier: { bundleidforcontainer(at: $0) }
        )
    }

    static func filteritems(all: [santanderitem], base: String, query: String, showhidden: Bool, recsearch: Bool, sort: santandersort, readsbx: Bool) -> [santanderitem] {
        EagleFileCollection.visible(
            all: all,
            query: query,
            showsHiddenFiles: showhidden,
            sort: sort,
            recursiveSearch: recsearch && readsbx ? { recsearchsbx(root: base, query: $0) } : nil
        )
    }

    static func emptymessage(shown: [santanderitem], all: [santanderitem], query: String, showhidden: Bool, fallback: String?) -> String? {
        EagleFileCollection.emptyMessage(
            shown: shown, all: all, query: query, showsHiddenFiles: showhidden, fallback: fallback
        )
    }

    static func recsearchsbx(root: String, query: String) -> [santanderitem] {
        let fm = FileManager.default
        var out: [santanderitem] = []
        guard let en = fm.enumerator(atPath: root) else { return [] }

        for case let name as String in en {
            let full = (root as NSString).appendingPathComponent(name)
            var isdir = ObjCBool(false)
            fm.fileExists(atPath: full, isDirectory: &isdir)

            if name.localizedCaseInsensitiveContains(query) || full.localizedCaseInsensitiveContains(query) {
                out.append(santanderitem(path: full, isdir: isdir.boolValue))
            }
        }

        return out
    }

    static func uniquepath(base: String) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: base) { return base }

        let dir = (base as NSString).deletingLastPathComponent
        let file = (base as NSString).lastPathComponent
        let ext = (file as NSString).pathExtension
        let stem = ext.isEmpty ? file : (file as NSString).deletingPathExtension

        var i = 1
        while true {
            let suffix = i == 1 ? " copy" : " copy \(i)"
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = (dir as NSString).appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate) {
                return candidate
            }
            i += 1
        }
    }

    static func fileDetails(path: String) -> FileInfoProperties {
        EagleFileMetadata.read(path: path)
    }

    static func loadfile(item: santanderitem, readsbx: Bool) -> EagleLoadedFile {
        EagleFilePreviewLoader.load(
            item: item,
            readsSandbox: readsbx,
            readData: { readdata(path: $0, readsbx: readsbx, max: $1) },
            prepareMedia: { preparetemp(item: $0, readsbx: readsbx, maxbytes: $1) },
            unreadableDetails: { unreadabledetails(path: $0) },
            fileSize: { path in
                if readsbx { return sbxfilesize(path: path) }
                let size = vfs_filesize(path)
                return size >= 0 ? size : nil
            }
        )
    }

    static func writefile(path: String, data: Data, readsbx: Bool, writevfs: Bool) -> Bool {
        if writevfs {
            return EagleFileManagerAccess.live.overwrite(at: path, data: data)
        }
        guard readsbx else { return false }
        do {
            clearImmutableIfPossible(atPath: path)
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func readdata(path: String, readsbx: Bool, max: Int) -> Data? {
        EagleFileReader.read(
            path: path,
            readsSandbox: readsbx,
            maximumSize: max,
            outsideRead: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) }
        )
    }

    static func preparetemp(item: santanderitem, readsbx: Bool, maxbytes: Int64) -> URL? {
        EagleFileReader.prepareTemporary(
            path: item.path,
            readsSandbox: readsbx,
            maximumSize: maxbytes,
            outsideFileSize: { vfs_filesize($0) },
            outsideRead: { path, count, offset in
                var bytes = [UInt8](repeating: 0, count: count)
                let got = vfs_read(path, &bytes, count, off_t(offset))
                guard got > 0, got <= count else { return nil }
                return Data(bytes.prefix(Int(got)))
            }
        )
    }

    static func isimage(_ item: santanderitem) -> Bool {
        EagleFilePreviewLoader.isImage(item)
    }

    static func ismedia(_ item: santanderitem) -> Bool {
        EagleFilePreviewLoader.isMedia(item)
    }

    static func render(data: Data) -> (text: String, editable: Bool) {
        EagleFileContent.render(data: data)
    }

    static func unreadabledetails(path: String) -> String {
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

    static func sbxfilesize(path: String) -> Int64? {
        EagleFileReader.sandboxFileSize(path: path)
    }

    static func appnamecache() -> [String: String] {
        EagleApplicationNames.cache()
    }

    static func bundleappname(at path: String) -> String? {
        EagleApplicationNames.bundleName(at: path)
    }

    static func bundleidforcontainer(at path: String) -> String? {
        EagleApplicationNames.containerIdentifier(at: path)
    }
}
