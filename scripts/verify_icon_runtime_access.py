#!/usr/bin/env python3
"""Exercise icon runtime forwarding with controlled managers and sessions only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    fixture = r'''
import Foundation

nonisolated final class RemoteCall {
    let name: String
    init(_ name: String) { self.name = name }
}

nonisolated enum Event: Equatable {
    case history(String)
    case logger(String)
}

@MainActor enum Trace {
    static var events: [Event] = []
}

@MainActor final class FixtureLogger {
    var messages: [String] = []
    func log(_ message: String) {
        Trace.events.append(.logger(message))
        messages.append(message)
    }
}

@MainActor let globallogger = FixtureLogger()

@MainActor final class EagleAccessManager {
    static var sharedAccesses = 0
    private static var singleton: EagleAccessManager?
    static var shared: EagleAccessManager {
        sharedAccesses += 1
        if let singleton { return singleton }
        let manager = EagleAccessManager("shared")
        singleton = manager
        return manager
    }

    struct Preparation {
        let process: String
        let timeout: TimeInterval
        let migbypass: Bool
    }

    let name: String
    var prepared = false
    var selectedEngine = "darksword"
    var sandboxReady = false
    var preparedReads = 0
    var sandboxReads = 0
    var dsready: Bool {
        preparedReads += 1
        return prepared
    }
    var hasPreparedRemoteCallBackend: Bool { dsready && selectedEngine == "darksword" }
    var sbxready: Bool {
        sandboxReads += 1
        return sandboxReady
    }
    var log = "" {
        didSet { Trace.events.append(.history(name)) }
    }
    var quarantines: [String] = []
    var begins: [(String, RemoteCall)] = []
    var ends: [String] = []
    var beginResult = false
    var preparations: [Preparation] = []
    var pending: [(RemoteCall?, String?) -> Void] = []
    var deliverImmediately = true
    var returnedSession: RemoteCall?
    var returnedError: String?

    init(_ name: String) { self.name = name }

    func quarantineRemoteCall(reason: String) { quarantines.append(reason) }
    func beginExclusiveRemoteCall(label: String, expectedSession: RemoteCall) -> Bool {
        begins.append((label, expectedSession))
        return beginResult
    }
    func endExclusiveRemoteCall(label: String) { ends.append(label) }
    func prepareFreshRemoteCall(
        process: String, migbypass: Bool = false, timeout: TimeInterval = 12,
        completion: @escaping (RemoteCall?, String?) -> Void
    ) {
        preparations.append(Preparation(process: process, timeout: timeout, migbypass: migbypass))
        if deliverImmediately { completion(returnedSession, returnedError) }
        else { pending.append(completion) }
    }
}

@main struct Checks {
    @MainActor static func main() {
        let first = EagleAccessManager("first")
        let second = EagleAccessManager("second")
        let access = EagleIconRuntimeServices.legacy(manager: first)
        let other = EagleIconRuntimeServices.legacy(manager: second)
        precondition(EagleAccessManager.sharedAccesses == 0)
        precondition(first.preparedReads == 0 && first.sandboxReads == 0)
        precondition(second.preparedReads == 0 && second.sandboxReads == 0)
        precondition(first.preparations.isEmpty && second.preparations.isEmpty)
        precondition(!access.isPrepared && !access.isSandboxReady)
        first.prepared = true
        first.sandboxReady = true
        precondition(access.isPrepared && access.isSandboxReady)
        precondition(!other.isPrepared && !other.isSandboxReady)
        first.prepared = false
        second.sandboxReady = true
        precondition(!access.isPrepared && other.isSandboxReady)
        precondition(first.preparedReads == 3 && first.sandboxReads == 2)
        first.prepared = true
        first.selectedEngine = "lara"
        precondition(!access.isPrepared && access.isSandboxReady,
                     "Lara file readiness must not announce a live icon transport")
        first.selectedEngine = "darksword"
        precondition(access.isPrepared)
        first.prepared = false

        let firstSession = RemoteCall("first-session")
        let secondSession = RemoteCall("second-session")
        let label = "Live Icons 🦅 exact label"
        precondition(!access.beginExclusive(label: label, expectedSession: firstSession))
        first.beginResult = true
        precondition(access.beginExclusive(label: label, expectedSession: secondSession))
        precondition(first.begins.count == 2)
        precondition(first.begins[0].0 == label && first.begins[0].1 === firstSession)
        precondition(first.begins[1].0 == label && first.begins[1].1 === secondSession)
        precondition(second.begins.isEmpty)
        access.endExclusive(label: label)
        access.endExclusive(label: "stale-label")
        precondition(first.ends == [label, "stale-label"] && second.ends.isEmpty)
        let reason = "Transport became unhealthy\n秋 🦅"
        access.quarantine(reason: reason)
        precondition(first.quarantines == [reason] && second.quarantines.isEmpty)

        first.returnedSession = firstSession
        first.returnedError = " exact error with whitespace \n"
        var synchronousCalls = 0
        access.prepareSession(process: "SpringBoard", timeout: 20) { session, error in
            synchronousCalls += 1
            precondition(session === firstSession && error == " exact error with whitespace \n")
        }
        precondition(synchronousCalls == 1, "The forwarding layer added a queue hop")
        precondition(first.preparations.count == 1)
        precondition(first.preparations[0].process == "SpringBoard")
        precondition(first.preparations[0].timeout == 20 && !first.preparations[0].migbypass)
        first.returnedSession = nil
        first.returnedError = nil
        access.prepareSession(process: "nil-result", timeout: 0.125) { session, error in
            synchronousCalls += 1
            precondition(session == nil && error == nil)
        }
        precondition(synchronousCalls == 2)
        precondition(first.preparations[1].process == "nil-result")
        precondition(first.preparations[1].timeout == 0.125 && !first.preparations[1].migbypass)

        first.deliverImmediately = false
        var deferredCalls = 0
        access.prepareSession(process: "deferred process", timeout: 31.75) { session, error in
            deferredCalls += 1
            precondition(session === secondSession && error == "deferred result")
        }
        precondition(deferredCalls == 0 && first.pending.count == 1)
        precondition(first.preparations[2].process == "deferred process")
        precondition(first.preparations[2].timeout == 31.75 && !first.preparations[2].migbypass)
        let callback = first.pending.removeFirst()
        callback(secondSession, "deferred result")
        precondition(deferredCalls == 1 && first.pending.isEmpty)
        precondition(second.preparations.isEmpty)

        // The caller owns its one main-queue hop. This callback must append
        // inline, without replacing the history's raw append with trimming.
        let message = String(repeating: "秋🦅", count: 40_000)
        precondition(message.utf8.count > 256 * 1024)
        first.log = "preserve prior history\n"
        Trace.events = []
        globallogger.messages = []
        access.record(message)
        precondition(first.log == "preserve prior history\n" + message + "\n")
        precondition(second.log.isEmpty)
        precondition(globallogger.messages == [message])
        precondition(Trace.events == [.history("first"), .logger(message)])
        Trace.events = []
        access.record("")
        precondition(first.log == "preserve prior history\n" + message + "\n\n")
        precondition(globallogger.messages == [message, ""])
        precondition(Trace.events == [.history("first"), .logger("")])
        precondition(EagleAccessManager.sharedAccesses == 0)

        weak var retainedManager: EagleAccessManager?
        var retainingAccess: EagleIconRuntimeAccess?
        do {
            let transient = EagleAccessManager("retained")
            retainedManager = transient
            retainingAccess = EagleIconRuntimeServices.legacy(manager: transient)
        }
        precondition(retainedManager != nil)
        withExtendedLifetime(retainingAccess) {}
        retainingAccess = nil
        precondition(retainedManager == nil, "The supplied manager outlived its access object")

        let live = EagleIconRuntimeServices.live
        precondition(EagleAccessManager.sharedAccesses == 1)
        precondition(EagleIconRuntimeServices.live === live)
        precondition(EagleAccessManager.sharedAccesses == 1)
        let shared = EagleAccessManager.shared
        precondition(shared.preparedReads == 0 && shared.sandboxReads == 0)
        precondition(shared.preparations.isEmpty && shared.begins.isEmpty && shared.log.isEmpty)
        shared.prepared = true
        shared.sandboxReady = true
        precondition(live.isPrepared && live.isSandboxReady)
        Trace.events = []
        live.record("live exact message")
        precondition(shared.log == "live exact message\n")
        precondition(Trace.events == [.history("shared"), .logger("live exact message")])
        precondition(first.quarantines == [reason] && second.quarantines.isEmpty)

        print("PASS: dynamic icon readiness, exact session/lifecycle forwarding, synchronous and deferred completion, isolated managers and lazy live composition; inline Unicode diagnostics preserve order and untrimmed history")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-icon-runtime-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeAccess.swift")),
            str(root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeServices.swift")),
            str(source), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
