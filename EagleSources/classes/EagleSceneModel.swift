import Foundation

enum EagleSceneComponent: String, Codable, CaseIterable, Hashable, Identifiable {
    case wallpaper
    case passcode
    case card
    case dockLayout
    case icons
    case islandAura
    case dockAura

    var id: String { rawValue }
}

enum EagleSceneResultState: String, Codable, Hashable {
    case pending
    case applied
    case skipped
    case failed
}

struct EagleSceneComponentResult: Codable, Hashable, Identifiable {
    let component: EagleSceneComponent
    let state: EagleSceneResultState
    let detail: String

    var id: String { component.rawValue }
}
