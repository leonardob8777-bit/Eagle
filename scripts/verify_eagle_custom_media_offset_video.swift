import AVFoundation
import CoreVideo
import Foundation
import ImageIO

@main
enum OffsetVideoChecks {
    static func main() async throws {
        let rotated = try EagleCustomMediaImport.validatedVideoDimensions(
            naturalSize: CGSize(width: 160, height: 90),
            preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
        )
        precondition(rotated == (90, 160))
        for size in [
            CGSize(width: CGFloat.nan, height: 90),
            CGSize(width: CGFloat.infinity, height: 90),
            CGSize(width: 4_097, height: 90),
            CGSize(width: 0, height: 90)
        ] {
            try expectInvalidDimensions(size: size, transform: .identity)
        }
        try expectInvalidDimensions(
            size: CGSize(width: 160, height: 90),
            transform: CGAffineTransform(a: .infinity, b: 0, c: 0, d: 1, tx: 0, ty: 0)
        )
        try expectInvalidDimensions(
            size: CGSize(width: 160, height: 90),
            transform: CGAffineTransform(scaleX: 100, y: 100)
        )

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-offset-video-check-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let transferSource = root.appendingPathComponent("transfer-source.mov")
        let transferBytes = Data([1, 2, 3, 4])
        try transferBytes.write(to: transferSource)
        var transfer: EagleCustomMediaMovieTransfer? = try await EagleCustomMediaMovieTransfer.copy(
            transferSource
        )
        let transferDraft = transfer!.file.url
        precondition(transferDraft.deletingLastPathComponent().lastPathComponent == "EagleMediaDrafts",
                     "Movie transfer did not use the private draft directory")
        let transferredBytes = try Data(contentsOf: transferDraft)
        precondition(transferredBytes == transferBytes)
        transfer = nil
        precondition(!FileManager.default.fileExists(atPath: transferDraft.path),
                     "Completed movie transfer retained its private draft")
        let drafts = root.appendingPathComponent("import-drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: false)
        let pickerSource = drafts.appendingPathComponent("EagleMedia-\(UUID().uuidString).mov")
        let legacy = drafts.appendingPathComponent("EagleMedia-\(UUID().uuidString).m4v")
        let oldSession = drafts.appendingPathComponent(
            "EagleMedia-\(UUID().uuidString)-\(UUID().uuidString).mp4"
        )
        let active = EagleCustomMediaImportDrafts.destination(in: drafts, format: .mov)
        let unrelated = drafts.appendingPathComponent("my-video.mov")
        let malformed = drafts.appendingPathComponent("EagleMedia-not-a-uuid.mov")
        let wrongExtension = drafts.appendingPathComponent("EagleMedia-\(UUID().uuidString).png")
        for file in [pickerSource, legacy, oldSession, active, unrelated, malformed, wrongExtension] {
            try Data([1]).write(to: file)
        }
        let linked = drafts.appendingPathComponent("EagleMedia-\(UUID().uuidString).mov")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: unrelated)
        var activeLease: EagleCustomMediaTemporaryFile? = EagleCustomMediaTemporaryFile(active)
        precondition(activeLease?.url == active)
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(
            in: drafts, excluding: pickerSource, maximumRemovals: 1
        ) == 1)
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(
            in: drafts, excluding: pickerSource, maximumRemovals: 1
        ) == 1)
        for removed in [legacy, oldSession] {
            precondition(!FileManager.default.fileExists(atPath: removed.path))
        }
        for kept in [pickerSource, active, unrelated, malformed, wrongExtension, linked] {
            precondition(FileManager.default.fileExists(atPath: kept.path))
        }
        activeLease = nil
        precondition(!FileManager.default.fileExists(atPath: active.path))
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(in: drafts, excluding: pickerSource) == 0)

        let changedPath = EagleCustomMediaImportDrafts.destination(in: drafts, format: .mov)
        let movedLeaseFile = drafts.appendingPathComponent("moved-lease-file.mov")
        try Data([0xAA]).write(to: changedPath)
        var changedLease: EagleCustomMediaTemporaryFile? = EagleCustomMediaTemporaryFile(changedPath)
        precondition(changedLease?.url == changedPath)
        try FileManager.default.moveItem(at: changedPath, to: movedLeaseFile)
        try Data([0xBB]).write(to: changedPath)
        changedLease = nil
        let replacementBytes = try Data(contentsOf: changedPath)
        precondition(replacementBytes == Data([0xBB]),
                     "Media lease removed a replacement file")
        precondition(FileManager.default.fileExists(atPath: movedLeaseFile.path))
        try FileManager.default.removeItem(at: changedPath)
        try FileManager.default.removeItem(at: movedLeaseFile)

        // A stale draft can be replaced after the scanner's lstat. Cleanup
        // must preserve both a replacement directory and a symlink occupant.
        for replaceWithDirectory in [true, false] {
            let replacementRoot = root.appendingPathComponent(
                "replaced-draft-\(replaceWithDirectory)", isDirectory: true
            )
            try FileManager.default.createDirectory(
                at: replacementRoot, withIntermediateDirectories: false
            )
            let stale = replacementRoot.appendingPathComponent(
                "EagleMedia-\(UUID().uuidString).mov"
            )
            let foreign = root.appendingPathComponent("draft-foreign-\(replaceWithDirectory)")
            try Data([4]).write(to: stale)
            try Data([5]).write(to: foreign)
            let sentinel = stale.appendingPathComponent("keep")
            var replaced = false
            let removed = EagleCustomMediaImportDrafts.pruneOrphans(
                in: replacementRoot,
                beforeCandidateRemoval: { candidate in
                    precondition(candidate.lastPathComponent == stale.lastPathComponent && !replaced)
                    replaced = true
                    try! FileManager.default.removeItem(at: stale)
                    if replaceWithDirectory {
                        try! FileManager.default.createDirectory(
                            at: stale, withIntermediateDirectories: false
                        )
                        try! Data([6]).write(to: sentinel)
                    } else {
                        try! FileManager.default.createSymbolicLink(
                            at: stale, withDestinationURL: foreign
                        )
                    }
                }
            )
            precondition(replaced && removed == 0,
                         "Pruning claimed removal of a replacement draft")
            if replaceWithDirectory {
                precondition(FileManager.default.fileExists(atPath: sentinel.path),
                             "Pruning removed a replacement directory recursively")
            } else {
                precondition((try? FileManager.default.destinationOfSymbolicLink(
                    atPath: stale.path)) != nil,
                    "Pruning removed a replacement symlink")
            }
            let foreignData = try Data(contentsOf: foreign)
            precondition(foreignData == Data([5]))
        }

        // A crowded tmp must bound work even when most names are unrelated.
        // Twenty old drafts ensure some candidates lie beyond a ten-entry
        // scan regardless of filesystem enumeration order.
        let crowded = root.appendingPathComponent("crowded-import-drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: crowded, withIntermediateDirectories: false)
        let protectedSource = crowded.appendingPathComponent("EagleMedia-\(UUID().uuidString).mov")
        let currentDraft = EagleCustomMediaImportDrafts.destination(in: crowded, format: .mov)
        let staleDrafts = (0..<20).map { _ in
            crowded.appendingPathComponent("EagleMedia-\(UUID().uuidString).mp4")
        }
        let distractors = (0..<320).map { index in
            crowded.appendingPathComponent("unrelated-\(index).mov")
        }
        for file in [protectedSource, currentDraft] + staleDrafts + distractors {
            try Data([1]).write(to: file)
        }
        let limited = EagleCustomMediaImportDrafts.pruneOrphans(
            in: crowded, excluding: protectedSource,
            maximumRemovals: 40, maximumScannedEntries: 10
        )
        precondition(limited <= 10)
        let lateDrafts = staleDrafts.filter { FileManager.default.fileExists(atPath: $0.path) }
        precondition(lateDrafts.count >= 10, "Scan cap must leave late drafts for a later pass")
        precondition(FileManager.default.fileExists(atPath: protectedSource.path))
        precondition(FileManager.default.fileExists(atPath: currentDraft.path))
        precondition(EagleCustomMediaImportDrafts.pruneOrphans(
            in: crowded, excluding: protectedSource,
            maximumRemovals: 40, maximumScannedEntries: 1_024
        ) == lateDrafts.count)
        precondition(staleDrafts.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        precondition(FileManager.default.fileExists(atPath: protectedSource.path))
        precondition(FileManager.default.fileExists(atPath: currentDraft.path))

        let copySource = root.appendingPathComponent("copy-source.mov")
        let copyOutput = root.appendingPathComponent("copy-output.mov")
        let copyBytes = Data(repeating: 0x5a, count: 128 * 1024)
        try copyBytes.write(to: copySource)
        do {
            try EagleBoundedDownloadedData.copyLocalFile(copySource, to: copyOutput, maximumBytes: 64 * 1024)
            preconditionFailure("An oversized movie was copied")
        } catch let error as URLError {
            precondition(error.code == .dataLengthExceedsMaximum)
        }
        precondition(!FileManager.default.fileExists(atPath: copyOutput.path))
        try EagleBoundedDownloadedData.copyLocalFile(copySource, to: copyOutput, maximumBytes: copyBytes.count)
        let copiedBytes = try Data(contentsOf: copyOutput)
        precondition(copiedBytes == copyBytes)
        do {
            try EagleBoundedDownloadedData.copyLocalFile(copySource, to: copyOutput, maximumBytes: copyBytes.count)
            preconditionFailure("An existing movie destination was replaced")
        } catch {
            let preservedBytes = try Data(contentsOf: copyOutput)
            precondition(preservedBytes == copyBytes)
        }
        let linkedSource = root.appendingPathComponent("linked-source.mov")
        try FileManager.default.createSymbolicLink(at: linkedSource, withDestinationURL: copySource)
        let linkedOutput = root.appendingPathComponent("linked-output.mov")
        do {
            try EagleBoundedDownloadedData.copyLocalFile(linkedSource, to: linkedOutput, maximumBytes: copyBytes.count)
            preconditionFailure("A linked movie source was accepted")
        } catch {
            precondition(!FileManager.default.fileExists(atPath: linkedOutput.path))
        }

        let source = root.appendingPathComponent("leading-gap.mov")
        try await makeVideo(at: source)

        let movie = AVURLAsset(url: source)
        let assetDuration = try await movie.load(.duration)
        let duration = assetDuration.seconds
        guard let track = try await movie.loadTracks(withMediaType: .video).first else {
            fatalError("Fixture has no video track")
        }
        let first = await EagleCustomMediaVideoTimeline.firstFrameSecond(for: track, duration: duration)
        precondition(first >= 0.9 && first < duration, "Fixture needs a leading gap")
        guard let previewRange = EagleCustomMediaVideoTimeline.previewLoopRange(
            assetDuration: assetDuration, savedDuration: duration, first: first
        ) else { fatalError("Preview rejected the playable range") }
        precondition(abs(previewRange.start.seconds - first) < 0.00001,
                     "Preview begins before the frame used by Apply")
        precondition(!CMTimeRangeContainsTime(previewRange, time: .zero),
                     "Preview must skip the empty track interval")
        precondition(abs(previewRange.duration.seconds -
                         min(duration - first, EagleCustomMediaVideoTimeline.loopDuration)) < 0.00001)
        precondition(CMTimeCompare(previewRange.end, assetDuration) <= 0,
                     "Player range must fit the loaded asset duration")
        precondition(EagleCustomMediaVideoTimeline.previewLoopRange(
            assetDuration: assetDuration, savedDuration: duration, first: duration
        ) == nil)
        precondition(EagleCustomMediaVideoTimeline.previewLoopRange(
            assetDuration: CMTime(seconds: 31, preferredTimescale: 600),
            savedDuration: duration, first: first
        ) == nil, "Changed video metadata must not bypass the import duration limit")
        let previewPlayer = AVQueuePlayer()
        let previewLooper = AVPlayerLooper(
            player: previewPlayer, templateItem: AVPlayerItem(asset: movie), timeRange: previewRange
        )
        let looperDeadline = Date().addingTimeInterval(2)
        while previewLooper.status == .unknown && Date() < looperDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(previewLooper.status == .ready && !previewLooper.loopingPlayerItems.isEmpty,
                     "AVPlayerLooper did not queue the loaded playable range")
        previewLooper.disableLooping()
        previewPlayer.removeAllItems()

        let prepared = try await EagleCustomMediaImport.video(
            file: EagleCustomMediaTemporaryFile(source), format: .mov
        )
        precondition(prepared.duration == duration)
        guard let previewSource = CGImageSourceCreateWithData(prepared.thumbnail as CFData, nil),
              let preview = CGImageSourceCreateImageAtIndex(previewSource, 0, nil) else {
            fatalError("Import did not produce a usable thumbnail")
        }
        precondition(preview.width > 0 && preview.height > 0)

        let asset = EagleCustomMediaAsset(
            id: UUID(), surface: .dock, format: .mov,
            pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight,
            byteCount: Int64(try Data(contentsOf: source).count),
            duration: prepared.duration, createdAt: Date(), edit: .init()
        )
        let package = try await EagleCustomMediaFrameRenderer.prepare(
            asset: asset, source: source, maskImage: nil
        )
        precondition(package.frameCount == 17)
        let firstFrame = package.directory.appendingPathComponent("frame01.png")
        let fourthFrame = package.directory.appendingPathComponent("frame04.png")
        let rendered = try Data(contentsOf: firstFrame)
        let fourth = try Data(contentsOf: fourthFrame)
        precondition(rendered != fourth, "Rendered video did not advance")
        guard let frameSource = CGImageSourceCreateWithData(rendered as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(frameSource, 0, nil) else {
            fatalError("Frame package did not contain a usable PNG")
        }
        precondition(frame.width == 1146 && frame.height == 318)
        print("PASS: bounded import scanning preserves active media, leading-gap preview range and 17 rendered Dock frames")
    }

    private static func expectInvalidDimensions(
        size: CGSize, transform: CGAffineTransform
    ) throws {
        do {
            _ = try EagleCustomMediaImport.validatedVideoDimensions(
                naturalSize: size, preferredTransform: transform
            )
            preconditionFailure("Invalid video metadata was accepted")
        } catch let error as EagleCustomMediaError {
            precondition(error == .invalidDimensions)
        }
    }

    private static func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 90
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 160,
                kCVPixelBufferHeightKey as String: 90
            ]
        )
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<6 {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            var buffer: CVPixelBuffer?
            precondition(CVPixelBufferPoolCreatePixelBuffer(
                nil, adaptor.pixelBufferPool!, &buffer
            ) == kCVReturnSuccess)
            let pixel = buffer!
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), Int32(index * 35), CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            precondition(adaptor.append(
                pixel, withPresentationTime: CMTime(value: Int64(6 + index), timescale: 6)
            ))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed)
    }
}
