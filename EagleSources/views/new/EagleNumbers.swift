import AVFoundation
import Combine
import Metal
import QuartzCore
import SwiftUI
import UIKit
import simd

/// Something hidden in Eagle's name: three taps in a row and, with the sound of a coin, the black and white of the
/// backdrop turns into falling numbers, outwards from the name; three more and it is back. Nothing but the backdrop
/// changes, and it lasts until Eagle is closed.
@MainActor
final class EagleNumbers: ObservableObject {
    static let shared = EagleNumbers()

    /// From the first number to the last one gone.
    @Published private(set) var showing = false
    fileprivate private(set) var wave = EagleNumbersWave()
    fileprivate private(set) var renderer: EagleNumbersRenderer?

    /// What they leave free (`clearOfEagleNumbers`).
    fileprivate var clearings: [UUID: EagleNumbersPlace] = [:]

    private var taps = 0
    private var lastTap: TimeInterval = 0
    private var busy = false
    private var preparing: Task<EagleNumbersRenderer?, Never>?
    private var coin: AVAudioPlayer?
    private var minting: Task<Void, Never>?

    /// A tap on the name, at this point of the window.
    func tap(at point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        taps = now - lastTap < 0.8 ? taps + 1 : 1
        lastTap = now
        prepare()
        guard taps >= 3, !busy else { return }
        taps = 0
        busy = true
        Task {
            await turn(from: SIMD2(Float(point.x), Float(point.y)))
            busy = false
        }
    }

    /// Everything that takes a moment is ready before the third tap.
    private func prepare() {
        guard preparing == nil else { return }
        let scale = UIScreen.main.scale
        preparing = Task.detached(priority: .userInitiated) { EagleNumbersRenderer(scale: scale) }
        minting = Task {
            // All of it away from the screen: the first time, the sound takes long enough to hold the next two taps.
            coin = await Task.detached(priority: .userInitiated) {
                let sound = EagleCoin.sound()
                // Before anything touches the sound, and as the welcome does: the coin respects the silent switch
                // and plays over the person's music.
                let session = AVAudioSession.sharedInstance()
                if session.category == .soloAmbient { try? session.setCategory(.ambient, mode: .default) }
                let coin = try? AVAudioPlayer(data: sound)
                coin?.volume = 0.6
                coin?.prepareToPlay()
                return coin
            }.value
        }
    }

    private func turn(from point: SIMD2<Float>) async {
        await minting?.value
        coin?.currentTime = 0
        coin?.play()
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9)

        renderer = await preparing?.value
        guard renderer != nil else { return }
        let leaving = showing
        wave.origin = point
        wave.calm = UIAccessibility.isReduceMotionEnabled
        if leaving {
            wave.leaves = EagleNumbersWave.now
        } else {
            (wave.arrives, wave.leaves) = (EagleNumbersWave.now + 0.03, .greatestFiniteMagnitude)
            showing = true
        }
        let screen = UIScreen.main.bounds.size
        try? await Task.sleep(nanoseconds: UInt64(EagleNumbersWave.length(in: screen) * 1e9))
        if leaving { showing = false }
    }
}

extension View {
    /// The numbers go around this, that lies straight on the backdrop, so that it can be read.
    func clearOfEagleNumbers() -> some View { clearOfEagleNumbers { $0.frame(in: .global) } }

    /// The same for a part of it, in points of the window.
    /// `stays` is for what is over the band at the top of the screen, and not under it when it gets there.
    func clearOfEagleNumbers(stays: Bool = false, _ area: @escaping (GeometryProxy) -> CGRect) -> some View {
        modifier(EagleNumbersClearing(stays: stays, area: area))
    }
}

/// Something they go around, in points of the window.
private struct EagleNumbersPlace {
    var screen: UUID?
    var stays: Bool
    var area: CGRect
}

