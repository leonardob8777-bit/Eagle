import Foundation

typealias AuraStudioTarget = EagleAuraStudioTarget
typealias AuraStudioMode = EagleAuraStudioMode

protocol RecordedStyle { var record: [String] { get } }
struct Color: RecordedStyle {
    let name: String
    init(name: String) { self.name = name }
    init(white: Double) { self.name = "white:" + String(white.bitPattern) }
    init(red: Double, green: Double, blue: Double) {
        self.name = "rgb:" + [red, green, blue].map { String($0.bitPattern) }.joined(separator: ",")
    }
    init(uiColor: UIColor) {
        self.init(red: uiColor.components[0], green: uiColor.components[1], blue: uiColor.components[2])
    }
    var record: [String] { ["solid", name] }
    static let pink = Color(name: "pink"), orange = Color(name: "orange")
    static let yellow = Color(name: "yellow"), green = Color(name: "green")
    static let cyan = Color(name: "cyan"), blue = Color(name: "blue")
    static let purple = Color(name: "purple"), red = Color(name: "red")
    static let black = Color(name: "black"), white = Color(name: "white")
    static let clear = Color(name: "clear")
}
struct UITraitCollection {
    @TaskLocal static var useDarkMode = false
    let isDark: Bool
    static var current: Self { Self(isDark: useDarkMode) }
}
// Named colors deliberately use different arbitrary channel values in each
// trait. The adapter must resolve their identities; a frozen RGB table fails.
struct UIColor {
    let components: [Double]
    let darkComponents: [Double]
    init(light: [Double], dark: [Double]) { components = light; darkComponents = dark }
    init(red: Double, green: Double, blue: Double, alpha: Double) {
        precondition(alpha == 1)
        components = [red, green, blue]; darkComponents = components
    }
    init(dynamicProvider: (UITraitCollection) -> UIColor) {
        self = dynamicProvider(.current)
    }
    func resolvedColor(with traits: UITraitCollection) -> Self {
        let resolved = traits.isDark ? darkComponents : components
        return Self(light: resolved, dark: resolved)
    }
    func getRed(_ red: inout CGFloat, green: inout CGFloat, blue: inout CGFloat, alpha: inout CGFloat) -> Bool {
        red = CGFloat(components[0]); green = CGFloat(components[1]); blue = CGFloat(components[2]); alpha = 1
        return true
    }
    static let systemRed = UIColor(light: [0.9, 0.1, 0.2], dark: [0.99, 0.2, 0.3])
    static let systemOrange = UIColor(light: [0.8, 0.3, 0.1], dark: [0.9, 0.4, 0.2])
    static let systemYellow = UIColor(light: [0.8, 0.7, 0.1], dark: [0.9, 0.8, 0.2])
    static let systemGreen = UIColor(light: [0.1, 0.7, 0.2], dark: [0.2, 0.8, 0.3])
    static let systemCyan = UIColor(light: [0.1, 0.6, 0.8], dark: [0.2, 0.7, 0.9])
    static let systemBlue = UIColor(light: [0.1, 0.2, 0.8], dark: [0.2, 0.3, 0.9])
    static let systemPurple = UIColor(light: [0.6, 0.1, 0.7], dark: [0.7, 0.2, 0.8])
}
enum UnitPoint: String { case leading, trailing, center }
struct Angle {
    let value: Double
    static func degrees(_ value: Double) -> Angle { Angle(value: value) }
}
struct LinearGradient: RecordedStyle {
    let colors: [Color]
    let startPoint: UnitPoint
    let endPoint: UnitPoint
    var record: [String] { ["linear", startPoint.rawValue, endPoint.rawValue] + colors.map(\.name) }
}
struct AngularGradient: RecordedStyle {
    let colors: [Color]
    let center: UnitPoint
    let angle: Angle
    var record: [String] { ["angular", center.rawValue, String(angle.value.bitPattern)] + colors.map(\.name) }
}
struct AnyShapeStyle: Equatable {
    let record: [String]
    init<S: RecordedStyle>(_ style: S) { record = style.record }
}

@MainActor final class Context {
    var selectedMode: AuraStudioMode
    var seed = 0
    var events: [String] = []
    init(_ mode: AuraStudioMode) { selectedMode = mode }
    func mode(_ target: AuraStudioTarget) -> AuraStudioMode {
        events.append("mode:\(target.rawValue)")
        return selectedMode
    }
    func color(_ target: AuraStudioTarget) -> Color {
        events.append("color:\(target.rawValue):\(seed)")
        return Color(name: "profile:\(target.rawValue):\(seed)")
    }
    func tint() -> Color {
        events.append("tint:\(seed)")
        return Color(name: "tint:\(seed)")
    }
}
@MainActor protocol Host { var context: Context { get } }
extension Host {
    func mode(for target: AuraStudioTarget) -> AuraStudioMode { context.mode(target) }
    func color(for target: AuraStudioTarget) -> Color { context.color(target) }
    var previewTintFillColor: Color { context.tint() }
}

