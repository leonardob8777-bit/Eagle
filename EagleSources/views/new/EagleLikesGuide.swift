import SwiftUI

/// A short guide shown once inside Eagle (after the welcome): how likes work and what the people
/// counter in the header means. First a screen like the others, with the collection's most liked wallpaper on an
/// iPhone; then Eagle itself, all of it out of focus but for a circle on its counter. It is shown once.
struct EagleLikesGuide: View {
    static let seenKey = "eagle.guide.likesOnline.seen"

    let onClose: () -> Void

    @State private var step = 0
    @State private var appeared = false
    @State private var demoLiked = false
    /// Whether it is known what the collection has, or that it cannot be known.
    @State private var asked = false
    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @ObservedObject private var likes = EagleLikes.shared
    @ObservedObject private var counter = EagleCounterPlace.shared
    /// Whether the circle has closed on the counter.
    @State private var pointed = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Without a connection there is no counter to explain.
    private var lastStep: Int { likes.online == nil ? step : 1 }

    var body: some View {
        let hot = mostLiked
        return ZStack {
            if step > 0 { people }
            if step == 0 {
                likesScreen(hot)
                    // It goes away over the next one, which is already there.
                    .zIndex(1)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .opacity(appeared ? 1 : 0)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) { appeared = true }
        }
        .task {
            // Home may be loading it, and stops half way when it is left.
            while gallery.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            async let counts: Void = likes.refresh(.wallpaper)
            if gallery.wallpapers.isEmpty { await gallery.load() }
            await counts
            withAnimation(.easeOut(duration: 0.3)) { asked = true }
        }
        .task(id: hot == nil) {
            // The heart fills by itself, to show what a tap does. Nothing is sent.
            guard hot != nil, !reduceMotion else { return }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            if !Task.isCancelled, step == 0 { demoLiked = true }
        }
    }

    private func likesScreen(_ hot: (wallpaper: EagleWallpaper, isFirst: Bool)?) -> some View {
        NavigationStack {
            EagleWallpaperLayout(typing: false) {
                EagleGuidePhone(wallpaper: hot?.wallpaper)
                    .offset(y: appeared || reduceMotion ? 0 : 60)
            } name: {
                ZStack {
                    if let hot { name(of: hot.wallpaper, isHot: hot.isFirst) }
                }
            } options: {
                explanation(
                    EagleLocalization.text(en: "Like what you love", es: "Dale like a lo que te guste"),
                    EagleLocalization.text(
                        en: "Tap the heart on any theme. The most liked come first, and number one is HOT.",
                        es: "Toca el corazón en cualquier tema. Los más gustados salen primero y el número uno es HOT.")
                )
            } bar: {
                bar
            }
            .eagleScreenBackdrop()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(EagleLocalization.text(en: "Skip", es: "Saltar"), action: close)
                }
            }
        }
    }

    /// Eagle as it is behind, out of focus but for its counter.
    private var people: some View {
        Color.clear
            .overlay(alignment: .bottom) {
                explanation(
                    EagleLocalization.text(en: "People on Eagle now", es: "Gente usando Eagle ahora"),
                    EagleLocalization.text(
                        en: "At the top, under Settings, you see how many people have Eagle open.",
                        es: "Arriba, debajo de Ajustes, ves cuántas personas tienen Eagle abierto.")
                )
                // It does not scroll here, and must not reach the counter.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(maxWidth: 640)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .environment(\.eagleActionBarFade, 0)
            .background {
                GeometryReader { screen in
                    let bounds = screen.frame(in: .global)
                    // A counter that is not on the screen has no circle.
                    let place = counter.frame.flatMap { bounds.contains($0) ? $0.offsetBy(dx: -bounds.minX, dy: -bounds.minY) : nil }
                    let centre = place.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: bounds.width / 2, y: 0)
                    // Close to the counter: Settings is right above it.
                    let circle = place.map { $0.width / 2 + 10 } ?? 0
                    let calm = colorScheme == .dark ? Color.black : Color(red: 245 / 255, green: 245 / 255, blue: 243 / 255)
                    ZStack {
                        EagleSpotlightBlur(
                            centre: centre, circle: pointed ? circle : hypot(bounds.width, bounds.height),
                            veil: calm.opacity(0.55)
                        )
                        // Calm behind the words.
                        LinearGradient(
                            stops: (0...12).map { step in
                                let part = CGFloat(step) / 12
                                return .init(
                                    color: calm.opacity(0.8 * part * part * (3 - 2 * part)),
                                    location: 0.4 + 0.35 * part
                                )
                            },
                            startPoint: .top, endPoint: .bottom
                        )
                        .opacity(pointed ? 1 : 0)
                    }
                }
                // Nothing behind can be touched meanwhile, up to the edges of the screen.
                .contentShape(Rectangle())
                .onTapGesture {}
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(response: 1.1, dampingFraction: 1).delay(0.12)) { pointed = true }
            }
    }

    private var bar: some View {
        EagleApplyBar {
            if lastStep > 0 { dots }
            Button(action: next) {
                Text(step >= lastStep
                     ? EagleLocalization.text(en: "Got it", es: "Entendido")
                     : EagleLocalization.text(en: "Next", es: "Siguiente"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EagleApplyButtonStyle())
        }
    }

    /// The first of the collection as it is now, and whether that is for its likes.
    private var mostLiked: (wallpaper: EagleWallpaper, isFirst: Bool)? {
        let items = gallery.wallpapers.filter { $0.listed && $0.isCompatibleWithCurrentIOS }
        if let id = likes.hottest(.wallpaper, among: items.map(\.id)), let item = items.first(where: { $0.id == id }) {
            return (item, true)
        }
        return asked ? items.first.map { ($0, false) } : nil
    }

    /// The same row as under a wallpaper in its gallery.
    private func name(of wallpaper: EagleWallpaper, isHot: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Text(wallpaper.displayName)
                    .font(.title3.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if isHot {
                    Text("HOT")
                        .font(.caption.weight(.heavy))
                        .tracking(0.6)
                        .foregroundStyle(EagleHotBadge.warm)
                        .fixedSize()
                }
            }
            .eagleBackdropText()
            Spacer(minLength: 4)
            EagleLikeButton(kind: .wallpaper, id: wallpaper.id, isLiked: demoLiked, onArtwork: false) {
                demoLiked.toggle()
            }
            .fixedSize()
        }
        .padding(.leading, 4)
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    private func explanation(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title2.bold())
            Text(text)
                .font(.subheadline)
                .opacity(0.75)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .eagleBackdropText()
        // Two lines in both, so that nothing moves from one to the other.
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .top)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0...lastStep, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(index == step ? 0.9 : 0.25))
                    .frame(width: index == step ? 18 : 6, height: 6)
            }
        }
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }

    private func next() {
        guard step < lastStep else { return close() }
        withAnimation(.easeInOut(duration: 0.35)) { step += 1 }
    }

    private func close() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        withAnimation(.easeIn(duration: 0.22)) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { onClose() }
    }
}

