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


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
methods = "\n".join(
    method(source, signature)
    for signature in (
        "- (int)destroyRemoteCall",
        "- (void)dealloc",
        "- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions",
        "- (void)restoreIOS16ExceptionActions",
        "- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo",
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

typedef struct { uint64_t unused; } arm_thread_state64_internal;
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
} Effects;

static Effects effects;
static BOOL isIOS16 = YES;
static uint64_t writeAddresses[16];
static uint64_t writeValues[16];

static bool rc_is_ios16(void) { return isIOS16; }
static uint64_t thread_get_t_tro(uint64_t thread) { return thread; }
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
    effects.threadCancels++;
    return 0;
}
static BOOL rc_ios16_write64_in_zone_block(uint64_t address, uint64_t value) {
    assert(effects.zoneWrites < 16);
    writeAddresses[effects.zoneWrites] = address;
    writeValues[effects.zoneWrites] = value;
    effects.zoneWrites++;
    return YES;
}
static void eagle_rc_lease_finish_session(void *identity, bool clean) {
    assert(identity);
    effects.leaseFinishes++;
    if (!clean) effects.leaseFailures++;
}

#define RemoteArbCallWithTimeout(timeout, instance, function, ...) fixture_remote_call(#function)
#define mach_port_destruct(task, port, srdelta, guard) fixture_port_destruct(port)
#define pthread_cancel(thread) fixture_thread_cancel(thread)

@interface RemoteCall : NSObject {
@public
    bool _destroyed;
    bool _destroying;
    int _destroyResult;
    bool _nativeLeaseRegistered;
    bool _firstPortSetupAttempted;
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
    NSUInteger _remoteCallDepth;
    mach_port_t _firstExceptionPort;
    mach_port_t _secondExceptionPort;
    pthread_t _dummyThread;
    arm_thread_state64_internal _originalState;
    NSMutableDictionary *_selectorCache;
    NSMutableDictionary *_classCache;
    struct { uint64_t threadRo; uint64_t actions; } _ios16ExceptionActionsRestore[16];
    int _ios16ExceptionActionsRestoreCount;
}
@property(nonatomic, strong) NSMutableArray *threadList;
- (int)destroyRemoteCall;
- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions;
- (void)restoreIOS16ExceptionActions;
- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
- (BOOL)removeTrackedMainThreadExceptionHandlerBestEffort;
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state;
- (void)recordRemoteCallError:(NSString *)message timeout:(BOOL)timeout sessionUnhealthy:(BOOL)unhealthy;
@end

@implementation RemoteCall
- (BOOL)removeTrackedMainThreadExceptionHandlerBestEffort {
    effects.handlerRemovals++;
    return NO;
}
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state {
    (void)state;
    effects.threadRestores++;
    return NO;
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

int main(void) {
    @autoreleasepool {
        RemoteCall *first = [RemoteCall new];
        first->_success = true;
        first->_nativeLeaseRegistered = true;
        first->_trojanMem = 0x4000;
        first->_creatingExtraThread = true;
        first->_trojanThreadAddr = 0x9000;
        first->_firstExceptionPort = 11;
        first->_secondExceptionPort = 12;
        [first rememberIOS16ExceptionActionsForThreadRo:0x1000 originalActions:0xAA];
        assert([first destroyRemoteCall] == 0);
        assert(effects.remoteCalls == 2 && effects.portDestructs == 2);
        assert(effects.leaseFinishes == 1 && effects.leaseFailures == 0);
        assert(effects.zoneWrites == 1 && writeAddresses[0] == 0x1058 && writeValues[0] == 0xAA);

        RemoteCall *second = [RemoteCall new];
        [second rememberIOS16ExceptionActionsForThreadRo:0x2000 originalActions:0xBB];
        Effects afterSuccess = effects;
        assert([first destroyRemoteCall] == 0);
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
        assert([second destroyRemoteCall] == -1);
        assert(effects.handlerRemovals == 1 && effects.threadRestores == 1);
        assert(effects.leaseFinishes == 2 && effects.leaseFailures == 1);
        assert(effects.portDestructs == 2 && effects.zoneWrites == 2);
        assert(writeAddresses[1] == 0x2058 && writeValues[1] == 0xBB);
        Effects afterFailure = effects;
        assert([second destroyRemoteCall] == -1);
        assert_no_more_effects(afterFailure);
        __weak RemoteCall *releasedSecond = second;
        second = nil;
        assert(releasedSecond == nil);
        assert_no_more_effects(afterFailure);

        isIOS16 = NO;
        RemoteCall *third = [RemoteCall new];
        third->_nativeLeaseRegistered = true;
        third->_dummyThread = pthread_self();
        assert([third destroyRemoteCall] == 0);
        assert(effects.threadCancels == 1);
        assert(effects.leaseFinishes == 3 && effects.leaseFailures == 1);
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
