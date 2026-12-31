import AVFoundation
import Combine
import Network
import SwiftUI
import UIKit

// The pieces of the Wallpapers, Passcode and Card screens: one style at a time, large, on an iPhone or a card
// that is passed with a finger, and everything else around it without scrolling. Gallery and Create share the
// same places.
// Appearance only: what is shown, liked or installed is decided by each screen.

/// What one of these screens is showing. It lives in the screen, so coming back from Create is to the same one.
struct EagleWallpaperBrowsing: Equatable {
    var favoritesOnly = false
    var search = ""
    var searching = false
    var chosenID: String?
}

/// The iPhone takes all the room there is; under it the name and, always in the same place, the options.
/// Where that leaves it too small, as in landscape or under a tall bar, the screen scrolls.
struct EagleWallpaperLayout<Show: View, Name: View, Options: View, Bar: View>: View {
    let typing: Bool
    /// With less than this the numbers of a passcode could not be told apart, or touched.
    var least: CGFloat = 310
    /// For something that does not fill the screen: how high it is, for the screen's width. Its name goes with it,
    /// right under it, and the options at the top.
    var fitted: ((CGFloat) -> CGFloat)?
    @ViewBuilder let show: Show
    @ViewBuilder let name: Name
    @ViewBuilder let options: Options
    /// The screen's fixed bottom bar. It goes away with the keyboard up.
    @ViewBuilder let bar: Bar
    @State private var scrolls = false

    var body: some View {
        GeometryReader { room in
            // The same views whether it scrolls or not: turning the iPhone closes nothing that is open.
            ScrollView {
                VStack(spacing: 12) {
                    if let fitted {
                        row(options).padding(.top, 4)
                        Spacer(minLength: 0)
                        stage.frame(height: fitted(room.size.width))
                        row(name.frame(minHeight: 46))
                        Spacer(minLength: 0)
                    } else {
                        stage.frame(minHeight: typing ? 160 : least, maxHeight: .infinity)
                        row(name.frame(minHeight: 46))
                        row(options)
                    }
                }
                .padding(.bottom, scrolls ? 40 : 14)
                .frame(minHeight: room.size.height)
                .background {
                    GeometryReader { content in
                        let isOver = content.size.height > room.size.height + 1
                        Color.clear
                            .onAppear { scrolls = isOver }
                            .onChange(of: isOver) { scrolls = $0 }
                    }
                }
            }
            .scrollDisabled(!scrolls)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typing { bar }
        }
        // Nothing scrolls up to the navigation bar here: the band under it would only be a line.
        .eagleTopVeilHidden(!scrolls)
        // Nothing passes behind the button.
        .environment(\.eagleActionBarFade, scrolls ? 30 : 0)
    }

