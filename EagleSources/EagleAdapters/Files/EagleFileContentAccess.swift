// File-content access composed from FileSystemHelpers.swift.
// Original author: lunginspector, 22/05/2026.

import Foundation

nonisolated struct EagleFileContentAccess {
    private let readOutside: (String, Int) -> Data?
    private let writeOutside: (String, Data) -> Bool
    private let outsideFileSize: (String) -> Int64
    private let readOutsideChunk: (String, Int, Int64) -> Data?

    init(
        readOutside: @escaping (String, Int) -> Data?,
        writeOutside: @escaping (String, Data) -> Bool,
        outsideFileSize: @escaping (String) -> Int64,
        readOutsideChunk: @escaping (String, Int, Int64) -> Data?
    ) {
        self.readOutside = readOutside
        self.writeOutside = writeOutside
        self.outsideFileSize = outsideFileSize
        self.readOutsideChunk = readOutsideChunk
    }

    func load(item: EagleFileItem, readsSandbox: Bool) -> EagleLoadedFile {
        EagleFilePreviewLoader.load(
            item: item,
            readsSandbox: readsSandbox,
            readData: { read(path: $0, readsSandbox: readsSandbox, maximumSize: $1) },
            prepareMedia: { prepareTemporary(item: $0, readsSandbox: readsSandbox, maximumSize: $1) },
            unreadableDetails: EagleFileMetadata.unreadableDetails,
            fileSize: { path in
                if readsSandbox { return EagleFileReader.sandboxFileSize(path: path) }
                let size = outsideFileSize(path)
                return size >= 0 ? size : nil
            }
        )
    }

    func write(path: String, data: Data, readsSandbox: Bool, writesVFS: Bool) -> Bool {
        if writesVFS {
            return writeOutside(path, data)
        }
        guard readsSandbox else { return false }
        do {
            EagleLocalFileAttributes.clearImmutableIfPossible(atPath: path)
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func read(path: String, readsSandbox: Bool, maximumSize: Int) -> Data? {
        EagleFileReader.read(
            path: path,
            readsSandbox: readsSandbox,
            maximumSize: maximumSize,
            outsideRead: readOutside
        )
    }

    func prepareTemporary(
        item: EagleFileItem,
        readsSandbox: Bool,
        maximumSize: Int64,
        temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory())
    ) -> URL? {
        EagleFileReader.prepareTemporary(
            path: item.path,
            readsSandbox: readsSandbox,
            maximumSize: maximumSize,
            temporaryDirectory: temporaryDirectory,
            outsideFileSize: outsideFileSize,
            outsideRead: readOutsideChunk
        )
    }
}
