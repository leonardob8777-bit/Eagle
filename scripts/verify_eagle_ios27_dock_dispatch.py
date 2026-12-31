#!/usr/bin/env python3
"""Exercise the production Dock dispatcher with a local Foundation mock.

Only eagle_main_invoke and its thread-local scope are compiled. No access
engine, kernel code, SpringBoard process, or physical device is used.
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()


def function(marker: str) -> str:
    start = SOURCE.index(marker)
    opening = SOURCE.index("{", start)
    depth = 1
    cursor = opening + 1
    while depth:
        assert cursor < len(SOURCE), f"unterminated native function: {marker}"
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


invoke = function("static bool eagle_main_invoke(")
enter = function("static EagleIOS27DockDispatchScope eagle_ios27_dock_dispatch_enter(")
leave = function("static void eagle_ios27_dock_dispatch_leave(")
scope_start = SOURCE.index("static __thread bool gEagleIOS27DockRendererActive")
scope_end = SOURCE.index("} EagleIOS27DockDispatchScope;", scope_start)
scope_end += len("} EagleIOS27DockDispatchScope;")
scope = SOURCE[scope_start:scope_end]

# Check that the tested dispatcher really owns all three live invocation paths.
for marker in (
    "static uint64_t eagle_main_msg(",
    "static bool eagle_main_set_struct(",
    "static bool eagle_main_get_struct(",
):
    helper = function(marker)
    assert helper.count("eagle_main_invoke(proc, invocation)") == 1, marker
    assert "performSelectorOnMainThread:" not in helper, marker

overlay = function("static bool eagle_aura_install_overlay(")
assert 'uint64_t view = eagle_main_msg(proc, viewClass, "new"' in overlay
assert "RemoteArbCall(proc, objc_alloc" not in overlay
assert 'eagle_safe_remote_msg(proc, view, "init"' not in overlay
assert "bool mainThreadDock = ios16Dock || ios27Dock;" in overlay
frame_branch = overlay.split("if (mainThreadDock && view) {", 1)[1].split("} else", 1)[0]
assert 'eagle_main_set_rect(proc, view, "setFrame:", frame)' in frame_branch
entry = function("int eagle_set_aura_studio(")
assert "eagle_ios27_dock_dispatch_enter(iosMajor == 27 && dockSelected)" in entry
assert "__attribute__((cleanup(eagle_ios27_dock_dispatch_leave)))" in entry
assert entry.index("eagle_ios27_dock_dispatch_enter(") < entry.index("if (dockSelected) {")

fixture = r'''
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>

@interface RemoteCall : NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end

enum { Invoke = 1, IsMain = 2, PerformOnMain = 3 };
enum { NoFailure, ProbeFault, ProbeTimeout, InvokeFault, InvokeTimeout,
       PerformFault, PerformTimeout };
static const uint64_t InvocationObject = 200;
static const uint64_t ThreadClass = 100;
static bool targetIsMain;
static int failure;
static const char *missingSymbol;
static unsigned probes, directCalls, mainDispatches, completions;
static unsigned threadClassLookups;
static uint64_t lastWaitArgument;

static void require(bool condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(1);
    }
}
static void reset(RemoteCall *proc, bool onMain, int fail) {
    proc.healthy = YES;
    proc.lastCallTimedOut = NO;
    targetIsMain = onMain;
    failure = fail;
    missingSymbol = NULL;
    probes = directCalls = mainDispatches = completions = 0;
    threadClassLookups = 0;
    lastWaitArgument = 0;
}
static uint64_t eagle_cached_sel(RemoteCall *proc, const char *name) {
    (void)proc;
    if (missingSymbol && !strcmp(missingSymbol, name)) return 0;
    if (!strcmp(name, "invoke")) return Invoke;
    if (!strcmp(name, "isMainThread")) return IsMain;
    if (!strcmp(name, "performSelectorOnMainThread:withObject:waitUntilDone:"))
        return PerformOnMain;
    require(false, "unexpected selector lookup");
    return 0;
}
static uint64_t eagle_cached_class(RemoteCall *proc, const char *name) {
    (void)proc;
    require(!strcmp(name, "NSThread"), "probe must run against target NSThread");
    threadClassLookups++;
    return missingSymbol && !strcmp(missingSymbol, name) ? 0 : ThreadClass;
}
static uint64_t remote_msg(RemoteCall *proc, uint64_t object, uint64_t selector,
                           uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (selector == IsMain) {
        require(object == ThreadClass && !(a || b || c || d), "main probe receiver/arguments");
        probes++;
        if (failure == ProbeFault) proc.healthy = NO;
        if (failure == ProbeTimeout) proc.lastCallTimedOut = YES;
        return targetIsMain;
    }
    require(object == InvocationObject, "dispatch must target the original invocation");
    if (selector == Invoke) {
        require(targetIsMain, "direct invoke must already be on target main");
        require(!(a || b || c || d), "direct invoke has no arguments");
        directCalls++;
        if (failure == InvokeFault) proc.healthy = NO;
        if (failure == InvokeTimeout) proc.lastCallTimedOut = YES;
    } else {
        require(selector == PerformOnMain, "unexpected remote dispatch");
        require(a == Invoke && b == 0 && d == 0, "perform must schedule invoke with nil object");
        lastWaitArgument = c;
        mainDispatches++;
        if (failure == PerformFault) proc.healthy = NO;
        if (failure == PerformTimeout) proc.lastCallTimedOut = YES;
    }
    if (proc.healthy && !proc.lastCallTimedOut) completions++;
    return 0; // Both invocation selectors return void.
}

/* EXTRACTED_PRODUCTION */

static bool runScoped(RemoteCall *proc, bool active) {
    EagleIOS27DockDispatchScope scope
        __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
        eagle_ios27_dock_dispatch_enter(active);
    (void)scope;
    return eagle_main_invoke(proc, InvocationObject);
}

static void *checkThreadIsolation(void *unused) {
    (void)unused;
    require(!gEagleIOS27DockRendererActive, "new thread must start outside Dock scope");
    {
        EagleIOS27DockDispatchScope scope
            __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
            eagle_ios27_dock_dispatch_enter(true);
        (void)scope;
        require(gEagleIOS27DockRendererActive, "worker may enter its own scope");
    }
    require(!gEagleIOS27DockRendererActive, "worker scope must restore independently");
    return NULL;
}

int main(void) {
    @autoreleasepool {
        RemoteCall *proc = [RemoteCall new];
        reset(proc, true, NoFailure);
        require(runScoped(proc, true), "Dock27 already on main must succeed");
        require(probes == 1 && directCalls == 1 && !mainDispatches && completions == 1,
                "Dock27 main must invoke exactly once synchronously without performSelector");
        require(!gEagleIOS27DockRendererActive, "early function return must restore scope");

        reset(proc, false, NoFailure);
        require(runScoped(proc, true), "Dock27 worker must succeed");
        require(probes == 1 && !directCalls && mainDispatches == 1 &&
                lastWaitArgument == 1 && completions == 1,
                "Dock27 worker must wait synchronously for one main-thread invoke");

        // Both target contexts retain the legacy/Island dispatch with no probe.
        for (int main = 0; main <= 1; main++) {
            reset(proc, main, NoFailure);
            require(runScoped(proc, false), "legacy/Island dispatcher must succeed");
            require(!probes && !threadClassLookups && !directCalls &&
                    mainDispatches == 1 && lastWaitArgument == 1 && completions == 1,
                    "legacy/Island must retain synchronous perform and never probe NSThread");
        }

        for (int main = 0; main <= 1; main++) {
            for (int fail = ProbeFault; fail <= ProbeTimeout; fail++) {
                reset(proc, main, fail);
                require(!runScoped(proc, true), "failed/timed-out probe must fail");
                require(probes == 1 && !directCalls && !mainDispatches && !completions,
                        "probe failure must prevent all invocation dispatch");
            }
        }
        for (int fail = InvokeFault; fail <= InvokeTimeout; fail++) {
            reset(proc, true, fail);
            require(!runScoped(proc, true), "failed/timed-out direct invoke must not succeed");
            require(probes == 1 && directCalls == 1 && !mainDispatches && !completions,
                    "direct failure must not fall through to a second invocation");
        }
        for (int active = 0; active <= 1; active++) {
            for (int fail = PerformFault; fail <= PerformTimeout; fail++) {
                reset(proc, false, fail);
                require(!runScoped(proc, active), "failed/timed-out main dispatch must not succeed");
                require(mainDispatches == 1 && !directCalls && !completions,
                        "failed main dispatch must stop after one attempt");
            }
        }

        const char *missing[] = {"invoke", "NSThread", "isMainThread",
            "performSelectorOnMainThread:withObject:waitUntilDone:"};
        for (unsigned i = 0; i < sizeof(missing) / sizeof(missing[0]); i++) {
            reset(proc, false, NoFailure);
            missingSymbol = missing[i];
            require(!runScoped(proc, true), "missing runtime symbol must fail closed");
            require(!directCalls && !mainDispatches && !completions,
                    "missing symbol must never dispatch invocation");
        }
        reset(proc, true, NoFailure);
        require(!eagle_main_invoke(nil, InvocationObject), "nil session must fail");
        require(!eagle_main_invoke(proc, 0), "nil invocation must fail");
        proc.healthy = NO;
        require(!runScoped(proc, true), "unhealthy session must fail before probe");
        proc.healthy = YES;
        proc.lastCallTimedOut = YES;
        require(!runScoped(proc, true), "timed-out session must fail before probe");
        require(!probes && !directCalls && !mainDispatches, "invalid input must cause no dispatch");

        require(!gEagleIOS27DockRendererActive, "scope baseline must be inactive");
        {
            EagleIOS27DockDispatchScope outer
                __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
                eagle_ios27_dock_dispatch_enter(true);
            (void)outer;
            {
                EagleIOS27DockDispatchScope inner
                    __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
                    eagle_ios27_dock_dispatch_enter(false);
                (void)inner;
                require(!gEagleIOS27DockRendererActive, "nested Island scope may suspend Dock mode");
            }
            require(gEagleIOS27DockRendererActive, "nested scope must restore outer Dock mode");
            pthread_t thread;
            require(pthread_create(&thread, NULL, checkThreadIsolation, NULL) == 0, "start isolated thread");
            require(pthread_join(thread, NULL) == 0, "join isolated thread");
            require(gEagleIOS27DockRendererActive, "another thread must not change outer scope");
        }
        require(!gEagleIOS27DockRendererActive, "outer scope must restore baseline");
        bool caught = false;
        @try {
            EagleIOS27DockDispatchScope outer
                __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
                eagle_ios27_dock_dispatch_enter(true);
            (void)outer;
            EagleIOS27DockDispatchScope inner
                __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
                eagle_ios27_dock_dispatch_enter(false);
            (void)inner;
            @throw [NSException exceptionWithName:@"ExpectedFixtureFailure" reason:nil userInfo:nil];
        } @catch (NSException *exception) {
            caught = [exception.name isEqualToString:@"ExpectedFixtureFailure"];
            require(!gEagleIOS27DockRendererActive, "exception must unwind every nested scope");
        }
        require(caught, "fixture must exercise exception cleanup");
    }
    return 0;
}
'''

production = "\n".join((scope, enter, leave, invoke))
assert fixture.count("/* EXTRACTED_PRODUCTION */") == 1
fixture = fixture.replace("/* EXTRACTED_PRODUCTION */", production)
with tempfile.TemporaryDirectory(prefix="eagle-ios27-dock-dispatch-") as temporary:
    source = Path(temporary) / "Dispatch.m"
    source.write_text(fixture)
    for optimization in ("-O0", "-O2"):
        binary = Path(temporary) / ("debug" if optimization == "-O0" else "release")
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-fobjc-exceptions", "-fexceptions",
            "-fmodules", "-Werror", optimization, "-x", "objective-c",
            "-framework", "Foundation", str(source), "-o", str(binary),
        ], check=True, timeout=30)
        subprocess.run([str(binary)], check=True, timeout=10)

print("PASS: production Dock27 synchronous main/worker dispatch, failure stops, legacy isolation, nested/exception/TLS restoration and active renderer wiring (O0/O2)")
