#!/usr/bin/env python3
"""Execute RemoteCall's production teardown twice with instrumented native effects."""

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


def braced_block(source: str, marker: str) -> str:
    assert marker in source, f"Missing source block: {marker}"
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), f"Unclosed source block: {marker}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
setter = method(
    source,
    "- (BOOL)setExceptionPortOnThread:(mach_port_t)exceptionPort forThread:(uint64_t)currThread useMigFilterBypass:(BOOL)useMigFilterBypass",
)
initializer = method(
    source,
    "- (int)initRemoteCallForProcess:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass",
)
quarantine = method(source, "- (void)quarantineUncertainNonIOS16ExceptionSetup:(NSString *)reason")
rotate_dummy = method(source, "- (BOOL)rotateNonIOS16DummyThreadWithFunction:(void *)dummyFunc")
teardown = method(source, "- (int)destroyRemoteCall")
assert "_excGuardPreparationAttempted && !_success" in teardown
assert "if (_destroyResult == 0 && _remoteCallDepth == 0) rc_release_shmem_cache(_shmemCache);" in teardown

# The teardown fixture below exercises the actual implementation. These source
# guards also bind its sticky flag to the production failure and retry sites.
assert "_nonIOS16ExceptionSetupUncertain = true;" in quarantine
assert "sessionUnhealthy:YES" in quarantine
for marker in ("if (!threadresume(machThread))", "if (!success)"):
    assert "quarantineUncertainNonIOS16ExceptionSetup:" in braced_block(setter, marker), marker
for marker in (
    "if (![self setExceptionPortOnThread:firstExceptionPort forThread:currThread useMigFilterBypass:useMigFilterBypass])",
    "if (![self setExceptionPortOnThread:secondExceptionPort forThread:_callThreadAddr useMigFilterBypass:useMigFilterBypass])",
):
    failure = braced_block(initializer, marker)
    guard = braced_block(failure, "if (_nonIOS16ExceptionSetupUncertain)")
    assert "[self destroyRemoteCall];" in guard and "return -1;" in guard, marker
failed_injection = braced_block(initializer, "if (!injectguardexc(currThread, guardCode))")
assert "quarantineUncertainNonIOS16ExceptionSetup:" in failed_injection
assert "[self destroyRemoteCall];" in failed_injection and "return -1;" in failed_injection
assert "!_nonIOS16ExceptionSetupUncertain" in teardown.split("BOOL remoteCleanupSafe =", 1)[1].split(";", 1)[0]
assert "_nonIOS16ExceptionSetupUncertain" in teardown.split("BOOL retainExceptionPorts =", 1)[1].split(";", 1)[0]
assert "if (!_nonIOS16ExceptionSetupUncertain && _mainThreadHandlerInstalled &&" in teardown
dummy_cleanup = teardown.split("// Retained exception ports may still reference one of these threads.", 1)[1]
cancel_dummies = braced_block(dummy_cleanup, "if (!rc_is_ios16() && !retainExceptionPorts) {")
clear_dummies = braced_block(dummy_cleanup, "if (!retainExceptionPorts) {")
for name in ("_dummyThread", "_retiredDummyThread"):
    assert f"if ({name}) pthread_cancel({name});" in cancel_dummies
    assert f"{name} = NULL;" in clear_dummies
assert "if (_pendingDummyThread && pthread_cancel(_pendingDummyThread) == 0)" in teardown
assert "if (_pendingDummyThread && !_sessionUnhealthy)" in teardown
assert "_pendingDummyThread = NULL;" in clear_dummies
assert "[self rotateNonIOS16DummyThreadWithFunction:dummyFunc]" in initializer
assert rotate_dummy.index("_pendingDummyThread = replacement;") < rotate_dummy.index("rc_task_get_ipc_port_kobject(")
assert rotate_dummy.index("if (replacementTro)") < rotate_dummy.index("_retiredDummyThread = _dummyThread;")
assert rotate_dummy.index("_dummyThreadTro = replacementTro;") < rotate_dummy.index("_pendingDummyThread = NULL;")
assert "@finally" in rotate_dummy and "pthread_cancel(_pendingDummyThread) == 0" in rotate_dummy
methods = "\n".join(
    method(source, signature)
    for signature in (
        "- (int)destroyRemoteCall",
        "- (void)dealloc",
        "- (BOOL)rememberIOS16ExceptionActionsForThread:(uint64_t)thread",
        "- (BOOL)restoreIOS16ExceptionActions",
        "- (BOOL)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo",
        "- (BOOL)rotateNonIOS16DummyThreadWithFunction:(void *)dummyFunc",
    )
)

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS 0x58
#define RC_IOS16_DEBUG_LOG(...) do { if (0) fprintf(stderr, __VA_ARGS__); } while (0)
#define OWN_ACTIONS 0xDEADULL
#define OWN_NON_GUARD_ACTIONS 0xD00DULL
static const uint64_t off_thread_ctid = 0x20;

typedef struct { uint64_t unused; } arm_thread_state64_internal;
struct vmshmem { uint64_t localAddress; bool used; };
typedef struct {
    int remoteCalls;
    int portDestructs;
    int threadCancels;
    int handlerRemovals;
    int threadRestores;
    int errorRecords;
    int zoneWrites;
    int leaseFinishes;
    int leaseFailures;
    int localMappingSweeps;
} Effects;

