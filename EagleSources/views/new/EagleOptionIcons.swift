import SwiftUI

enum EagleOptionIcon: CaseIterable {
    case islandGallery, dockGallery, hideSurfaces, wallpapers, passcode, cards, dock, nameColor
    case laboratory, compatibility, untested, unsupported, system
    case lock, unlocked, shield, language, settings
    case identity, transfer, done, aura, one, two, three
    case access, customize

    fileprivate var isForTabBar: Bool { self == .access || self == .customize }
}

/// Eagle's own icons: solid objects, most of them split by a cut of the Eagle mark, in one of its two directions
/// (`Cut`). Those of the tab bar have no tile.
struct EagleOptionIconView: View {
    let icon: EagleOptionIcon
    var side: CGFloat = 38

    var body: some View {
        let size = icon.isForTabBar ? CGSize(width: 27, height: 24) : CGSize(width: side, height: side)
        EagleOptionIconShape(icon: icon, scale: icon.isForTabBar ? 1 : side / 38)
            .frame(width: size.width, height: size.height)
            .background {
                if !icon.isForTabBar {
                    RoundedRectangle(cornerRadius: side * 11 / 38, style: .continuous).fill(.primary.opacity(0.07))
                }
            }
            .accessibilityHidden(true)
    }
}

/// The same drawing without its tile, in the colour of the text around it.
struct EagleOptionGlyph: View {
    private let icon: EagleOptionIcon
    private let points: CGFloat
    private let growsWithText: Bool
    @ScaledMetric private var textScale: CGFloat

    /// Beside a text, `style` makes it grow with the size the person reads at.
    init(icon: EagleOptionIcon, side: CGFloat, relativeTo style: Font.TextStyle? = nil) {
        self.icon = icon
        points = side
        growsWithText = style != nil
        _textScale = ScaledMetric(wrappedValue: 1, relativeTo: style ?? .body)
    }

    var body: some View {
        let side = growsWithText ? points * textScale : points
        // On its tile a drawing fills the 28 points in the middle.
        return EagleOptionIconShape(icon: icon, scale: side / 28)
            .offset(x: -5 * side / 28, y: -5 * side / 28)
            .frame(width: side, height: side, alignment: .topLeading)
            .accessibilityHidden(true)
    }
}

private struct EagleOptionIconShape: View {
    let icon: EagleOptionIcon
    let scale: CGFloat

    var body: some View {
        let plates = Plates.all[icon] ?? Plates(), size = CGAffineTransform(scaleX: scale, y: scale)
        ZStack {
            Path(plates.faded).applying(size).fill(.foreground).opacity(0.34)
            Path(plates.solid).applying(size).fill(.foreground)
        }
    }
}

/// A tab's name and icon. The system bar paints its icons itself, so it takes a picture of the drawing.
struct EagleTabLabel: View {
    let title: String
    let icon: EagleOptionIcon

    var body: some View {
        Label { Text(title) } icon: { Image(uiImage: icon.tabImage) }
    }
}

private extension EagleOptionIcon {
    @MainActor var tabImage: UIImage { self == .access ? Self.accessImage : Self.customizeImage }

    @MainActor private static let accessImage = picture(.access)
    @MainActor private static let customizeImage = picture(.customize)

    @MainActor private static func picture(_ icon: EagleOptionIcon) -> UIImage {
        let renderer = ImageRenderer(content: EagleOptionIconView(icon: icon))
        renderer.scale = 3
        return (renderer.uiImage ?? UIImage()).withRenderingMode(.alwaysTemplate)
    }
}

/// The two directions of the Eagle mark: the gap over the right wing, and the edge between wing and body.
private enum Cut {
    static let feather: CGFloat = 37.3 / 69
    static let body: CGFloat = 69 / 37.3
    /// Five pixels, also the space between loose pieces.
    static let gap: CGFloat = 5 / 3
}

