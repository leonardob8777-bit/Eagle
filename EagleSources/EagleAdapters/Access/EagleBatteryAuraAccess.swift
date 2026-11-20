import Darwin
import Foundation

@MainActor
struct EagleBatteryAuraAccess {
    nonisolated struct Session: @unchecked Sendable {
        fileprivate let process: RemoteCall

        var pid: Int32 { process.pid }
        var creatingExtraThread: Bool { process.creatingExtraThread }

        func isAlive(targetPID: Int32) -> Bool {
            let probeResult = targetPID > 0 ? Darwin.kill(targetPID, 0) : -1
            let probeError = errno
            return targetPID > 0 && (probeResult == 0 || probeError == EPERM)
        }

        func apply(red: Int32, green: Int32, blue: Int32, style: Int32) -> Int32 {
            autoreleasepool {
                eagle_set_battery_aura(process, red, green, blue, style)
            }
        }
    }

    let manager: EagleAccessManager

    var hasSession: Bool { manager.sbProc != nil }

    func currentSession() -> Session? {
        manager.sbProc.map { Session(process: $0) }
    }

    func prepareSession(completion: @escaping (Bool) -> Void) {
        manager.rcinit(process: "SpringBoard", completion: completion)
    }
}