static Effects effects;
static void rc_release_shmem_cache(struct vmshmem *cache) {
    assert(cache);
    effects.localMappingSweeps++;
}
static BOOL isIOS16 = YES;
static pthread_t replacementThread;
static mach_port_t replacementMach;
static uint64_t replacementTask, replacementAddr, replacementTro;
static int replacementCreateError, replacementCreateCalls;
static bool throwReplacementLookup;
static pthread_t cancelledThreads[64];
static pthread_t failCancelThread;
static int failCancelAttempts;
static uint64_t failAddress = 0;
static int checked64Calls, failChecked64AtCall;
static uint64_t writeAddresses[16];
static uint64_t writeValues[16];
typedef struct { uint64_t thread; uint64_t actions; uint32_t ctid; bool valid; } FixtureEntry;
static FixtureEntry entries[16];
static int entryCount;

static FixtureEntry *fixture_entry(uint64_t thread) {
    for (int i = 0; i < entryCount; i++) if (entries[i].thread == thread) return &entries[i];
    return NULL;
}
static FixtureEntry *fixture_action_entry(uint64_t address) {
    for (int i = 0; i < entryCount; i++)
        if (entries[i].thread + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS == address) return &entries[i];
    return NULL;
}
static FixtureEntry *fixture_add_thread(uint64_t thread, uint64_t actions) {
    assert(entryCount < 16 && !fixture_entry(thread));
    FixtureEntry *entry = &entries[entryCount++];
    *entry = (FixtureEntry){thread, actions, 1, true};
    return entry;
}

static bool rc_is_ios16(void) { return isIOS16; }
static bool rc_is_kernel_ptr(uint64_t value) { return value >= 0x1000; }
// The fixture uses small synthetic action-table addresses; checked reads distinguish zero from failure.
static bool rc_is_kernel_or_smr_ptr(uint64_t value) { return value != 0; }
static uint64_t thread_get_t_tro(uint64_t thread) {
    if (thread == replacementAddr && replacementAddr) return replacementTro;
    return thread;
}
static bool rc_validate_thread_candidate(uint64_t thread, uint64_t task) {
    FixtureEntry *entry = fixture_entry(thread);
    return task == 0xA && entry && entry->valid;
}
static uint32_t ds_kread32(uint64_t address) {
    for (int i = 0; i < entryCount; i++)
        if (entries[i].thread + off_thread_ctid == address) return entries[i].ctid;
    return 0;
}
static uint64_t ds_kread64(uint64_t address) {
    FixtureEntry *entry = fixture_action_entry(address);
    return entry ? entry->actions : 0;
}
static bool ds_kread64_checked(uint64_t address, uint64_t *out) {
    checked64Calls++;
    if (!out || checked64Calls == failChecked64AtCall) return false;
    FixtureEntry *entry = fixture_action_entry(address);
    if (!entry) return false;
    *out = entry->actions;
    return true;
}
static int fixture_remote_call(const char *name) {
    assert(strcmp(name, "munmap") == 0 || strcmp(name, "pthread_exit") == 0);
    effects.remoteCalls++;
    return 0;
}
static kern_return_t fixture_port_destruct(mach_port_t port) {
    assert(port != MACH_PORT_NULL);
    effects.portDestructs++;
    return KERN_SUCCESS;
}
static int fixture_thread_cancel(pthread_t thread) {
    assert(thread != NULL);
    assert(effects.threadCancels < 64);
    cancelledThreads[effects.threadCancels] = thread;
    effects.threadCancels++;
    if (thread == failCancelThread && failCancelAttempts > 0) {
        failCancelAttempts--;
        return 1;
    }
    return 0;
}
static int fixture_create_suspended(pthread_t *thread, const pthread_attr_t *attrs,
                                    void *(*start)(void *), void *arg) {
    (void)attrs; (void)start; (void)arg;
    replacementCreateCalls++;
    *thread = replacementThread;
    return replacementCreateError;
}
static mach_port_t fixture_mach_thread(pthread_t thread) {
    assert(thread == replacementThread);
    return replacementMach;
}
static uint64_t fixture_task_self(void) { return replacementTask; }
static uint64_t fixture_ipc_kobject(uint64_t task, mach_port_t port) {
    assert(task == replacementTask && port == replacementMach);
    if (throwReplacementLookup) @throw [NSException exceptionWithName:@"fixture lookup"
                                                                 reason:@"injected"
                                                               userInfo:nil];
    return replacementAddr;
}
// Teardown fixture stubs the zone writer; the restore fixture extracts the real helper.
static BOOL rc_ios16_write64_in_zone_block(uint64_t address, uint64_t expected, uint64_t value) {
    FixtureEntry *entry = fixture_action_entry(address);
    assert(entry && entry->actions == expected);
    assert(effects.zoneWrites < 16);
    writeAddresses[effects.zoneWrites] = address;
    writeValues[effects.zoneWrites] = value;
    effects.zoneWrites++;
    if (address == failAddress) return NO;
    entry->actions = value;
    return ds_kread64(address) == value;
}
static void eagle_rc_lease_finish_session(void *identity, bool clean) {
    assert(identity);
    effects.leaseFinishes++;
    if (!clean) effects.leaseFailures++;
}

#define RemoteArbCallWithTimeout(timeout, instance, function, ...) fixture_remote_call(#function)
#define mach_port_destruct(task, port, srdelta, guard) fixture_port_destruct(port)
#define pthread_cancel(thread) fixture_thread_cancel(thread)
#define pthread_create_suspended_np(thread, attrs, start, arg) fixture_create_suspended(thread, attrs, start, arg)
#define pthread_mach_thread_np(thread) fixture_mach_thread(thread)
#define task_self() fixture_task_self()
#define rc_task_get_ipc_port_kobject(task, port) fixture_ipc_kobject(task, port)

