// File-content app bindings extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

/// App composition for the file viewer's existing access route.
@MainActor
enum EagleFileContentServices {
    static let live = EagleFileContentAccess(
        readOutside: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) },
        writeOutside: { EagleFileManagerAccess.live.overwrite(at: $0, data: $1) },
        outsideFileSize: { path in EagleVFSOperationGate.withLock { vfs_filesize(path) } },
        readOutsideChunk: { path, count, offset in
            EagleVFSOperationGate.withLock {
                var bytes = [UInt8](repeating: 0, count: count)
                let got = vfs_read(path, &bytes, count, off_t(offset))
                guard got > 0, got <= count else { return nil }
                return Data(bytes.prefix(Int(got)))
            }
        }
    )
}
