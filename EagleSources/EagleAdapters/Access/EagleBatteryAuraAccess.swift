import Darwin
import Foundation

@MainActor
struct EagleBatteryAuraAccess {
    nonisolated struct Session: @unchecked Sendable {
        fileprivate let process: RemoteCall

        var pid: Int32 { process.pid }
        var creatingExtraThread: Bool { process.creatingExtraThread }
        var lastError: String? { process.lastError }
        var isHealthy: Bool { process.isHealthy }
        var lastCallTimedOut: Bool { process.lastCallTimedOut }

        func isAlive(targetPID: Int32) -> Bool {
            let probeResult = targetPID > 0 ? Darwin.kill(targetPID, 0) : -1
            let probeError = errno
            return targetPID > 0 && (probeResult == 0 || probeError == EPERM)
        }

        func apply(red: Int32, green: Int32, blue: Int32, style: Int32, shadowPercent: Int32) -> Int32 {
            autoreleasepool {
                eagle_configure_aura_shadow_intensity(2, shadowPercent)
                defer { eagle_configure_aura_shadow_intensity(2, 100) }
                return eagle_set_battery_aura_direct(process, red, green, blue, style)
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
