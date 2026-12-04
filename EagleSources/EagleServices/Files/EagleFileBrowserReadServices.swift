import Foundation

/// Captures the currently selected engine and access state on the main actor.
@MainActor
enum EagleFileBrowserReadServices {
    static func snapshot() -> EagleFileBrowserReadSnapshot {
        EagleAccessManager.shared.fileBrowserReadSnapshot()
    }
}
