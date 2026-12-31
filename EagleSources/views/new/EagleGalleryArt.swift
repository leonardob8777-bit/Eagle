import ImageIO
import SwiftUI
import UIKit

/// One gallery artwork drawn natively: a still, or a Live style moving right where it is shown. Frames are
/// read one at a time, off the main thread and at the size they are drawn, so a whole wall of them moves
/// and scrolls smoothly while each holds a single frame in memory. Give it the artwork's identity: a new
/// artwork is a new view.
struct EagleGalleryArt<Placeholder: View>: View {
    /// The remote picture. A Live style's is its animation.
    let url: URL?
    /// An animation with the same picture, whose first frame is here long before a heavy still.
    var quick: URL? = nil
    /// Artwork that comes with Eagle, drawn instead of `url`.
    var asset: String? = nil
    /// Longest side to draw, in pixels.
    let pixels: Int
    var playing = false
    var showsRetry = false
    var onReady: ((Bool) -> Void)? = nil
    /// Each frame as it is drawn, and whether more will follow. The first time, the one already known, or
    /// none while it is on its way.
    var onFrame: ((CGImage?, Bool) -> Void)? = nil
    /// Whether the artwork could not be downloaded, which is when "Try again" shows.
    var onFailed: ((Bool) -> Void)? = nil
    /// Holds the artwork's place until its first frame is there.
    @ViewBuilder let placeholder: () -> Placeholder

