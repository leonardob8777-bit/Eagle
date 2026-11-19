#!/usr/bin/env python3
"""Check icon quarantine actor handoff with real facade sources and a fake manager."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation
import Combine
import Synchronization

nonisolated final class RemoteCall {}
nonisolated enum Event: Equatable, Sendable {
    case caller(String, Bool)
    case manager(String, Bool)
    case delivered(String, Bool)
    case marker(String, Bool)
}
nonisolated let events = Mutex<[Event]>([])

final class FixtureLogger {
    func log(_ message: String) { preconditionFailure("Quarantine touched the logger") }
}
let globallogger = FixtureLogger()

// Match the manager's manual main-thread handoff. The production coordinator
// is replaced by a recorded effect, so this never creates a native session.
@MainActor protocol SafetyHost: AnyObject {
    func deliverQuarantine(_ reason: String)
}
final class EagleAccessManager: ObservableObject {
    static let shared = EagleAccessManager()
    var dsready = false
    var sbxready = false
    var log = ""

    func deliverQuarantine(_ reason: String) {
        events.withLock { $0.append(.delivered(reason, Thread.isMainThread)) }
    }
    func quarantineRemoteCall(reason: String) {
        events.withLock { $0.append(.manager(reason, Thread.isMainThread)) }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.quarantineRemoteCall(reason: reason)
            }
            return
        }
        deliverQuarantine(reason)
    }
    func beginExclusiveRemoteCall(label: String, expectedSession: RemoteCall) -> Bool {
        preconditionFailure("Quarantine reserved a session")
    }
    func endExclusiveRemoteCall(label: String) {
        preconditionFailure("Quarantine released a session")
    }
    func prepareFreshRemoteCall(
        process: String, migbypass: Bool = false, timeout: TimeInterval = 12,
        completion: @escaping (RemoteCall?, String?) -> Void
    ) {
        preconditionFailure("Quarantine prepared a session")
    }
}
extension EagleAccessManager: SafetyHost {}

@main struct Checks {
    @MainActor static func main() async {
        let manager = EagleAccessManager()
        let runtime = EagleIconRuntimeServices.legacy(manager: manager)
        precondition(events.withLock { $0.isEmpty }, "Constructing the facade delivered quarantine")

        let mainReason = "inline main 🦅"
        runtime.quarantine(reason: mainReason)
        precondition(events.withLock { $0 } == [
            .manager(mainReason, true), .delivered(mainReason, true),
        ], "Main-thread quarantine acquired a queue hop or changed its reason")

        for reason in ["SpringBoard restarted", "unhealthy\ntransport 秋 🦅", ""] {
            events.withLock { $0 = [] }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                // Hold main only until the background caller has enqueued
                // both the request and the marker. Otherwise main could run
                // the first hop before the marker is enqueued, hiding a second.
                let enqueued = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInitiated).async {
                    precondition(!Thread.isMainThread)
                    precondition(events.withLock { $0.isEmpty }, "Delivery occurred before the request")
                    events.withLock { $0.append(.caller(reason, Thread.isMainThread)) }
                    runtime.quarantine(reason: reason)
                    DispatchQueue.main.async {
                        events.withLock { $0.append(.marker(reason, Thread.isMainThread)) }
                        precondition(events.withLock { $0 } == [
                            .caller(reason, false), .manager(reason, true),
                            .delivered(reason, true), .marker(reason, true),
                        ], "Quarantine changed arguments, ran off main, or added a second queue hop")
                        continuation.resume()
                    }
                    enqueued.signal()
                }
                precondition(enqueued.wait(timeout: .now() + 3) == .success,
                             "Background quarantine blocked waiting for main")
                precondition(events.withLock { $0 } == [.caller(reason, false)],
                             "Quarantine delivered before the main queue was released")
            }
        }
        print("PASS: inline main quarantine and three exact background reasons; delivery precedes the next main marker with one total handoff")
    }
}
'''

NEGATIVE_CALLER = r'''
import Foundation

nonisolated func forbiddenBackgroundRecord(_ runtime: EagleIconRuntimeAccess) {
    DispatchQueue.global().async {
        runtime.record("must remain MainActor-isolated")
    }
}
'''


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeAccess.swift"),
        root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeServices.swift"),
    ]
    features = [
        "DisableOutwardActorInference", "InferSendableFromCaptures",
        "GlobalActorIsolatedTypesUsability", "MemberImportVisibility",
        "InferIsolatedConformances", "NonisolatedNonsendingByDefault",
    ]
    common = [
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-parse-as-library", "-warnings-as-errors",
        *[argument for feature in features for argument in ("-enable-upcoming-feature", feature)],
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-icon-runtime-background-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(FIXTURE)
        negative = work / "ForbiddenRecord.swift"
        negative.write_text(NEGATIVE_CALLER)
        for profile, flags in (("Xcode", []), ("strict", ["-strict-concurrency=complete"])):
            binary = work / profile
            command = [*common, *flags, *map(str, sources), str(fixture), "-o", str(binary)]
            compiled = subprocess.run(command, capture_output=True, text=True, timeout=55)
            assert compiled.returncode == 0, compiled.stdout + compiled.stderr
            assert not compiled.stderr, "Unexpected compiler diagnostics: " + compiled.stderr
            subprocess.run([str(binary)], check=True, timeout=30)
        # Quarantine is callable from background work; record still requires
        # the main actor. Compile this forbidden caller and require that error.
        rejected = subprocess.run([
            *common, "-strict-concurrency=complete", *map(str, sources),
            str(fixture), str(negative), "-o", str(work / "rejected"),
        ], capture_output=True, text=True, timeout=55)
        assert rejected.returncode != 0, "Background record unexpectedly lost actor isolation"
        assert "main actor-isolated instance method 'record" in rejected.stderr, rejected.stderr
        assert "ActorIsolatedCall" in rejected.stderr, rejected.stderr
    print("PASS: Xcode and complete concurrency profiles compile without warnings; background record remains rejected; manager/session operations simulated")


if __name__ == "__main__":
    main()
