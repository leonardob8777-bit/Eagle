import SwiftUI
import UIKit

extension View {
    /// Inner screens (Aura Studio, galleries, styles…) on exactly the same Eagle backdrop as Customize
    /// and Access. The navigation bar is painted in the backdrop's top colour, with its title and back
    /// button in the inverse colours (black on white in dark appearance). The content starts just below
    /// the bar, with no empty band, and while scrolling it dissolves into the top instead of passing
    /// under the title. With the backdrop switched off the screen keeps the plain system background.
    /// Appearance only.
    func eagleScreenBackdrop() -> some View {
        modifier(EagleScreenBackdropModifier())
    }
}

extension View {
    /// For the main tabs, whose navigation bar is hidden: they declare the same bar colours as the
    /// inner screens. Nothing changes on the tabs themselves; while an inner screen is swiped back,
    /// the bar no longer blends towards the default colours, so its title stays readable to the end.
    /// And the bar already has those colours when the next screen comes in: its title and its buttons do
    /// not change colour half way.
    func eagleRootNavigationBar() -> some View {
        modifier(EagleRootNavigationBarModifier())
    }

    /// For Settings, always white on black: its title is white again as soon as a backdrop screen opened from
    /// it starts to leave, instead of staying black on black until it has gone. Appearance only.
    func eagleDarkNavigationBar() -> some View {
        background(EagleNavigationBarClipProbe(active: false, style: .dark))
    }
}

extension View {
    /// For the main tabs, which scroll up to the very top: a veil in the backdrop's top colour behind
    /// the status bar, fading out just below it, so the cards dissolve before reaching the time and
    /// battery instead of passing under them. Appearance only.
    func eagleStatusBarVeil() -> some View {
        modifier(EagleStatusBarVeilModifier())
    }
}

extension EagleBackdrop {
    /// How far below the navigation bar an inner screen's content starts.
    static let contentInset: CGFloat = 26
}

extension View {
    /// For an inner screen where nothing scrolls up to its top: the band that dissolves it there is not
    /// needed and would cut in a straight line whatever is near the navigation bar. Appearance only.
    func eagleTopVeilHidden(_ hidden: Bool) -> some View {
        preference(key: EagleTopVeilHiddenKey.self, value: hidden)
    }
}

private struct EagleTopVeilHiddenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct EagleStatusBarVeilModifier: ViewModifier {
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GeometryReader { proxy in
                let top = proxy.safeAreaInsets.top
                let color = enabled
                    ? EagleScreenBackdropModifier.topColor(colorScheme)
                    : Color(uiColor: .systemGroupedBackground)
                VStack(spacing: 0) {
                    color.frame(height: top)
                    LinearGradient(
                        stops: (0...10).map { i in
                            let u = Double(i) / 10
                            return .init(color: color.opacity(1 - u * u * (3 - 2 * u)), location: u)
                        },
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 22)
                }
                .overlay(alignment: .top) {
                    EagleNumbersTop(light: enabled == (colorScheme == .dark), solid: top, fade: 22)
                }
                .ignoresSafeArea(edges: [.top, .horizontal])
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct EagleRootNavigationBarModifier: ViewModifier {
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .toolbarBackground(enabled ? .visible : .automatic, for: .navigationBar)
            .toolbarBackground(
                enabled ? AnyShapeStyle(EagleScreenBackdropModifier.topColor(colorScheme)) : AnyShapeStyle(.bar),
                for: .navigationBar
            )
            .toolbarColorScheme(enabled ? (colorScheme == .dark ? .light : .dark) : nil, for: .navigationBar)
            .background(EagleNavigationBarClipProbe(
                active: enabled, style: enabled ? (colorScheme == .dark ? .light : .dark) : .unspecified
            ))
    }
}

private struct EagleScreenBackdropModifier: ViewModifier {
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @ObservedObject private var numbers = EagleNumbers.shared
    @State private var screen = UUID()
    @Environment(\.colorScheme) private var colorScheme
    /// The navigation bar's bottom edge and the screen's height, measured below.
    @State private var header: CGFloat = 0
    @State private var screenHeight: CGFloat = 0
    /// Flipped after the screen appears: SwiftUI gets the bar's colours right from the second time it
    /// configures the bar, so it is made to configure it again (with an imperceptibly different shade,
    /// 1/10 of a level). On the first screen each bar carries, right away. On the rest, whose bar already
    /// has them, only once the screen has come in: painting the bar again half way would hold it up.
    @State private var barPass = 0

