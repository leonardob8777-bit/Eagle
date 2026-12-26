import CoreGraphics
import SwiftUI
import UIKit

enum EagleWalletThemeCategory: String, CaseIterable, Identifiable {
    case minimal
    case light
    case color
    case nature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minimal: EagleLocalization.text(en: "Minimal", es: "Minimalista")
        case .light: EagleLocalization.text(en: "Light", es: "Luz")
        case .color: EagleLocalization.text(en: "Color", es: "Color")
        case .nature: EagleLocalization.text(en: "Nature", es: "Naturaleza")
        }
    }
}

struct EagleWalletTheme: Identifiable, Equatable {
    enum Motif { case orbit, rays, waves, horizon, prism }

    let id: String
    let name: String
    let spanishName: String
    let category: EagleWalletThemeCategory
    let motif: Motif
    let colors: [UInt32]
    /// A theme published in Eagle-Gallery (catalogs/card-v1.json). Its artwork
    /// is the verified 1200x757 PNG kept by EagleCardThemeStore.
    var remote: EagleRemoteCardTheme? = nil

    init(id: String, name: String, spanishName: String, category: EagleWalletThemeCategory,
         motif: Motif, colors: [UInt32]) {
        self.id = id
        self.name = name
        self.spanishName = spanishName
        self.category = category
        self.motif = motif
        self.colors = colors
    }

    init(remote: EagleRemoteCardTheme) {
        self.init(id: remote.id, name: remote.names["en"] ?? remote.id,
                  spanishName: remote.names["es"] ?? remote.names["en"] ?? remote.id,
                  category: .minimal, motif: .orbit, colors: [0x111111, 0x2A2A2A, 0x5A5A5A])
        self.remote = remote
    }

    var title: String {
        if let remote { return Self.localized(remote.names) ?? name }
        return EagleLocalization.text(en: name, es: spanishName)
    }

    /// Category used to group themes; remote ones bring their own names.
    var categoryKey: String { remote?.category ?? category.rawValue }
    var categoryTitle: String {
        if let remote { return Self.localized(remote.categoryNames) ?? remote.category }
        return category.title
    }

    private static func localized(_ names: [String: String]) -> String? {
        let language = EagleLocalization.language.rawValue
        if let value = names[language], !value.isEmpty { return value }
        return names["en"].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Built-in procedural designs. No longer offered (see `retiredIDs`), kept so
    /// saved favorites and active-theme records still resolve. Do not reorder.
    static let builtIn: [Self] = [
        .init(id: "midnight-orbit", name: "Midnight Orbit", spanishName: "Órbita nocturna", category: .minimal, motif: .orbit, colors: [0x070B1A, 0x151D37, 0x273C56]),
        .init(id: "silver-rays", name: "Silver Rays", spanishName: "Rayos de plata", category: .minimal, motif: .rays, colors: [0x292D35, 0x626A75, 0xA2A7AA]),
        .init(id: "polar-light", name: "Polar Light", spanishName: "Luz polar", category: .light, motif: .waves, colors: [0x0C2946, 0x157A92, 0x75D4BD]),
        .init(id: "golden-hour", name: "Golden Hour", spanishName: "Hora dorada", category: .light, motif: .horizon, colors: [0x603359, 0xC87061, 0xF0BB76]),
        .init(id: "rose-prism", name: "Rose Prism", spanishName: "Prisma rosa", category: .color, motif: .prism, colors: [0x511D6B, 0xB74287, 0xF3A1A8]),
        .init(id: "electric-blue", name: "Electric Blue", spanishName: "Azul eléctrico", category: .color, motif: .rays, colors: [0x081455, 0x2345B8, 0x51C8F5]),
        .init(id: "copper-glow", name: "Copper Glow", spanishName: "Brillo cobre", category: .color, motif: .orbit, colors: [0x241619, 0x794B3D, 0xD9A06A]),
        .init(id: "forest-ridge", name: "Forest Ridge", spanishName: "Sierra verde", category: .nature, motif: .horizon, colors: [0x0D302A, 0x34705A, 0x95B986]),
        .init(id: "ocean-current", name: "Ocean Current", spanishName: "Corriente marina", category: .nature, motif: .waves, colors: [0x092C4A, 0x137A9D, 0x8CD9DA]),
        .init(id: "dusk-valley", name: "Dusk Valley", spanishName: "Valle al anochecer", category: .nature, motif: .horizon, colors: [0x2A214E, 0x766A91, 0xE7A98F])
    ]

    /// Built-in designs plus the themes downloaded from Eagle-Gallery. New themes
    /// are published there, not in the app.
    static var catalog: [Self] { builtIn + visible }

    /// The built-in procedural designs are no longer offered.
    static let retiredIDs: Set<String> = [
        "midnight-orbit", "silver-rays", "polar-light", "golden-hour", "rose-prism",
        "electric-blue", "copper-glow", "forest-ridge", "ocean-current", "dusk-valley"
    ]

    /// Themes shown in Card: Eagle-Gallery's, in its order.
    static var visible: [Self] { EagleCardThemeStore.shared.themes.map(Self.init(remote:)) }

    static func contains(_ id: String) -> Bool { catalog.contains { $0.id == id } }
}

/// The bytes supplied to CardView's existing backup and apply flow.
@MainActor
enum EagleWalletThemeArtwork {
    /// Remote themes hand over their verified PNG exactly; nil if it is missing
    /// or no longer matches the catalog, so nothing unverified is written.
    static func applicationData(for theme: EagleWalletTheme) -> Data? {
        if theme.remote != nil { return EagleCardThemeStore.shared.imageData(for: theme.id) }
        return render(theme, width: 1200).pngData()
    }

