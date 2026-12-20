#!/usr/bin/env python3
"""Execute the real iOS 16 RemoteCall acquisition with injected native failures."""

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
assert initializer.index("_excGuardPreparationAttempted = true;") < initializer.index(
    "if (!rc_disable_excguard_kill_checked(_taskAddr))"
)
start_marker = "mach_port_t firstExceptionPort = createexcport();"
end_marker = "self.threadList = [NSMutableArray new];"
assert initializer.index("if (is_pac_supported() && !pacsignworks())") < initializer.index(
    start_marker
), "PAC preflight must precede exception-port creation"
start = initializer.index(start_marker)
end = initializer.index(end_marker, start)
acquisition = initializer[start:end]
assert "_excGuardPreparationAttempted = true;" in acquisition
assert "if (dummyCreated) [self cancelUnpublishedDummyThread:dummyThread];" in acquisition
assert "sessionUnhealthy:YES" in acquisition
assert "@try {" in acquisition and "} @catch (NSException *exception) {" in acquisition
guard = braced(source, "static BOOL rc_disable_excguard_kill_checked(uint64_t task) {")
cancel = braced(source, "- (void)cancelUnpublishedDummyThread:(pthread_t)thread {")

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define RC_TASK_EXC_GUARD_MP_DELIVER 0x10
#define RC_TASK_EXC_GUARD_MP_CORPSE 0x40
#define RC_TASK_EXC_GUARD_MP_FATAL 0x80
#ifndef GUARD_TYPE_MACH_PORT
#define GUARD_TYPE_MACH_PORT 1
#endif
#define kGUARD_EXC_INVALID_RIGHT 2
#ifdef EXC_GUARD_ENCODE_TYPE
#undef EXC_GUARD_ENCODE_TYPE
#undef EXC_GUARD_ENCODE_FLAVOR
#undef EXC_GUARD_ENCODE_TARGET
#endif
#define EXC_GUARD_ENCODE_TYPE(value, kind) ((value) |= (kind))
#define EXC_GUARD_ENCODE_FLAVOR(value, flavor) ((value) |= (flavor))
#define EXC_GUARD_ENCODE_TARGET(value, target) ((value) |= (target))

static const uint64_t off_task_task_exc_guard = 0x20;
static const uint64_t off_thread_t_tro = 0x30;
static const uint64_t off_thread_ctid = 0x40;
static const uint64_t taskAddress = 0xA000;
static const uint64_t selfTaskAddress = 0xB000;
static const uint64_t dummyAddress = 0xC000;
static const uint64_t selfThreadAddress = 0xD000;
static pthread_t const dummyThreadValue = (pthread_t)(uintptr_t)0xE000;
static const mach_port_t dummyMachPort = 13;
static const mach_port_t selfMachPort = 14;

typedef enum {
    FaultNone,
    FaultGuardRead,
    FaultGuardReadThrow,
    FaultGuardWrite,
    FaultGuardVerify,
    FaultGuardVerifyMismatch,
    FaultGuardAlreadyConfigured,
    FaultSelfTaskNull,
    FaultPortObjectFirstThrow,
    FaultPortObjectSecondThrow,
    FaultPortObjectFirstNull,
    FaultPortObjectSecondNull,
    FaultNoDummyFunction,
    FaultDummyCreate,
    FaultDummyCreateNoHandle,
    FaultDummyMach,
    FaultDummyKobjectThrow,
    FaultDummyKobjectNull,
    FaultSelfMachNull,
    FaultSelfKobjectThrow,
    FaultSelfKobjectNull,
    FaultDummyTroThrow,
    FaultDummyTroNull,
    FaultSelfCtidThrow,
} Fault;

static Fault fault;
static bool cancelFails;
static int createPorts, destructPorts, cancelThreads, deallocatePorts;
static int guardReads, guardWrites, objectReads, kobjectReads;
static int errorRecords;
static uint32_t guardValue;
static mach_port_t destructed[2];