    /// The content starts just below the navigation bar, with no empty band, and that is where it
    /// comes back to after being pulled down.
    private var contentInset: CGFloat { enabled ? EagleBackdrop.contentInset : 0 }

    func body(content: Content) -> some View {
        content
            // Text that follows the backdrop (`eagleBackdropText`) needs to know it moved down.
            .environment(\.eagleBackdropShift, enabled ? backdropShift : 0)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: contentInset)
            }
            // Content dissolves into the top as it scrolls up: a band in the backdrop's top colour lies
            // over it, opaque behind the status and navigation bars and fading out across the inset.
            // Under that band the backdrop is still the top colour (its fade starts at the bar's edge),
            // so it looks exactly like masking the content, but the scrolling list no longer has to be
            // redrawn off screen on every frame.
            .overlayPreferenceValue(EagleTopVeilHiddenKey.self, alignment: .top) { hidden in
                if enabled, !hidden {
                    GeometryReader { proxy in
                        VStack(spacing: 0) {
                            topColor.frame(height: proxy.safeAreaInsets.top)
                            LinearGradient(
                                stops: (0...12).map { i in
                                    let u = Double(i) / 12
                                    return .init(color: topColor.opacity(1 - u * u * (3 - 2 * u)), location: u)
                                },
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: contentInset)
                        }
                        .overlay(alignment: .top) {
                            EagleNumbersTop(light: colorScheme == .dark, solid: proxy.safeAreaInsets.top, fade: contentInset)
                        }
                        .ignoresSafeArea(edges: [.top, .horizontal])
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .background {
                GeometryReader { proxy in
                    // Exactly the backdrop of Customize and Access. Its top colour holds to 11.8 % of
                    // the screen, about where a navigation bar ends; when the bar is taller (a search
                    // field under the title) the backdrop moves down with it, so the fade still starts
                    // right where the bar ends instead of being cut by it.
                    ZStack(alignment: .top) {
                        if enabled { topColor }
                        EagleBackdrop(lowered: enabled ? backdropShift : 0)
                            .offset(y: enabled ? backdropShift : 0)
                    }
                    // One layer: while the screen slides in or out, the backdrop's base colour no
                    // longer shows as a thin line along its edge.
                    .compositingGroup()
                    .ignoresSafeArea()
                        .onAppear { measure(proxy) }
                        .onChange(of: proxy.size) { _ in measure(proxy) }
                        .onChange(of: proxy.safeAreaInsets.top) { _ in measure(proxy) }
                }
            }
            .clearOfEagleNumbers(stays: true, barArea)
            .environment(\.eagleNumbersScreen, screen)
            .background(EagleNavigationBarClipProbe(active: enabled, style: navigationBarStyle, onBar: refreshBar))
            .modifier(EagleTopScrollEdgeEffectHidden(hidden: enabled))
            // The bar is painted in the backdrop's own top colour (the backdrop holds that colour down
            // to the bar's edge, so nothing changes to the eye), and with a visible bar SwiftUI itself
            // gives the title, the back button and the bar buttons the inverse colours, every time it
            // refreshes the bar, including while scrolling.
            .toolbarBackground(enabled ? .visible : .automatic, for: .navigationBar)
            .toolbarBackground(enabled ? AnyShapeStyle(barColor) : AnyShapeStyle(.bar), for: .navigationBar)
            .toolbarColorScheme(enabled ? (colorScheme == .dark ? .light : .dark) : nil, for: .navigationBar)
            .animation(.easeInOut(duration: EagleBackdrop.toggleDuration), value: enabled)
    }

    private func refreshBar(isNew: Bool) {
        // Coming back to it, its bar is as it was left.
        guard barPass == 0 else { return }
        let delays: [TimeInterval] = isNew ? [0.05, 0.35] : [0.8]
        for pass in delays.indices {
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[pass]) { barPass = pass + 1 }
        }
    }

    /// The bar's colour for this pass: the top colour, nudged by a tenth of a level on odd passes.
    private var barColor: Color {
        // The numbers go on behind the bar, over the same colour.
        if numbers.showing { return topColor.opacity(0.01) }
        guard barPass % 2 == 1 else { return topColor }
        let level = colorScheme == .dark ? 244.9 / 255 : 0.1 / 255
        return colorScheme == .dark ? Color(red: level, green: level, blue: 242.9 / 255) : Color(red: level, green: level, blue: level)
    }

    /// Where the title is, for the hidden numbers to go around it, in this screen or sheet. Before iOS 26 the
    /// buttons beside it have no glass of their own either.
    private func barArea(_ proxy: GeometryProxy) -> CGRect {
        let screen = proxy.frame(in: .global), insets = proxy.safeAreaInsets
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        // In a sheet the bar is at its top; in a full screen, under the time.
        let edge = screen.minY - insets.top, start = edge > 1 ? edge : (window?.safeAreaInsets.top ?? 0)
        let row = CGRect(x: screen.minX, y: start, width: screen.width, height: min(screen.minY - start, 56))
        guard row.height > 30 else { return .zero }
        if #available(iOS 26.0, *) { return row.insetBy(dx: row.width * 0.2, dy: 8) }
        return row
    }

    /// How far the backdrop moves down so its fade starts under a taller navigation bar.
    private var backdropShift: CGFloat {
        guard screenHeight > 0 else { return 0 }
        return max(0, header - screenHeight * EagleBackdropFade.start)
    }

    private func measure(_ proxy: GeometryProxy) {
        header = proxy.safeAreaInsets.top
        screenHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
    }

    /// The same inverse appearance `toolbarColorScheme` asks for, for the probe below.
    private var navigationBarStyle: UIUserInterfaceStyle {
        guard enabled else { return .unspecified }
        return colorScheme == .dark ? .light : .dark
    }

    /// `EagleBackdrop`'s top colour: studio white in dark appearance, black in light.
    private var topColor: Color { Self.topColor(colorScheme) }

    static func topColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 245 / 255, green: 245 / 255, blue: 243 / 255) : .black
    }
}

