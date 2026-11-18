#!/usr/bin/env python3
"""Check Eagle and legacy passcode backup paths without reading device files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path('EagleServices/Passcode/EaglePasscodeThemeManager.swift')).read_text()
assert 'legacyPasscodeThemeStorageRoot' not in view
assert 'private let passcodeBackupDir' not in view
assert 'backupLocations.currentDirectory' in view
assert 'backupLocations.currentURL(for: targetPath)' in view
assert 'backupLocations.legacyURL(for: targetPath)' in view

swift = r'''
import Foundation

@main struct Checks {
    static func main() {
        let live = EaglePasscodeBackupLocations.live
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        precondition(live.currentDirectory == support
            .appendingPathComponent("EaglePasscode", isDirectory: true)
            .appendingPathComponent("Originals", isDirectory: true))
        precondition(live.legacyDirectory.path == "/var/mobile/.DO-NOT-DELETE-lara/PasscodeThemes/Originals")

        let target = "/var/mobile/Library/Caches/TelephonyUI-15/other-2-5--dark.png"
        let name = "_var_mobile_Library_Caches_TelephonyUI-15_other-2-5--dark.png"
        precondition(live.currentURL(for: target).lastPathComponent == name)
        precondition(live.legacyURL(for: target).lastPathComponent == name)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let custom = EaglePasscodeBackupLocations(
            currentDirectory: root.appendingPathComponent("current"),
            legacyDirectory: root.appendingPathComponent("legacy")
        )
        precondition(custom.currentURL(for: target) == root.appendingPathComponent("current/\(name)"))
        precondition(custom.legacyURL(for: target) == root.appendingPathComponent("legacy/\(name)"))
        print("PASS: exact Eagle/legacy roots and unchanged per-target backup filename")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-passcode-backup-paths-') as directory:
    folder = Path(directory)
    test = folder / 'Checks.swift'
    test.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleCore/Passcode/EaglePasscodeBackupLocations.swift')),
        str(test), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
