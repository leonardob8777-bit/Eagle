import AVFoundation
import CoreTransferable
import Foundation
import os
import UIKit
import UniformTypeIdentifiers

nonisolated struct EagleComposerMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("EagleMatch-\(UUID().uuidString).mov")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return EagleComposerMovie(url: destination)
        }
    }
}

nonisolated enum EagleComposerVideo {
    private struct FrameBatch: Sendable {
        var remaining: Int
        var candidates: [UIImage] = []
        var error: (any Error)?
    }

    static func bestFrame(from url: URL) async throws -> UIImage {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else {
            throw EagleComposerError.videoFrameFailed
        }

        let fractions: [Double] = [0.08, 0.20, 0.34, 0.50, 0.66, 0.80, 0.92]
        let times = fractions.map {
            NSValue(time: CMTime(
                seconds: min(max(0, duration.seconds * $0), max(0, duration.seconds - 0.001)),
                preferredTimescale: 600
            ))
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)

        return try await withCheckedThrowingContinuation { continuation in
            let batch = OSAllocatedUnfairLock(initialState: FrameBatch(remaining: times.count))
            generator.generateCGImagesAsynchronously(forTimes: times) {
                _, image, _, result, error in
                let completed = batch.withLock { state -> FrameBatch? in
                    if result == .succeeded, let image {
                        state.candidates.append(UIImage(cgImage: image).composerNormalized)
                    } else {
                        state.error = error ?? state.error
                    }
                    state.remaining -= 1
                    return state.remaining == 0 ? state : nil
                }

                if let completed {
                    let ranked = completed.candidates.map {
                        (image: $0, score: EagleComposerFocusAnalyzer.videoFrameScore($0))
                    }
                    if let best = ranked.max(by: { $0.score < $1.score }) {
                        continuation.resume(returning: best.image)
                    } else {
                        continuation.resume(throwing: completed.error ?? EagleComposerError.videoFrameFailed)
                    }
                }
            }
        }
    }
}
