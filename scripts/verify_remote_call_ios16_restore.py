#!/usr/bin/env python3
"""Exercise RemoteCall's actual iOS 16 restore methods with two sessions."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def method(source: str, signature: str) -> str:
    start = source.index(signature + " {")
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
methods = "\n".join(
    method(source, signature)
    for signature in (
        "- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions",
        "- (void)restoreIOS16ExceptionActions",
        "- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo",
    )
)

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS 0x58
#define RC_IOS16_DEBUG_LOG(...) fprintf(stderr, __VA_ARGS__)

static uint64_t writeAddresses[16];
static uint64_t writeValues[16];
static int writeCount = 0;
static BOOL rc_ios16_write64_in_zone_block(uint64_t address, uint64_t value) {
    assert(writeCount < 16);
    writeAddresses[writeCount] = address;
    writeValues[writeCount] = value;
    writeCount++;
    return YES;
}

@interface RemoteCall : NSObject {
    struct { uint64_t threadRo; uint64_t actions; } _ios16ExceptionActionsRestore[16];
    int _ios16ExceptionActionsRestoreCount;
}
- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions;
- (void)restoreIOS16ExceptionActions;
- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
@end
@implementation RemoteCall
''' + methods + r'''
@end

int main(void) {
    @autoreleasepool {
        RemoteCall *older = [RemoteCall new];
        RemoteCall *newer = [RemoteCall new];
        [older rememberIOS16ExceptionActionsForThreadRo:0x1000 originalActions:0xAA];
        [newer rememberIOS16ExceptionActionsForThreadRo:0x2000 originalActions:0xBB];
        [older restoreIOS16ExceptionActions];
        assert(writeCount == 1 && writeAddresses[0] == 0x1058 && writeValues[0] == 0xAA);
        [older restoreIOS16ExceptionActions];
        assert(writeCount == 1);
        [newer restoreIOS16ExceptionActions];
        assert(writeCount == 2 && writeAddresses[1] == 0x2058 && writeValues[1] == 0xBB);

        [older rememberIOS16ExceptionActionsForThreadRo:0x3000 originalActions:0xCC];
        [older rememberIOS16ExceptionActionsForThreadRo:0x3000 originalActions:0xDD];
        [older rememberIOS16ExceptionActionsForThreadRo:0x4000 originalActions:0xEE];
        [older restoreIOS16ExceptionActionsSkippingThreadRo:0x3000];
        assert(writeCount == 3 && writeAddresses[2] == 0x4058 && writeValues[2] == 0xEE);
        [older restoreIOS16ExceptionActions];
        assert(writeCount == 3);
    }
    puts("PASS: iOS 16 exception restores stay with their RemoteCall session");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-ios16-restore-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
