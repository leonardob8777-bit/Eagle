#!/usr/bin/env python3
"""Check the iOS 26 native renderer's fail-before-write and restore ordering.

This is a source-level safety check. It cannot execute RemoteCall or prove a
visible effect on an iPhone.
"""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "EagleSources/kexploit/pe/rc.m").read_text()


def body(marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    index = opening + 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[opening:index]


def ordered(text: str, *needles: str) -> None:
    offset = 0
    for needle in needles:
        found = text.find(needle, offset)
        assert found >= 0, f"missing or out of order: {needle}"
        offset = found + len(needle)


island = body("int eagle_set_island_aura(")
island26 = island[island.index("if (ios26Candidate) {"):
                  island.index("// iOS 17 gets a deliberately bounded compatibility route.")]
ordered(
    island26,
    "if (!hostReady) return mode == 0 ? -18 : -2;",
    "if (mode == 0) {",
    "eagle_remove_island_fallback(",
    "return 0;",
    "const NSInteger staleTags[]",
    "if (!tagRead || stale || !proc.healthy ||",
    "return -24;",
    "eagle_install_island_fallback(",
)
apply26 = island26[island26.index("const NSInteger staleTags[]"):]
assert "eagle_remove_island_fallback(" not in apply26
assert "if (mode == 3) return -17;" in island26
assert "if (iosMajor == 17)" in island
assert "if (iosMajor == 18)" in island
assert "if (iosMajor >= 18)" not in island

fallback_wrapper = body("static bool eagle_install_island_fallback(")
assert "eagle_install_island_decoration(proc, parent, fullColor, tintColor, mode, false)" in fallback_wrapper
fallback = body("static bool eagle_install_island_decoration(")
assert "oldAura = eagle_main_msg(proc, oldAura, \"retain\"" in fallback
assert "eagle_rollback_island_fallback_candidate(" in fallback
assert "kEagleIslandAuraRollbackTag" in fallback
assert "kEagleIslandAuraTag" in fallback

dock_host = body("static uint64_t eagle_aura_dock_view_ios26(")
ordered(
    dock_host,
    "\"SBRootFolderView\"",
    "\"SBDockView\"",
    "\"dockView\"",
    "bool dockMatches",
    "bool boundsRead",
    "if (ready) return dock;",
    "if (proc.healthy && !proc.lastCallTimedOut) {",
    "eagle_aura_dock_view_ios27_fallback(proc, dockClass)",
    "return 0;",
)
assert '"dockListView"' not in dock_host

overlay = body("static bool eagle_aura_install_overlay(")
ordered(
    overlay,
    'uint64_t view = eagle_main_msg(proc, viewClass, "new"',
    "bool callerOwnsView = installedViewOut && view;",
    "if (callerOwnsView) *installedViewOut = view;",
    '"addSubview:"',
    "bool installed = verifiedRead && verified",
    "if (!installed) {",
    "if (!callerOwnsView) RemoteArbCall(proc, objc_release, view);",
)
assert "if (view && !callerOwnsView)" in overlay
assert "if (!callerOwnsView) {" in overlay

dock_apply = body("static int eagle_aura_apply_dock_ios26(")
ordered(
    dock_apply,
    "eagle_aura_ios26_read_dock_children(proc, dock)",
    "if (!children.verified)",
    "if (children.outlineStaging ||",
    "eagle_aura_install_overlay(",
    "kEagleDockAuraGlowStagingTag",
    "eagle_aura_install_overlay(",
    "kEagleDockAuraStagingTag",
    "eagle_verify_island_pulse(proc, outlineLayer)",
    "eagle_verify_island_pulse(proc, glowLayer)",
    "if (!eagle_aura_ios26_dock_view_matches(",
    "EagleAuraDockChildren stagedState =",
    "stagedState.outlineStaging != stagedOutline",
    "bool oldRetagged",
    "bool promoted",
    "bool readback",
    "oldDetachAttempted = oldOutline || oldGlow;",
    "bool oldDetached",
    "result = 1;",
    "} @finally {",
    "bool outlineRemoved =",
    "bool glowRemoved =",
    "bool stagedRemoved = outlineRemoved && glowRemoved;",
    "eagle_aura_ios26_restore_prior_dock_view(",
    "if (!rollbackVerified || oldDetachAttempted) result = -24;",
)
assert "eagle_aura_reset_working_dock_layer(" not in dock_apply
assert dock_apply.count("eagle_aura_ios26_read_dock_children(proc, dock)") == 2
assert "eagle_aura_read_dock_children(proc, dock)" not in dock_apply
assert "\"setClipsToBounds:\"" not in dock_apply
assert "return -20;" in dock_apply
assert dock_apply.split("} @finally {", 1)[1].count('"removeFromSuperview"') >= 2

dock_restore = body("static int eagle_aura_restore_dock_ios26(")
verified_read = body("static uint64_t eagle_aura_ios26_dock_read(")
assert "gEagleRuntimeCache.lastMainReturnReadSucceeded" in verified_read
assert "eagle_main_read(" in verified_read
restore_snapshot = body("eagle_aura_ios26_dock_snapshot(RemoteCall *proc, uint64_t dock)")
ordered(
    restore_snapshot,
    '"subviews"',
    "if (!subviewsRead || !subviews || !countRead ||",
    "count > 16",
    "for (uint64_t index = 0;",
    '"objectAtIndex:"',
    '"tag"',
    "if (!childRead || !child || !tagRead)",
    "eagle_aura_is_dock_tag(tag)",
    '"retain"',
    "result.views[result.count] = owned;",
    "result.count++;",
    "eagle_aura_ios26_dock_view_matches(",
    "result.verified =",
)
assert "eagle_aura_assign_dock_child" not in restore_snapshot
ordered(
    dock_restore,
    "eagle_aura_ios26_dock_snapshot(proc, dock)",
    "if (!owned.verified) break;",
    "for (int index = 0; index < owned.count; index++)",
    "eagle_aura_ios26_dock_view_matches(",
    '"removeFromSuperview"',
    "eagle_aura_ios26_dock_snapshot(proc, dock)",
    "bool verified = allSent && after.verified &&",
    "after.count == 0",
    "result = verified ? 0 : -19;",
)

aura = body("int eagle_set_aura_studio(")
assert "rc_runtime_is_ios26_effect_candidate()" in aura
assert "eagle_aura_dock_view_ios26(proc)" in aura
assert "eagle_aura_apply_dock_ios26(" in aura
assert "eagle_aura_restore_dock_ios26(" in aura
assert "eagle_aura_dock_view(proc)" in aura
assert "eagle_aura_install_dock(" in aura

print(
    "PASS: native iOS 26 guards, host failures, staged rollback, "
    "tag Restore and separate iOS 17/18 routes"
)
