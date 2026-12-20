import AVFoundation
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Only validated, bounded media reaches the private library. Import never
/// calls a system-effect executor or retains a Photos-provided path.
nonisolated struct EagleCustomMediaPrepared: Sendable {
    let format: EagleCustomMediaFormat
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: Double?
    let thumbnail: Data
    let data: Data?
    let temporaryFile: EagleCustomMediaTemporaryFile?
}

nonisolated final class EagleCustomMediaTemporaryFile: @unchecked Sendable {
    let url: URL
    private let identity: EagleOwnedFileIdentity?
    init(_ url: URL) {
        self.url = url
        identity = EagleOwnedFileIdentity(regularFileAt: url)
    }
    deinit { identity?.removeIfOwned(at: url) }
}

/// Only completed imports from this process remain live. Previous-process
/// picker copies can be removed on the next import without touching them.
nonisolated enum EagleCustomMediaImportDrafts {
    static let sessionID = UUID()
    private static let prefix = "EagleMedia-"
    private static let directoryName = "EagleMediaDrafts"
    private static let extensions: Set<String> = ["mov", "mp4", "m4v", "img"]

    /// Keep new drafts separate from PhotosPicker and other temporary files.
    /// A bounded scan of a crowded shared tmp directory can repeatedly stop
    /// before reaching an abandoned EagleMedia file. Older flat drafts are
    /// still pruned best-effort by the import callers.
    static func ownedDirectory(
        in temporaryDirectory: URL, fileManager: FileManager = .default
    ) throws -> URL {
        var parent = stat()
        guard lstat(temporaryDirectory.path, &parent) == 0,
              parent.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        let directory = temporaryDirectory.appendingPathComponent(
            directoryName, isDirectory: true
        )
        do {
            try fileManager.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            // Foundation reports an existing directory differently across
            // hosts. Reuse it only after checking its direct filesystem type.
            var existing = stat()
            guard lstat(directory.path, &existing) == 0,
                  existing.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
                throw error
            }
        }
        var current = stat()
        guard lstat(directory.path, &current) == 0,
              current.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              current.st_uid == geteuid(), current.st_dev == parent.st_dev,
              current.st_mode & mode_t(0o022) == 0 else {
            throw EagleCustomMediaError.libraryUnavailable
        }
        return directory
    }

    static func destination(in temporaryDirectory: URL, format: EagleCustomMediaFormat) -> URL {
        temporaryDirectory.appendingPathComponent(
            "\(prefix)\(sessionID.uuidString)-\(UUID().uuidString)"
        ).appendingPathExtension(format.fileExtension)
    }

    static func photoSnapshotDestination(in temporaryDirectory: URL) -> URL {
        temporaryDirectory.appendingPathComponent(
            "\(prefix)\(sessionID.uuidString)-\(UUID().uuidString)"
        ).appendingPathExtension("img")
    }

    @discardableResult
    static func pruneOrphans(
        in temporaryDirectory: URL,
        excluding source: URL? = nil,
        currentSession: UUID = sessionID,
        fileManager: FileManager = .default,
        beforeCandidateRemoval: (URL) -> Void = { _ in },
        maximumRemovals: Int = 8,
        maximumScannedEntries: Int = 256
    ) -> Int {
        var rootInfo = stat()
        guard maximumRemovals > 0, maximumScannedEntries > 0,
              lstat(temporaryDirectory.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              let entries = fileManager.enumerator(
                at: temporaryDirectory, includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants]
              ) else { return 0 }
        var sourceInfo = stat()
        let sourceExists = source.map { lstat($0.path, &sourceInfo) == 0 } ?? false
        var removed = 0
        var scanned = 0
        while scanned < maximumScannedEntries,
              removed < maximumRemovals,
              let entry = entries.nextObject() as? URL {
            scanned += 1
            guard entry.deletingLastPathComponent().standardizedFileURL ==
                    temporaryDirectory.standardizedFileURL else { continue }
            let stem = entry.deletingPathExtension().lastPathComponent
            guard extensions.contains(entry.pathExtension.lowercased()),
                  stem.hasPrefix(prefix),
                  isPreviousImport(String(stem.dropFirst(prefix.count)),
                                   currentSession: currentSession) else { continue }
            var entryInfo = stat()
            guard lstat(entry.path, &entryInfo) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  entryInfo.st_nlink == 1 else { continue }
            // PhotosPicker can hand back an old-looking name in the same tmp
            // directory. Compare file identity, not /var versus /private paths.
            if sourceExists, entryInfo.st_dev == sourceInfo.st_dev,
               entryInfo.st_ino == sourceInfo.st_ino { continue }
            beforeCandidateRemoval(entry)
            // The name may change after enumeration. Keep deletion to one
            // direct regular file; FileManager.removeItem can recurse into
            // a directory that replaced the movie or photo draft.
            if EagleOwnedFileIdentity(entryInfo).removeIfOwned(at: entry) {
                removed += 1
            }
        }
        return removed
    }

    private static func isPreviousImport(_ identifier: String, currentSession: UUID) -> Bool {
        // Previous builds created EagleMedia-<UUID>.<movie extension>.
        if UUID(uuidString: identifier) != nil { return true }
        let parts = identifier.split(separator: "-")
        guard parts.count == 10,
              let session = UUID(uuidString: parts.prefix(5).joined(separator: "-")),
              UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil else { return false }
        return session != currentSession
    }
}

