#!/usr/bin/env python3
"""Characterize PAC helper cleanup with injected Mach failures.

PASS means the unsafe current behavior was reproduced, not that the helper is
ready for production. The optional strict gate remains red while it occurs.
The fixture compiles the actual paccleanup/remotepac bodies from pac.m.
"""

from pathlib import Path
import subprocess
import sys
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / app_source_path("kexploit/TaskRop/pac.m")).read_text()
cleanup = declaration(source, "void paccleanup(mach_port_t pacthread, mach_port_t excport, void *stack) {")
remote = declaration(source, "uint64_t remotepac(uint64_t remotethread, uint64_t address, uint64_t modifier) {")

fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
static int terminateResult, terminateCalls, destructCalls, freeCalls;
static int resumeCalls, waitCalls;
static bool waitSucceeds;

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
    return KERN_SUCCESS;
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
    return true;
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
    terminateResult = 5;
    terminateCalls = destructCalls = freeCalls = resumeCalls = waitCalls = 0;
    waitSucceeds = true;
}

int main(void) {
    reset();
    void *stack = malloc(0x4000);
    assert(stack);
    paccleanup(9, 8, stack);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);

    reset();
    assert(remotepac(0x100, 0x200, 3) == 0xDEADBEEF);
    assert(resumeCalls == 1 && waitCalls == 1);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);

    reset();
    waitSucceeds = false;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(resumeCalls == 1 && waitCalls == 1);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);

    puts("CHARACTERIZED: failed helper termination still destroys exception port and frees stack; a signed result can be returned");
    return 0;
}
'''.replace("/* ACTUAL_FUNCTIONS */", cleanup + "\n\n" + remote)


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
        print("BLOCKED: PAC helper resource lifetime is not proven after termination failure")
        raise SystemExit(2)
