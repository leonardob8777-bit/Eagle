#!/usr/bin/env python3
"""Run the real PAC helper through early faults without a kernel or device."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
pac = (root / app_source_path("kexploit/TaskRop/pac.m")).read_text()
remote = declaration(pac, "uint64_t remotepac(uint64_t remotethread, uint64_t address, uint64_t modifier) {")
locked = declaration(pac, "static uint64_t remotepac_locked(uint64_t remotethread, uint64_t address, uint64_t modifier) {")
cleanup = declaration(pac, "static bool paccleanup(mach_port_t pacthread, mach_port_t excport, void *stack) {")
quarantine = pac[pac.index("static pthread_mutex_t g_rc_pacHelperLock"):pac.index("uint64_t nativestrip(")]
xpc = (root / app_source_path("kexploit/pe/rc.m")).read_text()
wake = declaration(xpc, "void wake_up_daemon(RemoteCall *sb, NSString *daemon, NSString *frameworkContainingXPCSerice) {")
assert "if (!signedInvoke || signedInvoke == UINT64_MAX)" in wake
assert wake.index("if (!signedInvoke || signedInvoke == UINT64_MAX)") < wake.index("sb[block+0x10].value64 = signedInvoke;")
assert wake.index("if (!signedInvoke || signedInvoke == UINT64_MAX)") < wake.index("sb[memRemote].string = daemon;")
assert "sb[block+0x10].value64 = remotepac(" not in wake
caller = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
assert caller.count("if (!signedFakePC || signedFakePC == UINT64_MAX) {") == 1
assert caller.count("if (!remoteCrashSigned || remoteCrashSigned == UINT64_MAX) {") == 2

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
#ifdef ptrauth_string_discriminator
#undef ptrauth_string_discriminator
#endif
#define ptrauth_string_discriminator(value) 0ULL

static mach_port_t mach_task_self_ = 1;
static uint64_t g_rc_paciagadget;
static uint64_t gadgetResult;
static uint64_t returnedSignature;
static bool createThreadFails, createExceptionPortFails, allocationFails;
static int createCalls, allocationCalls, terminateCalls, destructCalls;
static int freeCalls, exceptionPortCalls, stateCalls, resumeCalls, waitCalls;

static bool is_pac_supported(void) { return true; }
static uint64_t findpacia(void) { return gadgetResult; }
static uint64_t nativestrip(uint64_t value) { return value; }
static uint64_t thread_get_rop_pid(uint64_t thread) { return thread + 1; }
static uint64_t thread_get_jop_pid(uint64_t thread) { return thread + 2; }
static mach_port_t task_self(void) { return 1; }
static char *mach_error_string(kern_return_t kr) { (void)kr; return "error"; }
static uint64_t pacia(uint64_t address, uint64_t modifier) {
    (void)modifier;
    return address;
}
static kern_return_t thread_create(mach_port_t task, mach_port_t *out) {
    assert(task == 1 && out && *out == MACH_PORT_NULL);
    assert(allocationCalls == 1 && "Stack must exist before creating a thread");
    assert(exceptionPortCalls == 1 && "Exception port must exist before creating a thread");
    createCalls++;
    if (createThreadFails) return 5;
    *out = 9;
    return KERN_SUCCESS;
}
static kern_return_t thread_terminate(mach_port_t thread) {
    assert(thread == 9);
    terminateCalls++;
    return KERN_SUCCESS;
}
static kern_return_t mach_port_destruct(mach_port_t task, mach_port_t port,
                                        int srdelta, unsigned int guard) {
    assert(task == 1 && port == 8 && srdelta == -1 && guard == 0);
    destructCalls++;
    return KERN_SUCCESS;
}
static void *controlled_malloc(size_t size) {
    assert(size == 0x4000);
    assert(createCalls == 0 && "Allocation must not require a live thread");
    allocationCalls++;
    return allocationFails ? NULL : malloc(size);
}
static void controlled_free(void *value) { freeCalls++; free(value); }
static mach_port_t createexcport(void) {
    assert(allocationCalls == 1 && createCalls == 0);
    exceptionPortCalls++;
    return createExceptionPortFails ? MACH_PORT_NULL : 8;
}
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
    stateCalls++;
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
    assert(port == 8 && timeout == 100 && !other);
    waitCalls++;
    out->threadState.__x[16] = returnedSignature;
    return true;
}

#define malloc controlled_malloc
#define free controlled_free
/* ACTUAL_FUNCTIONS */
#undef free
#undef malloc

static void reset(void) {
    g_rc_paciagadget = 0;
    gadgetResult = 0x1234;
    returnedSignature = 0xDEADBEEF;
    createThreadFails = createExceptionPortFails = allocationFails = false;
    createCalls = allocationCalls = terminateCalls = destructCalls = 0;
    freeCalls = exceptionPortCalls = stateCalls = resumeCalls = waitCalls = 0;
}

int main(void) {
    reset();
    gadgetResult = 0;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(createCalls == 0 && terminateCalls == 0 && allocationCalls == 0);

    reset();
    createThreadFails = true;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(createCalls == 1 && allocationCalls == 1 && terminateCalls == 0);
    assert(freeCalls == 1 && exceptionPortCalls == 1 && destructCalls == 1);

    reset();
    allocationFails = true;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(createCalls == 0 && allocationCalls == 1 && terminateCalls == 0);
    assert(exceptionPortCalls == 0 && destructCalls == 0 && freeCalls == 0);
    assert(stateCalls == 0 && resumeCalls == 0 && waitCalls == 0);

    reset();
    createExceptionPortFails = true;
    assert(remotepac(0x100, 0x200, 3) == 0);
    assert(createCalls == 0 && allocationCalls == 1 && terminateCalls == 0);
    assert(exceptionPortCalls == 1 && destructCalls == 0 && freeCalls == 1);
    assert(stateCalls == 0 && resumeCalls == 0 && waitCalls == 0);

    reset();
    assert(remotepac(0x100, 0x200, 3) == 0xDEADBEEF);
    assert(createCalls == 1 && allocationCalls == 1 && terminateCalls == 1);
    assert(exceptionPortCalls == 1 && destructCalls == 1 && freeCalls == 1);
    assert(stateCalls == 1 && resumeCalls == 1 && waitCalls == 1);

    reset();
    returnedSignature = UINT64_MAX;
    assert(remotepac(0x100, 0x200, 3) == UINT64_MAX);
    assert(terminateCalls == 1 && destructCalls == 1 && freeCalls == 1);
    puts("PASS: PAC helper allocates stack and exception port before thread creation, cleans early failures, and preserves success");
    return 0;
}
'''

fixture = fixture.replace("/* ACTUAL_FUNCTIONS */", quarantine + "\n\n" + cleanup + "\n\n" + locked + "\n\n" + remote)
with tempfile.TemporaryDirectory(prefix="eagle-pac-early-") as directory:
    source = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         str(source), "-o", str(binary)],
        check=True, timeout=60,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
    subprocess.run(
        ["xcrun", "--sdk", "iphoneos", "clang", "-target", "arm64e-apple-ios16.0",
         "-std=c11", "-Wall", "-Wextra", "-Werror", "-fsyntax-only", str(source)],
        check=True, timeout=60,
    )

    # The simulated Mach fixture above checks production wiring. Exercise
    # actual local Mach rights too, so the send/dead-name behavior is observed.
    port_source = root / "scripts/verify_pac_exception_port_rights.c"
    port_binary = Path(directory) / "verify_port_rights"
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         str(port_source), "-o", str(port_binary)],
        check=True, timeout=60,
    )
    subprocess.run([str(port_binary)], check=True, timeout=20)