private extension EagleOptionIcon {
    /// Coordinates in points on the 38 x 38 tile (27 x 24 for the tab bar), in thirds so edges land on pixels.
    var plates: Plates {
        var p = Plates()
        switch self {
        case .islandGallery:
            p.addArtwork(y: 17, height: 15.333)
            p.add(.box(5, 5.667, 16.667, 9.667, 4.833))
            p.add(.disc(28.167, 10.5, 9.667))
        case .dockGallery:
            p.addArtwork(y: 5.667, height: 14)
            p.add(.box(5, 21.333, 28, 11, 4.667))
            for x in [8.333, 14, 19.667, 25.333] as [CGFloat] { p.remove(.box(x, 24.667, 4.333, 4.333, 1.333)) }
        case .hideSurfaces:
            p.add(.box(5, 6.333, 15, 10, 5))
            p.add(.box(5, 19.667, 28, 12, 4.667))
            p.cut(21.667, 11.333, Cut.body, fading: true)
            p.addFaded(.disc(28, 11.333, 10))
        case .wallpapers:
            p.add(.box(9.667, 5.333, 18.667, 27.333, 5))
            p.remove(.disc(15.667, 12, 6))
            p.cut(19, 19.667)
            p.cut(19, 26)
        case .passcode:
            p.add(.disc(19, 19, 27))
            p.remove(.line([(12.333, 12.333), (24, 12.333), (12, 12.333 + 12 * Cut.body)], 3.333))
        case .cards:
            p.add(.box(4.667, 9.667, 28.667, 18.667, 4))
            p.remove(.box(8.667, 13.667, 6.333, 5, 1.333))
            p.cut(24, 22)
        case .dock:
            p.add(.box(4, 12.333, 30, 13.333, 5))
            for x in [7.333, 13.667] as [CGFloat] { p.remove(.box(x, 16.667, 4.667, 4.667, 1.333)) }
            p.cut(21.667, 19, Cut.body)
            p.remove(.line([(24.667, 19), (31, 19)], 2))
            p.remove(.line([(27.833, 15.833), (27.833, 22.167)], 2))
        case .nameColor:
            p.add(.polygon([(16.667, 5.333), (21.333, 5.333), (30.667, 22.6), (24.667, 22.6), (22.333, 18.3), (15.667, 18.3), (13.333, 22.6), (7.333, 22.6)], [1, 1, 0.667, 0.667, 0, 0, 0.667, 0.667]))
            p.cut(19, 13.667)
            p.add(.box(6, 25.667, 26, 6.667, 3.333))
        case .laboratory:
            p.add(.polygon([(15, 6), (23, 6), (23, 13), (32.8, 31.128), (5.2, 31.128), (15, 13)], [0, 0, 2, 4, 4, 2]))
            p.add(.box(13, 5, 12, 3.333, 1.333))
            p.cut(19, 19.667)
        case .compatibility:
            p.add(.box(10.333, 5.333, 17.333, 27.333, 5))
            p.remove(.box(16, 8, 6, 2.333, 1.167))
            p.remove(.line([(17 - 6 * 0.4756, 25 - 6 * 0.8797), (17, 25), (37, 25 - 20 * Cut.feather)], 3.333))
        case .system:
            p.add(EagleMarkShape().path(in: CGRect(x: 4.333, y: 6.667, width: 29.333, height: 25.333)))
        case .access:
            p.add(.arch(x: 8.5, y: 6.667, width: 10, foot: 11.5, line: 3.333))
            p.remove(.line([(13.5, 13.2), (24, 13.2 - 10.5 * Cut.feather)], 4))
            p.add(.box(4, 11, 19, 13, 4))
        case .customize:
            // Drawn upright around its axis and leaned to the angle of the mark.
            var brush = Plates()
            brush.add(.polygon([(-2.667, 0), (2.667, 0), (4, 13), (-4, 13)], [2.333, 2.333, 0.667, 0.667]))
            brush.add(.brushTip(y: 13 + Cut.gap, halfWidth: 4.667, length: 11.667))
            p.add(Path(brush.solid).applying(CGAffineTransform(translationX: 13.5, y: 12).rotated(by: atan(Cut.feather)).translatedBy(x: 0, y: -13.167)))
        case .lock:
            p.add(.arch(x: 13.5, y: 12.167, width: 11, foot: 19, line: 3.667))
            p.add(.box(8, 17.667, 22, 15, 4.667))
            p.cut(19, 25.167)
        case .unlocked:
            p.add(.arch(x: 13.5, y: 10.167, width: 11, foot: 19, line: 3.667))
            p.remove(.line([(19, 18.4), (31, 18.4 - 12 * Cut.feather)], 6))
            p.add(.box(8, 17.667, 22, 15, 4.667))
            p.addCheck(x: 17.333, y: 28.333, leg: 5.5, width: 2.667)
        case .shield:
            p.add(.shield(CGRect(x: 7.333, y: 5, width: 23.333, height: 28)))
            p.addCheck(x: 17, y: 24.333, leg: 6.5, width: 3)
        case .settings:
            p.add(.gear(center: CGPoint(x: 19, y: 19), teeth: 8, inner: 10.6, outer: 14))
            p.remove(.disc(19, 19, 9))
            p.cut(19, 19)
        case .language:
            p.add(.disc(19, 19, 28))
            p.remove(.line([(-21, 19 + 40 * Cut.feather), (59, 19 - 40 * Cut.feather)], 2))
            p.remove(.meridians(center: CGPoint(x: 19, y: 19), bulge: 7, radius: 14, line: 2))
        case .identity:
            p.add(.box(5.667, 5.667, 26.667, 26.667, 7.667))
            p.remove(EagleMarkShape().path(in: CGRect(x: 9.333, y: 10.667, width: 19.333, height: 17)))
        case .transfer:
            p.add(.box(5.667, 5.667, 26.667, 26.667, 7.667))
            p.remove(.line([(0, 19), (23, 19)], 3.333))
            p.remove(.line([(16.333, 10.667), (24.667, 19), (16.333, 27.333)], 3.333))
        case .done:
            p.add(.disc(19, 19, 27))
            p.addCheck(x: 17, y: 25, leg: 7, width: 3.333)
        case .aura:
            p.addFaded(.box(4, 9.667, 30, 18.667, 9.333))
            p.add(.box(8.333, 15, 12.333, 8, 4))
            p.add(.disc(26, 19, 8))
        case .one:
            p.add(.disc(19, 19, 27))
            p.remove(.line([(13.5, 15.7), (13.5 + 6.5, 15.7 - 6.5 * Cut.feather), (20, 40)], 3.333))
        case .two:
            p.add(.disc(19, 19, 27))
            p.remove(.line([(12.667, 12.333), (23.667, 12.333), (23.667, 18.293), (14.333, 18.293 + 9.333 * Cut.feather), (14.333, 26), (40, 26)], 3.333))
        case .three:
            p.add(.disc(19, 19, 27))
            p.remove(.polygon([(12.667, 10.667), (25.333, 10.667), (25.333, 14.2), (19.66, 17.267), (25.333, 17.267), (25.333, 27.333), (-2, 27.333), (-2, 24), (22, 24), (22, 20.6), (14.667, 20.6), (14.667, 16.177), (18.694, 14), (12.667, 14)], Array(repeating: 0, count: 14)))
        case .untested:
            p.add(.box(10.333, 5.333, 17.333, 27.333, 5))
            p.remove(.line([(19, 0), (19, 21)], 3.333))
            p.remove(.disc(19, 25.667, 4))
        case .unsupported:
            p.add(.box(10.333, 5.333, 17.333, 27.333, 5))
            p.remove(.box(16, 8, 6, 2.333, 1.167))
            p.remove(.line([(15, 17), (23, 25)], 3.333))
            p.remove(.line([(23, 17), (15, 25)], 3.333))
        }
        return p
    }
}

