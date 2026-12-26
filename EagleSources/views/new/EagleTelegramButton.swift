import SwiftUI

/// Eagle's Telegram button: white, with small black Telegram marks that a breeze carries across it, around
/// the word "Telegram", and soft waves leaving its edge now and then to invite a tap. The action is the
/// screen's own. Appearance only.
struct EagleTelegramButton: View {
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button(action: action) {
            ZStack {
                Self.shape.fill(.white)
                EagleTelegramBreeze(moving: !reduceMotion)
                    .clipShape(Self.shape)
                Text("Telegram")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.black)
            }
            // Narrower than Get started, centred under it.
            .frame(width: 236, height: 54)
            .contentShape(Self.shape)
        }
        .buttonStyle(EagleApplyButtonStyle(fill: nil))
        .background {
            if !reduceMotion && isEnabled {
                EagleTelegramWaves()
            }
        }
        .accessibilityLabel("Telegram")
    }
}

/// The Telegram logo in black, with Telegram's own white paper plane.
struct EagleTelegramMark: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(.black)
            EagleTelegramPlane()
                .fill(.white)
            EagleTelegramPlane()
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.02, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

/// Telegram's paper plane, on the logo's 240-unit grid.
private struct EagleTelegramPlane: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [
            (54, 119), (175, 72), (156, 169), (119, 141), (100, 159), (102, 133), (157, 82), (89, 125)
        ]
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + point.0 / 240 * rect.width, y: rect.minY + point.1 / 240 * rect.height)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// Telegram marks that a breeze carries from left to right. It blows harder and softer, lifts and drops them as
/// they go by, and parts around the word, so that they never cross it.
struct EagleTelegramBreeze: View {
    let moving: Bool

    private struct Mark {
        /// Where it starts along the way, and how high it flies: from -1, the top, to 1.
        let start: Double, height: Double
        let size: Double, phase: Double
    }

    /// Always the same: one over the word, one under it, and so on, evenly apart.
    private static let marks: [Mark] = {
        let heights = [-0.78, 0.5, -0.22, 0.86, -0.6, 0.2, -0.95, 0.68, -0.4, 0.94, -0.72, 0.34, -0.12, 0.76, -0.88, 0.56]
        let sizes = [15.0, 12, 11, 14, 10, 13, 12, 10.5, 14.5, 11.5, 12.5, 15, 10, 13.5, 11, 12]
        return heights.indices.map { index in
            Mark(start: Double(index) / Double(heights.count), height: heights[index],
                 size: sizes[index], phase: Double(index) * 2.4)
        }
    }()

    /// Half of the word, with some air around it.
    private static let word = CGSize(width: 70, height: 19)
    /// They come in and go out beyond the edges.
    private static let beyond = 14.0

    /// Where a mark is, for how far along the way it has gone.
    private static func height(_ mark: Mark, at x: Double, time: Double, in size: CGSize) -> Double {
        // The same wave goes through all of them, and each one sways a little on its own.
        let sway = 2.4 * sin(x / 30 - time * 1.3) + 1.2 * sin(time * 1.9 + mark.phase)
        let free = mark.height * (size.height / 2 - 8) + sway
        // By the word, those in the middle are pushed over it or under it.
        let away = (abs(x - size.width / 2) - word.width) / 26
        let near = 1 - min(max(away, 0), 1)
        let push = near * near * (3 - 2 * near)
        let side = mark.height < 0 ? -1.0 : 1.0
        let around = side * (word.height + 2.5 + abs(mark.height) * 3) + sway * 0.7
        return size.height / 2 + free + (around - free) * push
    }

    static func draw(_ canvas: GraphicsContext, _ symbol: GraphicsContext.ResolvedSymbol, size: CGSize, time: Double) {
        let way = size.width + 2 * beyond
        // A breeze is never even: it goes from very soft to a gust and back.
        let blown = 22 * (time + 1.05 * sin(time * 0.55) + 0.3 * sin(time * 1.27))
        for mark in marks {
            let gone = mark.start * way + blown + 3 * sin(time * 0.7 + mark.phase)
            let x = gone - (gone / way).rounded(.down) * way - beyond
            let y = height(mark, at: x, time: time, in: size)
            // It leans the way it is going.
            let climb = height(mark, at: x + 2, time: time, in: size) - height(mark, at: x - 2, time: time, in: size)
            let lean = atan2(climb, 4) * 0.7 + 0.24 + 0.16 * sin(time * 1.6 + mark.phase)
            var placed = canvas
            placed.translateBy(x: x, y: y)
            placed.rotate(by: .radians(lean))
            placed.scaleBy(x: mark.size / 22, y: mark.size / 22)
            placed.draw(symbol, at: .zero)
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !moving)) { context in
            let time = moving ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas { canvas, size in
                guard let symbol = canvas.resolveSymbol(id: 0) else { return }
                Self.draw(canvas, symbol, size: size, time: time)
            } symbols: {
                EagleTelegramMark(size: 22).tag(0)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Two soft outlines leaving the button's edge every couple of seconds, fading as they grow.
private struct EagleTelegramWaves: View {
    private static let period = 2.2
    private static let reach: CGFloat = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<2, id: \.self) { index in
                    let raw = (time / Self.period + Double(index) * 0.22).truncatingRemainder(dividingBy: 1)
                    // Each wave travels during the first part of the period, then rests.
                    let p = min(1, raw / 0.62)
                    let eased = 1 - pow(1 - p, 2.4)
                    RoundedRectangle(cornerRadius: 14 + Self.reach * eased, style: .continuous)
                        .stroke(.primary.opacity(0.24 * (1 - p)), lineWidth: 1.6 * (1 - p) + 0.4)
                        .padding(-Self.reach * eased)
                        .opacity(raw < 0.62 ? 1 : 0)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
