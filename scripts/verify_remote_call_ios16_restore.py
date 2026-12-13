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
        "- (BOOL)installIOS16SharedDummyExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort exceptionMask:(uint32_t)exceptionMask",
    )
)
zone_writer = method(source, "static BOOL rc_ios16_write64_in_zone_block(uint64_t addr, uint64_t expected, uint64_t value)")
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
#include <string.h>

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS 0x58
#define RC_IOS16_ZONE_WRITE_LEN 0x20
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
static FixtureThreadState threads[48];
static int threadCount, writeCount, checked64Calls;
static uint64_t failAddress;
static int failChecked64AtCall;
static bool failNextZoneRead;
static bool changeBeforeZoneRead;
static bool failDummySetter;
static mach_port_t dummyMachForSetter;
static uint64_t dummyTroForSetter;
static int dummySetterCalls;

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
    assert(threadCount < 48 && !by_thread(thread));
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
static bool ds_kread64_checked(uint64_t address, uint64_t *out) {
    checked64Calls++;
    if (!out || checked64Calls == failChecked64AtCall) return false;
    FixtureThreadState *entry = by_actions_addr(address);
    if (!entry) return false;
    *out = entry->actions;
    return true;
}
static bool ds_kread_checked(uint64_t address, void *out, uint64_t size) {
    if (failNextZoneRead) {
        failNextZoneRead = false;
        return false;
    }
    if (!out || size != RC_IOS16_ZONE_WRITE_LEN) return false;
    FixtureThreadState *entry = by_actions_addr(address + 0x18);
    if (!entry) return false;
    if (changeBeforeZoneRead) {
        changeBeforeZoneRead = false;
        entry->actions = 0xDEAD;
    }
    uint8_t block[RC_IOS16_ZONE_WRITE_LEN] = {0};
    memcpy(block + 0x18, &entry->actions, sizeof(entry->actions));
    memcpy(out, block, sizeof(block));
    return true;
}
static void ds_kwritezoneelement(uint64_t address, const void *buffer, uint64_t size) {
    assert(size == RC_IOS16_ZONE_WRITE_LEN);
    writeCount++;
    if (address + 0x18 == failAddress) return;
    FixtureThreadState *entry = by_actions_addr(address + 0x18);
    assert(entry);
    memcpy(&entry->actions, (const uint8_t *)buffer + 0x18, sizeof(entry->actions));
}
static bool rc_is_kernel_ptr(uint64_t value) { return value >= 0x1000; }
static bool rc_kernel_ptr_matches(uint64_t actual, uint64_t expected) { return actual == expected; }
// Fixture action-table addresses are synthetic; checked reads distinguish zero from failure.
static bool rc_is_kernel_or_smr_ptr(uint64_t value) { return value != 0; }
static kern_return_t fixture_thread_set_exception_ports(mach_port_t thread, exception_mask_t mask,
                                                        mach_port_t port, exception_behavior_t behavior,
                                                        thread_state_flavor_t flavor) {
    assert(thread == dummyMachForSetter && mask != 0 && port != MACH_PORT_NULL);
    assert(behavior == (exception_behavior_t)(EXCEPTION_STATE | MACH_EXCEPTION_CODES) &&
           flavor == ARM_THREAD_STATE64);
    dummySetterCalls++;
    if (failDummySetter) return KERN_FAILURE;
    FixtureThreadState *dummy = by_actions_addr(dummyTroForSetter + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS);
    assert(dummy);
    dummy->actions = own_actions_for_port(port);
    return KERN_SUCCESS;
}
#define thread_set_exception_ports fixture_thread_set_exception_ports
''' + zone_writer + r'''

