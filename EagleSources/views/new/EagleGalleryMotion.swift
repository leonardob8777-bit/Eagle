import SwiftUI

/// Presentation-only motion shared by Gallery previews. It never changes the
/// media bytes, crop, native geometry or the value sent to SpringBoard.
struct EagleGalleryPresentationMotion: ViewModifier {
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let paused = !active || reduceMotion || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: paused)) { context in
            let time = paused ? 0 : context.date.timeIntervalSinceReferenceDate
            let horizontal = paused ? 0 : sin(time * 0.54) * 1.6
            let vertical = paused ? 0 : cos(time * 0.43) * 1.1
            let scale = paused ? 1 : 1.008 + (sin(time * 0.36) + 1) * 0.004

            content
                .scaleEffect(scale)
                .offset(x: horizontal, y: vertical)
        }
    }
}

private struct EagleGalleryTransitionModifier: ViewModifier {
    let x: CGFloat
    let scale: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: x)
            .scaleEffect(scale)
            .opacity(opacity)
    }
}

enum EagleGallerySelectionTransition {
    static func moving(_ direction: Int) -> AnyTransition {
        let sign: CGFloat = direction < 0 ? -1 : 1
        return .asymmetric(
            insertion: .modifier(
                active: EagleGalleryTransitionModifier(x: 24 * sign, scale: 0.985, opacity: 0),
                identity: EagleGalleryTransitionModifier(x: 0, scale: 1, opacity: 1)
            ),
            removal: .modifier(
                active: EagleGalleryTransitionModifier(x: -18 * sign, scale: 0.992, opacity: 0),
                identity: EagleGalleryTransitionModifier(x: 0, scale: 1, opacity: 1)
            )
        )
    }
}
