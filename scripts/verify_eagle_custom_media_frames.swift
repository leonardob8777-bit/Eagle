import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum CustomFrameChecks {
    static func main() async throws {
        if CommandLine.arguments.contains("--partial-write") {
            try await verifyPartialRenderCleanup()
            return
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-custom-frame-check-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let drafts = temp.appendingPathComponent("drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: false)
        let activeDraft = EagleCustomMediaFrameDrafts.newDirectory(in: drafts)
        let oldDraft = drafts.appendingPathComponent(
            "EagleCustomFrames-\(UUID().uuidString)-\(UUID().uuidString)", isDirectory: true
        )
        let legacyDraft = drafts.appendingPathComponent(
            "EagleCustomFrames-\(UUID().uuidString)", isDirectory: true
        )
        let unrelated = drafts.appendingPathComponent("OtherFrames-\(UUID().uuidString)")
        let malformed = drafts.appendingPathComponent("EagleCustomFrames-not-a-uuid")
        for directory in [activeDraft, oldDraft, legacyDraft, unrelated, malformed] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let linkedDraft = drafts.appendingPathComponent("EagleCustomFrames-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: linkedDraft, withDestinationURL: unrelated)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(
            in: drafts, maximumRemovals: 1
        ) == 1)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(
            in: drafts, maximumRemovals: 1
        ) == 0)
        precondition(!FileManager.default.fileExists(atPath: oldDraft.path))
        // Older UUID-only names have no session receipt, so preserve them.
        precondition(FileManager.default.fileExists(atPath: legacyDraft.path))
        for kept in [activeDraft, legacyDraft, unrelated, malformed, linkedDraft] {
            precondition(FileManager.default.fileExists(atPath: kept.path))
        }
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)

        func ownedDirectory() throws -> URL {
            let url = drafts.appendingPathComponent(
                "EagleCustomFrames-\(UUID().uuidString)-\(UUID().uuidString)", isDirectory: true
            )
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        func frame(_ directory: URL, number: Int = 1) throws -> URL {
            let url = directory.appendingPathComponent(String(format: "frame%02d.png", number))
            try Data([1, 2, 3]).write(to: url)
            return url
        }
        let crashed = try ownedDirectory()
        _ = try frame(crashed)
        _ = try frame(crashed, number: 17)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 1)
        precondition(!FileManager.default.fileExists(atPath: crashed.path),
                     "A known abandoned frame package was retained")

        let nested = try ownedDirectory()
        let nestedFrame = try frame(nested)
        try FileManager.default.createDirectory(
            at: nested.appendingPathComponent("unrelated"), withIntermediateDirectories: false
        )
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)
        precondition(FileManager.default.fileExists(atPath: nestedFrame.path),
                     "Prune deleted a frame before checking all children")

        let outsideFrame = temp.appendingPathComponent("outside-frame.png")
        try Data([7]).write(to: outsideFrame)
        let hardlinked = try ownedDirectory()
        try FileManager.default.linkItem(
            at: outsideFrame, to: hardlinked.appendingPathComponent("frame01.png")
        )
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)
        let outsideBytes = try Data(contentsOf: outsideFrame)
        precondition(outsideBytes == Data([7]))

        let linked = try ownedDirectory()
        let linkedFrame = linked.appendingPathComponent("frame01.png")
        try FileManager.default.createSymbolicLink(at: linkedFrame, withDestinationURL: outsideFrame)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)
        precondition(FileManager.default.fileExists(atPath: linkedFrame.path))

        let oversized = try ownedDirectory()
        let oversizedFrame = try frame(oversized)
        let oversizedHandle = try FileHandle(forWritingTo: oversizedFrame)
        try oversizedHandle.truncate(atOffset: 2 * 1_048_576 + 1)
        try oversizedHandle.close()
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)
        precondition(FileManager.default.fileExists(atPath: oversizedFrame.path))

        let leased = EagleCustomMediaFrameDrafts.newDirectory(in: drafts)
        try FileManager.default.createDirectory(at: leased, withIntermediateDirectories: false)
        _ = try frame(leased)
        var package: EagleCustomMediaFramePackage? = EagleCustomMediaFramePackage(
            directory: leased, frameCount: 1, duration: 1,
            identity: EagleCustomMediaFrameDirectoryIdentity(leased)!,
            frames: [EagleCustomMediaFrameFileIdentity(
                at: leased.appendingPathComponent("frame01.png")
            )!]
        )
        precondition(package?.directory == leased)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: drafts) == 0)
        precondition(FileManager.default.fileExists(
            atPath: leased.appendingPathComponent("frame01.png").path
        ), "Prune removed an active package")
        package = nil
        precondition(!FileManager.default.fileExists(atPath: leased.path),
                     "The active package was not removed after its final owner released it")

        let swapped = try ownedDirectory()
        _ = try frame(swapped)
        var swappedPackage: EagleCustomMediaFramePackage? = EagleCustomMediaFramePackage(
            directory: swapped, frameCount: 1, duration: 1,
            identity: EagleCustomMediaFrameDirectoryIdentity(swapped)!,
            frames: [EagleCustomMediaFrameFileIdentity(
                at: swapped.appendingPathComponent("frame01.png")
            )!]
        )
        precondition(swappedPackage?.directory == swapped)
        let relocated = temp.appendingPathComponent("relocated-original", isDirectory: true)
        try FileManager.default.moveItem(at: swapped, to: relocated)
        try FileManager.default.createDirectory(at: swapped, withIntermediateDirectories: false)
        let replacementFrame = try frame(swapped)
        swappedPackage = nil
        precondition(FileManager.default.fileExists(atPath: replacementFrame.path))
        precondition(FileManager.default.fileExists(
            atPath: relocated.appendingPathComponent("frame01.png").path
        ), "Lease removed a replacement directory or its relocated original")

        let linkedRoot = try ownedDirectory()
        _ = try frame(linkedRoot)
        var linkedPackage: EagleCustomMediaFramePackage? = EagleCustomMediaFramePackage(
            directory: linkedRoot, frameCount: 1, duration: 1,
            identity: EagleCustomMediaFrameDirectoryIdentity(linkedRoot)!,
            frames: [EagleCustomMediaFrameFileIdentity(
                at: linkedRoot.appendingPathComponent("frame01.png")
            )!]
        )
        precondition(linkedPackage?.directory == linkedRoot)
        let relocatedLink = temp.appendingPathComponent("relocated-link", isDirectory: true)
        try FileManager.default.moveItem(at: linkedRoot, to: relocatedLink)
        try FileManager.default.createSymbolicLink(at: linkedRoot, withDestinationURL: unrelated)
        linkedPackage = nil
        precondition(FileManager.default.fileExists(atPath: linkedRoot.path))
        precondition(FileManager.default.fileExists(atPath: unrelated.path))
        precondition(FileManager.default.fileExists(
            atPath: relocatedLink.appendingPathComponent("frame01.png").path
        ), "Lease followed a replacement root symlink")

        let replacedFrameDirectory = EagleCustomMediaFrameDrafts.newDirectory(in: drafts)
        try FileManager.default.createDirectory(
            at: replacedFrameDirectory, withIntermediateDirectories: false
        )
        let originalFrame = try frame(replacedFrameDirectory)
        var replacedFramePackage: EagleCustomMediaFramePackage? = EagleCustomMediaFramePackage(
            directory: replacedFrameDirectory, frameCount: 1, duration: 1,
            identity: EagleCustomMediaFrameDirectoryIdentity(replacedFrameDirectory)!,
            frames: [EagleCustomMediaFrameFileIdentity(at: originalFrame)!]
        )
        precondition(replacedFramePackage?.directory == replacedFrameDirectory)
        let relocatedFrame = temp.appendingPathComponent("relocated-frame.png")
        try FileManager.default.moveItem(at: originalFrame, to: relocatedFrame)
        let substituteFrame = try frame(replacedFrameDirectory)
        replacedFramePackage = nil
        precondition(FileManager.default.fileExists(atPath: substituteFrame.path))
        precondition(FileManager.default.fileExists(atPath: relocatedFrame.path),
                     "Lease deleted a replacement frame with the same name")

        let crowded = temp.appendingPathComponent("crowded-frames", isDirectory: true)
        try FileManager.default.createDirectory(at: crowded, withIntermediateDirectories: false)
        let currentDraftInCrowd = EagleCustomMediaFrameDrafts.newDirectory(in: crowded)
        try FileManager.default.createDirectory(at: currentDraftInCrowd, withIntermediateDirectories: false)
        let staleDrafts = (0..<20).map { _ in
            crowded.appendingPathComponent(
                "EagleCustomFrames-\(UUID().uuidString)-\(UUID().uuidString)", isDirectory: true
            )
        }
        for directory in staleDrafts {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        for index in 0..<320 {
            try Data([1]).write(to: crowded.appendingPathComponent("unrelated-\(index).tmp"))
        }
        let limited = EagleCustomMediaFrameDrafts.pruneOrphans(
            in: crowded, maximumRemovals: 40, maximumScannedEntries: 10
        )
        precondition(limited <= 10)
        let lateDrafts = staleDrafts.filter { FileManager.default.fileExists(atPath: $0.path) }
        precondition(lateDrafts.count >= 10, "Scan cap must leave late frames for a later pass")
        precondition(FileManager.default.fileExists(atPath: currentDraftInCrowd.path))
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(
            in: crowded, maximumRemovals: 40, maximumScannedEntries: 1_024
        ) == lateDrafts.count)
        precondition(staleDrafts.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        precondition(FileManager.default.fileExists(atPath: currentDraftInCrowd.path))
        let crowdedAlias = temp.appendingPathComponent("crowded-frames-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: crowdedAlias, withDestinationURL: crowded)
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(in: crowdedAlias) == 0,
                     "Prune followed a root symlink")

        // Characterize the shared-temp scan limit before routing new frame
        // packages through their own directory. Select a stale package after
        // 256 unrelated entries in the exact readdir order used by prune.
        let starved = temp.appendingPathComponent("starved-frames", isDirectory: true)
        try FileManager.default.createDirectory(at: starved, withIntermediateDirectories: false)
        for index in 0..<600 {
            try Data([1]).write(to: starved.appendingPathComponent(
                String(format: "unrelated-%04d.tmp", index)
            ))
        }
        let hiddenNames = (0..<40).map { _ in
            "EagleCustomFrames-\(UUID().uuidString)-\(UUID().uuidString)"
        }
        for name in hiddenNames {
            try FileManager.default.createDirectory(
                at: starved.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: false
            )
        }
        guard let stream = opendir(starved.path) else { preconditionFailure("Cannot list test directory") }
        var unrelatedAhead = 0
        var anchor: String?
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes -> String in
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            if name.hasPrefix("unrelated-") { unrelatedAhead += 1 }
            if unrelatedAhead >= 256 && hiddenNames.contains(name) {
                anchor = name
                break
            }
        }
        closedir(stream)
        guard let anchor else { preconditionFailure("Host did not place a stale package beyond scan cap") }
        for _ in 0..<20 { _ = EagleCustomMediaFrameDrafts.pruneOrphans(in: starved) }
        precondition(FileManager.default.fileExists(
            atPath: starved.appendingPathComponent(anchor).path
        ), "Shared tmp scan unexpectedly reached the late package")
        let privateDrafts = try EagleCustomMediaFrameDrafts.ownedDirectory(in: starved)
        let privateStale = EagleCustomMediaFrameDrafts.newDirectory(in: privateDrafts)
        try FileManager.default.createDirectory(
            at: privateStale, withIntermediateDirectories: false
        )
        precondition(EagleCustomMediaFrameDrafts.pruneOrphans(
            in: privateDrafts, currentSession: UUID()
        ) == 1 && !FileManager.default.fileExists(atPath: privateStale.path),
        "Private frame draft root did not reach its stale package")
        let linkedDraftRoot = temp.appendingPathComponent("linked-frame-root", isDirectory: true)
        try FileManager.default.createDirectory(at: linkedDraftRoot, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(
            at: linkedDraftRoot.appendingPathComponent("EagleFrameDrafts", isDirectory: true),
            withDestinationURL: privateDrafts
        )
        precondition((try? EagleCustomMediaFrameDrafts.ownedDirectory(in: linkedDraftRoot)) == nil,
                     "Symlinked frame draft root was accepted")
        let writableDraftRoot = temp.appendingPathComponent("writable-frame-root", isDirectory: true)
        try FileManager.default.createDirectory(at: writableDraftRoot, withIntermediateDirectories: false)
        let writablePrivate = writableDraftRoot.appendingPathComponent("EagleFrameDrafts", isDirectory: true)
        try FileManager.default.createDirectory(at: writablePrivate, withIntermediateDirectories: false)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o722], ofItemAtPath: writablePrivate.path
        )
        precondition((try? EagleCustomMediaFrameDrafts.ownedDirectory(in: writableDraftRoot)) == nil,
                     "Group/other-writable frame draft root was accepted")

        let source = temp.appendingPathComponent("source.png")
        try makeSource().write(to: source)

        let dock = EagleCustomMediaAsset(
            id: UUID(), surface: .dock, format: .png,
            pixelWidth: 200, pixelHeight: 100, byteCount: Int64(try Data(contentsOf: source).count),
            duration: nil, createdAt: Date(),
            edit: .init(opacity: 0.4)
        )
        let dockPackage = try await EagleCustomMediaFrameRenderer.prepare(
            asset: dock, source: source, maskImage: nil
        )
        precondition(dockPackage.directory.deletingLastPathComponent().lastPathComponent ==
                     "EagleFrameDrafts", "Rendered frames stayed in shared tmp")
        precondition(dockPackage.frameCount == 1)
        let dockBytes = try Data(contentsOf: dockPackage.directory.appendingPathComponent("frame01.png"))
        let dockHash = SHA256.hash(data: dockBytes).map { String(format: "%02x", $0) }.joined()
        precondition(dockPackage.frameSHA256 == [dockHash],
                     "Custom Dock receipt must match the generated frame bytes")
        let dockFrame = try decode(dockPackage.directory.appendingPathComponent("frame01.png"))
        precondition(dockFrame.width == EagleCustomMediaDockCanvas.pixelWidth &&
                     dockFrame.height == EagleCustomMediaDockCanvas.pixelHeight)
        let expectedAspect = CGFloat(dockFrame.width) / CGFloat(dockFrame.height)
        for bounds in [CGSize(width: 362, height: 150),
                       CGSize(width: 500, height: 150),
                       CGSize(width: 1200, height: 150)] {
            let preview = EagleCustomMediaDockCanvas.previewSize(available: bounds)
            precondition(preview.width <= bounds.width && preview.height <= bounds.height)
            precondition(abs(preview.width / preview.height - expectedAspect) < 0.001,
                         "Dock preview proportions differ from the applied PNG")
        }
        precondition(EagleCustomMediaDockCanvas.previewSize(available: .zero) == .zero)
        precondition(alpha(dockFrame, x: 0, y: 0) == 0)
        let centerAlpha = alpha(dockFrame, x: 573, y: 159)
        precondition((90...115).contains(centerAlpha), "Dock opacity was not carried into PNG")

        let island = EagleCustomMediaAsset(
            id: UUID(), surface: .island, format: .png,
            pixelWidth: 200, pixelHeight: 100, byteCount: dock.byteCount,
            duration: nil, createdAt: Date(), edit: .init()
        )
        let islandPackage = try await EagleCustomMediaFrameRenderer.prepare(
            asset: island, source: source, maskImage: makeMask()
        )
        precondition(islandPackage.frameCount == 17)
        let entries = try FileManager.default.contentsOfDirectory(
            at: islandPackage.directory, includingPropertiesForKeys: nil
        )
        precondition(entries.count == 17)
        let first = islandPackage.directory.appendingPathComponent("frame01.png")
        let last = islandPackage.directory.appendingPathComponent("frame17.png")
        let firstBytes = try Data(contentsOf: first)
        let lastBytes = try Data(contentsOf: last)
        precondition(firstBytes == lastBytes)
        let expectedHash = SHA256.hash(data: firstBytes).map { String(format: "%02x", $0) }.joined()
        precondition(islandPackage.frameSHA256.count == 17 &&
                     islandPackage.frameSHA256.allSatisfy { $0 == expectedHash },
                     "Custom Island receipt must match the generated frame bytes")
        let islandFrame = try decode(first)
        precondition(islandFrame.width == 1200 && islandFrame.height == 500)
        precondition(alpha(islandFrame, x: 0, y: 0) == 0)
        precondition(alpha(islandFrame, x: 600, y: 250) == 255)
        let bundledMask = try decode(URL(fileURLWithPath:
            "EagleSources/other/media.xcassets/PhotoAuraVortex.imageset/PhotoAuraVortex.png"))
        let bundledPackage = try await EagleCustomMediaFrameRenderer.prepare(
            asset: island, source: source, maskImage: bundledMask
        )
        let bundledFrame = try decode(bundledPackage.directory.appendingPathComponent("frame01.png"))
        precondition(alpha(bundledFrame, x: 0, y: 0) == 0)
        precondition(alpha(bundledFrame, x: 600, y: 250) > 0)
        let largeGIF = temp.appendingPathComponent("large.gif")
        // Original two-color fixture generated with:
        // ffmpeg -f lavfi -i color=c=red:s=4000x4000:r=1 -t 2 -loop 0 custom_media_4000.gif
        let largeGIFBytes = try Data(contentsOf: URL(fileURLWithPath:
            "scripts/fixtures/custom_media_4000.gif"))
        try largeGIFBytes.write(to: largeGIF)
        guard let gifSource = CGImageSourceCreateWithURL(largeGIF as CFURL, nil) else {
            preconditionFailure("Large GIF fixture could not be opened")
        }
        let bounded = try EagleCustomMediaFrameRenderer.boundedStillFrame(gifSource)
        precondition(max(bounded.width, bounded.height) <= EagleCustomMediaPolicy.photoDecodeDimension,
                     "Large GIF expanded beyond the still-frame decode limit")
        let gif = EagleCustomMediaAsset(
            id: UUID(), surface: .dock, format: .gif,
            pixelWidth: 4000, pixelHeight: 4000, byteCount: Int64(largeGIFBytes.count),
            duration: 0.2, createdAt: Date(), edit: .init()
        )
        let gifPackage = try await EagleCustomMediaFrameRenderer.prepare(
            asset: gif, source: largeGIF, maskImage: nil
        )
        precondition(gifPackage.frameCount == 1)
        let gifFrame = try decode(gifPackage.directory.appendingPathComponent("frame01.png"))
        precondition(gifFrame.width == 1146 && gifFrame.height == 318)
        if CommandLine.arguments.count > 1 {
            let movie = URL(fileURLWithPath: CommandLine.arguments[1])
            let video = EagleCustomMediaAsset(
                id: UUID(), surface: .dock, format: .mp4,
                pixelWidth: 320, pixelHeight: 180,
                byteCount: Int64(try Data(contentsOf: movie).count),
                duration: 1, createdAt: Date(), edit: .init()
            )
            let moviePackage = try await EagleCustomMediaFrameRenderer.prepare(
                asset: video, source: movie, maskImage: nil
            )
            precondition(moviePackage.frameCount == 17)
            let firstMovieFrame = try Data(contentsOf: moviePackage.directory.appendingPathComponent("frame01.png"))
            let fourthMovieFrame = try Data(contentsOf: moviePackage.directory.appendingPathComponent("frame04.png"))
            precondition(firstMovieFrame != fourthMovieFrame, "Video frames should differ")
        }
        print("PASS: bounded frame-draft scanning preserves active frames, Dock opacity, Island mask, bounded GIF decode and 1/17 frames")
    }

    static func verifyPartialRenderCleanup() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        let source = temp.appendingPathComponent("source-\(UUID().uuidString).png")
        try makeSource().write(to: source)
        defer { try? fm.removeItem(at: source) }
        let asset = EagleCustomMediaAsset(
            id: UUID(), surface: .dock, format: .png,
            pixelWidth: 200, pixelHeight: 100,
            byteCount: Int64(try Data(contentsOf: source).count),
            duration: nil, createdAt: Date(), edit: .init()
        )
        var previous = rlimit()
        precondition(getrlimit(RLIMIT_FSIZE, &previous) == 0)
        var limited = previous
        limited.rlim_cur = 2
        _ = signal(SIGXFSZ, SIG_IGN)
        precondition(setrlimit(RLIMIT_FSIZE, &limited) == 0)
        let probe = temp.appendingPathComponent("partial-probe-\(UUID().uuidString)")
        let probeFD = Darwin.open(probe.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        precondition(probeFD >= 0)
        let probeBytes: [UInt8] = [1, 2, 3]
        let probeWritten = probeBytes.withUnsafeBytes {
            Darwin.write(probeFD, $0.baseAddress, probeBytes.count)
        }
        precondition(probeWritten == 2, "This host did not create a two-byte partial write")
        _ = Darwin.close(probeFD)
        try fm.removeItem(at: probe)
        do {
            _ = try await EagleCustomMediaFrameRenderer.prepare(
                asset: asset, source: source, maskImage: nil
            )
            preconditionFailure("A two-byte file-size limit allowed a PNG frame")
        } catch let error as CocoaError where error.code == .fileWriteUnknown { }
        precondition(setrlimit(RLIMIT_FSIZE, &previous) == 0)
        let packagePrefix = "EagleCustomFrames-\(EagleCustomMediaFrameDrafts.sessionID.uuidString)-"
        let privateRoot = try EagleCustomMediaFrameDrafts.ownedDirectory(in: temp)
        let leftovers = try fm.contentsOfDirectory(atPath: privateRoot.path)
            .filter { $0.hasPrefix(packagePrefix) }
        precondition(leftovers.isEmpty, "A failed frame write left a partial package")
        precondition(fm.fileExists(atPath: source.path))
        print("PASS: file-size-limited render removed its owned partial frame package")
    }

    static func makeSource() -> Data {
        let context = bitmap(width: 200, height: 100)
        context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        return png(context.makeImage()!)
    }

    static func makeMask() -> CGImage {
        let context = bitmap(width: 1200, height: 500)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 100, y: 70, width: 1000, height: 360))
        return context.makeImage()!
    }

    static func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func png(_ image: CGImage) -> Data {
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func decode(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw EagleCustomMediaError.invalidImage
        }
        return image
    }

    static func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                    CGBitmapInfo.byteOrder32Big.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes[(y * image.width + x) * 4 + 3]
    }
}
