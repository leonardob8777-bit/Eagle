#!/usr/bin/env python3
"""Exercise production icon fixup gating with controlled discovery and restore results."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
manager = (root / app_source_path("classes/tweaks/darkboard/IconThemeManager.swift")).read_text()
view = (root / app_source_path("views/tweaks/broken/darkboard/DarkBoardView.swift")).read_text()
assert ".sheet(isPresented: $manager.showFixupSheet)" in view
assert ".interactiveDismissDisabled(manager.isFixingUp)" in view
assert "manager.fixupFailed" in manager and "Retry restoration" in manager
assert ".disabled(manager.isFixingUp)" in manager

methods = "\n".join(declaration(manager, f"    func {name}(") for name in (
    "startPendingFixupIfPossible", "startPendingFixup",
))
methods = methods.replace("DispatchQueue.", "FixtureQueues.")
methods = methods.replace("UserDefaults.standard.", "FixtureDefaults.standard.")

with tempfile.TemporaryDirectory(prefix="eagle-icon-fixup-") as folder:
    source = Path(folder) / "Fixture.swift"
    source.write_text((root / "scripts/verify_icon_fixup_retry.swift").read_text() +
                      "\n@MainActor extension Host {\n" + methods + "\n}\n")
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(source), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
