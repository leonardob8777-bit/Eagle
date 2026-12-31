#!/usr/bin/env python3
"""Fault-inject the real Dock overlay helper and its iOS 26 finally cleanup.

The extracted Objective-C code runs against a tiny in-process RemoteCall mock.
It tests pointer ownership and cleanup ordering after a staging view was
attached but failed readback; it does not execute SpringBoard or RemoteCall.
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()


def balanced_block(text: str, opening: int) -> tuple[str, int]:
    depth = 1
    cursor = opening + 1
    while depth:
        if cursor >= len(text):
            raise AssertionError("unterminated native block")
        depth += (text[cursor] == "{") - (text[cursor] == "}")
        cursor += 1
    return text[opening + 1:cursor - 1], cursor


def function(marker: str) -> str:
    start = SOURCE.index(marker)
    opening = SOURCE.index("{", start)
    _, end = balanced_block(SOURCE, opening)
    return SOURCE[start:end]


overlay = function("static bool eagle_aura_install_overlay(")
apply = function("static int eagle_aura_apply_dock_ios26(")
finally_marker = "} @finally {"
assert apply.count(finally_marker) == 1
opening = apply.index(finally_marker) + len(finally_marker) - 1
cleanup, _ = balanced_block(apply, opening)
assert "if (!callerOwnsView) RemoteArbCall(proc, objc_release, view);" in overlay
assert "bool outlineRemoved =" in cleanup and "bool glowRemoved =" in cleanup
plane_end = SOURCE.index("} EagleAuraDockIconPlane;") + len("} EagleAuraDockIconPlane;")
plane_start = SOURCE.rfind("typedef struct {", 0, plane_end)
plane_type = SOURCE[plane_start:plane_end]

fixture = r'''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

@interface RemoteCall : NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end

/* EXTRACTED_ICON_PLANE */

static const NSInteger kEagleDockAuraStagingTag = 0xEA727;
static const NSInteger kEagleDockAuraGlowStagingTag = 0xEA728;
static const NSInteger kEagleDockAuraTag = 0xEA725;
static const NSInteger kEagleDockAuraGlowTag = 0xEA726;
static bool gEagleIOS16DockRendererActive = false;
// This ownership fixture deliberately exercises the established iOS 26 path.
static NSInteger rc_runtime_ios_major_version(void) { return 26; }
static struct { bool budgetExceeded; bool cleanupBudgetExceeded; } gEagleRuntimeCache;
static uint64_t gSuperview[4096];
static uint64_t gTag[4096];
static int gReleaseCount[4096];
static int gRemoveAttempts;
static int gFailedRemoves;
static uint64_t gNextView;

static void resetMock(int failedRemoves) {
    memset(gSuperview, 0, sizeof(gSuperview));
    memset(gTag, 0, sizeof(gTag));
    memset(gReleaseCount, 0, sizeof(gReleaseCount));
    gRemoveAttempts = 0;
    gFailedRemoves = failedRemoves;
    gNextView = 10;
    gEagleRuntimeCache.budgetExceeded = false;
    gEagleRuntimeCache.cleanupBudgetExceeded = false;
}
static void mock_release(RemoteCall *proc, uint64_t view) {
    (void)proc;
    if (view < 4096) gReleaseCount[view]++;
}
#define RemoteArbCall(proc, function, view) mock_release(proc, view)

static void eagle_aura_trace(const char *stage, const char *format, ...) {
    (void)stage; (void)format;
}
static bool eagle_aura_is_dock_tag(NSInteger tag) {
    return tag == kEagleDockAuraStagingTag ||
        tag == kEagleDockAuraGlowStagingTag;
}
static void eagle_aura_remove_overlay(RemoteCall *proc, uint64_t parent,
                                      NSInteger tag) {
    (void)proc; (void)parent; (void)tag;
}
static uint64_t eagle_cached_class(RemoteCall *proc, const char *name) {
    (void)proc; (void)name; return 500;
}
static uint64_t eagle_cached_sel(RemoteCall *proc, const char *name) {
    (void)proc;
    if (!strcmp(name, "superview")) return 1;
    if (!strcmp(name, "tag")) return 2;
    if (!strcmp(name, "borderColor")) return 3;
    return 4;
}
static uint64_t eagle_main_msg(RemoteCall *proc, uint64_t object,
                               const char *selector, uint64_t a, uint64_t b,
                               uint64_t c, uint64_t d) {
    (void)proc; (void)a; (void)b; (void)c; (void)d;
    if (!strcmp(selector, "new")) return gNextView++;
    if (!strcmp(selector, "layer")) return object + 100;
    return 600;
}
static uint64_t eagle_main_read(RemoteCall *proc, uint64_t object,
                                const char *selector, uint64_t a, uint64_t b,
                                uint64_t c, uint64_t d, bool *succeededOut) {
    (void)proc; (void)object; (void)selector; (void)a; (void)b;
    (void)c; (void)d; (void)succeededOut;
    // The iOS 26 fixture must never enter the iOS 16-specific read path.
    __builtin_trap();
}
static uint64_t remote_msg(RemoteCall *proc, uint64_t object,
                           uint64_t selector, uint64_t a, uint64_t b,
                           uint64_t c, uint64_t d) {
    (void)proc; (void)a; (void)b; (void)c; (void)d;
    if (selector == 1) return gSuperview[object];
    if (selector == 2) return gTag[object];
    if (selector == 3) return 0; // Fault: borderColor readback fails after attach.
    return 600;
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *proc,
                                              uint64_t object,
                                              const char *selector,
                                              uint64_t a, uint64_t b,
                                              uint64_t c, uint64_t d) {
    (void)proc; (void)object; (void)selector;
    (void)a; (void)b; (void)c; (void)d;
    return 600;
}
static void remote_setCGRect(RemoteCall *proc, uint64_t object,
                             uint64_t selector, CGRect frame) {
    (void)proc; (void)object; (void)selector; (void)frame;
}
static bool eagle_main_set_rect(RemoteCall *proc, uint64_t object,
                                const char *selector, CGRect rect) {
    (void)proc; (void)object; (void)selector; (void)rect; return true;
}
static bool eagle_main_set_size(RemoteCall *proc, uint64_t object,
                                const char *selector, CGSize size) {
    (void)proc; (void)object; (void)selector; (void)size; return true;
}
// This fixture isolates staging ownership at the unchanged100% visual
// default. Real UIKit/0/50/100 opacity is exercised by the full Dock fixture.
static CGFloat eagle_aura_shadow_opacity(int surface, CGFloat base) {
    (void)surface; return base;
}
static bool eagle_main_get_struct(RemoteCall *proc, uint64_t object,
                                  const char *selector, void *value, size_t size) {
    (void)proc; (void)object;
    if (!strcmp(selector, "shadowOpacity") && size == sizeof(float)) {
        *(float *)value = 1.0f; return true;
    }
    return false;
}
static bool eagle_perform_island_update(RemoteCall *proc, uint64_t object,
                                        const char *selector, uint64_t value) {
    (void)proc;
    if (!strcmp(selector, "setTag:")) gTag[object] = value;
    return true;
}
static bool eagle_main_send(RemoteCall *proc, uint64_t object,
                            const char *selector, uint64_t a, uint64_t b,
                            uint64_t c, uint64_t d) {
    (void)proc; (void)b; (void)c; (void)d;
    if (!strcmp(selector, "addSubview:")) gSuperview[a] = object;
    if (!strcmp(selector, "removeFromSuperview")) {
        gRemoveAttempts++;
        if (gRemoveAttempts <= gFailedRemoves) return false;
        gSuperview[object] = 0;
    }
    return true;
}
static bool eagle_set_cgfloat_layer_value(RemoteCall *proc, uint64_t layer,
                                           const char *key, CGFloat value) {
    (void)proc; (void)layer; (void)key; (void)value; return true;
}
static bool eagle_set_decimal_layer_value(RemoteCall *proc, uint64_t layer,
                                           const char *key, const char *value) {
    (void)proc; (void)layer; (void)key; (void)value; return true;
}
static bool eagle_add_island_pulse(RemoteCall *proc, uint64_t layer) {
    (void)proc; (void)layer; return true;
}
static uint64_t eagle_aura_owned_child_with_tag(RemoteCall *proc,
                                                 uint64_t parent,
                                                 NSInteger tag,
                                                 bool *readOut) {
    (void)proc; (void)parent; (void)tag; *readOut = true; return 0;
}
static bool eagle_add_aura_rainbow(RemoteCall *proc, uint64_t layer,
                                   bool tint, int unused) {
    (void)proc; (void)layer; (void)tint; (void)unused; return true;
}
static bool eagle_verify_aura_rainbow(RemoteCall *proc, uint64_t layer,
                                      bool tint) {
    (void)proc; (void)layer; (void)tint; return true;
}
static void eagle_remove_aura_rainbow(RemoteCall *proc, uint64_t layer) {
    (void)proc; (void)layer;
}
static void eagle_cleanup_scope_begin(RemoteCall *proc) { (void)proc; }
static void eagle_cleanup_scope_end(RemoteCall *proc) { (void)proc; }
static bool eagle_aura_view_is_detached(RemoteCall *proc, uint64_t view) {
    (void)proc; return !view || gSuperview[view] == 0;
}
static bool eagle_aura_ios26_restore_prior_dock_view(RemoteCall *proc,
                                                      uint64_t dock,
                                                      uint64_t view,
                                                      NSInteger tag) {
    (void)proc; (void)dock; (void)tag; return view == 0;
}
static bool eagle_aura_dock_position_below_icons(RemoteCall *proc,
    uint64_t dock, uint64_t view, const EagleAuraDockIconPlane *plane, bool artwork) {
    (void)proc; (void)dock; (void)view; (void)plane; (void)artwork;
    return false; // The iOS 26 fixture must never enter the split-host path.
}

/* EXTRACTED_OVERLAY */

static int runExtractedCleanup(RemoteCall *proc, uint64_t dock,
                               uint64_t stagedOutline,
                               uint64_t stagedGlow) {
    int result = -21;
    uint64_t oldOutline = 0;
    uint64_t oldGlow = 0;
    uint64_t oldOutlineParent = dock;
    uint64_t oldGlowParent = dock;
    EagleAuraDockIconPlane iconPlane = {0};
    bool touchedOld = false;
    bool oldDetachAttempted = false;
/* EXTRACTED_CLEANUP */
    return result;
}

static int runCase(int failedRemoves, bool expectFullCleanup) {
    resetMock(failedRemoves);
    RemoteCall *proc = [RemoteCall new];
    proc.healthy = YES;
    uint64_t dock = 400;
    uint64_t stagedGlow = 0;
    uint64_t stagedOutline = 0;
    CGRect frame = CGRectMake(0, 0, 300, 80);
    bool glowReady = eagle_aura_install_overlay(
        proc, dock, kEagleDockAuraGlowStagingTag, frame,
        600, 600, 1, 28, 1, 26, 0, true, "glow", NULL, &stagedGlow, NULL);
    bool outlineReady = eagle_aura_install_overlay(
        proc, dock, kEagleDockAuraStagingTag, frame,
        600, 600, 1, 33, 3, 22, 0, false, "outline", NULL, &stagedOutline, NULL);
    if (glowReady || outlineReady || !stagedGlow || !stagedOutline ||
        stagedGlow == stagedOutline ||
        gReleaseCount[stagedGlow] || gReleaseCount[stagedOutline]) return 1;
    int result = runExtractedCleanup(proc, dock, stagedOutline, stagedGlow);
    if (gReleaseCount[stagedGlow] != 1 ||
        gReleaseCount[stagedOutline] != 1) return 2;
    if (expectFullCleanup) {
        if (result != -21 || gSuperview[stagedGlow] ||
            gSuperview[stagedOutline]) return 3;
    } else {
        if (result != -24 || gSuperview[stagedGlow] ||
            !gSuperview[stagedOutline]) return 4;
    }
    return 0;
}

int main(void) {
    @autoreleasepool {
        // Both helper removals fail; transaction cleanup gets a healthy retry.
        int recovered = runCase(2, true);
        if (recovered) return recovered;
        // Outline cleanup also fails, but glow cleanup must still be tried.
        int uncertain = runCase(3, false);
        if (uncertain) return uncertain + 10;
    }
    return 0;
}
'''

fixture = fixture.replace("/* EXTRACTED_ICON_PLANE */", plane_type)
fixture = fixture.replace("/* EXTRACTED_OVERLAY */", overlay)
fixture = fixture.replace("/* EXTRACTED_CLEANUP */", cleanup)
with tempfile.TemporaryDirectory(prefix="eagle-ios26-dock-staging-") as temporary:
    source = Path(temporary) / "Staging.m"
    binary = Path(temporary) / "staging"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-fmodules", "-x", "objective-c",
        "-framework", "Foundation", "-framework", "CoreGraphics",
        str(source), "-o", str(binary),
    ], check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)

print("PASS: extracted Dock overlay hands off +1 after failed readback; cleanup tries both staged views and reports uncertainty")