/// Owns the bounded image bytes while ImageIO validates them. A PhotosPicker
/// source can change or disappear after its first metadata check.
nonisolated struct EagleCustomMediaPhotoSnapshot: Sendable {
    let file: EagleCustomMediaTemporaryFile
    let sourceSize: Int

    static func capture(_ source: URL) throws -> Self {
        try Task.checkCancellation()
        let size = try EagleCustomMediaDecoder.regularFileSize(source)
        guard size <= EagleCustomMediaPolicy.maxPhotoInputBytes else {
            throw EagleCustomMediaError.fileTooLarge
        }
        let fm = FileManager.default
        EagleCustomMediaImportDrafts.pruneOrphans(
            in: fm.temporaryDirectory, excluding: source, fileManager: fm
        )
        let drafts = try EagleCustomMediaImportDrafts.ownedDirectory(
            in: fm.temporaryDirectory, fileManager: fm
        )
        EagleCustomMediaImportDrafts.pruneOrphans(
            in: drafts, excluding: source, fileManager: fm
        )
        let destination = EagleCustomMediaImportDrafts.photoSnapshotDestination(in: drafts)
        do {
            try EagleBoundedDownloadedData.copyLocalFile(
                source, to: destination, maximumBytes: Int(EagleCustomMediaPolicy.maxPhotoInputBytes)
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleCustomMediaError.fileTooLarge
        }
        let file = EagleCustomMediaTemporaryFile(destination)
        guard try EagleCustomMediaDecoder.regularFileSize(destination) == size else {
            throw EagleCustomMediaError.invalidImage
        }
        return Self(file: file, sourceSize: size)
    }
}

nonisolated struct EagleCustomMediaPhotoTransfer: Transferable {
    let prepared: EagleCustomMediaPrepared

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try await Self.decode(received.file)
        }
    }

    @concurrent
    private static func decode(_ url: URL) async throws -> Self {
        try await decode(EagleCustomMediaPhotoSnapshot.capture(url))
    }

    @concurrent
    static func decode(_ snapshot: EagleCustomMediaPhotoSnapshot) async throws -> Self {
        defer { withExtendedLifetime(snapshot) {} }
        try Task.checkCancellation()
        let url = snapshot.file.url
        let size = snapshot.sourceSize
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw EagleCustomMediaError.invalidImage
        }
        guard EagleCustomMediaPolicy.validDimensions(width: width, height: height, source: true) else {
            throw EagleCustomMediaError.invalidDimensions
        }

        if type as String == UTType.gif.identifier {
            guard size <= EagleCustomMediaPolicy.maxGIFInputBytes else {
                throw EagleCustomMediaError.fileTooLarge
            }
            let count = CGImageSourceGetCount(source)
            guard count > 1, count <= EagleCustomMediaPolicy.maxGIFFrames else {
                throw EagleCustomMediaError.invalidImage
            }
            var duration = 0.0
            for index in 0..<count {
                try Task.checkCancellation()
                guard let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                      let frameWidth = frame[kCGImagePropertyPixelWidth] as? Int,
                      let frameHeight = frame[kCGImagePropertyPixelHeight] as? Int,
                      EagleCustomMediaPolicy.validDimensions(width: frameWidth, height: frameHeight, source: false) else {
                    throw EagleCustomMediaError.invalidDimensions
                }
                let gif = frame[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
                guard delay.isFinite, delay >= 0.02 else { throw EagleCustomMediaError.invalidImage }
                duration += delay
                guard duration <= EagleCustomMediaPolicy.maxDuration else {
                    throw EagleCustomMediaError.durationExceeded
                }
            }
            guard let image = EagleCustomMediaDecoder.thumbnail(source, maxPixelSize: EagleCustomMediaPolicy.thumbnailDimension),
                  let thumbnail = EagleCustomMediaDecoder.jpeg(image, quality: 0.78),
                  thumbnail.count <= EagleCustomMediaPolicy.maxThumbnailBytes else {
                throw EagleCustomMediaError.invalidImage
            }
            let data = try EagleBoundedDownloadedData.read(
                at: url, maximumBytes: Int(EagleCustomMediaPolicy.maxGIFInputBytes)
            )
            guard data.count == size else { throw EagleCustomMediaError.invalidImage }
            return Self(prepared: .init(format: .gif, pixelWidth: width, pixelHeight: height,
                                        duration: duration, thumbnail: thumbnail, data: data,
                                        temporaryFile: nil))
        }

        guard type as String == UTType.png.identifier || type as String == UTType.jpeg.identifier ||
                type as String == UTType.heic.identifier || type as String == UTType.heif.identifier else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        guard let image = EagleCustomMediaDecoder.thumbnail(
            source, maxPixelSize: EagleCustomMediaPolicy.photoDecodeDimension
        ) else { throw EagleCustomMediaError.invalidImage }
        try Task.checkCancellation()
        let hasAlpha = EagleCustomMediaDecoder.hasAlpha(image)
        let format: EagleCustomMediaFormat = hasAlpha ? .png : .jpeg
        guard let normalized = EagleCustomMediaDecoder.encode(image, format: format),
              normalized.count <= EagleCustomMediaPolicy.maxPhotoInputBytes,
              let preview = EagleCustomMediaDecoder.thumbnail(source, maxPixelSize: EagleCustomMediaPolicy.thumbnailDimension),
              let thumbnail = EagleCustomMediaDecoder.jpeg(preview, quality: 0.78),
              thumbnail.count <= EagleCustomMediaPolicy.maxThumbnailBytes else {
            throw EagleCustomMediaError.invalidImage
        }
        return Self(prepared: .init(format: format, pixelWidth: image.width, pixelHeight: image.height,
                                    duration: nil, thumbnail: thumbnail, data: normalized,
                                    temporaryFile: nil))
    }
}

