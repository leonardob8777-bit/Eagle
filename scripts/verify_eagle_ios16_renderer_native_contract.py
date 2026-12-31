#!/usr/bin/env python3
"""Check the bounded iOS 16 Island/Dock native renderer candidate.

This checks source ordering and the real shared transaction helpers. It cannot
execute RemoteCall or prove a visible SpringBoard effect on an iPhone.
"""

from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()


def body(marker: str, source: str = SOURCE) -> str:
    start = 0
    while True:
        start = source.index(marker, start)
        opening = source.index("{", start)
        terminator = source.find(";", start, opening)
        if terminator < 0:
            break
        start += len(marker)
    depth = 1
    cursor = opening + 1
    while depth:
        assert cursor < len(source), f"unterminated function: {marker}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[opening:cursor]


def ordered(source: str, *markers: str) -> None:
    cursor = 0
    for marker in markers:
        index = source.find(marker, cursor)
        assert index >= 0, f"missing or out of order: {marker}"
        cursor = index + len(marker)


# The candidate must use the ABI-safe main-thread invocation even though the
# established iOS 16 transport retains its older behavior for other features.
main_route = body("static bool eagle_island_main_invocation(")
assert "gEagleIOS16IslandRendererActive" in main_route
assert "gEagleIOS16DockRendererActive" in main_route
assert "rc_runtime_is_ios16()" in main_route
island_msg = body("static uint64_t eagle_island_ui_msg(")
assert "if (eagle_island_main_invocation())" in island_msg
assert "eagle_main_msg(" in island_msg

# The reused aperture lookup retains only a visible, exact-class host.
aperture_lookup = body("static int eagle_retain_visible_aperture_windows(")
ordered(
    aperture_lookup,
    '"SBSystemApertureWindow"',
    '"retain"',
    "actualClass == apertureWindowClass",
    '"isHidden"',
    "visibilityRead",
    "output[found++] = retained;",
)
island_host = body("static uint64_t eagle_ios16_island_host(")
assert "eagle_visible_aperture_window(" in island_host or \
    "eagle_retain_visible_aperture_windows(" in island_host
assert '"bounds"' in island_host
assert "isfinite(" in island_host
assert "proc.healthy" in island_host and "proc.lastCallTimedOut" in island_host
assert "eagle_retain_visible_aperture_windows(" in island_host
assert "objc_release, window" in island_host
assert "eagle_install_island_fallback(" not in island_host
assert "eagle_remove_island_fallback(" not in island_host

island_entry = body("int eagle_set_island_aura(")
assert "eagle_set_island_aura_ios16_candidate(" in island_entry
assert "if (iosMajor == 17)" in island_entry
assert "if (iosMajor == 18)" in island_entry
assert "if (iosMajor >= 18)" not in island_entry

island16 = body("static int eagle_set_island_aura_ios16_candidate(")
ordered(
    island16,
    "if (mode == 3) return -17;",
    "eagle_ios16_island_host(",
    "if (!parent) return mode == 0 ? -18 : -2;",
    "if (mode == 0) {",
    "eagle_remove_island_fallback(",
    "return verified ? 0 : -18;",
    "const NSInteger staleTags[]",
    "kEagleIslandAuraStagingTag",
    "kEagleIslandAuraRollbackTag",
    "kEagleIslandAuraBloomTag",
    '"viewWithTag:"',
    "if (!read || stale",
    "eagle_install_island_fallback(",
)
apply16 = island16[island16.index("const NSInteger staleTags[]"):]
assert "eagle_remove_island_fallback(" not in apply16
assert "eagle_install_island_fallback(" not in island_host

# Staging and promotion read back the exact Eagle-owned candidate and leave
# the previous committed layer available for rollback.
island_wrapper = body("static bool eagle_install_island_fallback(")
assert "eagle_install_island_decoration(proc, parent, fullColor, tintColor, mode, false)" in island_wrapper
island_install = body("static bool eagle_install_island_decoration(")
ordered(
    island_install,
    "kEagleIslandAuraStagingTag",
    '"addSubview:"',
    '"superview"',
    '"tag"',
    '"frame"',
    "geometryVerified",
    "eagle_rollback_island_fallback_candidate(",
    "kEagleIslandAuraRollbackTag",
    "kEagleIslandAuraTag",
    "commitReadSucceeded",
)
island_restore = body("static uint64_t eagle_remove_island_fallback(")
for tag in (
    "kEagleIslandAuraStagingTag", "kEagleIslandAuraRollbackTag",
    "kEagleIslandAuraBloomTag", "kEagleIslandAuraTag",
):
    assert tag in island_restore
