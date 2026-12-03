#!/usr/bin/env python3
"""Exercise the production manager's exclusive synchronous call and failed-session retention."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
access = root / app_source_path("EagleAdapters/Access")


def declaration(marker):
    start = manager.index(marker)
    cursor = manager.index("{", start) + 1
    depth = 1
    while depth:
        depth += (manager[cursor] == "{") - (manager[cursor] == "}")
        cursor += 1
    return manager[start:cursor]


methods = "\n".join(declaration(marker) for marker in (
    "var sbProc: RemoteCall?", "private var remoteCallAdmission:",
    "private func remoteCallSessionIssue(", "func quarantineRemoteCall(",
    "func retainFailedDetachedRemoteCall(", "func publishRemoteCallSafetyLock(",
    "func beginExclusiveRemoteCall(", "func endExclusiveRemoteCall(",
    "func rccall(name:",
))

harness = r'''
import Foundation

final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
}
nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { 42 }

nonisolated final class SessionState: @unchecked Sendable {
    private let lock = NSLock()
    private var healthy = true
    private var timedOut = false
    private var error: String?
    func snapshot() -> (Bool, Bool, String?) {
        lock.lock(); defer { lock.unlock() }
        return (healthy, timedOut, error)
    }
    func update(healthy: Bool, timedOut: Bool, error: String?) {
        lock.lock(); defer { lock.unlock() }
        self.healthy = healthy; self.timedOut = timedOut; self.error = error
    }
}
nonisolated final class RemoteCall: Sendable {
    let pid: Int32 = 42
    let state = SessionState()
    var isHealthy: Bool { state.snapshot().0 }
    var lastCallTimedOut: Bool { state.snapshot().1 }
    var lastError: String? { state.snapshot().2 }
}

@MainActor final class CallPlan {
    static let shared = CallPlan()
    var count = 0
    var nextResult: UInt64? = 73
    var unhealthy = false
    var timedOut = false
    var onCall: (() -> Void)?
    func reset() {
        count = 0; nextResult = 73; unhealthy = false; timedOut = false; onCall = nil
    }
}
nonisolated struct EagleRemoteCallFactory {
    @MainActor func call(session: RemoteCall, name: String, args: [UInt64], timeout: Int32) -> UInt64? {
        let plan = CallPlan.shared
        plan.count += 1
        plan.onCall?()
        if plan.unhealthy || plan.timedOut {
            session.state.update(
                healthy: !plan.unhealthy,
                timedOut: plan.timedOut,
                error: plan.timedOut ? "native timeout" : "native unhealthy"
            )
        }
        return plan.nextResult
    }
}

final class Host: EagleRemoteCallExclusiveHost, EagleRemoteCallSafetyHost {
    let remoteSessions = EagleRemoteCallSessionStore()
    private let remoteSessionValidator = EagleRemoteCallSessionValidator()
    private let remoteFactory = EagleRemoteCallFactory()
    private var remoteSafety = EagleRemoteCallSafetyState()
    var rcSafetyLocked: Bool { remoteSafety.isLocked }
    var rcSafetyReason: String? { remoteSafety.reason }
    var fileopinprogress = false
    var rcready = false
    var rcrunning = false
    var rcfailed = false
    var rcLastError: String?
    var messages: [String] = []
    func logmsg(_ message: String) { messages.append(message) }
''' + methods + r'''
}

func runScenarios() {
    let plan = CallPlan.shared
    do {
        let host = Host(), failed = RemoteCall()
        host.sbProc = failed; host.rcready = true
        host.retainFailedDetachedRemoteCall(failed, reason: "cleanup failed")
        precondition(host.rcSafetyLocked && host.rcSafetyReason == "cleanup failed")
        precondition(!host.rcready && host.rcfailed && host.sbProc == nil)
        precondition(host.remoteSessions.session == nil)
        precondition(host.remoteSessions.quarantinedSessions.contains(where: { $0 === failed }))
        host.remoteSessions.resetTransientLifecycle()
        precondition(host.remoteSessions.quarantinedSessions.contains(where: { $0 === failed }))
    }
    do {
        let host = Host(), session = RemoteCall()
        host.sbProc = session; host.rcready = true
        plan.reset()
        plan.onCall = {
            precondition(host.remoteSessions.nativeCallInFlight && host.rcrunning)
        }
        precondition(host.rccall(name: "getpid", args: [1], timeout: 100) == 73)
        precondition(plan.count == 1 && !host.remoteSessions.nativeCallInFlight)
        precondition(!host.rcrunning && host.rcready && !host.rcSafetyLocked)

        plan.nextResult = nil
        precondition(host.rccall(name: "missing") == 0)
        precondition(plan.count == 2 && !host.remoteSessions.nativeCallInFlight && !host.rcrunning)
        precondition(host.rcLastError == "RemoteCall symbol not found: missing")

        precondition(host.remoteSessions.beginExclusiveCall(label: "other"))
        precondition(host.rccall(name: "getpid") == 0 && plan.count == 2)
        precondition(host.remoteSessions.nativeCallLabel == "other")
        precondition(host.remoteSessions.endExclusiveCall(label: "other") == .finished)
    }
    for timedOut in [false, true] {
        let host = Host(), session = RemoteCall()
        host.sbProc = session; host.rcready = true
        plan.reset(); plan.nextResult = 0xCAFE
        plan.unhealthy = !timedOut; plan.timedOut = timedOut
        precondition(host.rccall(name: "native") == 0xCAFE, "Native return value changed")
        precondition(host.rcSafetyLocked && !host.rcready && host.rcfailed)
        precondition(host.rcSafetyReason == (timedOut ? "native timeout" : "native unhealthy"))
        precondition(!host.remoteSessions.nativeCallInFlight && !host.rcrunning)
        precondition(host.rccall(name: "again") == 0 && plan.count == 1)
    }
    print("PASS: manager retains detached failure, reserves synchronous calls, releases every path and locks unhealthy transport")
}
MainActor.assumeIsolated { runScenarios() }
'''

with tempfile.TemporaryDirectory(prefix="eagle-remote-manager-") as directory:
    source = Path(directory) / "main.swift"
    source.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallSafetyState.swift")),
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallSessionValidator.swift"),
        str(access / "EagleRemoteCallExclusiveCoordinator.swift"),
        str(access / "EagleRemoteCallSafetyCoordinator.swift"),
        str(source), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=15)
