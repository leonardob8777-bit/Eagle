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

final class RemoteCall {
    let process: String
    init(_ process: String) { self.process = process }
}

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
        return process == "second" ? nil : RemoteCall(process)
    }

    func lastError() -> String? { "fake init error" }
}

@MainActor
final class Host: EagleRemoteCallDaemonHost {
    var fileopinprogress = false
    var dsready = true
    var rcSafetyLocked = false
    var sbProc: RemoteCall? = RemoteCall("SpringBoard")
    var rcrunning = false
    var rcLastError: String?

    func logmsg(_ message: String) { trace.append(message) }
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
        precondition(!host.rcrunning && store.dequeueDaemon() == nil)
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
        precondition(events.contains("remote call init failed on second: fake init error"))
        precondition(events.last == "remote call initialized on third")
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
            str(access / "EagleRemoteCallDaemonCoordinator.swift"),
            str(harness), "-o", str(binary),
        ],
        check=True,
        timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=10)
