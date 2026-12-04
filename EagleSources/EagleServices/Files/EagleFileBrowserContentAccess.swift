import Foundation

/// A read-only file-content route built from the selected VFS engine before
/// dispatch. Browser writes continue through the app's main-actor access.
nonisolated enum EagleFileBrowserContentAccess {
    static func make(
        snapshot: EagleFileBrowserReadSnapshot,
        ticket: EagleFileBrowserReadTicket
    ) -> EagleFileContentAccess {
        let mutationGeneration = EagleVFSOperationGate.mutationGeneration()
        return EagleFileContentAccess(
            readOutside: { path, maximumSize in
                guard snapshot.isVFSReady, !ticket.isCancelled,
                      EagleVFSOperationGate.isUnchanged(since: mutationGeneration) else { return nil }
                let data = snapshot.engine.readFile(path: path, maxSize: maximumSize)
                return EagleVFSOperationGate.isUnchanged(since: mutationGeneration) ? data : nil
            },
            writeOutside: { _, _ in false },
            outsideFileSize: { path in
                guard snapshot.isVFSReady, !ticket.isCancelled,
                      EagleVFSOperationGate.isUnchanged(since: mutationGeneration) else { return -1 }
                let size = snapshot.engine.fileSize(path: path)
                return EagleVFSOperationGate.isUnchanged(since: mutationGeneration) ? size : -1
            },
            readOutsideChunk: { path, count, offset in
                guard snapshot.isVFSReady, !ticket.isCancelled,
                      EagleVFSOperationGate.isUnchanged(since: mutationGeneration) else { return nil }
                let data = snapshot.engine.readFileChunk(path: path, count: count, offset: offset)
                return EagleVFSOperationGate.isUnchanged(since: mutationGeneration) ? data : nil
            }
        )
    }
}
