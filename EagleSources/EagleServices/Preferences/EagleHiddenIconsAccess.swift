import Combine
import Foundation

/// Targets used by the existing Show Hidden Icons tool.
struct EagleHiddenIconsTargets {
    let preferencePath: String
    let preferenceKey: String
    let databasePaths: [String]

    static let live = EagleHiddenIconsTargets(
        preferencePath: "/var/Managed Preferences/mobile/.GlobalPreferences.plist",
        preferenceKey: "SBIconVisibility",
        databasePaths: [
            "/var/mobile/Library/FrontBoard/applicationState.db",
            "/var/mobile/Library/FrontBoard/applicationState.db-wal",
            "/var/mobile/Library/FrontBoard/applicationState.db-shm",
        ]
    )
}

/// Observable access surface; the view retains the explicit rebuild confirmation.
@MainActor
final class EagleHiddenIconsAccess: ObservableObject {
    typealias WriteResult = (ok: Bool, message: String)

    let objectWillChange: ObservableObjectPublisher
    private let targets: EagleHiddenIconsTargets
    private let ready: () -> Bool
    private let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        targets: EagleHiddenIconsTargets = .live,
        ready: @escaping () -> Bool,
        overwrite: @escaping (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    ) {
        self.objectWillChange = objectWillChange
        self.targets = targets
        self.ready = ready
        self.overwrite = overwrite
    }

    func getVisibilityPreference() -> (ok: Bool, message: String, value: Any?) {
        EaglePropertyListService.get(path: targets.preferencePath, key: targets.preferenceKey)
    }

    func setVisibilityPreference(_ enabled: Bool) -> WriteResult {
        EaglePropertyListService.set(
            path: targets.preferencePath,
            key: (targets.preferenceKey, enabled ? true : nil),
            force: true
        ) { path, data in
            overwrite(path, data, true)
        }
    }

    func clearApplicationStateDatabase() -> [(path: String, result: WriteResult)] {
        targets.databasePaths.map { path in
            (path: path, result: overwrite(path, Data(), true))
        }
    }
}

extension EagleHiddenIconsAccess {
    static func legacy(manager: EagleAccessManager, targets: EagleHiddenIconsTargets = .live) -> EagleHiddenIconsAccess {
        EagleHiddenIconsAccess(
            objectWillChange: manager.objectWillChange,
            targets: targets,
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { path, data, fallback in
                manager.lara_overwritefile(target: path, data: data, fallback_vfs: fallback)
            }
        )
    }
}
