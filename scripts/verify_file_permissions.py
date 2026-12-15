#!/usr/bin/env python3
"""Exercise permission forwarding and the icon pipeline with simulated native operations."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    icon = (root / app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")).read_text()
    method = declaration(icon, "    private func overwriteIcon(")
    assert method.count("EagleFilePermissionsServices.live.changeOwner(") == 2
    assert "SantanderChown" not in method and "clearImmutable" not in method
    method = method.replace("private func overwriteIcon(", "func overwriteIcon(", 1)
    # Observe the production readback position while retaining Foundation's
    # real file read. All other expressions and control flow are unchanged.
    readback = "Data(contentsOf: iconURL)"
    assert method.count(readback) == 1
    method = method.replace(readback, "FixtureReadback.data(contentsOf: iconURL)", 1)
    fixture = (root / "scripts/verify_file_permissions.swift").read_text()
    manager = (root / app_source_path("classes/EagleAccessManager.swift")).read_text()
    selected_access = declaration(manager, "var filePermissionsAccess:")
    assert fixture.count("/* ACTUAL_FILE_PERMISSION_ACCESS */") == 1
    fixture = fixture.replace("/* ACTUAL_FILE_PERMISSION_ACCESS */", selected_access)
    fixture += "\n@MainActor extension EagleThemedApp {\n" + method + "\n}\n"
    sources = [
        app_source_path("EagleCore/Access/EagleFilePermissionsAccess.swift"),
        app_source_path("EagleCore/Access/EagleAPFSOwnershipAccess.swift"),
        app_source_path("EagleAdapters/Access/EagleDarkSwordFilePermissions.swift"),
        app_source_path("EagleAdapters/Access/EagleDarkSwordAPFSOwnership.swift"),
        app_source_path("EagleServices/Files/EagleFilePermissionsServices.swift"),
        app_source_path("EagleAdapters/IconThemes/EagleIconFileAccess.swift"),
        app_source_path("EagleServices/Files/EagleIconFileServices.swift"),
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-file-permissions-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        scratch = work / "files"
        scratch.mkdir()
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), *[str(root / path) for path in sources], "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(scratch)], check=True, timeout=30)


if __name__ == "__main__":
    main()
