#!/usr/bin/env python3
"""Run the production native live-icon loops with a controlled local transport."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
native = (ROOT / app_source_path("kexploit/pe/rc.m")).read_text()
shape = declaration(native, "int eagle_apply_live_icon_shape(")
theme = declaration(native, "int eagle_apply_live_icon_theme(")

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

static bool oldOverride[2];
static int clears[2];
static int pushes[2];
static int releases;
static int shapeCalls;
static bool decodeFailure;
static bool failTransfer;
static bool failShapeAfterFirst;

static int iconIndex(uint64_t view) { return view == 101 ? 0 : view == 202 ? 1 : -1; }
static void reset(RemoteCall *proc) {
    proc.healthy = YES;
    proc.lastCallTimedOut = NO;
    oldOverride[0] = oldOverride[1] = true;
    clears[0] = clears[1] = pushes[0] = pushes[1] = 0;
    releases = shapeCalls = 0;
    decodeFailure = failTransfer = failShapeAfterFirst = false;
}
static void require(bool condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static int eagle_collect_icon_views(RemoteCall *proc, uint64_t *out, int capacity) {
    (void)proc;
    require(capacity >= 2, "fixture capacity");
    out[0] = 101; out[1] = 202;
    return 2;
}
static bool eagle_bundle_identifier_for_icon_view(RemoteCall *proc,
    uint64_t view, char *out, size_t capacity) {
    (void)proc;
    const char *name = view == 101 ? "com.fixture.one" : "com.fixture.two";
    require(strlen(name) + 1 <= capacity, "bundle capacity");
    strcpy(out, name);
    return true;
}
static bool eagle_apply_shape_to_icon_view(RemoteCall *proc,
    uint64_t view, int selectedShape, bool flat) {
    (void)view; (void)selectedShape; (void)flat;
    shapeCalls++;
    if (failShapeAfterFirst) proc.healthy = NO;
    return true;
}
static void eagle_clear_live_icon_override(RemoteCall *proc, uint64_t view) {
    (void)proc;
    int index = iconIndex(view);
    require(index >= 0, "known icon clear");
    clears[index]++;
    oldOverride[index] = false;
}
static uint64_t eagle_build_remote_image(RemoteCall *proc, NSData *bytes,
    const char *bundle) {
    (void)bundle;
    if (failTransfer) proc.healthy = NO;
    return bytes.length && !decodeFailure ? 777 : 0;
}
static bool eagle_push_live_image(RemoteCall *proc, uint64_t view,
    uint64_t image, int selectedShape) {
    (void)proc; (void)selectedShape;
    require(image == 777, "prepared image");
    int index = iconIndex(view);
    require(index >= 0, "known icon push");
    pushes[index]++;
    oldOverride[index] = true;
    return true;
}
static uint64_t remote_sel(RemoteCall *proc, const char *name) {
    (void)proc; (void)name; return 1;
}
static uint64_t remote_msg(RemoteCall *proc, uint64_t receiver,
    uint64_t selector, uint64_t a0, uint64_t a1, uint64_t a2, uint64_t a3) {
    (void)proc; (void)receiver; (void)selector;
    (void)a0; (void)a1; (void)a2; (void)a3;
    releases++;
    return 0;
}

/* PRODUCTION_FUNCTIONS */

int main(int argc, char **argv) {
    @autoreleasepool {
        require(argc == 3, "fixture arguments");
        NSString *validPath = [NSString stringWithUTF8String:argv[1]];
        NSString *missingPath = [NSString stringWithUTF8String:argv[2]];
        RemoteCall *proc = [RemoteCall new];

        reset(proc);
        int changed = eagle_apply_live_icon_theme(
            proc, @{ @"com.fixture.one": validPath }, 0);
        require(changed == 1 && clears[0] == 1 && pushes[0] == 1 &&
                clears[1] == 1 && pushes[1] == 0 && releases == 1,
                "valid replacement and explicit restore");

        reset(proc);
        changed = eagle_apply_live_icon_theme(
            proc, @{ @"com.fixture.one": missingPath }, 0);
        require(changed == 0 && oldOverride[0] && clears[0] == 0 &&
                pushes[0] == 0 && !oldOverride[1] && clears[1] == 1,
                "missing replacement preserves previous icon");

        reset(proc); decodeFailure = true;
        changed = eagle_apply_live_icon_theme(
            proc, @{ @"com.fixture.one": validPath }, 0);
        require(changed == 0 && oldOverride[0] && clears[0] == 0 &&
                pushes[0] == 0 && clears[1] == 1,
                "failed decode preserves previous icon");

        reset(proc); failTransfer = true;
        changed = eagle_apply_live_icon_theme(
            proc, @{ @"com.fixture.one": validPath }, 0);
        require(changed == 0 && !proc.healthy && oldOverride[0] && oldOverride[1] &&
                clears[0] == 0 && clears[1] == 0 && releases == 0,
                "unhealthy transport stops without clearing icons or remote cleanup");

        reset(proc); failShapeAfterFirst = true;
        int shaped = eagle_apply_live_icon_shape(proc, 1);
        require(shaped == 1 && shapeCalls == 1 && !proc.healthy,
                "shape loop stops after transport failure");

        puts("PASS: native live icon valid/restore, missing/invalid replacement, unhealthy transport and bounded shape loop");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-live-icon-native-") as directory:
    work = Path(directory)
    valid = work / "valid.png"
    valid.write_bytes(b"fixture image")
    missing = work / "missing.png"
    source = work / "Fixture.m"
    source.write_text(fixture.replace("/* PRODUCTION_FUNCTIONS */", shape + "\n\n" + theme))
    binary = work / "verify"
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
        str(source), "-framework", "Foundation", "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(valid), str(missing)], check=True, timeout=20)
