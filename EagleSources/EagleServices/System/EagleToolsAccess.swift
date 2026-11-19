import Combine
import Foundation

/// Observable preparation and manager operations used by the tools screen.
final class EagleToolsAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let engineReady: () -> Bool
    private let sandboxReady: () -> Bool
    private let respring: () -> Void
    private let installPocketPosterHashes: () -> Bool
    private let issueSandboxToken: (String, String) -> String?

    var isEngineReady: Bool { engineReady() }
    var isSandboxReady: Bool { sandboxReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        engineReady: @escaping () -> Bool,
        sandboxReady: @escaping () -> Bool,
        respring: @escaping () -> Void,
        installPocketPosterHashes: @escaping () -> Bool,
        issueSandboxToken: @escaping (String, String) -> String?
    ) {
        self.objectWillChange = objectWillChange
        self.engineReady = engineReady
        self.sandboxReady = sandboxReady
        self.respring = respring
        self.installPocketPosterHashes = installPocketPosterHashes
        self.issueSandboxToken = issueSandboxToken
    }

    func requestRespring() { respring() }
    func preparePocketPosterHashes() -> Bool { installPocketPosterHashes() }
    func issueToken(extensionClass: String, path: String) -> String? {
        issueSandboxToken(extensionClass, path)
    }

    static func legacy(manager: EagleAccessManager) -> EagleToolsAccess {
        EagleToolsAccess(
            objectWillChange: manager.objectWillChange,
            engineReady: { manager.dsready },
            sandboxReady: { manager.sbxready },
            respring: { manager.respring() },
            installPocketPosterHashes: { manager.PPHelper() },
            issueSandboxToken: { manager.sbxissuetoken(extClass: $0, path: $1) }
        )
    }
}
