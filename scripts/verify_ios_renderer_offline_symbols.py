#!/usr/bin/env python3
"""Check that the offline renderer probe stays bounded and changes no gates."""

import json
import plistlib
import re
import subprocess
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
assert "case 26:" in identity
assert "version.minorVersion == 0 && version.patchVersion <= 1" in identity
assert "rc_runtime_is_ios26_effect_candidate()" in native
assert "eagle_aura_apply_dock_ios26" in native
assert "eagle_aura_restore_dock_ios26" in native
for executor, surface in ((island_executor, ".island"), (dock_executor, ".dock")):
    assert re.search(
        rf"EagleSpringBoardEffectIdentity\.supportsRenderer\(\s*version,\s*"
        rf"surface: {re.escape(surface)},\s*modelIdentifier: [\w.()]+",
        executor,
    )
    assert "eagleSupportAssessment().allowsPrepare" in executor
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
            "+[SBIconController dockView]",
            "-[SBSystemApertureViewController containerBackgroundParent]",
            "+[SBSystemApertureViewController _containerBackgroundParent]",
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

    # Exercise the actual nm subprocess and its failure bounds, in addition
    # to the injected symbol inventory above.
    source = root / "probe.c"
    object_file = root / "probe.o"
    source.write_text("int eagle_probe_symbol(void) { return 1; }\n")
    subprocess.run(["xcrun", "clang", "-c", str(source), "-o", str(object_file)],
                   check=True, capture_output=True, timeout=30)
    assert any("eagle_probe_symbol" in symbol
               for symbol in probe.read_symbols(object_file))

    invalid_binary = root / "invalid.bin"
    invalid_binary.write_bytes(b"invalid")
    try:
        probe.read_symbols(invalid_binary)
        raise AssertionError("A failing nm invocation was accepted")
    except ValueError:
        pass

    oversized_binary = root / "oversized.bin"
    with oversized_binary.open("wb") as stream:
        stream.truncate(probe.MAX_BINARY_BYTES + 1)
    try:
        probe.read_symbols(oversized_binary)
        raise AssertionError("An oversized binary was accepted")
    except ValueError:
        pass

    output_bound = probe.MAX_NM_BYTES
    probe.MAX_NM_BYTES = 1
    try:
        try:
            probe.read_symbols(object_file)
            raise AssertionError("Oversized nm output was accepted")
        except ValueError:
            pass
    finally:
        probe.MAX_NM_BYTES = output_bound

    time_bound = probe.NM_TIMEOUT_SECONDS
    probe.NM_TIMEOUT_SECONDS = 0
    try:
        try:
            probe.read_symbols(object_file)
            raise AssertionError("An expired nm deadline was accepted")
        except ValueError:
            pass
    finally:
        probe.NM_TIMEOUT_SECONDS = time_bound

print("PASS: offline symbols remain candidate evidence; exact iOS 26 native attempt and Prepare gates stay separate from visible effect proof")