    private var stage: some View {
        // It is given a size: left to itself, an iPhone would be as wide as the screen.
        GeometryReader { place in
            show.frame(width: place.size.width, height: place.size.height)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ content: some View) -> some View {
        content
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
    }
}

/// What the screen shows, in one row like the other galleries' categories.
struct EagleWallpaperOptions: View {
    @Binding var mode: WallpaperMode
    @Binding var browsing: EagleWallpaperBrowsing
    /// The one in the middle, to stay on it when the search that found it is closed.
    var shownID: String?
    var prompt = EagleLocalization.text(en: "Search wallpaper or creator", es: "Buscar fondo o creador")
    var accessibilityPrefix = "wallpaper"
    /// Off where there is nothing to create.
    var creates = true
    /// Off where there are only a few, all of them at hand.
    var searches = true
    /// Somewhere else to look, which opens apart: the only option made of metal.
    var elsewhere: (title: String, open: () -> Void)?
    var typing: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            if browsing.searching, mode == .explore {
                field
            } else {
                option(EagleLocalization.text(en: "All", es: "Todos"), chosen: mode == .explore && !browsing.favoritesOnly) {
                    browse(favorites: false)
                }
                option("Saves", chosen: mode == .explore && browsing.favoritesOnly) { browse(favorites: true) }
                .accessibilityIdentifier("\(accessibilityPrefix)-saves")
                if creates { option(WallpaperMode.create.title, chosen: mode == .create) { mode = .create } }
                if let elsewhere {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        elsewhere.open()
                    } label: {
                        Text(elsewhere.title)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity)
                            .eagleMetalTab()
                    }
                    .buttonStyle(EaglePressableStyle())
                    .accessibilityIdentifier("\(accessibilityPrefix)-elsewhere")
                }
            }
            if searches { searchButton }
        }
    }

    /// All of them: what was being searched for before going to Create does not come back.
    private func browse(favorites: Bool) {
        mode = .explore
        browsing.favoritesOnly = favorites
        browsing.searching = false
        browsing.search = ""
    }

    private func option(_ title: String, chosen: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            guard !chosen else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            choose()
        } label: {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .eagleGalleryTab(selected: chosen)
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var searchButton: some View {
        let open = browsing.searching && mode == .explore
        return Button {
            if open, let shownID { browsing.chosenID = shownID }
            browsing.searching = !open
            browsing.search = ""
            mode = .explore
        } label: {
            Image(systemName: open ? "xmark" : "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44)
                .eagleGalleryTab(selected: false)
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityLabel(open
            ? EagleLocalization.text(en: "Close", es: "Cerrar")
            : EagleLocalization.text(en: "Search", es: "Buscar"))
        .accessibilityIdentifier("\(accessibilityPrefix)-search-toggle")
    }

    private var field: some View {
        TextField(prompt, text: $browsing.search)
        .font(.subheadline)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .focused(typing)
        // Only when it is opened: with something found, coming back to it leaves the keyboard down.
        .onAppear { if browsing.search.isEmpty { typing.wrappedValue = true } }
        .padding(.horizontal, 14)
        .eagleGalleryTab(selected: false)
        .accessibilityIdentifier("\(accessibilityPrefix)-search")
    }
}

/// The large iPhone of these screens.
enum EaglePhoneStage {
    /// As large as fits, with those beside it still in sight.
    static func phone(in room: CGSize) -> CGSize {
        let height = max(min(room.height, (room.width - 60) * 2532 / 1170), 60)
        return CGSize(width: (height * 1170 / 2532).rounded(), height: height.rounded())
    }
}

/// The large card of the Card screen.
enum EagleCardStage {
    /// Of the artwork, which is that of a bank card.
    static let ratio: CGFloat = 1200.0 / 757
    static let corner: CGFloat = 0.052

    /// Between it and the ones beside it.
    static let gap: CGFloat = 12

    /// The room it takes on a screen of that width, with its shadow and the marks around some of them.
    static func height(for width: CGFloat) -> CGFloat {
        card(in: CGSize(width: width, height: .infinity)).height + 64
    }

    /// How large it is: it always leaves some room at its sides for the ones beside it.
    static func card(in room: CGSize) -> CGSize {
        let width = max(min(room.width * 0.82, room.height * ratio, 460), 60).rounded()
        return CGSize(width: width, height: (width / ratio).rounded())
    }
}

/// iPhones side by side, or cards, passed with a finger, the chosen one in the middle.
struct EaglePhoneCarousel<Item: Identifiable, Phone: View>: View where Item.ID == String {
    enum Kind { case phone, card }

    var kind = Kind.phone
    let items: [Item]
    let chosen: Item
    let choose: (Item) -> Void
    let open: (Item) -> Void
    @ViewBuilder let phone: (Item) -> Phone

    /// How far the finger has taken them: `drag` on iOS 16 and 17, `panned` from iOS 18 on.
    @GestureState(resetTransaction: Transaction(animation: eaglePhoneSettling)) private var drag: CGFloat = 0
    @State private var panned: CGFloat = 0
    /// How many have gone by. Cards go round even if there are three, and the one that leaves on one side is
    /// not the same view as when it comes on the other.
    @State private var passed = 0
    /// While the screen comes in there are only the ones that can be seen.
    @State private var hasLanded = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        GeometryReader { proxy in
            let room = proxy.size
            let size = kind == .card ? EagleCardStage.card(in: room) : EaglePhoneStage.phone(in: room)
            // From one to the next, with room between them.
            let step: CGFloat = size.width * 0.9 + (kind == .card ? EagleCardStage.gap : 34)
            let index: Int = items.firstIndex { $0.id == chosen.id } ?? 0
            // Those that can be seen and two more on each side, which is as far as one throw goes.
            let reach = Int((room.width / 2 / step).rounded(.up)) + 2
            // After the last one comes the first, unless there are so few that one would be on both sides.
            let goesRound = items.count > (kind == .card ? 2 : 2 * reach + 2)
            let drawn = hasLanded || drag + panned != 0 ? reach : reach - 2
            let pulled: CGFloat = pull(from: index, step: step, goesRound: goesRound)
            // In landscape they go on past this, on each side of the camera.
            let beyond: CGFloat = height == .compact ? 70 : 0
            let side: CGFloat = min(max((room.width - size.width) / 2, 0), 220) + beyond
            ZStack {
                ZStack {
                    ForEach(near(index, reach: drawn, goesRound: goesRound), id: \.id) { _, offset, item in
                        page(item, offset, away: CGFloat(offset) + pulled / step, step: step, size: size)
                    }
                }
                .frame(width: room.width, height: room.height)
                if !reduceTransparency {
                    // Well over and under what is beside the middle one, and gone by there.
                    let past: CGFloat = kind == .card ? 60 : 110
                    HStack {
                        softSide(.leading, side, ends: past)
                        Spacer(minLength: 0)
                        softSide(.trailing, side, ends: past)
                    }
                    // From one edge of the screen to the other.
                    .frame(width: room.width + 2 * beyond, height: size.height + 2 * past)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: room.width, height: room.height)
            .contentShape(Rectangle())
            .modifier(EagleShowSwipe(
                drag: $drag, panned: $panned,
                hasBefore: place(index - 1, goesRound: goesRound) != nil,
                hasAfter: place(index + 1, goesRound: goesRound) != nil
            ) { thrown in
                let steps = Int(min(max((-thrown / step).rounded(), -2), 2))
                // Thrown past the end, it stops at the end.
                for way in [steps, steps.signum()] {
                    guard let next = place(index + way, goesRound: goesRound) else { continue }
                    return select(items[next], by: way)
                }
            })
        }
        .task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            hasLanded = true
        }
    }

    /// Those beside it are sharp next to it and more out of focus the nearer to the edge of the screen. It is
    /// three blurs, each stronger and further out than the one before, so that none shows where it begins.
    private func softSide(_ edge: Edge, _ side: CGFloat, ends: CGFloat) -> some View {
        let outside: Alignment = edge == .leading ? .leading : .trailing
        func blur(_ fade: CGFloat, _ radius: CGFloat, _ depth: CGFloat) -> some View {
            EagleEdgeBlur(edge: edge, fade: side * fade, ends: ends, radius: radius)
                .frame(width: side * depth)
        }
        return ZStack(alignment: outside) {
            blur(0.5, 2, 0.7)
            blur(0.58, 5, 0.58)
            blur(0.65, 12, 0.45)
        }
        .frame(width: side, alignment: outside)
    }

    /// Those that can be on screen, and how many places each is from the chosen one.
    private func near(_ index: Int, reach: Int, goesRound: Bool) -> [(id: String, offset: Int, item: Item)] {
        (-reach...reach).compactMap { offset in
            place(index + offset, goesRound: goesRound).map {
                let item = items[$0]
                return (id: kind == .card ? "\(passed + offset) \(item.id)" : item.id, offset: offset, item: item)
            }
        }
    }

    private func place(_ index: Int, goesRound: Bool) -> Int? {
        if goesRound { return (index % items.count + items.count) % items.count }
        return items.indices.contains(index) ? index : nil
    }

    /// Where there is nothing after the first or the last one, it follows the finger only a little. The same
    /// past the second one, which is as far as it goes when the finger lets go.
    private func pull(from index: Int, step: CGFloat, goesRound: Bool) -> CGFloat {
        let moved = drag + panned
        if place(index + (moved > 0 ? -1 : 1), goesRound: goesRound) == nil { return moved * 0.3 }
        let most = step * 2
        return abs(moved) <= most ? moved : (moved > 0 ? 1 : -1) * (most + (abs(moved) - most) * 0.1)
    }

    private func page(_ item: Item, _ offset: Int, away: CGFloat, step: CGFloat, size: CGSize) -> some View {
        let aside = min(abs(away), 1)
        return phone(item)
            .frame(width: size.width, height: size.height)
            // Darker, not see-through: the backdrop would show under them.
            .colorMultiply(Color(white: 1 - 0.32 * Double(aside)))
            .background {
                // Of a plain shape: that of the picture itself would have to be worked out again as it moves.
                RoundedRectangle(cornerRadius: size.width * (kind == .card ? EagleCardStage.corner : 0.15), style: .continuous)
                    .inset(by: 1)
                    .fill(.black)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 7)
            }
            .background {
                if EagleExclusive.includes(item.id) {
                    EagleShowCracks(around: kind == .card ? .card : .phone)
                        // Only around the one in the middle: beside it there is no room for them.
                        .opacity(1 - Double(aside))
                }
            }
            .scaleEffect(1 - 0.2 * aside)
            .offset(x: away * step)
            .zIndex(-Double(abs(away)))
            .onTapGesture { if item.id == chosen.id { open(item) } else { select(item, by: offset) } }
            .transition(.identity)
    }

    private func select(_ item: Item, by way: Int) {
        guard item.id != chosen.id else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(eaglePhoneSettling) {
            passed += way
            choose(item)
        }
    }
}