@interface RemoteCall : NSObject {
@public
    bool _destroyed;
    bool _destroying;
    int _destroyResult;
    bool _nativeLeaseRegistered;
    bool _firstPortSetupAttempted;
    bool _excGuardPreparationAttempted;
    bool _nonIOS16ExceptionSetupUncertain;
    bool _ios16DummyPortSetupAttempted;
    bool _success;
    bool _sessionUnhealthy;
    bool _mainThreadHandlerInstalled;
    bool _creatingExtraThread;
    bool _trojanMemIsStackFallback;
    bool _originalThreadNeedsRestore;
    bool _liveContainerRuntime;
    uint64_t _trojanMem;
    uint64_t _trojanMemScratchOffset;
    uint64_t _trojanThreadAddr;
    uint64_t _taskAddr;
    NSUInteger _remoteCallDepth;
    struct vmshmem _shmemCache[3];
    mach_port_t _firstExceptionPort;
    mach_port_t _secondExceptionPort;
    pthread_t _dummyThread;
    pthread_t _retiredDummyThread;
    pthread_t _pendingDummyThread;
    mach_port_t _dummyThreadMach;
    uint64_t _dummyThreadAddr;
    uint64_t _dummyThreadTro;
    arm_thread_state64_internal _originalState;
    NSMutableDictionary *_selectorCache;
    NSMutableDictionary *_classCache;
    struct { uint64_t thread; uint64_t threadRo; uint32_t ctid; uint64_t actions; }
        _ios16ExceptionActionsRestore[16];
    int _ios16ExceptionActionsRestoreCount;
}
@property(nonatomic, strong) NSMutableArray *threadList;
- (int)destroyRemoteCall;
- (BOOL)rememberIOS16ExceptionActionsForThread:(uint64_t)thread;
- (BOOL)restoreIOS16ExceptionActions;
- (BOOL)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread
                                exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage;
- (BOOL)removeTrackedMainThreadExceptionHandlerBestEffort;
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state;
- (void)recordRemoteCallError:(NSString *)message timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy;
@end

@implementation RemoteCall
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread
                                exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage {
    (void)stage;
    FixtureEntry *entry = fixture_entry(thread);
    return entry && entry->actions == OWN_ACTIONS &&
        (exceptionPort == _firstExceptionPort || exceptionPort == _secondExceptionPort);
}
- (BOOL)removeTrackedMainThreadExceptionHandlerBestEffort {
    effects.handlerRemovals++;
    return NO;
}
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state {
    (void)state;
    effects.threadRestores++;
    return YES;
}
- (void)recordRemoteCallError:(NSString *)message timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy {
    (void)message;
    (void)timeout;
    effects.errorRecords++;
    if (unhealthy) _sessionUnhealthy = true;
}
''' + methods + r'''
@end

static void assert_no_more_effects(Effects before) {
    assert(memcmp(&before, &effects, sizeof(before)) == 0);
}

static RemoteCall *fixture_dummy_owner(pthread_t oldThread, mach_port_t firstPort) {
    RemoteCall *call = [RemoteCall new];
    call->_nativeLeaseRegistered = true;
    call->_dummyThread = oldThread;
    call->_dummyThreadMach = 81;
    call->_dummyThreadAddr = 0x81000;
    call->_dummyThreadTro = 0x82000;
    call->_firstExceptionPort = firstPort;
    call->_secondExceptionPort = firstPort + 1;
    return call;
}

static void fixture_replacement(pthread_t thread) {
    replacementThread = thread;
    replacementMach = 91;
    replacementTask = 0xA;
    replacementAddr = 0x91000;
    replacementTro = 0x92000;
    replacementCreateError = 0;
    throwReplacementLookup = false;
}

