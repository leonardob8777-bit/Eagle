import AVFoundation
import CoreVideo
import Foundation
import ImageIO

@main
enum OffsetVideoChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-offset-video-check-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("leading-gap.mov")
        try await makeVideo(at: source)

        let movie = AVURLAsset(url: source)
        let duration = try await movie.load(.duration).seconds
        guard let track = try await movie.loadTracks(withMediaType: .video).first else {
            fatalError("Fixture has no video track")
        }
        let first = await EagleCustomMediaVideoTimeline.firstFrameSecond(for: track, duration: duration)
        precondition(first >= 0.9 && first < duration, "Fixture needs a leading gap")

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
        print("PASS: delayed video thumbnail and 17 rendered Dock frames")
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
