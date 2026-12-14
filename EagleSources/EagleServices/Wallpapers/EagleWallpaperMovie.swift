import CoreTransferable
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

    init(url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url) }
}

nonisolated struct EagleWallpaperMovie: Transferable, Sendable {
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

        try fm.createDirectory(at: draftsDirectory, withIntermediateDirectories: true)
        prunePreviousSessionDrafts(in: draftsDirectory, preserving: source)
        pruneLegacyDrafts(in: legacyDirectory, preserving: source)

        let destination = draftsDirectory.appendingPathComponent(
            "\(filePrefix)\(sessionID)-\(UUID().uuidString).mov"
        )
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

    private static func prunePreviousSessionDrafts(in directory: URL, preserving source: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return }
        for entry in entries {
            guard entry.resolvingSymlinksInPath().path != source.resolvingSymlinksInPath().path else { continue }
            let stem = entry.deletingPathExtension().lastPathComponent
            guard entry.pathExtension.lowercased() == "mov",
                  stem.hasPrefix(filePrefix) else { continue }
            let identifiers = stem.dropFirst(filePrefix.count).split(separator: "-")
            guard identifiers.count == 10 else { continue }
            let session = identifiers.prefix(5).joined(separator: "-")
            let item = identifiers.suffix(5).joined(separator: "-")
            guard UUID(uuidString: session) != nil,
                  UUID(uuidString: item) != nil,
                  session != sessionID,
                  (try? entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }

    private static func pruneLegacyDrafts(in directory: URL, preserving source: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return }
        for entry in entries where entry.pathExtension.lowercased() == "mov" {
            guard entry.resolvingSymlinksInPath().path != source.resolvingSymlinksInPath().path else { continue }
            guard UUID(uuidString: entry.deletingPathExtension().lastPathComponent) != nil,
                  (try? entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }
}