private struct EagleNumbersScreenKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    /// The screen this is on, nil for the main tabs: the numbers of a sheet do not go around the text of the
    /// screen behind it.
    var eagleNumbersScreen: UUID? {
        get { self[EagleNumbersScreenKey.self] }
        set { self[EagleNumbersScreenKey.self] = newValue }
    }
}

private struct EagleNumbersClearing: ViewModifier {
    let stays: Bool
    let area: (GeometryProxy) -> CGRect
    @State private var id = UUID()
    @ObservedObject private var numbers = EagleNumbers.shared
    @Environment(\.eagleNumbersScreen) private var screen

    func body(content: Content) -> some View {
        content.background {
            // Nothing is measured while there are no numbers.
            if numbers.showing {
                GeometryReader { proxy in
                    let place = area(proxy)
                    Color.clear
                        .onAppear { numbers.clearings[id] = EagleNumbersPlace(screen: screen, stays: stays, area: place) }
                        .onChange(of: place) { numbers.clearings[id] = EagleNumbersPlace(screen: screen, stays: stays, area: $0) }
                        .onDisappear { numbers.clearings[id] = nil }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// How the numbers come and go, in points and seconds.
nonisolated private struct EagleNumbersWave {
    var origin = SIMD2<Float>(0, 0)
    var arrives: Float = 0
    var leaves = Float.greatestFiniteMagnitude
    /// With Reduce Motion they fade in and out, and stay still.
    var calm = false

    static let speed: Float = 900
    private static let start = CACurrentMediaTime()
    static var now: Float { Float(CACurrentMediaTime() - start) }
    static func length(in size: CGSize) -> Double { Double(hypot(size.width, size.height)) / Double(speed) + 0.6 }
}

/// A coin of an old console: two square notes, the second one higher and dying away. Eagle's own.
nonisolated enum EagleCoin {
    static func sound() -> Data {
        let rate = 44_100.0, steps = 1024
        /// One turn of a square wave, with only the harmonics that fit: the rest would sound like noise.
        func turn(_ pitch: Double) -> [Double] {
            var wave = [Double](repeating: 0, count: steps)
            for harmonic in [1.0, 3, 5, 7, 9, 11, 13] where pitch * harmonic < 15_000 {
                let angle: Double = 2 * Double.pi * harmonic / Double(steps)
                for step in 0..<steps { wave[step] += sin(angle * Double(step)) / harmonic }
            }
            return wave
        }
        let low = 1108.73, high = 1661.22, change = 0.075
        let first = turn(low), second = turn(high)
        var samples = [Int16](repeating: 0, count: Int(rate * 0.8))
        for index in samples.indices {
            let time = Double(index) / rate, after = time - change
            var value: Double, level: Double
            if after < 0 {
                value = first[Int(time * low * Double(steps)) % steps]
                level = min(time / 0.002, 1) * min(-after / 0.004, 1) * (0.92 - 1.5 * time)
            } else {
                value = second[Int(after * high * Double(steps)) % steps]
                level = min(after / 0.002, 1) * min((0.725 - after) / 0.05, 1) * exp(-after * 5.6)
            }
            value *= level * 0.4
            samples[index] = Int16(max(-1, min(1, value)) * 32_000).littleEndian
        }
        let sound = samples.withUnsafeBytes { Data($0) }
        func field(_ value: Int, _ bytes: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0.prefix(bytes)) } }
        var file = Data("RIFF".utf8) + field(36 + sound.count, 4) + Data("WAVEfmt ".utf8) + field(16, 4)
        file += field(1, 2) + field(1, 2) + field(44_100, 4) + field(88_200, 4) + field(2, 2) + field(16, 2)
        return file + Data("data".utf8) + field(sound.count, 4) + sound
    }
}

/// The numbers over Eagle's backdrop and behind everything else. There only while they show.
struct EagleNumbersBackdrop: View {
    /// Whether the light end of the backdrop is on top. Nil over a plain colour.
    let lightOnTop: Bool?
    /// How far above the backdrop they begin.
    var raised: CGFloat = 0
    @ObservedObject private var numbers = EagleNumbers.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if numbers.showing {
            // 0 and 1, plain dark and plain light; 2 and 3, the backdrop dark and light on top.
            EagleNumbersRain(kind: lightOnTop.map { $0 ? 3 : 2 } ?? (colorScheme == .dark ? 0 : 1), raised: Float(raised))
                .padding(.top, -raised)
        }
    }
}

/// The same numbers over the band where what scrolls melts away at the top of a screen, so they go all the way up:
/// they fade out as the band does, right over the ones of the backdrop.
struct EagleNumbersTop: View {
    let light: Bool
    /// The part of the band that is opaque, and the rest.
    let solid: CGFloat
    let fade: CGFloat
    @ObservedObject private var numbers = EagleNumbers.shared

    var body: some View {
        if numbers.showing {
            EagleNumbersRain(kind: light ? 1 : 0, band: SIMD2(Float(solid), Float(fade)))
                .frame(height: solid + fade)
        }
    }
}

private struct EagleNumbersRain: View {
    let kind: Float
    var band = SIMD2<Float>(0, 0)
    var raised: Float = 0

    var body: some View {
        Drawn(kind: kind, band: band, raised: raised)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Drawn: UIViewRepresentable {
        let kind: Float
        let band: SIMD2<Float>
        let raised: Float
        func makeUIView(context: Context) -> EagleNumbersView { EagleNumbersView() }
        func updateUIView(_ view: EagleNumbersView, context: Context) {
            (view.kind, view.band, view.raised) = (kind, band, raised)
            view.screen = context.environment.eagleNumbersScreen
        }
        static func dismantleUIView(_ view: EagleNumbersView, coordinator: ()) { view.stop() }
    }
}

private final class EagleNumbersView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var kind: Float = 0
    var band = SIMD2<Float>(0, 0)
    var raised: Float = 0
    var screen: UUID?
    private let renderer = EagleNumbers.shared.renderer
    private var link: CADisplayLink?
    private var fastest: Float = 60
    private var rate: Float = 0
    /// What they went around the last time, and when it last moved.
    private var around: [SIMD4<Float>] = []
    private var moved: Float = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        let metal = layer as! CAMetalLayer
        metal.device = renderer?.device
        metal.pixelFormat = EagleNumbersRenderer.format
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Only the screens that can be seen draw: the ones behind them leave the window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        stop()
        guard let window, renderer != nil else { return }
        let link = CADisplayLink(target: EagleNumbersClock(self), selector: #selector(EagleNumbersClock.tick))
        fastest = Float(window.screen.maximumFramesPerSecond)
        link.add(to: .main, forMode: .common)
        self.link = link
        rate = 0
        setRate(fastest)
    }

    /// All the screen can give while the wave passes. Then 60 for the falling, and hardly any when they keep still
    /// or there is a sheet over them.
    private func setRate(_ wanted: Float) {
        guard rate != wanted else { return }
        rate = wanted
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(wanted, 60) / 2, maximum: wanted, preferred: wanted)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let metal = layer as! CAMetalLayer, scale = UIScreen.main.scale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metal.contentsScale = scale
        if metal.drawableSize != size, size.width > 0, size.height > 0 { metal.drawableSize = size }
    }

    fileprivate func draw() {
        // The graphics card is not Eagle's to use from the background.
        guard bounds.width > 0, bounds.height > 0, UIApplication.shared.applicationState != .background else { return }
        let place = convert(CGPoint.zero, to: nil), wave = EagleNumbers.shared.wave, now = EagleNumbersWave.now
        let passed = now > wave.arrives + Float(EagleNumbersWave.length(in: window?.bounds.size ?? bounds.size)) && now < wave.leaves
        let clearings = clearings
        if clearings != around { (around, moved) = (clearings, now) }
        // Still or not, they keep up with the text that scrolls over them.
        let quiet = covered || (wave.calm && now - moved > 0.4)
        setRate(!passed ? fastest : min(quiet ? 10 : 60, fastest))
        renderer?.draw(wave, at: now, kind: kind, band: band, raised: raised,
                       place: SIMD2(Float(place.x), Float(place.y)), around: clearings, on: layer as! CAMetalLayer)
    }

    /// Whether a sheet leaves hardly anything of this screen in sight. Not the sheet's own numbers: what a screen
    /// presents is asked of it and of those it is inside of, not of the one it came from.
    private var covered: Bool {
        var next: UIResponder? = self
        while let responder = next, !(responder is UIViewController) { next = responder.next }
        guard let window, let sheet = (next as? UIViewController)?.presentedViewController,
              !sheet.isBeingPresented, !sheet.isBeingDismissed,
              let view = sheet.viewIfLoaded, view.window === window else { return false }
        let area = view.convert(view.bounds, to: nil)
        return area.minY < window.safeAreaInsets.top + 60 && area.width > window.bounds.width * 0.9
    }

    /// The time and the battery, and what asks for it. Edges, in points of the window.
    private var clearings: [SIMD4<Float>] {
        guard let window else { return [] }
        let width = Float(window.bounds.width), top = Float(window.safeAreaInsets.top)
        let status = top > 40
            ? [SIMD4(0.1 * width, 0.3 * top, 0.3 * width, 0.8 * top), SIMD4(0.7 * width, 0.3 * top, 0.93 * width, 0.8 * top)]
            : [SIMD4(0.38 * width, 0, 0.62 * width, top), SIMD4(0.8 * width, 0, width, top)]
        let mine = convert(bounds, to: nil)
        // What has gone under the opaque part of the band cannot be seen: there is nothing to go around.
        let edge = mine.minY + CGFloat(band.x)
        var places: [SIMD4<Float>] = []
        for place in EagleNumbers.shared.clearings.values where place.screen == screen && !place.area.isEmpty && place.area.intersects(mine) {
            let top = band.x > 0 && !place.stays ? max(place.area.minY, edge) : place.area.minY
            guard top < place.area.maxY else { continue }
            places.append(SIMD4(Float(place.area.minX), Float(top), Float(place.area.maxX), Float(place.area.maxY)))
        }
        return status + places.prefix(EagleNumbersRenderer.boxes - 2)
    }
}

/// The display link holds on to its target: this one lets the view go.
private final class EagleNumbersClock: NSObject {
    private weak var view: EagleNumbersView?
    init(_ view: EagleNumbersView) { self.view = view }
    @objc func tick() { view?.draw() }
}

/// Draws them on the graphics card, one instance per number, so it costs next to nothing at any frame rate.
nonisolated private final class EagleNumbersRenderer: @unchecked Sendable {
    static let format = MTLPixelFormat.bgra8Unorm

    private struct Uniforms {
        var size: SIMD2<Float>
        var cell: SIMD2<Float>
        var origin: SIMD2<Float>
        var place: SIMD2<Float>
        var band: SIMD2<Float>
        var arrives: Float
        var leaves: Float
        var time: Float
        var speed: Float
        var kind: Float
        var scale: Float
        var calm: Float
        var raised: Float
        var columns: UInt32
        var first: UInt32
        var boxes: UInt32
    }
    /// The most places they go around on one screen.
    static let boxes = 24

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let digits: MTLTexture
    private let scale: CGFloat
    /// In pixels, whole, so that every number is sharp.
    private let cell: (width: Int, height: Int)

    init?(scale: CGFloat) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let cell = (width: Int((10 * scale).rounded()), height: Int((15.5 * scale).rounded()))
        guard let digits = Self.digits(.monospacedSystemFont(ofSize: 15 * scale, weight: .bold), cell, device) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "numberVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "numberFragment")
        let target = descriptor.colorAttachments[0]
        target?.pixelFormat = Self.format
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        (self.device, self.queue, self.pipeline, self.digits, self.scale, self.cell) = (device, queue, pipeline, digits, scale, cell)
    }

