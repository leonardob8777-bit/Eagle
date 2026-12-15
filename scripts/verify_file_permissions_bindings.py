#!/usr/bin/env python3
"""Verify permission routing and full caller preservation without native access."""
from pathlib import Path
import subprocess

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_icon_file_bindings import verify_icon_file_migration
from verify_icon_metadata_cache_bindings import expected_bounded_archive_copy


def verify_permissions_migration(root):
    source_paths = {
        "helper": "views/fm/FileSystemHelpers.swift",
        "directory": "views/fm/DirectoryView.swift",
        "icon": "classes/tweaks/darkboard/IconThemeManager.swift",
    }
    paths = {key: app_source_path(relative) for key, relative in source_paths.items()}
    previous = {
        key: subprocess.check_output(["git", "show", "a9ff4d0:lara/" + relative], cwd=root, text=True)
        for key, relative in source_paths.items()
    }
    helper = root / paths["helper"]
    assert not helper.exists() and not helper.is_symlink(), "Unused legacy helper has returned"
    expected_directory = previous["directory"]
    for old, new in (
        ("entry.path.withCString { apfs_mod($0, mode) == 0 }",
         "EagleFilePermissionsServices.live.changeMode(path: selection.item.path, mode: mode)"),
        ("entry.path.withCString { apfs_own($0, uid, gid) == 0 }",
         "EagleFilePermissionsServices.live.changeOwner(path: selection.item.path, uid: uid, gid: gid)"),
    ):
        assert expected_directory.count(old) == 1
        expected_directory = expected_directory.replace(old, new, 1)
    directory = (root / paths["directory"]).read_text()
    for call in (
        "EagleFilePermissionsServices.live.changeMode(path: selection.item.path, mode: mode)",
        "EagleFilePermissionsServices.live.changeOwner(path: selection.item.path, uid: uid, gid: gid)",
    ):
        assert directory.count(call) == 1, "Directory permission route changed: " + call
    assert "apfs_mod(" not in directory and "apfs_own(" not in directory
    assert "@State private var chmoditem: EagleDirectoryNativeRow?" in directory
    assert "@State private var chownitem: EagleDirectoryNativeRow?" in directory
    assert "let nativeRow = model.displayedNativeRow(for: entry)" in directory
    for start, end, native in (
        (".sheet(item: $chmoditem)", ".sheet(item: $chownitem)", "changeMode"),
        (".sheet(item: $chownitem)", ".alert(\"File Manager Info\"", "changeOwner"),
    ):
        section = directory[directory.index(start):directory.index(end, directory.index(start))]
        for ordered in (
            "model.withDisplayedAPFSPermission(for: selection)",
            "EagleFilePermissionsServices.live.isReadyForPermission()",
            "EagleLocalFileAttributes.clearImmutableIfPossible(atPath: selection.item.path)",
            f"EagleFilePermissionsServices.live.{native}(path: selection.item.path",
        ):
            assert ordered in section, f"{native} lost native-session or pre-mutation guard"
        assert section.index("model.withDisplayedAPFSPermission") < section.index("isReadyForPermission") \
            < section.index("clearImmutableIfPossible") < section.index(f".{native}("), \
            f"{native} can mutate before session/readiness validation"
    expected_icon = previous["icon"]
    old_owner = "SantanderChown.chown("
    assert expected_icon.count(old_owner) == 2
    expected_icon = expected_icon.replace(old_owner, "EagleFilePermissionsServices.live.changeOwner(")
    expected_icon = expected_bounded_archive_copy(expected_icon)
    assert verify_icon_file_migration(root) == expected_icon, \
        "Icon preparation, write, finalization, verification or other behavior changed"

    service = (root / app_source_path("EagleServices/Files/EagleFilePermissionsServices.swift")).read_text()
    assert service == '''import Foundation

/// No engine capability means permission mutations remain unavailable.
private nonisolated struct EagleUnavailableFilePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool { false }
    func changeMode(path: String, mode: UInt16) -> Bool { false }
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool { false }
}

/// Resolve the permission adapter from the engine selected by Prepare.
@MainActor
enum EagleFilePermissionsServices {
    static var live: any EagleFilePermissionsAccess {
        EagleAccessManager.shared.filePermissionsAccess ?? EagleUnavailableFilePermissions()
    }
}
''', "Permission composition changed or fell back to the global DarkSword adapter"
    engine_contract = (root / app_source_path("EagleCore/Access/EaglePrepareEngine.swift")).read_text()
    assert "var filePermissions: (any EagleFilePermissionsAccess)? { get }" in engine_contract
    assert "nonisolated var filePermissions: (any EagleFilePermissionsAccess)? { nil }" in engine_contract
    engine_adapter = (root / app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")).read_text()
    assert "let filePermissions: (any EagleFilePermissionsAccess)? = EagleDarkSwordFilePermissions()" in engine_adapter
    manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
    assert declaration(manager, "var filePermissionsAccess:") == '''var filePermissionsAccess: (any EagleFilePermissionsAccess)? {
        guard dsready else { return nil }
        return prepareEngine.filePermissions
    }''', "Unverified Prepare or missing engine capability admitted permissions"
    adapter = (root / app_source_path("EagleAdapters/Access/EagleDarkSwordFilePermissions.swift")).read_text()
    assert declaration(adapter, "func isReadyForPermission(") == '''func isReadyForPermission() -> Bool {
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        return ds_is_ready()
    }''', "Permission readiness bypassed its native lease"
    assert declaration(adapter, "func changeMode(") == '''func changeMode(path: String, mode: UInt16) -> Bool {
        // APFS mode writes use the global DarkSword KRW transport. Reserve it
        // before resolving the vnode so Prepare cannot replace it mid-call.
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        guard ds_is_ready() else { return false }
        return path.withCString { pointer in
            apfs_mod(pointer, mode_t(mode)) == 0
        }
    }''', "Mode arguments or native success criteria changed"
    assert declaration(adapter, "func changeOwner(") == '''func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        EagleDarkSwordAPFSOwnership().changeOwner(path: path, uid: uid, gid: gid)
    }''', "Ownership stopped using the existing adapter"
    assert "apfs_own" not in adapter, "Native ownership was duplicated"
    ownership = (root / app_source_path("EagleAdapters/Access/EagleDarkSwordAPFSOwnership.swift")).read_text()
    assert declaration(ownership, "func changeOwner(") == '''func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        // Used by File Manager, icon themes and Three App Limit. All require
        // the same native session through vnode lookup and verified mutation.
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        guard ds_is_ready() else { return false }
        return path.withCString { pointer in
            apfs_own(pointer, uid_t(uid), gid_t(gid)) == 0
        }
    }''', "Ownership lost its native reservation or exact arguments"
    contract = (root / app_source_path("EagleCore/Access/EagleFilePermissionsAccess.swift")).read_text()
    assert contract == '''import Foundation

nonisolated protocol EagleFilePermissionsAccess: Sendable {
    func isReadyForPermission() -> Bool
    func changeMode(path: String, mode: UInt16) -> Bool
    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool
}
''', "Permission interface gained another responsibility"
    previous["icon"] = expected_bounded_archive_copy(previous["icon"])
    return previous


if __name__ == "__main__":
    verify_permissions_migration(Path(__file__).resolve().parents[1])
    print("PASS: directory and icon callers preserved; permissions resolve through the selected engine; DarkSword retains its owned adapter")
