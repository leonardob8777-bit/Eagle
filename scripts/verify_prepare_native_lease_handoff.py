#!/usr/bin/env python3
"""Exercise the production Prepare lease selector with and without opt-in."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
protocol = (root / app_source_path("EagleCore/Access/EaglePrepareEngine.swift")).read_text()
coordinator = (root / app_source_path("EagleAdapters/Access/EaglePrepareRunCoordinator.swift")).read_text()
handoff = declaration(protocol, "nonisolated protocol EaglePrepareNativeLeaseHandoff")
finish = declaration(coordinator, "nonisolated private static func finishNativeLease(")
finish = finish.replace("private static", "static", 1)

fixture = '''import Foundation
nonisolated protocol EaglePrepareEngine: Sendable {}
/* HANDOFF */
nonisolated final class Counters: @unchecked Sendable {
    static let shared = Counters()
    private let lock = NSLock()
    private var fallbackCount = 0
    private var handoffCount = 0
    private var lastPublish = false
    func fallback() {
        lock.lock(); fallbackCount += 1; lock.unlock()
    }
    func handoff(_ publish: Bool) {
        lock.lock(); handoffCount += 1; lastPublish = publish; lock.unlock()
    }
    func snapshot() -> (Int, Int, Bool) {
        lock.lock(); defer { lock.unlock() }
        return (fallbackCount, handoffCount, lastPublish)
    }
}
nonisolated func eagle_rc_lease_finish_prepare(_ token: UInt64) -> Bool {
    Counters.shared.fallback()
    return token == 7
}
nonisolated struct Legacy: EaglePrepareEngine {}
nonisolated struct Persistent: EaglePrepareEngine, EaglePrepareNativeLeaseHandoff {
    func enterNative(underPrepareLease token: UInt64) -> Int32 { token == 11 ? 0 : -1 }
    func finishNativePrepareLease(
        _ token: UInt64, publishVerifiedPrimitive: Bool
    ) -> Bool {
        Counters.shared.handoff(publishVerifiedPrimitive)
        return token == 11 && publishVerifiedPrimitive
    }
}
nonisolated enum UnderTest {
/* FINISH */
}
@main struct Checks {
    static func main() {
        precondition(UnderTest.finishNativeLease(
            engine: Legacy(), token: 7, publishVerifiedPrimitive: true
        ))
        precondition(Counters.shared.snapshot().0 == 1)
        precondition(UnderTest.finishNativeLease(
            engine: Persistent(), token: 11, publishVerifiedPrimitive: true
        ))
        precondition(Counters.shared.snapshot().0 == 1)
        precondition(Counters.shared.snapshot().1 == 1)
        precondition(Counters.shared.snapshot().2)
        precondition(!UnderTest.finishNativeLease(
            engine: Persistent(), token: 11, publishVerifiedPrimitive: false
        ))
        precondition(Counters.shared.snapshot().0 == 1)
        precondition(Counters.shared.snapshot().1 == 2)
        precondition(!Counters.shared.snapshot().2)
        print("PASS: legacy lease unchanged; persistent engine owns publish and cleanup")
    }
}
'''.replace("/* HANDOFF */", handoff).replace("/* FINISH */", finish)
assert "handoff.enterNative(underPrepareLease: nativeLeaseToken)" in coordinator

with tempfile.TemporaryDirectory(prefix="eagle-prepare-lease-handoff-") as directory:
    source = Path(directory) / "fixture.swift"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-strict-concurrency=complete", "-warnings-as-errors", str(source),
        "-o", str(binary)
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=15)
