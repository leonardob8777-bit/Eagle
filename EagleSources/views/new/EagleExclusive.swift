import SwiftUI

// What Eagle makes for itself, like the Eagle Pack, wears the cracks of the app's icon: they break out of its
// edge, and its tag is a slab broken in two. Appearance only.

enum EagleExclusive {
    /// Every catalogue names them the same way.
    static func includes(_ id: String) -> Bool { id.hasPrefix("eagle-") }
}

/// The tag of what is only in Eagle: one half black and the other white, with a crack between them, like the
/// card of the Eagle Pack.
struct EagleExclusiveTag: View {
    /// Of its letters, in points: it is twice as tall.
    var size: CGFloat = 8.5
    /// Without its word it is only the eagle and the crack.
    var worded = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.6, style: .continuous)
        HStack(spacing: size * 0.95) {
            EagleMarkShape()
                .fill(.white)
                .frame(width: size * 1.45, height: size * 1.26)
            if worded {
                Text(EagleLocalization.text(en: "EXCLUSIVE", es: "EXCLUSIVO"))
                    .font(.system(size: size, weight: .heavy))
                    .tracking(size * 0.06)
                    .foregroundStyle(.black)
            } else {
                Color.clear.frame(width: size * 0.4)
            }
        }
        .padding(.leading, size * 0.6)
        .padding(.trailing, size * 0.75)
        .frame(height: size * 2)
        .background { EagleTagWhiteSide(crack: size * 2.5).fill(.white) }
        .background(.black)
        .clipShape(shape)
        // Its white half on a light background, and its black one on a dark one.
        .overlay { shape.strokeBorder(Color(white: 0.5).opacity(0.55), lineWidth: 0.75) }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Only in Eagle", es: "Exclusivo de Eagle"))
    }
}

/// The row under a name: the tag, if it is one of Eagle's own, and whatever else it says. Where there is no
/// room for all of it, the tag loses its word. The tag has its own two colours, so it stays out of
/// `eagleBackdropText`, which would leave both of them the same.
struct EagleExclusiveRow<Note: View>: View {
    let exclusive: Bool
    @ViewBuilder let note: Note

    var body: some View {
        if exclusive {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    EagleExclusiveTag()
                    note.fixedSize().eagleBackdropText()
                }
                HStack(spacing: 7) {
                    EagleExclusiveTag(worded: false)
                    note.eagleBackdropText()
                }
            }
        } else {
            note.eagleBackdropText()
        }
    }
}

/// All that is on the right of the crack.
private struct EagleTagWhiteSide: Shape {
    /// Where the crack is, in points.
    let crack: CGFloat
    private static let line: [CGPoint] = [
        CGPoint(x: 0.3, y: 0), CGPoint(x: 0.02, y: 0.27), CGPoint(x: 0.2, y: 0.42),
        CGPoint(x: -0.12, y: 0.72), CGPoint(x: 0.04, y: 0.8), CGPoint(x: -0.1, y: 1)
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(Self.line.map {
            CGPoint(x: rect.minX + crack + $0.x * rect.height, y: rect.minY + $0.y * rect.height)
        } + [CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)])
        path.closeSubpath()
        return path
    }
}

/// The cracks around the iPhone of Eagle's own wallpapers and codes, or its cards, for its background. It is as
/// tall as the backdrop's fade: they are black where that is white and white where it is black, like the icon's
/// two versions.
struct EagleShowCracks: View {
    enum Artwork { case phone, card }

    let around: Artwork
    @AppStorage(EagleBackdrop.storageKey) private var enabled = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.eagleBackdropShift) private var shift

    var body: some View {
        GeometryReader { proxy in
            let isCard = around == .card, frame = proxy.frame(in: .global)
            let reach = proxy.size.width * (isCard ? 0.14 : 0.36)
            Rectangle()
                .fill(ink(from: frame.minY - reach, to: frame.maxY + reach))
                .padding(-reach)
                .mask {
                    EagleCrackBurst(
                        corner: proxy.size.width * (isCard ? EagleCardStage.corner : 0.15), reach: reach,
                        places: isCard ? EagleCrackBurst.wide : EagleCrackBurst.tall, thickness: isCard ? 1.25 : 1
                    )
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ink(from top: CGFloat, to bottom: CGFloat) -> LinearGradient {
        let dark = colorScheme == .dark, screen = max(UIScreen.main.bounds.height, 1)
        return LinearGradient(
            stops: (0...16).map { step in
                let part = CGFloat(step) / 16
                // The same measure as `eagleBackdropText`.
                let y = (top + (bottom - top) * part - shift) / screen
                let flipped = enabled ? EagleBackdropFade.turn(at: y) : 0
                return .init(color: Color(white: dark ? 1 - flipped : flipped), location: part)
            },
            startPoint: .top, endPoint: .bottom
        )
    }
}
