#!/usr/bin/env python3
"""Execute production iOS 16 receipt methods against changing thread identities."""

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


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
methods = "\n".join(
    method(source, signature)
    for signature in (
        "- (BOOL)rememberIOS16ExceptionActionsForThread:(uint64_t)thread",
        "- (BOOL)restoreIOS16ExceptionActions",
        "- (BOOL)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo",
    )
)
setter = method(source, "- (BOOL)setExceptionPortOnThreadIOS16:(mach_port_t)exceptionPort forThread:(uint64_t)currThread useMigFilterBypass:(BOOL)useMigFilterBypass")
assert setter.index("[self rememberIOS16ExceptionActionsForThread:currThread]") < setter.index("if (!threadresume(machThread))")
assert setter.index("for (int i = 0; i < 10; i++)") < setter.rindex("if (ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data) != dummyOriginalMutex)")
assert setter.rindex("if (ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data) != dummyOriginalMutex)") < setter.index("if (helperKstack) {")
assert "iOS 16 exception-port helper did not finish" in setter

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS 0x58
#define RC_IOS16_DEBUG_LOG(...) do { if (0) fprintf(stderr, __VA_ARGS__); } while (0)
static const uint64_t off_thread_ctid = 0x20;
static uint64_t own_actions_for_port(mach_port_t port) { return 0x10000000ULL + (uint64_t)port * 0x1000; }
static uint64_t non_guard_actions_for_port(mach_port_t port, unsigned slot) {
    return 0x20000000ULL + (uint64_t)port * 0x10000 + (uint64_t)slot * 0x1000;
}
typedef struct {
    uint64_t thread, tro;
    uint32_t ctid;
    uint64_t actions;
    bool valid;
} FixtureThreadState;
static FixtureThreadState threads[32];
static int threadCount, writeCount;
static uint64_t failAddress;

static FixtureThreadState *by_thread(uint64_t thread) {
    for (int i = 0; i < threadCount; i++) if (threads[i].thread == thread) return &threads[i];
    return NULL;
}
static FixtureThreadState *by_actions_addr(uint64_t address) {
    for (int i = 0; i < threadCount; i++)
        if (threads[i].tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS == address) return &threads[i];
    return NULL;
}
static FixtureThreadState *add_thread(uint64_t thread, uint64_t tro, uint32_t ctid, uint64_t actions) {
    assert(threadCount < 32 && !by_thread(thread));
    FixtureThreadState *entry = &threads[threadCount++];
    *entry = (FixtureThreadState){thread, tro, ctid, actions, true};
    return entry;
}
static bool rc_validate_thread_candidate(uint64_t thread, uint64_t task) {
    FixtureThreadState *entry = by_thread(thread);
    return task == 0xA && entry && entry->valid;
}
static uint64_t thread_get_t_tro(uint64_t thread) {
    FixtureThreadState *entry = by_thread(thread);
    return entry ? entry->tro : 0;
}
static uint32_t ds_kread32(uint64_t address) {
    for (int i = 0; i < threadCount; i++)
        if (threads[i].thread + off_thread_ctid == address) return threads[i].ctid;
    return 0;
}
static uint64_t ds_kread64(uint64_t address) {
    FixtureThreadState *entry = by_actions_addr(address);
    return entry ? entry->actions : 0;
}
static bool rc_is_kernel_ptr(uint64_t value) { return value >= 0x1000; }
// Fixture action-table addresses are synthetic; zero models a failed KRW read.
static bool rc_is_kernel_or_smr_ptr(uint64_t value) { return value != 0; }
static BOOL rc_ios16_write64_in_zone_block(uint64_t address, uint64_t value) {
    writeCount++;
    FixtureThreadState *entry = by_actions_addr(address);
    if (!entry || address == failAddress) return NO;
    entry->actions = value;
    return ds_kread64(address) == value;
}

@interface RemoteCall : NSObject {
@public
    struct { uint64_t thread, threadRo; uint32_t ctid; uint64_t actions; }
        _ios16ExceptionActionsRestore[16];
    int _ios16ExceptionActionsRestoreCount;
    uint64_t _taskAddr;
    mach_port_t _firstExceptionPort, _secondExceptionPort;
    bool _sessionUnhealthy;
}
- (BOOL)rememberIOS16ExceptionActionsForThread:(uint64_t)thread;
- (BOOL)restoreIOS16ExceptionActions;
- (BOOL)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread
                                exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage;
