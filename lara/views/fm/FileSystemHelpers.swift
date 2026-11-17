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

    static func loadfile(item: santanderitem, readsbx: Bool) -> EagleLoadedFile {
        EagleFilePreviewLoader.load(
            item: item,
            readsSandbox: readsbx,
            readData: { readdata(path: $0, readsbx: readsbx, max: $1) },
            prepareMedia: { preparetemp(item: $0, readsbx: readsbx, maxbytes: $1) },
            unreadableDetails: EagleFileMetadata.unreadableDetails,
            fileSize: { path in
                if readsbx { return EagleFileReader.sandboxFileSize(path: path) }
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
}
