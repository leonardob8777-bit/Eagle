import Combine
import Foundation

/// Observable preparation and manager operations used by the tools screen.
final class EagleToolsAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let engineReady: () -> Bool
    private let sandboxReady: () -> Bool
    private let processAddress: () -> UInt64
    private let taskAddress: () -> UInt64
    private let aslrAvailable: () -> Bool
    private let readASLRState: () -> Bool?
    private let toggleASLR: () -> Bool?
    private let respring: () -> Void
    private let installPocketPosterHashes: () -> Bool
    private let issueSandboxToken: (String, String) -> String?

    var isEngineReady: Bool { engineReady() }
    var isSandboxReady: Bool { sandboxReady() }
    var isASLRAvailable: Bool { engineReady() && aslrAvailable() }
    func currentASLRState() -> Bool? {
        guard isASLRAvailable else { return nil }
        return readASLRState()
    }
    func requestASLRToggle() -> Bool? {
        guard isASLRAvailable else { return nil }
        return toggleASLR()
    }
    var currentProcessAddress: UInt64? {
        guard engineReady() else { return nil }
        let address = processAddress()
        return address == 0 ? nil : address
    }
    var currentTaskAddress: UInt64? {
        guard engineReady() else { return nil }
        let address = taskAddress()
        return address == 0 ? nil : address
    }

    init(
        objectWillChange: ObservableObjectPublisher,
        engineReady: @escaping () -> Bool,
        sandboxReady: @escaping () -> Bool,
        processAddress: @escaping () -> UInt64,
        taskAddress: @escaping () -> UInt64,
        aslrAvailable: @escaping () -> Bool,
        readASLRState: @escaping () -> Bool?,
        toggleASLR: @escaping () -> Bool?,
        respring: @escaping () -> Void,
        installPocketPosterHashes: @escaping () -> Bool,
        issueSandboxToken: @escaping (String, String) -> String?
    ) {
        self.objectWillChange = objectWillChange
        self.engineReady = engineReady
        self.sandboxReady = sandboxReady
        self.processAddress = processAddress
        self.taskAddress = taskAddress
        self.aslrAvailable = aslrAvailable
        self.readASLRState = readASLRState
        self.toggleASLR = toggleASLR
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
            processAddress: { manager.currentProcessAddress() },
            taskAddress: { manager.currentTaskAddress() },
            aslrAvailable: { manager.isASLRAvailable },
            readASLRState: { manager.readASLRState() },
            toggleASLR: { manager.toggleASLR() },
            respring: { manager.respring() },
            installPocketPosterHashes: { manager.PPHelper() },
            issueSandboxToken: { manager.sbxissuetoken(extClass: $0, path: $1) }
        )
    }
}
