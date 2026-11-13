import Foundation

nonisolated enum EagleComposerIntensity: String, CaseIterable, Identifiable {
    case soft
    case balanced
    case bold

    var id: String { rawValue }

    var overlayAlpha: CGFloat {
        switch self {
        case .soft: return 0.10
        case .balanced: return 0.19
        case .bold: return 0.31
        }
    }

    var accentAlpha: CGFloat {
        switch self {
        case .soft: return 0.10
        case .balanced: return 0.20
        case .bold: return 0.34
        }
    }
}