    /// The ten digits side by side.
    private static func digits(_ font: UIFont, _ cell: (width: Int, height: Int), _ device: MTLDevice) -> MTLTexture? {
        let size = CGSize(width: cell.width * 10, height: cell.height)
        guard let context = CGContext(
            data: nil, width: cell.width * 10, height: cell.height, bitsPerComponent: 8, bytesPerRow: cell.width * 10,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let data = context.data else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        for digit in 0..<10 {
            let text = NSAttributedString(string: "\(digit)", attributes: [.font: font, .foregroundColor: UIColor.white])
            let own = text.size()
            text.draw(at: CGPoint(
                x: (CGFloat(digit) + 0.5) * CGFloat(cell.width) - own.width / 2,
                y: (size.height + font.capHeight) / 2 - font.ascender
            ))
        }
        UIGraphicsPopContext()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: cell.width * 10, height: cell.height, mipmapped: false
        )
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, cell.width * 10, cell.height), mipmapLevel: 0,
                        withBytes: data, bytesPerRow: cell.width * 10)
        return texture
    }

    @MainActor
    func draw(_ wave: EagleNumbersWave, at time: Float, kind: Float, band: SIMD2<Float>, raised: Float, place: SIMD2<Float>,
              around clearings: [SIMD4<Float>], on layer: CAMetalLayer) {
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let width = drawable.texture.width, height = drawable.texture.height
        let columns = width / cell.width + 1, rows = height / cell.height + 2
        // The lines are those of the screen, not of the view, so that one goes on where another ends.
        let above = max(place.y, 0) * Float(scale)
        var uniforms = Uniforms(
            size: SIMD2(Float(width), Float(height)), cell: SIMD2(Float(cell.width), Float(cell.height)),
            origin: wave.origin, place: place, band: band, arrives: wave.arrives, leaves: wave.leaves, time: time,
            speed: EagleNumbersWave.speed, kind: kind, scale: Float(scale), calm: wave.calm ? 1 : 0, raised: raised, columns: UInt32(columns),
            first: UInt32(above) / UInt32(cell.height), boxes: UInt32(clearings.count)
        )
        let pass = MTLRenderPassDescriptor()
        let target = pass.colorAttachments[0]
        target?.texture = drawable.texture
        target?.loadAction = .clear
        target?.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        target?.storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        let clear = clearings.isEmpty ? [.zero] : clearings
        encoder.setVertexBytes(clear, length: MemoryLayout<SIMD4<Float>>.stride * clear.count, index: 1)
        encoder.setFragmentTexture(digits, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: columns * rows)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 size, cell, origin, place, band;
        float arrives, leaves, time, speed, kind, scale, calm, raised;
        uint columns, first, boxes;
    };
    struct Number {
        float4 position [[position]];
        float2 glyph;
        float4 color [[flat]];
    };

    static float dice(uint a, uint b) {
        uint h = a * 0x9E3779B1u ^ (b + 0x7F4A7C15u) * 0x85EBCA77u;
        h = (h ^ (h >> 15)) * 0x2C1B3C6Du; h = (h ^ (h >> 12)) * 0x297A2D39u; h ^= h >> 15;
        return float(h >> 8) / 16777216.0;
    }

    // How light the backdrop is at this height, from 0 to 1 (EagleBackdropFade).
    static float light(constant Uniforms &u, float y) {
        if (u.kind < 1.5) return u.kind;
        float p = clamp((y - 0.118) / 0.582, 0.0, 1.0), v = 1 - pow(1 - p, 1.7), a = v * v * (3 - 2 * v);
        return u.kind > 2.5 ? 1 - a : a;
    }

    vertex Number numberVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant Uniforms &u [[buffer(0)]],
                               constant float4 *boxes [[buffer(1)]]) {
        uint column = instance % u.columns, row = instance / u.columns + u.first, key = row * 1009 + column;
        float2 corner = float2(id & 1, id >> 1), place = float2(column, row) * u.cell;
        place.y -= max(round(u.place.y * u.scale), 0.0);
        float2 middle = (place + u.cell / 2) / u.scale;

        // Each column falls at its own pace, one stream after another.
        float pace = 5 + 8 * dice(column, 1), every = 32 + 30 * dice(column, 2), tail = 13 + 17 * dice(column, 4);
        float behind = fmod(u.time * pace + every * dice(column, 3) - float(row) + every * 100, every);
        float head = smoothstep(0.0, 0.8, behind) * (1 - smoothstep(1.0, 2.4, behind));
        // Full nearly to its end, and then it goes: ink, not grey.
        float trail = smoothstep(0.0, 0.8, behind) * (1 - smoothstep(0.45, 1.0, behind / tail));
        float faint = 0.045 + 0.04 * dice(key, 5), much = faint + 0.9 * max(trail * (0.82 + 0.18 * dice(key, 6)), head);

        // The wave: where it passes they all light up and turn like a counter.
        float2 point = middle + u.place;
        float far = distance(point, u.origin) / u.speed;
        float since = u.time - u.arrives - far - 0.08 * dice(key, 11), until = u.time - u.leaves - far - 0.08 * dice(key, 12);
        float flash = max(1 - smoothstep(0.0, 0.5, since), smoothstep(-0.12, 0.0, until));
        float shown = step(0.0, since) * (1 - smoothstep(0.0, 0.25, until));
        bool turning = since < 0.45 || until > -0.12 || behind < 2;
        float tick = turning ? 1000 + floor(u.time * 18 + 7 * dice(key, 21)) : floor((u.time + 9 * dice(key, 31)) / (0.6 + 4 * dice(key, 32)));
        if (u.calm > 0.5) {
            tick = 0; flash = 0; much = 0.12 + 0.3 * dice(key, 5);
            shown = smoothstep(0.0, 0.4, u.time - u.arrives) * (1 - smoothstep(0.0, 0.4, u.time - u.leaves));
        }
        much = mix(much, 0.95, flash * 0.8) * shown;

        // White over the black, black over the white, and softer where one turns into the other. Black has to be
        // black, so it is only the white that is lower at the top, where the name lies straight on it.
        float shade = light(u, (middle.y - u.raised) / (u.size.y / u.scale - u.raised));
        float ink = shade < 0.5 ? 1 : 0;
        much *= mix(0.5, 1.0, smoothstep(0.0, 0.25, abs(shade - 0.5)));
        bool above = u.band.x + u.band.y > 0 || (u.kind > 1.5 && (u.kind > 2.5) == (shade >= 0.5));
        if (above) much *= shade < 0.5 ? 0.6 : 0.9;

        // They go around what is written straight on them, whole numbers, with no edge drawn.
        float2 loose = float2(8, 9) + float2(3, 4) * float2(dice(key, 41), dice(key, 42));
        for (uint i = 0; i < u.boxes; i++) {
            float4 box = boxes[i];
            if (all(point > box.xy - loose) && all(point < box.zw + loose)) much = min(much, 0.05 + 0.4 * flash) * shown;
        }

        // Fainter at the foot of the screen, where what scrolls melts away behind the bar.
        if (u.band.x + u.band.y <= 0) much *= mix(0.22, 1.0, smoothstep(60.0, 180.0, u.size.y / u.scale - middle.y));
        else much *= 1 - smoothstep(u.band.x, u.band.x + u.band.y, middle.y);

        Number out;
        float2 pixel = place + corner * u.cell;
        float digit = min(floor(dice(key, 700 + uint(tick)) * 10), 9.0);
        out.glyph = float2(digit * u.cell.x, 0) + corner * u.cell;
        out.color = float4(ink * much, ink * much, ink * much, much);
        out.position = much < 0.004 ? float4(2, 2, 0, 1) : float4(pixel.x / u.size.x * 2 - 1, 1 - pixel.y / u.size.y * 2, 0, 1);
        return out;
    }

    fragment float4 numberFragment(Number in [[stage_in]], texture2d<float> digits [[texture(0)]]) {
        return in.color * digits.read(uint2(in.glyph)).r;
    }
    """
}
