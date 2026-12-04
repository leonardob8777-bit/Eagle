#!/usr/bin/env python3
"""Exercise the production daemon coordinator with a fake transport."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
access = root / app_source_path("EagleAdapters/Access")
with tempfile.TemporaryDirectory(prefix="eagle-remote-daemon-") as directory:
    harness = Path(directory) / "Harness.swift"
    harness.write_text(
        r'''
import Foundation

nonisolated final class RemoteCall: Sendable {
    let process: String
    var pid: Int32 { process == "stale" ? 41 : 42 }
    let isHealthy = true
    let lastCallTimedOut = false
    let lastError: String? = nil
    init(_ process: String) { self.process = process }
}
nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 { 42 }

nonisolated final class Controls: @unchecked Sendable {
    let proceed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var entered = false
    private var blockedProcess: String?
    private var failedDestroyProcess: String?
    func configure(block: String?, failedDestroy: String?) {
        lock.lock(); defer { lock.unlock() }
        blockedProcess = block
        failedDestroyProcess = failedDestroy
        entered = false
    }
    func blocks(_ process: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return blockedProcess == process
    }
    func failsDestroy(_ process: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failedDestroyProcess == process
    }
    func markEntered() {
        lock.lock(); defer { lock.unlock() }
        entered = true
    }
    func didEnter() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return entered
    }
}
let controls = Controls()

final class Trace {
    private let lock = NSLock()
    private var events: [String] = []

    func append(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        events.append(event)
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

let trace = Trace()

struct EagleRemoteCallFactory {
    func wakeIfNeeded(session: RemoteCall, serviceName: String, framework: String?, process: String) {
        precondition(!Thread.isMainThread && session.process == "SpringBoard")
        precondition(serviceName == "service." + process && framework == "Framework")
        trace.append("wake " + process)
    }

    func make(process: String, migbypass: Bool) -> RemoteCall? {
        precondition(!Thread.isMainThread && migbypass == (process == "third"))
        trace.append("make " + process)
        if controls.blocks(process) {
            controls.markEntered()
            controls.proceed.wait()
        }
        return process == "second" ? nil : RemoteCall(process)
    }

    func lastError() -> String? { "fake init error" }

    func destroy(_ session: RemoteCall?) -> Int32 {
        if let session { trace.append("destroy " + session.process) }
        return session.map { controls.failsDestroy($0.process) ? -1 : 0 } ?? 0
    }
}

@MainActor
final class Host: EagleRemoteCallDaemonHost {
    var fileopinprogress = false
    var dsready = true
    var rcSafetyLocked = false
    var rcready = true
    var sbProc: RemoteCall? = RemoteCall("SpringBoard")
    var rcrunning = false
    var rcLastError: String?

    func logmsg(_ message: String) { trace.append(message) }
    func quarantineRemoteCall(reason: String) {
        rcSafetyLocked = true
        rcready = false
        rcrunning = false
        rcLastError = reason
    }
}

@main
struct Harness {
    @MainActor
    static func main() async throws {
        let host = Host()
        let store = EagleRemoteCallSessionStore()
        let coordinator = EagleRemoteCallDaemonCoordinator()

        func reject() {
            var completed = false
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "rejected", framework: nil, process: "rejected", migbypass: false,
                completion: { session in
                    precondition(Thread.isMainThread && session == nil)
                    completed = true
                }
            ), store: store, host: host)
            precondition(completed && !store.daemonRunning)
        }

        host.rcSafetyLocked = true
        reject()
        host.rcSafetyLocked = false
        store.beginFreshSession()
        reject()
        precondition(host.rcLastError == "A serialized RemoteCall operation is still running")
        store.endFreshSession()
        host.rcrunning = true
        reject()
        precondition(host.rcLastError == "Another RemoteCall operation is still running")
        host.rcrunning = false

        for process in ["first", "second", "third"] {
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service." + process, framework: "Framework",
                process: process, migbypass: process == "third",
                completion: { session in
                    precondition(!Thread.isMainThread)
                    precondition(session?.process == (process == "second" ? nil : process))
                    trace.append("callback " + process)
                }
            ), store: store, host: host)
        }

        precondition(store.daemonRunning && host.rcrunning)
        while store.daemonRunning {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(!host.rcrunning && store.dequeueDaemon() == nil,
                     "Daemon did not finish idle; events: \(trace.snapshot())")
        let events = trace.snapshot()
        let workerEvents = events.filter {
            $0.hasPrefix("wake ") || $0.hasPrefix("make ") || $0.hasPrefix("callback ")
        }
        precondition(workerEvents == [
            "wake first", "make first", "callback first",
            "wake second", "make second", "callback second",
            "wake third", "make third", "callback third",
        ], "Daemon workers or callbacks overlapped or reordered: \(events)")
        precondition(events.contains("queued remote call daemon session on second"))
        precondition(events.contains("queued remote call daemon session on third"))
        precondition(events.contains("remote call init failed on second: fake init error"),
                     "Missing nil-session report: \(events)")
        precondition(events.last == "remote call initialized on third", "Wrong final event: \(events)")

        do {
            let rejected = Host(), rejectedStore = EagleRemoteCallSessionStore()
            rejected.rcready = false
            var didFail = false
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.no-ready", framework: nil,
                process: "no-ready", migbypass: false,
                completion: { session in
                    precondition(Thread.isMainThread && session == nil)
                    didFail = true
                }
            ), store: rejectedStore, host: rejected)
            precondition(didFail && !rejectedStore.daemonRunning)
            rejected.rcready = true
            rejected.sbProc = RemoteCall("stale")
            didFail = false
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.stale", framework: nil,
                process: "stale", migbypass: false,
                completion: { session in
                    precondition(session == nil)
                    didFail = true
                }
            ), store: rejectedStore, host: rejected)
            precondition(didFail && !rejected.rcready && !rejectedStore.daemonRunning)
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.no-owner", framework: nil,
                process: "no-owner", migbypass: false, completion: nil
            ), store: rejectedStore, host: rejected)
            precondition(rejected.rcLastError == "Daemon RemoteCall requires a completion to own its session")
        }

        do {
            let lateHost = Host(), lateStore = EagleRemoteCallSessionStore()
            controls.configure(block: "late", failedDestroy: "late")
            var lateResult = false
            var queuedResult = false
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.late", framework: "Framework",
                process: "late", migbypass: false,
                completion: { session in
                    precondition(!Thread.isMainThread && session == nil)
                    lateResult = true
                }
            ), store: lateStore, host: lateHost)
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.queued", framework: "Framework",
                process: "queued", migbypass: false,
                completion: { session in
                    precondition(Thread.isMainThread && session == nil)
                    queuedResult = true
                }
            ), store: lateStore, host: lateHost)
            let deadline = Date().addingTimeInterval(2)
            while !controls.didEnter() && Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            precondition(Date() < deadline, "Native test call never entered")
            lateStore.advanceGeneration()
            lateHost.quarantineRemoteCall(reason: "background expired")
            controls.proceed.signal()
            while lateStore.daemonRunning && Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            precondition(!lateStore.daemonRunning && lateResult && queuedResult,
                         "Late or queued callback was lost")
            precondition(lateStore.session == nil &&
                         lateStore.quarantinedSessions.contains(where: { $0.process == "late" }))
            precondition(trace.snapshot().contains("destroy late"), "Late object was not cleaned")
            controls.configure(block: nil, failedDestroy: nil)
        }
        do {
            let changedHost = Host(), changedStore = EagleRemoteCallSessionStore()
            controls.configure(block: "changed", failedDestroy: nil)
            var changedResult = false
            coordinator.submit(EagleRemoteCallDaemonRequest(
                serviceName: "service.changed", framework: "Framework",
                process: "changed", migbypass: false,
                completion: { session in
                    precondition(!Thread.isMainThread && session == nil)
                    changedResult = true
                }
            ), store: changedStore, host: changedHost)
            let deadline = Date().addingTimeInterval(2)
            while !controls.didEnter() && Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            precondition(Date() < deadline)
            changedStore.advanceGeneration()
            controls.proceed.signal()
            while changedStore.daemonRunning && Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            precondition(changedResult && changedHost.rcSafetyLocked && !changedHost.rcrunning)
            precondition(changedStore.quarantinedSessions.isEmpty)
            precondition(trace.snapshot().contains("destroy changed"))
            controls.configure(block: nil, failedDestroy: nil)
        }
        print("PASS: daemon admission, FIFO worker callbacks, failure reporting and idle state")
    }
}
'''
    )
    binary = Path(directory) / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-warnings-as-errors",
            str(access / "EagleRemoteCallSessionStore.swift"),
            str(access / "EagleRemoteCallHandoff.swift"),
            str(access / "EagleRemoteCallSessionValidator.swift"),
            str(access / "EagleRemoteCallDaemonCoordinator.swift"),
            str(harness), "-o", str(binary),
        ],
        check=True,
        timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=10)