    @StateObject private var loader = EagleGalleryArtLoader()
    @State private var visible = false
    @State private var drawn = false
    @State private var retries = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eagleMediaPreviewsEnabled) private var previewsEnabled

    private var shouldLoad: Bool { visible && previewsEnabled && scenePhase == .active }
    private var failed: Bool {
        if case .failed = loader.state { return true }
        return false
    }
    private var moves: Bool { playing && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        ZStack {
            if let asset {
                Image(asset)
                    .resizable()
                    .interpolation(.high)
            } else if let url {
                if !drawn, EagleGalleryFirstFrames.image(for: url) == nil {
                    placeholder()
                }
                EagleGalleryFrames(url: url, media: media, pixels: pixels, playing: moves, onFrame: onFrame) {
                    drawn = true
                    onReady?(true)
                }
                if showsRetry, failed {
                    Button(EagleLocalization.text(en: "Try again", es: "Intentar de nuevo")) { retries += 1 }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
        }
        .onAppear {
            visible = true
            let known = url.flatMap(EagleGalleryFirstFrames.image)
            onFailed?(false)
            // Back on a screen that was left, what was drawn is still there.
            if known != nil || asset != nil || !drawn {
                onFrame?(asset.flatMap { UIImage(named: $0)?.cgImage } ?? known, asset == nil && moves)
            }
            if asset != nil || known != nil { onReady?(true) }
        }
        .onChange(of: failed) { onFailed?($0) }
        .onDisappear {
            visible = false
            loader.release()
        }
        .task(id: "\(retries)-\(shouldLoad)") {
            guard asset == nil else { return }
            guard shouldLoad, let url else {
                loader.release()
                return
            }
            if EagleGalleryFirstFrames.image(for: url) == nil {
                onReady?(false)
                // Artwork that only flies past while scrolling is not worth downloading.
                if !showsRetry, !EagleGalleryArtFiles.has(url) { try? await Task.sleep(nanoseconds: 90_000_000) }
                guard !Task.isCancelled else { return }
            }
            await loader.load(url, quick: quick, urgent: showsRetry, again: retries > 0)
        }
    }

    private var media: EagleGalleryFrames.Media? {
        switch loader.state {
        case .start(let data, let id), .whole(let data, let id): return .init(data: data, id: id)
        case .waiting, .failed: return nil
        }
    }
}

/// An artwork's place on the wall or the stage until it arrives, in its own colour.
struct EagleGalleryPlaceholder: View {
    let accent: Color

    var body: some View {
        LinearGradient(
            colors: [accent.opacity(0.55), accent.opacity(0.2)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }
}

/// The first frame of each artwork already seen, so choosing it shows it at once, with no blank moment.
@MainActor
enum EagleGalleryFirstFrames {
    private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    static func image(for url: URL) -> CGImage? { cache.object(forKey: url as NSURL)?.cgImage }

    /// The same artwork is drawn at several sizes at once: the largest is the one worth keeping.
    static func store(_ image: CGImage, for url: URL) {
        guard image.width >= Self.image(for: url)?.width ?? 0 else { return }
        cache.setObject(UIImage(cgImage: image), forKey: url as NSURL, cost: image.bytesPerRow * image.height)
    }
}

private struct EagleGalleryFrames: UIViewRepresentable {
    struct Media {
        let data: Data
        let id: UUID
    }

    let url: URL
    let media: Media?
    let pixels: Int
    let playing: Bool
    let onFrame: ((CGImage?, Bool) -> Void)?
    let onDrawn: () -> Void

    func makeUIView(context: Context) -> EagleGalleryFramesView { EagleGalleryFramesView() }

    func updateUIView(_ view: EagleGalleryFramesView, context: Context) {
        view.onFrame = onFrame
        view.onDrawn = onDrawn
        view.show(url: url, media: media, pixels: pixels, playing: playing)
    }

    /// A frame still being read belongs to artwork that is no longer there.
    static func dismantleUIView(_ view: EagleGalleryFramesView, coordinator: ()) {
        view.onFrame = nil
        view.onDrawn = {}
    }
}

private final class EagleGalleryFramesView: UIView {
    /// Every gallery animation is published at this rate.
    private static let framesPerSecond = 6.0

    var onFrame: ((CGImage?, Bool) -> Void)?
    var onDrawn: () -> Void = {}
    private var url: URL?
    private var mediaID: UUID?
    private var reader: EagleGalleryFrameReader?
    private var playing = false
    private var shown: Int?
    private var reading = false
    private var clock: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.contentsGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(url: URL, media: EagleGalleryFrames.Media?, pixels: Int, playing: Bool) {
        // Also when it had nothing to show and the same artwork has arrived somewhere else on screen.
        if self.url != url || layer.contents == nil {
            self.url = url
            layer.contents = EagleGalleryFirstFrames.image(for: url)
        }
        self.playing = playing
        if mediaID != media?.id {
            mediaID = media?.id
            if let media {
                EagleGalleryFrameReader.open(media.data, pixels: pixels) { [weak self] reader in
                    guard let self, mediaID == media.id else { return }
                    use(reader)
                }
            } else {
                // The last frame stays on screen while the file itself is let go.
                use(nil)
            }
        }
        runClock()
    }

    private func use(_ reader: EagleGalleryFrameReader?) {
        self.reader = reader
        shown = nil
        reading = false
        if reader != nil { draw(playing ? currentFrame : 0) }
        runClock()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        runClock()
    }

    /// Runs only while something moves on screen: the clock holds on to this view.
    private func runClock() {
        let runs = playing && window != nil && (reader?.count ?? 0) > 1
        if runs, clock == nil {
            let clock = CADisplayLink(target: self, selector: #selector(tick))
            clock.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
            clock.add(to: .main, forMode: .common)
            self.clock = clock
        } else if !runs {
            clock?.invalidate()
            clock = nil
        }
    }

    /// From the device's own clock, so every animation on screen steps at the same moment.
    private var currentFrame: Int {
        Int(CACurrentMediaTime() * Self.framesPerSecond) % max(reader?.count ?? 1, 1)
    }

    @objc private func tick() {
        let frame = currentFrame
        guard !reading, frame != shown else { return }
        draw(frame)
    }

    private func draw(_ index: Int) {
        guard let reader, let url else { return }
        reading = true
        reader.read(index) { [weak self] image in
            guard let self, self.reader === reader else { return }
            reading = false
            guard let image else { return }
            layer.contents = image
            onFrame?(image, playing && reader.count > 1)
            if shown == nil {
                EagleGalleryFirstFrames.store(image, for: url)
                onDrawn()
            }
            shown = index
        }
    }
}

/// Reads the frames of one file. The view asks for one at a time, so its source is never shared.
nonisolated final class EagleGalleryFrameReader: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "eagle.gallery.frames", qos: .userInitiated, attributes: .concurrent)

    let count: Int
    private let source: CGImageSource
    private let pixels: Int

    init?(_ data: Data, pixels: Int) {
        guard let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { return nil }
        // An animation is read to its end to find out how many it has: once is enough.
        count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        self.source = source
        self.pixels = pixels
    }

    /// Away from the main thread, which is bringing the screen in when the artwork opens.
    static func open(_ data: Data, pixels: Int, then use: @escaping @MainActor (EagleGalleryFrameReader?) -> Void) {
        queue.async {
            let reader = EagleGalleryFrameReader(data, pixels: pixels)
            DispatchQueue.main.async { use(reader) }
        }
    }

    func read(_ index: Int, then show: @escaping @MainActor (CGImage?) -> Void) {
        Self.queue.async {
            let image = self.frame(index)
            DispatchQueue.main.async { show(image) }
        }
    }

    /// The first frame, for who is not on the main thread.
    func first() -> CGImage? { frame(0) }

    private func frame(_ index: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: self.pixels
        ] as CFDictionary)
    }
}
