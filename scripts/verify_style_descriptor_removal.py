#!/usr/bin/env python3
"""Run production descriptor-removal logic against controlled filesystem outcomes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
method_start = view.index("    static func removeTrackedDescriptors(")
method_end = view.index("    private static func isSafeDescriptorRoot(", method_start)
engine = "\n\n".join((
    declaration(view, "    struct RemovalReport {"),
    view[method_start:method_end].rstrip(),
    declaration(view, "    private static func isSafeDescriptorRoot("),
))
assert "forgetWallpaperPaths(trackedWallpapers.filter { !removal.unresolvedPaths.contains($0) })" in view
assert "if !failed {\n                wallpaperPathStorage.clear()" in view

with tempfile.TemporaryDirectory(prefix="eagle-style-descriptor-removal-") as folder:
    source = Path(folder) / "Production.swift"
    source.write_text("import Foundation\n\nenum CompleteWallpaperStyleEngine {\n" + engine + "\n}\n")
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(source), str(root / "scripts/verify_style_descriptor_removal.swift"), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
