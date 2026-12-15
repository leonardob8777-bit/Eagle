#!/usr/bin/env python3
"""Run production descriptor-removal logic against controlled filesystem outcomes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/styles/CompleteStylesView.swift")).read_text()
engine = view.split("enum CompleteWallpaperStyleEngine {", 1)[1].split("\nstruct CompleteStylesView: View {", 1)[0]
restore = view.split("    func restoreOriginals() {", 1)[1].split("    func clearResult()", 1)[0]
assert "try forgetWallpaperPaths(trackedWallpapers.filter { !removal.unresolvedPaths.contains($0) })" in restore
assert restore.index("try wallpaperPathStorage.clear()") < restore.index("try CompleteStyleUndoStore.shared.clear()")
assert "var failed = results.contains { $0.state == .failed }" in restore

with tempfile.TemporaryDirectory(prefix="eagle-style-descriptor-removal-") as folder:
    source = Path(folder) / "Production.swift"
    source.write_text(
        "import Darwin\nimport Foundation\n"
        "struct CompleteStyleFileSnapshot { let path: String; let data: Data }\n"
        "enum EagleGuardianError: Error { case unsafeSnapshot, integrity }\n"
        "enum EaglePosterBoardUUID {\n"
        "    static func discoverAndSave() -> String? { \"00000000-0000-0000-0000-000000000001\" }\n"
        "}\n"
        "enum CompleteWallpaperStyleEngine {\n" + engine
    )
    binary = Path(folder) / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
        "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(source), str(root / "scripts/verify_style_descriptor_removal.swift"), "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=20)
