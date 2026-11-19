#!/usr/bin/env python3
"""Exercise icon write composition with supplied managers and simulated writes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def main():
    root = Path(__file__).resolve().parents[1]
    fixture = r'''
import Foundation

nonisolated struct WriteCall: Equatable {
    let path: String
    let data: Data
    let fallback: Bool
}

@MainActor final class EagleAccessManager {
    static var sharedAccesses = 0
    static var singleton: EagleAccessManager?
    static var shared: EagleAccessManager {
        sharedAccesses += 1
        if let singleton { return singleton }
        let manager = EagleAccessManager()
        singleton = manager
        return manager
    }

    var calls: [WriteCall] = []
    var result = (ok: true, message: "simulated write")

    func lara_overwritefile(
        target: String, data: Data, fallback_vfs: Bool = true
    ) -> (ok: Bool, message: String) {
        calls.append(WriteCall(path: target, data: data, fallback: fallback_vfs))
        return result
    }
}

@main struct Checks {
    @MainActor static func main() {
        let first = EagleAccessManager()
        let second = EagleAccessManager()
        let firstAccess = EagleIconFileServices.legacy(manager: first)
        let secondAccess = EagleIconFileServices.legacy(manager: second)
        precondition(EagleAccessManager.sharedAccesses == 0 && EagleAccessManager.singleton == nil,
                     "Constructing an injected writer consulted the singleton")
        precondition(first.calls.isEmpty && second.calls.isEmpty,
                     "Constructing a writer performed a write")

        let samples: [(String, Data, Bool, String)] = [
            ("/simulated/Álbum 🦅/icon file.png", Data("café 秋 🦅".utf8), true, "ok (sbx)"),
            ("/simulated/empty.png", Data(), true, ""),
            ("/simulated/binary.png", Data([0, 255, 1, 0, 127]), false,
             "sbx failed, vfs overwrite failed"),
            ("/simulated/denied.png", Data(), false, ""),
        ]
        for (path, data, ok, message) in samples {
            first.result = (ok, message)
            let actual = firstAccess.write(path: path, data: data)
            precondition(actual.ok == ok && actual.message == message,
                         "The manager's write result changed")
            precondition(first.calls.last == WriteCall(path: path, data: data, fallback: true),
                         "Target, bytes or default VFS fallback changed")
            precondition(second.calls.isEmpty && EagleAccessManager.sharedAccesses == 0,
                         "A supplied manager was replaced or another manager was used")
        }
        precondition(first.calls.count == samples.count)

        second.result = (false, "second manager only")
        let secondData = Data([9, 8, 7])
        let secondResult = secondAccess.write(path: "/simulated/second.png", data: secondData)
        precondition(!secondResult.ok && secondResult.message == "second manager only")
        precondition(second.calls == [WriteCall(path: "/simulated/second.png", data: secondData, fallback: true)])
        precondition(first.calls.count == samples.count && EagleAccessManager.sharedAccesses == 0,
                     "Independent access instances shared their managers")

        let live = EagleIconFileServices.live
        precondition(EagleAccessManager.sharedAccesses == 1)
        guard let shared = EagleAccessManager.singleton else { preconditionFailure("Missing live manager") }
        precondition(shared.calls.isEmpty, "The live composition wrote before invocation")
        _ = EagleIconFileServices.live
        precondition(EagleAccessManager.sharedAccesses == 1, "The live composition recreated its manager")
        shared.result = (true, "live exact response")
        let liveData = Data("live fixture".utf8)
        let liveResult = live.write(path: "/simulated/live.png", data: liveData)
        precondition(liveResult.ok && liveResult.message == "live exact response")
        precondition(shared.calls == [WriteCall(path: "/simulated/live.png", data: liveData, fallback: true)])
        precondition(first.calls.count == samples.count && second.calls.count == 1)
        shared.result = (false, "live retry rejected")
        let rejected = live.write(path: "/simulated/live.png", data: Data())
        precondition(!rejected.ok && rejected.message == "live retry rejected")
        precondition(shared.calls.last == WriteCall(path: "/simulated/live.png", data: Data(), fallback: true))
        precondition(shared.calls.count == 2 && EagleAccessManager.sharedAccesses == 1)

        print("PASS: isolated icon writers, exact paths/bytes/results, default VFS fallback and lazy singleton composition; native writes simulated")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-icon-file-access-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(root / app_source_path("EagleAdapters/IconThemes/EagleIconFileAccess.swift")),
            str(root / app_source_path("EagleServices/Files/EagleIconFileServices.swift")),
            str(source), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
