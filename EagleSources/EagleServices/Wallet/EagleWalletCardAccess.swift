import Combine
import Foundation

/// Observable Wallet access surface. It forwards the existing manager's
/// change publisher so CardView keeps its readiness-driven updates without
/// depending on the manager's type or native operations.
@MainActor
final class EagleWalletCardAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    let files: EagleWalletCardFileAccess
    private let sandboxReadiness: () -> Bool
    private let restartInterface: () -> Void

    var sandboxReady: Bool { sandboxReadiness() }

    init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        sandboxReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.files = files
        self.sandboxReadiness = sandboxReadiness
        self.restartInterface = restartInterface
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
            sandboxReadiness: { manager.sbxready },
            restartInterface: { manager.respring() }
        )
    }
}