@interface RemoteCall : NSObject {
@public
    struct { uint64_t thread, threadRo; uint32_t ctid; uint64_t actions; }
        _ios16ExceptionActionsRestore[16];
    int _ios16ExceptionActionsRestoreCount;
    uint64_t _taskAddr;
    mach_port_t _firstExceptionPort, _secondExceptionPort;
    mach_port_t _dummyThreadMach;
    uint64_t _dummyThreadTro;
    bool _ios16DummyPortSetupAttempted;
    bool _sessionUnhealthy;
}
- (BOOL)rememberIOS16ExceptionActionsForThread:(uint64_t)thread;
- (BOOL)restoreIOS16ExceptionActions;
- (BOOL)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
- (BOOL)installIOS16SharedDummyExceptionActionsForThread:(uint64_t)thread
                                              exceptionPort:(mach_port_t)exceptionPort
                                              exceptionMask:(uint32_t)exceptionMask;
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
        assert([zeroSession rememberIOS16ExceptionActionsForThread:zero->thread]);
        zero->actions = own_actions_for_port(19);
        before = writeCount;
        assert([zeroSession restoreIOS16ExceptionActions]);
        assert(zero->actions == 0 && writeCount == before + 1);
        assert(zeroSession->_ios16ExceptionActionsRestoreCount == 0);

        RemoteCall *snapshotFailure = new_session(21);
        FixtureThreadState *snapshot = add_thread(0x2003000, 0x3003000, 102, 0xAB);
        uint64_t sentinel = 0xA5A5;
        failChecked64AtCall = checked64Calls + 1;
        assert(!ds_kread64_checked(snapshot->tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS, &sentinel));
        assert(sentinel == 0xA5A5); // Checked read leaves its output untouched on failure.
        uint8_t untouchedBlock[RC_IOS16_ZONE_WRITE_LEN];
        memset(untouchedBlock, 0xA5, sizeof(untouchedBlock));
        failNextZoneRead = true;
        assert(!ds_kread_checked(snapshot->tro + 0x40, untouchedBlock, sizeof(untouchedBlock)));
        for (unsigned i = 0; i < sizeof(untouchedBlock); i++) assert(untouchedBlock[i] == 0xA5);
        failChecked64AtCall = checked64Calls + 1;
        assert(![snapshotFailure rememberIOS16ExceptionActionsForThread:snapshot->thread]);
        assert(snapshotFailure->_sessionUnhealthy && snapshotFailure->_ios16ExceptionActionsRestoreCount == 0);
        assert(snapshot->actions == 0xAB);
        failChecked64AtCall = 0;

        RemoteCall *readFailure = new_session(20);
        FixtureThreadState *failedRead = add_thread(0x2002000, 0x3002000, 101, 0x99);
        assert([readFailure rememberIOS16ExceptionActionsForThread:failedRead->thread]);
        failedRead->actions = own_actions_for_port(20);
        failChecked64AtCall = checked64Calls + 1;
        before = writeCount;
        assert(![readFailure restoreIOS16ExceptionActions]);
        assert(writeCount == before && failedRead->actions == own_actions_for_port(20));
        assert(readFailure->_ios16ExceptionActionsRestoreCount == 1);
        failChecked64AtCall = 0;

        RemoteCall *zoneFailure = new_session(22);
        FixtureThreadState *zone = add_thread(0x2004000, 0x3004000, 103, 0xCD);
        assert([zoneFailure rememberIOS16ExceptionActionsForThread:zone->thread]);
        zone->actions = own_actions_for_port(22);
        failNextZoneRead = true;
        before = writeCount;
        assert(![zoneFailure restoreIOS16ExceptionActions]);
        assert(writeCount == before && zone->actions == own_actions_for_port(22));
        assert(zoneFailure->_ios16ExceptionActionsRestoreCount == 1);

        RemoteCall *changedBeforeWrite = new_session(24);
        FixtureThreadState *raced = add_thread(0x2006000, 0x3006000, 105, 0xCF);
        assert([changedBeforeWrite rememberIOS16ExceptionActionsForThread:raced->thread]);
        raced->actions = own_actions_for_port(24);
        changeBeforeZoneRead = true; // Ownership check sees our action; block read sees a new pointer.
        before = writeCount;
        assert(![changedBeforeWrite restoreIOS16ExceptionActions]);
        assert(writeCount == before && raced->actions == 0xDEAD);
        assert(changedBeforeWrite->_ios16ExceptionActionsRestoreCount == 1);

        RemoteCall *readbackFailure = new_session(23);
        FixtureThreadState *readback = add_thread(0x2005000, 0x3005000, 104, 0xCE);
        assert([readbackFailure rememberIOS16ExceptionActionsForThread:readback->thread]);
        readback->actions = own_actions_for_port(23);
        failChecked64AtCall = checked64Calls + 2; // Current read succeeds; readback fails.
        before = writeCount;
        assert(![readbackFailure restoreIOS16ExceptionActions]);
        assert(writeCount == before + 1 && readback->actions == 0xCE);
        assert(readbackFailure->_ios16ExceptionActionsRestoreCount == 1);
        failChecked64AtCall = 0;

        FixtureThreadState *dummy = add_thread(0x2007000, 0x3007000, 106, 0xD0);
        dummyMachForSetter = 57;
        dummyTroForSetter = dummy->tro;

        RemoteCall *sharedSuccess = new_session(25);
        sharedSuccess->_dummyThreadMach = dummyMachForSetter;
        sharedSuccess->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *shared = add_thread(0x2008000, 0x3008000, 107, 0xD1);
        before = writeCount;
        int settersBefore = dummySetterCalls;
        assert([sharedSuccess installIOS16SharedDummyExceptionActionsForThread:shared->thread
                                                                 exceptionPort:25 exceptionMask:1]);
        assert(sharedSuccess->_ios16DummyPortSetupAttempted && dummySetterCalls == settersBefore + 1);
        assert(shared->actions == own_actions_for_port(25) && writeCount == before + 1);
        assert(sharedSuccess->_ios16ExceptionActionsRestoreCount == 1);
        assert(sharedSuccess->_ios16ExceptionActionsRestore[0].actions == 0xD1);

        RemoteCall *staleShared = new_session(26);
        staleShared->_dummyThreadMach = dummyMachForSetter;
        staleShared->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *staleTarget = add_thread(0x2009000, 0x3009000, 108, 0xD2);
        assert([staleShared rememberIOS16ExceptionActionsForThread:staleTarget->thread]);
        staleTarget->actions = 0xD3; // Existing receipt still holds 0xD2.
        before = writeCount;
        assert(![staleShared installIOS16SharedDummyExceptionActionsForThread:staleTarget->thread
                                                                exceptionPort:26 exceptionMask:1]);
        assert(staleTarget->actions == 0xD3 && writeCount == before);
        assert(staleShared->_ios16ExceptionActionsRestoreCount == 1);

        RemoteCall *changedShared = new_session(27);
        changedShared->_dummyThreadMach = dummyMachForSetter;
        changedShared->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *changedTarget = add_thread(0x200A000, 0x300A000, 109, 0xD4);
        changeBeforeZoneRead = true;
        before = writeCount;
        assert(![changedShared installIOS16SharedDummyExceptionActionsForThread:changedTarget->thread
                                                                  exceptionPort:27 exceptionMask:1]);
        assert(changedTarget->actions == 0xDEAD && writeCount == before);
        assert(changedShared->_ios16ExceptionActionsRestoreCount == 1);
        assert(changedShared->_ios16ExceptionActionsRestore[0].actions == 0xD4);

        RemoteCall *failedTargetRead = new_session(28);
        failedTargetRead->_dummyThreadMach = dummyMachForSetter;
        failedTargetRead->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *noTargetRead = add_thread(0x200B000, 0x300B000, 110, 0xD5);
        failChecked64AtCall = checked64Calls + 1;
        before = writeCount;
        assert(![failedTargetRead installIOS16SharedDummyExceptionActionsForThread:noTargetRead->thread
                                                                    exceptionPort:28 exceptionMask:1]);
        assert(noTargetRead->actions == 0xD5 && writeCount == before);
        assert(failedTargetRead->_ios16ExceptionActionsRestoreCount == 0);
        failChecked64AtCall = 0;

        RemoteCall *failedDummyRead = new_session(29);
        failedDummyRead->_dummyThreadMach = dummyMachForSetter;
        failedDummyRead->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *noDummyRead = add_thread(0x200C000, 0x300C000, 111, 0xD6);
        failChecked64AtCall = checked64Calls + 2;
        before = writeCount;
        assert(![failedDummyRead installIOS16SharedDummyExceptionActionsForThread:noDummyRead->thread
                                                                   exceptionPort:29 exceptionMask:1]);
        assert(noDummyRead->actions == 0xD6 && writeCount == before);
        assert(failedDummyRead->_ios16ExceptionActionsRestoreCount == 0);
        failChecked64AtCall = 0;

        RemoteCall *failedSetter = new_session(30);
        failedSetter->_dummyThreadMach = dummyMachForSetter;
        failedSetter->_dummyThreadTro = dummyTroForSetter;
        FixtureThreadState *noSetter = add_thread(0x200D000, 0x300D000, 112, 0xD7);
        failDummySetter = true;
        before = writeCount;
        assert(![failedSetter installIOS16SharedDummyExceptionActionsForThread:noSetter->thread
                                                               exceptionPort:30 exceptionMask:1]);
        assert(failedSetter->_ios16DummyPortSetupAttempted && noSetter->actions == 0xD7);
        assert(writeCount == before && failedSetter->_ios16ExceptionActionsRestoreCount == 0);
        failDummySetter = false;
    }
    puts("PASS: iOS 16 receipts and shared dummy fallback retain unsafe restores");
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
