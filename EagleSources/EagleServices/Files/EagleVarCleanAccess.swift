import Combine
import Foundation

/// Observable readiness for VarClean's confirmed cleanup action.
@MainActor
final class EagleVarCleanAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool

    var canDelete: Bool { ready() }

    init(objectWillChange: ObservableObjectPublisher, ready: @escaping () -> Bool) {
        self.objectWillChange = objectWillChange
        self.ready = ready
    }

    static func legacy(manager: EagleAccessManager) -> EagleVarCleanAccess {
        EagleVarCleanAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.sbxready }
        )
    }
}
