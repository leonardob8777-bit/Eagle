import Foundation

/// Access boundary for the existing Liquid Glass preference writes.
/// The view still owns its backup, draft and user-facing confirmation.
@MainActor
struct EagleLiquidGlassAccess {
    typealias WriteResult = (ok: Bool, message: String)

    let ready: () -> Bool
    let overwrite: (_ path: String, _ data: Data) -> WriteResult

    var isReady: Bool { ready() }

    func writePreferences(path: String, data: Data) -> WriteResult {
        overwrite(path, data)
    }
}

/// Temporary composition bridge. The manager remains the native writer while
/// LiquidGlassView depends only on Eagle's access operations.
extension EagleLiquidGlassAccess {
    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { path, data in
                manager.lara_overwritefile(target: path, data: data, fallback_vfs: true)
            }
        )
    }
}