- (void)recordRemoteCallError:(NSString *)message timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy;
@end
@implementation RemoteCall
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread
                                exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage {
    (void)stage;
    FixtureThreadState *entry = by_thread(thread);
    return entry && entry->actions == own_actions_for_port(exceptionPort) &&
        (exceptionPort == _firstExceptionPort || exceptionPort == _secondExceptionPort);
}
- (void)recordRemoteCallError:(NSString *)message timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy {
    (void)message; (void)timeout;
    if (unhealthy) _sessionUnhealthy = true;
}
''' + methods + r'''
@end
static RemoteCall *new_session(mach_port_t port) {
    RemoteCall *session = [RemoteCall new];
    session->_taskAddr = 0xA;
    session->_firstExceptionPort = port;
    return session;
}
int main(void) {
    @autoreleasepool {
        RemoteCall *older = new_session(11), *newer = new_session(12);
        FixtureThreadState *a = add_thread(0x10000, 0x30000, 1, 0xAA);
        FixtureThreadState *b = add_thread(0x11000, 0x31000, 2, 0xBB);
        assert([older rememberIOS16ExceptionActionsForThread:a->thread]);
        assert([newer rememberIOS16ExceptionActionsForThread:b->thread]);
        a->actions = own_actions_for_port(11);
        b->actions = own_actions_for_port(12);
        assert([older restoreIOS16ExceptionActions] && a->actions == 0xAA && b->actions == own_actions_for_port(12));
        assert(writeCount == 1);
        assert([older restoreIOS16ExceptionActions] && writeCount == 1);
        assert([newer restoreIOS16ExceptionActions] && b->actions == 0xBB && writeCount == 2);

        FixtureThreadState *skipped = add_thread(0x12000, 0x32000, 3, 0xCC);
        FixtureThreadState *other = add_thread(0x13000, 0x33000, 4, 0xEE);
        assert([older rememberIOS16ExceptionActionsForThread:skipped->thread]);
        skipped->actions = own_actions_for_port(11);
        assert([older rememberIOS16ExceptionActionsForThread:skipped->thread]);
        assert([older rememberIOS16ExceptionActionsForThread:other->thread]);
        other->actions = own_actions_for_port(11);
        assert([older restoreIOS16ExceptionActionsSkippingThreadRo:skipped->tro]);
        assert(older->_ios16ExceptionActionsRestoreCount == 1);
        assert(skipped->actions == own_actions_for_port(11) && other->actions == 0xEE);
        assert([older restoreIOS16ExceptionActions]);
        assert(skipped->actions == 0xCC && older->_ios16ExceptionActionsRestoreCount == 0);

        FixtureThreadState *failed = add_thread(0x14000, 0x34000, 5, 0xFF);
        assert([older rememberIOS16ExceptionActionsForThread:failed->thread]);
        failed->actions = own_actions_for_port(11);
        failAddress = failed->tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS;
        assert(![older restoreIOS16ExceptionActions]);
        assert(failed->actions == own_actions_for_port(11) && older->_ios16ExceptionActionsRestoreCount == 1);
        failAddress = 0;
        assert([older restoreIOS16ExceptionActions]);
        assert(failed->actions == 0xFF && older->_ios16ExceptionActionsRestoreCount == 0);

        FixtureThreadState *stale = add_thread(0x15000, 0x35000, 6, 0x66);
        assert([older rememberIOS16ExceptionActionsForThread:stale->thread]);
        stale->actions = own_actions_for_port(11);
        int before = writeCount;
        stale->ctid = 7;
        assert(![older restoreIOS16ExceptionActions] && writeCount == before);
        stale->ctid = 6; stale->tro = 0x36000;
        assert(![older restoreIOS16ExceptionActions] && writeCount == before);
        stale->tro = 0x35000; stale->valid = false;
        assert(![older restoreIOS16ExceptionActions] && writeCount == before);
        assert(older->_ios16ExceptionActionsRestoreCount == 1);
        stale->valid = true;
        assert([older restoreIOS16ExceptionActions] && stale->actions == 0x66);

        FixtureThreadState *changed = add_thread(0x16000, 0x37000, 8, 0x77);
        assert([older rememberIOS16ExceptionActionsForThread:changed->thread]);
        changed->actions = 0xBEEF;
        before = writeCount;
        assert(![older restoreIOS16ExceptionActions] && writeCount == before);
        assert(changed->actions == 0xBEEF && older->_ios16ExceptionActionsRestoreCount == 1);
        changed->actions = own_actions_for_port(11);
        assert([older restoreIOS16ExceptionActions] && changed->actions == 0x77);

        RemoteCall *unchangedSession = new_session(18);
        FixtureThreadState *unchanged = add_thread(0x17000, 0x38000, 9, 0x88);
        assert([unchangedSession rememberIOS16ExceptionActionsForThread:unchanged->thread]);
        before = writeCount;
        assert(![unchangedSession restoreIOS16ExceptionActions] && writeCount == before);
        assert(unchangedSession->_ios16ExceptionActionsRestoreCount == 1);

        // A snapshot that already points at our handler is not an original.
        RemoteCall *lateSnapshot = new_session(13);
        FixtureThreadState *late = add_thread(0x18000, 0x39000, 10, own_actions_for_port(13));
        assert([lateSnapshot rememberIOS16ExceptionActionsForThread:late->thread]);
        before = writeCount;
        assert(![lateSnapshot restoreIOS16ExceptionActions]);
        assert(writeCount == before && lateSnapshot->_ios16ExceptionActionsRestoreCount == 1);

        // Four synthetic non-GUARD tables are equally ambiguous when unchanged.
        const unsigned nonGuardSlots[] = {1, 2, 3, 6};
        for (unsigned i = 0; i < sizeof(nonGuardSlots) / sizeof(nonGuardSlots[0]); i++) {
            mach_port_t port = 14 + i;
            RemoteCall *nonGuardSnapshot = new_session(port);
            FixtureThreadState *nonGuard = add_thread(0x19000 + i * 0x1000,
                0x3A000 + i * 0x1000, 11 + i,
                non_guard_actions_for_port(port, nonGuardSlots[i]));
            assert([nonGuardSnapshot rememberIOS16ExceptionActionsForThread:nonGuard->thread]);
            before = writeCount;
            assert(![nonGuardSnapshot restoreIOS16ExceptionActions]);
            assert(writeCount == before && nonGuardSnapshot->_ios16ExceptionActionsRestoreCount == 1);
        }

        for (int i = 0; i < 16; i++) {
            uint64_t thread = 0x100000 + 0x1000 * (uint64_t)i;
            add_thread(thread, 0x200000 + 0x1000 * (uint64_t)i, 10 + i, 0x6000 + i);
            assert([older rememberIOS16ExceptionActionsForThread:thread]);
        }
        FixtureThreadState *overflow = add_thread(0x2000000, 0x3000000, 99, 0x9999);
        assert(![older rememberIOS16ExceptionActionsForThread:overflow->thread]);
        assert(older->_sessionUnhealthy && older->_ios16ExceptionActionsRestoreCount == 16);
        before = writeCount;
        assert(![older restoreIOS16ExceptionActions]);
        assert(writeCount == before && older->_ios16ExceptionActionsRestoreCount == 16);

        RemoteCall *zeroSession = new_session(19);
        FixtureThreadState *zero = add_thread(0x2001000, 0x3001000, 100, 0);
        assert(![zeroSession rememberIOS16ExceptionActionsForThread:zero->thread]);
        assert(zeroSession->_sessionUnhealthy && zeroSession->_ios16ExceptionActionsRestoreCount == 0);

        RemoteCall *readFailure = new_session(20);
        FixtureThreadState *failedRead = add_thread(0x2002000, 0x3002000, 101, 0x99);
        assert([readFailure rememberIOS16ExceptionActionsForThread:failedRead->thread]);
        failedRead->actions = 0;
        before = writeCount;
        assert(![readFailure restoreIOS16ExceptionActions]);
        assert(writeCount == before && readFailure->_ios16ExceptionActionsRestoreCount == 1);
    }
    puts("PASS: iOS 16 receipts reject stale identity, unchanged and zero reads, and overflow");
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
