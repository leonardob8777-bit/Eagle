import Combine
import Foundation

/// Observable preparation state and logging for the passcode screens.
final class EaglePasscodeScreenAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let log: (String) -> Void

    var isReady: Bool { sandboxReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        log: @escaping (String) -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.log = log
    }

    func record(_ message: String) {
        log(message)
    }

    static func legacy(manager: EagleAccessManager) -> EaglePasscodeScreenAccess {
        EaglePasscodeScreenAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            log: { manager.logmsg($0) }
        )
    }
}
