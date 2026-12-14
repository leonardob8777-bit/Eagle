import AVFoundation
import CoreTransferable
import Darwin
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Composer's own picker snapshots are named with a process-session UUID.
/// Each import removes a small batch from earlier sessions without walking
/// subdirectories or touching the older, ambiguous EagleMatch-UUID.mov form.
nonisolated enum EagleComposerDrafts {
    struct PruneResult: Sendable {
        let scanned: Int
        let removed: Int
    }

    private static let sessionID = UUID().uuidString
    private static let prefix = "EagleMatch-"

    static func destination(
        in directory: URL, fileExtension: String, preserving source: URL
    ) throws -> URL {
        try Task.checkCancellation()
        var root = stat()
        guard Darwin.lstat(directory.path, &root) == 0,
              root.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteUnknown)
        }
        _ = pruneOrphans(in: directory, preserving: source)
        try Task.checkCancellation()
        var current = stat()
        guard Darwin.lstat(directory.path, &current) == 0,
              current.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              current.st_dev == root.st_dev, current.st_ino == root.st_ino else {
            throw CocoaError(.fileWriteUnknown)
        }
        return directory.appendingPathComponent(
            "\(prefix)\(sessionID)-\(UUID().uuidString).\(fileExtension)"
        )
    }

    @discardableResult
    static func pruneOrphans(
        in directory: URL, preserving source: URL,
        maximumScannedEntries: Int = 256, maximumRemovals: Int = 8
    ) -> PruneResult {
        let empty = PruneResult(scanned: 0, removed: 0)
        guard maximumScannedEntries > 0, maximumRemovals > 0 else { return empty }
        var rootInfo = stat()
        var sourceInfo = stat()
        guard Darwin.lstat(directory.path, &rootInfo) == 0,
              rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              Darwin.lstat(source.path, &sourceInfo) == 0,
              sourceInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return empty }
        let rootFD = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return empty }
        var openedInfo = stat()
        guard Darwin.fstat(rootFD, &openedInfo) == 0,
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
            guard ownsPreviousSessionName(name) else { continue }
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

    private static func ownsPreviousSessionName(_ name: String) -> Bool {
        let file = URL(fileURLWithPath: name)
        guard file.pathExtension == "mov" || file.pathExtension == "img" else { return false }
        let stem = file.deletingPathExtension().lastPathComponent
        guard stem.hasPrefix(prefix) else { return false }
        let identifiers = stem.dropFirst(prefix.count).split(separator: "-")
        guard identifiers.count == 10 else { return false }
        let session = identifiers.prefix(5).joined(separator: "-")
        let item = identifiers.suffix(5).joined(separator: "-")
        return UUID(uuidString: session) != nil &&
            UUID(uuidString: item) != nil && session != sessionID
    }
}

/// The picker may release its file before frame extraction finishes. Keep our
/// bounded copy until the last importer owner goes away, including cancellation.
nonisolated final class EagleComposerImportLease: Sendable {
    let url: URL
    private let identity: EagleOwnedFileIdentity?

    init(_ url: URL) {
        self.url = url
        identity = EagleOwnedFileIdentity(regularFileAt: url)
    }
    deinit { identity?.removeIfOwned(at: url) }
}

nonisolated struct EagleComposerMovie: Transferable, Sendable {
    // Composer extracts a frame; use Eagle's existing wallpaper movie ceiling
    // rather than allowing an unbounded PhotosPicker copy into tmp.
    static let maximumBytes = 512 * 1024 * 1024

    let url: URL
    private let lease: EagleComposerImportLease

    private init(url: URL) {
        self.url = url
        lease = EagleComposerImportLease(url)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            try importedCopy(from: received.file)
        }
    }

    static func importedCopy(
        from source: URL,
        in temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> Self {
        let destination = try EagleComposerDrafts.destination(
            in: temporaryDirectory, fileExtension: "mov", preserving: source
        )
        do {
            try EagleBoundedDownloadedData.copyLocalFile(
                source, to: destination, maximumBytes: maximumBytes
            )
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw EagleComposerError.videoTooLarge
        }
        return Self(url: destination)
    }
}

nonisolated enum EagleComposerVideo {
    private struct CandidateFrame: @unchecked Sendable {
        let image: CGImage
    }

    private final class GeneratorCancellation: @unchecked Sendable {
        let generator: AVAssetImageGenerator
        init(_ generator: AVAssetImageGenerator) { self.generator = generator }
        func cancel() { generator.cancelAllCGImageGeneration() }
    }

    static func bestFrame(from url: URL) async throws -> UIImage {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        try Task.checkCancellation()
        guard duration.seconds.isFinite, duration.seconds > 0 else {
            throw EagleComposerError.videoFrameFailed
        }

        let fractions: [Double] = [0.08, 0.20, 0.34, 0.50, 0.66, 0.80, 0.92]
        let ticks = Set(fractions.map {
            CMTime(
                seconds: min(max(0, duration.seconds * $0), max(0, duration.seconds - 0.001)),
                preferredTimescale: 600
            ).value
        })
        let times = ticks.sorted().map { NSValue(time: CMTime(value: $0, timescale: 600)) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)

        let cancellation = GeneratorCancellation(generator)
        let batch = EagleComposerFrameBatch<CandidateFrame>(
            expectedKeys: ticks,
            fallbackError: EagleComposerError.videoFrameFailed,
            cancelGeneration: { cancellation.cancel() }
        )
        let frames: [CandidateFrame]
        do {
            frames = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    batch.start(continuation) {
                        generator.generateCGImagesAsynchronously(forTimes: times) { [weak batch]
                            requested, image, _, result, error in
                            let key = CMTimeConvertScale(
                                requested, timescale: 600, method: .roundHalfAwayFromZero
                            ).value
                            batch?.receive(
                                key: key,
                                frame: result == .succeeded ? image.map(CandidateFrame.init) : nil,
                                error: error
                            )
                        }
                    }
                    // Bound a missing AVFoundation callback. Preserve any frames
                    // already decoded when the deadline expires.
                    batch.armWatchdog(afterNanoseconds: 90_000_000_000)
                }
            } onCancel: {
                batch.cancel()
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
        var best: (image: UIImage, score: Double)?
        for frame in frames {
            try Task.checkCancellation()
            let image = UIImage(cgImage: frame.image).composerNormalized
            let score = EagleComposerFocusAnalyzer.videoFrameScore(image)
            if let current = best {
                if score > current.score { best = (image, score) }
            } else {
                best = (image, score)
            }
        }
        guard let best else { throw EagleComposerError.videoFrameFailed }
        try Task.checkCancellation()
        return best.image
    }
}
