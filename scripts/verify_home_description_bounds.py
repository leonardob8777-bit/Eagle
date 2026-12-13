#!/usr/bin/env python3
"""Exercise the production Home hierarchy scanners with bounded fake remote strings."""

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
        "static int eagle_home_icon_lists_from_description(",
        "static int eagle_home_icon_views_from_description(",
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
    return 0;
}
static size_t fake_remote_strnlen(uint64_t address, size_t limit) {
    scannedLimit = limit;
    return strnlen((const char *)(uintptr_t)address, limit);
}
#define RemoteArbCall(proc, fn, ...) fake_remote_strnlen(__VA_ARGS__)
static void eagle_home_icon_trace(const char *stage, const char *format, ...) {
    (void)stage; (void)format;
}
static void eagle_append_unique_pointer(uint64_t *output, int *count,
                                        int capacity, uint64_t candidate) {
    if (!output || !count || !candidate || *count >= capacity) return;
    for (int index = 0; index < *count; index++) {
        if (output[index] == candidate) return;
    }
    output[(*count)++] = candidate;
}

/* ACTUAL_SCANNERS */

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

        currentDescription = "<SBIconListView: 0x1000>";
        check(eagle_home_icon_lists_from_description(proc, 1, 1, output, &count, 4) == 1 &&
              count == 1 && output[0] == 0x1000 && remoteReads == 1 &&
              scannedLimit == 2 * 1024 * 1024 + 1,
              "ordinary root hierarchy remains readable");

        const size_t rootLimit = 2 * 1024 * 1024;
        char *oversizedRoot = descriptionWithToken("<SBIconListView: 0x1000>", rootLimit + 1);
        currentDescription = oversizedRoot;
        remoteReads = 0;
        count = 0;
        memset(output, 0, sizeof(output));
        check(eagle_home_icon_lists_from_description(proc, 1, 1, output, &count, 4) == -8 &&
              count == 0 && remoteReads == 0 && scannedLimit == rootLimit + 1,
              "oversized root is rejected before copying or parsing its early token");
        free(oversizedRoot);

        const size_t iconLimit = 1024 * 1024;
        currentDescription = "<SBIconView: 0x2000>";
        remoteReads = 0;
        memset(output, 0, sizeof(output));
        check(eagle_home_icon_views_from_description(proc, 1, output, 4) == 1 &&
              output[0] == 0x2000 && remoteReads == 1 && scannedLimit == iconLimit + 1,
              "ordinary icon hierarchy remains readable");

        char *oversizedIcons = descriptionWithToken("<SBIconView: 0x2000>", iconLimit + 1);
        currentDescription = oversizedIcons;
        remoteReads = 0;
        memset(output, 0, sizeof(output));
        check(eagle_home_icon_views_from_description(proc, 1, output, 4) == -8 &&
              remoteReads == 0 && output[0] == 0 && scannedLimit == iconLimit + 1,
              "oversized icon hierarchy is rejected before copying or parsing");
        free(oversizedIcons);

        puts("PASS: bounded remote scans preserve ordinary Home discovery and reject oversized partial hierarchies before remoteRead");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-home-description-bounds-") as directory:
    work = Path(directory)
    code = work / "Verify.m"
    code.write_text(fixture.replace("/* ACTUAL_SCANNERS */", functions))
    executable = work / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         str(code), "-framework", "Foundation", "-o", str(executable)],
        check=True, timeout=60,
    )
    subprocess.run([str(executable)], check=True, timeout=20)