/// iOS 26 tints the bar's title from the content scrolling under it; here that content is already
/// faded out under the bar, so the title keeps the backdrop's colours instead.
private struct EagleTopScrollEdgeEffectHidden: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(hidden, for: .top)
        } else {
            content
        }
    }
}

/// While a backdrop screen is on screen:
/// - hides the hairline under the navigation bar: the bar is clipped to its own bounds, which cuts the
///   line drawn just below it (and the bar's background behind the status bar, where the backdrop shows
///   the same colour);
/// - gives the bar the inverse appearance. SwiftUI does the same through `toolbarColorScheme`, but not
///   on the first screen opened after launch (the main tabs hide the bar): there it even puts the bar
///   back to the default while scrolling, which would make the title invisible. A sentinel inside the
///   bar hears every change of its appearance and restores the inverse one right away, in the same
///   update, before anything is drawn. Same value as SwiftUI's, so they never disagree.
/// Screens without the backdrop (Laboratory tools, Settings) get the bar back as it was.
private struct EagleNavigationBarClipProbe: UIViewRepresentable {
    let active: Bool
    let style: UIUserInterfaceStyle
    /// Once it has found its bar, and whether no other backdrop screen had been on it.
    var onBar: ((Bool) -> Void)? = nil

    func makeUIView(context: Context) -> EagleNavigationBarClipProbeView {
        let view = EagleNavigationBarClipProbeView()
        view.isUserInteractionEnabled = false
        view.onBar = onBar
        view.active = active
        view.style = style
        return view
    }

    func updateUIView(_ view: EagleNavigationBarClipProbeView, context: Context) {
        view.active = active
        view.style = style
    }
}

final class EagleNavigationBarClipProbeView: UIView {
    var active = false {
        didSet { if oldValue != active { apply() } }
    }
    var style: UIUserInterfaceStyle = .unspecified {
        didSet { if oldValue != style { apply() } }
    }
    var onBar: ((Bool) -> Void)?
    private weak var bar: UINavigationBar?

