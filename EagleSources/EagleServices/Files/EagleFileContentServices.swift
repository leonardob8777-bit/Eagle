// File-content app bindings extracted from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

/// App composition for the file viewer's existing access route.
@MainActor
enum EagleFileContentServices {
    static let live = EagleFileContentAccess(
        readOutside: { EagleFileManagerAccess.live.read(at: $0, maximumSize: $1) },
        writeOutside: { EagleFileManagerAccess.live.overwrite(at: $0, data: $1) },
        outsideFileSize: { path in EagleAccessManager.shared.vfssize(path: path) },
        readOutsideChunk: { path, count, offset in
            EagleAccessManager.shared.vfsreadChunk(path: path, count: count, offset: offset)
        }
    )
}
