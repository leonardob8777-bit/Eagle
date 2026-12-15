#!/usr/bin/env python3
"""Run the current native methods with injected failures.

The option-bit fixture verifies threadsetstate cleanup. The production gate
stays red while signState can answer exceptions with raw PC/LR. This is not a
compatibility or recovery approval gate.
"""
from pathlib import Path
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REMOTE = ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m"
THREAD = ROOT / "EagleSources/kexploit/TaskRop/thread.m"


def extract(text: str, signature: str) -> str:
    assert text.count(signature) == 1, signature
    start = text.index(signature)
    cursor = text.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(text), signature
        depth += (text[cursor] == "{") - (text[cursor] == "}")
        cursor += 1
    return text[start:cursor]


def compile_and_run(source: str, suffix: str, flags: list[str]) -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-pac-characterize-") as directory:
        path = Path(directory) / ("fixture" + suffix)
        binary = Path(directory) / "fixture"
        path.write_text(source)
        subprocess.run([
            "xcrun", "clang", "-Wall", "-Wextra", "-Werror", *flags,
            str(path), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)


def main() -> None:
    remote_source = REMOTE.read_text()
    thread_source = THREAD.read_text()
    sign = extract(remote_source, "- (void)signState:(uint64_t)signingThread")
    set_state = extract(thread_source, "bool threadsetstate(mach_port_t machthread")
    call_offsets = [match.start() for match in re.finditer(r"\[self signState:", remote_source)]
    callers = len(call_offsets)
    assert callers == 8, f"Expected eight signState callers; found {callers}"
    handoffs = []
    pending_guard = None
    for offset in call_offsets:
        call_end = remote_source.index("];", offset) + 1
        call = remote_source[offset:call_end]
        reply_match = re.search(r"\bstatereply\([^;]*?\)",
                                remote_source[call_end:call_end + 1500], re.S)
        assert reply_match, f"No reply near signState at {offset}"
        if not handoffs:
            pending_guard = extract(remote_source,
                                    "if (_liveContainerRuntime && is_pac_supported()")
            assert "_liveContainerRuntime && is_pac_supported()" in pending_guard
            assert "return 0;" in pending_guard
        handoffs.append((call, reply_match.group()))
    expected_replies = [
        "statereply(exc,&exc->threadState)",
        "statereply(&exc,&exc.threadState)",
        "statereply(&exc2,&exc2.threadState)",
        "statereply(&exc2,&restoreState)",
        "statereply(&exc,&_mainThreadOriginalState)",
        "statereply(&exc,state)",
        "statereply(&exc,&parkState)",
        "statereply(&exc,&parkState)",
    ]
    for i, (_, reply) in enumerate(handoffs):
        assert re.sub(r"\s+", "", reply) == expected_replies[i], (i, reply)
    preludes = [
        "excmsg storage = {0}; storage.threadState = initial(); "
        "excmsg *exc = &storage; uint64_t pcAddr = 0x1234, lrMarker = 0x5678;",
        "excmsg exc = {0}; exc.threadState = initial(); "
        "uint64_t pcAddr = 0x1234, lrMarker = 0x5678;",
        "excmsg exc2 = {0}; exc2.threadState = initial(); "
        "uint64_t lrMarker = 0x5678;",
        "excmsg exc2 = {0}; exc2.threadState = initial(); "
        "arm_thread_state64_internal restoreState = initial();",
        "excmsg exc = {0}; exc.threadState = initial(); "
        "_mainThreadOriginalState = initial();",
        "excmsg exc = {0}; exc.threadState = initial(); "
        "arm_thread_state64_internal saved = initial(); "
        "arm_thread_state64_internal *state = &saved;",
        "excmsg exc = {0}; exc.threadState = initial(); "
        "arm_thread_state64_internal parkState = initial(); "
        "uint64_t firstThreadParkTrap = 0x1234;",
        "excmsg exc = {0}; exc.threadState = initial(); "
        "arm_thread_state64_internal parkState = initial(); "
        "uint64_t firstThreadParkTrap = 0x1234;",
    ]
    declarations = "\n".join(
        f"- ({'NSUInteger' if i == 0 else 'void'})runHandoff{i};"
        for i in range(callers)
    )
    methods = []
    for i, (call, reply) in enumerate(handoffs):
        route = pending_guard if i == 0 else ""
        end = "return 1;" if i == 0 else ""
        live_runtime = "_liveContainerRuntime = true;" if i == 0 else ""
        methods.append(
            f"- ({'NSUInteger' if i == 0 else 'void'})runHandoff{i} {{ "
            f"_trojanThreadAddr = 0x4444; _firstThreadReturnTrap = 0x5678; {live_runtime} "
            f"{preludes[i]} {call}; {route} {reply}; {end} }}"
        )
    methods = "\n".join(methods)
    dispatch = "\n".join(
        f"case {i}: [remote runHandoff{i}]; break;" for i in range(callers)
    )

    objective_c = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

#define __DARWIN_ARM_THREAD_STATE64_USER_DIVERSIFIER_MASK 0xff000000u
#define __DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_PC 0x4u
#define __DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_LR 0x8u
#define __DARWIN_ARM_THREAD_STATE64_FLAGS_IB_SIGNED_LR 0x2u
#define RC_CALL_TRACE(...) do {} while (0)
#define RC_CALL_TRACE_FLUSH() do {} while (0)
#define RC_IOS16_DEBUG_LOG(...) do {} while (0)

typedef struct { uint64_t __pc, __lr; uint32_t __flags; } arm_thread_state64_internal;
typedef struct { arm_thread_state64_internal threadState; } excmsg;
static int fault, signCalls, replyCount;
static arm_thread_state64_internal lastReply;
static uint64_t firstRequested, secondRequested;
static bool pacSupported = true;
static arm_thread_state64_internal initial(void) {
    return (arm_thread_state64_internal){.__pc = 0x1234, .__lr = 0x5678,
                                          .__flags = 0x1200000E};
}
static bool statereply(excmsg *exc, arm_thread_state64_internal *state) {
    assert(exc && state);
    replyCount++;
    lastReply = *state;
    return true;
}
static bool is_pac_supported(void) { return pacSupported; }
static bool rc_is_ios16(void) { return false; }
static void rc_ios16_log_return_path_thread(uint64_t thread, const char *label) {
    (void)thread; (void)label;
}
static uint64_t nativestrip(uint64_t address) { return address & 0x7fffffffffULL; }
static uint64_t ptrauthstrdisc(const char *name) { return name[0] == 'p' ? 1 : 2; }
static uint64_t ptrauthblend(uint64_t diver, uint64_t discriminator) {
    return diver ^ discriminator;
}
static uint64_t remotepac(uint64_t thread, uint64_t address, uint64_t modifier) {
    (void)thread; (void)modifier;
    signCalls++;
    if (signCalls == 1) firstRequested = address;
    if (signCalls == 2) secondRequested = address;
    if (fault == 1 && signCalls == 1) return 0;
    if (fault == 2 && signCalls == 2) return UINT64_MAX;
    return nativestrip(address) | 0xA000000000000000ULL;
}

@interface RemoteCall : NSObject {
    uint64_t _trojanThreadAddr;
    uint64_t _firstThreadReturnTrap;
    bool _liveContainerRuntime;
    arm_thread_state64_internal _mainThreadOriginalState;
}
@property(nonatomic, strong) NSString *lastError;
- (void)signState:(uint64_t)thread withState:(arm_thread_state64_internal *)state
             pc:(uint64_t)pc lr:(uint64_t)lr;
/* HANDOFF_DECLARATIONS */
@end
@implementation RemoteCall
/* ACTUAL_SIGN_METHOD */
/* ACTUAL_HANDOFF_METHODS */
@end

int main(void) {
    @autoreleasepool {
        RemoteCall *remote = [RemoteCall new];
        const uint64_t pc = 0x1234, lr = 0x5678;
        arm_thread_state64_internal state;

        fault = 0; signCalls = 0;
        state = (arm_thread_state64_internal){.__pc = 0xAA, .__lr = 0xBB,
                                              .__flags = 0x1200000E};
        [remote signState:0x4444 withState:&state pc:pc lr:lr];
        assert(signCalls == 2);
        assert(state.__pc == (pc | 0xA000000000000000ULL));
        assert(state.__lr == (lr | 0xA000000000000000ULL));
        assert(state.__flags == 0x12000000);

        fault = 1; signCalls = 0;
        state = (arm_thread_state64_internal){.__pc = 0xAA, .__lr = 0xBB,
                                              .__flags = 0x1200000E};
        [remote signState:0x4444 withState:&state pc:pc lr:lr];
        assert(signCalls == 2);
        assert(state.__pc == nativestrip(pc)); // Unsafe raw-pointer fallback.
        assert(state.__lr == (lr | 0xA000000000000000ULL));
        assert(state.__flags == 0x12000000);

        fault = 2; signCalls = 0;
        state = (arm_thread_state64_internal){.__pc = 0xAA, .__lr = 0xBB,
                                              .__flags = 0x1200000E};
        [remote signState:0x4444 withState:&state pc:pc lr:lr];
        assert(signCalls == 2);
        assert(state.__pc == (pc | 0xA000000000000000ULL));
        assert(state.__lr == nativestrip(lr)); // Unsafe raw-pointer fallback.
        assert(state.__flags == 0x12000000);

        // Each wrapper executes the exact signState and statereply expressions
        // from one production callsite. Surrounding recovery control flow is
        // audited separately; this is the currently reachable reply path.
        for (int i = 0; i < 8; i++) {
            for (int injected = 1; injected <= 2; injected++) {
                fault = injected; signCalls = replyCount = 0;
                switch (i) { /* HANDOFF_DISPATCH */ }
                assert(signCalls == 2);
                if (i == 0) {
                    assert(replyCount == 0); // LiveContainer guard leaves reply pending.
                    continue;
                }
                assert(replyCount == 1);
                if (injected == 1) assert(lastReply.__pc == nativestrip(firstRequested));
                if (injected == 2) assert(lastReply.__lr == nativestrip(secondRequested));
                assert(lastReply.__flags == 0x12000000);
            }
        }
    }
    puts("CHARACTERIZED: 2 injected LiveContainer failures leave the exception pending; 14 other injected handoffs forward raw PC/LR");
    return 0;
}
'''.replace("/* ACTUAL_SIGN_METHOD */", sign)
    objective_c = (objective_c.replace("/* HANDOFF_DECLARATIONS */", declarations)
                  .replace("/* ACTUAL_HANDOFF_METHODS */", methods)
                  .replace("/* HANDOFF_DISPATCH */", dispatch))
    compile_and_run(objective_c, ".m", ["-framework", "Foundation"])

    c_fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define TH_IN_MACH_EXCEPTION 0x8000u
#define ARM_THREAD_STATE64 6
#define ARM_THREAD_STATE64_COUNT 68
#define KERN_SUCCESS 0
typedef int mach_port_t;
typedef int kern_return_t;
typedef uint32_t *thread_state_t;
typedef struct { uint64_t words[34]; } arm_thread_state64_internal;
static uint16_t options;
static unsigned writes, stateCalls, dropWrite;
static kern_return_t stateResult;
static bool mutateDuringCall;
static uint16_t thread_get_options(uint64_t address) {
    assert(address == 0x1000); return options;
}
static void thread_set_options(uint64_t address, uint16_t value) {
    assert(address == 0x1000); writes++;
    if (writes != dropWrite) options = value;
}
static kern_return_t thread_set_state(mach_port_t thread, int flavor,
                                      thread_state_t state, int count) {
    assert(thread == 7 && flavor == ARM_THREAD_STATE64 && state &&
           count == ARM_THREAD_STATE64_COUNT);
    stateCalls++;
    if (mutateDuringCall) options |= 0x4000;
    return stateResult;
}
static const char *mach_error_string(kern_return_t result) {
    (void)result; return "injected";
}
/* ACTUAL_THREADSETSTATE */
int main(void) {
    arm_thread_state64_internal state = {0};
    options = 0x0123; writes = stateCalls = dropWrite = 0;
    mutateDuringCall = false; stateResult = 1;
    assert(!threadsetstate(7, 0x1000, &state));
    assert(options == 0x0123 && writes == 2 && stateCalls == 1);

    options = 0x8123; writes = stateCalls = 0; stateResult = KERN_SUCCESS;
    assert(threadsetstate(7, 0x1000, &state));
    assert(options == 0x8123 && writes == 0 && stateCalls == 1);

    options = 0x0123; writes = stateCalls = 0;
    assert(threadsetstate(7, 0x1000, &state));
    assert(options == 0x0123 && writes == 2 && stateCalls == 1);

    options = 0x0123; writes = stateCalls = 0; dropWrite = 1;
    assert(!threadsetstate(7, 0x1000, &state));
    assert(options == 0x0123 && writes == 1 && stateCalls == 0);

    options = 0x0123; writes = stateCalls = 0; dropWrite = 2;
    assert(!threadsetstate(7, 0x1000, &state));
    assert(options == 0x8123 && writes == 2 && stateCalls == 1);

    options = 0x0123; writes = stateCalls = dropWrite = 0;
    mutateDuringCall = true;
    assert(!threadsetstate(7, 0x1000, &state));
    assert(options == 0xC123 && writes == 1 && stateCalls == 1);

    puts("PASS: threadsetstate preserves the prior option on success and failure, verifies writes and detects concurrent mutation");
    return 0;
}
'''.replace("/* ACTUAL_THREADSETSTATE */", set_state)
    compile_and_run(c_fixture, ".c", ["-std=c11"])
    print(f"SOURCE AUDIT: {callers} signState callers currently cannot observe a void return")


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--production-gate"]):
        raise SystemExit("usage: characterize_pac_threadsetstate_failures.py [--production-gate]")
    main()
    if sys.argv[1:]:
        print("BLOCKED: signState still has raw PC/LR reply paths; "
              "caller recovery and target-specific thread lifetime remain unverified")
        raise SystemExit(2)