nonisolated final class EagleCustomMediaMovieTransfer: Transferable, @unchecked Sendable {
    let file: EagleCustomMediaTemporaryFile
    let format: EagleCustomMediaFormat

    private init(url: URL, format: EagleCustomMediaFormat) {
        self.file = EagleCustomMediaTemporaryFile(url)
        self.format = format
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try await Self.copy(received.file)
        }
    }

    @concurrent
    static func copy(_ source: URL) async throws -> Self {
        try Task.checkCancellation()
        let size = try EagleCustomMediaDecoder.regularFileSize(source)
        guard size <= EagleCustomMediaPolicy.maxVideoInputBytes else {
            throw EagleCustomMediaError.fileTooLarge
        }
        let format: EagleCustomMediaFormat
        switch source.pathExtension.lowercased() {
        case "mp4": format = .mp4
        case "m4v": format = .m4v
        default: format = .mov
        }
        let fm = FileManager.default
        EagleCustomMediaImportDrafts.pruneOrphans(
            in: fm.temporaryDirectory, excluding: source, fileManager: fm
        )
        let drafts = try EagleCustomMediaImportDrafts.ownedDirectory(
            in: fm.temporaryDirectory, fileManager: fm
        )
        EagleCustomMediaImportDrafts.pruneOrphans(
            in: drafts, excluding: source, fileManager: fm
        )
        let destination = EagleCustomMediaImportDrafts.destination(
            in: drafts, format: format
        )
        do {
            try EagleBoundedDownloadedData.copyLocalFile(
                source, to: destination, maximumBytes: Int(EagleCustomMediaPolicy.maxVideoInputBytes)
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleCustomMediaError.fileTooLarge
        }
        let movie = Self(url: destination, format: format)
        guard try EagleCustomMediaDecoder.regularFileSize(destination) == size else {
            throw EagleCustomMediaError.invalidVideo
        }
        return movie
    }
}

