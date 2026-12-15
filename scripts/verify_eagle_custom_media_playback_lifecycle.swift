import AVFoundation
import CoreVideo
import Foundation

@main
enum PlaybackLifecycleChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-playback-check-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.mov")
        let second = root.appendingPathComponent("second.mov")
        try await makeVideo(at: first)
        try FileManager.default.copyItem(at: first, to: second)
        let duration = try await AVURLAsset(url: first).load(.duration).seconds
        try await exercisePlayback(first: first, second: second, duration: duration)
        print("PASS: background release clears queued video, foreground and reselection rebuild one local loop")
    }

    @MainActor
    private static func exercisePlayback(first: URL, second: URL, duration: Double) async throws {
        let playback = EagleCustomMediaPlayback()
        playback.configure(url: first, duration: duration)
        playback.setPlaying(true)
        try await waitForItems(playback)

        playback.setPlaying(false)
        precondition(!playback.player.items().isEmpty,
                     "Pause alone must be recognized as retaining queued media")
        playback.stop() // The view does this when scenePhase becomes background.
        precondition(playback.player.items().isEmpty && playback.player.rate == 0,
                     "Background release retained queued media or playback")

        playback.configure(url: first, duration: duration) // Foreground return.
        playback.setPlaying(true)
        try await waitForItems(playback)
        playback.configure(url: second, duration: duration) // Rapid user reselection.
        playback.setPlaying(true)
        try await waitForItems(playback)
        playback.stop() // Navigation away.
        precondition(playback.player.items().isEmpty && playback.player.rate == 0,
                     "Navigation release retained queued media or playback")

        playback.configure(url: first, duration: duration)
        playback.stop() // Cancel loading before AVURLAsset completes.
        try await Task.sleep(nanoseconds: 200_000_000)
        precondition(playback.player.items().isEmpty,
                     "Cancelled preparation enqueued media after release")
    }

    @MainActor
    private static func waitForItems(_ playback: EagleCustomMediaPlayback) async throws {
        let deadline = Date().addingTimeInterval(3)
        while playback.player.items().isEmpty && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        precondition(!playback.player.items().isEmpty, "Preview never queued playable media")
    }

    private static func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 90,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 160,
                kCVPixelBufferHeightKey as String: 90,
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
                pixel, withPresentationTime: CMTime(value: Int64(index), timescale: 6)
            ))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed)
    }
}
