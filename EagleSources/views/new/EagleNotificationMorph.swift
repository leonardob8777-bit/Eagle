import SwiftUI

/// The outline of a notification: a crack like those of Eagle's icon that runs from the middle to both sides and
/// then opens, still torn, until its two edges are those of a card. It comes from nowhere else: no island, and
/// nothing where the island would be.
struct EagleNoticeRift: Shape {
    static let corner: CGFloat = 26

    /// How much of the crack has run, and how much of it has opened, from 0 to 1. Opening may go a little over.
    var run: CGFloat
    var open: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(run, open) }
        set { run = newValue.first; open = newValue.second }
    }

    /// The crack: across, from -1 to 1, and down, in points.
    private static let line: [CGPoint] = [
        CGPoint(x: -1, y: 1), CGPoint(x: -0.86, y: -3), CGPoint(x: -0.74, y: 4), CGPoint(x: -0.6, y: 1),
        CGPoint(x: -0.47, y: -7), CGPoint(x: -0.3, y: 3), CGPoint(x: -0.21, y: -1), CGPoint(x: -0.05, y: 7),
        CGPoint(x: 0.1, y: -4), CGPoint(x: 0.27, y: 2), CGPoint(x: 0.36, y: 6), CGPoint(x: 0.55, y: -5),
        CGPoint(x: 0.68, y: 0), CGPoint(x: 0.84, y: 4), CGPoint(x: 1, y: -1)
    ]

    private static func crack(at x: CGFloat) -> CGFloat {
        guard let next = line.firstIndex(where: { $0.x >= x }), next > 0 else { return line[0].y }
        let from = line[next - 1], to = line[next]
        return from.y + (to.y - from.y) * (x - from.x) / (to.x - from.x)
    }

    func path(in rect: CGRect) -> Path {
        let run = min(max(run, 0), 1), open = max(open, 0)
        let wide = rect.width / 2, tall = rect.height / 2, reach = wide * run
        guard reach > 0.5, tall > 0 else { return Path() }
        let corner = min(Self.corner, wide, tall)

        // The corners are drawn with enough points to be round, and the crack with its own.
        var places = Self.line.map { $0.x * wide }
        for step in 0...14 {
            let x = wide - corner * (1 - cos(CGFloat(step) / 14 * .pi / 2))
            places += [x, -x]
        }
        places = places.filter { abs($0) < reach } + [-reach, reach]
        places.sort()

        var upper: [CGPoint] = [], lower: [CGPoint] = []
        for x in places {
            // It opens from the middle, and its two ends last.
            let away = x / wide
            let opened = open >= 1 ? open : min(max(open * 1.9 - away * away * 0.9, 0), 1)
            let torn = max(1 - opened, 0)
            let edge = wide - abs(x)
            let card = edge < corner
                ? tall - corner + (corner * corner - (corner - edge) * (corner - edge)).squareRoot()
                : tall
            let line = 1.7 * (1 - (x / reach) * (x / reach))
            let middle = rect.midY + Self.crack(at: x / wide) * torn, half = card * opened + line * torn
            upper.append(CGPoint(x: rect.midX + x, y: middle - half))
            lower.append(CGPoint(x: rect.midX + x, y: middle + half))
        }
        var path = Path()
        path.addLines(upper + lower.reversed())
        path.closeSubpath()
        return path
    }
}

/// Eagle's mark, which opens its wings: 0 folded, 1 open.
struct EagleNoticeWings: View {
    var spread: CGFloat
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            wing(left: true)
            wing(left: false)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func wing(left: Bool) -> some View {
        Image("EagleBrandMark")
            .resizable()
            .renderingMode(.template)
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            // A hair over the middle, so that no line shows between the two.
            .mask(alignment: left ? .leading : .trailing) { Rectangle().frame(width: size / 2 + 0.3) }
            .rotation3DEffect(.degrees((left ? 74 : -74) * (1 - spread)), axis: (0, 1, 0), perspective: 0.6)
    }
}
