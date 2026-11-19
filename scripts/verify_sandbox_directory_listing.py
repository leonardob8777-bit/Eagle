#!/usr/bin/env python3
"""Compare sandbox directory presentation using scratch directories and explicit dependencies."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_file_edit_safety import verify_edit_safety


def verify_listing_migration(root):
    path = "lara/views/fm/FileSystemHelpers.swift"
    previous = subprocess.check_output(["git", "show", f"da1fa69:{path}"], cwd=root, text=True)
    expected = previous
    replacements = {
        "static func listsbx(": '''static func listsbx(item: santanderitem) -> EagleDirectoryListing {
        EagleSandboxDirectoryListing.list(
            item: item,
            displayMode: {
                EagleFileManagerAppsDisplayMode(rawValue: UserDefaults.standard.string(forKey: "selectedFMAppsDisplayMode") ?? "") ?? .appName
            },
            applicationNames: { appnamecache() },
            applicationName: { bundleappname(at: $0) },
            containerIdentifier: { bundleidforcontainer(at: $0) }
        )
    }''',
        "static func appnamecache(": '''static func appnamecache() -> [String: String] {
        EagleApplicationNames.cache()
    }''',
        "static func bundleappname(": '''static func bundleappname(at path: String) -> String? {
        EagleApplicationNames.bundleName(at: path)
    }''',
        "static func bundleidforcontainer(": '''static func bundleidforcontainer(at path: String) -> String? {
        EagleApplicationNames.containerIdentifier(at: path)
    }''',
    }
    for marker, replacement in replacements.items():
        expected = expected.replace(declaration(previous, marker), replacement, 1)
    assert verify_edit_safety(root)[app_source_path("views/fm/FileSystemHelpers.swift")] == expected, "File access, recursive search or mutation changed outside listing/name delegation"
    adapter = (root / app_source_path("EagleAdapters/Files/EagleSandboxDirectoryListing.swift")).read_text()
    assert [line for line in adapter.splitlines() if line.startswith("import ")] == ["import Foundation"]
    assert all(name not in adapter for name in ("UserDefaults", "laramgr", "EagleAccessManager", "RemoteCall", "vfs_", "santander"))
    assert '"/private/var/containers/Bundle/Application"' in adapter
    assert '"/var/containers/Bundle/Application"' in adapter
    return previous


def main():
    root = Path(__file__).resolve().parents[1]
    previous = verify_listing_migration(root)
    fixture = (root / "scripts/verify_sandbox_directory_listing.swift").read_text()
    # Compare the Foundation adapter to the original listing using the same
    # preference, metadata callbacks and scratch bundle roots on both sides.
    method = declaration(previous, "static func listsbx(")
    method = method.replace('UserDefaults.standard.string(forKey: "selectedFMAppsDisplayMode") ?? ""', "ListingFixture.rawMode")
    method = method.replace('"/private/var/containers/Bundle/Application"', "ListingFixture.bundleRoots[0]")
    method = method.replace('"/var/containers/Bundle/Application"', "ListingFixture.bundleRoots[1]")
    fixture += "\n@MainActor extension ReferenceListing {\n" + method + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-directory-listing-") as directory:
        work = Path(directory)
        code = work / "Fixture.swift"
        code.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(code), str(root / app_source_path("EagleAdapters/Files/EagleSandboxDirectoryListing.swift")),
            str(root / app_source_path("EagleAdapters/Files/EagleApplicationNames.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
            str(root / app_source_path("EagleCore/Files/EagleFileModels.swift")),
            str(root / app_source_path("EagleCore/Preferences/EaglePreferenceTypes.swift")), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
