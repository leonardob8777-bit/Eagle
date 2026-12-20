import AVFoundation
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Names render work by process session so a new launch can remove only its
/// own abandoned frame directories without touching an active render.
nonisolated struct EagleCustomMediaFrameDirectoryIdentity: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return nil }
        device = info.st_dev
        inode = info.st_ino
    }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    func matches(_ info: stat) -> Bool {
        info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) &&
            info.st_dev == device && info.st_ino == inode
    }
}

nonisolated struct EagleCustomMediaFrameFileIdentity: Sendable {
    let name: String
    let identity: EagleOwnedFileIdentity

    init?(at url: URL) {
        guard let identity = EagleOwnedFileIdentity(regularFileAt: url) else { return nil }
        name = url.lastPathComponent
        self.identity = identity
    }

    init(name: String, info: stat) {
        self.name = name
        identity = EagleOwnedFileIdentity(info)
    }

    init(name: String, identity: EagleOwnedFileIdentity) {
        self.name = name
        self.identity = identity
    }

    func matches(_ other: Self) -> Bool {
        name == other.name && identity == other.identity
    }
}

nonisolated enum EagleCustomMediaFrameDrafts {
    static let sessionID = UUID()
    private static let prefix = "EagleCustomFrames-"
    private static let directoryName = "EagleFrameDrafts"
    private static let maximumFrames = 17
    private static let maximumFrameBytes: off_t = 2 * 1_048_576

    /// A shared tmp scan can stop at its cap before seeing old frame packages.
    /// Keep new packages in a private directory whose direct filesystem type
    /// and owner are verified before cleanup or render writes.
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

    static func newDirectory(in temporaryDirectory: URL) -> URL {
        temporaryDirectory.appendingPathComponent(
            "\(prefix)\(sessionID.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
    }

    @discardableResult
    static func pruneOrphans(
        in temporaryDirectory: URL,
        currentSession: UUID = sessionID,
        maximumRemovals: Int = 8,
        maximumScannedEntries: Int = 256
    ) -> Int {
        var rootInfo = stat()
        guard maximumRemovals > 0, maximumScannedEntries > 0,
              lstat(temporaryDirectory.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { return 0 }
        let rootFD = temporaryDirectory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return 0 }
        defer { _ = Darwin.close(rootFD) }
        var openedRoot = stat()
        guard fstat(rootFD, &openedRoot) == 0,
              openedRoot.st_dev == rootInfo.st_dev,
              openedRoot.st_ino == rootInfo.st_ino else { return 0 }
        let scanFD = dup(rootFD)
        guard scanFD >= 0 else { return 0 }
        guard let stream = fdopendir(scanFD) else {
            _ = Darwin.close(scanFD)
            return 0
        }
        defer { closedir(stream) }
        var removed = 0
        var scanned = 0
        while scanned < maximumScannedEntries,
              removed < maximumRemovals,
              let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            scanned += 1
            guard name.hasPrefix(prefix),
                  isPreviousPackage(String(name.dropFirst(prefix.count)),
                                    currentSession: currentSession) else { continue }
            var entryInfo = stat()
            guard name.withCString({ fstatat(rootFD, $0, &entryInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { continue }
            if removePackage(in: rootFD, named: name,
                             identity: EagleCustomMediaFrameDirectoryIdentity(entryInfo)) {
                removed += 1
            }
        }
        return removed
    }

    /// A render owns only direct, bounded frameNN.png files. An unexpected
    /// child leaves the directory intact; recursive path removal is unsafe.
    @discardableResult
    static func removeOwnedPackage(
        at directory: URL,
        identity: EagleCustomMediaFrameDirectoryIdentity,
        expectedFrames: [EagleCustomMediaFrameFileIdentity]? = nil
    ) -> Bool {
        let parent = directory.deletingLastPathComponent()
        guard let parentIdentity = EagleCustomMediaFrameDirectoryIdentity(parent) else { return false }
        let rootFD = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { return false }
        defer { _ = Darwin.close(rootFD) }
        var openedRoot = stat()
        guard fstat(rootFD, &openedRoot) == 0,
              parentIdentity.matches(openedRoot) else { return false }
        return removePackage(in: rootFD, named: directory.lastPathComponent,
                             identity: identity, expectedFrames: expectedFrames)
    }

    private static func removePackage(
        in rootFD: Int32, named name: String,
        identity: EagleCustomMediaFrameDirectoryIdentity,
        expectedFrames: [EagleCustomMediaFrameFileIdentity]? = nil
    ) -> Bool {
        var namedInfo = stat()
        guard name.withCString({ fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo) else { return false }
        let directoryFD = name.withCString {
            openat(rootFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryFD >= 0 else { return false }
        defer { _ = Darwin.close(directoryFD) }
        var openedInfo = stat()
        guard fstat(directoryFD, &openedInfo) == 0,
              identity.matches(openedInfo) else { return false }
        let scanFD = dup(directoryFD)
        guard scanFD >= 0 else { return false }
        guard let stream = fdopendir(scanFD) else {
            _ = Darwin.close(scanFD)
            return false
        }
        var frames: [EagleCustomMediaFrameFileIdentity] = []
        var valid = true
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { valid = false }
                break
            }
            let frameName = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            guard frameName != ".", frameName != ".." else { continue }
            guard frames.count < maximumFrames, isFrameName(frameName) else {
                valid = false
                break
            }
            var frameInfo = stat()
            guard frameName.withCString({ fstatat(directoryFD, $0, &frameInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
                  frameInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  frameInfo.st_nlink == 1,
                  frameInfo.st_size >= 0,
                  frameInfo.st_size <= maximumFrameBytes else {
                valid = false
                break
            }
            frames.append(EagleCustomMediaFrameFileIdentity(name: frameName, info: frameInfo))
        }
        closedir(stream)
        guard valid,
              name.withCString({ fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo) else { return false }
        if let expectedFrames {
            guard frames.count == expectedFrames.count,
                  frames.allSatisfy({ found in
                      expectedFrames.contains(where: { $0.matches(found) })
                  }) else { return false }
        }
        for frame in frames {
            var current = stat()
            guard frame.name.withCString({ fstatat(directoryFD, $0, &current, AT_SYMLINK_NOFOLLOW) }) == 0,
                  current.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  current.st_nlink == 1,
                  current.st_size >= 0,
                  current.st_size <= maximumFrameBytes,
                  EagleOwnedFileIdentity(current) == frame.identity,
                  frame.name.withCString({ unlinkat(directoryFD, $0, 0) }) == 0 else { return false }
        }
        guard name.withCString({ fstatat(rootFD, $0, &namedInfo, AT_SYMLINK_NOFOLLOW) }) == 0,
              identity.matches(namedInfo) else { return false }
        return name.withCString { unlinkat(rootFD, $0, AT_REMOVEDIR) } == 0
    }

    private static func isFrameName(_ name: String) -> Bool {
        guard name.count == 11, name.hasPrefix("frame"), name.hasSuffix(".png") else { return false }
        let digits = name.dropFirst(5).prefix(2)
        guard let number = Int(digits) else { return false }
        return (1...maximumFrames).contains(number) &&
            name == String(format: "frame%02d.png", number)
    }

    private static func isPreviousPackage(_ identifier: String, currentSession: UUID) -> Bool {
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
    let frameSHA256: [String]
    private let identity: EagleCustomMediaFrameDirectoryIdentity
    private let frames: [EagleCustomMediaFrameFileIdentity]

    init(directory: URL, frameCount: Int, duration: Double,
         identity: EagleCustomMediaFrameDirectoryIdentity,
         frames: [EagleCustomMediaFrameFileIdentity], frameSHA256: [String] = []) {
        self.directory = directory
        self.frameCount = frameCount
        self.duration = duration
        self.identity = identity
        self.frames = frames
        self.frameSHA256 = frameSHA256
    }

    deinit {
        EagleCustomMediaFrameDrafts.removeOwnedPackage(
            at: directory, identity: identity, expectedFrames: frames
        )
    }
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
        // Old releases placed frame packages directly under shared tmp.
        EagleCustomMediaFrameDrafts.pruneOrphans(in: fm.temporaryDirectory)
        let drafts = try EagleCustomMediaFrameDrafts.ownedDirectory(in: fm.temporaryDirectory)
        EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts)
        let directory = EagleCustomMediaFrameDrafts.newDirectory(in: drafts)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        guard let identity = EagleCustomMediaFrameDirectoryIdentity(directory) else {
            throw EagleCustomMediaError.invalidImage
        }
        var ownedFrames: [EagleCustomMediaFrameFileIdentity] = []
        var frameSHA256: [String] = []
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
                let frameURL = directory.appendingPathComponent(
                    String(format: "frame%02d.png", index + 1)
                )
                let frameIdentity = try EagleBoundedDownloadedData.writeLocalData(
                    bytes, to: frameURL, maximumBytes: maxFrameBytes
                )
                ownedFrames.append(EagleCustomMediaFrameFileIdentity(
                    name: frameURL.lastPathComponent, identity: frameIdentity
                ))
                frameSHA256.append(
                    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                )
                guard let currentDirectory = EagleCustomMediaFrameDirectoryIdentity(directory),
                      currentDirectory == identity else {
                    throw EagleCustomMediaError.invalidImage
                }
            }
            return EagleCustomMediaFramePackage(
                directory: directory, frameCount: frameCount, duration: duration,
                identity: identity, frames: ownedFrames, frameSHA256: frameSHA256
            )
        } catch {
            EagleCustomMediaFrameDrafts.removeOwnedPackage(
                at: directory, identity: identity, expectedFrames: ownedFrames
            )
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
        let width = asset.surface == .island ? 1200 : EagleCustomMediaDockCanvas.pixelWidth
        let height = asset.surface == .island ? 500 : EagleCustomMediaDockCanvas.pixelHeight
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
