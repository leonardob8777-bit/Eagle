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
    let originalThemeManager: EaglePasscodeThemeManager
#if os(iOS)
    let alternativeThemeManager: EaglePasscodeThemeManager
#endif
    private let capability: EaglePasscodeCapability
    private let log: (String) -> Void
    private let reloadVisualInterface: (@MainActor (String) -> Void)?
    private let usesSharedManager: Bool

    var themeManager: EaglePasscodeThemeManager {
#if os(iOS)
        if usesSharedManager, EaglePasscodeHotd0gProvider.shared.isSelected {
            return alternativeThemeManager
        }
#endif
        return originalThemeManager
    }

    var isReady: Bool {
#if os(iOS)
        if usesSharedManager, EaglePasscodeHotd0gProvider.shared.isSelected {
            return EaglePasscodeHotd0gProvider.shared.isReady
        }
#endif
        return capability.isReady()
    }
    var fileAccess: EaglePasscodeFileAccess {
#if os(iOS)
        if usesSharedManager, EaglePasscodeHotd0gProvider.shared.isSelected {
            return .hotd0g
        }
#endif
        return capability.files
    }
    var isRecoveryOnly: Bool {
#if os(iOS)
        return usesSharedManager && EaglePasscodeHotd0gProvider.shared.isSelected &&
            EaglePasscodeHotd0gProvider.shared.isRecoveryOnly
#else
        return false
#endif
    }

    private init(
        objectWillChange: ObservableObjectPublisher,
        capability: EaglePasscodeCapability,
        originalThemeManager: EaglePasscodeThemeManager,
        usesSharedManager: Bool,
        reloadVisualInterface: (@MainActor (String) -> Void)? = nil,
        log: @escaping (String) -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.capability = capability
        self.originalThemeManager = originalThemeManager
#if os(iOS)
        self.alternativeThemeManager = EaglePasscodeThemeManager(fileAccess: .hotd0g)
#endif
        self.usesSharedManager = usesSharedManager
        self.log = log
        self.reloadVisualInterface = reloadVisualInterface
    }

    func record(_ message: String) {
        log(message)
    }

    var canReloadVisualInterface: Bool { reloadVisualInterface != nil }

    @MainActor
    func requestVisualReload(operationID: String) -> Bool {
        guard isReady, !EaglePasscodeOperationGate.shared.isBusy,
              !themeManager.isApplying, let reloadVisualInterface else { return false }
        reloadVisualInterface(operationID)
        return true
    }

    static func legacy(manager: EagleAccessManager) -> EaglePasscodeScreenAccess {
        let capability = EaglePasscodeCapability.darkSword(manager: manager)
        // Preserve the existing shared progress and original backups for the
        // current app route. A different manager gets its own file boundary.
        let originalThemeManager = manager === EagleAccessManager.shared
            ? EaglePasscodeThemeManager.shared
            : EaglePasscodeThemeManager(fileAccess: capability.files)
        return EaglePasscodeScreenAccess(
            objectWillChange: manager.objectWillChange,
            capability: capability,
            originalThemeManager: originalThemeManager,
            usesSharedManager: manager === EagleAccessManager.shared,
            reloadVisualInterface: { operationID in
                globallogger.log("(eagle.passcode.visual) op=\(operationID) stage=reload.request action=present-respring-menu visibleEffect=unverified")
                globallogger.flushToDisk()
                manager.respring()
            },
            log: { manager.logmsg($0) }
        )
    }

#if os(iOS)
    var isDarkSwordReady: Bool { capability.isReady() }
    var isAlternativeSelected: Bool {
        usesSharedManager && EaglePasscodeHotd0gProvider.shared.isSelected
    }

    /// A carrier and sandbox token alone never activate Passcode. Probe the
    /// exact cache and a complete original digit on a worker first.
    @MainActor
    func checkAndSelectAlternative() async throws {
        guard usesSharedManager, !EaglePasscodeOperationGate.shared.isBusy,
              !capability.isReady() else {
            throw EaglePasscodeHotd0gProvider.ProbeError.cacheUnavailable
        }
        let session = try await Task.detached(priority: .userInitiated) {
            try EaglePasscodeHotd0gProvider.shared.probe()
        }.value
        guard !EaglePasscodeOperationGate.shared.isBusy,
              !capability.isReady(),
              EaglePasscodeHotd0gProvider.shared.select(session) else {
            throw EaglePasscodeHotd0gProvider.ProbeError.cacheUnavailable
        }
        objectWillChange.send()
    }

    @MainActor
    func selectDarkSword() {
        guard usesSharedManager, !EaglePasscodeOperationGate.shared.isBusy else { return }
        EaglePasscodeHotd0gProvider.shared.clear()
        objectWillChange.send()
    }

    @MainActor
    func refreshAlternativeAvailability() {
        guard usesSharedManager else { return }
        objectWillChange.send()
    }

    /// The existing resolver must still see the probed exact directory. The
    /// file boundary rejects every different cache even if discovery races.
    func acceptsCache(_ path: String, forRestore: Bool = false) -> Bool {
        guard usesSharedManager, EaglePasscodeHotd0gProvider.shared.isSelected else { return true }
        guard EaglePasscodeHotd0gProvider.shared.isReady else { return false }
        guard EaglePasscodeAlternatePath.cacheRoot(path) ==
                EaglePasscodeHotd0gProvider.shared.selectedCacheRoot else { return false }
        if forRestore {
            return EaglePasscodeTargets.isCompleteCandidate(
                at: path, recoverableEmpty: {
                    alternativeThemeManager.canRecoverEmptyTarget($0)
                }
            )
        }
        return EaglePasscodeTargets.isCompleteCandidate(at: path)
    }

    func restoreCachePath(record: (String) -> Void) -> String? {
        if usesSharedManager, EaglePasscodeHotd0gProvider.shared.isSelected,
           EaglePasscodeHotd0gProvider.shared.isReady,
           let selected = EaglePasscodeHotd0gProvider.shared.selectedCacheRoot {
            let historical = selected.hasPrefix("/private/var/")
                ? String(selected.dropFirst("/private".count)) : selected
            record("TelephonyUI restore cache: \(historical)")
            return historical
        }
        return EaglePasscodeTelephonyCache.resolve(record: record)
    }

    func finishRecoveryIfComplete() {
        guard usesSharedManager else { return }
        EaglePasscodeHotd0gProvider.shared.finishRecoveryIfComplete()
        objectWillChange.send()
    }
#else
    func acceptsCache(_ path: String, forRestore: Bool = false) -> Bool { true }
    func restoreCachePath(record: (String) -> Void) -> String? {
        EaglePasscodeTelephonyCache.resolve(record: record)
    }
    func finishRecoveryIfComplete() {}
#endif
}
