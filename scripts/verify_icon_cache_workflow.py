#!/usr/bin/env python3
"""Compare complete PNG application using controlled queues and cache requests."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


def main():
    root = Path(__file__).resolve().parents[1]
    path = app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")
    previous = subprocess.check_output(["git", "show", "1b52ae5:lara/classes/tweaks/darkboard/IconThemeManager.swift"], cwd=root, text=True)
    current = (root / path).read_text()
    fixture = (root / "scripts/verify_icon_cache_workflow.swift").read_text()
    for name, source in (("ReferenceHost", previous), ("CurrentHost", current)):
        method = declaration(source, "    func applyThemes(")
        # Only scheduling and the preference sink are replaced. App/file
        # objects and directory creation are explicit fixture dependencies;
        # the complete loop, errors, counts and cache position are production.
        assert method.count("DispatchQueue.main.async") == 4
        assert method.count("UserDefaults.standard.set(") == 1
        if name == "ReferenceHost":
            # The old Void backup swallowed a failed copy. Model that behavior
            # while the fixture's new throwing backup simulates the failure.
            assert method.count("change.app.backUpPNGIcons()") == 1
            method = method.replace("change.app.backUpPNGIcons()", "try? change.app.backUpPNGIcons()", 1)
        method = method.replace("DispatchQueue.", "FixtureQueues.")
        method = method.replace("UserDefaults.standard.", "FixtureDefaults.standard.")
        fixture += "\n@MainActor extension " + name + " {\n" + method + "\n}\n"
    with tempfile.TemporaryDirectory(prefix="eagle-icon-cache-workflow-") as directory:
        work = Path(directory)
        source = work / "Fixture.swift"
        source.write_text(fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(source), str(root / app_source_path("EagleCore/Access/EagleIconCacheAccess.swift")),
            "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
