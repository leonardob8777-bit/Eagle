import SwiftUI

/// The shape shared by Eagle's floating controls.
enum EagleGlassShape: Equatable {
    case capsule
    case circle
    case rounded(CGFloat)

    fileprivate var swiftUIShape: AnyShape {
        switch self {
        case .capsule: AnyShape(Capsule(style: .continuous))
        case .circle: AnyShape(Circle())
        case .rounded(let radius): AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

extension View {
    /// System glass on iOS 26 and a public material surface on earlier iOS.
    func eagleGlass(_ shape: EagleGlassShape = .capsule, shadow: Bool = true, clear: Bool = false) -> some View {
        modifier(EagleGlassModifier(shape: shape, shadow: shadow, clear: clear))
    }
}

private struct EagleGlassModifier: ViewModifier {
    let shape: EagleGlassShape
    let shadow: Bool
    let clear: Bool
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !EagleGlass.forcesLegacy {
            content.glassEffect(clear ? .clear : .regular, in: shape.swiftUIShape)
        } else {
            content.background {
                shape.swiftUIShape
                    .fill(.ultraThinMaterial)
                    .overlay {
                        shape.swiftUIShape.fill(
                            colorScheme == .dark
                                ? Color.black.opacity(clear ? 0.05 : 0.12)
                                : Color.white.opacity(clear ? 0.08 : 0.20)
                        )
                    }
                    .overlay {
                        shape.swiftUIShape.stroke(
                            Color.white.opacity(colorScheme == .dark ? 0.15 : 0.45),
                            lineWidth: 0.8
                        )
                    }
                    .shadow(
                        color: shadow ? Color.black.opacity(colorScheme == .dark ? 0.25 : 0.10) : .clear,
                        radius: shadow ? 12 : 0,
                        y: shadow ? 4 : 0
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

enum EagleGlass {
    /// Lets a debug build compare the fallback on a device running iOS 26.
    static var forcesLegacy: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["EAGLE_FLOATING_TAB_BAR"] == "1"
        #else
        false
        #endif
    }
}