private let eaglePhoneSettling = Animation.spring(response: 0.36, dampingFraction: 0.86)

/// Follows a finger that goes sideways, and says how far it was thrown when it lets go. Up and down is left for the
/// screen, which in landscape scrolls.
private struct EagleShowSwipe: ViewModifier {
    let drag: GestureState<CGFloat>
    @Binding var panned: CGFloat
    let hasBefore: Bool
    let hasAfter: Bool
    let thrown: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Here a DragGesture would keep the screen from scrolling.
            content.gesture(EagleSidewaysPan(hasBefore: hasBefore, hasAfter: hasAfter) { panned = $0 } ended: { way in
                if let way { thrown(way) }
                withAnimation(eaglePhoneSettling) { panned = 0 }
            })
        } else {
            content.gesture(
                DragGesture(minimumDistance: 12)
                    .updating(drag) { value, drag, _ in drag = value.translation.width }
                    .onEnded { thrown(($0.translation.width + $0.predictedEndTranslation.width) / 2) }
            )
        }
    }
}

/// The wallpapers side by side, each on its iPhone.
struct EagleWallpaperCarousel: View {
    let items: [EagleWallpaper]
    let chosen: EagleWallpaper
    /// Off while something else is over it.
    let active: Bool
    let choose: (EagleWallpaper) -> Void
    let open: (EagleWallpaper) -> Void

