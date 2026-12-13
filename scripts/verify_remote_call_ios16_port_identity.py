#!/usr/bin/env python3
"""Run RemoteCall's real iOS 16 port-identity check against failed reads.

The fixture simulates kernel reads and port lookup; it does not access a
device or invoke the exception-port setter.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def method(source: str, signature: str) -> str:
    marker = signature + " {"
    if source.count(marker) != 1:
        raise AssertionError(f"Expected exactly one method: {signature}")
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        if cursor >= len(source):
            raise AssertionError(f"Unclosed method: {signature}")
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
actual = method(
    source,
    "- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage",
)

fixture = r'''
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include <mach/exception_types.h>
#include <mach/arm/thread_status.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS 0x58
#define RC_EXC_GUARD_INDEX 12
#define RC_EXCEPTION_ACTION_SIZE 0x20
#define RC_EXCEPTION_ACTION_PORT 0x0
#define RC_EXCEPTION_ACTION_FLAVOR 0x8
#define RC_EXCEPTION_ACTION_BEHAVIOR 0xc
#define RC_IOS16_DEBUG_LOG(...) do { if (0) fprintf(stderr, __VA_ARGS__); } while (0)
#define task_self() 0xAULL

static uint64_t actionTable = 0x30000;
static uint64_t observedPort, expectedPort;
static uint32_t observedBehavior = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
static uint32_t observedFlavor = ARM_THREAD_STATE64;

static uint64_t thread_get_t_tro(uint64_t thread) {
    return thread == 0x10000 ? 0x20000 : 0;
}
static uint64_t ds_kread64(uint64_t address) {
    if (address == 0x20000 + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) return actionTable;
    if (address == actionTable + RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE + RC_EXCEPTION_ACTION_PORT)
        return observedPort;
    return 0;
}
static uint32_t ds_kread32(uint64_t address) {
    if (address == actionTable + RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE + RC_EXCEPTION_ACTION_BEHAVIOR)
        return observedBehavior;
    if (address == actionTable + RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE + RC_EXCEPTION_ACTION_FLAVOR)
        return observedFlavor;
    return 0;
}
static uint64_t rc_task_get_ipc_port_object(uint64_t task, mach_port_t port) {
    assert(task == 0xA && port == 77);
    return expectedPort;
}
static bool rc_is_kernel_or_smr_ptr(uint64_t value) { return value != 0; }
static bool rc_kernel_ptr_matches(uint64_t actual, uint64_t expected) {
    return actual == expected;
}

@interface RemoteCall : NSObject
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread
                                exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage;
@end
@implementation RemoteCall
/* ACTUAL_METHOD */
@end

int main(void) {
    @autoreleasepool {
        RemoteCall *session = [RemoteCall new];
        expectedPort = 0;
        observedPort = 0;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"both-zero"]);

        expectedPort = 0x40000;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"observed-zero"]);
        observedPort = 0x40000;
        expectedPort = 0;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"expected-zero"]);

        expectedPort = observedPort;
        assert([session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"matching-port"]);
        observedPort = 0x50000;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"different-port"]);

        observedPort = expectedPort;
        observedBehavior = 0;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"wrong-behavior"]);
        observedBehavior = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
        observedFlavor = 0;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"wrong-flavor"]);
        observedFlavor = ARM_THREAD_STATE64;

        actionTable = 0;
        assert(![session verifyIOS16ExceptionActionsForThread:0x10000 exceptionPort:77 stage:"missing-table"]);
    }
    puts("PASS: iOS 16 exception-port identity rejects zero and mismatched ports");
    return 0;
}
'''

assert fixture.count("/* ACTUAL_METHOD */") == 1
fixture = fixture.replace("/* ACTUAL_METHOD */", actual)
with tempfile.TemporaryDirectory(prefix="eagle-ios16-port-identity-") as directory:
    path = Path(directory) / "Fixture.m"
    binary = Path(directory) / "verify"
    path.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(path), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
