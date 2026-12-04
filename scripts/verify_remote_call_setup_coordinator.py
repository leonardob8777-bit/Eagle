#!/usr/bin/env python3
"""Exercise ordinary setup through the production facade with simulated transport."""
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
nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 {
    String(cString: name) == "Other" ? 84 : 42
}

nonisolated final class RemoteCall: Sendable {
    let isHealthy: Bool
    let pid: Int32
    let lastCallTimedOut = false
    let lastError: String? = nil
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let result: Int32
    init(healthy: Bool = true, pid: Int32 = 42, result: Int32 = 0) {
        isHealthy = healthy; self.pid = pid; self.result = result
    }
    func destroy() -> Int32 {
        precondition(!Thread.isMainThread)
        entered.signal(); proceed.wait(); finished.signal()
        return result
    }
}

// Only the simulated factory uses shared mutable state, protected by this lock.
nonisolated final class Plan: @unchecked Sendable {
    private let lock = NSLock()
    private var candidate: RemoteCall?
    private var calls: [String] = []
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    func configure(_ candidate: RemoteCall?) {
        lock.lock(); defer { lock.unlock() }
        self.candidate = candidate; calls = []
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
}
nonisolated struct EagleRemoteCallFactory {
    static let plan = Plan()
    func make(process: String, migbypass: Bool) -> RemoteCall? { Self.plan.make(process, migbypass) }
    func destroy(_ session: RemoteCall?) -> Int32 { session?.destroy() ?? 0 }
    func lastError() -> String? { "simulated init failure" }
}
final class Host: EagleRemoteCallSetupHost {
    let remoteSessions = EagleRemoteCallSessionStore()
    private let remoteSessionValidator = EagleRemoteCallSessionValidator()
    var fileopinprogress = false
    var dsready = true
    var rcSafetyLocked = false
    var rcSafetyReason: String?
    var rcLastError: String?
    var rcrunning = false
    var rcready = false
    func logmsg(_ message: String) {}
    func quarantineRemoteCall(reason: String) {
        remoteSessions.advanceGeneration()
        rcSafetyLocked = true; rcSafetyReason = reason
        rcLastError = reason; rcrunning = false; rcready = false
    }
'''
tests = r'''
}
func entered(_ signal: DispatchSemaphore) {
    precondition(signal.wait(timeout: .now() + 2) == .success, "Worker did not reach checkpoint")
}
func until(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
    precondition(condition(), "Main callback did not finish")
}
func runScenarios() {
    let plan = EagleRemoteCallFactory.plan
    // Each admission failure must complete synchronously without starting a worker.
    for gate in 0..<7 {
        let h = Host(); plan.configure(nil)
        switch gate {
        case 0: h.fileopinprogress = true
        case 1: UIApplication.shared.applicationState = .background
        case 2: h.dsready = false
        case 3: h.rcSafetyLocked = true; h.rcSafetyReason = "locked"
        case 4: h.rcrunning = true
        case 5: h.remoteSessions.beginFreshSession()
        default: precondition(h.remoteSessions.beginExclusiveCall(label: "test"))
        }
        var results: [Bool] = []
        h.rcinit(process: "SpringBoard") { results.append($0) }
        precondition(results == [false] && plan.snapshot().isEmpty)
        if gate == 3 { precondition(h.rcLastError == "locked") }
        UIApplication.shared.applicationState = .active
    }
    // A valid session is reused without native initialization or destruction.
    do {
        let h = Host(); let session = RemoteCall(); plan.configure(nil)
        h.sbProc = session; h.rcready = true
        var results: [Bool] = []
        h.rcinit(process: "SpringBoard") { results.append($0) }
        precondition(results == [true] && h.sbProc === session && plan.snapshot().isEmpty)
        precondition(session.entered.wait(timeout: .now()) == .timedOut)
    }
    // Incomplete, unhealthy and wrong-target sessions finish teardown before creation.
    // Cleanup failure retains the original object and locks retry.
    for state in 0..<3 {
        for cleanupResult: Int32 in [0, -1] {
            let h = Host(); let stale = RemoteCall(healthy: state != 1, result: cleanupResult)
            let process = state == 2 ? "Other" : "SpringBoard"
            let candidate = RemoteCall(pid: state == 2 ? 84 : 42); plan.configure(candidate)
            h.sbProc = stale; h.rcready = state != 0
            var results: [Bool] = []
            h.rcinit(process: process, migbypass: true) {
                precondition(Thread.isMainThread); results.append($0)
            }
            entered(stale.entered)
            precondition(plan.snapshot().isEmpty && h.rcrunning && results.isEmpty)
            stale.proceed.signal()
            until { !plan.snapshot().isEmpty || !results.isEmpty }
            if cleanupResult == 0 {
                entered(plan.entered); plan.proceed.signal()
                until { !results.isEmpty }
                precondition(results == [true] && h.remoteSessions.session === candidate && h.rcready && !h.rcrunning)
                precondition(plan.snapshot() == ["\(process):true"])
            } else {
                precondition(results == [false] && h.rcSafetyLocked && h.remoteSessions.session == nil)
                precondition(h.sbProc == nil && h.remoteSessions.quarantinedSessions.contains(where: { $0 === stale }))
                h.rcinit(process: "SpringBoard") { results.append($0) }
                precondition(results == [false, false] && plan.snapshot().isEmpty)
            }
        }
    }
    // Admission is checked again if the app backgrounds during repair.
    do {
        let h = Host(); let stale = RemoteCall(); plan.configure(RemoteCall())
        h.sbProc = stale
        var results: [Bool] = []
        h.rcinit(process: "SpringBoard") { results.append($0) }
        entered(stale.entered)
        UIApplication.shared.applicationState = .background
        stale.proceed.signal(); until { !results.isEmpty }
        precondition(results == [false] && plan.snapshot().isEmpty && !h.rcrunning)
        UIApplication.shared.applicationState = .active
    }
    // A late failed cleanup cannot overwrite a newer session, but must lock
    // native calls and retain the failed transport separately.
    do {
        let h = Host(); let stale = RemoteCall(result: -1); let replacement = RemoteCall()
        plan.configure(nil); h.sbProc = stale
        var results: [Bool] = []
        h.rcinit(process: "SpringBoard") { results.append($0) }
        entered(stale.entered)
        h.remoteSessions.advanceGeneration(); h.sbProc = replacement; h.rcready = true
        stale.proceed.signal(); until { !results.isEmpty }
        precondition(results == [false] && !h.rcrunning && !h.rcready && h.rcSafetyLocked)
        precondition(h.sbProc === replacement && h.remoteSessions.session === replacement)
        precondition(h.remoteSessions.quarantinedSessions.contains(where: { $0 === stale }))
        precondition(plan.snapshot().isEmpty)
    }
    // Failed, invalid, late and ownerless initialization all complete once.
    for mode in 0..<4 {
        var h: Host? = Host(); let store = h!.remoteSessions
        let candidate: RemoteCall? = mode == 0 ? nil : RemoteCall(healthy: mode != 1, result: -1)
        plan.configure(candidate)
        var results: [Bool] = []
        h!.rcinit(process: "SpringBoard") {
            precondition(Thread.isMainThread); results.append($0)
        }
        entered(plan.entered)
        let replacement = RemoteCall()
        if mode == 2 { store.advanceGeneration(); h!.sbProc = replacement; h!.rcready = true }
        if mode == 3 { h = nil }
        plan.proceed.signal(); until { !results.isEmpty }
        precondition(results == [false])
        if mode == 0 { precondition(h!.rcLastError == "simulated init failure" && !h!.rcrunning) }
        if mode == 1 { precondition(h!.rcSafetyLocked && !h!.rcready && store.session == nil) }
        if mode == 2 { precondition(h!.rcrunning && h!.rcready && store.session === replacement) }
        if let candidate {
            entered(candidate.entered); candidate.proceed.signal(); entered(candidate.finished)
            until { store.quarantinedSessions.contains(where: { $0 === candidate }) }
            if mode == 1 {
                precondition(store.session == nil && h!.sbProc == nil && h!.rcSafetyLocked)
            }
            if mode == 2 {
                precondition(h!.rcSafetyLocked && !h!.rcready && store.session === replacement)
            }
        }
    }
    print("PASS: setup admission, reuse, serialized repair, quarantine, rechecks and stale/ownerless completions")
}
MainActor.assumeIsolated { runScenarios() }
'''

with tempfile.TemporaryDirectory(prefix="eagle-remote-setup-") as directory:
    harness = Path(directory) / "main.swift"
    methods = "\n".join(block(marker) for marker in [
        "var sbProc: RemoteCall?", "private func remoteCallSessionIssue(", "func rcinit(process:",
    ])
    harness.write_text(prefix + methods + tests)
    binary = Path(directory) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-warnings-as-errors",
        str(access / "EagleRemoteCallSessionStore.swift"),
        str(access / "EagleRemoteCallHandoff.swift"),
        str(access / "EagleRemoteCallSessionValidator.swift"),
        str(access / "EagleRemoteCallSetupCoordinator.swift"), str(harness), "-o", str(binary),
    ], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=20)
