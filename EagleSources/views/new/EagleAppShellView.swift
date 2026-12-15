import SwiftUI
import SafariServices

private enum EagleAppSection: Hashable {
    case access
    case customize
}

struct EagleAppShellView: View {
    let passcodeAccess: EaglePasscodeScreenAccess
    @ObservedObject private var sceneManager = EagleSceneManager.shared
    @State private var selectedSection = EagleAppSection.customize
    /// Observed so the tab titles and contents change language at once, like the rest of the app.
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    /// Bumped a moment after the language changes, once no menu or sheet is still open: the tabs are
    /// then rebuilt in the new language. Rebuilding them at once tore the language menu and the
    /// Settings sheet out from under the finger while they were still on screen, freezing the app.
    @State private var languageEpoch = 0
    @State private var languageRebuildPending = false
    /// Before iOS 26 the system tab bar is a flat strip. There Eagle hides it and floats its own glass
    /// capsule, drawn like the iOS 26 bar; the tabs themselves stay the same.
    private let usesFloatingBar = EagleFloatingTabBar.isNeeded
    @State private var keyboardShown = false
    /// Room the tab screens leave at the bottom so their last rows clear the floating bar.
    @State private var floatingBarClearance: CGFloat = 49

    private let shellBackground = Color(uiColor: .systemGroupedBackground)

    var body: some View {
        TabView(selection: $selectedSection) {
            EagleBeta10AccessView()
                // Rebuilt in the new language at once (cards that hold no language state otherwise
                // keep their old text until reopened). The tab itself stays where it is.
                .id(languageEpoch)
                .environment(\.eagleMediaPreviewsEnabled, selectedSection == .access)
                .environment(\.eagleTabIsCurrent, selectedSection == .access)
                .modifier(EagleFloatingTabBarRoom(enabled: usesFloatingBar, height: keyboardShown ? 0 : floatingBarClearance))
                .tabItem {
                    Label(EagleLocalization.text(en: "Access", es: "Acceso"), systemImage: "lock.shield.fill")
                }
                .tag(EagleAppSection.access)

            EagleHomeView(passcodeAccess: passcodeAccess)
                .id(languageEpoch)
                .environment(\.eagleMediaPreviewsEnabled, selectedSection == .customize)
                .environment(\.eagleTabIsCurrent, selectedSection == .customize)
                .modifier(EagleFloatingTabBarRoom(enabled: usesFloatingBar, height: keyboardShown ? 0 : floatingBarClearance))
                .tabItem {
                    Label(EagleLocalization.text(en: "Customize", es: "Personalizar"), systemImage: "sparkles")
                }
                .tag(EagleAppSection.customize)
        }
        .tint(.primary)
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .background(shellBackground.ignoresSafeArea())
        .overlay {
            if usesFloatingBar {
                floatingBar
            }
        }
        // Only Eagle's own on-screen keyboard counts: not a hardware keyboard's small bar or another app's.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard usesFloatingBar else { return }
            let info = note.userInfo
            guard (info?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool) ?? true,
                  let end = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let covers = end.height > 120 && end.minY < UIScreen.main.bounds.height - 1
            guard covers != keyboardShown else { return }
            withAnimation(.easeOut(duration: 0.2)) { keyboardShown = covers }
        }
        // A light tick when switching tabs, like a system picker.
        .onChange(of: selectedSection) { _ in UISelectionFeedbackGenerator().selectionChanged() }
        .onChange(of: language) { _ in rebuildTabsWhenSettled() }
        .onAppear {
            // The screens land as soon as Eagle opens. With the welcome on top this happens out of sight,
            // so when it opens they are already in place and nothing lands afterwards.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { EagleArrival.shared.arrive() }
        }
        .eagleNotice(item: $sceneManager.notice, title: "Eagle Scenes") { $0.message }
        .overlay {
            if sceneManager.isApplying {
                EagleBlockingProgress(
                    title: EagleLocalization.text(
                        en: "Applying Scene safely",
                        es: "Aplicando Scene de forma segura"
                    ),
                    progress: sceneManager.progress
                )
            }
        }
    }

    /// The glass capsule, low over the home indicator like the iOS 26 bar. Hidden under the keyboard.
    private var floatingBar: some View {
        GeometryReader { proxy in
            // Read from the window: inside this edge-ignoring reader the proxy reports 0, which left the
            // capsule sitting on the home indicator.
            let safeBottom = EagleFloatingTabBar.windowSafeBottom
            let bottomGap = EagleFloatingTabBar.bottomGap(safeBottom: safeBottom)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if !keyboardShown {
                    EagleFloatingTabBar(
                        selection: $selectedSection,
                        onReselect: { EagleTabBarControllerInset.popSelectedTabToRoot() },
                        items: [
                            .init(
                                section: .access,
                                title: EagleLocalization.text(en: "Access", es: "Acceso"),
                                systemImage: "lock.shield.fill"
                            ),
                            .init(
                                section: .customize,
                                title: EagleLocalization.text(en: "Customize", es: "Personalizar"),
                                systemImage: "sparkles"
                            ),
                        ]
                    )
                    .padding(.bottom, bottomGap)
                    .transition(.opacity.combined(with: .offset(y: 24)))
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear { floatingBarClearance = EagleFloatingTabBar.clearance(safeBottom: safeBottom, gap: bottomGap) }
            .onChange(of: proxy.size) { _ in
                let value = EagleFloatingTabBar.windowSafeBottom
                floatingBarClearance = EagleFloatingTabBar.clearance(
                    safeBottom: value,
                    gap: EagleFloatingTabBar.bottomGap(safeBottom: value)
                )
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard)
    }

    /// Lets the language menu finish closing, and waits for any sheet or alert (Settings shows its own
    /// texts in the new language meanwhile), then rebuilds both tabs in the new language.
    private func rebuildTabsWhenSettled() {
        guard !languageRebuildPending else { return }
        languageRebuildPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { finishLanguageRebuild() }
    }

    private func finishLanguageRebuild() {
        if Self.windowIsPresenting {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { finishLanguageRebuild() }
            return
        }
        languageRebuildPending = false
        EagleThemeCrossfade.run()
        languageEpoch += 1
    }

    /// True while the app's window shows a sheet, cover or alert (the notification window is ignored).
    private static var windowIsPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { window in
                window.windowLevel == .normal && !window.isHidden
                    && window.rootViewController?.presentedViewController != nil
            }
    }

}