@main struct VerifyPreviewStyles {
    @MainActor static func main() {
        let angles: [Double] = [-720, -360, -1, -0.0, 0, 0.01, 180, 359.99, 360, 720, .nan, .infinity, -.infinity]
        var scenarios = 0
        var calls = 0
        var events = 0
        for mode in AuraStudioMode.allCases {
            for selected in AuraStudioMode.allCases {
                for target in AuraStudioTarget.allCases {
                    for angle in angles {
                        let reference = Context(selected), owned = Context(selected)
                        let a = PublicHost(context: reference), b = OwnedHost(context: owned)
                        precondition(a.previewRingStyle(for: target) == b.previewRingStyle(for: target))
                        precondition(a.islandPreviewFillStyle(for: mode) == b.islandPreviewFillStyle(for: mode))
                        precondition(a.islandRingStyle(for: mode, angle: angle) == b.islandRingStyle(for: mode, angle: angle))
                        precondition(a.islandFillStyle(for: mode, angle: angle) == b.islandFillStyle(for: mode, angle: angle))
                        precondition(reference.events == owned.events)
                        var expected = ["mode:\(target.rawValue)"]
                        if ![.rainbow, .eagle, .solidRainbow, .eagleDock].contains(selected) { expected.append("color:\(target.rawValue):0") }
                        if mode == .glow { expected.append("color:1:0") }
                        if mode == .tint { expected.append("tint:0") }
                        if [.glow, .pulse, .tint].contains(mode) { expected.append("color:1:0") }
                        if mode == .glow { expected.append("color:1:0") }
                        if mode == .tint { expected.append("tint:0") }
                        precondition(owned.events == expected)
                        scenarios += 1; calls += 4; events += owned.events.count
                    }
                }
            }
        }
        let reference = Context(.glow), owned = Context(.glow)
        let a = PublicHost(context: reference)
        let styles = OwnedHost(context: owned).previewStyles
        precondition(owned.events.isEmpty)
        for i in 0..<132 {
            let mode = AuraStudioMode.allCases[i % AuraStudioMode.allCases.count]
            let target: AuraStudioTarget = i % 2 == 0 ? .dock : .island
            reference.selectedMode = mode; owned.selectedMode = mode
            reference.seed = i; owned.seed = i
            let angle = Double(i) * 2.75
            precondition(a.previewRingStyle(for: target) == styles.previewRingStyle(for: target))
            precondition(a.islandPreviewFillStyle(for: mode) == styles.islandPreviewFillStyle(for: mode))
            precondition(a.islandRingStyle(for: mode, angle: angle) == styles.islandRingStyle(for: mode, angle: angle))
            precondition(a.islandFillStyle(for: mode, angle: angle) == styles.islandFillStyle(for: mode, angle: angle))
            precondition(reference.events == owned.events)
            calls += 4
        }
        events += owned.events.count
        // Independent palette/direction/angle goldens, not just old/new equality.
        owned.selectedMode = .rainbow
        precondition(styles.previewRingStyle(for: .dock).record == ["linear", "leading", "trailing", "pink", "orange", "yellow", "green", "cyan", "blue", "purple", "pink"])
        precondition(styles.islandPreviewFillStyle(for: .rainbow).record == ["linear", "leading", "trailing", "pink", "orange", "cyan", "purple"])
        precondition(styles.islandFillStyle(for: .rainbow, angle: 90).record == ["angular", "center", String(90.0.bitPattern), "red", "orange", "yellow", "green", "cyan", "blue", "purple", "red"])
        precondition(styles.islandRingStyle(for: .photo, angle: 0).record == ["solid", "purple"])
        precondition(styles.islandPreviewFillStyle(for: .glow).record == ["solid", "profile:1:\(owned.seed)"])
        precondition(styles.islandPreviewFillStyle(for: .eagle).record == ["solid", "white"])
        precondition(styles.islandRingStyle(for: .eagle, angle: 90).record == ["solid", "white"])
        precondition(styles.dockFillStyle(for: .solidGlow).record == ["solid", "profile:2:\(owned.seed)"])
        precondition(styles.dockFillStyle(for: .glow).record == ["solid", "clear"])
        precondition(styles.dockFillStyle(for: .eagleDock).record == ["solid", "white"])
        let palette = [UIColor.systemRed, .systemOrange, .systemYellow, .systemGreen,
                       .systemCyan, .systemBlue, .systemPurple, .systemRed, .systemRed]
        var resolvedSamples = 0
        for dark in [false, true] {
            UITraitCollection.$useDarkMode.withValue(dark) {
                for segment in 0..<8 {
                    let a = palette[segment].resolvedColor(with: .current).components
                    let b = palette[segment + 1].resolvedColor(with: .current).components
                    for fraction in [0.0, 0.25, 0.5, 0.75] {
                        let components = zip(a, b).map { $0 + ($1 - $0) * fraction }
                        let expected = Color(red: components[0], green: components[1], blue: components[2])
                        let phase = (Double(segment) + fraction) / 8
                        precondition(styles.dockFillStyle(for: .solidRainbow, phase: phase).record == expected.record)
                        precondition(styles.dockPaletteColor(phase: phase).record == expected.record)
                        resolvedSamples += 1
                    }
                }
            }
        }
        print("PASS: \(resolvedSamples) named Dock palette resolutions/interpolated samples across light and dark traits")
        print("PASS: \(scenarios) style scenarios, \(calls) style calls, \(events) exact lazy reads, 132 reused-controller sequences and seven independent palette/geometry goldens; recording styles, not pixel rendering")
    }
}