static void injected(const char *stage) {
    @throw [NSException exceptionWithName:@"injected"
                                   reason:[NSString stringWithUTF8String:stage]
                                 userInfo:nil];
}
static bool rc_is_kernel_ptr(uint64_t value) { return value == taskAddress; }
static bool ds_kread_checked(uint64_t address, void *out, uint64_t size) {
    assert(address == taskAddress + off_task_task_exc_guard);
    assert(out && size == sizeof(guardValue));
    guardReads++;
    if (fault == FaultGuardReadThrow) injected("guard read");
    if (fault == FaultGuardRead) return false;
    memcpy(out, &guardValue, sizeof(guardValue));
    return true;
}
static uint32_t ds_kread32(uint64_t address) {
    assert(address == selfThreadAddress + off_thread_ctid);
    if (fault == FaultSelfCtidThrow) injected("self ctid");
    return 7;
}
static bool ds_kwrite32_checked_compare(uint64_t address, uint32_t expected,
                                        uint32_t desired) {
    assert(address == taskAddress + off_task_task_exc_guard);
    assert(expected == guardValue && desired == RC_TASK_EXC_GUARD_MP_DELIVER);
    guardWrites++;
    if (fault == FaultGuardWrite) return false;
    guardValue = desired;
    if (fault == FaultGuardVerify) injected("guard verify");
    return fault != FaultGuardVerifyMismatch;
}
static uint64_t ds_kread64(uint64_t address) {
    assert(address == dummyAddress + off_thread_t_tro);
    if (fault == FaultDummyTroThrow) injected("dummy tro");
    if (fault == FaultDummyTroNull) return 0;
    return 0xC100;
}
static uint64_t task_self_fixture(void) {
    return fault == FaultSelfTaskNull ? 0 : selfTaskAddress;
}
static mach_port_t create_port_fixture(void) {
    createPorts++;
    assert(createPorts <= 2);
    return (mach_port_t)(10 + createPorts);
}
static int destruct_port_fixture(mach_port_t port, int delta) {
    assert(port == 11 || port == 12);
    assert(delta == -1 && "createexcport inserts one send right");
    assert(destructPorts < 2);
    for (int i = 0; i < destructPorts; i++) assert(destructed[i] != port);
    destructed[destructPorts++] = port;
    return KERN_SUCCESS;
}
static int deallocate_port_fixture(mach_port_t port) {
    assert(port == selfMachPort);
    deallocatePorts++;
    assert(deallocatePorts == 1);
    return KERN_SUCCESS;
}
static uint64_t object_fixture(uint64_t task, mach_port_t port) {
    assert(task == selfTaskAddress);
    objectReads++;
    assert((objectReads == 1 && port == 11) ||
           (objectReads == 2 && port == 12));
    if ((fault == FaultPortObjectFirstThrow && objectReads == 1) ||
        (fault == FaultPortObjectSecondThrow && objectReads == 2)) injected("port object");
    if ((fault == FaultPortObjectFirstNull && objectReads == 1) ||
        (fault == FaultPortObjectSecondNull && objectReads == 2)) return 0;
    return (uint64_t)(0x10000 + port);
}
static uint64_t kobject_fixture(uint64_t task, mach_port_t port) {
    assert(task == selfTaskAddress);
    kobjectReads++;
    if (port == dummyMachPort) {
        if (fault == FaultDummyKobjectThrow) injected("dummy kobject");
        if (fault == FaultDummyKobjectNull) return 0;
        return dummyAddress;
    }
    assert(port == selfMachPort);
    if (fault == FaultSelfKobjectThrow) injected("self kobject");
    if (fault == FaultSelfKobjectNull) return 0;
    return selfThreadAddress;
}
static void *dlsym_fixture(const char *symbol) {
    assert(strcmp(symbol, "getpid") == 0);
    return fault == FaultNoDummyFunction ? NULL : (void *)(uintptr_t)1;
}
static int create_dummy_fixture(pthread_t *thread, const pthread_attr_t *attr,
                                void *(*start)(void *), void *argument) {
    (void)attr; (void)start; (void)argument;
    if (fault == FaultDummyCreate) return 1;
    if (fault == FaultDummyCreateNoHandle) return 0;
    *thread = dummyThreadValue;
    return 0;
}
static mach_port_t dummy_mach_fixture(pthread_t thread) {
    assert(thread == dummyThreadValue);
    return fault == FaultDummyMach ? MACH_PORT_NULL : dummyMachPort;
}
static int cancel_dummy_fixture(pthread_t thread) {
    assert(thread == dummyThreadValue);
    cancelThreads++;
    assert(cancelThreads == 1);
    return cancelFails ? 1 : 0;
}
static mach_port_t self_mach_fixture(void) {
    return fault == FaultSelfMachNull ? MACH_PORT_NULL : selfMachPort;
}

