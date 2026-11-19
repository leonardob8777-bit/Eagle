import Combine
import Foundation

/// Observable access for the existing dirtyZero full-file operation.
final class EagleDirtyZeroAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let vfsReady: () -> Bool
    private let zeroPage: (String, Bool) -> Bool
    private let respring: () -> Void

    var isVFSReady: Bool { vfsReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        vfsReady: @escaping () -> Bool,
        zeroPage: @escaping (String, Bool) -> Bool,
        respring: @escaping () -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.vfsReady = vfsReady
        self.zeroPage = zeroPage
        self.respring = respring
    }

    func zero(at path: String, fullFile: Bool) -> Bool {
        zeroPage(path, fullFile)
    }

    func requestRespring() {
        respring()
    }

    static func legacy(manager: EagleAccessManager) -> EagleDirtyZeroAccess {
        EagleDirtyZeroAccess(
            objectWillChange: manager.objectWillChange,
            vfsReady: { manager.vfsready },
            zeroPage: { manager.vfszeropage(at: $0, dumb: $1) },
            respring: { manager.respring() }
        )
    }
}
