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
