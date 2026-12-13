#!/usr/bin/env python3
"""Verify icon file extraction while preserving the complete original caller."""
from pathlib import Path
import subprocess

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_name
from verify_eagle_core_module_build import declaration
from verify_icon_runtime_bindings import verify_icon_runtime_migration
from verify_icon_metadata_cache_bindings import expected_bounded_archive_copy


def verify_icon_file_migration(root):
    path = app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")
    previous = subprocess.check_output(["git", "show", "0f1d203:lara/classes/tweaks/darkboard/IconThemeManager.swift"], cwd=root, text=True)
    expected = previous
    replacements = {
        "    func backupIconURL(": '''    private var iconBackups: EagleIconBackupFiles {
        EagleIconBackupFiles(directory: originalIconsDir, bundleIdentifier: bundleIdentifier, version: version)
    }

    func backupIconURL(fileName: String) -> URL {
        iconBackups.backupURL(fileName: fileName)
    }''',
        "    func backedUpIconURL(": '''    func backedUpIconURL(fileName: String) -> URL? {
        iconBackups.backedUpURL(fileName: fileName)
    }''',
        "    func backUpPNGIcons(": '''    func backUpPNGIcons() throws {
        try iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
    }''',
        "    func restorePNGIcons(": '''    func restorePNGIcons() throws {
        try iconBackups.restore(names: pngIconPaths, bundleURL: bundleURL) { path, data in
            EagleIconFileServices.live.write(path: path, data: data)
        }
    }''',
    }
    for marker, replacement in replacements.items():
        method = declaration(previous, marker)
        assert expected.count(method) == 1
        expected = expected.replace(method, replacement, 1)
    old_backup_call = "change.app.backUpPNGIcons()"
    assert expected.count(old_backup_call) == 1
    expected = expected.replace(old_backup_call, "try " + old_backup_call, 1)
    writer = "laramgr.shared.lara_overwritefile(target: iconURL.path, data: data)"
    assert expected.count(writer) == 1
    expected = expected.replace(writer, "EagleIconFileServices.live.write(path: iconURL.path, data: data)", 1)
    expected = expected_bounded_archive_copy(expected)
    prior_backup = '''    func backUpPNGIcons() {
        iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
    }'''
    checked_backup = '''    func backUpPNGIcons() throws {
        try iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
    }'''
    normalized = expected.replace(checked_backup, prior_backup, 1)
    normalized = normalized.replace("try change.app.backUpPNGIcons()", "change.app.backUpPNGIcons()", 1)
    assert verify_icon_runtime_migration(root) == normalized, \
        "Icon rendering, permissions, sessions, errors or behavior outside file composition changed"

    backup = (root / app_source_path("EagleAdapters/IconThemes/EagleIconBackupFiles.swift")).read_text()
    assert [line for line in backup.splitlines() if line.startswith("import ")] == ["import Foundation", "import Darwin"]
    assert all(name not in backup for name in (
        "laramgr", "EagleAccessManager", "LaraL10n", "UIKit", "RemoteCall", "vfs_", "apfs_", "UserDefaults", "changeOwner",
    )), "Backup storage gained an engine or presentation dependency"
    for old_marker, new_marker, changes in (
        ("    func backupIconURL(", "    func backupURL(", (
            ("func backupIconURL(", "func backupURL("),
            ("originalIconsDir", "directory"),
        )),
    ):
        method = declaration(previous, old_marker)
        for old, new in changes:
            assert method.count(old) == 1, old
            method = method.replace(old, new, 1)
        assert declaration(backup, new_marker) == method, "Backup naming changed: " + old_marker

    preflight = declaration(backup, "    func backup(")
    assert "func backup(names: [String], bundleURL: URL) throws" in preflight
    assert "guard Self.isDirectory(at: directory)" in preflight
    assert "for pngIconPath in names" in preflight
    assert 'bundleIdentifier + "----" + pngIconPath' in preflight
    assert "let newURL = backupURL(fileName: pngIconPath)" in preflight
    assert "bundleURL.appendingPathComponent(pngIconPath)" in preflight
    assert "readRegularFile(" in preflight
    assert "Self.entryExists(at: newURL)" in preflight
    assert "Self.entryExists(at: legacyURL)" in preflight
    assert "try fm.moveItem(at: legacyURL, to: newURL)" in preflight
    assert "try source.write(to: staging, options: .withoutOverwriting)" in preflight
    assert "try Self.publishExclusively(staging, to: newURL)" in preflight
    assert "throw Self.backupError(fileName: pngIconPath, underlying: error)" in preflight
    assert "try? fm.copyItem" not in preflight and "try? fm.moveItem" not in preflight

    # Lookup retains the same current-first, legacy-second paths. The safe
    # lstat check exposes even a broken symlink so restore rejects it instead
    # of silently falling back to a different backup.
    lookup = declaration(backup, "    func backedUpURL(")
    assert 'bundleIdentifier + "----" + fileName' in lookup
    assert "let newURL = backupURL(fileName: fileName)" in lookup
    assert lookup.index("Self.entryExists(at: newURL)") < lookup.index("Self.entryExists(at: oldURL)")
    assert "return newURL" in lookup and "return oldURL" in lookup

    # Restore keeps the inherited writer route while requiring exact readback
    # and verified recovery. The real file cases run in verify_icon_backup_files.
    restore = declaration(backup, "    func restore(")
    assert "for iconName in names" in restore
    assert "backedUpURL(fileName: iconName)" in restore
    assert "bundleURL.appendingPathComponent(iconName)" in restore
    assert "readRegularFile(" in restore and "allowMissing: false, allowEmpty: false" in restore
    assert "let previous = try Self.readRegularFile(at: iconURL" in restore
    assert "let result = write(iconURL.path, data)" in restore
    assert "if result.ok && observedSafely && observed == data { continue }" in restore
    assert "let rollback = write(iconURL.path, previous)" in restore
    assert "recovered = rollback.ok &&" in restore
    assert "Data(contentsOf:" not in restore
    assert "O_NOFOLLOW" in backup and "maximumIconBytes = 16 * 1024 * 1024" in backup

    service = (root / app_source_path("EagleServices/Files/EagleIconFileServices.swift")).read_text()
    assert project_previous_manager_name(service) == '''import Foundation

/// Keeps the current SBX writer and VFS fallback behind the icon file boundary.
@MainActor
enum EagleIconFileServices {
    static let live = legacy(manager: laramgr.shared)

    static func legacy(manager: laramgr) -> EagleIconFileAccess {
        EagleIconFileAccess(overwrite: { manager.overwriteFile(target: $0, data: $1) })
    }
}
''', "Icon writer route, default fallback, manager capture or isolation changed"
    return expected_bounded_archive_copy(previous)


if __name__ == "__main__":
    verify_icon_file_migration(Path(__file__).resolve().parents[1])
    print("PASS: icon manager and writer routing preserved; backup naming and verified restore guarded")
