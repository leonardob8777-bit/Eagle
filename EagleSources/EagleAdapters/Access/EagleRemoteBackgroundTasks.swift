import UIKit

struct EagleRemoteBackgroundTask {
    fileprivate let identifier: UIBackgroundTaskIdentifier
}

/// The UIKit boundary for the time reservation used by remote operations.
@MainActor
struct EagleRemoteBackgroundTasks {
    func begin(expiration: @escaping @MainActor @Sendable () -> Void) -> EagleRemoteBackgroundTask? {
        let identifier = UIApplication.shared.beginBackgroundTask(
            withName: "EagleRemoteOperation", expirationHandler: expiration
        )
        guard identifier != .invalid else { return nil }
        return EagleRemoteBackgroundTask(identifier: identifier)
    }

    func end(_ task: EagleRemoteBackgroundTask) {
        UIApplication.shared.endBackgroundTask(task.identifier)
    }
}
