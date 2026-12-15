#!/usr/bin/env python3
"""Verify PAC helper quarantine with injected Mach teardown failures.

This compiles the actual cleanup, locked helper and public signing bodies.
It does not prove that a successful Mach termination has quiesced on device.
"""

from pathlib import Path
import subprocess
import sys
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / app_source_path("kexploit/TaskRop/pac.m")).read_text()
quarantine = source[source.index("static pthread_mutex_t g_rc_pacHelperLock"):source.index("uint64_t nativestrip(")]
cleanup = declaration(source, "static bool paccleanup(mach_port_t pacthread, mach_port_t excport, void *stack) {")
locked = declaration(source, "static uint64_t remotepac_locked(uint64_t remotethread, uint64_t address, uint64_t modifier) {")
remote = declaration(source, "uint64_t remotepac(uint64_t remotethread, uint64_t address, uint64_t modifier) {")

fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>

typedef uint32_t mach_port_t;
typedef int kern_return_t;
typedef struct {
    uint64_t __sp, __pc, __lr;
    uint64_t __x[29];
} arm_thread_state64_internal;
typedef struct { arm_thread_state64_internal threadState; } excmsg;

#define MACH_PORT_NULL 0U
#define KERN_SUCCESS 0
#define EXC_MASK_BAD_ACCESS 1
#define EXCEPTION_STATE 2
#define MACH_EXCEPTION_CODES 4
#define ARM_THREAD_STATE64 6
#define EAGLE_PAC_TRACE(...) do {} while (0)
#define ptrauth_string_discriminator(value) 0ULL

static mach_port_t mach_task_self_ = 1;
static uint64_t g_rc_paciagadget;
static int terminateResult, destructResult, createCalls, terminateCalls, destructCalls, freeCalls;
static int resumeCalls, waitCalls;
static bool stateSucceeds, waitSucceeds;

static bool is_pac_supported(void) { return true; }
static uint64_t findpacia(void) { return 0x1234; }
static uint64_t nativestrip(uint64_t value) { return value; }
static uint64_t thread_get_rop_pid(uint64_t thread) { return thread + 1; }
static uint64_t thread_get_jop_pid(uint64_t thread) { return thread + 2; }
static mach_port_t task_self(void) { return 1; }
static char *mach_error_string(kern_return_t kr) { (void)kr; return "injected"; }
static uint64_t pacia(uint64_t address, uint64_t modifier) {
    (void)modifier;
    return address;
}
static kern_return_t thread_create(mach_port_t task, mach_port_t *out) {
    assert(task == 1 && out);
    createCalls++;
    *out = 9;
    return KERN_SUCCESS;
}
static kern_return_t thread_terminate(mach_port_t thread) {
    assert(thread == 9);
    terminateCalls++;
    return terminateResult;
}
static kern_return_t mach_port_destruct(mach_port_t task, mach_port_t port,
                                        unsigned int sendRightDelta,
                                        unsigned int guard) {
    assert(task == 1 && port == 8 && sendRightDelta == (unsigned int)-1 && guard == 0);
    destructCalls++;
    return destructResult;
}
static void tracked_free(void *value) { freeCalls++; free(value); }
static mach_port_t createexcport(void) { return 8; }
static kern_return_t thread_set_exception_ports(mach_port_t thread, int mask,
        mach_port_t port, int behavior, int flavor) {
    assert(thread == 9 && mask == EXC_MASK_BAD_ACCESS && port == 8);
    assert(behavior == (EXCEPTION_STATE | MACH_EXCEPTION_CODES));
    assert(flavor == ARM_THREAD_STATE64);
    return KERN_SUCCESS;
}
static uint64_t task_get_ipc_port_kobject(mach_port_t task, mach_port_t port) {
    assert(task == 1 && port == 9);
    return 0x1000;
}
static bool threadsetstate(mach_port_t thread, uint64_t address,
                           arm_thread_state64_internal *state) {
    assert(thread == 9 && address == 0x1000 && state->__sp != 0);
    return stateSucceeds;
}
static void threadsetpac(uint64_t address, uint64_t a, uint64_t b) {
    assert(address == 0x1000 && a == 0x101 && b == 0x102);
}
static kern_return_t thread_resume(mach_port_t thread) {
    assert(thread == 9);
    resumeCalls++;
    return KERN_SUCCESS;
}
static bool waitexc(mach_port_t port, excmsg *out, int timeout, bool other) {
    assert(port == 8 && out && timeout == 100 && !other);
    waitCalls++;
    if (waitSucceeds) out->threadState.__x[16] = 0xDEADBEEF;
    return waitSucceeds;
}

