import Foundation

nonisolated enum EagleHomeToolRoute: String, CaseIterable, Identifiable {
    case auraStudio
    case eagleSystem
    case wallpapers
    case homeLabelColor
    case cards
    case passcode
    case dock
    case islandGallery
    case dockGallery
    case battery
    case hideSurfaces
    case advancedSettings

    var id: String { rawValue }

    /// Reserved UI entry; access, hardware and release channels cannot unlock it.
    var isPermanentlyLocked: Bool { self == .battery }

    var title: String {
        switch self {
        case .eagleSystem: return "Eagle System"
        case .wallpapers: return EagleLocalization.text(en: "Wallpapers", es: "Fondos")
        case .homeLabelColor:
            return EagleLocalization.text(en: "App Name Color", es: "Color de nombres")
        case .cards: return EagleLocalization.text(en: "Cards", es: "Tarjetas")
        case .passcode: return EagleLocalization.text(en: "Passcode", es: "Código")
        case .dock: return "Dock"
        case .islandGallery:
            return EagleLocalization.text(en: "Island Gallery", es: "Galería Island")
        case .dockGallery:
            return EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock")
        case .battery:
            return EagleLocalization.text(en: "Battery", es: "Batería")
        case .hideSurfaces:
            return EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock")
        case .advancedSettings:
            return EagleLocalization.text(en: "Advanced system tools", es: "Herramientas avanzadas")
        case .auraStudio: return "Aura Studio"
        }
    }

    var subtitle: String {
        switch self {
        case .hideSurfaces:
            return EagleLocalization.text(en: "System visibility", es: "Visibilidad del sistema")
        case .eagleSystem:
            return EagleLocalization.text(en: "What is on now", es: "Lo que tienes puesto")
        case .wallpapers:
            return EagleLocalization.text(en: "Explore or create", es: "Explora o crea")
        case .homeLabelColor:
            return EagleLocalization.text(
                en: "Solid Home Screen text colors · Advanced",
                es: "Colores sólidos para los textos de Inicio · Avanzado"
            )
        case .cards:
            return EagleLocalization.text(en: "Wallet design", es: "Diseño de Wallet")
        case .passcode:
            return EagleLocalization.text(en: "Unlock key styles", es: "Números de desbloqueo")
        case .dock:
            return EagleLocalization.text(en: "4–6 icons · experimental 7–50", es: "4–6 iconos · 7–50 en pruebas")
        case .islandGallery:
            return EagleLocalization.text(en: "Live and static Island themes", es: "Temas Island Live y estáticos")
        case .dockGallery:
            return EagleLocalization.text(
                en: "Artwork behind your Dock apps",
                es: "Arte detrás de las apps del Dock"
            )
        case .battery:
            return EagleLocalization.text(en: "Reserved for a future update", es: "Reservado para una futura actualización")
        case .advancedSettings:
            return EagleLocalization.text(en: "Expert controls", es: "Controles expertos")
        case .auraStudio:
            return EagleLocalization.text(en: "System neon controls", es: "Controles de neón del sistema")
        }
    }

    private var keywords: String {
        switch self {
        case .hideSurfaces: return "hide dock island ocultar isla fondo background visibility visibilidad"
        case .eagleSystem: return "system sistema guardian recovery recuperación"
        case .wallpapers: return "wallpaper wallpapers fondo fondos creator creador gallery galería"
        case .homeLabelColor:
            return "text color label labels name names texto color nombre nombres home inicio solid sólido"
        case .cards: return "card cards tarjeta tarjetas wallet"
        case .passcode: return "passcode code código unlock desbloqueo key keys números"
        case .dock: return "dock apps icons iconos capacity capacidad extended ampliada más de 10 7 50"
        case .islandGallery:
            return "island isla gallery galería live static saves themes temas shadow sombra"
        case .dockGallery:
            return "dock gallery galería art arte photo foto theme tema apps"
        case .battery:
            return "battery batería bateria"
        case .advancedSettings: return "advanced avanzado settings ajustes expert experto kernelcache laboratory laboratorio lab remotecall"
        case .auraStudio: return "aura neon neón island isla dock glow"
        }
    }

    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func search(_ normalizedQuery: String, includesAdvancedSettings: Bool) -> [Self] {
        guard !normalizedQuery.isEmpty else { return [] }
        return allCases.filter { route in
            switch route {
            case .eagleSystem:
                return false
            case .advancedSettings:
                guard includesAdvancedSettings else { return false }
            case .auraStudio, .wallpapers, .homeLabelColor, .cards,
                 .passcode, .dock, .islandGallery, .dockGallery, .battery, .hideSurfaces:
                break
            }
            let searchableText = "\(route.title) \(route.subtitle) \(route.keywords)"
            return searchableText.range(
                of: normalizedQuery,
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            ) != nil
        }
    }
}