    private static func render(_ theme: EagleWalletTheme, width: Int) -> UIImage {
        let size = CGSize(width: width, height: Int((Double(width) / 1.586).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            let bounds = CGRect(origin: .zero, size: size)
            let palette = theme.colors.map { color($0) }
            context.setFillColor(palette[0].cgColor)
            context.fill(bounds)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: palette.map(\.cgColor) as CFArray,
                                         locations: [0, 0.55, 1]) {
                context.drawLinearGradient(gradient,
                                           start: CGPoint(x: 0, y: 0),
                                           end: CGPoint(x: size.width, y: size.height),
                                           options: [])
            }
            drawMotif(theme.motif, in: context, size: size)
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.12).cgColor)
            context.setLineWidth(max(1, size.width / 600))
            context.stroke(bounds.insetBy(dx: size.width * 0.025, dy: size.height * 0.04))
        }
    }

    private static func color(_ rgb: UInt32) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 0xff) / 255,
                green: CGFloat((rgb >> 8) & 0xff) / 255,
                blue: CGFloat(rgb & 0xff) / 255,
                alpha: 1)
    }

    private static func drawMotif(_ motif: EagleWalletTheme.Motif, in context: CGContext, size: CGSize) {
        let w = size.width
        let h = size.height
        context.saveGState()
        switch motif {
        case .orbit:
            for index in 0..<5 {
                let radius = w * (0.13 + CGFloat(index) * 0.09)
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.20 - CGFloat(index) * 0.025).cgColor)
                context.setLineWidth(max(1, w * 0.002))
                context.strokeEllipse(in: CGRect(x: w * 0.76 - radius, y: h * 0.50 - radius,
                                                 width: radius * 2, height: radius * 2))
            }
            context.setFillColor(UIColor.white.withAlphaComponent(0.22).cgColor)
            context.fillEllipse(in: CGRect(x: w * 0.71, y: h * 0.28, width: w * 0.08, height: w * 0.08))
        case .rays:
            for index in 0..<7 {
                let x = w * (0.28 + CGFloat(index) * 0.11)
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x - w * 0.32, y: h))
            }
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.13).cgColor)
            context.setLineWidth(w * 0.05)
            context.strokePath()
        case .waves:
            for index in 0..<5 {
                let base = h * (0.28 + CGFloat(index) * 0.17)
                context.move(to: CGPoint(x: -w * 0.1, y: base))
                context.addCurve(to: CGPoint(x: w * 1.1, y: base - h * 0.06),
                                 control1: CGPoint(x: w * 0.28, y: base - h * 0.30),
                                 control2: CGPoint(x: w * 0.72, y: base + h * 0.26))
            }
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.20).cgColor)
            context.setLineWidth(w * 0.014)
            context.strokePath()
        case .horizon:
            for index in 0..<4 {
                let rise = CGFloat(index) * h * 0.13
                context.move(to: CGPoint(x: 0, y: h * 0.72 + rise))
                context.addCurve(to: CGPoint(x: w, y: h * 0.56 + rise),
                                 control1: CGPoint(x: w * 0.34, y: h * 0.25 + rise),
                                 control2: CGPoint(x: w * 0.62, y: h * 0.91 + rise))
                context.addLine(to: CGPoint(x: w, y: h))
                context.addLine(to: CGPoint(x: 0, y: h))
                context.closePath()
                context.setFillColor(UIColor.black.withAlphaComponent(0.08 + CGFloat(index) * 0.08).cgColor)
                context.fillPath()
            }
        case .prism:
            for index in 0..<5 {
                let offset = CGFloat(index) * w * 0.16
                context.move(to: CGPoint(x: w * 0.52 + offset, y: -h * 0.1))
                context.addLine(to: CGPoint(x: w * 0.16 + offset, y: h * 1.1))
                context.addLine(to: CGPoint(x: w * 0.43 + offset, y: h * 1.1))
                context.closePath()
                context.setFillColor(UIColor.white.withAlphaComponent(0.08 + CGFloat(index % 2) * 0.07).cgColor)
                context.fillPath()
            }
        }
        context.restoreGState()
    }
}
