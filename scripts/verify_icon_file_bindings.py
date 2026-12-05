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
        "    func backUpPNGIcons(": '''    func backUpPNGIcons() {
        iconBackups.backup(names: pngIconPaths, bundleURL: bundleURL)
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
    writer = "laramgr.shared.lara_overwritefile(target: iconURL.path, data: data)"
    assert expected.count(writer) == 1
    expected = expected.replace(writer, "EagleIconFileServices.live.write(path: iconURL.path, data: data)", 1)
    expected = expected_bounded_archive_copy(expected)
    assert verify_icon_runtime_migration(root) == expected, \
        "Icon rendering, permissions, sessions, errors or behavior outside file composition changed"

    backup = (root / app_source_path("EagleAdapters/IconThemes/EagleIconBackupFiles.swift")).read_text()
    assert [line for line in backup.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(name not in backup for name in (
        "laramgr", "EagleAccessManager", "LaraL10n", "UIKit", "RemoteCall", "vfs_", "apfs_", "UserDefaults", "changeOwner",
    )), "Backup storage gained an engine or presentation dependency"
    for old_marker, new_marker, changes in (
        ("    func backupIconURL(", "    func backupURL(", (
            ("func backupIconURL(", "func backupURL("),
            ("originalIconsDir", "directory"),
        )),
        ("    func backedUpIconURL(", "    func backedUpURL(", (
            ("func backedUpIconURL(", "func backedUpURL("),
            ("backupIconURL(fileName:", "backupURL(fileName:"),
            ("originalIconsDir", "directory"),
        )),
        ("    func backUpPNGIcons(", "    func backup(", (
            ("func backUpPNGIcons()", "func backup(names: [String], bundleURL: URL)"),
            ("in pngIconPaths {", "in names {"),
            ("originalIconsDir", "directory"),
            ("backupIconURL(fileName:", "backupURL(fileName:"),
        )),
        ("    func restorePNGIcons(", "    func restore(", (
            ("func restorePNGIcons() throws", """func restore(
        names: [String],
        bundleURL: URL,
        write: (String, Data) -> (ok: Bool, message: String)
    ) throws"""),
            ("in pngIconPaths {", "in names {"),
            ("backedUpIconURL(fileName:", "backedUpURL(fileName:"),
            (writer, "write(iconURL.path, data)"),
        )),
    ):
        method = declaration(previous, old_marker)
        for old, new in changes:
            assert method.count(old) == 1, old
            method = method.replace(old, new, 1)
        assert declaration(backup, new_marker) == method, "Backup or restore behavior changed: " + old_marker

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
    print("PASS: icon manager preserved outside backup/writer composition; backup names, restore errors and existing writer route unchanged")
