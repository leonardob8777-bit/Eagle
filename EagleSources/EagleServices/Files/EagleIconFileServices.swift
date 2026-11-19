import Foundation

/// Keeps the current SBX writer and VFS fallback behind the icon file boundary.
@MainActor
enum EagleIconFileServices {
    static let live = legacy(manager: EagleAccessManager.shared)

    static func legacy(manager: EagleAccessManager) -> EagleIconFileAccess {
        EagleIconFileAccess(overwrite: { manager.lara_overwritefile(target: $0, data: $1) })
    }
}
