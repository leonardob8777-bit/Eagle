#!/usr/bin/env python3
"""Run the production fresh-session facade/coordinator with a simulated transport.

The two real minimum-deadline scenarios take about eight seconds. No device or
native engine is used; semaphore checkpoints control teardown and creation.
"""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
access = root / app_source_path("EagleAdapters/Access")
source = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()


def block(marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


prefix = r'''
import Foundation
final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
}
nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { 42 }

nonisolated final class RemoteCall: Sendable {
    let isHealthy: Bool
    let pid: Int32 = 42
    let lastCallTimedOut = false
    let lastError: String? = nil
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let result: Int32
    init(healthy: Bool = true, result: Int32 = 0) {
        isHealthy = healthy; self.result = result
    }
    func destroy() -> Int32 {
        precondition(!Thread.isMainThread)
        entered.signal(); proceed.wait(); finished.signal()
        return result
    }
}
// Mutable simulated transport state is always accessed under this lock.
nonisolated final class Plan: @unchecked Sendable {
    private let lock = NSLock()
    private var candidate: RemoteCall?
    private var error: String?
    private var calls: [String] = []
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    func configure(_ candidate: RemoteCall?, error: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.candidate = candidate; self.error = error; calls = []
    }
    func make(_ process: String, _ migbypass: Bool) -> RemoteCall? {
        precondition(!Thread.isMainThread)
        lock.lock()
        calls.append("\(process):\(migbypass)")
        let result = candidate
        lock.unlock()
        entered.signal(); proceed.wait()
        return result
    }
    func snapshot() -> [String] {
        lock.lock(); defer { lock.unlock() }; return calls
    }
    func lastError() -> String? {
        lock.lock(); defer { lock.unlock() }; return error
    }
}
nonisolated struct EagleRemoteCallFactory {
    static let plan = Plan()
    func make(process: String, migbypass: Bool) -> RemoteCall? { Self.plan.make(process, migbypass) }
    func destroy(_ session: RemoteCall?) -> Int32 { session?.destroy() ?? 0 }
    func lastError() -> String? { Self.plan.lastError() }
}
final class Host: EagleRemoteCallFreshSessionHost, EagleRemoteCallSafetyHost {
    let remoteSessions = EagleRemoteCallSessionStore()
    private let remoteSessionValidator = EagleRemoteCallSessionValidator()
    var fileopinprogress = false
    var dsready = true
    private var remoteSafety = EagleRemoteCallSafetyState()
    var rcSafetyLocked: Bool { remoteSafety.isLocked }
    var rcSafetyReason: String? { remoteSafety.reason }
    var rcLastError: String?
    var rcrunning = false
    var rcready = false
    var rcfailed = false
    var messages: [String] = []
    func logmsg(_ message: String) { messages.append(message) }
'''
tests = r'''
}
func entered(_ signal: DispatchSemaphore) {
    precondition(signal.wait(timeout: .now() + 2) == .success, "Missing worker checkpoint")
}
func drain(_ seconds: TimeInterval = 0.03) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}
func until(_ condition: () -> Bool, timeout: TimeInterval = 2) {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if condition() { return }
        drain(0.005)
    } while Date() < deadline
    preconditionFailure("Missing callback/checkpoint")
}
func rejectRetry(_ h: Host) {
    precondition(h.rcSafetyLocked, "Safety lock must precede the completion callback")
    var count = 0
    h.prepareFreshRemoteCall(process: "SpringBoard") { session, error in
        precondition(Thread.isMainThread && session == nil && error == h.rcSafetyReason)
        count += 1
    }
    precondition(count == 1)
}
func runScenarios() {
    let plan = EagleRemoteCallFactory.plan
    // Initial admission never starts native work or consumes the stored session.
    for gate in 0..<7 {
        let h = Host(); let previous = RemoteCall(); h.sbProc = previous; plan.configure(nil)
        switch gate {
        case 0: h.dsready = false
        case 1: UIApplication.shared.applicationState = .background
        case 2: h.quarantineRemoteCall(reason: "already locked")
        case 3: h.fileopinprogress = true
        case 4: h.rcrunning = true
        case 5: h.remoteSessions.beginFreshSession()
        default: precondition(h.remoteSessions.beginExclusiveCall(label: "test"))
        }
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard") { session, error in
            precondition(Thread.isMainThread && session == nil && error != nil)
            callbacks += 1
        }
        precondition(callbacks == 1 && plan.snapshot().isEmpty && h.remoteSessions.session === previous)
        precondition(previous.entered.wait(timeout: .now()) == .timedOut)
        UIApplication.shared.applicationState = .active
    }
    // A fresh request always replaces even a healthy session, after teardown.
    var successes: [(Host, () -> Int)] = []
    for hasPrevious in [false, true] {
        let h = Host(); let candidate = RemoteCall(); plan.configure(candidate)
        let previous = hasPrevious ? RemoteCall() : nil
        h.sbProc = previous; h.rcready = hasPrevious
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", migbypass: true, timeout: 0) { session, error in
            precondition(Thread.isMainThread && session === candidate && error == nil)
            precondition(h.rcready && !h.rcrunning && !h.rcfailed && !h.remoteSessions.freshSessionInFlight)
            callbacks += 1
        }
        precondition(h.rcrunning && !h.rcready && h.remoteSessions.freshSessionInFlight)
        if let previous {
            entered(previous.entered)
            precondition(plan.snapshot().isEmpty && callbacks == 0)
            previous.proceed.signal()
        }
        until { !plan.snapshot().isEmpty }; entered(plan.entered)
        precondition(h.remoteSessions.session == nil && callbacks == 0)
        plan.proceed.signal(); until { callbacks == 1 }
        precondition(plan.snapshot() == ["SpringBoard:true"] && h.remoteSessions.session === candidate)
        successes.append((h, { callbacks }))
    }
    // A failed teardown retains the previous object and blocks reentrant retry.
    do {
        let h = Host(); let previous = RemoteCall(result: -1); h.sbProc = previous
        plan.configure(RemoteCall()); var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(session == nil && error == "Previous remote session cleanup failed")
            rejectRetry(h); callbacks += 1
        }
        entered(previous.entered); previous.proceed.signal(); until { callbacks == 1 }
        precondition(h.remoteSessions.session == nil && h.sbProc == nil)
        precondition(h.remoteSessions.quarantinedSessions.contains(where: { $0 === previous }))
        precondition(plan.snapshot().isEmpty)
        precondition(h.rcfailed && !h.rcrunning && !h.remoteSessions.freshSessionInFlight)
    }
    // A bad candidate is never installed; its teardown is separate from failure reporting.
    do {
        let h = Host(); let candidate = RemoteCall(healthy: false, result: -1); plan.configure(candidate)
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(session == nil && error == "SpringBoard RemoteCall is unhealthy")
            rejectRetry(h); callbacks += 1
        }
        until { !plan.snapshot().isEmpty }; entered(plan.entered); plan.proceed.signal()
        until { callbacks == 1 }; entered(candidate.entered)
        precondition(h.remoteSessions.session == nil && h.rcfailed)
        candidate.proceed.signal(); entered(candidate.finished)
        until { h.remoteSessions.quarantinedSessions.contains(where: { $0 === candidate }) }
        precondition(h.remoteSessions.session == nil && h.sbProc == nil)
    }
    // Native failure keeps its diagnostic, with the existing fallback for nil/empty errors.
    for detail: String? in [nil, "", "simulated failure"] {
        let h = Host(); plan.configure(nil, error: detail); var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            let expected = detail?.isEmpty == false ? detail : "Fresh RemoteCall initialization failed on SpringBoard"
            precondition(session == nil && error == expected && h.rcLastError == expected)
            callbacks += 1
        }
        until { !plan.snapshot().isEmpty }; entered(plan.entered); plan.proceed.signal()
        until { callbacks == 1 }
        precondition(!h.rcSafetyLocked && h.rcfailed && !h.rcrunning && !h.remoteSessions.freshSessionInFlight)
    }
    // A generation change during either worker preserves the replacement state.
    for duringCleanup in [true, false] {
        let h = Host(); let previous = RemoteCall(); let candidate = RemoteCall()
        if duringCleanup { h.sbProc = previous }
        plan.configure(candidate); var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { _, _ in callbacks += 1 }
        if duringCleanup { entered(previous.entered) }
        else { until { !plan.snapshot().isEmpty }; entered(plan.entered) }
        let replacement = RemoteCall()
        h.remoteSessions.advanceGeneration(); h.sbProc = replacement; h.rcready = true
        if duringCleanup { previous.proceed.signal(); entered(previous.finished); drain() }
        else {
            plan.proceed.signal()
            until { candidate.entered.wait(timeout: .now()) == .success }
            candidate.proceed.signal(); entered(candidate.finished)
        }
        precondition(callbacks == 0 && h.rcrunning && h.rcready && h.remoteSessions.session === replacement)
        if duringCleanup { precondition(plan.snapshot().isEmpty) }
    }
    // Generation invalidation cannot discard a failed native teardown.
    do {
        let h = Host(); let previous = RemoteCall(result: -1)
        let replacement = RemoteCall(); plan.configure(RemoteCall())
        h.sbProc = previous
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(session == nil && error == "Previous remote session cleanup failed")
            callbacks += 1
        }
        entered(previous.entered)
        h.remoteSessions.advanceGeneration(); h.sbProc = replacement; h.rcready = true
        previous.proceed.signal(); entered(previous.finished)
        until { callbacks == 1 }
        precondition(h.rcSafetyLocked && !h.rcready && !h.rcrunning)
        precondition(h.remoteSessions.session === replacement)
        precondition(h.remoteSessions.quarantinedSessions.contains(where: { $0 === previous }))
        precondition(plan.snapshot().isEmpty)
    }
    // A candidate discarded after generation invalidation may also fail
    // teardown; it must never become a published SpringBoard session.
    do {
        let h = Host(); let candidate = RemoteCall(result: -1)
        let replacement = RemoteCall(); plan.configure(candidate)
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(session == nil && error == "Discarded remote session cleanup failed")
            callbacks += 1
        }
        until { !plan.snapshot().isEmpty }; entered(plan.entered)
        h.remoteSessions.advanceGeneration(); h.sbProc = replacement; h.rcready = true
        plan.proceed.signal()
        until { candidate.entered.wait(timeout: .now()) == .success }
        candidate.proceed.signal(); entered(candidate.finished)
        until { callbacks == 1 }
        precondition(h.rcSafetyLocked && !h.rcready)
        precondition(h.remoteSessions.session === replacement)
        precondition(h.remoteSessions.quarantinedSessions.contains(where: { $0 === candidate }))
    }
    // The real four-second minimum applies during both cleanup and creation.
    // Timeout callbacks cannot retry; late work cannot complete twice or start more work.
    for duringCleanup in [true, false] {
        let h = Host(); let previous = RemoteCall(); let candidate = RemoteCall()
        if duringCleanup { h.sbProc = previous }
        plan.configure(candidate); var callbacks = 0; let started = Date()
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(Thread.isMainThread && session == nil)
            precondition(error == "Fresh SpringBoard session timed out after 4 seconds")
            precondition(Date().timeIntervalSince(started) >= 3.9, "Minimum deadline was shortened")
            rejectRetry(h); callbacks += 1
        }
        if duringCleanup { entered(previous.entered) }
        else { until { !plan.snapshot().isEmpty }; entered(plan.entered) }
        until({ callbacks == 1 }, timeout: 6)
        precondition(!h.rcrunning && !h.rcready && h.rcfailed && !h.remoteSessions.freshSessionInFlight)
        if duringCleanup {
            previous.proceed.signal(); entered(previous.finished); drain()
            precondition(plan.snapshot().isEmpty)
        } else {
            plan.proceed.signal()
            until { candidate.entered.wait(timeout: .now()) == .success }
            candidate.proceed.signal(); entered(candidate.finished); drain()
            precondition(plan.snapshot() == ["SpringBoard:false"])
        }
        precondition(callbacks == 1 && h.remoteSessions.session == nil && h.rcSafetyLocked)
    }
    // A native teardown failure arriving after the deadline must remain
    // retained under quarantine. Dropping the final reference would run the
    // Objective-C deallocator, which attempts teardown again.
    do {
        let h = Host(); let previous = RemoteCall(result: -1)
        h.sbProc = previous; plan.configure(RemoteCall())
        var callbacks = 0
        h.prepareFreshRemoteCall(process: "SpringBoard", timeout: 0) { session, error in
            precondition(session == nil && error == "Fresh SpringBoard session timed out after 4 seconds")
            rejectRetry(h); callbacks += 1
        }
        entered(previous.entered)
        until({ callbacks == 1 }, timeout: 6)
        precondition(h.remoteSessions.session == nil && h.rcSafetyLocked)
        previous.proceed.signal(); entered(previous.finished)
        until { h.remoteSessions.quarantinedSessions.contains(where: { $0 === previous }) }
        precondition(h.remoteSessions.session == nil && h.sbProc == nil)
        precondition(callbacks == 1 && plan.snapshot().isEmpty)
        precondition(!h.rcready && !h.rcrunning && h.rcSafetyLocked)
    }
    for (h, callbackCount) in successes {
        precondition(callbackCount() == 1 && h.rcready && !h.rcSafetyLocked,
                     "Completed preparations must ignore their later deadline")
    }
    print("PASS: fresh admission, serialized replacement, validation, reentrant retry lock, generation cancellation and real deadlines")
}
MainActor.assumeIsolated { runScenarios() }
'''

with tempfile.TemporaryDirectory(prefix="eagle-remote-fresh-") as directory:
    harness = Path(directory) / "main.swift"
    methods = "\n".join(block(marker) for marker in [
        "private var remoteCallAdmission:", "var sbProc: RemoteCall?",
        "private func remoteCallSessionIssue(", "func prepareFreshRemoteCall(",
        "func quarantineRemoteCall(", "func publishRemoteCallSafetyLock(",
    ])
    harness.write_text(prefix + methods + tests)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallAdmission.swift")),
        str(root / app_source_path("EagleCore/Access/EagleRemoteCallSafetyState.swift")),
        str(access / "EagleRemoteCallSafetyCoordinator.swift"),
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallHandoff.swift"),
        str(access / "EagleRemoteCallSessionValidator.swift"),
        str(access / "EagleRemoteCallFreshSessionCoordinator.swift"),
        str(harness), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=25)