    /// Screens currently holding each bar, the last to arrive at the end: it is the one that decides, and a
    /// screen that leaves never undoes it. If it does not stay (a swipe back let go half way), the one
    /// under it decides again.
    private static var holders: [ObjectIdentifier: [EagleNavigationBarClipProbeView]] = [:]
    private static let seen = NSHashTable<UINavigationBar>.weakObjects()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            attach()
            // The screen joins its navigation controller, and the bar finishes appearing, just after it
            // enters the window.
            for delay in [0.0, 0.05, 0.15, 0.35, 0.7] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.attach() }
            }
        } else if let held = bar {
            let key = ObjectIdentifier(held)
            let remaining = (Self.holders[key] ?? []).filter { $0 !== self }
            Self.holders[key] = remaining.isEmpty ? nil : remaining
            bar = nil
            if let last = remaining.last {
                last.apply()
            } else {
                Self.sentinel(in: held)?.removeFromSuperview()
                held.clipsToBounds = false
                held.overrideUserInterfaceStyle = .unspecified
            }
        }
    }

    private func attach() {
        guard window != nil else { return }
        if bar == nil, let found = findBar() {
            bar = found
            Self.holders[ObjectIdentifier(found), default: []].append(self)
            if let onBar {
                onBar(!Self.seen.contains(found))
                Self.seen.add(found)
            }
        }
        apply()
    }

    private func apply() {
        guard let bar, Self.holders[ObjectIdentifier(bar)]?.last === self else { return }
        // Clipping only hides the hairline of the bars before iOS 26. iOS 26 bars have no hairline, and
        // clipping them would cut the round back button's shadow into a visible line below the bar.
        let clip: Bool
        if #available(iOS 26.0, *) { clip = false } else { clip = active }
        if bar.clipsToBounds != clip { bar.clipsToBounds = clip }
        let sentinel = Self.sentinel(in: bar) ?? {
            let view = EagleNavigationBarStyleSentinel(frame: .zero)
            bar.addSubview(view)
            return view
        }()
        sentinel.style = style
        if bar.overrideUserInterfaceStyle != style { bar.overrideUserInterfaceStyle = style }
    }

    private static func sentinel(in bar: UINavigationBar) -> EagleNavigationBarStyleSentinel? {
        bar.subviews.lazy.compactMap { $0 as? EagleNavigationBarStyleSentinel }.first
    }

    private func findBar() -> UINavigationBar? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let controller = next as? UIViewController {
                return controller.navigationController?.navigationBar
            }
            responder = next
        }
        return nil
    }
}

/// An invisible view inside the navigation bar: its appearance follows the bar's, so it hears when the
/// bar is put back to the default and restores the inverse appearance in the same update.
final class EagleNavigationBarStyleSentinel: UIView {
    var style: UIUserInterfaceStyle = .unspecified

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        // Transparent rather than hidden, so it keeps receiving the bar's appearance changes.
        alpha = 0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        // The bar's actual appearance, however it was changed.
        guard style != .unspecified, let bar = superview as? UINavigationBar,
              traitCollection.userInterfaceStyle != style else { return }
        bar.overrideUserInterfaceStyle = style
    }
}

extension View {
    /// The fixed bottom bar of an inner screen (Apply, Restore, Prepare), in reach of the thumb, that
    /// stays put while the screen scrolls. The backdrop goes on behind it and so does the content, more
    /// and more out of focus, so there is no band of any colour and no line where the bar begins.
    /// Appearance only.
    func eagleActionBar() -> some View {
        modifier(EagleActionBarModifier())
    }

    /// For words in that bar that are not on a button, such as the progress: a card of their own, so that
    /// they read whatever scrolls behind them. Appearance only.
    func eagleActionBarCard() -> some View {
        padding(14)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
    }
}

