import Combine
import Foundation

/// Observable Wallet access surface. Inventory and mutation are separate
/// capabilities: a provider that can list cards must not implicitly enable
/// Apply or Restore. It forwards the supplied publisher for readiness updates.
@MainActor
final class EagleWalletCardAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    let files: EagleWalletCardFileAccess
    private let discoveryReadiness: () -> Bool
    private let mutationReadiness: () -> Bool
    private let restartInterface: () -> Void

    var canDiscover: Bool { discoveryReadiness() }
    // Editing also needs discovery of the exact current card. A write-only
    // transport must never expose Apply or Restore through this surface.
    var canMutate: Bool { canDiscover && mutationReadiness() }

    /// Existing callers use this as their mutation gate. Keep it equivalent
    /// to the old sandbox gate while views move to named capabilities.
    var sandboxReady: Bool { canMutate }

    init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        discoveryReadiness: @escaping () -> Bool,
        mutationReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.files = files
        self.discoveryReadiness = discoveryReadiness
        self.mutationReadiness = mutationReadiness
        self.restartInterface = restartInterface
    }

    convenience init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        sandboxReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void
    ) {
        self.init(
            objectWillChange: objectWillChange,
            files: files,
            discoveryReadiness: sandboxReadiness,
            mutationReadiness: sandboxReadiness,
            restartInterface: restartInterface
        )
    }

    func respring() {
        restartInterface()
    }
}

extension EagleWalletCardAccess {
    static let live = legacy(manager: EagleAccessManager.shared)

    static func legacy(manager: EagleAccessManager) -> EagleWalletCardAccess {
        EagleWalletCardAccess(
            objectWillChange: manager.objectWillChange,
            files: .legacy(manager: manager),
            discoveryReadiness: { manager.sbxready },
            mutationReadiness: { manager.sbxready },
            restartInterface: { manager.respring() }
        )
    }
}
