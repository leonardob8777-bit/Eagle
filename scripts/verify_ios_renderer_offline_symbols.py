#!/usr/bin/env python3
"""Check that the offline renderer probe stays bounded and changes no gates."""

import json
import plistlib
import tempfile
from pathlib import Path

import ios_renderer_offline_symbols as probe
from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / app_source_path("kexploit/pe/rc.m")).read_text()
identity = (ROOT / app_source_path(
    "EagleCore/Features/EagleSpringBoardEffectIdentity.swift")).read_text()
island_executor = (ROOT / app_source_path(
    "EagleAdapters/Access/EagleIslandGalleryExecutor.swift")).read_text()
dock_executor = (ROOT / app_source_path(
    "EagleAdapters/Access/EagleDockGalleryExecutor.swift")).read_text()
tool_source = (ROOT / "scripts/ios_renderer_offline_symbols.py").read_text()
assert "version.majorVersion == 17 || version.majorVersion == 18" in identity
assert "if (iosMajor != 17 && iosMajor != 18)" in native
assert "guard version.majorVersion == 17 || version.majorVersion == 18" in island_executor
assert "guard version.majorVersion == 17 || version.majorVersion == 18" in dock_executor
assert all(forbidden not in tool_source for forbidden in (
    "RemoteCall", "ds_run(", "ds_kwrite", "simctl", "SpringBoard.app/",
))
saved = json.loads((ROOT / "docs/experiments/ios26-simulator-symbols-23F77.json").read_text())
assert saved["ios_version"] == "26.5" and saved["ios_build"] == "23F77"
assert saved["evidence"] == "offline-framework-symbols-only"
assert saved["live_host"] == "unverified" and saved["device_effect_and_restore"] == "unverified"
assert len(saved["binaries"]) == 2 and all(len(entry["sha256"]) == 64 for entry in saved["binaries"])

with tempfile.TemporaryDirectory(prefix="eagle-ios-renderer-symbols-") as directory:
    root = Path(directory)
    version_file = root / "System/Library/CoreServices/SystemVersion.plist"
    version_file.parent.mkdir(parents=True)
    version_file.write_bytes(plistlib.dumps({
        "ProductVersion": "26.0", "ProductBuildVersion": "23A123",
    }))
    binaries = {}
    for name, relative in probe.FRAMEWORKS.items():
        path = root / relative
        path.parent.mkdir(parents=True)
        path.write_bytes(name.encode())
        binaries[name] = path

    symbols = {
        "SpringBoard": {
            "_OBJC_CLASS_$_SBIconController",
            "_OBJC_CLASS_$_SBSystemApertureWindow",
            "_OBJC_CLASS_$_SBSystemApertureViewController",
            "-[SBIconController iconManager]",
            "-[SBSystemApertureViewController containerBackgroundParent]",
        },
        "SpringBoardHome": {
            "-[SBHIconManager rootFolderController]",
            "-[SBHIconManager dockListView]",
            "-[SBRootFolderView dockView]",
        },
    }
    visited = []

    def fixture_inspector(path: Path) -> set[str]:
        assert path in binaries.values()
        visited.append(path)
        return symbols[path.name]

    report = probe.build_report(root, inspector=fixture_inspector)
    assert report["evidence"] == "offline-framework-symbols-only"
    assert report["ios_version"] == "26.0" and report["ios_build"] == "23A123"
    assert len(visited) == 2 and len(report["binaries"]) == 2
    assert all(len(entry["sha256"]) == 64 for entry in report["binaries"])
    dock = {(entry["owner"], entry["selector"]): entry["present"]
            for entry in report["dock_method_symbols"]}
    assert dock[("SBHIconManager", "dockListView")]
    assert dock[("SBRootFolderView", "dockView")]
    assert not dock[("SBHIconManager", "dockView")]
    assert not dock[("SBIconController", "dockView")]
    island = {entry["class"]: entry["present"]
              for entry in report["island_class_symbols"]}
    assert island["SBSystemApertureWindow"]
    assert not island["_SBSystemApertureViewController"]
    assert report["island_parent_selector_symbols"] == [{
        "framework": "SpringBoard", "owner": "SBSystemApertureViewController",
        "selector": "containerBackgroundParent",
    }]
    assert report["live_host"] == "unverified"
    assert report["surface_geometry_and_format"] == "unverified"
    assert report["device_effect_and_restore"] == "unverified"

    version_file.write_bytes(plistlib.dumps({"ProductVersion": "26.0"}))
    try:
        probe.build_report(root, inspector=fixture_inspector)
        raise AssertionError("A missing build was accepted")
    except ValueError:
        pass

    version_file.write_bytes(plistlib.dumps({
        "ProductVersion": "26.0", "ProductBuildVersion": "23A123",
    }))
    binaries["SpringBoard"].unlink()
    binaries["SpringBoard"].symlink_to(binaries["SpringBoardHome"])
    try:
        probe.read_symbols(binaries["SpringBoard"])
        raise AssertionError("A linked framework binary was accepted")
    except ValueError:
        pass

print("PASS: offline symbols distinguish candidate methods from live hosts; iOS 26 effect gates remain closed")