#define free tracked_free
/* ACTUAL_FUNCTIONS */
#undef free

static void reset(void) {
    g_rc_paciagadget = 0;
    memset(&g_rc_pacHelperQuarantine, 0, sizeof(g_rc_pacHelperQuarantine));
    terminateResult = destructResult = KERN_SUCCESS;
    createCalls = terminateCalls = destructCalls = freeCalls = resumeCalls = waitCalls = 0;
    stateSucceeds = waitSucceeds = true;
}

static void *sign_in_thread(void *unused) {
    (void)unused;
    assert(remotepac(0x100, 0x200, 3) == 0);
    return NULL;
}

int main(void) {
    reset();
    terminateResult = 5;
    void *stack = malloc(0x4000);
    assert(stack);
    assert(!paccleanup(9, 8, stack));
    assert(terminateCalls == 1 && destructCalls == 0 && freeCalls == 0);
    assert(g_rc_pacHelperQuarantine.active);
    assert(g_rc_pacHelperQuarantine.thread == 9 && g_rc_pacHelperQuarantine.exceptionPort == 8);
    assert(g_rc_pacHelperQuarantine.stack == stack);
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(resumeCalls == 0 && waitCalls == 0);
    free(stack); // The fixture has no live Mach thread.

    reset();
    terminateResult = 5;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(resumeCalls == 1 && waitCalls == 1);
    assert(terminateCalls == 1 && destructCalls == 0 && freeCalls == 0);
    assert(g_rc_pacHelperQuarantine.active && g_rc_pacHelperQuarantine.stack);
    for (int retry = 0; retry < 1024; retry++)
        assert(remotepac(0x100, 0x200, 3) == 0);
    assert(createCalls == 1 && terminateCalls == 1 && resumeCalls == 1);
    free(g_rc_pacHelperQuarantine.stack);

    reset();
    terminateResult = 5;
    pthread_t first, second;
    assert(pthread_create(&first, NULL, sign_in_thread, NULL) == 0);
    assert(pthread_create(&second, NULL, sign_in_thread, NULL) == 0);
    assert(pthread_join(first, NULL) == 0);
    assert(pthread_join(second, NULL) == 0);
    assert(createCalls == 1 && terminateCalls == 1 && destructCalls == 0 && freeCalls == 0);
    free(g_rc_pacHelperQuarantine.stack);

    reset();
    stateSucceeds = false;
    terminateResult = 5;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(resumeCalls == 0 && waitCalls == 0);
    assert(terminateCalls == 1 && destructCalls == 0 && freeCalls == 0);
    assert(g_rc_pacHelperQuarantine.active && g_rc_pacHelperQuarantine.stack);
    free(g_rc_pacHelperQuarantine.stack);

    reset();
    terminateResult = 5;
    waitSucceeds = false;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(resumeCalls == 1 && waitCalls == 1);
    assert(terminateCalls == 1 && destructCalls == 0 && freeCalls == 0);
    free(g_rc_pacHelperQuarantine.stack);

    reset();
    destructResult = 5;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);
    assert(g_rc_pacHelperQuarantine.active && !g_rc_pacHelperQuarantine.stack);

    reset();
    assert(remotepac(0x100, 0x200, 3) == 0xDEADBEEF);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);

    puts("PASS: PAC helper teardown failures retain live resources, stop later signing, and cannot return a signature");
    return 0;
}
'''.replace("/* ACTUAL_FUNCTIONS */", quarantine + "\n\n" + cleanup + "\n\n" + locked + "\n\n" + remote)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-pac-lifetime-") as directory:
        path = Path(directory) / "fixture.c"
        binary = Path(directory) / "fixture"
        path.write_text(fixture)
        subprocess.run(
            ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
             str(path), "-o", str(binary)],
            check=True, timeout=60,
        )
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--production-gate"]):
        raise SystemExit("usage: characterize_pac_helper_lifetime.py [--production-gate]")
    main()
    if sys.argv[1:]:
        print("PASS: PAC helper lifetime failure gate; physical teardown observation remains separate")