nonisolated enum EagleCustomMediaDecoder {
    static func regularFileSize(_ url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0 else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        return size
    }

    static func thumbnail(_ source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast: true
        default: false
        }
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        encode(image, format: .jpeg, quality: quality)
    }

    static func encode(_ image: CGImage, format: EagleCustomMediaFormat, quality: Double = 0.86) -> Data? {
        let data = NSMutableData()
        let type = format == .png ? UTType.png.identifier : UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

@MainActor
enum EagleCustomMediaImport {
    static func load(_ item: PhotosPickerItem) async throws -> EagleCustomMediaPrepared {
        try Task.checkCancellation()
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .image) }) {
            guard let photo = try await item.loadTransferable(type: EagleCustomMediaPhotoTransfer.self) else {
                throw EagleCustomMediaError.invalidImage
            }
            try Task.checkCancellation()
            return photo.prepared
        }
        guard item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }),
              let movie = try await item.loadTransferable(type: EagleCustomMediaMovieTransfer.self) else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        let file = movie.file
        let format = movie.format
        let worker = Task.detached(priority: .userInitiated) {
            try await video(file: file, format: format)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    nonisolated static func video(file: EagleCustomMediaTemporaryFile, format: EagleCustomMediaFormat) async throws -> EagleCustomMediaPrepared {
        try Task.checkCancellation()
        let url = file.url
        let size = try EagleCustomMediaDecoder.regularFileSize(url)
        guard size <= EagleCustomMediaPolicy.maxVideoInputBytes else { throw EagleCustomMediaError.fileTooLarge }
        let asset = AVURLAsset(url: url)
        let (playable, duration) = try await asset.load(.isPlayable, .duration)
        guard playable, duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 else {
            throw EagleCustomMediaError.invalidVideo
        }
        guard duration.seconds <= EagleCustomMediaPolicy.maxDuration else {
            throw EagleCustomMediaError.durationExceeded
        }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw EagleCustomMediaError.invalidVideo
        }
        let (sizeValue, transform) = try await track.load(.naturalSize, .preferredTransform)
        let (width, height) = try validatedVideoDimensions(
            naturalSize: sizeValue, preferredTransform: transform
        )
        try Task.checkCancellation()
        let firstFrameSecond = await EagleCustomMediaVideoTimeline.firstFrameSecond(
            for: track, duration: duration.seconds
        )
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: EagleCustomMediaPolicy.thumbnailDimension,
                                       height: EagleCustomMediaPolicy.thumbnailDimension)
        let frame = try generator.copyCGImage(
            at: CMTime(seconds: firstFrameSecond, preferredTimescale: 600_000), actualTime: nil
        )
        guard let thumbnail = EagleCustomMediaDecoder.jpeg(frame, quality: 0.78),
              thumbnail.count <= EagleCustomMediaPolicy.maxThumbnailBytes else {
            throw EagleCustomMediaError.invalidVideo
        }
        try Task.checkCancellation()
        return .init(format: format, pixelWidth: width, pixelHeight: height,
                     duration: duration.seconds, thumbnail: thumbnail, data: nil,
                     temporaryFile: file)
    }

    /// Media metadata is untrusted. Converting NaN, infinity or an out-of-range
    /// CGFloat to Int traps before `validDimensions` can reject it.
    nonisolated static func validatedVideoDimensions(
        naturalSize: CGSize, preferredTransform: CGAffineTransform
    ) throws -> (Int, Int) {
        let limit = CGFloat(EagleCustomMediaPolicy.maxSavedDimension)
        guard naturalSize.width.isFinite, naturalSize.height.isFinite,
              naturalSize.width > 0, naturalSize.height > 0,
              naturalSize.width <= limit, naturalSize.height <= limit,
              preferredTransform.a.isFinite, preferredTransform.b.isFinite,
              preferredTransform.c.isFinite, preferredTransform.d.isFinite,
              preferredTransform.tx.isFinite, preferredTransform.ty.isFinite else {
            throw EagleCustomMediaError.invalidDimensions
        }
        let bounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform).standardized
        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              bounds.width <= limit, bounds.height <= limit else {
            throw EagleCustomMediaError.invalidDimensions
        }
        let width = Int(bounds.width.rounded())
        let height = Int(bounds.height.rounded())
        guard EagleCustomMediaPolicy.validDimensions(
            width: width, height: height, source: false
        ) else {
            throw EagleCustomMediaError.invalidDimensions
        }
        return (width, height)
    }
}
