import SwiftUI
import UIKit
import Combine

enum EagleNoticeKind: Sendable {
    case success, error, information

    /// Only a result has one.
    var symbol: String? {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.circle.fill"
        case .information: return nil
        }
    }

    /// When something goes wrong only the words are red.
    var symbolColor: Color { self == .error ? .primary : .green }
}

struct EagleDynamicNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let kind: EagleNoticeKind
    let actionTitle: String?
    let action: (() -> Void)?
    /// The opposite of what it comes out over: white over black, black over white.
    var lightCard = true
}

/// One visible notification and one cancellable expiry. No polling, network,
/// background work or permanent animation. Only the card itself takes touches (a tap or a push up
/// closes it); everywhere else, taps reach the app underneath.
@MainActor
final class EagleNotifications: ObservableObject {
    static let shared = EagleNotifications()
    @Published private(set) var current: EagleDynamicNotice?
    @Published private(set) var visible = false
    private weak var scene: UIWindowScene?
    private var window: EagleNoticeWindow?
    private var expiry: Task<Void, Never>?
    private var retirement: Task<Void, Never>?
    private var presentation: Task<Void, Never>?
    private var pending: EagleDynamicNotice?
    private var observers: [NSObjectProtocol] = []
    /// Where the card sits on screen while it is showing; the only area of the overlay that takes touches.
    fileprivate var cardRect: CGRect = .zero
    /// Length of the exit in EagleNoticeCard, plus a little margin.
    static let exitDuration: UInt64 = 520_000_000

    private init() {
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main
        ) { _ in
            Task { @MainActor in EagleNotifications.shared.clear() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                let center = EagleNotifications.shared
                guard let next = center.pending else { return }
                center.pending = nil
                center.schedule(next)
            }
        })
    }

    func attach(to scene: UIWindowScene) {
        self.scene = scene
        if let next = pending, UIApplication.shared.applicationState == .active {
            pending = nil
            schedule(next)
        }
    }

    func show(title: String, message: String, kind: EagleNoticeKind = .information,
              actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let next = EagleDynamicNotice(title: title, message: message, kind: kind,
                                     actionTitle: actionTitle, action: action)
        guard UIApplication.shared.applicationState == .active, scene != nil else {
            pending = next // bounded: retain only the most recent completion
            return
        }
        if visible {
            // Repeated actions replace the current notice without queuing a
            // second entrance animation or delaying the new result.
            presentation?.cancel()
            presentation = nil
            present(next)
        } else {
            schedule(next)
        }
    }

    func result(_ succeeded: Bool, title: String, message: String) {
        show(title: title, message: message, kind: succeeded ? .success : .error)
    }

    private func schedule(_ next: EagleDynamicNotice) {
        presentation?.cancel()
        presentation = Task { [weak self] in
            // Let the triggering control finish its own state transition first.
            do { try await Task.sleep(nanoseconds: 320_000_000) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.presentation = nil
            guard UIApplication.shared.applicationState == .active else {
                self.pending = next
                return
            }
            self.present(next)
        }
    }

    private func present(_ next: EagleDynamicNotice) {
        guard let scene else { pending = next; return }
        expiry?.cancel()
        retirement?.cancel()
        var incoming = next
        if window == nil {
            let overlay = EagleNoticeWindow(windowScene: scene)
            overlay.touchArea = { [weak self] in
                guard let self, self.visible else { return .zero }
                return self.cardRect
            }
            overlay.windowLevel = .normal + 1
            overlay.backgroundColor = .clear
            let controller = UIHostingController(rootView: EagleNoticeOverlay(center: self))
            controller.view.backgroundColor = .clear
            overlay.rootViewController = controller
            EagleStatusBar.adopt(controller, from: scene)
            window = overlay
        }
        incoming.lightCard = EagleStatusBar.topIsDark(in: appWindow(scene))
        current = incoming
        visible = true
        window?.isHidden = false // deliberately never becomes key window
        // Purely visual: actions are not offered from the notice, so no longer lifetime for them. A long
        // message stays longer.
        let base: Double = UIAccessibility.isVoiceOverRunning ? 12 : (incoming.kind == .error ? 7 : 4.5)
        expire(incoming.id, after: base + Double(incoming.message.count / 60))
    }

    private func expire(_ id: UUID, after seconds: Double) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            catch { return }
            guard let self, self.current?.id == id else { return }
            self.dismiss()
        }
    }

    func hold() { expiry?.cancel(); expiry = nil }

    /// After `hold`, when the finger leaves the card where it was.
    fileprivate func release() {
        guard visible, expiry == nil, let current else { return }
        expire(current.id, after: 3)
    }

    private func appWindow(_ scene: UIWindowScene) -> UIWindow? {
        scene.windows.first { !($0 is EagleNoticeWindow) && $0.isKeyWindow }
            ?? scene.windows.first { !($0 is EagleNoticeWindow) }
    }

    func dismiss() {
        beginExit()
    }

    private func beginExit() {
        hold()
        guard let id = current?.id, visible else { return }
        visible = false
        retirement?.cancel()
        retirement = Task { [weak self] in
            // Keep the overlay until the exit has fully played.
            do { try await Task.sleep(nanoseconds: Self.exitDuration) }
            catch { return }
            guard let self, self.current?.id == id else { return }
            // Without `clear`: another notice may already be on its way.
            self.takeDown()
        }
    }

    private func clear() {
        presentation?.cancel(); presentation = nil
        pending = nil
        takeDown()
    }

    private func takeDown() {
        expiry?.cancel(); expiry = nil
        retirement?.cancel(); retirement = nil
        visible = false
        current = nil
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}

