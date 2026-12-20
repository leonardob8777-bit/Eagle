#!/usr/bin/env python3
"""Check the production dimension rule and lazy reads without Git history."""
from pathlib import Path
import subprocess
import tempfile

from eagle_dock_frame_dimensions_contract import RULE, verify_dimensions_source
from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
dimensions = repo / app_source_path("EagleCore/DockGallery/EagleDockGalleryFrameDimensions.swift")
production = dimensions.read_text()
verify_dimensions_source(production)
reference = "nonisolated func referenceDockFrameDimensions(width: Int?, height: @autoclosure () -> Int?, expectedWidth: Int, expectedHeight: @autoclosure () -> Int) -> Bool {\n    " + RULE + "\n}\n"
flags = ["-swift-version", "5", "-default-isolation", "MainActor", "-strict-concurrency=complete", "-warnings-as-errors"]
subprocess.run(["swiftc", *flags, "-typecheck", str(dimensions)], check=True)
print("PASS: independent dimension rule compiles with Swift alone, without the image decoder or app", flush=True)
with tempfile.TemporaryDirectory(prefix="eagle-dock-dimensions-") as directory:
    work = Path(directory)
    reference_source = work / "ReferenceFrameDimensions.swift"
    reference_source.write_text(reference)
    binary = work / "verify"
    subprocess.run([
        "swiftc", *flags, "-parse-as-library", str(dimensions), str(reference_source),
        str(repo / "scripts/verify_eagle_dock_frame_dimensions.swift"), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
