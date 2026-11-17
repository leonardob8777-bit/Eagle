import Foundation

nonisolated enum EagleLocalFileCopy {
    static func copy(
        from source: URL,
        to destination: URL,
        replacing: Bool = false,
        fileManager: FileManager = .default,
        prepareDestination: (URL) -> Void = { _ in }
    ) throws {
        guard replacing, fileManager.fileExists(atPath: destination.path) else {
            try fileManager.copyItem(at: source, to: destination)
            return
        }
        let originalIdentity = try FileIdentity(at: destination, fileManager: fileManager)

        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".eagle-copy-" + UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        var removeStaging = true
        defer {
            if removeStaging { try? fileManager.removeItem(at: staging) }
        }

        let replacement = staging.appendingPathComponent("replacement")
        let original = staging.appendingPathComponent("original")
        try fileManager.copyItem(at: source, to: replacement)
        guard try FileIdentity(at: destination, fileManager: fileManager) == originalIdentity else {
            throw CopyFailure.destinationChanged
        }
        prepareDestination(destination)
        try fileManager.moveItem(at: destination, to: original)

        do {
            try fileManager.moveItem(at: replacement, to: destination)
        } catch let replacementError {
            do {
                try fileManager.moveItem(at: original, to: destination)
            } catch {
                removeStaging = false
                throw CopyFailure.recoveryRequired(original: original, cause: replacementError)
            }
            throw replacementError
        }
    }

    private struct FileIdentity: Equatable {
        let volume: NSNumber?
        let inode: NSNumber?
        let creationDate: Date?

        init(at url: URL, fileManager: FileManager) throws {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            volume = attributes[.systemNumber] as? NSNumber
            inode = attributes[.systemFileNumber] as? NSNumber
            creationDate = attributes[.creationDate] as? Date
        }
    }

    private enum CopyFailure: LocalizedError {
        case destinationChanged
        case recoveryRequired(original: URL, cause: Error)

        var errorDescription: String? {
            switch self {
            case .destinationChanged:
                "The destination changed while preparing the copy."
            case let .recoveryRequired(original, cause):
                "The replacement failed: \(cause.localizedDescription) The original is saved at \(original.path)."
            }
        }
    }
}
