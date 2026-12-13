#!/usr/bin/env python3
"""Exercise Eagle-owned JIT app discovery and keep native enable flow unchanged."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/JitView.swift")
current = (root / view_path).read_text()
baseline = subprocess.check_output(
    ["git", "show", f"86c02253:{view_path}"], cwd=root, text=True
)
assert declaration(current, "    private func enablejit(") == declaration(
    baseline, "    private func enablejit("
), "JIT's native session and execution flow changed during discovery extraction"
assert current.count("EagleJITAppDiscovery.scan()") == 1
assert current.count("processLoadGeneration.accepts(generation, sandboxReady: mgr.sbxready)") == 1

with tempfile.TemporaryDirectory(prefix="eagle-jit-discovery-") as directory:
    work = Path(directory)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
        str(root / app_source_path("EagleServices/Apps/EagleJITAppDiscovery.swift")),
        str(root / "scripts/verify_eagle_jit_app_discovery.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(work)], check=True, timeout=20)
