#!/usr/bin/env python3
"""Exercise cache requests with real bindings and a simulated C entry point."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation
import Synchronization

nonisolated struct State: Sendable {
    var calls: [Bool] = []
    var expectedQueue: DispatchQueue?
}
nonisolated let state = Mutex(State())

// The real XPC implementation is never compiled or called by this fixture.
nonisolated func EagleClearIconCache() {
    if let queue = state.withLock({ $0.expectedQueue }) {
        dispatchPrecondition(condition: .onQueue(queue))
    }
    state.withLock { $0.calls.append(Thread.isMainThread) }
}

nonisolated func requireSendable<Value: Sendable>(_ value: Value) {}

@main struct Checks {
    nonisolated static func main() {
        let provider: any EagleIconCacheAccess = EagleIconCacheServices.live
        requireSendable(provider)
        requireSendable(EagleSystemIconCacheAccess())
        precondition(state.withLock { $0.calls.isEmpty }, "Construction requested invalidation")
        precondition(Mirror(reflecting: EagleSystemIconCacheAccess()).children.isEmpty)
        for index in 1...3 {
            provider.requestInvalidation()
            precondition(state.withLock { $0.calls } == Array(repeating: true, count: index),
                         "A main-thread request was deferred, duplicated or moved")
        }
        let queue = DispatchQueue(label: "eagle.cache.fixture")
        state.withLock { $0 = State(expectedQueue: queue) }
        let done = DispatchSemaphore(value: 0)
        queue.async {
            precondition(!Thread.isMainThread)
            for index in 1...4 {
                provider.requestInvalidation()
                precondition(state.withLock { $0.calls } == Array(repeating: false, count: index),
                             "A background request was deferred, duplicated or moved")
            }
            done.signal()
        }
        precondition(done.wait(timeout: .now() + 5) == .success,
                     "A request introduced a main-queue dependency")
        precondition(state.withLock { $0.calls } == [false, false, false, false])
        print("PASS: lazy/stateless cache provider, three inline main and four same-queue background requests; C/XPC simulated")
    }
}
'''


def main():
    root = Path(__file__).resolve().parents[1]
    sources = [
        root / app_source_path("EagleCore/Access/EagleIconCacheAccess.swift"),
        root / app_source_path("EagleAdapters/Access/EagleSystemIconCacheAccess.swift"),
        root / app_source_path("EagleServices/IconThemes/EagleIconCacheServices.swift"),
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-icon-cache-access-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(FIXTURE)
        for name, flags in (("default", []), ("disabled-remote", ["-D", "DISABLE_REMOTECALL"])):
            binary = work / name
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
                "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
                *flags, *map(str, sources), str(source), "-o", str(binary),
            ], check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=30)
    print("PASS: cache access remains available with DISABLE_REMOTECALL; request delivery is not XPC reply confirmation")


if __name__ == "__main__":
    main()