/// Hides the flat system tab bar and keeps the screen's last rows above the floating capsule. Pushed
/// screens inherit both, so their own bottom bars sit on top of the capsule, as over the system bar.
private struct EagleFloatingTabBarRoom: ViewModifier {
    let enabled: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        if enabled {
            content
                .toolbar(.hidden, for: .tabBar)
                .background(EagleTabBarControllerInset(bottom: height).accessibilityHidden(true))
        } else {
            content
        }
    }
}

/// Reserves the capsule's room the way the system bar does: on the tab controller itself, so every
/// screen pushed inside a tab (and its own bottom bar) gets it too. Also keeps the flat bar hidden.
private struct EagleTabBarControllerInset: UIViewRepresentable {
    let bottom: CGFloat

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.bottom = bottom
        view.apply()
    }

    private static weak var controller: UITabBarController?

    /// Back to the first screen of the chosen tab (UIKit's own pop keeps SwiftUI's stack in step).
    static func popSelectedTabToRoot() {
        guard let selected = controller?.selectedViewController else { return }
        var queue: [UIViewController] = [selected]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let navigation = current as? UINavigationController, navigation.viewControllers.count > 1 {
                navigation.popToRootViewController(animated: true)
                return
            }
            queue.append(contentsOf: current.children)
        }
    }

    final class Probe: UIView {
        var bottom: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }

        func apply() {
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let current = responder {
                if let tabs = current as? UITabBarController {
                    EagleTabBarControllerInset.controller = tabs
                    if #available(iOS 18.0, *) {
                        if !tabs.isTabBarHidden { tabs.setTabBarHidden(true, animated: false) }
                    }
                    if !tabs.tabBar.isHidden { tabs.tabBar.isHidden = true }
                    if tabs.additionalSafeAreaInsets.bottom != bottom {
                        tabs.additionalSafeAreaInsets.bottom = bottom
                    }
                    return
                }
                responder = current.next
            }
        }
    }
}

/// A glass capsule tab bar for iOS 16–18, drawn after the iOS 26 one: frosted body, bright rim on
/// the rounded ends, and a lighter pill that slides to the chosen tab.
private struct EagleFloatingTabBar: View {
    struct Item: Identifiable {
        let section: EagleAppSection
        let title: String
        let systemImage: String
        var id: EagleAppSection { section }
    }

    @Binding var selection: EagleAppSection
    /// Tapping the tab already chosen goes back to its first screen, as with the system bar.
    var onReselect: () -> Void = {}
    let items: [Item]
    @Environment(\.colorScheme) private var colorScheme

