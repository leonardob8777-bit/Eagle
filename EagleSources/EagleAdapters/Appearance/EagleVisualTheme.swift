import SwiftUI
import UIKit

enum EagleVisualTheme {
    static let accent = Color(red: 0.34, green: 0.29, blue: 0.88)
    static let actionFill = Color.primary
    static let actionText = Color(uiColor: .systemBackground)

    static let accentUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.58, green: 0.50, blue: 1.0, alpha: 1)
            : UIColor(red: 0.29, green: 0.24, blue: 0.78, alpha: 1)
    }

    static func secondaryText(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.74)
            : Color.black.opacity(0.68)
    }

    static func surfaceBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.11)
    }

    static func surfaceShadow(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.clear
            : Color.black.opacity(0.06)
    }
}

/// Eagle's switches: a capsule split by the cut of the Eagle mark, like the icons. Turning it on slides the
/// cut across and uses the system's green. Off keeps the neutral appearance.
/// Applied once at the root, so every switch in the app gets it. Appearance only.
struct EagleSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        EagleSwitchRow(configuration: configuration)
    }
}

private struct EagleSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    /// The side a finger has slid it to. It counts when the finger lets go, so it can be taken back.
    @State private var held: Bool?
    /// The finger slid the switch, so lifting it is not a tap as well.
    @State private var slid = false

    var body: some View {
        HStack(spacing: 8) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if !slid { turn(on: !configuration.isOn) }
            } label: {
                Color.clear
            }
            .buttonStyle(EagleSwitchFace(isOn: held ?? configuration.isOn, slid: $slid))
            .modifier(EagleSwitchSlide(isEnabled: isEnabled) { way in
                slid = true
                held = side(way)
            } ended: { way in
                if let way { turn(on: side(way)) }
                held = nil
                // After the button has seen the same finger lift.
                DispatchQueue.main.async { slid = false }
            })
            .opacity(isEnabled ? 1 : 0.4)
        }
        // To VoiceOver it is the system's switch, with its name and its state.
        .accessibilityRepresentation {
            Toggle(configuration).toggleStyle(.switch)
        }
    }

    /// Back where the finger started, it stays as it was.
    private func side(_ way: CGFloat) -> Bool {
        abs(way) < 4 ? configuration.isOn : way > 0
    }

    private func turn(on: Bool) {
        guard on != configuration.isOn else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        configuration.isOn = on
    }
}

/// How far a finger slides the switch sideways, and nil if something else interrupted it.
private struct EagleSwitchSlide: ViewModifier {
    let isEnabled: Bool
    let moved: (CGFloat) -> Void
    let ended: (CGFloat?) -> Void

    @GestureState private var isTouching = false
    @State private var isSideways = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(EagleSidewaysPan(hasBefore: isEnabled, hasAfter: isEnabled, moved: moved, ended: ended))
        } else {
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .updating($isTouching) { _, isTouching, _ in isTouching = true }
                        .onChanged { drag in
                            let way = drag.translation
                            if isSideways || abs(way.width) > abs(way.height) {
                                isSideways = true
                                moved(way.width)
                            }
                        }
                        .onEnded { drag in
                            if isSideways { ended(drag.translation.width) }
                        },
                    including: isEnabled ? .all : .subviews
                )
                .onChange(of: isTouching) { touching in
                    guard !touching, isSideways else { return }
                    isSideways = false
                    ended(nil)
                }
        }
    }
}

private struct EagleSwitchFace: ButtonStyle {
    let isOn: Bool
    @Binding var slid: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // Held down, the cut starts to move towards the other side.
        let cut: CGFloat = isOn ? (configuration.isPressed ? 22 : 19) : (configuration.isPressed ? 30 : 33)
        let fill = isOn ? Color(uiColor: .systemGreen) : Color.primary
        ZStack {
            EagleSwitchPlate(cut: cut, leading: true).fill(fill.opacity(isOn ? 0.22 : 0.45))
            EagleSwitchPlate(cut: cut, leading: false).fill(fill.opacity(isOn ? 1 : 0.13))
        }
        .frame(width: 52, height: 31)
        .clipShape(Capsule(style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.76), value: cut)
        // 44 points to touch, without taking more room in the row.
        .padding(6.5)
        .contentShape(Rectangle())
        .padding(-6.5)
        .onChange(of: configuration.isPressed) { pressed in
            if pressed { slid = false }
        }
    }
}

/// One side of the switch, up to the cut. Its slope is that of the edge between the eagle's wing and body.
private struct EagleSwitchPlate: Shape {
    var cut: CGFloat
    let leading: Bool

    var animatableData: CGFloat {
        get { cut }
        set { cut = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let lean = rect.height / 2 * 37.3 / 69
        let edge = leading ? cut - 1 : cut + 1, side = leading ? rect.minX : rect.maxX
        return Path { path in
            path.addLines([
                CGPoint(x: side, y: rect.minY), CGPoint(x: edge + lean, y: rect.minY),
                CGPoint(x: edge - lean, y: rect.maxY), CGPoint(x: side, y: rect.maxY)
            ])
            path.closeSubpath()
        }
    }
}

/// Follows a finger that goes sideways. Up and down is left for the screen, which a DragGesture would keep from
/// scrolling.
@available(iOS 18.0, *)
struct EagleSidewaysPan: UIGestureRecognizerRepresentable {
    let hasBefore: Bool
    let hasAfter: Bool
    let moved: (CGFloat) -> Void
    /// How far it was thrown, or nil if something else interrupted it.
    let ended: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        updateUIGestureRecognizer(pan, context: context)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.hasBefore = hasBefore
        context.coordinator.hasAfter = hasAfter
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let way = context.converter.localTranslation?.x ?? 0, speed = context.converter.localVelocity?.x ?? 0
        switch pan.state {
        case .began, .changed: moved(way)
        case .ended: ended(way + speed * 0.125)
        case .cancelled, .failed: ended(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hasBefore = false
        var hasAfter = false

        /// Where there is none on that side it is not for them: the screen may go back with it.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y) * 0.7 && (speed.x > 0 ? hasBefore : hasAfter)
        }

        /// Going back by swiping anywhere, as on iOS 26, waits for this. From the edge of the screen it does not.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
        }
    }
}

extension View {
    /// The label of a prominent action button (black or white fill): the contrasting colour while the
    /// button can be used, grey while it is disabled, so it never turns white on light grey.
    /// Appearance only.
    func eagleProminentLabel() -> some View {
        modifier(EagleProminentLabel())
    }
}

private struct EagleProminentLabel: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(
            isEnabled ? AnyShapeStyle(EagleVisualTheme.actionText) : AnyShapeStyle(.secondary)
        )
    }
}
