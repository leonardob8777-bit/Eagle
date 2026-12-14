#!/usr/bin/env python3
"""Execute both production restore gates before RemoteCall publishes a session."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
anchor = 'printf("(rc) New thread created, resuming original\\n");'
assert source.count(anchor) == 2, "Both engine paths must restore the original thread"


def restore_block(ordinal: int) -> str:
    marker = source.find(anchor) if ordinal == 0 else source.rfind(anchor)
    start = source.rfind("if (_creatingExtraThread) {", 0, marker)
    assert start >= 0 and marker - start < 100, "Unexpected restore block layout"
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), "Unterminated restore block"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    block = source[start:cursor]
    assert anchor in block
    assert "restoreTrojanThreadWithState:&_originalState" in block
    return block


non_ios16 = restore_block(0)
ios16 = restore_block(1)

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

typedef struct { uint64_t pc; } arm_thread_state64_internal;

@interface Harness : NSObject {
@public
    BOOL _creatingExtraThread;
    BOOL _originalThreadNeedsRestore;
    BOOL _success;
    BOOL _sessionUnhealthy;
    BOOL _retainedPorts;
    BOOL restoreSucceeds;
    uint64_t _trojanThreadAddr;
    uint64_t _callThreadAddr;
    arm_thread_state64_internal _originalState;
    int restoreCalls;
    int destroyCalls;
    int errorRecords;
}
- (int)runNonIOS16;
- (int)runIOS16;
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state;
- (void)recordRemoteCallError:(NSString *)error timeout:(BOOL)timedOut
               sessionUnhealthy:(BOOL)sessionUnhealthy;
- (int)destroyRemoteCall;
@end

@implementation Harness
- (instancetype)init {
    if ((self = [super init])) {
        _creatingExtraThread = YES;
        _originalThreadNeedsRestore = YES;
        _trojanThreadAddr = 0x111;
        _callThreadAddr = 0x222;
    }
    return self;
}
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state {
    assert(state == &_originalState);
    assert(_trojanThreadAddr == 0x111);
    restoreCalls++;
    if (restoreSucceeds) _originalThreadNeedsRestore = NO;
    return restoreSucceeds;
}
- (void)recordRemoteCallError:(NSString *)error timeout:(BOOL)timedOut
               sessionUnhealthy:(BOOL)sessionUnhealthy {
    assert(error.length > 0);
    assert(!timedOut && sessionUnhealthy);
    errorRecords++;
    _sessionUnhealthy = sessionUnhealthy;
}
- (int)destroyRemoteCall {
    destroyCalls++;
    _retainedPorts = _sessionUnhealthy;
    return _retainedPorts ? -1 : 0;
}
- (int)runNonIOS16 {
    /*NON_IOS16_RESTORE*/
    _success = YES;
    return 0;
}
- (int)runIOS16 {
    /*IOS16_RESTORE*/
    _success = YES;
    return 0;
}
@end

static void check(BOOL ios16, BOOL restoreSucceeds) {
    Harness *call = [Harness new];
    call->restoreSucceeds = restoreSucceeds;
    int result = ios16 ? [call runIOS16] : [call runNonIOS16];
    assert(call->restoreCalls == 1);
    if (restoreSucceeds) {
        assert(result == 0);
        assert(call->_trojanThreadAddr == 0x222);
        assert(!call->_originalThreadNeedsRestore);
        assert(call->_success && !call->_sessionUnhealthy);
        assert(call->errorRecords == 0 && call->destroyCalls == 0);
        assert(!call->_retainedPorts);
    } else {
        assert(result == -1);
        assert(call->_trojanThreadAddr == 0x111);
        assert(call->_originalThreadNeedsRestore);
        assert(!call->_success && call->_sessionUnhealthy);
        assert(call->errorRecords == 1 && call->destroyCalls == 1);
        assert(call->_retainedPorts);
    }
}

int main(void) {
    @autoreleasepool {
        check(NO, NO);
        check(NO, YES);
        check(YES, NO);
        check(YES, YES);
    }
    puts("PASS: both native restore gates reject failed original-thread restoration");
    return 0;
}
'''

harness = harness.replace("/*NON_IOS16_RESTORE*/", non_ios16)
harness = harness.replace("/*IOS16_RESTORE*/", ios16)
with tempfile.TemporaryDirectory(prefix="eagle-remote-original-restore-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