    /// The one that has stayed in the middle long enough to move.
    @State private var movingID: String?
    /// Those whose picture could not be downloaded, which is when "Try again" shows on them.
    @State private var failed: Set<String> = []
    @ObservedObject private var network = EagleWallpaperNetwork.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eagleTabIsCurrent) private var tabIsCurrent
    @Environment(\.scenePhase) private var scenePhase

    /// It plays by itself on Wi-Fi. Otherwise a tap on the iPhone still opens the video.
    private var playsAlone: Bool {
        network.isFree == true && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        EaglePhoneCarousel(items: items, chosen: chosen, choose: choose, open: open) { item in
            EagleWallpaperPhone(
                wallpaper: item,
                motion: item.id == movingID ? item.motionPreviewURL : nil,
                playing: active && tabIsCurrent && scenePhase == .active,
                // Where it does not move by itself, that there is a video and a tap opens it.
                offersVideo: item.id == chosen.id && network.isFree != nil && !playsAlone && item.motionPreviewURL != nil,
                onFailed: { if $0 { failed.insert(item.id) } else { failed.remove(item.id) } }
            )
        }
        .task(id: "\(chosen.id)-\(playsAlone)") {
            // The one that is leaving goes on moving until it is out of the middle.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            movingID = playsAlone ? chosen.id : nil
        }
        .accessibilityElement(children: failed.contains(chosen.id) ? .contain : .ignore)
        .accessibilityLabel(chosen.displayName)
        .accessibilityHint(EagleLocalization.text(en: "Watch video preview", es: "Ver video de muestra"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(chosen) }
        .accessibilityAdjustableAction { direction in
            let index = (items.firstIndex { $0.id == chosen.id } ?? 0) + (direction == .increment ? 1 : -1)
            if items.indices.contains(index) { choose(items[index]) }
        }
        .accessibilityIdentifier("wallpaper-carousel")
    }
}

extension EagleWallpaper {
    /// The light still picture, or the preview where there is none.
    var showsURL: URL? { stillPreviewURL ?? previewURL }
}

/// One wallpaper on an iPhone: its lock screen, and over it the video of what it does when unlocking.
private struct EagleWallpaperPhone: View {
    let wallpaper: EagleWallpaper
    let motion: URL?
    let playing: Bool
    let offersVideo: Bool
    let onFailed: (Bool) -> Void
    @State private var failed = false

