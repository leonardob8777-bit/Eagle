import Foundation

/// Keeps the current SBX writer and VFS fallback behind the icon file boundary.
@MainActor
enum EagleIconFileServices {
    static let live = legacy(manager: laramgr.shared)

    static func legacy(manager: laramgr) -> EagleIconFileAccess {
        EagleIconFileAccess(overwrite: { manager.lara_overwritefile(target: $0, data: $1) })
    }
}
