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
    let themeManager: EaglePasscodeThemeManager
    private let capability: EaglePasscodeCapability
    private let log: (String) -> Void

    var isReady: Bool { capability.isReady() }
    var fileAccess: EaglePasscodeFileAccess { capability.files }

    private init(
        objectWillChange: ObservableObjectPublisher,
        capability: EaglePasscodeCapability,
        themeManager: EaglePasscodeThemeManager,
        log: @escaping (String) -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.capability = capability
        self.themeManager = themeManager
        self.log = log
    }

    func record(_ message: String) {
        log(message)
    }

    static func legacy(manager: EagleAccessManager) -> EaglePasscodeScreenAccess {
        let capability = EaglePasscodeCapability.darkSword(manager: manager)
        // Preserve the existing shared progress and original backups for the
        // current app route. A different manager gets its own file boundary.
        let themeManager = manager === EagleAccessManager.shared
            ? EaglePasscodeThemeManager.shared
            : EaglePasscodeThemeManager(fileAccess: capability.files)
        return EaglePasscodeScreenAccess(
            objectWillChange: manager.objectWillChange,
            capability: capability,
            themeManager: themeManager,
            log: { manager.logmsg($0) }
        )
    }
}