private struct Plates {
    /// Drawn once: the cuts are worked out from the shapes and never change.
    static let all = Dictionary(uniqueKeysWithValues: EagleOptionIcon.allCases.map { ($0, $0.plates) })

    private(set) var solid: CGPath = CGMutablePath()
    private(set) var faded: CGPath = CGMutablePath()

    mutating func add(_ piece: Path) { solid = solid.union(piece.cgPath) }
    mutating func addFaded(_ piece: Path) { faded = faded.union(piece.cgPath) }
    mutating func remove(_ piece: Path) { solid = solid.subtracting(piece.cgPath) }

    /// Cuts everything along the line that rises to the right through a point.
    /// With `fading`, what stays past the cut is there but switched off.
    mutating func cut(_ x: CGFloat, _ y: CGFloat, _ slope: CGFloat = Cut.feather, fading: Bool = false) {
        let a = (x - 40, y + 40 * slope), b = (x + 40, y - 40 * slope)
        remove(.line([a, b], Cut.gap))
        guard fading else { return }
        let past = Path.polygon([a, b, (x + 200, b.1), (x + 200, a.1)], [0, 0, 0, 0]).cgPath
        faded = solid.intersection(past)
        solid = solid.subtracting(past)
    }

    /// A check whose long side runs out of the piece, with the lean of the wing.
    mutating func addCheck(x: CGFloat, y: CGFloat, leg: CGFloat, width: CGFloat) {
        let end = (x + 30, y - 30 * Cut.feather)
        remove(.line([(x - leg * 0.4756, y - leg * 0.8797), (x, y), end], width))
    }

    /// The artwork of both galleries: a landscape plate with its sun and one feather for the ground.
    mutating func addArtwork(y: CGFloat, height: CGFloat) {
        add(.box(5, y, 28, height, 4.667))
        remove(.disc(11.667, y + 5.333, 4.667))
        cut(24, y + height * 0.62)
    }
}

