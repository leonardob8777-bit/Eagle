import Foundation

@MainActor
struct EagleAuraStudioAccess {
    nonisolated struct Session: @unchecked Sendable {
        fileprivate let process: RemoteCall

        var pid: Int32 { process.pid }
        var creatingExtraThread: Bool { process.creatingExtraThread }
        var lastError: String? { process.lastError }
        var isHealthy: Bool { process.isHealthy }
        var lastCallTimedOut: Bool { process.lastCallTimedOut }

        // The caller retains its existing exclusive operation and worker queue.
        func apply(
            operation: EagleAuraStudioOperation,
            step: EagleAuraStudioOperationStep,
            position: EagleGalleryPosition,
            positionSurface: Int32,
            red: Int32,
            green: Int32,
            blue: Int32,
            shadowPercent: Int32 = 100
        ) -> Int32 {
            autoreleasepool {
                eagle_configure_gallery_position(positionSurface, position.x, position.y)
                defer { eagle_configure_gallery_position(positionSurface, 0, 0) }
                eagle_configure_aura_shadow_intensity(positionSurface, shadowPercent)
                defer { eagle_configure_aura_shadow_intensity(positionSurface, 100) }
                return eagle_set_aura_studio(
                    process, red, green, blue, Int32(operation.nativeMode), step.flag
                )
            }
        }
    }

    let manager: EagleAccessManager

    nonisolated static func currentSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    func prepareFreshSession(completion: @escaping (Session?, String?) -> Void) {
        manager.prepareFreshRemoteCall(process: "SpringBoard", timeout: 20) { process, error in
            completion(process.map { Session(process: $0) }, error)
        }
    }

    func beginExclusive(label: String, session: Session) -> Bool {
        manager.beginExclusiveRemoteCall(label: label, expectedSession: session.process)
    }

    func endExclusive(label: String) {
        manager.endExclusiveRemoteCall(label: label)
    }

    func quarantine(reason: String) {
        manager.quarantineRemoteCall(reason: reason)
    }
}
