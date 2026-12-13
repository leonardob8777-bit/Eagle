#!/usr/bin/env python3
"""Run Battery Aura's real remote-string readers against bounded fake memory."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
native = (root / app_source_path("kexploit/pe/rc.m")).read_text()
functions = "\n\n".join(
    declaration(native, marker)
    for marker in (
        "static int eagle_collect_battery_views_from_description(",
        "static bool eagle_battery_read_class_name(",
    )
)

fixture = r'''
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *currentDescription = NULL;
static const char *currentClassName = NULL;
static size_t scannedLimit = 0;
static int remoteReads = 0;

@interface RemoteCall : NSObject
- (BOOL)remoteRead:(uint64_t)address to:(void *)destination size:(size_t)size;
@end
@implementation RemoteCall
- (BOOL)remoteRead:(uint64_t)address to:(void *)destination size:(size_t)size {
    remoteReads++;
    memcpy(destination, (const void *)(uintptr_t)address, size);
    return YES;
}
@end

static bool eagle_main_responds(RemoteCall *proc, uint64_t object, const char *selector) {
    (void)proc; (void)object; (void)selector;
    return true;
}
static uint64_t eagle_main_msg(RemoteCall *proc, uint64_t object, const char *selector,
                               uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    (void)proc; (void)object; (void)a; (void)b; (void)c; (void)d;
    if (strcmp(selector, "recursiveDescription") == 0) return 1;
    if (strcmp(selector, "UTF8String") == 0) return (uint64_t)(uintptr_t)currentDescription;
    if (strcmp(selector, "isKindOfClass:") == 0) return 1;
    return 0;
}
static uint64_t fake_class_getName(uint64_t cls) {
    (void)cls;
    return (uint64_t)(uintptr_t)currentClassName;
}
static size_t fake_strnlen(uint64_t address, size_t limit) {
    scannedLimit = limit;
    return strnlen((const char *)(uintptr_t)address, limit);
}
#define RemoteArbCall(proc, fn, ...) fake_##fn(__VA_ARGS__)
static void eagle_battery_trace(const char *stage, const char *format, ...) {
    (void)stage; (void)format;
}
static bool eagle_battery_is_drawable_view(RemoteCall *proc, uint64_t candidate) {
    (void)proc; (void)candidate;
    return true;
}
static void eagle_append_unique_pointer(uint64_t *output, int *count,
                                        int capacity, uint64_t candidate) {
    if (!output || !count || !candidate || *count >= capacity) return;
    for (int index = 0; index < *count; index++) {
        if (output[index] == candidate) return;
    }
    output[(*count)++] = candidate;
}

/* ACTUAL_READERS */

static void check(bool condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static char *descriptionWithToken(const char *token, size_t length) {
    char *buffer = calloc(length + 1, 1);
    check(buffer != NULL, "allocate description");
    memset(buffer, 'x', length);
    memcpy(buffer, token, strlen(token));
    buffer[length] = '\0';
    return buffer;
}

int main(void) {
    @autoreleasepool {
        RemoteCall *proc = [RemoteCall new];
        uint64_t output[4] = {0};
        int count = 0;
        int wrappers = 0;

        currentDescription = "<UIStatusBarBatteryItemView: 0x1000><BatteryView: 0x3000>";
        check(eagle_collect_battery_views_from_description(
                  proc, 1, 1, "BatteryView", output, &count, 4, &wrappers) == 1 &&
              count == 1 && output[0] == 0x3000 && wrappers == 1 &&
              remoteReads == 1 && scannedLimit == 2 * 1024 * 1024 + 1,
              "ordinary Battery hierarchy remains readable");

        const size_t descriptionLimit = 2 * 1024 * 1024;
        char *oversized = descriptionWithToken("<BatteryView: 0x3000>", descriptionLimit + 1);
        currentDescription = oversized;
        remoteReads = 0;
        count = 0;
        wrappers = 0;
        memset(output, 0, sizeof(output));
        check(eagle_collect_battery_views_from_description(
                  proc, 1, 1, "BatteryView", output, &count, 4, &wrappers) == -8 &&
              count == 0 && wrappers == 0 && remoteReads == 0 &&
              scannedLimit == descriptionLimit + 1,
              "oversized Battery hierarchy rejected before copying or parsing");
        free(oversized);

        char name[128] = {0};
        currentClassName = "EagleBatteryAuraV2_Full_123";
        remoteReads = 0;
        check(eagle_battery_read_class_name(proc, 1, name, sizeof(name)) &&
              strcmp(name, currentClassName) == 0 && remoteReads == 1 &&
              scannedLimit == sizeof(name),
              "ordinary class name remains readable");

        char longName[130];
        memset(longName, 'y', sizeof(longName));
        memcpy(longName, "EagleBatteryAuraV2_", 19);
        longName[sizeof(longName) - 1] = '\0';
        currentClassName = longName;
        remoteReads = 0;
        memset(name, 'z', sizeof(name));
        check(!eagle_battery_read_class_name(proc, 1, name, sizeof(name)) &&
              name[0] == '\0' && remoteReads == 0 && scannedLimit == sizeof(name),
              "overlong class name rejected before reading truncated prefix");

        puts("PASS: Battery hierarchy and class names use bounded remote scans; oversized input never reaches parsing or readback");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-battery-description-bounds-") as directory:
    work = Path(directory)
    code = work / "Verify.m"
    code.write_text(fixture.replace("/* ACTUAL_READERS */", functions))
    executable = work / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         str(code), "-framework", "Foundation", "-o", str(executable)],
        check=True, timeout=60,
    )
    subprocess.run([str(executable)], check=True, timeout=20)
