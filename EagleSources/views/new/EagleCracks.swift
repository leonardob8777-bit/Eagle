import SwiftUI

/// The cracks Eagle uses across the app, traced from its first broken icon: each one starts at the origin and ends at (0, 1).
enum EagleCrack {
    static let branched = points([
        -0.11, -0.08, -0.2, 0.11, -0.19, 0.17, -0.34, 0.29, -0.46, 0.29, -0.61, 0.49, -0.44, 0.34, -0.33, 0.36,
        -0.16, 0.29, -0.15, 0.31, -0.23, 0.49, -0.12, 0.66, -0.14, 0.79, 0, 1, -0.09, 0.77, -0.06, 0.65,
        -0.11, 0.5, 0.01, 0.35, 0.02, 0.18, 0.11, 0.08
    ])
    static let forked = points([
        -0.1, -0.04, -0.07, 0.12, -0.11, 0.25, -0.04, 0.42, -0.09, 0.49, -0.25, 0.6, -0.03, 0.55, -0.06, 0.63,
        0.01, 0.76, 0, 1, 0.06, 0.76, 0.01, 0.63, 0.09, 0.5, 0.02, 0.26, 0.09, 0.16, 0.1, 0.04
    ])
    static let short = points([
        -0.13, 0.04, 0.05, 0.28, -0.09, 0.5, 0.02, 0.71, 0, 1, 0.12, 0.69, 0.06, 0.51, 0.25, 0.29, 0.13, -0.04
    ])
    static let thin = points([
        -0.09, 0.03, -0.01, 0.23, -0.13, 0.46, -0.02, 0.65, 0, 1, 0.06, 0.64, -0.01, 0.46, 0.13, 0.25, 0.09, -0.03
    ])

    private static func points(_ values: [CGFloat]) -> [CGPoint] {
        stride(from: 0, to: values.count, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
    }
}

/// Cracks that break out of an artwork's edge, a few and each of its own length. They start behind it, so they
/// go in its background.
struct EagleCrackBurst: Shape {
    struct Place {
        fileprivate let crack: [CGPoint]
        /// Where it leaves the edge, clockwise from the middle of the top, from 0 to 1.
        fileprivate let at: CGFloat
        fileprivate let length: CGFloat
        fileprivate let lean: CGFloat
        fileprivate let mirrored: Bool
    }

    /// The artwork's corner radius. A capsule's is as large as it gets.
    var corner: CGFloat = .infinity
    /// How far the longest one goes, in points.
    let reach: CGFloat
    var places = wide
    /// How much wider they are than on the icon, where they are ten times this size.
    var thickness: CGFloat = 1.5

    /// Around an artwork that is wider than it is tall, with its name right under it: down there they are short.
    static let wide = [
        Place(crack: EagleCrack.forked, at: 0.15, length: 1, lean: 0.35, mirrored: true),
        Place(crack: EagleCrack.short, at: 0.36, length: 0.55, lean: 0.3, mirrored: false),
        Place(crack: EagleCrack.thin, at: 0.55, length: 0.42, lean: -0.35, mirrored: true),
        Place(crack: EagleCrack.branched, at: 0.68, length: 0.75, lean: 0.3, mirrored: false),
        Place(crack: EagleCrack.short, at: 0.875, length: 0.85, lean: -0.3, mirrored: true)
    ]

    /// Around an iPhone, from its corners: over and under those next to it there is room for
    /// long ones. Those over and under this one are short: that is where the bar and the name are.
    static let tall = [
        Place(crack: EagleCrack.forked, at: 0.907, length: 1, lean: 0.2, mirrored: false),
        Place(crack: EagleCrack.thin, at: 0.932, length: 0.46, lean: -0.5, mirrored: true),
        Place(crack: EagleCrack.short, at: 0.872, length: 0.4, lean: -0.15, mirrored: false),
        Place(crack: EagleCrack.thin, at: 0.09, length: 0.62, lean: -0.15, mirrored: false),
        Place(crack: EagleCrack.forked, at: 0.407, length: 1, lean: 0.2, mirrored: false),
        Place(crack: EagleCrack.thin, at: 0.43, length: 0.36, lean: -0.6, mirrored: true),
        Place(crack: EagleCrack.short, at: 0.372, length: 0.4, lean: -0.15, mirrored: true),
        Place(crack: EagleCrack.thin, at: 0.592, length: 0.62, lean: 0, mirrored: false)
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for place in places {
            let (start, faces) = edge(place.at, of: rect)
            let turned = faces + place.lean, length = place.length * reach
            let out = CGPoint(x: cos(turned), y: sin(turned)), side = CGPoint(x: -out.y, y: out.x)
            path.addLines(place.crack.map { point in
                let x = (place.mirrored ? -point.x : point.x) * length * thickness, y = (point.y * 1.12 - 0.12) * length
                return CGPoint(x: start.x + out.x * y + side.x * x, y: start.y + out.y * y + side.y * x)
            })
            path.closeSubpath()
        }
        return path
    }

