import Foundation

/// A read-only file-content route built from the selected VFS engine before
/// dispatch. Browser writes continue through the app's main-actor access.
nonisolated enum EagleFileBrowserContentAccess {
    static func make(
        snapshot: EagleFileBrowserReadSnapshot,
        ticket: EagleFileBrowserReadTicket
    ) -> EagleFileContentAccess {
        EagleFileContentAccess(
            readOutside: { path, maximumSize in
                guard snapshot.isVFSReady, !ticket.isCancelled else { return nil }
                return snapshot.engine.readFile(path: path, maxSize: maximumSize)
            },
            writeOutside: { _, _ in false },
            outsideFileSize: { path in
                guard snapshot.isVFSReady, !ticket.isCancelled else { return -1 }
                return snapshot.engine.fileSize(path: path)
            },
            readOutsideChunk: { path, count, offset in
                guard snapshot.isVFSReady, !ticket.isCancelled else { return nil }
                return snapshot.engine.readFileChunk(path: path, count: count, offset: offset)
            }
        )
    }
}
