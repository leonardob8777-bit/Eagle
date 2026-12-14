#!/usr/bin/env python3
"""Verify the last two utility-key migrations in isolated preference suites."""
from pathlib import Path
import subprocess
import tempfile
import uuid

from eagle_project_paths import app_source_path
from eagle_aslr_source_review import reviewed_tools_aslr
from verify_eagle_core_module_build import declaration

REFERENCE = "8c5b54a"


def once(source, old, new):
    assert source.count(old) == 1, "Utility preference source boundary changed: " + old[:100]
    return source.replace(old, new, 1)


def main():
    root = Path(__file__).resolve().parents[1]
    tools_path = app_source_path("views/tweaks/ToolsView.swift")
    tools = (root / tools_path).read_text()
    previous = subprocess.check_output(["git", "show", f"{REFERENCE}:{tools_path}"], cwd=root, text=True)
    constructor = declaration(tools, "    init(access: EagleToolsAccess, defaults:")
    assert constructor.index("migrateIssuedToken") < constructor.index("_token = AppStorage("), "Token wrapper bound before import"
    expected = once(previous, '    @AppStorage("lara.sbx.issuedToken") private var token: String = ""',
                    "    @AppStorage private var token: String")
    marker = '    @State private var crashname: String = "SpringBoard"\n'
    expected = once(expected, marker, marker + "\n" + constructor + "\n")
    expected = once(
        expected,
        'Text(access.isEngineReady ? String(format: "0x%llx", ds_get_our_proc()) : "N/A")',
        'Text(access.currentProcessAddress.map { String(format: "0x%llx", $0) } ?? "N/A")',
    )
    expected = once(
        expected,
        'Text(access.isEngineReady ? String(format: "0x%llx", ds_get_our_task()) : "N/A")',
        'Text(access.currentTaskAddress.map { String(format: "0x%llx", $0) } ?? "N/A")',
    )
    assert tools == reviewed_tools_aslr(expected), "Tools changed outside the explicit preference and ASLR bindings"

    icons_path = app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")
    icons = (root / icons_path).read_text()
    previous = subprocess.check_output(["git", "show", f"{REFERENCE}:{icons_path}"], cwd=root, text=True)
    expected = once(previous, '    private let pendingFixupKey = "lara.iconThemes.pendingFixup"',
                    "    private let pendingFixupKey = EagleUtilityPreferences.pendingIconFixupKey")
    expected = once(expected, "    private init() {\n", "    private init() {\n        EagleUtilityPreferences.migratePendingIconFixup(defaults: .standard)\n")
    migration_cut = subprocess.check_output(["git", "show", f"856a8306:{icons_path}"], cwd=root, text=True)
    assert expected == migration_cut, "Historical icon preference migration changed"
    reviewed = subprocess.check_output(["git", "show", f"e2d3fece:{icons_path}"], cwd=root, text=True)
    # Icon import and recovery have their own fixtures. Pin the migration entry
    # point here so those independent fixes do not stale the preference check.
    assert declaration(icons, "    private init()") == declaration(reviewed, "    private init()"), \
        "Icon preference initialization changed since review"
    assert icons.count('private let pendingFixupKey = EagleUtilityPreferences.pendingIconFixupKey') == 1
    assert icons.count('EagleUtilityPreferences.migratePendingIconFixup(defaults: .standard)') == 1
    helper = root / app_source_path("EagleAdapters/Preferences/EagleUtilityPreferences.swift")
    assert [line for line in helper.read_text().splitlines() if line.startswith("import ")] == ["import Foundation"]
    harness = """import Foundation
import SwiftUI

@MainActor final class EagleToolsAccess: ObservableObject {
    var readinessReads = 0
    var tokenRequests = 0
    var isEngineReady: Bool { readinessReads += 1; return false }
    var isSandboxReady: Bool { readinessReads += 1; return false }
    func issueToken(extensionClass: String, path: String) -> String? { tokenRequests += 1; return nil }
}

@MainActor struct ToolStorageHost {
    @ObservedObject var access: EagleToolsAccess
    @AppStorage var token: String
""" + constructor + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-utility-preference-") as directory:
        work = Path(directory)
        source = work / "ToolStorageHost.swift"; source.write_text(harness)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(helper), str(source), str(root / "scripts/verify_eagle_utility_preferences.swift"),
            "-o", str(binary),
        ], check=True, timeout=120)
        suite = "eagle.utility-preference.fixture." + uuid.uuid4().hex
        try:
            for phase in ("suite", "import", "reopen-and-clear", "reopen-empty"):
                subprocess.run([str(binary), suite, phase], check=True, timeout=60)
        finally:
            subprocess.run([str(binary), suite, "cleanup"], check=True, timeout=30)
    print("PASS: Tools binding, Icon preference initialization and actual AppStorage constructor; no native readiness or token operation")


if __name__ == "__main__":
    main()
