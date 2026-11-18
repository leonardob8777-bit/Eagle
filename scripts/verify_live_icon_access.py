#!/usr/bin/env python3
"""Check live-icon adapter arguments and raw results with simulated native calls."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation
import Synchronization

nonisolated final class RemoteCall {
    let pid: Int32 = 42
    let creatingExtraThread = true
    let isHealthy = true
    let lastCallTimedOut = false
    let lastError: String? = nil
}

nonisolated enum Event: Equatable, Sendable {
    case pid(String)
    case shape(ObjectIdentifier, Int32)
    case theme(ObjectIdentifier, [String: String], Int32)
}

nonisolated struct FixtureState: Sendable {
    var events: [Event] = []
    var result: Int32 = 0
    var pid: Int32 = 0
}

nonisolated let state = Mutex(FixtureState())

nonisolated func find_process_pid(_ name: UnsafePointer<CChar>) -> Int32 {
    let copied = String(cString: name)
    return state.withLock {
        $0.events.append(.pid(copied))
        return $0.pid
    }
}

nonisolated func eagle_apply_live_icon_shape(_ session: RemoteCall, _ shape: Int32) -> Int32 {
    state.withLock {
        $0.events.append(.shape(ObjectIdentifier(session), shape))
        return $0.result
    }
}

nonisolated func eagle_apply_live_icon_theme(
    _ session: RemoteCall, _ paths: [String: String], _ shape: Int32
) -> Int32 {
    state.withLock {
        $0.events.append(.theme(ObjectIdentifier(session), paths, shape))
        return $0.result
    }
}

nonisolated func arrange(result: Int32 = 0, pid: Int32 = 0) {
    state.withLock { $0 = FixtureState(result: result, pid: pid) }
}

nonisolated func requireSendable<Value: Sendable>(_ value: Value) {}

// A second provider compiles through the same primary-associated-type
// interface without knowing RemoteCall or the current native implementation.
nonisolated struct StringSessionProvider: EagleLiveIconAccess {
    typealias Session = String

    func currentSpringBoardPID() -> Int32 { 19 }
    func sessionPID(session: String) -> Int32 { Int32(session.utf8.count) }
    func hasExtraThread(session: String) -> Bool { !session.isEmpty }
    func isHealthy(session: String) -> Bool { session.contains("session") }
    func didTimeOut(session: String) -> Bool { false }
    func lastError(session: String) -> String? { nil }
    func applyShape(session: String, shape: Int32) -> Int {
        session.utf8.count + Int(shape)
    }
    func applyTheme(session: String, paths: [String: String], shape: Int32) -> Int {
        session.utf8.count + paths.count + Int(shape)
    }
}

@main struct Checks {
    nonisolated static func main() {
        let provider: any EagleLiveIconAccess<RemoteCall> = EagleLiveIconServices.live
        requireSendable(provider)
        requireSendable(EagleDarkSwordLiveIconAccess())
        precondition(state.withLock { $0.events.isEmpty }, "Constructing a provider executed native work")
        precondition(Mirror(reflecting: EagleDarkSwordLiveIconAccess()).children.isEmpty,
                     "The stateless native adapter acquired stored state")

        for pid: Int32 in [Int32.min, -1, 0, 42, Int32.max] {
            arrange(pid: pid)
            precondition(provider.currentSpringBoardPID() == pid, "PID was clamped or reinterpreted")
            precondition(state.withLock { $0.events } == [.pid("SpringBoard")])
        }

        let first = RemoteCall()
        let second = RemoteCall()
        let paths = [
            "org.eagle.fixture": "/simulated/Icon.png",
            "org.eagle.Águila🦅": "/simulated/Álbum 🦅/icon file 秋.png",
            "org.eagle.empty": "",
        ]
        var shapeCases = 0
        var themeCases = 0
        for session in [first, second] {
            for shape: Int32 in [Int32.min, -1, 0, 1, 2, Int32.max] {
                for result: Int32 in [Int32.min, -1, 0, 47, Int32.max] {
                    arrange(result: result)
                    precondition(provider.applyShape(session: session, shape: shape) == Int(result),
                                 "Shape result was clamped or lost signed bits")
                    precondition(state.withLock { $0.events } == [.shape(ObjectIdentifier(session), shape)],
                                 "Shape changed its session, raw value or call count")
                    shapeCases += 1

                    arrange(result: result)
                    precondition(provider.applyTheme(session: session, paths: paths, shape: shape) == Int(result),
                                 "Theme result was clamped or lost signed bits")
                    precondition(state.withLock { $0.events } == [.theme(ObjectIdentifier(session), paths, shape)],
                                 "Theme changed its session, mapping, raw value or call count")
                    themeCases += 1
                }
            }
        }
        arrange(result: -7)
        precondition(provider.applyTheme(session: first, paths: [:], shape: 0) == -7)
        precondition(state.withLock { $0.events } == [.theme(ObjectIdentifier(first), [:], 0)])
        themeCases += 1

        let alternate: any EagleLiveIconAccess<String> = StringSessionProvider()
        requireSendable(alternate)
        let textSession = "different session 🦅"
        precondition(alternate.currentSpringBoardPID() == 19)
        precondition(alternate.sessionPID(session: textSession) == Int32(textSession.utf8.count))
        precondition(alternate.hasExtraThread(session: textSession))
        precondition(alternate.isHealthy(session: textSession))
        precondition(!alternate.didTimeOut(session: textSession))
        precondition(alternate.lastError(session: textSession) == nil)
        precondition(alternate.applyShape(session: textSession, shape: -2) == textSession.utf8.count - 2)
        precondition(alternate.applyTheme(session: textSession, paths: paths, shape: 3)
                     == textSession.utf8.count + paths.count + 3)

        // Only the Sendable provider crosses to GCD. The controlled session is
        // created on that queue; no annotation bypasses its isolation rules.
        arrange(result: 23)
        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            precondition(!Thread.isMainThread)
            let backgroundSession = RemoteCall()
            precondition(provider.applyShape(session: backgroundSession, shape: Int32.max) == 23)
            precondition(state.withLock { $0.events } == [
                .shape(ObjectIdentifier(backgroundSession), Int32.max),
            ])
            completed.signal()
        }
        precondition(completed.wait(timeout: .now() + 5) == .success,
                     "The provider added a main-queue dependency")
        print("PASS: 5 raw PID, \(shapeCases) shape and \(themeCases) theme cases; exact session/mapping/results, alternate Session and Sendable provider on GCD; native calls simulated")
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
    with tempfile.TemporaryDirectory(prefix="eagle-live-icon-access-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.swift"
        fixture.write_text(FIXTURE)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            *map(str, sources), str(fixture), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
