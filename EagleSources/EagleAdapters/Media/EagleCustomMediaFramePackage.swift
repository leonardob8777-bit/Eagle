import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Names render work by process session so a new launch can remove only its
/// own abandoned frame directories without touching an active render.
nonisolated enum EagleCustomMediaFrameDrafts {
    static let sessionID = UUID()
    private static let prefix = "EagleCustomFrames-"

    static func newDirectory(in temporaryDirectory: URL) -> URL {
        temporaryDirectory.appendingPathComponent(
            "\(prefix)\(sessionID.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
    }

    @discardableResult
    static func pruneOrphans(
        in temporaryDirectory: URL,
        currentSession: UUID = sessionID,
        fileManager: FileManager = .default,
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
        var removed = 0
        var scanned = 0
        while scanned < maximumScannedEntries,
              removed < maximumRemovals,
              let entry = entries.nextObject() as? URL {
            scanned += 1
            guard entry.deletingLastPathComponent().standardizedFileURL ==
                    temporaryDirectory.standardizedFileURL else { continue }
            let name = entry.lastPathComponent
            guard name.hasPrefix(prefix),
                  isPreviousPackage(String(name.dropFirst(prefix.count)),
                                    currentSession: currentSession) else { continue }
            var entryInfo = stat()
            guard lstat(entry.path, &entryInfo) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { continue }
            do {
                try fileManager.removeItem(at: entry)
                removed += 1
            } catch { continue }
        }
        return removed
    }

    private static func isPreviousPackage(_ identifier: String, currentSession: UUID) -> Bool {
        // Earlier builds created EagleCustomFrames-<UUID>.
        if UUID(uuidString: identifier) != nil { return true }
        let parts = identifier.split(separator: "-")
        guard parts.count == 10,
              let session = UUID(uuidString: parts.prefix(5).joined(separator: "-")),
              UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil else { return false }
        return session != currentSession
    }
}

/// A short-lived, validated frame directory for the existing Island/Dock
/// native renderers. SpringBoard receives PNG pixels, never a user video URL.
nonisolated final class EagleCustomMediaFramePackage: @unchecked Sendable {
    let directory: URL
    let frameCount: Int
    let duration: Double

    init(directory: URL, frameCount: Int, duration: Double) {
        self.directory = directory
        self.frameCount = frameCount
        self.duration = duration
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

private nonisolated final class EagleCustomMediaMask: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

nonisolated enum EagleCustomMediaVideoTimeline {
    static let framesPerLoop = 17
    static let framesPerSecond = 6.0
    static var loopDuration: Double { Double(framesPerLoop) / framesPerSecond }

    static func firstFrameSecond(for track: AVAssetTrack, duration: Double) async -> Double {
        guard duration.isFinite, duration > 0,
              let segments = try? await track.load(.segments) else { return 0 }
        return segments.lazy
            .filter { !$0.isEmpty && $0.timeMapping.target.duration.seconds > 0 }
            .map { $0.timeMapping.target.start.seconds }
            .filter { $0.isFinite && $0 >= 0 && $0 < duration }
            .min() ?? 0
    }

    static func frameSecond(index: Int, fps: Double, duration: Double, first: Double) throws -> Double {
        let playableDuration = duration - first
        guard playableDuration.isFinite, playableDuration > 0,
              first.isFinite, first >= 0, fps.isFinite, fps > 0 else {
            throw EagleCustomMediaError.invalidVideo
        }
        let relative = (Double(index) / fps).truncatingRemainder(dividingBy: playableDuration)
        return min(first + relative, max(first, duration - 0.001))
    }

    /// The local player and native frame package must begin at the same valid
    /// video timestamp. Edited movies can have an empty track interval at zero.
    static func previewLoopRange(assetDuration: CMTime, savedDuration: Double, first: Double) -> CMTimeRange? {
        guard assetDuration.isNumeric, assetDuration.seconds.isFinite,
              assetDuration.seconds > 0,
              assetDuration.seconds <= EagleCustomMediaPolicy.maxDuration,
              savedDuration.isFinite, savedDuration > 0,
              savedDuration <= EagleCustomMediaPolicy.maxDuration,
              first.isFinite, first >= 0 else { return nil }
        let loadedEnd = CMTimeConvertScale(assetDuration, timescale: 600_000, method: .roundTowardZero)
        let savedEnd = CMTime(seconds: savedDuration, preferredTimescale: 600_000)
        let end = CMTimeCompare(loadedEnd, savedEnd) < 0 ? loadedEnd : savedEnd
        let start = CMTime(seconds: first, preferredTimescale: 600_000)
        guard CMTimeCompare(start, end) < 0 else { return nil }
        let available = CMTimeSubtract(end, start)
        let loop = CMTime(seconds: loopDuration, preferredTimescale: 600_000)
        return CMTimeRange(
            start: start,
            duration: CMTimeCompare(available, loop) < 0 ? available : loop
        )
    }
}

nonisolated enum EagleCustomMediaFrameRenderer {
    private static let fps = EagleCustomMediaVideoTimeline.framesPerSecond
    private static let animatedFrameCount = EagleCustomMediaVideoTimeline.framesPerLoop
    private static let maxFrameBytes = 2 * 1_048_576
    private static let maxPackageBytes = 30 * 1_048_576

    @MainActor
    static func prepare(
        asset: EagleCustomMediaAsset,
        source: URL
    ) async throws -> EagleCustomMediaFramePackage {
        guard asset.surface == .island || asset.surface == .dock,
              asset.edit.isValid, source.isFileURL else {
            throw EagleCustomMediaError.unsupportedFormat
        }
        let maskImage: CGImage?
        if asset.surface == .island {
            #if canImport(UIKit)
            guard let image = UIImage(named: "PhotoAuraVortex")?.cgImage,
                  image.width == 1200, image.height == 500 else {
                throw EagleCustomMediaError.invalidImage
            }
            maskImage = image
            #else
            throw EagleCustomMediaError.invalidImage
            #endif
        } else {
            maskImage = nil
        }
        return try await prepare(asset: asset, source: source, maskImage: maskImage)
    }

    @MainActor
    static func prepare(
        asset: EagleCustomMediaAsset,
        source: URL,
        maskImage: CGImage?
    ) async throws -> EagleCustomMediaFramePackage {
        guard asset.edit.isValid, source.isFileURL,
              asset.surface == .dock || maskImage != nil else {
            throw EagleCustomMediaError.invalidImage
        }
        let firstVideoFrameSecond: Double
        if asset.kind == .video {
            guard let duration = asset.duration,
                  let track = try await AVURLAsset(url: source).loadTracks(withMediaType: .video).first else {
                throw EagleCustomMediaError.invalidVideo
            }
            firstVideoFrameSecond = await EagleCustomMediaVideoTimeline.firstFrameSecond(
                for: track, duration: duration
            )
        } else {
            firstVideoFrameSecond = 0
        }
        let mask = maskImage.map(EagleCustomMediaMask.init)
        let worker = Task.detached(priority: .userInitiated) {
            try render(asset: asset, source: source, mask: mask,
                       firstVideoFrameSecond: firstVideoFrameSecond)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    private static func render(
        asset: EagleCustomMediaAsset,
        source: URL,
        mask: EagleCustomMediaMask?,
        firstVideoFrameSecond: Double
    ) throws -> EagleCustomMediaFramePackage {
        try Task.checkCancellation()
        let fm = FileManager.default
        EagleCustomMediaFrameDrafts.pruneOrphans(in: fm.temporaryDirectory, fileManager: fm)
        let directory = EagleCustomMediaFrameDrafts.newDirectory(in: fm.temporaryDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            let animated = asset.kind == .video
            let frameCount = asset.surface == .island || animated ? animatedFrameCount : 1
            let duration = animated ? EagleCustomMediaVideoTimeline.loopDuration : 1
            let imageSource: CGImageSource?
            let generator: AVAssetImageGenerator?
            if animated {
                let movie = AVURLAsset(url: source)
                let video = AVAssetImageGenerator(asset: movie)
                video.appliesPreferredTrackTransform = true
                video.maximumSize = CGSize(width: 1600, height: 1600)
                video.requestedTimeToleranceBefore = .zero
                video.requestedTimeToleranceAfter = .zero
                generator = video
                imageSource = nil
            } else {
                guard let image = CGImageSourceCreateWithURL(
                    source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
                ) else { throw EagleCustomMediaError.invalidImage }
                imageSource = image
                generator = nil
            }
            var total = 0
            var stillBytes: Data?
            for index in 0..<frameCount {
                try Task.checkCancellation()
                let bytes: Data
                if let stillBytes {
                    bytes = stillBytes
                } else {
                    bytes = try autoreleasepool {
                        let frame: CGImage
                        if let generator {
                            guard let clipDuration = asset.duration, clipDuration > 0 else {
                                throw EagleCustomMediaError.invalidVideo
                            }
                            let seconds = try EagleCustomMediaVideoTimeline.frameSecond(
                                index: index, fps: fps, duration: clipDuration,
                                first: firstVideoFrameSecond
                            )
                            frame = try generator.copyCGImage(
                                at: CMTime(seconds: seconds, preferredTimescale: 600_000), actualTime: nil
                            )
                        } else if let imageSource {
                            frame = try boundedStillFrame(imageSource)
                        } else {
                            throw EagleCustomMediaError.invalidImage
                        }
                        return try encode(frame: frame, asset: asset, mask: mask?.image)
                    }
                    if !animated { stillBytes = bytes }
                }
                guard bytes.count > 0, bytes.count <= maxFrameBytes,
                      total <= maxPackageBytes - bytes.count else {
                    throw EagleCustomMediaError.fileTooLarge
                }
                total += bytes.count
                try bytes.write(
                    to: directory.appendingPathComponent(String(format: "frame%02d.png", index + 1)),
                    options: .withoutOverwriting
                )
            }
            return EagleCustomMediaFramePackage(
                directory: directory, frameCount: frameCount, duration: duration
            )
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    /// GIFs can retain a large first frame in the library. Ask ImageIO for a
    /// bounded thumbnail before the 1200/1146-pixel Gallery render.
    static func boundedStillFrame(_ source: CGImageSource) throws -> CGImage {
        guard CGImageSourceGetCount(source) > 0 else {
            throw EagleCustomMediaError.invalidImage
        }
        let frame = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = container?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let width = (frame?[kCGImagePropertyPixelWidth] as? Int) ??
            (gif?[kCGImagePropertyGIFCanvasPixelWidth] as? Int)
        let height = (frame?[kCGImagePropertyPixelHeight] as? Int) ??
            (gif?[kCGImagePropertyGIFCanvasPixelHeight] as? Int)
        guard let width, let height,
              EagleCustomMediaPolicy.validDimensions(
                width: width, height: height, source: false
              ) else {
            throw EagleCustomMediaError.invalidDimensions
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: EagleCustomMediaPolicy.photoDecodeDimension
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              EagleCustomMediaPolicy.validDimensions(
                width: image.width, height: image.height, source: false
              ), max(image.width, image.height) <= EagleCustomMediaPolicy.photoDecodeDimension else {
            throw EagleCustomMediaError.invalidImage
        }
        return image
    }

    private static func encode(
        frame: CGImage,
        asset: EagleCustomMediaAsset,
        mask: CGImage?
    ) throws -> Data {
        let width = asset.surface == .island ? 1200 : 1146
        let height = asset.surface == .island ? 500 : 318
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw EagleCustomMediaError.invalidImage }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(bounds)
        if asset.surface == .dock {
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: CGFloat(height) / 2,
                                   cornerHeight: CGFloat(height) / 2, transform: nil))
            context.clip()
            context.setAlpha(asset.edit.opacity)
        } else if mask == nil {
            throw EagleCustomMediaError.invalidImage
        }
        context.interpolationQuality = .high
        let sourceWidth = CGFloat(frame.width)
        let sourceHeight = CGFloat(frame.height)
        let base = asset.edit.cropMode == .fill
            ? max(CGFloat(width) / sourceWidth, CGFloat(height) / sourceHeight)
            : min(CGFloat(width) / sourceWidth, CGFloat(height) / sourceHeight)
        let scale = base * asset.edit.scale
        let drawnWidth = sourceWidth * scale
        let drawnHeight = sourceHeight * scale
        let x = (CGFloat(width) - drawnWidth) / 2 + asset.edit.offsetX * CGFloat(width) / 2
        let y = (CGFloat(height) - drawnHeight) / 2 - asset.edit.offsetY * CGFloat(height) / 2
        context.draw(frame, in: CGRect(x: x, y: y, width: drawnWidth, height: drawnHeight))
        if let mask {
            context.setBlendMode(.destinationIn)
            context.setAlpha(1)
            context.draw(mask, in: bounds)
        }
        guard let output = context.makeImage() else { throw EagleCustomMediaError.invalidImage }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { throw EagleCustomMediaError.invalidImage }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw EagleCustomMediaError.invalidImage
        }
        return data as Data
    }
}
