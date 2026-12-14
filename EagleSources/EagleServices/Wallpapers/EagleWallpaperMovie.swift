import CoreTransferable
import Darwin
import Foundation
import UniformTypeIdentifiers

nonisolated enum EagleWallpaperMovieError: LocalizedError {
    case invalidFile
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidFile:
            return EagleLocalization.text(
                en: "That video could not be read. Try another file.",
                es: "No se pudo leer ese video. Prueba con otro archivo."
            )
        case .tooLarge:
            return EagleLocalization.text(
                en: "Choose a video of 512 MB or less.",
                es: "Elige un video de 512 MB o menos."
            )
        }
    }
}

/// A selected video belongs to its preview and any installer task using it.
/// The file is removed when the last owner releases this lease.
nonisolated final class EagleWallpaperDraftLease: Sendable {
    let url: URL
    private let identity: EagleOwnedFileIdentity?

    init(url: URL) {
        self.url = url
        identity = EagleOwnedFileIdentity(regularFileAt: url)
    }

    deinit { identity?.removeIfOwned(at: url) }
}

nonisolated struct EagleWallpaperMovie: Transferable, Sendable {
    struct PruneResult: Sendable {
        let scanned: Int
        let removed: Int
    }

    static let maximumBytes = 512 * 1024 * 1024
    private static let sessionID = UUID().uuidString
    private static let filePrefix = "EagleWallpaper-"

    let url: URL
    private let lease: EagleWallpaperDraftLease

    private init(url: URL) {
        self.url = url
        lease = EagleWallpaperDraftLease(url: url)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            try importedCopy(from: received.file)
        }
    }

    /// Copy the picker-owned temporary file before PhotosPicker releases it.
    /// Files from earlier launches and the old Documents location are pruned
    /// only when another import starts; current-session leases remain intact.
    static func importedCopy(
        from source: URL,
        draftsDirectory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wallpaper Drafts", isDirectory: true),
        legacyDirectory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wallpaper Drafts", isDirectory: true)
    ) throws -> EagleWallpaperMovie {
        let fm = FileManager.default
        let sourceValues = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard sourceValues.isRegularFile == true,
              let sourceSize = sourceValues.fileSize, sourceSize > 0 else {
            throw EagleWallpaperMovieError.invalidFile
        }
        guard sourceSize <= maximumBytes else { throw EagleWallpaperMovieError.tooLarge }

        var existingDrafts = stat()
        if lstat(draftsDirectory.path, &existingDrafts) == 0,
           existingDrafts.st_mode & mode_t(S_IFMT) != mode_t(S_IFDIR) {
            throw EagleWallpaperMovieError.invalidFile
        }
        try fm.createDirectory(at: draftsDirectory, withIntermediateDirectories: true)
        var createdDrafts = stat()
        guard lstat(draftsDirectory.path, &createdDrafts) == 0,
              createdDrafts.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw EagleWallpaperMovieError.invalidFile
        }
        prunePreviousSessionDrafts(in: draftsDirectory, preserving: source)
        pruneLegacyDrafts(in: legacyDirectory, preserving: source)

        let destination = draftsDirectory.appendingPathComponent(
            "\(filePrefix)\(sessionID)-\(UUID().uuidString).mov"
        )
        var destinationRoot = stat()
        guard lstat(draftsDirectory.path, &destinationRoot) == 0,
              destinationRoot.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              destinationRoot.st_dev == createdDrafts.st_dev,
              destinationRoot.st_ino == createdDrafts.st_ino else {
            throw EagleWallpaperMovieError.invalidFile
        }
        return try copyPickedMovie(from: source, to: destination, expectedSize: sourceSize)
    }

    /// The shared copier owns a newly created destination and cleans partial
    /// writes. A failed exclusive create must never remove an existing file.
    static func copyPickedMovie(
        from source: URL, to destination: URL, expectedSize: Int
    ) throws -> EagleWallpaperMovie {
        do {
            try EagleBoundedDownloadedData.copyLocalFile(
                source, to: destination, maximumBytes: maximumBytes
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleWallpaperMovieError.tooLarge
        } catch let error as URLError where error.code == .cannotDecodeContentData {
            throw EagleWallpaperMovieError.invalidFile
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile ||
                                               error.code == .fileReadUnknown {
            throw EagleWallpaperMovieError.invalidFile
        }
        let movie = EagleWallpaperMovie(url: destination)
        let copiedValues = try destination.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard copiedValues.isRegularFile == true,
              let copiedSize = copiedValues.fileSize, copiedSize > 0 else {
            throw EagleWallpaperMovieError.invalidFile
        }
        guard copiedSize <= maximumBytes else { throw EagleWallpaperMovieError.tooLarge }
        guard copiedSize == expectedSize else { throw EagleWallpaperMovieError.invalidFile }
        return movie
    }

    /// Cleanup is incremental: each import has a fixed directory work budget.
    /// The descriptor pins the checked directory if its pathname changes while
    /// pruning. Neither child directories nor links are traversed.
    @discardableResult
    static func prunePreviousSessionDrafts(
        in directory: URL, preserving source: URL,
        maximumScannedEntries: Int = 256, maximumRemovals: Int = 8
    ) -> PruneResult {
        pruneDrafts(in: directory, preserving: source,
                    maximumScannedEntries: maximumScannedEntries,
                    maximumRemovals: maximumRemovals) { name in
            let file = URL(fileURLWithPath: name)
            let stem = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension.lowercased() == "mov",
                  stem.hasPrefix(filePrefix) else { return false }
            let identifiers = stem.dropFirst(filePrefix.count).split(separator: "-")
            guard identifiers.count == 10 else { return false }
            let session = identifiers.prefix(5).joined(separator: "-")
            let item = identifiers.suffix(5).joined(separator: "-")
            return UUID(uuidString: session) != nil &&
                UUID(uuidString: item) != nil && session != sessionID
        }
    }

    @discardableResult
    static func pruneLegacyDrafts(
        in directory: URL, preserving source: URL,
        maximumScannedEntries: Int = 256, maximumRemovals: Int = 8
    ) -> PruneResult {
        pruneDrafts(in: directory, preserving: source,
                    maximumScannedEntries: maximumScannedEntries,
                    maximumRemovals: maximumRemovals) { name in
            let file = URL(fileURLWithPath: name)
            return file.pathExtension.lowercased() == "mov" &&
                UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
        }
    }

    private static func pruneDrafts(
        in directory: URL, preserving source: URL,
        maximumScannedEntries: Int, maximumRemovals: Int,
        ownsName: (String) -> Bool
    ) -> PruneResult {
        let empty = PruneResult(scanned: 0, removed: 0)
        guard maximumScannedEntries > 0, maximumRemovals > 0 else { return empty }
        var rootInfo = stat()
        var sourceInfo = stat()
        guard lstat(directory.path, &rootInfo) == 0,
              rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              lstat(source.path, &sourceInfo) == 0,
              sourceInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return empty }
        let rootFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return empty }
        var openedInfo = stat()
        guard fstat(rootFD, &openedInfo) == 0,
              openedInfo.st_dev == rootInfo.st_dev,
              openedInfo.st_ino == rootInfo.st_ino else {
            _ = Darwin.close(rootFD)
            return empty
        }
        guard let stream = fdopendir(rootFD) else {
            _ = Darwin.close(rootFD)
            return empty
        }
        defer { closedir(stream) }

        var scanned = 0
        var removed = 0
        while scanned < maximumScannedEntries, removed < maximumRemovals,
              let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            scanned += 1
            guard ownsName(name) else { continue }
            // Preserve both the selected pathname and any hardlink alias of its
            // inode. The pathname check also covers a source replaced mid-scan.
            if directory.appendingPathComponent(name).standardizedFileURL ==
                source.standardizedFileURL { continue }
            var itemInfo = stat()
            let present = name.withCString {
                fstatat(rootFD, $0, &itemInfo, AT_SYMLINK_NOFOLLOW)
            }
            guard present == 0,
                  itemInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  itemInfo.st_nlink == 1,
                  !(itemInfo.st_dev == sourceInfo.st_dev &&
                    itemInfo.st_ino == sourceInfo.st_ino) else { continue }
            if name.withCString({ unlinkat(rootFD, $0, 0) }) == 0 {
                removed += 1
            }
        }
        return PruneResult(scanned: scanned, removed: removed)
    }
}