assert "eagle_island_tag_is_absent(" in island_restore
assert "if (verifiedOut) *verifiedOut = verified;" in island_restore

# Dock must reject a wrong or detached host before the shared transaction
# sees it. A valid UIWindow may be hidden while Eagle is foreground.
dock16 = body("static uint64_t eagle_aura_dock_view_ios16(")
ordered(
    dock16,
    '"SBDockView"',
    "object_getClass, dock) == dockClass",
    '"window"',
    '"UIWindow"',
    "bool windowMatches",
    '"bounds"',
    "isfinite(",
    "if (ready) return dock;",
)
ordered(
    dock16,
    "!eagle_ios16_is_iphone_hardware()) return 0;",
    '"SBIconController"',
    '"SBDockView"',
)
assert "proc.healthy" in dock16 and "proc.lastCallTimedOut" in dock16
assert "objc_release, dock" in dock16
assert "eagle_aura_install_dock(" not in dock16

aura = body("int eagle_set_aura_studio(")
assert "eagle_aura_dock_view_ios16(proc)" in aura
assert "ios26DockOwnership.object = dock;" in aura
assert "if (ios16Candidate || ios26Candidate)" in aura
assert "eagle_aura_apply_dock_ios16(" in aura
assert "eagle_aura_apply_dock_ios26(" in aura
assert "eagle_aura_restore_dock_ios26(" in aura
assert "eagle_aura_dock_view(proc)" in aura
assert "eagle_aura_install_dock(" in aura
assert "EagleAuraStudioIsland |" in aura and "EagleAuraStudioDock;" in aura
assert "uint64_t globalHost = 0;" in aura
assert "if (dockRequested && dock)" in aura
assert "if (dockRequested) return dock" in aura

dock16_apply = body("static int eagle_aura_apply_dock_ios16(")
ordered(
    dock16_apply,
    "if (!rc_runtime_is_ios16() || gEagleIOS16DockRendererActive) return -24;",
    "gEagleIOS16DockRendererActive = true;",
    "eagle_aura_apply_dock_ios26(",
    "} @finally {",
    "gEagleIOS16DockRendererActive = false;",
)

# Both shared Dock transactions require verified readback and selective tags;
# the executable fault-injection fixtures exercise these same extracted bodies.
dock_apply = body("static int eagle_aura_apply_dock_ios26(")
ordered(
    dock_apply,
    "eagle_aura_ios26_read_dock_children(proc, dock)",
    "if (!children.verified)",
    "kEagleDockAuraGlowStagingTag",
    "kEagleDockAuraStagingTag",
    "bool readback",
    "} @finally {",
)
dock_restore = body("static int eagle_aura_restore_dock_ios26(")
ordered(
    dock_restore,
    "eagle_aura_ios26_dock_snapshot(proc, dock)",
    "if (!owned.verified) break;",
    '"removeFromSuperview"',
    "eagle_aura_ios26_dock_snapshot(proc, dock)",
    "after.count == 0",
)
snapshot = body("eagle_aura_ios26_dock_snapshot(RemoteCall *proc, uint64_t dock)")
assert "eagle_aura_is_dock_tag(tag)" in snapshot
assert '"retain"' in snapshot

# Opening Island/Dock must not silently open Battery Aura's separate native
# mutation path while its iOS 16 host and original-color Restore are unknown.
battery = body("int eagle_set_battery_aura(")
assert "if (iosMajor < 17 || iosMajor > 18)" in battery


