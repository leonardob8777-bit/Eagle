#!/usr/bin/env python3
"""Run the production unexpected-trap restore branch with reply failures.

The Objective-C fixture uses mocked exception replies. It does not start
DarkSword, attach a handler, or execute on an iPhone.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def braced(source: str, marker: str) -> str:
    assert source.count(marker) == 1, marker
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
branch = braced(source, "if (unexpectedReturnTrap) {")
assert "BOOL restored = statereply(&exc2, &restoreState);" in branch
assert "_originalThreadNeedsRestore" in branch

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define RC_IOS16_DEBUG_LOG(...) do { if (0) fprintf(stderr, __VA_ARGS__); } while (0)
#define NSLog(...) do { } while (0)

typedef struct {
    uint64_t __pc;
    uint64_t __lr;
    uint64_t __x[8];
    uint32_t __flags;
} arm_thread_state64_internal;
typedef struct {
    arm_thread_state64_internal threadState;
    uint64_t codeSecond;
} excmsg;

static BOOL testIOS16, replySucceeds;
static int replyCalls, signCalls, probes;

static BOOL rc_is_ios16(void) { return testIOS16; }
static void rc_ios16_log_local_address_probe(const char *label, uint64_t address) {
    assert(label && address);
    probes++;
}
static void rc_ios16_log_return_path_thread(uint64_t thread, const char *label) {
    assert(thread == 0x111 && label);
}
static BOOL statereply(excmsg *message, arm_thread_state64_internal *state) {
    assert(message && state);
    assert(state->__pc == 0x1234 && state->__lr == 0x5678);
    assert(state->__flags == message->threadState.__flags);
    replyCalls++;
    return replySucceeds;
}

@interface Harness : NSObject {
@public
    BOOL _originalThreadNeedsRestore;
    BOOL _sessionUnhealthy;
    uint64_t _trojanThreadAddr;
    arm_thread_state64_internal _originalState;
    int errorRecords;
    NSString *_lastError;
}
@property (nonatomic, copy) NSString *lastError;
- (uint64_t)runTemp:(BOOL)isTempCall;
- (void)signState:(uint64_t)thread withState:(arm_thread_state64_internal *)state
             pc:(uint64_t)pc lr:(uint64_t)lr;
- (void)recordRemoteCallError:(NSString *)error timeout:(BOOL)timedOut
               sessionUnhealthy:(BOOL)sessionUnhealthy;
@end

@implementation Harness
@synthesize lastError = _lastError;
- (instancetype)init {
    if ((self = [super init])) {
        _originalThreadNeedsRestore = YES;
        _trojanThreadAddr = 0x111;
        _originalState.__pc = 0x1234;
        _originalState.__lr = 0x5678;
    }
    return self;
}
- (void)signState:(uint64_t)thread withState:(arm_thread_state64_internal *)state
             pc:(uint64_t)pc lr:(uint64_t)lr {
    assert(thread == _trojanThreadAddr);
    assert(state && pc == _originalState.__pc && lr == _originalState.__lr);
    signCalls++;
}
- (void)recordRemoteCallError:(NSString *)error timeout:(BOOL)timedOut
               sessionUnhealthy:(BOOL)sessionUnhealthy {
    assert(error.length > 0 && !timedOut && sessionUnhealthy);
    errorRecords++;
    _sessionUnhealthy = YES;
}
- (uint64_t)runTemp:(BOOL)isTempCall {
    const char *name = "getpid";
    BOOL unexpectedReturnTrap = YES;
    uint64_t lrMarker = 0xABCD, returnPC = 0xDEF0, returnLR = 0xFED0;
    excmsg exc2 = {0};
    exc2.threadState.__pc = returnPC;
    exc2.threadState.__lr = returnLR;
    exc2.threadState.__flags = 7;
    exc2.threadState.__x[0] = 42;
    exc2.codeSecond = 0x7890;
    /*ACTUAL_BRANCH*/
    return UINT64_MAX;
}
@end

static void check(BOOL ios16, BOOL temp, BOOL reply) {
    testIOS16 = ios16;
    replySucceeds = reply;
    replyCalls = signCalls = probes = 0;
    Harness *call = [Harness new];
    assert([call runTemp:temp] == 0);
    assert(call->errorRecords == 1 && call->_sessionUnhealthy);
    assert(call.lastError.length > 0);
    assert(probes == (ios16 ? 3 : 0));
    if (ios16 && temp) {
        assert(replyCalls == 1 && signCalls == 1);
        assert(call->_originalThreadNeedsRestore == !reply);
    } else {
        assert(replyCalls == 0 && signCalls == 0);
        assert(call->_originalThreadNeedsRestore);
    }
}

int main(void) {
    @autoreleasepool {
        check(YES, YES, NO);
        check(YES, YES, YES);
        check(YES, NO, NO);
        check(NO, YES, NO);
    }
    puts("PASS: failed iOS16 unexpected-trap reply retains original-thread restore ownership");
    return 0;
}
'''

harness = harness.replace("/*ACTUAL_BRANCH*/", branch)
with tempfile.TemporaryDirectory(prefix="eagle-ios16-unexpected-trap-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
