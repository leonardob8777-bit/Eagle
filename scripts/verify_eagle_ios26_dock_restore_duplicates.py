#!/usr/bin/env python3
"""Run the real iOS 26 Dock Restore snapshot against duplicate-tag mocks.

This checks selective removal and retry after a partial failure. It does not
execute the SpringBoard host discovery or RemoteCall transport on a device.
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()


def function(marker: str) -> str:
    start = SOURCE.index(marker)
    opening = SOURCE.index("{", start)
    depth = 1
    cursor = opening + 1
    while depth:
        if cursor >= len(SOURCE):
            raise AssertionError("unterminated native function")
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


struct_start = SOURCE.index("typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t views[16];")
struct_end = SOURCE.index("} EagleAuraIOS26DockSnapshot;", struct_start) + len("} EagleAuraIOS26DockSnapshot;")
snapshot_type = SOURCE[struct_start:struct_end]
apply_struct_start = SOURCE.index("typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t snapshot;")
apply_struct_end = SOURCE.index("} EagleAuraDockChildren;", apply_struct_start) + len("} EagleAuraDockChildren;")
apply_type = SOURCE[apply_struct_start:apply_struct_end]
assign_child = function("static bool eagle_aura_assign_dock_child(")
snapshot_release = function("static void eagle_aura_ios26_dock_snapshot_release(")
verified_read = function("static uint64_t eagle_aura_ios26_dock_read(")
apply_snapshot = function("static EagleAuraDockChildren eagle_aura_ios26_read_dock_children(")
snapshot = function("static EagleAuraIOS26DockSnapshot\neagle_aura_ios26_dock_snapshot(")
restore = function("static int eagle_aura_restore_dock_ios26(")
assert "result.views[result.count] = owned;" in snapshot
assert "after.count == 0" in restore
assert "eagle_aura_ios26_dock_read(" in apply_snapshot
assert "remote_msg(" not in apply_snapshot
assert function("static int eagle_aura_apply_dock_ios26(").count(
    "eagle_aura_ios26_read_dock_children(proc, dock)") == 2

fixture = r'''
#import <Foundation/Foundation.h>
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

// This fixture exercises the unchanged iOS 26 body. The separate real-UIKit
// fixture covers the new dual-host iOS 27 dispatch and cleanup.
static NSInteger rc_runtime_ios_major_version(void) { return 26; }
static int eagle_aura_restore_dock_ios27(RemoteCall *proc, uint64_t dock) {
    (void)proc; (void)dock;
    return -777; // Any accidental dispatch to this route fails every receipt.
}

static const NSInteger kEagleDockAuraTag = 0xEA725;
static const NSInteger kEagleDockAuraGlowTag = 0xEA726;
static const NSInteger kEagleDockAuraStagingTag = 0xEA727;
static const NSInteger kEagleDockAuraGlowStagingTag = 0xEA728;
static const NSInteger kEagleDockAuraRollbackTag = 0xEA729;
static const NSInteger kEagleDockAuraGlowRollbackTag = 0xEA72A;
static struct {
    bool budgetExceeded;
    bool cleanupBudgetExceeded;
    bool lastMainReturnReadSucceeded;
} gEagleRuntimeCache;
static bool gAttached[128];
static NSInteger gTag[128];
static int gRetainCount[128];
static int gFailRemoveView;
static int gStockRemovalCount;
static int gCountReadCalls;
static int gFailCountReadOnCall;

static void resetMock(void) {
    memset(gAttached, 0, sizeof(gAttached));
    memset(gTag, 0, sizeof(gTag));
    memset(gRetainCount, 0, sizeof(gRetainCount));
    gAttached[10] = gAttached[11] = gAttached[12] = true;
    gTag[10] = gTag[11] = kEagleDockAuraTag; // Interrupted promotion.
    gTag[12] = 12345; // Stock child must never be removed.
    gFailRemoveView = 0;
    gStockRemovalCount = 0;
    gCountReadCalls = 0;
    gFailCountReadOnCall = 0;
    gEagleRuntimeCache.budgetExceeded = false;
    gEagleRuntimeCache.cleanupBudgetExceeded = false;
}
static int attachedCount(void) {
    int count = 0;
    for (int view = 10; view <= 12; view++) count += gAttached[view];
    return count;
}
static uint64_t attachedAt(int index) {
    for (int view = 10; view <= 12; view++) {
        if (gAttached[view] && index-- == 0) return (uint64_t)view;
    }
    return 0;
}
static void mock_release(RemoteCall *proc, uint64_t view) {
    (void)proc;
    if (view < 128) gRetainCount[view]--;
}
#define RemoteArbCall(proc, function, view) mock_release(proc, view)
static void eagle_aura_trace(const char *stage, const char *format, ...) {
    (void)stage; (void)format;
}
static void eagle_aura_trace_module_exception(const char *stage,
                                               NSException *exception) {
    (void)stage; (void)exception;
}
static bool eagle_aura_is_dock_tag(NSInteger tag) {
    return tag == kEagleDockAuraTag || tag == kEagleDockAuraGlowTag ||
        tag == kEagleDockAuraStagingTag ||
        tag == kEagleDockAuraGlowStagingTag ||
        tag == kEagleDockAuraRollbackTag ||
        tag == kEagleDockAuraGlowRollbackTag;
}
static uint64_t eagle_cached_sel(RemoteCall *proc, const char *selector) {
    (void)proc;
    if (!strcmp(selector, "subviews")) return 1;
    if (!strcmp(selector, "count")) return 2;
    if (!strcmp(selector, "objectAtIndex:")) return 3;
    if (!strcmp(selector, "tag")) return 4;
    return 0;
}
static uint64_t remote_msg(RemoteCall *proc, uint64_t receiver,
                           uint64_t selector, uint64_t a, uint64_t b,
                           uint64_t c, uint64_t d) {
    (void)proc; (void)b; (void)c; (void)d;
    if (receiver == 400 && selector == 1) return 700;
    if (receiver == 700 && selector == 2) return attachedCount();
    if (receiver == 700 && selector == 3) return attachedAt((int)a);
    if (receiver < 128 && selector == 4) return (uint64_t)gTag[receiver];
    return 0;
}
static uint64_t eagle_main_read(RemoteCall *proc, uint64_t receiver,
                                const char *selector, uint64_t a,
                                uint64_t b, uint64_t c, uint64_t d,
                                bool *readOut) {
    (void)proc; (void)b; (void)c; (void)d;
    *readOut = true;
    gEagleRuntimeCache.lastMainReturnReadSucceeded = true;
    if (!strcmp(selector, "subviews") && receiver == 400) return 700;
    if (!strcmp(selector, "count") && receiver == 700) {
        gCountReadCalls++;
        if (gCountReadCalls == gFailCountReadOnCall) {
            gEagleRuntimeCache.lastMainReturnReadSucceeded = false;
            return 0;
        }
        return attachedCount();
    }
    if (!strcmp(selector, "objectAtIndex:") && receiver == 700) {
        return attachedAt((int)a);
    }
    if (!strcmp(selector, "tag") && receiver < 128) {
        return (uint64_t)gTag[receiver];
    }
    *readOut = false;
    gEagleRuntimeCache.lastMainReturnReadSucceeded = false;
    return 0;
}
static uint64_t eagle_main_msg(RemoteCall *proc, uint64_t receiver,
                               const char *selector, uint64_t a, uint64_t b,
                               uint64_t c, uint64_t d) {
    (void)proc; (void)a; (void)b; (void)c; (void)d;
    if (!strcmp(selector, "retain") && receiver < 128) {
        gRetainCount[receiver]++;
        return receiver;
    }
    return 0;
}
static bool eagle_aura_ios26_dock_view_matches(RemoteCall *proc,
                                                uint64_t view,
                                                uint64_t dock,
                                                NSInteger tag) {
    (void)proc;
    return dock == 400 && view < 128 && gAttached[view] &&
        gTag[view] == tag;
}
static bool eagle_main_send(RemoteCall *proc, uint64_t receiver,
                            const char *selector, uint64_t a, uint64_t b,
                            uint64_t c, uint64_t d) {
    (void)proc; (void)a; (void)b; (void)c; (void)d;
    if (strcmp(selector, "removeFromSuperview")) return false;
    if (receiver == (uint64_t)gFailRemoveView) {
        gFailRemoveView = 0;
        return false;
    }
    if (receiver == 12) gStockRemovalCount++;
    if (receiver < 128) gAttached[receiver] = false;
    return true;
}
static void eagle_cleanup_scope_begin(RemoteCall *proc) { (void)proc; }
static void eagle_cleanup_scope_end(RemoteCall *proc) { (void)proc; }

/* EXTRACTED_TYPE */
/* EXTRACTED_APPLY_TYPE */
/* EXTRACTED_ASSIGN_CHILD */
/* EXTRACTED_RELEASE */
/* EXTRACTED_VERIFIED_READ */
/* EXTRACTED_APPLY_SNAPSHOT */
/* EXTRACTED_SNAPSHOT */
/* EXTRACTED_RESTORE */

int main(void) {
    @autoreleasepool {
        RemoteCall *proc = [RemoteCall new];
        proc.healthy = YES;
        resetMock();
        if (eagle_aura_restore_dock_ios26(proc, 400) != 0 ||
            gAttached[10] || gAttached[11] || !gAttached[12] ||
            gStockRemovalCount || gRetainCount[10] || gRetainCount[11]) {
            return 1;
        }
        if (eagle_aura_restore_dock_ios26(proc, 400) != 0 ||
            !gAttached[12] || gStockRemovalCount) return 2;

        resetMock();
        gFailRemoveView = 10;
        if (eagle_aura_restore_dock_ios26(proc, 400) != -19 ||
            !gAttached[10] || gAttached[11] || !gAttached[12] ||
            gStockRemovalCount || gRetainCount[10] || gRetainCount[11]) {
            return 3;
        }
        if (eagle_aura_restore_dock_ios26(proc, 400) != 0 ||
            gAttached[10] || !gAttached[12] || gStockRemovalCount ||
            gRetainCount[10]) return 4;

        resetMock();
        gFailCountReadOnCall = 1; // Before-scan: no theme mutation.
        if (eagle_aura_restore_dock_ios26(proc, 400) != -19 ||
            !gAttached[10] || !gAttached[11] || !gAttached[12] ||
            gStockRemovalCount) return 5;

        resetMock();
        gFailCountReadOnCall = 2; // After-scan: zero without return receipt.
        if (eagle_aura_restore_dock_ios26(proc, 400) != -19 ||
            gAttached[10] || gAttached[11] || !gAttached[12] ||
            gStockRemovalCount || gRetainCount[10] ||
            gRetainCount[11]) return 6;
        if (eagle_aura_restore_dock_ios26(proc, 400) != 0 ||
            !gAttached[12] || gStockRemovalCount) return 7;

        // Apply's before/after snapshots must use the main-thread receipt
        // reader too. A failed zero count is not an empty Dock.
        resetMock();
        gTag[11] = kEagleDockAuraGlowTag;
        EagleAuraDockChildren before =
            eagle_aura_ios26_read_dock_children(proc, 400);
        if (!before.verified || before.outline != 10 ||
            before.glow != 11 || before.childCount != 3) return 8;
        resetMock();
        EagleAuraDockChildren duplicate =
            eagle_aura_ios26_read_dock_children(proc, 400);
        if (duplicate.verified) return 9;
        resetMock();
        gFailCountReadOnCall = 1;
        EagleAuraDockChildren unread =
            eagle_aura_ios26_read_dock_children(proc, 400);
        if (unread.verified || unread.childCount != 0) return 10;
        resetMock();
        gAttached[10] = gAttached[11] = gAttached[12] = false;
        EagleAuraDockChildren empty =
            eagle_aura_ios26_read_dock_children(proc, 400);
        if (!empty.verified || empty.childCount != 0) return 11;
    }
    return 0;
}
'''
for marker, value in (
    ("/* EXTRACTED_TYPE */", snapshot_type),
    ("/* EXTRACTED_APPLY_TYPE */", apply_type),
    ("/* EXTRACTED_ASSIGN_CHILD */", assign_child),
    ("/* EXTRACTED_RELEASE */", snapshot_release),
    ("/* EXTRACTED_VERIFIED_READ */", verified_read),
    ("/* EXTRACTED_APPLY_SNAPSHOT */", apply_snapshot),
    ("/* EXTRACTED_SNAPSHOT */", snapshot),
    ("/* EXTRACTED_RESTORE */", restore),
):
    fixture = fixture.replace(marker, value)

with tempfile.TemporaryDirectory(prefix="eagle-ios26-dock-restore-") as temporary:
    source = Path(temporary) / "Restore.m"
    binary = Path(temporary) / "restore"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-fmodules", "-x", "objective-c",
        "-framework", "Foundation", str(source), "-o", str(binary),
    ], check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)

print("PASS: extracted iOS 26 Apply reads Dock on main with receipts; Restore handles duplicates, stock, partial removal and failed zero-count reads")