/// The guide's iPhone, from its top down to where it melts into the backdrop, with a wallpaper on it.
private struct EagleGuidePhone: View {
    /// None until the collection is known.
    let wallpaper: EagleWallpaper?
    /// The wallpaper whose picture is there.
    @State private var readyID: String?
    @ObservedObject private var network = EagleWallpaperNetwork.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var moves: Bool {
        network.isFree == true && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        GeometryReader { proxy in
            let room = proxy.size
            let width = min(room.width - 40, 400)
            EagleDeviceFrame { screen(scale: width / 393) }
                .frame(width: width)
                .fixedSize()
                .frame(width: room.width, height: room.height, alignment: .top)
                .mask {
                    LinearGradient(
                        stops: (0...16).map { step in
                            let part = CGFloat(step) / 16
                            return .init(
                                color: .black.opacity(1 - part * part * (3 - 2 * part)),
                                location: Self.solid + (1 - Self.solid) * part
                            )
                        },
                        startPoint: .top, endPoint: .bottom
                    )
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let solid: CGFloat = 0.7

    private func screen(scale: CGFloat) -> some View {
        ZStack(alignment: .top) {
            EagleHomeWallpaper.colour
            if let wallpaper {
                EagleWallpaperScreen(
                    wallpaper: wallpaper, motion: moves && readyID == wallpaper.id ? wallpaper.motionPreviewURL : nil,
                    playing: scenePhase == .active, onReady: { readyID = wallpaper.id }
                ) { Color.clear }
                    // The captures start with the time and the battery, which are left out, and the Island with them.
                    .scaleEffect(1 / 0.934, anchor: .bottom)
                    .opacity(readyID == wallpaper.id ? 1 : 0)
                    .animation(.easeOut(duration: 0.45), value: readyID)
            }
            EaglePhoneIsland(scale: scale)
        }
    }
}
