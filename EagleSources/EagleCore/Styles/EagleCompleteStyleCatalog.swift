import Foundation

nonisolated private let completeStyleRepositoryBase = URL(
    string: "https://raw.githubusercontent.com/SerStars/Nugget-Wallpapers/main/"
)!

nonisolated enum CompleteStyleComponent: String, CaseIterable, Identifiable {
    case wallpaper
    case passcode
    case card

    var id: String { rawValue }
}

nonisolated struct CompleteStyleTone: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
}

nonisolated enum CompleteStyleMotif: String, Sendable {
    case orbit
    case ribbons
    case grid
    case prism
    case bubbles
    case circuit
}

nonisolated struct CompleteStylePack: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let tagline: String
    let summary: String
    let symbol: String
    let tones: [CompleteStyleTone]
    let motif: CompleteStyleMotif
    let wallpaperName: String
    let wallpaperFile: String
    let wallpaperPreview: String
    let wallpaperAuthor: String
    let passcodeName: String
    let passcodeFile: String
    let passcodePreview: String
    let passcodeAuthor: String

    var primary: CompleteStyleTone { tones[0] }
    var secondary: CompleteStyleTone { tones[min(1, tones.count - 1)] }
    var tertiary: CompleteStyleTone { tones[min(2, tones.count - 1)] }

    var wallpaperURL: URL {
        completeStyleRepositoryBase.appendingPathComponent("wallpapers/custom/\(wallpaperFile)")
    }

    var wallpaperPreviewURL: URL {
        completeStyleRepositoryBase.appendingPathComponent(wallpaperPreview)
    }

    var passcodeURL: URL {
        completeStyleRepositoryBase.appendingPathComponent("wallpapers/passtheme/\(passcodeFile)")
    }

    var passcodePreviewURL: URL {
        completeStyleRepositoryBase.appendingPathComponent(passcodePreview)
    }

    static let all: [CompleteStylePack] = [
        CompleteStylePack(
            id: "obsidian",
            name: "Obsidiana",
            tagline: "Profundo, silencioso, preciso.",
            summary: "Negros minerales con una luz violeta contenida. Elegante de noche y fácil de leer.",
            symbol: "circle.hexagongrid.fill",
            tones: [
                .init(red: 0.055, green: 0.06, blue: 0.09),
                .init(red: 0.25, green: 0.16, blue: 0.52),
                .init(red: 0.55, green: 0.39, blue: 0.94)
            ],
            motif: .orbit,
            wallpaperName: "Black Hole",
            wallpaperFile: "BlackHole.tendies",
            wallpaperPreview: "previews/custom/gifs/BlackHole.gif",
            wallpaperAuthor: "@i.mes",
            passcodeName: "Simple Dark",
            passcodeFile: "simple_dark.passthm",
            passcodePreview: "previews/passtheme/images/simple_dark.png",
            passcodeAuthor: "@c22dev"
        ),
        CompleteStylePack(
            id: "neon",
            name: "Pulso",
            tagline: "Luz eléctrica sin ruido visual.",
            summary: "Cian y magenta sobre un lienzo oscuro, con movimiento sutil y controles luminosos.",
            symbol: "waveform.path.ecg",
            tones: [
                .init(red: 0.025, green: 0.055, blue: 0.10),
                .init(red: 0.00, green: 0.82, blue: 0.92),
                .init(red: 0.94, green: 0.12, blue: 0.64)
            ],
            motif: .ribbons,
            wallpaperName: "Neon Lines",
            wallpaperFile: "neon_lines.tendies",
            wallpaperPreview: "previews/custom/gifs/neon_lines.gif",
            wallpaperAuthor: "@i.mes",
            passcodeName: "Neon",
            passcodeFile: "neon.passthm",
            passcodePreview: "previews/passtheme/images/neon_preview.png",
            passcodeAuthor: "@YangJiii"
        ),
        CompleteStylePack(
            id: "brisa",
            name: "Brisa",
            tagline: "Calma azul con profundidad.",
            summary: "Ondas suaves, tipografía limpia y una tarjeta que cambia entre índigo y azul cielo.",
            symbol: "wind",
            tones: [
                .init(red: 0.06, green: 0.12, blue: 0.28),
                .init(red: 0.22, green: 0.34, blue: 0.88),
                .init(red: 0.40, green: 0.78, blue: 0.96)
            ],
            motif: .ribbons,
            wallpaperName: "Midnight Brisa",
            wallpaperFile: "MidnightBrisa.tendies",
            wallpaperPreview: "previews/custom/gifs/MidnightBrisa.gif",
            wallpaperAuthor: "@limonetexd",
            passcodeName: "Monopad",
            passcodeFile: "Monopad.passthm",
            passcodePreview: "previews/passtheme/images/monopad.png",
            passcodeAuthor: "@BomberFish"
        ),
        CompleteStylePack(
            id: "arcade",
            name: "Arcade",
            tagline: "Color, ritmo y memoria táctil.",
            summary: "Un estilo juguetón inspirado en consolas, equilibrado para seguir sintiéndose moderno.",
            symbol: "gamecontroller.fill",
            tones: [
                .init(red: 0.10, green: 0.07, blue: 0.22),
                .init(red: 0.98, green: 0.30, blue: 0.34),
                .init(red: 0.98, green: 0.78, blue: 0.20)
            ],
            motif: .prism,
            wallpaperName: "Tinted Cubes",
            wallpaperFile: "TintedCubes.tendies",
            wallpaperPreview: "previews/custom/gifs/TintedCubes.gif",
            wallpaperAuthor: "@dootskyre",
            passcodeName: "Consoles",
            passcodeFile: "consoles.passthm",
            passcodePreview: "previews/passtheme/images/consoles.png",
            passcodeAuthor: "Dinervc"
        ),
        CompleteStylePack(
            id: "aero",
            name: "Aero",
            tagline: "Optimismo digital, bien editado.",
            summary: "Agua, cielo y color con una interpretación más sobria del clásico estilo Frutiger Aero.",
            symbol: "drop.fill",
            tones: [
                .init(red: 0.02, green: 0.30, blue: 0.48),
                .init(red: 0.10, green: 0.74, blue: 0.68),
                .init(red: 0.72, green: 0.92, blue: 0.38)
            ],
            motif: .bubbles,
            wallpaperName: "Frutiger Aero",
            wallpaperFile: "FrutigerAeroV1.tendies",
            wallpaperPreview: "previews/custom/gifs/FrutigerAeroV1.gif",
            wallpaperAuthor: "@devwithoutcod1ng",
            passcodeName: "Colored Numbers",
            passcodeFile: "colored_numbers.passthm",
            passcodePreview: "previews/passtheme/images/colored_numbers.png",
            passcodeAuthor: "Skwad29"
        ),
        CompleteStylePack(
            id: "terminal",
            name: "Terminal",
            tagline: "Herramientas, no adornos.",
            summary: "Verde de fósforo, estructura técnica y detalles monoespaciados para un aspecto funcional.",
            symbol: "terminal.fill",
            tones: [
                .init(red: 0.025, green: 0.07, blue: 0.055),
                .init(red: 0.08, green: 0.60, blue: 0.34),
                .init(red: 0.52, green: 0.96, blue: 0.62)
            ],
            motif: .circuit,
            wallpaperName: "GitHub",
            wallpaperFile: "GitHub.tendies",
            wallpaperPreview: "previews/custom/gifs/GitHub-wallpaper.gif",
            wallpaperAuthor: "@enkei64",
            passcodeName: "Digital",
            passcodeFile: "Digital.passthm",
            passcodePreview: "previews/passtheme/images/digital.png",
            passcodeAuthor: "Xenon"
        )
    ]
}

nonisolated struct CompleteStyleSelection: Sendable {
    let title: String
    let wallpaperPack: CompleteStylePack?
    let passcodePack: CompleteStylePack?
    let cardPack: CompleteStylePack?

    var previewComponents: [CompleteStyleComponent] {
        CompleteStyleComponent.allCases.filter { pack(for: $0) != nil }
    }

    func pack(for component: CompleteStyleComponent) -> CompleteStylePack? {
        switch component {
        case .wallpaper: return wallpaperPack
        case .passcode: return passcodePack
        case .card: return cardPack
        }
    }

    var selectedCount: Int {
        [wallpaperPack, passcodePack, cardPack].compactMap { $0 }.count
    }

    var visualPack: CompleteStylePack? {
        wallpaperPack ?? cardPack ?? passcodePack
    }

    var uniformPackID: String? {
        let identifiers = Set([wallpaperPack, passcodePack, cardPack].compactMap { $0?.id })
        return identifiers.count == 1 ? identifiers.first : nil
    }
}
