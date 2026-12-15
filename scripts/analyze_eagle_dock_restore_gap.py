#!/usr/bin/env python3
"""Check Dock Restore transport status without a native SpringBoard call.

The fixture extracts the production remove/reset helpers and the early restore
branch of eagle_aura_install_dock. A fake main-thread transport can acknowledge,
drop, or fail to read the existing lookup. Acknowledged no-op removal remains
outside this transport-only test's guarantee.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/pe/rc.m")).read_text()
main_msg = declaration(source, "static uint64_t eagle_main_msg(")
assert main_msg.index("lastMainDispatchSucceeded = false;") < main_msg.index(
    "if (!proc || !proc.creatingExtraThread")
assert main_msg.index("lastMainReturnReadSucceeded = false;") < main_msg.index(
    "if (!proc || !proc.creatingExtraThread")
assert "[proc remoteRead:scratch to:&result size:sizeof(result)]" in main_msg
assert "lastMainReturnReadSucceeded =" in main_msg
remove_marker = next(marker for marker in (
    "static void eagle_aura_remove_dock_overlay(",
    "static bool eagle_aura_remove_dock_overlay(",
) if marker in source)
remove = declaration(source, remove_marker)
reset = declaration(source, "static void eagle_aura_reset_working_dock_layer(")
install = declaration(source, "static bool eagle_aura_install_dock(")
restore_marker = "if (staticMode == 0 || !fullColor) {"
assert install.count(restore_marker) == 1
opening = install.index(restore_marker) + len(restore_marker) - 1
depth = 1
end = opening + 1
while depth:
    depth += (install[end] == "{") - (install[end] == "}")
    end += 1
restore_branch = install[:end] + "\nreturn false; // Fixture excludes the Apply-only tail.\n}\n"

fixture = r'''#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

@interface RemoteCall : NSObject
@property(nonatomic, assign) BOOL healthy;
@property(nonatomic, assign) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end

static const NSInteger kEagleDockAuraTag = 1001;
static const NSInteger kEagleDockAuraGlowTag = 1002;
static bool present[2];
static bool lookupSucceeds;
static bool lookupReadSucceeds;
static bool sendSucceeds;
static bool removeMutates;
static unsigned lookupCount;
static unsigned removeCount;

static struct {
    RemoteCall *proc;
    bool lastMainDispatchSucceeded;
    bool lastMainReturnReadSucceeded;
} gEagleRuntimeCache;

static void eagle_aura_trace(const char *stage, const char *format, ...) {
    (void)stage; (void)format;
}
static uint64_t eagle_cached_sel(RemoteCall *proc, const char *name) {
    (void)proc; (void)name; return 1;
}
static bool eagle_is_dock_gallery_mode(int mode) {
    (void)mode; return false;
}
static uint64_t eagle_main_msg(RemoteCall *proc, uint64_t object,
                               const char *selectorName, uint64_t a0,
                               uint64_t a1, uint64_t a2, uint64_t a3) {
    (void)object; (void)a1; (void)a2; (void)a3;
    gEagleRuntimeCache.proc = proc;
    gEagleRuntimeCache.lastMainDispatchSucceeded = false;
    gEagleRuntimeCache.lastMainReturnReadSucceeded = false;
    if (strcmp(selectorName, "viewWithTag:") == 0) {
        lookupCount++;
        gEagleRuntimeCache.lastMainDispatchSucceeded = lookupSucceeds;
        gEagleRuntimeCache.lastMainReturnReadSucceeded = lookupReadSucceeds;
        if (!lookupSucceeds || !lookupReadSucceeds) return 0;
        if (a0 == (uint64_t)kEagleDockAuraTag) return present[0] ? 1001 : 0;
        if (a0 == (uint64_t)kEagleDockAuraGlowTag) return present[1] ? 1002 : 0;
    }
    return 0;
}
static bool eagle_main_send(RemoteCall *proc, uint64_t object,
                            const char *selectorName, uint64_t a0,
                            uint64_t a1, uint64_t a2, uint64_t a3) {
    (void)proc; (void)a0; (void)a1; (void)a2; (void)a3;
    if (strcmp(selectorName, "removeFromSuperview") == 0) {
        removeCount++;
        if (sendSucceeds && removeMutates) {
            if (object == 1001) present[0] = false;
            if (object == 1002) present[1] = false;
        }
    }
    return sendSucceeds;
}
static void eagle_remove_island_pulse(RemoteCall *proc, uint64_t layer) {
    (void)proc; (void)layer;
}
static void eagle_remove_aura_rainbow(RemoteCall *proc, uint64_t layer) {
    (void)proc; (void)layer;
}
static bool eagle_dock_set_decimal(RemoteCall *proc, uint64_t object,
                                   const char *key, const char *value) {
    (void)proc; (void)object; (void)key; (void)value; return true;
}
''' + remove + "\n" + reset + "\n" + restore_branch + r'''
static void check(bool ok, const char *name) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", name); exit(1); }
}
int main(void) {
    @autoreleasepool {
        RemoteCall *proc = [RemoteCall new];
        proc.healthy = YES;
        lookupSucceeds = true;
        lookupReadSucceeds = true;
        present[0] = present[1] = true;
        sendSucceeds = true;
        removeMutates = true;
        check(eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "ordinary restore succeeds");
        check(!present[0] && !present[1], "ordinary restore detaches both overlays");
        check(lookupCount == 2 && removeCount == 2,
              "ordinary restore preserves two lookups and two removals");

        present[0] = present[1] = true;
        sendSucceeds = false;
        removeMutates = false;
        lookupCount = removeCount = 0;
        check(!eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "failed removal is not reported as Restore success");
        check(present[0] && present[1], "failed transport left overlays attached");
        check(lookupCount == 2 && removeCount == 2,
              "failed removals still attempt both tags");

        sendSucceeds = true;
        lookupSucceeds = false;
        lookupCount = removeCount = 0;
        check(!eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "failed lookup is not treated as absent overlay");
        check(lookupCount == 2 && removeCount == 0,
              "failed lookups do not attempt removal");

        lookupSucceeds = true;
        lookupReadSucceeds = false;
        lookupCount = removeCount = 0;
        check(!eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "failed return read is not treated as absent overlay");
        check(lookupCount == 2 && removeCount == 0,
              "failed return reads do not attempt removal");

        present[0] = present[1] = true;
        lookupReadSucceeds = true;
        sendSucceeds = true;
        removeMutates = false;
        check(eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "acknowledged no-op still reports transport success");
        check(present[0] && present[1], "acknowledged no-op left overlays attached");

        for (int remaining = 0; remaining < 2; remaining++) {
            present[0] = remaining == 0;
            present[1] = remaining == 1;
            sendSucceeds = true;
            removeMutates = false;
            check(eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
                  "acknowledged no-op remains outside transport verification");
        }

        present[0] = present[1] = false;
        sendSucceeds = true;
        removeMutates = true;
        lookupCount = removeCount = 0;
        check(eagle_aura_install_dock(proc, 99, 0, 0, 0, NULL, 0, 0, 0),
              "idempotent Restore succeeds when tags already absent");
        check(lookupCount == 2 && removeCount == 0,
              "idempotent Restore performs no removals");
        printf("PASS: Dock Restore rejects transport failures and preserves idempotence; acknowledged no-op unverified\n");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-dock-restore-readback-") as scratch:
    code = Path(scratch) / "restore.m"
    binary = Path(scratch) / "restore"
    code.write_text(fixture)
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Werror", str(code),
                    "-framework", "Foundation", "-o", str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)
