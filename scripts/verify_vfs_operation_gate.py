#!/usr/bin/env python3
"""Verify VFS entry reservations exclude concurrent callers and allow nested use."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    source = r'''
import Foundation

private final class Observation: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var maximum = 0
    private var completed = 0

    func enter() {
        lock.lock()
        active += 1
        maximum = max(maximum, active)
        lock.unlock()
    }

    func leave() {
        lock.lock()
        active -= 1
        completed += 1
        lock.unlock()
    }

    func verify() {
        lock.lock()
        defer { lock.unlock() }
        precondition(active == 0 && maximum == 1 && completed == 300,
                     "VFS callers overlapped or failed to finish")
    }
}

@main struct Checks {
    static func main() {
        let observation = Observation()
        DispatchQueue.concurrentPerform(iterations: 300) { _ in
            EagleVFSOperationGate.withLock {
                observation.enter()
                EagleVFSOperationGate.withLock {
                    Thread.sleep(forTimeInterval: 0.0002)
                }
                observation.leave()
            }
        }
        observation.verify()
        let before = EagleVFSOperationGate.mutationGeneration()
        EagleVFSOperationGate.withLock {}
        precondition(EagleVFSOperationGate.isUnchanged(since: before))
        EagleVFSOperationGate.withMutation {}
        precondition(!EagleVFSOperationGate.isUnchanged(since: before))
        print("PASS: concurrent VFS callers serialized, nested reservation completed and writes invalidated snapshots")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-vfs-gate-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(source)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", str(fixture),
            str(root / app_source_path("EagleCore/Access/EagleVFSOperationGate.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
