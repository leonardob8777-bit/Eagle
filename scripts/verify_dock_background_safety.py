#!/usr/bin/env python3
"""Check the active Hide Dock route cannot create or call a SpringBoard session."""
from pathlib import Path
from eagle_project_paths import app_source_path
root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/new/HideDockIslandView.swift")).read_text()
engine = (root / app_source_path("views/new/EagleDockRecipes.swift")).read_text()
native = (root / app_source_path("kexploit/pe/rc.m")).read_text()
header = (root / app_source_path("kexploit/pe/rc.h")).read_text()
for forbidden in ("prepareFreshRemoteCall", "beginExclusiveRemoteCall", "RemoteCall", "find_process_pid",
                  "eagle_set_dock_background_hidden", "lara_overwritefile", "overwriteFile"):
    assert forbidden not in view, f"Unsafe/obsolete Dock route remains: {forbidden}"
assert "eagle_set_dock_background_hidden" not in native + header
assert "manager.vfsinit" in view and "vfsManager.vfsoverwritewithdata" in view
assert "offersRespring: true" in view
assert "dockDark.materialrecipe" in engine and "dockLight.materialrecipe" in engine
assert 'forKey: "eagle.dock.backgroundRecipeHidden"' in view
print("PASS: Hide Dock uses verified VFS recipes and user-confirmed respring; RemoteCall route removed")
