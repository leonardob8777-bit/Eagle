import Combine
import Foundation

/// Keep the Passcode screen gate and its file operations bound to one provider.
/// Additional providers need explicit admission here and at the manager call site.
struct EaglePasscodeCapability {
    fileprivate let isReady: () -> Bool
    fileprivate let files: EaglePasscodeFileAccess

    private init(isReady: @escaping () -> Bool, files: EaglePasscodeFileAccess) {
        self.isReady = isReady
        self.files = files
    }

    static func darkSword(manager: EagleAccessManager) -> EaglePasscodeCapability {
        EaglePasscodeCapability(
            isReady: { manager.sbxready },
            files: .darkSword(manager: manager)
        )
    }
}

/// Observable preparation state and logging for the passcode screens.
final class EaglePasscodeScreenAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let capability: EaglePasscodeCapability
    private let log: (String) -> Void

    var isReady: Bool { capability.isReady() }
    var fileAccess: EaglePasscodeFileAccess { capability.files }

    init(
        objectWillChange: ObservableObjectPublisher,
        capability: EaglePasscodeCapability,
        log: @escaping (String) -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.capability = capability
        self.log = log
    }

    func record(_ message: String) {
        log(message)
    }

    static func legacy(manager: EagleAccessManager) -> EaglePasscodeScreenAccess {
        EaglePasscodeScreenAccess(
            objectWillChange: manager.objectWillChange,
            capability: .darkSword(manager: manager),
            log: { manager.logmsg($0) }
        )
    }
}
