import Foundation

/// Existing SpringBoard Customizer writer and user-requested restart boundary.
struct EagleSpringBoardCustomizerAccess {
    typealias WriteResult = (ok: Bool, message: String)

    let overwrite: (String, Data) -> WriteResult
    let respring: () -> Void

    func write(_ data: Data, to path: String) -> WriteResult {
        overwrite(path, data)
    }

    func requestRespring() {
        respring()
    }

    static let live = legacy(manager: EagleAccessManager.shared)

    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            overwrite: { manager.lara_overwritefile(target: $0, data: $1) },
            respring: { manager.respring() }
        )
    }
}