#define createexcport() create_port_fixture()
#define mach_port_destruct(task, port, delta, guard) destruct_port_fixture(port, delta)
#define mach_port_deallocate(task, port) deallocate_port_fixture(port)
#define task_self() task_self_fixture()
#define rc_task_get_ipc_port_object(task, port) object_fixture(task, port)
#define rc_task_get_ipc_port_kobject(task, port) kobject_fixture(task, port)
#define dlsym(handle, symbol) dlsym_fixture(symbol)
#define pthread_create_suspended_np(thread, attr, start, argument) create_dummy_fixture(thread, attr, start, argument)
#define pthread_mach_thread_np(thread) dummy_mach_fixture(thread)
#define pthread_cancel(thread) cancel_dummy_fixture(thread)
#define mach_thread_self() self_mach_fixture()

/*GUARD*/

@interface RemoteCall : NSObject {
@public
    uint64_t _taskAddr;
    mach_port_t _firstExceptionPort, _secondExceptionPort, _dummyThreadMach;
    uint64_t _firstExceptionPortAddr, _secondExceptionPortAddr;
    uint64_t _dummyThreadAddr, _dummyThreadTro, _selfThreadAddr;
    uint32_t _selfThreadCtid;
    pthread_t _dummyThread, _pendingDummyThread;
    bool _creatingExtraThread, _excGuardPreparationAttempted, _sessionUnhealthy;
    bool _trojanMemIsStackFallback;
    uint64_t _trojanMemScratchOffset;
}
- (int)fixtureAcquire;
- (void)cancelUnpublishedDummyThread:(pthread_t)thread;
- (void)recordRemoteCallError:(NSString *)reason timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy;
@end

@implementation RemoteCall
- (void)recordRemoteCallError:(NSString *)reason timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy {
    (void)reason; (void)timeout;
    errorRecords++;
    if (unhealthy) _sessionUnhealthy = true;
}
/*CANCEL*/
- (int)fixtureAcquire {
    /*ACQUISITION*/
    return 0;
}
@end

static void reset(Fault next, bool failCancel) {
    fault = next;
    cancelFails = failCancel;
    createPorts = destructPorts = cancelThreads = deallocatePorts = 0;
    guardReads = guardWrites = objectReads = kobjectReads = errorRecords = 0;
    guardValue = next == FaultGuardAlreadyConfigured
        ? RC_TASK_EXC_GUARD_MP_DELIVER
        : RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL;
    destructed[0] = destructed[1] = MACH_PORT_NULL;
}

