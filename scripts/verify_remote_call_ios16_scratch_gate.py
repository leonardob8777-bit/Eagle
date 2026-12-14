#!/usr/bin/env python3
"""Execute the production iOS 16 scratch-memory publication gate in a fixture.

The native block runs with a simulated remote memset and teardown. This does
not run DarkSword or establish a device-side memory effect.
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
initializer = braced(
    source,
    "- (int)initRemoteCallForProcessIOS16:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass {",
)
start_marker = "uint64_t clearedTrojanMem = _trojanMem;"
assert initializer.count(start_marker) == 1
start = initializer.index(start_marker)
end_marker = "    return 0;"
end = initializer.index(end_marker, start) + len(end_marker)
scratch_gate = initializer[start:end]
assert "RemoteArbCallWithTimeout(100, self, memset" in scratch_gate
assert "clearedTrojanMem != _trojanMem" in scratch_gate
assert "_lastCallTimedOut" in scratch_gate
assert "_transportErrorRecorded" in scratch_gate
assert "[self destroyRemoteCall];" in scratch_gate
assert scratch_gate.index("[self destroyRemoteCall];") < scratch_gate.index("_success = true;")

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

#define RemoteArbCallWithTimeout(timeout, object, function, address, value, length) \
    [(object) mockedMemsetAt:(address) fill:(value) size:(length)]

@interface Harness : NSObject {
@public
    uint64_t _trojanMem;
    uint64_t remoteMemsetResult;
    BOOL _trojanMemIsStackFallback;
    BOOL _sessionUnhealthy;
    BOOL _lastCallTimedOut;
    BOOL _transportErrorRecorded;
    BOOL _success;
    BOOL retainedPorts;
    int memsetCalls;
    int destroyCalls;
}
@property (nonatomic, copy) NSString *lastError;
- (int)runScratchGate;
- (uint64_t)mockedMemsetAt:(uint64_t)address fill:(uint64_t)value size:(uint64_t)length;
- (int)destroyRemoteCall;
@end

@implementation Harness
- (instancetype)init {
    if ((self = [super init])) {
        _trojanMem = 0x5000;
        remoteMemsetResult = _trojanMem;
    }
    return self;
}
- (uint64_t)mockedMemsetAt:(uint64_t)address fill:(uint64_t)value size:(uint64_t)length {
    assert(address == _trojanMem && value == 0 && length == PAGE_SIZE);
    memsetCalls++;
    return remoteMemsetResult;
}
- (int)destroyRemoteCall {
    destroyCalls++;
    retainedPorts = _sessionUnhealthy;
    return retainedPorts ? -1 : 0;
}
- (int)runScratchGate {
    /* ACTUAL_SCRATCH_GATE */
}
@end

static void check(BOOL fallback, uint64_t memsetResult, BOOL timedOut,
                  BOOL transportError, BOOL preexistingUnhealthy,
                  BOOL preexistingError, BOOL expectSuccess) {
    Harness *call = [Harness new];
    call->_trojanMemIsStackFallback = fallback;
    call->remoteMemsetResult = memsetResult;
    call->_lastCallTimedOut = timedOut;
    call->_transportErrorRecorded = transportError;
    call->_sessionUnhealthy = preexistingUnhealthy;
    if (preexistingError) call.lastError = @"existing transport error";

    int result = [call runScratchGate];
    assert(call->memsetCalls == (fallback ? 0 : 1));
    if (expectSuccess) {
        assert(result == 0);
        assert(call->_success);
        assert(!call->_sessionUnhealthy);
        assert(call->destroyCalls == 0 && !call->retainedPorts);
        assert(call.lastError.length == 0);
    } else {
        assert(result == -1);
        assert(!call->_success && call->_sessionUnhealthy);
        assert(call->destroyCalls == 1 && call->retainedPorts);
        assert(call.lastError.length != 0);
        if (preexistingError) {
            assert([call.lastError isEqualToString:@"existing transport error"]);
        }
    }
}

int main(void) {
    @autoreleasepool {
        check(NO, 0x5000, NO, NO, NO, NO, YES);
        check(NO, 0, NO, NO, NO, NO, NO);
        check(NO, 0x6000, NO, NO, NO, NO, NO);
        check(NO, UINT64_MAX, NO, NO, NO, NO, NO);
        check(NO, 0x5000, YES, NO, NO, NO, NO);
        check(NO, 0x5000, NO, YES, NO, NO, NO);
        check(NO, 0x5000, NO, NO, YES, NO, NO);
        check(NO, 0x5000, NO, NO, NO, YES, NO);
        check(YES, 0, NO, NO, NO, NO, YES);
        check(YES, 0, YES, NO, NO, NO, NO);
        check(YES, 0, NO, NO, YES, NO, NO);
        check(YES, 0, NO, NO, NO, YES, NO);
    }
    puts("PASS: iOS 16 scratch gate rejects failed clears and unhealthy sessions");
    return 0;
}
'''

harness = harness.replace("/* ACTUAL_SCRATCH_GATE */", scratch_gate)
with tempfile.TemporaryDirectory(prefix="eagle-ios16-scratch-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
