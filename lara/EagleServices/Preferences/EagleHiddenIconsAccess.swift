import Combine
import Foundation

/// Observable access surface for the existing Show Hidden Icons tool.
/// The view still owns its explicit database-rebuild confirmation and paths.
@MainActor
final class EagleHiddenIconsAccess: ObservableObject {
    typealias WriteResult = (ok: Bool, message: String)

    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        overwrite: @escaping (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.overwrite = overwrite
    }

    func getPreference(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        EaglePropertyListService.get(path: path, key: key)
    }

    func setPreference(path: String, key: (key: String, value: Any?), force: Bool = false) -> WriteResult {
        EaglePropertyListService.set(path: path, key: key, force: force) { path, data in
            overwrite(path, data, true)
        }
    }

    func clearApplicationStateFile(path: String) -> WriteResult {
        overwrite(path, Data(), true)
    }
}

extension EagleHiddenIconsAccess {
    static func legacy(manager: laramgr) -> EagleHiddenIconsAccess {
        EagleHiddenIconsAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { path, data, fallback in
                manager.lara_overwritefile(target: path, data: data, fallback_vfs: fallback)
            }
        )
    }
}