/// The notice's window takes only touches on the card; everywhere else, taps reach the app underneath.
private final class EagleNoticeWindow: UIWindow {
    var touchArea: () -> CGRect = { .zero }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let area = touchArea()
        guard !area.isEmpty, area.insetBy(dx: -6, dy: -10).contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

struct EagleNotificationInstaller: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene {
                EagleNotifications.shared.attach(to: scene)
            }
        }
    }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ uiView: Probe, context: Context) {}
}

private struct EagleNoticeOverlay: View {
    @ObservedObject var center: EagleNotifications
    var body: some View {
        GeometryReader { geometry in
            if let notice = center.current {
                // The same card while it is on screen: a new result changes what it says, not the card.
                EagleNoticeCard(notice: notice, visible: center.visible, center: center)
                    .frame(maxWidth: 396)
                    .padding(.horizontal, 14)
                    // Under the status bar and the island, or where they would be.
                    .padding(.top, max(12 - geometry.safeAreaInsets.top, 0) + 6)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// A notification: a crack runs across and opens into the card, the eagle spreads its wings and two cracks cut
/// into the card. It leaves the same way, by itself, with a tap or with a push up.
private struct EagleNoticeCard: View {
    let notice: EagleDynamicNotice
    let visible: Bool
    let center: EagleNotifications
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var run: CGFloat = 0
    @State private var open: CGFloat = 0
    @State private var content: CGFloat = 0
    @State private var wings: CGFloat = 0
    @State private var cracks: CGFloat = 0
    @State private var lift: CGFloat = 0
    @State private var announced: UUID?
    @GestureState private var pushing = false

    private var tone: Color { notice.lightCard ? .white : .black }

    /// Red that reads on the card, for what went wrong.
    private var alarm: Color? {
        guard notice.kind == .error else { return nil }
        return notice.lightCard ? Color(red: 0.82, green: 0.07, blue: 0.09) : Color(red: 1, green: 0.32, blue: 0.29)
    }

    private var rift: EagleNoticeRift { EagleNoticeRift(run: run, open: open) }

    var body: some View {
        card
            .environment(\.colorScheme, notice.lightCard ? .light : .dark)
            .animation(.easeInOut(duration: 0.22), value: notice.id)
            .background {
                GeometryReader { proxy in
                    let rect = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { center.cardRect = rect }
                        .onChange(of: rect) { center.cardRect = $0 }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: EagleNoticeRift.corner, style: .continuous))
            .onTapGesture { close() }
            .gesture(push)
            .offset(y: lift)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(notice.title + ". " + notice.message)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(EagleLocalization.text(en: "Closes the notification", es: "Cierra la notificación"))
            .accessibilityAction { close() }
            .task(id: visible) { await play() }
            .onChange(of: notice.id) { _ in replaced() }
            .onChange(of: pushing) { if !$0 { settle() } }
    }

    private var card: some View {
        HStack(spacing: 13) {
            EagleNoticeWings(spread: wings)
                .foregroundStyle(.primary)
                // Room for the crack.
                .padding(.trailing, 11)
            words
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, notice.kind.symbol == nil ? 24 : 0)
            if let symbol = notice.kind.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(notice.kind.symbolColor)
                    .scaleEffect(0.5 + 0.5 * cracks)
                    .opacity(cracks)
                    .id(symbol)
                    .transition(.opacity)
                    // Room for the crack beside it.
                    .padding(.leading, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 17).padding(.trailing, 18).padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 70)
        .opacity(content)
        // What it says is behind the crack, and shows as it opens.
        .mask { rift }
        .background { slab }
    }

    private var slab: some View {
        ZStack {
            rift.fill(tone)
            // In the colour of what is behind the card, for it to look broken there.
            EagleNoticeCracks(grown: cracks, result: notice.kind.symbol != nil)
                .fill(notice.lightCard ? Color.black : Color(red: 245 / 255, green: 245 / 255, blue: 243 / 255))
                .mask { rift }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.24 * Double(min(open, 1))), radius: 14, y: 7)
        .accessibilityHidden(true)
    }

    private var words: some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(alarm ?? .primary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                Text(notice.message)
                    .font(.footnote)
                    .foregroundStyle(alarm ?? .secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 6 : 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .id(notice.id)
            .transition(.opacity)
        }
    }

    /// It gives a little under the finger, never as far as the clock and the island.
    private var push: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($pushing) { _, state, _ in state = true }
            .onChanged { value in
                guard visible else { return }
                center.hold()
                let y = value.translation.height
                lift = (y < 0 ? -12 : 12) * (1 - exp(-abs(y) / 50))
            }
            .onEnded { value in
                guard visible else { return }
                if value.translation.height < -22 || value.predictedEndTranslation.height < -70 {
                    center.dismiss()
                }
            }
    }

    /// Back in its place, also when the system takes the gesture away halfway.
    private func settle() {
        guard visible else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.74)) { lift = 0 }
        center.release()
    }

    private func close() {
        guard visible else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        center.dismiss()
    }

    /// The notice on screen now, once: it may have changed since this view was made.
    private func announce() {
        guard let notice = center.current, notice.id != announced else { return }
        announced = notice.id
        switch notice.kind {
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .information: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        UIAccessibility.post(notification: .announcement, argument: notice.title + ". " + notice.message)
    }

    /// Another result while the card is out: the eagle flaps once.
    private func replaced() {
        guard visible, open > 0 else { return }
        announce()
        guard !reduceMotion else { return }
        wings = 0.35
        withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { wings = 1 }
    }

    private func pause(_ seconds: Double) async -> Bool {
        do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return false }
        return !Task.isCancelled
    }

    private func play() async {
        if reduceMotion {
            if visible {
                (run, open, wings, lift) = (1, 1, 1, 0)
                announce()
            }
            withAnimation(.easeInOut(duration: 0.25)) { content = visible ? 1 : 0; cracks = visible ? 1 : 0 }
            if !visible {
                guard await pause(0.25) else { return }
                (run, open) = (0, 0)
            }
        } else if visible {
            if content < 0.01 { lift = 0 } else { withAnimation(.easeOut(duration: 0.2)) { lift = 0 } }
            withAnimation(.easeOut(duration: 0.24)) { run = 1 }
            guard await pause(0.17) else { return }
            withAnimation(.spring(response: 0.44, dampingFraction: 0.76)) { open = 1 }
            withAnimation(.easeOut(duration: 0.26).delay(0.05)) { content = 1 }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.56).delay(0.1)) { wings = 1 }
            guard await pause(0.2) else { return }
            announce()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.6)) { cracks = 1 }
        } else {
            withAnimation(.easeOut(duration: 0.13)) { content = 0; cracks = 0 }
            guard await pause(0.06) else { return }
            withAnimation(.easeInOut(duration: 0.24)) { open = 0; wings = 0 }
            guard await pause(0.2) else { return }
            withAnimation(.easeIn(duration: 0.17)) { run = 0 }
        }
    }
}

private struct EagleNoticeModifier<Item: Identifiable>: ViewModifier {
    @Binding var item: Item?
    let title: String
    let message: (Item) -> String
    let kind: (Item) -> EagleNoticeKind
    func body(content: Content) -> some View {
        content.onChange(of: item?.id) { _ in deliver() }.onAppear { deliver() }
    }
    private func deliver() {
        guard let value = item else { return }
        EagleNotifications.shared.show(title: title, message: message(value), kind: kind(value))
        item = nil
    }
}

extension View {
    func eagleNotice<Item: Identifiable>(item: Binding<Item?>, title: String,
        kind: @escaping (Item) -> EagleNoticeKind = { _ in .information },
        message: @escaping (Item) -> String) -> some View {
        modifier(EagleNoticeModifier(item: item, title: title, message: message, kind: kind))
    }
    func eagleStatus(_ status: Binding<String?>, title: String) -> some View {
        onChange(of: status.wrappedValue) { value in
            guard let value else { return }
            EagleNotifications.shared.show(title: title, message: value)
            status.wrappedValue = nil
        }
    }
}
