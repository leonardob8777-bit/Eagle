#!/usr/bin/env python3
"""Exercise individual live-icon metadata reads with controlled sessions only."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation
import Synchronization

// Synchronization protects test observations only. Production getters retain
// their existing semantics; this fixture does not imply an atomic snapshot.
nonisolated struct Metadata: Sendable {
    var pid: Int32
    var extraThread: Bool
    var healthy: Bool
    var timedOut: Bool
    var error: String?
    var reads: [String] = []
}

nonisolated final class RemoteCall {
    private let state: Mutex<Metadata>

    init(_ metadata: Metadata) { state = Mutex(metadata) }

    func update(_ body: (inout Metadata) -> Void) {
        state.withLock { value in body(&value) }
    }
    func snapshot() -> Metadata { state.withLock { $0 } }

    var pid: Int32 {
        state.withLock { $0.reads.append("pid"); return $0.pid }
    }
    var creatingExtraThread: Bool {
        state.withLock { $0.reads.append("extra"); return $0.extraThread }
    }
    var isHealthy: Bool {
        state.withLock { $0.reads.append("health"); return $0.healthy }
    }
    var lastCallTimedOut: Bool {
        state.withLock { $0.reads.append("timeout"); return $0.timedOut }
    }
    var lastError: String? {
        state.withLock { $0.reads.append("error"); return $0.error }
    }
}

nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 {
    preconditionFailure("Session metadata performed native PID discovery")
}
nonisolated func eagle_apply_live_icon_shape(_ session: RemoteCall, _ shape: Int32) -> Int32 {
    preconditionFailure("Session metadata applied a native shape")
}
nonisolated func eagle_apply_live_icon_theme(
    _ session: RemoteCall, _ paths: [String: String], _ shape: Int32
) -> Int32 {
    preconditionFailure("Session metadata applied a native theme")
}

@main struct Checks {
    nonisolated static func main() {
        let provider: any EagleLiveIconAccess<RemoteCall> = EagleLiveIconServices.live
        let first = RemoteCall(Metadata(
            pid: Int32.min, extraThread: false, healthy: true, timedOut: false, error: nil
        ))
        let second = RemoteCall(Metadata(
            pid: Int32.max, extraThread: true, healthy: false, timedOut: true, error: "second session 🦅"
        ))
        precondition(first.snapshot().reads.isEmpty && second.snapshot().reads.isEmpty,
                     "Constructing a provider queried a session")
        var checks = 0

        func single(
            _ selected: RemoteCall, other: RemoteCall, field: String,
            check: (RemoteCall) -> Void
        ) {
            first.update { $0.reads = [] }
            second.update { $0.reads = [] }
            check(selected)
            precondition(selected.snapshot().reads == [field],
                         "Getter read extra fields, used a snapshot, or skipped its property")
            precondition(other.snapshot().reads.isEmpty, "Getter queried another session")
            checks += 1
        }

        for (selected, other) in [(first, second), (second, first)] {
            for value: Int32 in [Int32.min, -1, 0, 42, Int32.max] {
                selected.update { $0.pid = value }
                single(selected, other: other, field: "pid") {
                    precondition(provider.sessionPID(session: $0) == value, "Session PID was transformed")
                }
            }
            for value in [false, true] {
                selected.update { $0.extraThread = value }
                single(selected, other: other, field: "extra") {
                    precondition(provider.hasExtraThread(session: $0) == value)
                }
                selected.update { $0.healthy = value }
                single(selected, other: other, field: "health") {
                    precondition(provider.isHealthy(session: $0) == value)
                }
                selected.update { $0.timedOut = value }
                single(selected, other: other, field: "timeout") {
                    precondition(provider.didTimeOut(session: $0) == value)
                }
            }
            for value: String? in [nil, "", " \n ", "transport failure 秋 🦅", "é\u{301}"] {
                selected.update { $0.error = value }
                single(selected, other: other, field: "error") {
                    let actual = provider.lastError(session: $0)
                    precondition(actual == value && actual.map { Array($0.utf8) } == value.map { Array($0.utf8) },
                                 "Error was trimmed, defaulted or changed")
                }
            }
        }

        // Interleaving the same provider over distinct objects must not cache
        // an earlier object's metadata or coalesce repeated property reads.
        first.update {
            $0.pid = 17; $0.extraThread = false; $0.healthy = true
            $0.timedOut = false; $0.error = nil; $0.reads = []
        }
        second.update { $0.pid = -9; $0.reads = [] }
        precondition(provider.sessionPID(session: first) == 17)
        precondition(provider.sessionPID(session: second) == -9)
        first.update { $0.pid = 18 }
        precondition(provider.sessionPID(session: first) == 18)
        precondition(!provider.hasExtraThread(session: first))
        first.update { $0.extraThread = true }
        precondition(provider.hasExtraThread(session: first))
        precondition(provider.isHealthy(session: first))
        precondition(!provider.didTimeOut(session: first))
        precondition(provider.lastError(session: first) == nil)
        precondition(first.snapshot().reads == ["pid", "pid", "extra", "extra", "health", "timeout", "error"])
        precondition(second.snapshot().reads == ["pid"])
        checks += 1

        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            precondition(!Thread.isMainThread)
            let session = RemoteCall(Metadata(
                pid: 64, extraThread: true, healthy: false, timedOut: true, error: "BG exact"
            ))
            precondition(provider.sessionPID(session: session) == 64)
            precondition(provider.hasExtraThread(session: session))
            precondition(!provider.isHealthy(session: session))
            precondition(provider.didTimeOut(session: session))
            precondition(provider.lastError(session: session) == "BG exact")
            precondition(session.snapshot().reads == ["pid", "extra", "health", "timeout", "error"])
            completed.signal()
        }
        precondition(completed.wait(timeout: .now() + 5) == .success,
                     "Metadata acquired a dependency on the blocked main queue")
        checks += 1
        print("PASS: \(checks) metadata cases preserve per-session identity, signed PID, booleans and optional errors; individual/dynamic/repeated reads and background access, no native calls")
    }
}
'''


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        root / app_source_path("EagleCore/Access/EagleLiveIconAccess.swift"),
        root / app_source_path("EagleAdapters/Access/EagleDarkSwordLiveIconAccess.swift"),
        root / app_source_path("EagleServices/IconThemes/EagleLiveIconServices.swift"),
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-live-icon-metadata-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(FIXTURE)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *map(str, sources), str(source), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
