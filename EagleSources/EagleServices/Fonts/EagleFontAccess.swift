import Combine
import Foundation

/// Observable access boundary for the existing font overwrite screen.
@MainActor
final class EagleFontAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let ready: () -> Bool
    private let overwrite: (_ target: String, _ source: String) -> Bool
    private let log: (String) -> Void
    private let respring: () -> Void

    var isReady: Bool { ready() }

    init(
        objectWillChange: ObservableObjectPublisher,
        ready: @escaping () -> Bool,
        overwrite: @escaping (_ target: String, _ source: String) -> Bool,
        log: @escaping (String) -> Void,
        respring: @escaping () -> Void
    ) {
        self.objectWillChange = objectWillChange
        self.ready = ready
        self.overwrite = overwrite
        self.log = log
        self.respring = respring
    }

    func write(target: String, source: String) -> Bool {
        overwrite(target, source)
    }

    func record(_ message: String) {
        log(message)
    }

    func requestRespring() {
        respring()
    }

    static func legacy(manager: EagleAccessManager) -> EagleFontAccess {
        EagleFontAccess(
            objectWillChange: manager.objectWillChange,
            ready: { manager.vfsready },
            overwrite: { target, source in
                manager.vfsoverwritefromlocalpath(target: target, source: source)
            },
            log: { manager.logmsg($0) },
            respring: { manager.respring() }
        )
    }
}