def verify_critical_guards(source: str) -> None:
    island_hardware = body("static bool eagle_aura_uses_iphone14_pro_geometry(", source)
    assert 'strcmp(systemInfo.machine, "iPhone15,2") == 0' in island_hardware
    assert 'strcmp(systemInfo.machine, "iPhone15,3") == 0' in island_hardware
    dock_hardware = body("static bool eagle_ios16_is_iphone_hardware(", source)
    assert 'strncmp(systemInfo.machine, "iPhone", 6) == 0' in dock_hardware
    assert "uname(&systemInfo) == 0" in dock_hardware

    aperture = body("static int eagle_retain_visible_aperture_windows(", source)
    assert '"SBSystemApertureWindow"' in aperture
    assert "actualClass == apertureWindowClass" in aperture
    assert "&& visibilityRead" in aperture
    island_host = body("static uint64_t eagle_ios16_island_host(", source)
    assert "eagle_retain_visible_aperture_windows(proc, windows, 1) != 1" in island_host
    for bound in (
        "bounds.size.width >= 250.0", "bounds.size.width <= 600.0",
        "bounds.size.height >= 20.0", "bounds.size.height <= 1500.0",
    ):
        assert bound in island_host
    assert "if (!ready) {" in island_host
    assert "objc_release, window" in island_host

    island = body("static int eagle_set_island_aura_ios16_candidate(", source)
    assert "if (!proc.creatingExtraThread) return -13;" in island
    ordered(
        island,
        "if (!eagle_aura_uses_iphone14_pro_geometry()) return -2;",
        "eagle_ios16_island_host(proc)",
    )
    assert "if (mode == 3) return -17;" in island
    ordered(
        island,
        "eagle_ios16_island_host(proc)",
        "if (!parent) return mode == 0 ? -18 : -2;",
        "if (mode == 0) {",
        "eagle_remove_island_fallback(",
        "return verified ? 0 : -18;",
        "const NSInteger staleTags[]",
        "if (!read || stale || !proc.healthy ||",
        "eagle_install_island_fallback(",
    )
    assert "eagle_remove_island_fallback(" not in island[
        island.index("const NSInteger staleTags[]"):]
    palette = body("static uint64_t eagle_aura_palette_values(", source)
    assert "rc_runtime_is_ios16()" in palette
    assert "gEagleIOS16IslandRendererActive" in palette
    assert "gEagleIOS16DockRendererActive" in palette
    assert "? eagle_dock_palette_color(" in palette
    assert '? eagle_main_msg(proc, color, "CGColor"' in palette
    animation = body("static bool eagle_add_aura_palette(", source)
    assert "? (ios16Candidate" in animation
    assert "? (ios16Candidate\n            ? values" in animation

    dock_host = body("static uint64_t eagle_aura_dock_view_ios16(", source)
    ordered(
        dock_host,
        "!eagle_ios16_is_iphone_hardware()) return 0;",
        '"SBIconController"',
    )
    assert '"SBDockView"' in dock_host
    assert "object_getClass, dock) == dockClass" in dock_host
    assert "superview && eagle_main_msg(" in dock_host
    assert '"isDescendantOfView:", rootView' in dock_host
    assert "window == rootWindow" in dock_host
    assert "bool ready = exact && rootOwned && boundsRead" in dock_host
    assert '"UIWindow"' in dock_host
    assert '"isKindOfClass:", windowClass' in dock_host
    assert "bool boundsRead = windowMatches &&" in dock_host
    for bound in (
        "bounds.size.width >= 250.0", "bounds.size.width <= 600.0",
        "bounds.size.height >= 50.0", "bounds.size.height <= 180.0",
    ):
        assert bound in dock_host
    assert "if (ready) return dock;" in dock_host
    assert "objc_release, dock" in dock_host
    assert "addSubview:" not in dock_host and "removeFromSuperview" not in dock_host

    aura = body("int eagle_set_aura_studio(", source)
    assert "eagle_aura_dock_view_ios16(proc)" in aura
    assert "eagle_aura_apply_dock_ios16(" in aura
    assert "eagle_aura_restore_dock_ios26(" in aura
    assert "if (dockRequested && dock)" in aura
    assert "ios26DockOwnership.object = dock;" in aura
    dock_apply = body("static int eagle_aura_apply_dock_ios26(", source)
    assert "bool readback" in dock_apply
    assert "result = 1;" in dock_apply
    dock_restore = body("static int eagle_aura_restore_dock_ios26(", source)
    assert "after.count == 0" in dock_restore
    snapshot = body(
        "eagle_aura_ios26_dock_snapshot(RemoteCall *proc, uint64_t dock)", source)
    assert "eagle_aura_is_dock_tag(tag)" in snapshot
    battery = body("int eagle_set_battery_aura(", source)
    assert "if (iosMajor < 17 || iosMajor > 18)" in battery


