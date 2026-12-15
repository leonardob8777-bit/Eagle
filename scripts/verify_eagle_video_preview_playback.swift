import AVFoundation
import Foundation

@main
enum VideoPreviewPlaybackChecks {
    @MainActor
    static func main() async throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let playback = EagleVideoPreviewPlayback()
        precondition(playback.player == nil, "A hidden preview created a player")
        precondition(EagleVideoPreviewPlayback.playbackWasRequested(
            rate: 0, timeControlStatus: .waitingToPlayAtSpecifiedRate
        ), "A buffering Play request must resume")
        precondition(EagleVideoPreviewPlayback.playbackWasRequested(
            rate: 1, timeControlStatus: .playing
        ), "Active playback must resume")
        precondition(!EagleVideoPreviewPlayback.playbackWasRequested(
            rate: 0, timeControlStatus: .paused
        ), "Manual pause must stay paused")

        playback.appear(url: url, autoplay: false, active: true)
        guard let first = playback.player else { preconditionFailure("Visible preview has no player") }
        precondition(first.currentItem != nil)
        playback.appear(url: url, autoplay: false, active: true) // Body recomposition.
        precondition(playback.player === first, "A redraw replaced the player")

        playback.sceneChanged(active: false, background: true)
        precondition(playback.player == nil && first.currentItem == nil,
                     "Background retained a player item")
        playback.sceneChanged(active: true, background: false)
        guard let second = playback.player else { preconditionFailure("Foreground did not rebuild") }
        precondition(second !== first && second.currentItem != nil)
        precondition(second.rate == 0, "A manually paused preview began playing")

        second.play() // A user starts FileView's preview.
        try await waitForPlayback(second)
        playback.sceneChanged(active: false, background: false)
        precondition(playback.player === second && second.rate == 0,
                     "Inactive scene did not pause its player")
        playback.sceneChanged(active: false, background: true)
        precondition(playback.player == nil && second.currentItem == nil)
        playback.sceneChanged(active: true, background: false)
        guard let third = playback.player else { preconditionFailure("Foreground did not rebuild") }
        precondition(third !== second && third.currentItem != nil)

        // Enter background in the same turn as Play on this fresh item,
        // before it is guaranteed to finish buffering.
        third.play()
        playback.sceneChanged(active: false, background: true)
        precondition(playback.player == nil && third.currentItem == nil)
        playback.sceneChanged(active: true, background: false)
        guard let fourth = playback.player else { preconditionFailure("Immediate return did not rebuild") }
        try await waitForPlayback(fourth)

        playback.disappear()
        precondition(playback.player == nil && fourth.currentItem == nil,
                     "Leaving the preview retained its movie")
        playback.sceneChanged(active: true, background: false)
        precondition(playback.player == nil, "A hidden preview restarted")

        playback.appear(url: url, autoplay: true, active: true) // Gallery preview.
        guard let gallery = playback.player else { preconditionFailure("Gallery did not create a player") }
        try await waitForPlayback(gallery)
        let replacement = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eagle-video-preview-\(UUID().uuidString).mp4"
        )
        try FileManager.default.copyItem(at: url, to: replacement)
        defer { try? FileManager.default.removeItem(at: replacement) }
        playback.appear(url: replacement, autoplay: true, active: true)
        guard let updated = playback.player else { preconditionFailure("New URL did not create a player") }
        precondition(updated !== gallery && gallery.currentItem == nil,
                     "Changed URL kept the old movie attached")
        try await waitForPlayback(updated)
        playback.disappear()
        precondition(playback.player == nil && updated.currentItem == nil)
        print("PASS: File/Gallery redraws preserve one player; background, URL change and exit release items; foreground resumes only prior playback")
    }

    @MainActor
    private static func waitForPlayback(_ player: AVPlayer) async throws {
        let deadline = Date().addingTimeInterval(3)
        while player.rate == 0 && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        precondition(player.rate > 0, "Valid video did not begin playback")
    }
}