static void check(Fault next, bool failCancel, bool shouldThrow,
                  int expectedCancels, int expectedDeallocations) {
    reset(next, failCancel);
    RemoteCall *call = [RemoteCall new];
    call->_taskAddr = taskAddress;
    call->_creatingExtraThread = true;
    call->_trojanMemIsStackFallback = true;
    call->_trojanMemScratchOffset = 0x90;
    int result = -2;
    bool didThrow = false;
    @try {
        result = [call fixtureAcquire];
    } @catch (NSException *exception) {
        assert([exception.name isEqualToString:@"injected"]);
        didThrow = true;
    }
    assert(didThrow == shouldThrow);
    assert(call->_excGuardPreparationAttempted);
    if (next == FaultNone || next == FaultGuardAlreadyConfigured) {
        assert(!didThrow && result == 0);
        assert(!failCancel);
        assert(destructPorts == 0 && cancelThreads == 0 && deallocatePorts == 1);
        assert(guardReads == 1);
        assert(guardWrites == (next == FaultNone ? 1 : 0));
        assert(guardValue == RC_TASK_EXC_GUARD_MP_DELIVER);
        assert(call->_firstExceptionPort == 11 && call->_secondExceptionPort == 12);
        assert(call->_firstExceptionPortAddr == 0x1000B &&
               call->_secondExceptionPortAddr == 0x1000C);
        assert(call->_dummyThread == dummyThreadValue &&
               call->_dummyThreadMach == dummyMachPort &&
               call->_dummyThreadAddr == dummyAddress &&
               call->_dummyThreadTro == 0xC100 &&
               call->_selfThreadAddr == selfThreadAddress &&
               call->_selfThreadCtid == 7);
        assert(!call->_creatingExtraThread && !call->_trojanMemIsStackFallback &&
               call->_trojanMemScratchOffset == 0);
        assert(errorRecords == 0 && !call->_sessionUnhealthy);
        return;
    }
    if (!shouldThrow) assert(result == -1);
    assert(destructPorts == 2 && destructed[0] == 11 && destructed[1] == 12);
    assert(cancelThreads == expectedCancels && deallocatePorts == expectedDeallocations);
    pthread_t expectedPending = failCancel && expectedCancels ? dummyThreadValue : NULL;
    assert(call->_firstExceptionPort == MACH_PORT_NULL &&
           call->_secondExceptionPort == MACH_PORT_NULL &&
           call->_dummyThread == NULL && call->_pendingDummyThread == expectedPending &&
           call->_firstExceptionPortAddr == 0 &&
           call->_secondExceptionPortAddr == 0 &&
           call->_dummyThreadAddr == 0 && call->_dummyThreadTro == 0 &&
           call->_selfThreadAddr == 0 && call->_selfThreadCtid == 0);
    assert(call->_creatingExtraThread && call->_trojanMemIsStackFallback &&
           call->_trojanMemScratchOffset == 0x90);
    assert(errorRecords == (shouldThrow ? 1 : 0));
    assert(call->_sessionUnhealthy == shouldThrow);
}

int main(void) {
    @autoreleasepool {
        check(FaultNone, false, false, 0, 1);
        check(FaultGuardRead, false, false, 0, 0);
        check(FaultGuardReadThrow, false, true, 0, 0);
        check(FaultGuardWrite, false, false, 0, 0);
        check(FaultGuardVerify, false, true, 0, 0);
        check(FaultGuardVerifyMismatch, false, false, 0, 0);
        check(FaultGuardAlreadyConfigured, false, false, 0, 1);
        check(FaultSelfTaskNull, false, false, 0, 0);
        check(FaultPortObjectFirstThrow, false, true, 0, 0);
        check(FaultPortObjectSecondThrow, false, true, 0, 0);
        check(FaultPortObjectFirstNull, false, false, 0, 0);
        check(FaultPortObjectSecondNull, false, false, 0, 0);
        check(FaultNoDummyFunction, false, false, 0, 0);
        check(FaultDummyCreate, false, false, 0, 0);
        check(FaultDummyCreateNoHandle, false, false, 0, 0);
        check(FaultDummyMach, false, false, 1, 0);
        check(FaultDummyMach, true, false, 1, 0);
        check(FaultDummyKobjectThrow, false, true, 1, 0);
        check(FaultDummyKobjectThrow, true, true, 1, 0);
        check(FaultDummyKobjectNull, false, false, 1, 1);
        check(FaultSelfMachNull, false, false, 1, 0);
        check(FaultSelfKobjectThrow, false, true, 1, 1);
        check(FaultSelfKobjectNull, false, false, 1, 1);
        check(FaultDummyTroThrow, false, true, 1, 1);
        check(FaultDummyTroNull, false, false, 1, 1);
        check(FaultSelfCtidThrow, false, true, 1, 1);
        check(FaultSelfCtidThrow, true, true, 1, 1);
    }
    puts("PASS: production iOS16 initial RemoteCall acquisition owns local resources on failures");
    return 0;
}
'''

harness = harness.replace("/*GUARD*/", guard).replace("/*CANCEL*/", cancel)
harness = harness.replace("/*ACQUISITION*/", acquisition)
with tempfile.TemporaryDirectory(prefix="eagle-ios16-remote-initial-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-Wno-unused-but-set-variable", "-framework", "Foundation",
         str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
