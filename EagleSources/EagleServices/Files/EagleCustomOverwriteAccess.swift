import Combine
import Foundation

/// Observable access and logging boundary for the existing Custom Overwrite tool.
@MainActor
final class EagleCustomOverwriteAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let log: (String) -> Void
    private let overwrite: (_ target: String, _ source: String) -> Bool

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        overwrite: @escaping (_ target: String, _ source: String) -> Bool
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.log = log
        self.overwrite = overwrite
    }

    func record(_ message: String) { log(message) }

    func write(target: String, source: String) -> Bool {
        overwrite(target, source)
    }

    static func legacy(manager: EagleAccessManager) -> EagleCustomOverwriteAccess {
        EagleCustomOverwriteAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.vfsready },
            log: { manager.logmsg($0) },
            overwrite: { target, source in
                manager.vfsoverwritefromlocalpath(target: target, source: source)
            }
        )
    }
}
