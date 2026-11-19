import Combine
import Foundation

/// Observable preparation state, diagnostics and ownership request for the
/// existing three-app-limit screen.
final class EagleThreeAppAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let log: (String) -> Void
    private let changeOwner: (String, UInt32, UInt32) -> Bool

    var isSandboxReady: Bool { sandboxReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        changeOwner: @escaping (String, UInt32, UInt32) -> Bool
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.log = log
        self.changeOwner = changeOwner
    }

    func record(_ message: String) { log(message) }

    func setOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        changeOwner(path, uid, gid)
    }

    static func legacy(manager: EagleAccessManager) -> EagleThreeAppAccess {
        EagleThreeAppAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            log: { manager.logmsg($0) },
            changeOwner: { manager.apfsown(path: $0, uid: $1, gid: $2) }
        )
    }
}
