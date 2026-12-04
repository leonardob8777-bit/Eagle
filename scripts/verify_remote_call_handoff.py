#!/usr/bin/env python3
"""Check that a mutable native session can be taken by only one worker."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    source = r'''
import Foundation

final class RemoteCall {
    var mutableState = 0
}

final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private var success = 0

    func record(_ session: RemoteCall?) {
        guard let session else { return }
        lock.lock()
        success += 1
        session.mutableState += 1
        lock.unlock()
    }

    func verify(_ original: RemoteCall) {
        lock.lock()
        defer { lock.unlock() }
        precondition(success == 1 && original.mutableState == 1)
    }
}

@main struct Checks {
    static func main() {
        let original = RemoteCall()
        let handoff = EagleRemoteCallHandoff(original)
        let results = Results()
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            results.record(handoff.take())
        }
        results.verify(original)
        precondition(handoff.take() == nil)
        print("PASS: mutable RemoteCall handed to exactly one concurrent consumer")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-remote-handoff-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(source)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", str(fixture),
            str(root / app_source_path("EagleAdapters/Access/EagleRemoteCallHandoff.swift")),
            "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
