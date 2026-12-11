#!/usr/bin/env python3
"""Verify one kernelcache operation owns XPF and the app cache pathname."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/funcs/fetchkcache.swift"


def main() -> None:
    source = SOURCE.read_text()
    gate = declaration(source, "nonisolated enum EagleKernelCacheOperation")
    callsites = (
        ("EagleSources/views/app/ContentView.swift", 1),
        ("EagleSources/views/app/settings/LaboratoryToolsView.swift", 3),
        ("EagleSources/views/new/EagleAccessView.swift", 1),
    )
    for relative, expected in callsites:
        actual = (ROOT / relative).read_text().count("EagleKernelCacheOperation.tryRun")
        assert actual == expected, (relative, actual, expected)

    fixture = r'''
import Foundation

/* ACTUAL_GATE */

@main struct Checks {
    static func main() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let first = EagleKernelCacheOperation.tryRun {
                entered.signal()
                release.wait()
                return 42
            }
            precondition(first == 42)
            finished.signal()
        }
        precondition(entered.wait(timeout: .now() + 3) == .success)
        let denied = EagleKernelCacheOperation.tryRun { 7 }
        precondition(denied == nil, "A second XPF/cache operation was admitted")
        release.signal()
        precondition(finished.wait(timeout: .now() + 3) == .success)
        precondition(EagleKernelCacheOperation.tryRun { 8 } == 8)
        print("PASS: concurrent kernelcache operation rejected; gate reopens after completion")
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-kcache-gate-") as directory:
        root = Path(directory)
        test = root / "Gate.swift"
        test.write_text(fixture.replace("/* ACTUAL_GATE */", gate))
        binary = root / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(test), "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
