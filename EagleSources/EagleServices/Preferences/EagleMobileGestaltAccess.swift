import Foundation

/// Access boundary used by the MobileGestalt screen. Document editing, backup
/// selection and user confirmation remain in the feature during this cut.
@MainActor
struct EagleMobileGestaltAccess {
    typealias WriteResult = (ok: Bool, message: String)

    let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    let respring: () -> Void

    func writeCache(path: String, data: Data) -> WriteResult {
        // MobileGestalt's existing write policy deliberately excludes VFS.
        overwrite(path, data, false)
    }

    func getPreference(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        EaglePropertyListService.get(path: path, key: key)
    }

    func setPreference(
        path: String,
        key: (key: String, value: Any?),
        force: Bool = false
    ) -> WriteResult {
        EaglePropertyListService.set(path: path, key: key, force: force) { path, data in
            // The ancillary preference toggles retain the ordinary fallback.
            overwrite(path, data, true)
        }
    }
}

/// Temporary composition bridge: the view receives only Eagle operations.
/// Replacing this bridge does not require changing its document/UI logic.
extension EagleMobileGestaltAccess {
    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            overwrite: { path, data, fallback in
                manager.lara_overwritefile(target: path, data: data, fallback_vfs: fallback)
            },
            respring: { manager.respring() }
        )
    }
}
