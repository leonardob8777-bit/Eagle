#!/usr/bin/env python3
"""Verify passcode cache choice and unchanged screen apply/restore wiring."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
screen_path = "lara/views/tweaks/passcode/PasscodeView.swift"
old = subprocess.check_output(["git", "show", f"c24e634:{screen_path}"], cwd=root, text=True)
options = old[old.index("    let telephonyOptions = ["):old.index("    let passcodeKeys:")]
resolver = old[old.index("    func resolveTelephonyBasePath()"):old.index("    func restoreTheme()")]
assert '"TelephonyUI-15"' in options and '"TelephonyUI-8"' in options
assert 'FileManager.default.fileExists(' in resolver and 'isDir.boolValue' in resolver
expected = old.replace(options, "").replace(resolver, "")
expected = expected.replace("resolveTelephonyBasePath()", "EaglePasscodeTelephonyCache.resolve(record: access.record)")
assert expected == subprocess.check_output(
    ["git", "show", f"c790e48:{screen_path}"], cwd=root, text=True
)

runner = r'''
import Foundation

@main struct Checks {
    nonisolated static func main() {
        let expected = (8...15).reversed().map { "/var/mobile/Library/Caches/TelephonyUI-\($0)" }
        precondition(EaglePasscodeTelephonyCache.versions.map { "/var/mobile/Library/Caches/" + $0 } == expected)
        var checked: [String] = []
        var logged: [String] = []
        let chosen = EaglePasscodeTelephonyCache.resolve(
            directoryExists: { path in
                checked.append(path)
                return path == expected[2] || path == expected[4]
            },
            record: { logged.append($0) }
        )
        precondition(chosen == expected[2] && checked == Array(expected.prefix(3)))
        precondition(logged == ["TelephonyUI cache: " + expected[2]])
        checked.removeAll()
        logged.removeAll()
        precondition(EaglePasscodeTelephonyCache.resolve(
            directoryExists: { path in checked.append(path); return false },
            record: { logged.append($0) }
        ) == nil)
        precondition(checked == expected && logged.isEmpty)
        print("PASS: cache version priority, early stop, missing directory and exact logging")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-passcode-cache-") as directory:
    work = Path(directory)
    source = work / "Checks.swift"
    source.write_text(runner)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Passcode/EaglePasscodeTelephonyCache.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
print("PASS: apply and restore call sites preserve prior screen behavior")
