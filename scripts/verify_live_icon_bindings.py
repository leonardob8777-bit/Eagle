#!/usr/bin/env python3
"""Verify the live-icon native boundary and preserve the complete feature caller."""
from pathlib import Path
import subprocess


def verify_live_icon_migration(root):
    path = "lara/classes/tweaks/darkboard/IconThemeManager.swift"
    previous = subprocess.check_output(["git", "show", "b8fff85:" + path], cwd=root, text=True)
    field = "    private let runtime = EagleIconRuntimeServices.live\n"
    assert previous.count(field) == 1
    expected = previous.replace(field, field + "    private let liveIcons = EagleLiveIconServices.live\n", 1)
    for old, new in (
        ('"SpringBoard".withCString { find_process_pid($0) }', "self.liveIcons.currentSpringBoardPID()"),
        ("Int(eagle_apply_live_icon_shape(process, shape))", "self.liveIcons.applyShape(session: process, shape: shape)"),
        ("Int(eagle_apply_live_icon_theme(process, iconPaths, shape))", "self.liveIcons.applyTheme(session: process, paths: iconPaths, shape: shape)"),
    ):
        assert expected.count(old) == 2, old
        expected = expected.replace(old, new)
    current = (root / path).read_text()
    assert current == expected, "Live-icon guards, call/read order, queues, state or other feature behavior changed"
    assert "eagle_apply_live_icon" not in current and "find_process_pid" not in current

    contract = (root / "lara/EagleCore/Access/EagleLiveIconAccess.swift").read_text()
    assert contract == '''import Foundation

/// Callers own session verification, admission and serialized native execution.
nonisolated protocol EagleLiveIconAccess<Session>: Sendable {
    associatedtype Session

    func currentSpringBoardPID() -> Int32
    func applyShape(session: Session, shape: Int32) -> Int
    func applyTheme(session: Session, paths: [String: String], shape: Int32) -> Int
}
''', "The live-icon interface gained native session or UI dependencies"
    adapter = (root / "lara/EagleAdapters/Access/EagleDarkSwordLiveIconAccess.swift").read_text()
    assert adapter == '''#if !DISABLE_REMOTECALL
/// Stateless bindings for the existing live-icon operations. Admission and
/// exclusive ownership remain with the caller and its runtime manager.
nonisolated struct EagleDarkSwordLiveIconAccess: EagleLiveIconAccess {
    typealias Session = RemoteCall

    func currentSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    func applyShape(session: RemoteCall, shape: Int32) -> Int {
        Int(eagle_apply_live_icon_shape(session, shape))
    }

    func applyTheme(session: RemoteCall, paths: [String: String], shape: Int32) -> Int {
        Int(eagle_apply_live_icon_theme(session, paths, shape))
    }
}
#endif
''', "Native arguments, return conversion, isolation or execution changed"
    service = (root / "lara/EagleServices/IconThemes/EagleLiveIconServices.swift").read_text()
    assert service == '''#if !DISABLE_REMOTECALL
/// App selection of the current live-icon adapter; constructing it runs no operation.
nonisolated enum EagleLiveIconServices {
    static let live: any EagleLiveIconAccess<RemoteCall> = EagleDarkSwordLiveIconAccess()
}
#endif
''', "Live-icon selection gained scheduling, state or another engine"
    return previous


if __name__ == "__main__":
    verify_live_icon_migration(Path(__file__).resolve().parents[1])
    print("PASS: full live-icon caller preserved; exact native bindings and generic session interface verified")