private extension Path {
    static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
        // A pill has round ends, to match the circle beside it.
        let half = min(width, height) / 2, isPill = radius > half - 0.01
        return Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: min(radius, half), style: isPill ? .circular : .continuous)
    }
    static func disc(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter))
    }
    static func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        return path.outlined(width)
    }
    static func arch(x: CGFloat, y: CGFloat, width: CGFloat, foot: CGFloat, line: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: x, y: foot))
        path.addArc(center: CGPoint(x: x + width / 2, y: y), radius: width / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: x + width, y: foot))
        return path.outlined(line)
    }
    static func brushTip(y: CGFloat, halfWidth w: CGFloat, length: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -w, y: y))
        path.addLine(to: CGPoint(x: w, y: y))
        path.addCurve(to: CGPoint(x: 0, y: y + length), control1: CGPoint(x: w * 1.2, y: y + length * 0.5), control2: CGPoint(x: w * 0.4, y: y + length * 0.7))
        path.addCurve(to: CGPoint(x: -w, y: y), control1: CGPoint(x: -w * 0.4, y: y + length * 0.7), control2: CGPoint(x: -w * 1.2, y: y + length * 0.5))
        path.closeSubpath()
        return path
    }
    static func polygon(_ points: [(CGFloat, CGFloat)], _ radii: [CGFloat]) -> Path {
        let c = points.map { CGPoint(x: $0.0, y: $0.1) }, n = c.count
        var path = Path()
        path.move(to: CGPoint(x: (c[0].x + c[1].x) / 2, y: (c[0].y + c[1].y) / 2))
        for i in 1...n { path.addArc(tangent1End: c[i % n], tangent2End: c[(i + 1) % n], radius: radii[i % n]) }
        path.closeSubpath()
        return path
    }
    static func shield(_ r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.midX, y: r.minY))
        path.addCurve(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.17), control1: CGPoint(x: r.midX + r.width * 0.16, y: r.minY + r.height * 0.1), control2: CGPoint(x: r.midX + r.width * 0.32, y: r.minY + r.height * 0.16))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.48))
        path.addCurve(to: CGPoint(x: r.midX, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.minY + r.height * 0.76), control2: CGPoint(x: r.midX + r.width * 0.24, y: r.minY + r.height * 0.93))
        path.addCurve(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.48), control1: CGPoint(x: r.midX - r.width * 0.24, y: r.minY + r.height * 0.93), control2: CGPoint(x: r.minX, y: r.minY + r.height * 0.76))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.17))
        path.addCurve(to: CGPoint(x: r.midX, y: r.minY), control1: CGPoint(x: r.midX - r.width * 0.32, y: r.minY + r.height * 0.16), control2: CGPoint(x: r.midX - r.width * 0.16, y: r.minY + r.height * 0.1))
        path.closeSubpath()
        return path
    }
    static func gear(center: CGPoint, teeth: Int, inner: CGFloat, outer: CGFloat) -> Path {
        var points: [(CGFloat, CGFloat)] = []
        for tooth in 0..<teeth {
            let middle = CGFloat(tooth) / CGFloat(teeth) * 2 * .pi - .pi / 2
            for (radius, angle) in [(inner, -0.27), (outer, -0.17), (outer, 0.17), (inner, 0.27)] as [(CGFloat, CGFloat)] {
                points.append((center.x + radius * cos(middle + angle), center.y + radius * sin(middle + angle)))
            }
        }
        return polygon(points, points.map { _ in 1 })
    }
    /// Two meridians of the globe that meet at its poles, on an axis leaned like the eagle's cuts.
    static func meridians(center: CGPoint, bulge: CGFloat, radius: CGFloat, line: CGFloat) -> Path {
        let r = (radius * radius + bulge * bulge) / (2 * bulge), reach = asin(radius / r) * 1.05
        var east = Path(), west = Path()
        east.addArc(center: CGPoint(x: bulge - r, y: 0), radius: r, startAngle: .radians(-reach), endAngle: .radians(reach), clockwise: false)
        west.addArc(center: CGPoint(x: r - bulge, y: 0), radius: r, startAngle: .radians(.pi - reach), endAngle: .radians(.pi + reach), clockwise: false)
        return Path(east.outlined(line).cgPath.union(west.outlined(line).cgPath))
            .applying(CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -atan(Cut.feather)))
    }
    private func outlined(_ width: CGFloat) -> Path {
        Path(cgPath.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
    }
}