private struct EagleActionBarModifier: ViewModifier {
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.eagleActionBarFade) private var contentFade

    /// With Reduce Transparency on, how far above the bar the content starts to fade.
    private let fade: CGFloat = 30

    /// The backdrop's colour at the bottom of the screen: black in dark appearance, studio white in light.
    private var base: Color {
        guard enabled else { return Color(uiColor: .systemGroupedBackground) }
        return colorScheme == .dark ? .black : Color(red: 245 / 255, green: 245 / 255, blue: 243 / 255)
    }

    func body(content: Content) -> some View {
        content
            .clearOfEagleNumbers()
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            // A finger beside a button is not for what is behind the bar.
            .contentShape(Rectangle())
            .background(alignment: .top) {
                Group {
                    if reduceTransparency {
                        solid.padding(.top, -fade)
                    } else if contentFade > 0 {
                        EagleEdgeBlur(edge: .bottom, fade: contentFade + 30).padding(.top, -contentFade)
                    }
                }
                // Beside the camera too, in landscape: it would end there in a straight line.
                .ignoresSafeArea(edges: [.bottom, .horizontal])
                .allowsHitTesting(false)
            }
    }

    /// With Reduce Transparency on, the backdrop's own colour, faded in at the top.
    private var solid: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: (0...10).map { i in
                    let u = Double(i) / 10
                    return .init(color: base.opacity(u * u * (3 - 2 * u)), location: u)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: fade)
            base
        }
    }
}

/// The fixed bottom bar for a screen's actions. Until Eagle is prepared it holds Prepare, always at
/// hand; once ready, the screen's Apply (and Restore/Remove) buttons. Appearance only: the buttons and
/// their actions are the screen's own.
struct EagleApplyBar<Actions: View>: View {
    var ready = true
    /// Called when Prepare finishes, as the screen's own Prepare did.
    var onPrepared: (() -> Void)? = nil
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 8) {
            if ready {
                VStack(spacing: 8) { actions() }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                EagleAccessView(compact: true, onReady: onPrepared)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: ready)
        .eagleActionBar()
    }
}

/// Eagle's segmented controls (option pickers on every screen): solid instead of translucent, so they
/// read the same over the light top of the backdrop as over the dark. The chosen option takes the
/// action colours (white with black text in dark appearance, black with white text in light), the
/// track is opaque. Appearance only.
enum EagleSegmentedAppearance {
    static func apply() {
        let control = UISegmentedControl.appearance()
        // White in dark appearance, black in light.
        control.selectedSegmentTintColor = .label
        control.backgroundColor = .secondarySystemGroupedBackground
        control.setTitleTextAttributes([
            .foregroundColor: UIColor.systemBackground,
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold)
        ], for: .selected)
        control.setTitleTextAttributes([
            .foregroundColor: UIColor.label,
            .font: UIFont.systemFont(ofSize: 13, weight: .medium)
        ], for: .normal)
    }
}

extension View {
    /// An inner screen's introduction (title and description at the top) on its own opaque card, like
    /// the rest of the screen, so it reads over the light top of the backdrop as well as over the dark.
    /// Appearance only.
    func eagleHeaderCard() -> some View {
        self
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

extension View {
    /// For text that scrolls over the main tabs' backdrop (section titles): its colour follows the
    /// backdrop beneath it, white over the dark part and darkening as it moves up onto the light top
    /// (the other way round in light appearance), so it always reads. Computed while drawing, from the
    /// text's position, at no cost to scrolling. Appearance only; iOS 17 and later.
    func eagleBackdropText() -> some View {
        modifier(EagleBackdropTextModifier())
    }
}

private struct EagleBackdropShiftKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// How far an inner screen's backdrop sits lower than the main tabs' (under a taller bar).
    var eagleBackdropShift: CGFloat {
        get { self[EagleBackdropShiftKey.self] }
        set { self[EagleBackdropShiftKey.self] = newValue }
    }
}

private struct EagleBackdropTextModifier: ViewModifier {
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.eagleBackdropShift) private var shift

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *), enabled {
            let dark = colorScheme == .dark
            let screenHeight = max(UIScreen.main.bounds.height, 1)
            let shift = shift
            content.visualEffect { effect, proxy in
                let y = (proxy.frame(in: .global).midY - shift) / screenHeight
                let flip = EagleBackdropFade.turn(at: y)
                return effect.brightness(dark ? -flip : flip)
            }
            .clearOfEagleNumbers()
        } else {
            content.clearOfEagleNumbers()
        }
    }
}
