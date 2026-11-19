import Combine
import Foundation

/// Access boundary for SystemColor; parsing and temporary-file lifetime stay in the editor.
@MainActor
final class EagleSystemColorAccess: ObservableObject {
    typealias WriteResult = (ok: Bool, message: String)

    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let overwrite: (_ target: String, _ source: String) -> WriteResult

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        overwrite: @escaping (_ target: String, _ source: String) -> WriteResult
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.overwrite = overwrite
    }

    func writeColors(target: String, source: String) -> WriteResult {
        overwrite(target, source)
    }

    static func legacy(manager: EagleAccessManager) -> EagleSystemColorAccess {
        EagleSystemColorAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.sbxready || manager.vfsready },
            overwrite: { target, source in
                manager.lara_overwritefile(target: target, source: source)
            }
        )
    }
}