    var body: some View {
        EagleDeviceFrame {
            EagleWallpaperScreen(wallpaper: wallpaper, motion: motion, playing: playing, showsRetry: true, onFailed: {
                failed = $0
                onFailed($0)
            }) {
                ZStack {
                    Color(uiColor: .secondarySystemGroupedBackground)
                    if !failed { EagleRainbowSpinner(size: 18) }
                }
            }
            .overlay {
                if offersVideo, !failed {
                    Image(systemName: "play.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: 1.5)
                        .frame(width: 52, height: 52)
                        .background(.black.opacity(0.55), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1) }
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// What is on that iPhone's screen.
struct EagleWallpaperScreen<Placeholder: View>: View {
    /// The previews are captures with a line of the tool that recorded them at the very bottom: only what
    /// is above it is shown, a little larger so that it still fills the screen.
    private let shown: CGFloat = 0.945

    let wallpaper: EagleWallpaper
    let motion: URL?
    let playing: Bool
    var showsRetry = false
    var onReady: () -> Void = {}
    var onFailed: (Bool) -> Void = { _ in }
    /// Holds its place until the picture is there.
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        ZStack {
            EagleGalleryArt(
                url: wallpaper.showsURL, pixels: 1200, showsRetry: showsRetry, onReady: { if $0 { onReady() } },
                onFailed: onFailed, placeholder: placeholder
            )
            .id(wallpaper.showsURL)
            if let foreground = wallpaper.foregroundPreviewURL {
                AsyncImage(url: foreground) { $0.image?.resizable().scaledToFill() }
            }
            if let motion {
                EagleWallpaperMotion(url: motion, playing: playing)
            }
        }
        .scaleEffect(1 / shown, anchor: .top)
    }
}

/// The main button of the screen and, where there is something to explain about it, a small one beside it.
struct EagleWallpaperBar<Action: View, Notice: View>: View {
    let hasNotice: Bool
    @Binding var showsNotice: Bool
    @ViewBuilder let notice: Notice
    @ViewBuilder let action: Action

    var body: some View {
        if hasNotice, showsNotice {
            notice
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .eagleActionBarCard()
        }
        HStack(spacing: 8) {
            action
            if hasNotice {
                Button { showsNotice.toggle() } label: {
                    Image(systemName: showsNotice ? "xmark" : "info")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 50, height: 50)
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .foregroundStyle(.primary)
                .accessibilityLabel(showsNotice
                    ? EagleLocalization.text(en: "Close", es: "Cerrar")
                    : EagleLocalization.text(en: "More information", es: "Más información"))
                .accessibilityIdentifier("wallpaper-notice")
            }
        }
    }
}

/// Whether downloading a few megabytes nobody asked for is all right: not on mobile data, a hotspot or with
/// Low Data Mode.
@MainActor
final class EagleWallpaperNetwork: ObservableObject {
    static let shared = EagleWallpaperNetwork()

    /// Nil for the moment it takes to know.
    @Published private(set) var isFree: Bool?
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let free = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor [weak self] in
                if self?.isFree != free { self?.isFree = free }
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }
}

/// A wallpaper's video, silent and over and over, right where its still picture is.
private struct EagleWallpaperMotion: UIViewRepresentable {
    let url: URL
    let playing: Bool

    func makeUIView(context: Context) -> EagleWallpaperMotionView { EagleWallpaperMotionView() }

    func updateUIView(_ view: EagleWallpaperMotionView, context: Context) {
        view.show(url, playing: playing)
    }

    static func dismantleUIView(_ view: EagleWallpaperMotionView, coordinator: ()) { view.stop() }
}

private final class EagleWallpaperMotionView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private var url: URL?
    private var player: AVPlayer?
    private var end: AnyCancellable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ url: URL, playing: Bool) {
        if self.url != url { load(url) }
        playing ? player?.play() : player?.pause()
    }

    func stop() {
        end = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        (layer as? AVPlayerLayer)?.player = nil
        (player, url) = (nil, nil)
    }

    private func load(_ url: URL) {
        end = nil
        let item = AVPlayerItem(url: url)
        let player = player ?? AVPlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.replaceCurrentItem(with: item)
        (layer as? AVPlayerLayer)?.player = player
        end = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .sink { [weak player] _ in player?.seek(to: .zero) }
        (self.player, self.url) = (player, url)
    }
}
