import AVFoundation
import Combine
import Foundation

/// Owns a non-looping preview player while its screen is visible. A background
/// transition drops the player item and decoder; foreground restores only a
/// preview that was playing before the transition.
@MainActor
final class EagleVideoPreviewPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    private var url: URL?
    private var isVisible = false
    private var resumeOnActive = false

    func appear(url: URL, autoplay: Bool, active: Bool) {
        guard !isVisible || self.url != url else { return }
        if self.url != url { releasePlayer() }
        self.url = url
        isVisible = true
        resumeOnActive = autoplay
        if active { activate() }
    }

    func sceneChanged(active: Bool, background: Bool) {
        guard isVisible else { return }
        if active {
            activate()
        } else {
            if player?.rate ?? 0 > 0 { resumeOnActive = true }
            player?.pause()
            if background { releasePlayer() }
        }
    }

    func disappear() {
        isVisible = false
        resumeOnActive = false
        releasePlayer()
        url = nil
    }

    private func activate() {
        guard let url else { return }
        if player == nil { player = AVPlayer(url: url) }
        if resumeOnActive { player?.play() }
        resumeOnActive = false
    }

    private func releasePlayer() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