def reject_mutation(function: str, before: str, after: str) -> None:
    original = body(function)
    assert original.count(before) == 1, (function, before, original.count(before))
    mutant = SOURCE.replace(original, original.replace(before, after), 1)
    try:
        verify_critical_guards(mutant)
    except AssertionError:
        return
    raise AssertionError(f"contract accepted mutation in {function}: {before}")


verify_critical_guards(SOURCE)
mutations = (
    ("static bool eagle_aura_uses_iphone14_pro_geometry(",
     'strcmp(systemInfo.machine, "iPhone15,2") == 0',
     'strcmp(systemInfo.machine, "iPhone15,4") == 0'),
    ("static bool eagle_ios16_is_iphone_hardware(",
     'strncmp(systemInfo.machine, "iPhone", 6) == 0',
     'strncmp(systemInfo.machine, "iPad", 4) == 0'),
    ("static int eagle_set_island_aura_ios16_candidate(",
     "if (!eagle_aura_uses_iphone14_pro_geometry()) return -2;",
     "if (false) return -2;"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "!eagle_ios16_is_iphone_hardware()) return 0;",
     "false) return 0;"),
    ("static int eagle_retain_visible_aperture_windows(",
     '"SBSystemApertureWindow"', '"UIWindow"'),
    ("static int eagle_retain_visible_aperture_windows(",
     "&& visibilityRead;", ";"),
    ("static uint64_t eagle_ios16_island_host(",
     "bounds.size.width >= 250.0", "bounds.size.width >= 0.0"),
    ("static int eagle_set_island_aura_ios16_candidate(",
     "if (!parent) return mode == 0 ? -18 : -2;",
     "if (false) return mode == 0 ? -18 : -2;"),
    ("static int eagle_set_island_aura_ios16_candidate(",
     "if (!read || stale || !proc.healthy ||",
     "if (stale || !proc.healthy ||"),
    ("static int eagle_set_island_aura_ios16_candidate(",
     "return verified ? 0 : -18;", "return 0;"),
    ("static uint64_t eagle_aura_palette_values(",
     "? eagle_dock_palette_color(", "? eagle_remote_rgba("),
    ("static bool eagle_add_aura_palette(",
     "? (ios16Candidate\n            ? values",
     "? (ios16Candidate\n            ? eagle_aura_palette_values(proc, 1.0, phaseOffset, mode)"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "object_getClass, dock) == dockClass",
     "object_getClass, dock) != dockClass"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "superview && eagle_main_msg(", "true && eagle_main_msg("),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "window == rootWindow", "window != rootWindow"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "bool ready = exact && rootOwned && boundsRead",
     "bool ready = exact && boundsRead"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "bool boundsRead = windowMatches &&",
     "bool boundsRead = true &&"),
    ("static uint64_t eagle_aura_dock_view_ios16(",
     "bounds.size.height <= 180.0", "bounds.size.height <= 500.0"),
    ("int eagle_set_aura_studio(",
     "eagle_aura_apply_dock_ios16(", "eagle_aura_install_dock("),
    ("static int eagle_aura_apply_dock_ios26(",
     "bool readback", "bool unchecked"),
    ("static int eagle_aura_restore_dock_ios26(",
     "after.count == 0", "after.count >= 0"),
    ("eagle_aura_ios26_dock_snapshot(RemoteCall *proc, uint64_t dock)",
     "eagle_aura_is_dock_tag(tag)", "true"),
    ("int eagle_set_battery_aura(",
     "if (iosMajor < 17 || iosMajor > 18)",
     "if (iosMajor < 16 || iosMajor > 18)"),
)
for function, before, after in mutations:
    reject_mutation(function, before, after)

print(
    "PASS: iOS 16 Island/Dock native hosts, tagged transactions, Battery guard "
    f"and {len(mutations)} rejected safety mutations"
)
