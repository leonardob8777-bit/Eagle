import SwiftUI
import UIKit

enum IslandGalleryStyle: Int, CaseIterable, Identifiable {
    case starlight = 9
    case inferno = 10
    case horizon = 11
    case vortex = 12
    case bubblegum = 13
    case traffic = 14
    case duckMood = 32
    case blueScreen = 33
    case walkingFlame = 34
    case singularityLive = 36

    var id: Int { rawValue }

    // Keep the native IDs readable for existing installs, but these three
    // Dock-derived images are no longer offered in Island Gallery.
    var isAvailableInGallery: Bool {
        switch self {
        case .duckMood, .blueScreen, .walkingFlame: return false
        default: return true
        }
    }

    var title: String {
        switch self {
        case .starlight: return EagleLocalization.text(en: "Starlight", es: "Luz estelar")
        case .inferno: return EagleLocalization.text(en: "Inferno", es: "Inferno")
        case .horizon: return EagleLocalization.text(en: "Horizon", es: "Horizonte")
        case .vortex: return EagleLocalization.text(en: "Vortex", es: "Vórtice")
        case .bubblegum: return EagleLocalization.text(en: "Bubblegum", es: "Chicle")
        case .traffic: return EagleLocalization.text(en: "Traffic", es: "Tráfico")
        case .duckMood: return EagleLocalization.text(en: "Duck Mood", es: "Humor de pato")
        case .blueScreen: return EagleLocalization.text(en: "Blue Screen", es: "Pantalla azul")
        case .walkingFlame: return EagleLocalization.text(en: "Walking Flame", es: "Llama ambulante")
        case .singularityLive: return "Singularity"
        }
    }

    var subtitle: String {
        switch self {
        case .starlight:
            return EagleLocalization.text(en: "Glossy color and gold stars", es: "Color brillante y estrellas doradas")
        case .inferno:
            return EagleLocalization.text(en: "Crimson stone and dark emblems", es: "Piedra carmesí y emblemas oscuros")
        case .horizon:
            return EagleLocalization.text(en: "Blue horizon and gold clouds", es: "Horizonte azul y nubes doradas")
        case .vortex:
            return EagleLocalization.text(en: "Green energy vortex", es: "Vórtice de energía verde")
        case .bubblegum:
            return EagleLocalization.text(en: "Pink and yellow bubbles", es: "Burbujas rosas y amarillas")
        case .traffic:
            return EagleLocalization.text(en: "Painted road signs", es: "Señales de tránsito pintadas")
        case .duckMood:
            return EagleLocalization.text(en: "Classic animated duck close-up", es: "Primer plano de pato animado clásico")
        case .blueScreen:
            return EagleLocalization.text(en: "Electric blue system portrait", es: "Retrato de sistema azul eléctrico")
        case .walkingFlame:
            return EagleLocalization.text(en: "Surreal street fire portrait", es: "Retrato surrealista de fuego urbano")
        case .singularityLive:
            return EagleLocalization.text(en: "Live video · Vortex fit", es: "Video Live · ajuste de Vortex")
        }
    }

    var assetName: String {
        switch self {
        case .starlight: return "PhotoAuraRainbow"
        case .inferno: return "PhotoAuraInferno"
        case .horizon: return "PhotoAuraSky"
        case .vortex: return "PhotoAuraVortex"
        case .bubblegum: return "PhotoAuraBubblegum"
        case .traffic: return "PhotoAuraTraffic"
        case .duckMood: return "PhotoAuraDuckMood"
        case .blueScreen: return "PhotoAuraBlueScreen"
        case .walkingFlame: return "PhotoAuraWalkingFlame"
        case .singularityLive: return "PhotoAuraVortex"
        }
    }

    var accent: Color {
        switch self {
        case .starlight: return Color(red: 1.00, green: 0.18, blue: 0.67)
        case .inferno: return Color(red: 1.00, green: 0.14, blue: 0.14)
        case .horizon: return Color(red: 0.15, green: 0.69, blue: 1.00)
        case .vortex: return Color(red: 0.36, green: 1.00, blue: 0.08)
        case .bubblegum: return Color(red: 1.00, green: 0.25, blue: 0.60)
        case .traffic: return Color(red: 1.00, green: 0.32, blue: 0.08)
        case .duckMood: return Color(red: 1.00, green: 0.47, blue: 0.08)
        case .blueScreen: return Color(red: 0.10, green: 0.28, blue: 1.00)
        case .walkingFlame: return Color(red: 1.00, green: 0.30, blue: 0.06)
        case .singularityLive: return Color(white: 0.85)
        }
    }

    var rgb: (red: Int32, green: Int32, blue: Int32) {
        switch self {
        case .starlight: return (255, 45, 170)
        case .inferno: return (255, 36, 36)
        case .horizon: return (39, 176, 255)
        case .vortex: return (92, 255, 20)
        case .bubblegum: return (255, 64, 154)
        case .traffic: return (255, 82, 20)
        case .duckMood: return (255, 120, 20)
        case .blueScreen: return (26, 71, 255)
        case .walkingFlame: return (255, 77, 15)
        case .singularityLive: return (217, 217, 217)
        }
    }
}
