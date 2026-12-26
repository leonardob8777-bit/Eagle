import Foundation

nonisolated enum CompleteStyleResultState: String {
    case applied
    case skipped
    case failed
}

nonisolated struct CompleteStyleComponentResult: Identifiable {
    let component: CompleteStyleComponent
    let state: CompleteStyleResultState
    let detail: String
    var id: String { component.rawValue }
}

nonisolated struct CompleteStyleRunResult: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let components: [CompleteStyleComponentResult]
    /// For what goes wrong outside the components. It only changes how the notice looks.
    var failed = false

    var hasAppliedComponent: Bool {
        components.contains { $0.state == .applied }
    }

    var hasFailedComponent: Bool {
        components.contains { $0.state == .failed }
    }

    var allComponentsApplied: Bool {
        !components.isEmpty && components.allSatisfy { $0.state == .applied }
    }

    var installedWallpaper: Bool {
        components.contains { $0.component == .wallpaper && $0.state == .applied }
    }

    var changedSystemArtwork: Bool {
        components.contains {
            ($0.component == .passcode || $0.component == .card) && $0.state == .applied
        }
    }

    var appliedPasscode: Bool {
        components.contains { $0.component == .passcode && $0.state == .applied }
    }
}
