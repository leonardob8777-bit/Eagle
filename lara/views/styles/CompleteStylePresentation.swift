import SwiftUI
import UIKit

extension CompleteStyleComponent {
    var title: String {
        switch self {
        case .wallpaper: return EagleLocalization.text(en: "Wallpaper", es: "Fondo")
        case .passcode: return EagleLocalization.text(en: "Passcode", es: "Código")
        case .card: return EagleLocalization.text(en: "Card", es: "Tarjeta")
        }
    }

    var systemImage: String {
        switch self {
        case .wallpaper: return "photo.on.rectangle.angled"
        case .passcode: return "circle.grid.3x3.fill"
        case .card: return "creditcard.fill"
        }
    }
}

extension CompleteStyleTone {
    var color: Color { Color(red: red, green: green, blue: blue) }
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

extension CompleteStylePack {
    var localizedName: String { EagleLocalization.localized(name) }
    var localizedTagline: String { EagleLocalization.localized(tagline) }
    var localizedSummary: String { EagleLocalization.localized(summary) }
}

extension CompleteStyleResultState {
    var systemImage: String {
        switch self {
        case .applied: return "checkmark.circle.fill"
        case .skipped: return "minus.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .applied: return .green
        case .skipped: return .secondary
        case .failed: return .orange
        }
    }
}

extension CompleteStylePreviewStatus {
    var title: String {
        switch self {
        case .requiresAccess: return EagleLocalization.text(en: "Access", es: "Acceso")
        case .ready: return EagleLocalization.text(en: "Ready", es: "Listo")
        case .willSkip: return EagleLocalization.text(en: "Will skip", es: "Se omitirá")
        }
    }

    var systemImage: String {
        switch self {
        case .requiresAccess: return "lock.fill"
        case .ready: return "checkmark.circle.fill"
        case .willSkip: return "minus.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .requiresAccess: return .orange
        case .ready: return .green
        case .willSkip: return .secondary
        }
    }
}
