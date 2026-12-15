import AVKit
import SwiftUI

/// Keeps FileView's temporary movie out of its frequently recomputed body.
struct EagleFileVideoPreview: View {
    let url: URL
    @ObservedObject var playback: EagleVideoPreviewPlayback
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VideoPlayer(player: playback.player)
        .background(Color.black)
        .ignoresSafeArea(edges: .bottom)
        .onAppear {
            playback.appear(url: url, autoplay: false, active: scenePhase == .active)
        }
        .onChange(of: scenePhase) { phase in
            playback.sceneChanged(active: phase == .active, background: phase == .background)
        }
        .onDisappear { playback.disappear() }
    }
}
