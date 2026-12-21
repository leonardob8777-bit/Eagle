import Combine
import Foundation

/// A Card inventory and its file operations belong to one provider session.
/// Readiness alone cannot identify a replaced provider with the same flags.
struct EagleWalletCardProviderIdentity: Equatable, Sendable {
    let identifier: String
    let generation: UUID
}

/// Observable Wallet access surface. Inventory, files and identifier are fixed
/// for this instance; selecting a different provider requires a new access
/// instance. A provider that can list cards must not implicitly enable Apply
/// or Restore. The supplied publisher forwards readiness updates.
@MainActor
final class EagleWalletCardAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    let files: EagleWalletCardFileAccess
    let scanCards: @Sendable () -> EagleWalletCardScanResult
    /// Optional read-only preflight for one selected artwork file. Legacy
    /// DarkSword access keeps its existing readiness gate.
    let canOverwriteArtwork: (@Sendable (String) -> Bool)?
    let providerIdentifier: String
    private let discoveryReadiness: () -> Bool
    private let mutationReadiness: () -> Bool
    private let restartInterface: () -> Void
    private let backupLocation: (String) -> String
    private let refreshAccessProbe: (() -> Void)?
    private let canRefreshProbe: () -> Bool
    private var providerGeneration = UUID()

    var providerIdentity: EagleWalletCardProviderIdentity {
        EagleWalletCardProviderIdentity(
            identifier: providerIdentifier, generation: providerGeneration
        )
    }

    var canDiscover: Bool { discoveryReadiness() }
    // Editing also needs discovery of the exact current card. A write-only
    // transport must never expose Apply or Restore through this surface.
    var canMutate: Bool { canDiscover && mutationReadiness() }

    /// Existing callers use this as their mutation gate. Keep it equivalent
    /// to the old sandbox gate while views move to named capabilities.
    var sandboxReady: Bool { canMutate }

    func backupPath(for target: String) -> String { backupLocation(target) }

    /// The legacy route has no separate probe. A file provider may refresh its
    /// exact Wallet access after the user changes its carrier.
    func refreshProbeIfNeeded() {
        guard canRefreshProbe() else { return }
        if !canDiscover { refreshAccessProbe?() }
    }

    /// Explicit retry can recheck write access without clearing a readable
    /// Card inventory whenever a gallery is merely opened.
    func refreshProbe() {
        guard canRefreshProbe() else { return }
        refreshAccessProbe?()
    }

    func admitsDiscovery(_ identity: EagleWalletCardProviderIdentity?) -> Bool {
        guard let identity else { return false }
        return canDiscover && providerIdentity == identity
    }

    func admitsMutation(_ identity: EagleWalletCardProviderIdentity?) -> Bool {
        guard let identity else { return false }
        return canMutate && providerIdentity == identity
    }

    init(
        objectWillChange: ObservableObjectPublisher,
        files: EagleWalletCardFileAccess,
        discoveryReadiness: @escaping () -> Bool,
        mutationReadiness: @escaping () -> Bool,
        restartInterface: @escaping () -> Void,
        providerIdentifier: String = "darksword",
        backupLocation: @escaping (String) -> String = { $0 + ".backup" },
        refreshAccessProbe: (() -> Void)? = nil,
        canRefreshProbe: @escaping () -> Bool = { true },
        canOverwriteArtwork: (@Sendable (String) -> Bool)? = nil,
        scanCards: @escaping @Sendable () -> EagleWalletCardScanResult = {
            EagleWalletCardDiscovery().scanDetailed()
        }
    ) {
        self.objectWillChange = objectWillChange
        self.files = files
        self.scanCards = scanCards
        self.canOverwriteArtwork = canOverwriteArtwork
        self.providerIdentifier = providerIdentifier
        self.discoveryReadiness = discoveryReadiness
        self.mutationReadiness = mutationReadiness
        self.restartInterface = restartInterface
        self.backupLocation = backupLocation
        self.refreshAccessProbe = refreshAccessProbe
        self.canRefreshProbe = canRefreshProbe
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

    /// Renew only this provider's session. It invalidates in-flight scans and
    /// selections without changing its reader, files or DarkSword readiness.
    func invalidateProviderSession() {
        objectWillChange.send()
        providerGeneration = UUID()
    }
}

extension EagleWalletCardAccess {
    static let live: EagleWalletCardAccess = eagleWalletCardLiveAccess()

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