int main(void) {
    @autoreleasepool {
        RemoteCall *first = [RemoteCall new];
        first->_success = true;
        first->_nativeLeaseRegistered = true;
        first->_trojanMem = 0x4000;
        first->_creatingExtraThread = false;
        first->_trojanThreadAddr = 0x9000;
        first->_taskAddr = 0xA;
        first->_firstExceptionPort = 11;
        first->_secondExceptionPort = 12;
        NSMutableArray *firstThreads = [NSMutableArray arrayWithObjects:@(0x1000), @(0x1001), nil];
        first.threadList = firstThreads;
        FixtureEntry *firstThread = fixture_add_thread(0x1000, 0xAA);
        assert([first rememberIOS16ExceptionActionsForThread:firstThread->thread]);
        firstThread->actions = OWN_ACTIONS;
        assert([first destroyRemoteCall] == 0);
        assert(first.threadList != firstThreads && first.threadList.count == 0);
        assert(effects.remoteCalls == 1 && effects.portDestructs == 2);
        assert(effects.leaseFinishes == 1 && effects.leaseFailures == 0);
        assert(effects.localMappingSweeps == 1);
        assert(effects.zoneWrites == 1 && writeAddresses[0] == 0x1058 && writeValues[0] == 0xAA);

        RemoteCall *second = [RemoteCall new];
        second->_taskAddr = 0xA;
        FixtureEntry *secondThread = fixture_add_thread(0x2000, 0xBB);
        assert([second rememberIOS16ExceptionActionsForThread:secondThread->thread]);
        secondThread->actions = OWN_ACTIONS;
        Effects afterSuccess = effects;
        assert([first destroyRemoteCall] == 0);
        assert(first.threadList.count == 0);
        assert_no_more_effects(afterSuccess);
        __weak RemoteCall *releasedFirst = first;
        first = nil; // The extracted dealloc calls destroyRemoteCall again.
        assert(releasedFirst == nil);
        assert_no_more_effects(afterSuccess);

        second->_sessionUnhealthy = true;
        second->_nativeLeaseRegistered = true;
        second->_mainThreadHandlerInstalled = true;
        second->_originalThreadNeedsRestore = true;
        second->_firstExceptionPort = 21;
        second->_secondExceptionPort = 22;
        NSMutableArray *quarantinedThreads = [NSMutableArray arrayWithObjects:@(0x2000), @(0x2001), nil];
        second.threadList = quarantinedThreads;
        assert([second destroyRemoteCall] == -1);
        assert(second.threadList == quarantinedThreads && second.threadList.count == 2);
        assert([second.threadList[0] unsignedLongLongValue] == 0x2000);
        assert([second.threadList[1] unsignedLongLongValue] == 0x2001);
        assert(effects.handlerRemovals == 1 && effects.threadRestores == 2);
        assert(effects.leaseFinishes == 2 && effects.leaseFailures == 1);
        assert(effects.localMappingSweeps == 1);
        assert(effects.portDestructs == 2 && effects.zoneWrites == 2);
        assert(writeAddresses[1] == 0x2058 && writeValues[1] == 0xBB);
        Effects afterFailure = effects;
        assert([second destroyRemoteCall] == -1);
        assert(second.threadList == quarantinedThreads && second.threadList.count == 2);
        assert_no_more_effects(afterFailure);
        __weak RemoteCall *releasedSecond = second;
        second = nil;
        assert(releasedSecond == nil);
        assert_no_more_effects(afterFailure);

        // A failed readback must retain the port and poison the lease.
        RemoteCall *failedWrite = [RemoteCall new];
        failedWrite->_nativeLeaseRegistered = true;
        failedWrite->_taskAddr = 0xA;
        failedWrite->_firstExceptionPort = 23;
        failedWrite->_secondExceptionPort = 24;
        FixtureEntry *failedThread = fixture_add_thread(0x3000, 0xCC);
        assert([failedWrite rememberIOS16ExceptionActionsForThread:failedThread->thread]);
        failedThread->actions = OWN_ACTIONS;
        failAddress = 0x3058;
        Effects beforeFailedWrite = effects;
        assert([failedWrite destroyRemoteCall] == -1);
        assert(effects.portDestructs == beforeFailedWrite.portDestructs);
        assert(effects.leaseFailures == beforeFailedWrite.leaseFailures + 1);
        assert(failedWrite->_ios16ExceptionActionsRestoreCount == 1);
        Effects afterFailedWrite = effects;
        assert([failedWrite destroyRemoteCall] == -1);
        failedWrite = nil;
        assert_no_more_effects(afterFailedWrite);
        failAddress = 0;

        // Sending pthread_exit does not prove that the extra thread exited.
        // Its skipped receipt must keep the first port and lease quarantined.
        RemoteCall *extra = [RemoteCall new];
        extra->_success = true;
        extra->_nativeLeaseRegistered = true;
        extra->_creatingExtraThread = true;
        extra->_trojanMem = 0x7000;
        extra->_trojanThreadAddr = 0x9000;
        extra->_taskAddr = 0xA;
        extra->_firstExceptionPort = 25;
        extra->_secondExceptionPort = 26;
        FixtureEntry *extraThread = fixture_add_thread(0x9000, 0xDD);
        assert([extra rememberIOS16ExceptionActionsForThread:extraThread->thread]);
        extraThread->actions = OWN_ACTIONS;
        Effects beforeExtra = effects;
        assert([extra destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeExtra.remoteCalls + 2);
        assert(effects.portDestructs == beforeExtra.portDestructs);
        assert(effects.leaseFailures == beforeExtra.leaseFailures + 1);
        assert(extra->_ios16ExceptionActionsRestoreCount == 1);
        Effects afterExtra = effects;
        assert([extra destroyRemoteCall] == -1);
        extra = nil;
        assert_no_more_effects(afterExtra);

        // A receipt for the same address is insufficient after ctid reuse.
        RemoteCall *extraStale = [RemoteCall new];
        extraStale->_success = true;
        extraStale->_nativeLeaseRegistered = true;
        extraStale->_creatingExtraThread = true;
        extraStale->_trojanMem = 0x8100;
        extraStale->_trojanThreadAddr = 0xD000;
        extraStale->_taskAddr = 0xA;
        extraStale->_firstExceptionPort = 37;
        extraStale->_secondExceptionPort = 38;
        FixtureEntry *extraStaleThread = fixture_add_thread(0xD000, 0xAD);
        assert([extraStale rememberIOS16ExceptionActionsForThread:extraStaleThread->thread]);
        extraStaleThread->actions = OWN_ACTIONS;
        extraStaleThread->ctid = 2;
        Effects beforeExtraStale = effects;
        assert([extraStale destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeExtraStale.remoteCalls &&
               effects.portDestructs == beforeExtraStale.portDestructs &&
               effects.leaseFailures == beforeExtraStale.leaseFailures + 1);
        Effects afterExtraStale = effects;
        assert([extraStale destroyRemoteCall] == -1);
        extraStale = nil;
        assert_no_more_effects(afterExtraStale);

        // A changed task owner also blocks the extra-thread cleanup path.
        RemoteCall *extraWrongTask = [RemoteCall new];
        extraWrongTask->_success = true;
        extraWrongTask->_nativeLeaseRegistered = true;
        extraWrongTask->_creatingExtraThread = true;
        extraWrongTask->_trojanMem = 0x8200;
        extraWrongTask->_trojanThreadAddr = 0xE000;
        extraWrongTask->_taskAddr = 0xA;
        extraWrongTask->_firstExceptionPort = 39;
        extraWrongTask->_secondExceptionPort = 40;
        FixtureEntry *wrongTaskThread = fixture_add_thread(0xE000, 0xAE);
        assert([extraWrongTask rememberIOS16ExceptionActionsForThread:wrongTaskThread->thread]);
        wrongTaskThread->actions = OWN_ACTIONS;
        extraWrongTask->_taskAddr = 0xB;
        Effects beforeWrongTask = effects;
        assert([extraWrongTask destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeWrongTask.remoteCalls &&
               effects.portDestructs == beforeWrongTask.portDestructs &&
               effects.leaseFailures == beforeWrongTask.leaseFailures + 1);
        Effects afterWrongTask = effects;
        assert([extraWrongTask destroyRemoteCall] == -1);
        extraWrongTask = nil;
        assert_no_more_effects(afterWrongTask);

        // A reused thread identity cannot authorize restoring its old action.
        RemoteCall *stale = [RemoteCall new];
        stale->_nativeLeaseRegistered = true;
        stale->_taskAddr = 0xA;
        stale->_firstExceptionPort = 27;
        stale->_secondExceptionPort = 28;
        FixtureEntry *staleThread = fixture_add_thread(0xA000, 0xEE);
        assert([stale rememberIOS16ExceptionActionsForThread:staleThread->thread]);
        staleThread->actions = OWN_ACTIONS;
        staleThread->ctid = 2;
        Effects beforeStale = effects;
        assert([stale destroyRemoteCall] == -1);
        assert(effects.zoneWrites == beforeStale.zoneWrites &&
               effects.portDestructs == beforeStale.portDestructs &&
               effects.leaseFailures == beforeStale.leaseFailures + 1);
        assert(stale->_ios16ExceptionActionsRestoreCount == 1);
        Effects afterStale = effects;
        assert([stale destroyRemoteCall] == -1);
        stale = nil;
        assert_no_more_effects(afterStale);

        // The helper's dummy exception handler has no verified receipt yet.
        RemoteCall *dummy = [RemoteCall new];
        dummy->_nativeLeaseRegistered = true;
        dummy->_ios16DummyPortSetupAttempted = true;
        dummy->_firstExceptionPort = 29;
        dummy->_secondExceptionPort = 30;
        Effects beforeDummy = effects;
        assert([dummy destroyRemoteCall] == -1);
        assert(effects.portDestructs == beforeDummy.portDestructs &&
               effects.leaseFailures == beforeDummy.leaseFailures + 1);
        Effects afterDummy = effects;
        assert([dummy destroyRemoteCall] == -1);
        dummy = nil;
        assert_no_more_effects(afterDummy);

        // An extra thread without a receipt cannot issue remote cleanup.
        RemoteCall *missing = [RemoteCall new];
        missing->_success = true;
        missing->_nativeLeaseRegistered = true;
        missing->_creatingExtraThread = true;
        missing->_trojanMem = 0x8000;
        missing->_trojanThreadAddr = 0xB000;
        missing->_firstExceptionPort = 33;
        missing->_secondExceptionPort = 34;
        Effects beforeMissing = effects;
        assert([missing destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeMissing.remoteCalls &&
               effects.portDestructs == beforeMissing.portDestructs &&
               effects.leaseFailures == beforeMissing.leaseFailures + 1);
        Effects afterMissing = effects;
        assert([missing destroyRemoteCall] == -1);
        missing = nil;
        assert_no_more_effects(afterMissing);

        // An unchanged non-GUARD table cannot prove no in-place mutation.
        RemoteCall *nonGuard = [RemoteCall new];
        nonGuard->_nativeLeaseRegistered = true;
        nonGuard->_taskAddr = 0xA;
        nonGuard->_firstExceptionPort = 35;
        nonGuard->_secondExceptionPort = 36;
        FixtureEntry *nonGuardThread = fixture_add_thread(0xC000, OWN_NON_GUARD_ACTIONS);
        assert([nonGuard rememberIOS16ExceptionActionsForThread:nonGuardThread->thread]);
        Effects beforeNonGuard = effects;
        assert([nonGuard destroyRemoteCall] == -1);
        assert(effects.zoneWrites == beforeNonGuard.zoneWrites &&
               effects.portDestructs == beforeNonGuard.portDestructs &&
               effects.leaseFailures == beforeNonGuard.leaseFailures + 1);
        assert(nonGuard->_ios16ExceptionActionsRestoreCount == 1);
        Effects afterNonGuard = effects;
        assert([nonGuard destroyRemoteCall] == -1);
        nonGuard = nil;
        assert_no_more_effects(afterNonGuard);

        // An unchanged pointer is ambiguous even without a known Eagle port.
        RemoteCall *unchanged = [RemoteCall new];
        unchanged->_nativeLeaseRegistered = true;
        unchanged->_taskAddr = 0xA;
        unchanged->_firstExceptionPort = 43;
        unchanged->_secondExceptionPort = 44;
        FixtureEntry *unchangedThread = fixture_add_thread(0xF000, 0xAB);
        assert([unchanged rememberIOS16ExceptionActionsForThread:unchangedThread->thread]);
        Effects beforeUnchanged = effects;
        assert([unchanged destroyRemoteCall] == -1);
        assert(effects.zoneWrites == beforeUnchanged.zoneWrites &&
               effects.portDestructs == beforeUnchanged.portDestructs &&
               effects.leaseFailures == beforeUnchanged.leaseFailures + 1);
        assert(unchanged->_ios16ExceptionActionsRestoreCount == 1);
        Effects afterUnchanged = effects;
        assert([unchanged destroyRemoteCall] == -1);
        unchanged = nil;
        assert_no_more_effects(afterUnchanged);

        // A checked zero original is valid and may be restored with readback.
        RemoteCall *zero = [RemoteCall new];
        zero->_nativeLeaseRegistered = true;
        zero->_taskAddr = 0xA;
        zero->_firstExceptionPort = 45;
        zero->_secondExceptionPort = 46;
        FixtureEntry *zeroThread = fixture_add_thread(0x10000, 0);
        assert([zero rememberIOS16ExceptionActionsForThread:zeroThread->thread]);
        zeroThread->actions = OWN_ACTIONS;
        Effects beforeZero = effects;
        assert([zero destroyRemoteCall] == 0);
        assert(zeroThread->actions == 0 && zero->_ios16ExceptionActionsRestoreCount == 0);
        assert(effects.portDestructs == beforeZero.portDestructs + 2 &&
               effects.leaseFailures == beforeZero.leaseFailures);
        Effects afterZero = effects;
        assert([zero destroyRemoteCall] == 0);
        zero = nil;
        assert_no_more_effects(afterZero);

        // A checked current-read failure retains the receipt and exception ports.
        RemoteCall *failedRead = [RemoteCall new];
        failedRead->_nativeLeaseRegistered = true;
        failedRead->_taskAddr = 0xA;
        failedRead->_firstExceptionPort = 47;
        failedRead->_secondExceptionPort = 48;
        FixtureEntry *readThread = fixture_add_thread(0x11000, 0xAC);
        assert([failedRead rememberIOS16ExceptionActionsForThread:readThread->thread]);
        readThread->actions = OWN_ACTIONS;
        failChecked64AtCall = checked64Calls + 1;
        Effects beforeRead = effects;
        assert([failedRead destroyRemoteCall] == -1);
        assert(effects.zoneWrites == beforeRead.zoneWrites &&
               effects.portDestructs == beforeRead.portDestructs &&
               effects.leaseFailures == beforeRead.leaseFailures + 1);
        assert(failedRead->_ios16ExceptionActionsRestoreCount == 1);
        assert(readThread->actions == OWN_ACTIONS);
        Effects afterRead = effects;
        assert([failedRead destroyRemoteCall] == -1);
        failedRead = nil;
        assert_no_more_effects(afterRead);
        failChecked64AtCall = 0;

        isIOS16 = NO;
        // Execute the production retry rotation. A new tuple is published
        // only after all lookups succeed; both old and new remain owned.
        pthread_t oldRotation = (pthread_t)(uintptr_t)0xB000;
        pthread_t newRotation = (pthread_t)(uintptr_t)0xC000;
        RemoteCall *rotated = fixture_dummy_owner(oldRotation, 61);
        fixture_replacement(newRotation);
        int beforeRotateCreate = replacementCreateCalls;
        int beforeRotateCancel = effects.threadCancels;
        assert([rotated rotateNonIOS16DummyThreadWithFunction:(void *)(uintptr_t)1]);
        assert(replacementCreateCalls == beforeRotateCreate + 1 &&
               effects.threadCancels == beforeRotateCancel);
        assert(rotated->_retiredDummyThread == oldRotation &&
               rotated->_dummyThread == newRotation &&
               rotated->_dummyThreadMach == replacementMach &&
               rotated->_dummyThreadAddr == replacementAddr &&
               rotated->_dummyThreadTro == replacementTro &&
               rotated->_pendingDummyThread == NULL);
        assert(![rotated rotateNonIOS16DummyThreadWithFunction:(void *)(uintptr_t)1]);
        assert(replacementCreateCalls == beforeRotateCreate + 1);
        assert([rotated destroyRemoteCall] == 0);
        assert(effects.threadCancels == beforeRotateCancel + 2 &&
               cancelledThreads[beforeRotateCancel] == newRotation &&
               cancelledThreads[beforeRotateCancel + 1] == oldRotation &&
               rotated->_dummyThread == NULL && rotated->_retiredDummyThread == NULL);
        Effects afterRotation = effects;
        assert([rotated destroyRemoteCall] == 0);
        rotated = nil;
        assert_no_more_effects(afterRotation);

        // A failed creation, Mach lookup, task lookup, object lookup, TRO
        // lookup, or thrown lookup must never publish a partial tuple.
        for (int kind = 0; kind < 7; kind++) {
            pthread_t old = (pthread_t)(uintptr_t)(0xB100 + kind);
            pthread_t candidate = (pthread_t)(uintptr_t)(0xC100 + kind);
            RemoteCall *failedRotate = fixture_dummy_owner(old, (mach_port_t)(63 + 2 * kind));
            fixture_replacement(candidate);
            if (kind == 0) { replacementCreateError = 1; replacementThread = NULL; }
            if (kind == 1) replacementMach = MACH_PORT_NULL;
            if (kind == 2) replacementTask = 0;
            if (kind == 3) replacementAddr = 0;
            if (kind == 4) replacementTro = 0;
            if (kind == 5) throwReplacementLookup = true;
            if (kind == 6) { replacementAddr = 0; failCancelThread = candidate; failCancelAttempts = 1; }
            int beforeCreate = replacementCreateCalls;
            int beforeCancel = effects.threadCancels;
            BOOL threw = NO;
            BOOL didRotate = NO;
            @try {
                didRotate = [failedRotate rotateNonIOS16DummyThreadWithFunction:(void *)(uintptr_t)1];
            } @catch (NSException *exception) {
                (void)exception;
                threw = YES;
            }
            assert(threw == (kind == 5) && !didRotate && replacementCreateCalls == beforeCreate + 1);
            assert(failedRotate->_dummyThread == old &&
                   failedRotate->_dummyThreadMach == 81 &&
                   failedRotate->_dummyThreadAddr == 0x81000 &&
                   failedRotate->_dummyThreadTro == 0x82000 &&
                   failedRotate->_retiredDummyThread == NULL);
            assert(failedRotate->_pendingDummyThread == (kind == 6 ? candidate : NULL));
            assert([failedRotate destroyRemoteCall] == 0);
            int expectedCancels = kind == 0 ? 1 : (kind == 6 ? 3 : 2);
            assert(effects.threadCancels == beforeCancel + expectedCancels);
            if (kind == 0) {
                assert(cancelledThreads[beforeCancel] == old);
            } else if (kind == 6) {
                assert(cancelledThreads[beforeCancel] == candidate &&
                       cancelledThreads[beforeCancel + 1] == candidate &&
                       cancelledThreads[beforeCancel + 2] == old);
            } else {
                assert(cancelledThreads[beforeCancel] == candidate &&
                       cancelledThreads[beforeCancel + 1] == old);
            }
            Effects afterFailedRotate = effects;
            assert([failedRotate destroyRemoteCall] == 0);
            failedRotate = nil;
            assert_no_more_effects(afterFailedRotate);
            failCancelThread = NULL;
            failCancelAttempts = 0;
        }

        // If cancellation fails twice, teardown retains the pending candidate,
        // both exception ports and the native lease rather than claiming clean.
        pthread_t oldPending = (pthread_t)(uintptr_t)0xB200;
        pthread_t newPending = (pthread_t)(uintptr_t)0xC200;
        RemoteCall *pendingRotation = fixture_dummy_owner(oldPending, 79);
        fixture_replacement(newPending);
        replacementAddr = 0;
        failCancelThread = newPending;
        failCancelAttempts = 2;
        int beforePendingCancel = effects.threadCancels;
        int beforePendingPorts = effects.portDestructs;
        int beforePendingLeaseFailures = effects.leaseFailures;
        assert(![pendingRotation rotateNonIOS16DummyThreadWithFunction:(void *)(uintptr_t)1]);
        assert(pendingRotation->_pendingDummyThread == newPending);
        assert([pendingRotation destroyRemoteCall] == -1);
        assert(effects.threadCancels == beforePendingCancel + 2 &&
               cancelledThreads[beforePendingCancel] == newPending &&
               cancelledThreads[beforePendingCancel + 1] == newPending &&
               effects.portDestructs == beforePendingPorts &&
               effects.leaseFailures == beforePendingLeaseFailures + 1 &&
               pendingRotation->_dummyThread == oldPending &&
               pendingRotation->_pendingDummyThread == newPending);
        Effects afterPendingRotation = effects;
        assert([pendingRotation destroyRemoteCall] == -1);
        pendingRotation = nil;
        assert_no_more_effects(afterPendingRotation);
        failCancelThread = NULL;
        failCancelAttempts = 0;

        // A successful rotation can later become uncertain. Teardown must
        // retain both dummies if either may still be referenced by a helper.
        RemoteCall *uncertainRotation = fixture_dummy_owner((pthread_t)(uintptr_t)0xB300, 81);
        fixture_replacement((pthread_t)(uintptr_t)0xC300);
        assert([uncertainRotation rotateNonIOS16DummyThreadWithFunction:(void *)(uintptr_t)1]);
        uncertainRotation->_success = true;
        uncertainRotation->_trojanMem = 0x4C00;
        uncertainRotation->_nonIOS16ExceptionSetupUncertain = true;
        int beforeUncertainCancel = effects.threadCancels;
        int beforeUncertainPorts = effects.portDestructs;
        assert([uncertainRotation destroyRemoteCall] == -1);
        assert(effects.threadCancels == beforeUncertainCancel &&
               effects.portDestructs == beforeUncertainPorts &&
               uncertainRotation->_dummyThread == (pthread_t)(uintptr_t)0xC300 &&
               uncertainRotation->_retiredDummyThread == (pthread_t)(uintptr_t)0xB300);
        Effects afterUncertainRotation = effects;
        assert([uncertainRotation destroyRemoteCall] == -1);
        uncertainRotation = nil;
        assert_no_more_effects(afterUncertainRotation);

        // A non-iOS16 session without setup uncertainty uses ordinary cleanup.
        RemoteCall *cleanNon16 = [RemoteCall new];
        cleanNon16->_nativeLeaseRegistered = true;
        cleanNon16->_success = true;
        cleanNon16->_trojanMem = 0x4900;
        cleanNon16->_firstExceptionPort = 49;
        cleanNon16->_secondExceptionPort = 50;
        Effects beforeCleanNon16 = effects;
        assert([cleanNon16 destroyRemoteCall] == 0);
        assert(effects.remoteCalls == beforeCleanNon16.remoteCalls + 1 &&
               effects.portDestructs == beforeCleanNon16.portDestructs + 2 &&
               effects.leaseFailures == beforeCleanNon16.leaseFailures);
        Effects afterCleanNon16 = effects;
        assert([cleanNon16 destroyRemoteCall] == 0);
        cleanNon16 = nil;
        assert_no_more_effects(afterCleanNon16);

        // A prior setter/injection failure remains unsafe even if a later
        // candidate appeared to initialize successfully. Never send remote
        // cleanup or destroy ports once the uncertainty flag is set.
        RemoteCall *uncertainNon16 = [RemoteCall new];
        uncertainNon16->_nativeLeaseRegistered = true;
        uncertainNon16->_success = true;
        uncertainNon16->_trojanMem = 0x4A00;
        uncertainNon16->_firstExceptionPort = 51;
        uncertainNon16->_secondExceptionPort = 52;
        uncertainNon16->_dummyThread = pthread_self();
        uncertainNon16->_mainThreadHandlerInstalled = true;
        uncertainNon16->_nonIOS16ExceptionSetupUncertain = true;
        Effects beforeUncertainNon16 = effects;
        assert([uncertainNon16 destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeUncertainNon16.remoteCalls &&
               effects.portDestructs == beforeUncertainNon16.portDestructs &&
               effects.leaseFailures == beforeUncertainNon16.leaseFailures + 1 &&
               effects.errorRecords == beforeUncertainNon16.errorRecords + 1 &&
               effects.threadCancels == beforeUncertainNon16.threadCancels &&
               effects.handlerRemovals == beforeUncertainNon16.handlerRemovals);
        assert(uncertainNon16->_firstExceptionPort == 51 &&
               uncertainNon16->_secondExceptionPort == 52 &&
               uncertainNon16->_dummyThread != NULL &&
               uncertainNon16->_mainThreadHandlerInstalled);
        Effects afterUncertainNon16 = effects;
        assert([uncertainNon16 destroyRemoteCall] == -1);
        uncertainNon16 = nil;
        assert_no_more_effects(afterUncertainNon16);

        // The same uncertainty must also block pthread_exit on an extra
        // remote thread; replying to that call would not prove its exit.
        RemoteCall *uncertainExtraNon16 = [RemoteCall new];
        uncertainExtraNon16->_nativeLeaseRegistered = true;
        uncertainExtraNon16->_success = true;
        uncertainExtraNon16->_creatingExtraThread = true;
        uncertainExtraNon16->_trojanMem = 0x4B00;
        uncertainExtraNon16->_firstExceptionPort = 53;
        uncertainExtraNon16->_secondExceptionPort = 54;
        uncertainExtraNon16->_nonIOS16ExceptionSetupUncertain = true;
        Effects beforeUncertainExtra = effects;
        assert([uncertainExtraNon16 destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforeUncertainExtra.remoteCalls &&
               effects.portDestructs == beforeUncertainExtra.portDestructs &&
               effects.leaseFailures == beforeUncertainExtra.leaseFailures + 1);
        Effects afterUncertainExtra = effects;
        assert([uncertainExtraNon16 destroyRemoteCall] == -1);
        uncertainExtraNon16 = nil;
        assert_no_more_effects(afterUncertainExtra);

        RemoteCall *third = [RemoteCall new];
        third->_nativeLeaseRegistered = true;
        third->_dummyThread = pthread_self();
        Effects beforeThird = effects;
        assert([third destroyRemoteCall] == 0);
        assert(effects.threadCancels == beforeThird.threadCancels + 1);
        assert(effects.leaseFinishes == beforeThird.leaseFinishes + 1 &&
               effects.leaseFailures == beforeThird.leaseFailures);
        Effects afterCancel = effects;
        assert([third destroyRemoteCall] == 0);
        third = nil;
        assert_no_more_effects(afterCancel);

        // Initialization can create a remote thread before _success is set.
        // The transport cannot safely send pthread_exit in that state.
        RemoteCall *partial = [RemoteCall new];
        partial->_nativeLeaseRegistered = true;
        partial->_creatingExtraThread = true;
        partial->_trojanMem = 0x5000;
        partial->_firstExceptionPort = 31;
        partial->_secondExceptionPort = 32;
        Effects beforePartial = effects;
        assert([partial destroyRemoteCall] == -1);
        assert(effects.remoteCalls == beforePartial.remoteCalls &&
               effects.portDestructs == beforePartial.portDestructs);
        assert(effects.errorRecords == beforePartial.errorRecords + 1 &&
               effects.leaseFailures == beforePartial.leaseFailures + 1);
        Effects afterPartial = effects;
        assert([partial destroyRemoteCall] == -1);
        partial = nil;
        assert_no_more_effects(afterPartial);

        // A failed initializer may have installed the first exception port
        // without receiving or replying to the injected exception.
        RemoteCall *pending = [RemoteCall new];
        pending->_nativeLeaseRegistered = true;
        pending->_firstPortSetupAttempted = true;
        pending->_firstExceptionPort = 41;
        pending->_secondExceptionPort = 42;
        Effects beforePending = effects;
        assert([pending destroyRemoteCall] == -1);
        assert(effects.portDestructs == beforePending.portDestructs &&
               effects.leaseFailures == beforePending.leaseFailures + 1);
        Effects afterPending = effects;
        assert([pending destroyRemoteCall] == -1);
        pending = nil;
        assert_no_more_effects(afterPending);

        // A guard mutation was attempted before local exception ports and
        // dummy were published. Their local cleanup cannot certify rollback.
        RemoteCall *guardAttempt = [RemoteCall new];
        guardAttempt->_nativeLeaseRegistered = true;
        guardAttempt->_excGuardPreparationAttempted = true;
        Effects beforeGuardAttempt = effects;
        assert([guardAttempt destroyRemoteCall] == -1);
        assert(effects.portDestructs == beforeGuardAttempt.portDestructs &&
               effects.remoteCalls == beforeGuardAttempt.remoteCalls &&
               effects.errorRecords == beforeGuardAttempt.errorRecords + 1 &&
               effects.leaseFailures == beforeGuardAttempt.leaseFailures + 1);
        Effects afterGuardAttempt = effects;
        assert([guardAttempt destroyRemoteCall] == -1);
        guardAttempt = nil;
        assert_no_more_effects(afterGuardAttempt);

        // A nested remote operation must not release mappings it may still
        // use, even if teardown otherwise reaches a clean return.
        RemoteCall *nested = [RemoteCall new];
        nested->_nativeLeaseRegistered = true;
        nested->_remoteCallDepth = 1;
        Effects beforeNested = effects;
        assert([nested destroyRemoteCall] == 0);
        assert(effects.localMappingSweeps == beforeNested.localMappingSweeps);
        Effects afterNested = effects;
        assert([nested destroyRemoteCall] == 0);
        nested = nil;
        assert_no_more_effects(afterNested);
    }
    puts("PASS: production RemoteCall teardown is idempotent after success and failure");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-remote-destroy-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
