import Foundation

@MainActor
struct EagleHomeAppearanceAccess {
    nonisolated struct Session: @unchecked Sendable {
        fileprivate let process: RemoteCall

        var pid: Int32 { process.pid }
        var creatingExtraThread: Bool { process.creatingExtraThread }
        var isHealthy: Bool { process.isHealthy }
        var lastCallTimedOut: Bool { process.lastCallTimedOut }
        var lastError: String? { process.lastError }

        func applyIconNeon(
            style: Int32, palette: Int32, intensity: Int32,
            red: Int32, green: Int32, blue: Int32,
            shadowPercent: Int32? = nil
        ) -> Int32 {
            autoreleasepool {
                if intensity > 0, let shadowPercent {
                    return eagle_set_home_icon_neon_with_shadow(
                        process, style, palette, shadowPercent, red, green, blue
                    )
                }
                return eagle_set_home_icon_neon(process, style, palette, intensity, red, green, blue)
            }
        }

        func applyLabelColor(red: Int32, green: Int32, blue: Int32, enabled: Bool) -> Int32 {
            autoreleasepool {
                eagle_set_home_label_color(process, red, green, blue, enabled ? 1 : 0)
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
