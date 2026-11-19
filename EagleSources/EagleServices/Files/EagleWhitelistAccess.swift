import Combine
import Foundation

/// Observable access for the existing MobileIdentityData whitelist tool.
@MainActor
final class EagleWhitelistAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let vfsReady: () -> Bool
    private let vfsOverwrite: (_ path: String, _ data: Data) -> Bool

    var isSandboxReady: Bool { sandboxReady() }
    var isVFSReady: Bool { vfsReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        vfsReady: @escaping () -> Bool,
        vfsOverwrite: @escaping (_ path: String, _ data: Data) -> Bool
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.vfsReady = vfsReady
        self.vfsOverwrite = vfsOverwrite
    }

    func overwriteWithVFS(path: String, data: Data) -> Bool {
        vfsOverwrite(path, data)
    }

    static func legacy(manager: EagleAccessManager) -> EagleWhitelistAccess {
        EagleWhitelistAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            vfsReady: { manager.vfsready },
            vfsOverwrite: { path, data in
                manager.vfsoverwritewithdata(target: path, data: data)
            }
        )
    }
}
