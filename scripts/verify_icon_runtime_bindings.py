#!/usr/bin/env python3
"""Verify icon runtime forwarding without changing lifecycle or executing it."""
from pathlib import Path
import subprocess

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name, require_no_manager_dependency
from verify_eagle_core_module_build import declaration
from verify_live_icon_bindings import verify_live_icon_migration
from verify_icon_metadata_cache_bindings import expected_bounded_archive_copy


def verify_icon_runtime_migration(root):
    path = app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")
    previous = subprocess.check_output(["git", "show", "622e2d3:lara/classes/tweaks/darkboard/IconThemeManager.swift"], cwd=root, text=True)
    expected = previous
    for name, prefix in (("icon_logmsg", "icon"), ("unzip_logmsg", "zip")):
        method = declaration(previous, "    func " + name + "(")
        replacement = '''    func ''' + name + '''(_ message: String) {
        DispatchQueue.main.async {
            self.runtime.record("(''' + prefix + ''') " + message)
        }
    }'''
        assert expected.count(method) == 1
        expected = expected.replace(method, replacement, 1)
    for old, new, count in (
        ("private let mgr = laramgr.shared", "private let runtime = EagleIconRuntimeServices.live", 1),
        ("self.mgr.quarantineRemoteCall(", "self.runtime.quarantine(", 3),
        ("self.mgr.beginExclusiveRemoteCall(", "self.runtime.beginExclusive(", 1),
        ("self.mgr.endExclusiveRemoteCall(", "self.runtime.endExclusive(", 1),
        ("mgr.dsready", "runtime.isPrepared", 1),
        ("mgr.prepareFreshRemoteCall(", "runtime.prepareSession(", 1),
        ("laramgr.shared.sbxready", "runtime.isSandboxReady", 1),
    ):
        assert expected.count(old) == count, old
        expected = expected.replace(old, new)
    current = verify_live_icon_migration(root)
    expected = expected_bounded_archive_copy(expected)
    assert current == expected, "Icon session guards, native order, queues, diagnostics or other behavior changed"
    require_no_manager_dependency(current)
    assert "self.mgr" not in current

    service = (root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeServices.swift")).read_text()
    assert project_previous_manager_name(service) == '''import Foundation

/// App composition for the icon feature's existing manager operations.
@MainActor
enum EagleIconRuntimeServices {
    static let live = legacy(manager: laramgr.shared)

    static func legacy(manager: laramgr) -> EagleIconRuntimeAccess {
        EagleIconRuntimeAccess(
            prepared: { manager.dsready },
            sandboxReady: { manager.sbxready },
            record: { message in
                manager.log += message + "\\n"
                globallogger.log(message)
            },
            quarantine: { manager.quarantineRemoteCall(reason: $0) },
            beginExclusive: { manager.beginExclusiveRemoteCall(label: $0, expectedSession: $1) },
            endExclusive: { manager.endExclusiveRemoteCall(label: $0) },
            prepareSession: { process, timeout, completion in
                manager.prepareFreshRemoteCall(process: process, timeout: timeout, completion: completion)
            }
        )
    }
}
''', "Runtime manager capture, inline recording, lifecycle forwarding or isolation changed"
    access = (root / app_source_path("EagleServices/IconThemes/EagleIconRuntimeAccess.swift")).read_text()
    assert [line for line in access.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert "@MainActor\nfinal class EagleIconRuntimeAccess" in access
    quarantine = declaration(access, "nonisolated func quarantine(")
    assert quarantine == '''nonisolated func quarantine(reason: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.quarantineSession(reason)
            }
            return
        }
        MainActor.assumeIsolated {
            quarantineSession(reason)
        }
    }''', "Quarantine must remain inline on main with one background handoff"
    other_operations = access.replace(quarantine, "", 1)
    assert all(name not in access for name in (
        "laramgr", "EagleAccessManager", "Task", "@Sendable", "@unchecked", "eagle_apply_live", "find_process_pid",
    )), "Runtime facade gained native execution or concurrency exceptions"
    assert "DispatchQueue" not in other_operations and "nonisolated func" not in other_operations, \
        "An operation other than quarantine changed scheduling or isolation"
    for marker, body in (
        ("var isPrepared:", "var isPrepared: Bool { prepared() }"),
        ("var isSandboxReady:", "var isSandboxReady: Bool { sandboxReady() }"),
        ("func record(", "func record(_ message: String) {\n        recordDiagnostic(message)\n    }"),
        ("func beginExclusive(", "func beginExclusive(label: String, expectedSession: RemoteCall) -> Bool {\n        beginSession(label, expectedSession)\n    }"),
        ("func endExclusive(", "func endExclusive(label: String) {\n        endSession(label)\n    }"),
        ("func prepareSession(", "func prepareSession(process: String, timeout: TimeInterval, completion: @escaping Completion) {\n        prepare(process, timeout, completion)\n    }"),
    ):
        assert declaration(access, marker) == body, "Runtime operation changed: " + marker
    return expected_bounded_archive_copy(previous)


if __name__ == "__main__":
    verify_icon_runtime_migration(Path(__file__).resolve().parents[1])
    print("PASS: full icon caller preserves lifecycle, queues and diagnostics through exact manager forwarding")