    /// A point of the edge, and where the edge faces there.
    private func edge(_ part: CGFloat, of rect: CGRect) -> (CGPoint, CGFloat) {
        let radius = min(corner, rect.width / 2, rect.height / 2), arc = radius * .pi / 2
        let across = rect.width - 2 * radius, down = rect.height - 2 * radius
        let left = rect.minX + radius, right = rect.maxX - radius, top = rect.minY + radius, bottom = rect.maxY - radius
        let runs: [(length: CGFloat, from: CGPoint, faces: CGFloat, turns: Bool)] = [
            (across / 2, CGPoint(x: rect.midX, y: rect.minY), -.pi / 2, false),
            (arc, CGPoint(x: right, y: top), -.pi / 2, true),
            (down, CGPoint(x: rect.maxX, y: top), 0, false),
            (arc, CGPoint(x: right, y: bottom), 0, true),
            (across, CGPoint(x: right, y: rect.maxY), .pi / 2, false),
            (arc, CGPoint(x: left, y: bottom), .pi / 2, true),
            (down, CGPoint(x: rect.minX, y: bottom), .pi, false),
            (arc, CGPoint(x: left, y: top), .pi, true),
            (across / 2, CGPoint(x: left, y: rect.minY), -.pi / 2, false)
        ]
        var along = part * (2 * (across + down) + 4 * arc)
        for run in runs {
            if along > run.length {
                along -= run.length
            } else if run.turns {
                let faces = run.faces + along / radius
                return (CGPoint(x: run.from.x + cos(faces) * radius, y: run.from.y + sin(faces) * radius), faces)
            } else {
                return (CGPoint(x: run.from.x - sin(run.faces) * along, y: run.from.y + cos(run.faces) * along), run.faces)
            }
        }
        return (CGPoint(x: rect.midX, y: rect.minY), -.pi / 2)
    }
}

/// The cracks of a notification, to draw over it: like those of the icon, they cut into it from its edge. One comes
/// down between the eagle and the words, without reaching the other side, and a shorter one goes up at the far end.
struct EagleNoticeCracks: Shape {
    /// From 0 to 1: each one comes in from its edge.
    var grown: CGFloat
    /// Whether the card ends in the symbol of a result.
    let result: Bool

    var animatableData: CGFloat {
        get { grown }
        set { grown = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard grown > 0.01 else { return Path() }
        var path = Path()
        strike(
            EagleCrack.short, from: CGPoint(x: rect.minX + 69, y: rect.minY),
            to: CGPoint(x: rect.minX + 62, y: rect.minY + 40), width: 32, in: &path
        )
        // Beside the symbol, or nearer to the corner when there is only text.
        let side = rect.maxX - (result ? 43 : 29)
        strike(
            EagleCrack.short, from: CGPoint(x: side, y: rect.maxY),
            to: CGPoint(x: side - 7, y: rect.maxY - 27), width: 30, in: &path
        )
        return path
    }

    /// As wide on a tall notification as on a low one.
    private func strike(_ crack: [CGPoint], from: CGPoint, to: CGPoint, width: CGFloat, in path: inout Path) {
        let length = hypot(to.x - from.x, to.y - from.y)
        let down = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
        path.addLines(crack.map { point in
            // It starts a little over the edge.
            let x = point.x * width * min(grown, 1), y = point.y * (length + 5) * grown - 5
            return CGPoint(x: from.x + down.x * y - down.y * x, y: from.y + down.y * y + down.x * x)
        })
        path.closeSubpath()
    }
}

/// The cracks around the artwork of a tile, for its background: outlined, to stand out over any light.
struct EagleCracks: View {
    var corner: CGFloat = .infinity

    var body: some View {
        let burst = EagleCrackBurst(corner: corner, reach: 20)
        ZStack {
            burst.stroke(
                Color(uiColor: .systemBackground),
                style: StrokeStyle(lineWidth: 2.4, lineJoin: .miter, miterLimit: 4)
            )
            burst.fill(Color.primary)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