    static let barHeight: CGFloat = 64
    /// Compact like the iOS 26 bar: each tab keeps its own width, so the capsule only wraps its tabs.
    private static let itemWidth: CGFloat = 98

    /// iOS 26 draws its own glass bar. A debug build can force this one there to look at it.
    static var isNeeded: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["EAGLE_FLOATING_TAB_BAR"] == "1" { return true }
        #endif
        // iPad keeps the system bar: on iPadOS 18 it sits at the top, where a capsule below would double it.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        if #available(iOS 26.0, *) { return false }
        return true
    }

    /// The window's bottom safe area (the home indicator's room), 0 on iPhones with a Home button.
    static var windowSafeBottom: CGFloat {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }

    /// Distance from the screen's bottom edge: clear of the home indicator, with a little air.
    static func bottomGap(safeBottom: CGFloat) -> CGFloat {
        safeBottom > 0 ? max(safeBottom - 4, 8) : 12
    }

    /// How far above the safe area the capsule reaches, plus air so a screen's own bottom button
    /// (Apply, Preview) does not sit tight on the capsule.
    static func clearance(safeBottom: CGFloat, gap: CGFloat) -> CGFloat {
        max(barHeight + gap - safeBottom + 10, 0)
    }

    private var dark: Bool { colorScheme == .dark }

    /// Where the finger holds the pill while it is dragged along the bar (pill centre, in bar space).
    @GestureState private var dragX: CGFloat?

    private var selectedIndex: Int { items.firstIndex { $0.section == selection } ?? 0 }

    /// The pill's centre: under the finger while dragged, otherwise on the chosen tab.
    private var pillCenter: CGFloat {
        let inset: CGFloat = 4
        let resting = inset + Self.itemWidth * (CGFloat(selectedIndex) + 0.5)
        guard let dragX else { return resting }
        let low = inset + Self.itemWidth / 2
        let high = inset + Self.itemWidth * (CGFloat(items.count) - 0.5)
        return min(max(dragX, low), high)
    }

    private var lifted: Bool { dragX != nil }

    var body: some View {
        ZStack(alignment: .leading) {
            // The selection pill: grows 2 pt on every side while lifted by the finger.
            Capsule(style: .continuous)
                .fill(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.075))
                .frame(
                    width: Self.itemWidth + (lifted ? 4 : 0),
                    height: Self.barHeight - 8 + (lifted ? 4 : 0)
                )
                .offset(x: pillCenter - (Self.itemWidth + (lifted ? 4 : 0)) / 2)
                .allowsHitTesting(false)
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    tab(item, index: index)
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(height: Self.barHeight)
        .eagleGlass(.capsule)
        .contentShape(Capsule(style: .continuous))
        // Slide a finger along the bar to move the pill, like the iOS 26 bar; lifting picks the tab under it.
        .highPriorityGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .local)
                // Gesture state: if the system cancels the drag the pill settles back on its own.
                .updating($dragX, body: { value, state, transaction in
                    transaction.animation = .interactiveSpring(response: 0.22, dampingFraction: 0.86)
                    state = value.location.x
                })
                .onEnded { value in
                    // Only a sideways slide that ends on the bar picks a tab; a vertical swipe does not.
                    let sideways = abs(value.translation.width) >= abs(value.translation.height)
                    let onBar = (-24...(Self.barHeight + 24)).contains(value.location.y)
                    guard sideways, onBar else { return }
                    let index = nearestIndex(to: value.location.x)
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                        selection = items[index].section
                    }
                }
        )
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: selection)
        .padding(.horizontal, 22)
        .accessibilityElement(children: .contain)
    }

    private func nearestIndex(to x: CGFloat) -> Int {
        let raw = Int(((x - 4) / Self.itemWidth).rounded(.down))
        return min(max(raw, 0), items.count - 1)
    }

    private func tab(_ item: Item, index: Int) -> some View {
        let selected = item.section == selection
        // While dragged, the tab under the pill grows a little, as if seen through the lens.
        let underPill = lifted && nearestIndex(to: pillCenter) == index
        return Button {
            guard !selected else { onReselect(); return }
            selection = item.section
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .frame(height: 28)
                Text(item.title)
                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(Color.primary)
            .scaleEffect(underPill ? 1.15 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: underPill)
            .padding(.horizontal, 6)
            .frame(width: Self.itemWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(EagleFloatingTabPressStyle())
        .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.systemImage) }
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The pressed tab gives slightly, like the iOS 26 bar under a finger.
private struct EagleFloatingTabPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Eagle's official Telegram channel.
enum EagleLinks {
    static let telegram = URL(string: "https://t.me/LBsignapp")!
}

/// Opens a link (Telegram) in Safari inside Eagle, tinted Telegram blue.
struct TelegramSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(red: 0.15, green: 0.62, blue: 0.87, alpha: 1)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct EagleBeta10AccessView: View {
    @ObservedObject private var sceneManager = EagleSceneManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    @State private var showingSettings = false
    @State private var showingTelegram = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    accessHeader
                        .eagleArrival(0)

                    if sceneManager.hasPendingShortcut {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(
                                EagleLocalization.text(en: "Scene waiting", es: "Scene en espera"),
                                systemImage: "bolt.shield.fill"
                            )
                            .font(.headline)
                            .foregroundStyle(.primary)

                            EagleAccessView(compact: true) {
                                sceneManager.applyPendingShortcutIfNeeded()
                            }
                        }
                        .eagleArrival(1)
                    } else {
                        EagleAccessView(compact: false) {
                            sceneManager.applyPendingShortcutIfNeeded()
                        }
                        .eagleArrival(1)
                        .eagleScrollDepth()
                    }

                    EaglePrepareReportButton()
                    .eagleArrival(2)
                    .eagleScrollDepth()

                    VStack(alignment: .leading, spacing: 10) {
                        Text(EagleLocalization.text(en: "Access tools", es: "Herramientas de acceso"))
                            .font(.headline)
                            .eagleBackdropText()
                            .padding(.horizontal, 2)
                            .accessibilityAddTraits(.isHeader)

                        VStack(spacing: 0) {
                            NavigationLink(destination: EagleCompatibilityCenterView()) {
                                accessRow(
                                    title: EagleLocalization.text(en: "Compatibility", es: "Compatibilidad"),
                                    subtitle: EagleLocalization.text(
                                        en: "Device support and reports",
                                        es: "Compatibilidad y reportes"
                                    ),
                                    systemImage: "checkmark.shield.fill",
                                    accent: .blue
                                )
                            }

                            Divider().padding(.leading, 65)

                            NavigationLink(destination: EagleSystemView()) {
                                accessRow(
                                    title: "Eagle System",
                                    subtitle: EagleLocalization.text(
                                        en: "Guardian and recovery",
                                        es: "Guardian y recuperación"
                                    ),
                                    systemImage: "shield.lefthalf.filled",
                                    accent: .indigo
                                )
                            }
                        }
                        .buttonStyle(EaglePressableStyle(kind: .row))
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
                        }
                        .eagleSurfaceShadow(cornerRadius: 22)
                    }
                    .eagleArrival(3)
                    .eagleScrollDepth()

                    telegramCard
                        .eagleArrival(4)
                        .eagleScrollDepth()

                    trustNote
                        .eagleArrival(5)
                        .eagleScrollDepth()
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .background(EagleBackdrop().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .eagleRootNavigationBar()
            .eagleStatusBarVeil()
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private var accessHeader: some View {
        EagleHeaderBar(language: $language) {
            showingSettings = true
        }
    }

    private func accessRow(
        title: String,
        subtitle: String,
        systemImage: String,
        accent: Color
    ) -> some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .eagleArrivalBounce(delay: 0.5)
                .frame(width: 38, height: 38)
                .background(
                    Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var telegramCard: some View {
        Button {
            showingTelegram = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.24, green: 0.70, blue: 0.90),
                                    Color(red: 0.11, green: 0.52, blue: 0.79),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: -1, y: 1)
                }
                .frame(width: 54, height: 54)

                Text(EagleLocalization.text(en: "Join the channel", es: "Únete al canal"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .eagleRainbowSweep()

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(EaglePressableStyle(kind: .row))
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
        }
        .eagleSurfaceShadow(cornerRadius: 22)
        .sheet(isPresented: $showingTelegram) {
            TelegramSafariView(url: EagleLinks.telegram)
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Join the channel", es: "Únete al canal"))
        .accessibilityAddTraits(.isButton)
    }

    private var trustNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.primary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(EagleLocalization.text(en: "You stay in control", es: "Tú mantienes el control"))
                    .font(.subheadline.weight(.semibold))
                Text(EagleLocalization.text(
                    en: "Preparation starts only when you press Prepare iPhone.",
                    es: "La preparación comienza solo cuando pulsas Preparar iPhone."
                ))
                .font(.footnote)
                .foregroundStyle(EagleVisualTheme.secondaryText(for: colorScheme))
            }
            Spacer()
        }
        .padding(.top, 4)
    }
}
