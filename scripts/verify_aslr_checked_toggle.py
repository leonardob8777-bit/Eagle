#!/usr/bin/env python3
"""Exercise Eagle's real ASLR status/toggle functions with failed kernel I/O.

The C fixture uses synthetic launchd flags. It does not run DarkSword or
change ASLR on a device.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/utils.m")).read_text()
header = (root / app_source_path("kexploit/utils.h")).read_text()
view = (root / app_source_path("views/tweaks/ToolsView.swift")).read_text()
adapter = (root / app_source_path("EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift")).read_text()
assert "bool getaslrstate(void);" in header
assert "access.requestASLRToggle()" in view and "access.currentASLRState()" in view
assert "toggleaslr()" not in view and "getaslrstate()" not in view
assert "return getaslrstate() ? aslrstate : nil" in adapter
assert "return toggleaslr() == 0 ? aslrstate : nil" in adapter
assert '?? "unknown"' in view and "ASLR change could not be verified" in view

functions = "\n\n".join((
    declaration(source, "static bool aslr_validated_pflag_offset(uint32_t *offset) {"),
    declaration(source, "bool getaslrstate(void) {"),
    declaration(source, "int toggleaslr(void) {"),
))

fixture = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define P_DISABLE_ASLR 0x00001000U
static const uint64_t launchdAddress = 0x10000;
uint32_t off_proc_p_flag;
static const char *systemVersion;
static bool versionFault;
static int versionCalls;

typedef enum {
    FaultNone,
    FaultReadInitial,
    FaultWriteRejected,
    FaultWriteUnconfirmed,
    FaultReadbackUnavailable,
    FaultReadbackMismatch,
} Fault;

bool aslrstate;
static bool ready;
static uint64_t processAddress;
static uint32_t kernelFlags;
static Fault fault;
static int lookupCalls, readCalls, writeCalls;

static bool ds_is_ready(void) { return ready; }
static int sysctlbyname(const char *name, void *oldp, size_t *oldlenp,
                        void *newp, size_t newlen) {
    assert(strcmp(name, "kern.osproductversion") == 0);
    assert(newp == NULL && newlen == 0);
    versionCalls++;
    if (versionFault) return -1;
    size_t size = strlen(systemVersion) + 1;
    if (!oldp || !oldlenp || *oldlenp < size) return -1;
    memcpy(oldp, systemVersion, size);
    *oldlenp = size;
    return 0;
}
static uint64_t procbypid(int pid) {
    assert(pid == 1);
    lookupCalls++;
    return processAddress;
}
static bool ds_kread_checked(uint64_t address, void *out, uint64_t size) {
    assert(address == launchdAddress + off_proc_p_flag);
    assert(out && size == sizeof(kernelFlags));
    readCalls++;
    if ((fault == FaultReadInitial && readCalls == 1) ||
        (fault == FaultReadbackUnavailable && readCalls == 2)) return false;
    uint32_t value = kernelFlags;
    if (fault == FaultReadbackMismatch && readCalls == 2) value ^= P_DISABLE_ASLR;
    memcpy(out, &value, sizeof(value));
    return true;
}
static bool ds_kwrite32_checked_compare(uint64_t address, uint32_t expected,
                                        uint32_t desired) {
    assert(address == launchdAddress + off_proc_p_flag);
    assert(expected == kernelFlags);
    assert(desired == (expected ^ P_DISABLE_ASLR));
    writeCalls++;
    if (fault == FaultWriteRejected) return false;
    kernelFlags = desired;
    return fault != FaultWriteUnconfirmed;
}

/* ACTUAL_FUNCTIONS */

static void reset(uint32_t flags) {
    ready = true;
    off_proc_p_flag = 0x454;
    systemVersion = "18.6.2";
    versionFault = false;
    versionCalls = 0;
    processAddress = launchdAddress;
    kernelFlags = flags;
    fault = FaultNone;
    aslrstate = true;
    lookupCalls = readCalls = writeCalls = 0;
}

static void check_offsets(void) {
    // Exercise the iOS 16 pre-16.4 path and the current-version path.
    reset(0);
    systemVersion = "16.3.1";
    off_proc_p_flag = 0x25c;
    assert(getaslrstate() && aslrstate && readCalls == 1);
    assert(toggleaslr() == 0 && !aslrstate);
    assert(kernelFlags == P_DISABLE_ASLR && readCalls == 3 && writeCalls == 1);

    const char *validVersions[] = {"16.4", "17.7", "18.6.2", "26.0", "26.0.1"};
    for (size_t i = 0; i < sizeof(validVersions) / sizeof(validVersions[0]); ++i) {
        reset(0);
        systemVersion = validVersions[i];
        assert(getaslrstate() && aslrstate);
        assert(toggleaslr() == 0 && !aslrstate);
        assert(readCalls == 3 && writeCalls == 1);
    }

    // An aligned, in-range override must never reach launchd's proc.
    const uint32_t invalid[] = {0, 0xfc, 0x25d, 0x804, 0x458, 0x25c};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); ++i) {
        reset(0);
        off_proc_p_flag = invalid[i];
        assert(!getaslrstate() && aslrstate);
        assert(toggleaslr() == -1 && aslrstate);
        assert(lookupCalls == 0 && readCalls == 0 && writeCalls == 0);
        assert(kernelFlags == 0);
    }

    reset(0);
    systemVersion = "16.3.1";
    off_proc_p_flag = 0x454;
    assert(!getaslrstate() && toggleaslr() == -1);
    assert(lookupCalls == 0 && readCalls == 0 && writeCalls == 0);

    reset(0);
    systemVersion = "26.1";
    assert(!getaslrstate() && toggleaslr() == -1);
    assert(lookupCalls == 0 && readCalls == 0 && writeCalls == 0);

    reset(0);
    systemVersion = "18.6.invalid";
    assert(!getaslrstate() && toggleaslr() == -1);
    assert(lookupCalls == 0 && readCalls == 0 && writeCalls == 0);

    reset(0);
    versionFault = true;
    assert(!getaslrstate() && toggleaslr() == -1);
    assert(lookupCalls == 0 && readCalls == 0 && writeCalls == 0);
}

static void check_read_failures(void) {
    reset(P_DISABLE_ASLR);
    ready = false;
    assert(!getaslrstate() && aslrstate);
    assert(lookupCalls == 0 && readCalls == 0);

    reset(P_DISABLE_ASLR);
    processAddress = 0;
    assert(!getaslrstate() && aslrstate);
    assert(lookupCalls == 1 && readCalls == 0);

    reset(P_DISABLE_ASLR);
    processAddress = UINT64_MAX;
    assert(!getaslrstate() && aslrstate);
    assert(readCalls == 0);

    reset(P_DISABLE_ASLR);
    fault = FaultReadInitial;
    assert(!getaslrstate() && aslrstate);
    assert(readCalls == 1 && writeCalls == 0);
}

static void check_toggle_failure(Fault failingStage, bool mayHaveWritten) {
    reset(0);
    fault = failingStage;
    assert(toggleaslr() == -1);
    assert(aslrstate);
    assert(writeCalls == 1);
    assert(kernelFlags == (mayHaveWritten ? P_DISABLE_ASLR : 0));
    assert(readCalls == ((failingStage == FaultReadbackUnavailable ||
                          failingStage == FaultReadbackMismatch) ? 2 : 1));
}

int main(void) {
    reset(0);
    aslrstate = false;
    assert(getaslrstate() && aslrstate);
    assert(readCalls == 1 && writeCalls == 0);

    reset(P_DISABLE_ASLR);
    assert(getaslrstate() && !aslrstate);
    check_read_failures();
    check_offsets();

    reset(0);
    aslrstate = false; // Stale cache: toggle must follow actual launchd bit.
    assert(toggleaslr() == 0);
    assert(kernelFlags == P_DISABLE_ASLR && !aslrstate);
    assert(readCalls == 2 && writeCalls == 1);

    reset(P_DISABLE_ASLR);
    aslrstate = false;
    assert(toggleaslr() == 0);
    assert(kernelFlags == 0 && aslrstate);

    reset(0);
    ready = false;
    assert(toggleaslr() == -1 && lookupCalls == 0 && writeCalls == 0);
    reset(0);
    processAddress = 0;
    assert(toggleaslr() == -1 && readCalls == 0 && writeCalls == 0);
    reset(0);
    processAddress = UINT64_MAX;
    assert(toggleaslr() == -1 && readCalls == 0 && writeCalls == 0);
    reset(0);
    fault = FaultReadInitial;
    assert(toggleaslr() == -1 && readCalls == 1 && writeCalls == 0);
    assert(aslrstate && kernelFlags == 0);

    check_toggle_failure(FaultWriteRejected, false);
    check_toggle_failure(FaultWriteUnconfirmed, true);
    check_toggle_failure(FaultReadbackUnavailable, true);
    check_toggle_failure(FaultReadbackMismatch, true);

    // A later explicit refresh may resolve an uncertain write.
    fault = FaultNone;
    assert(getaslrstate() && !aslrstate && kernelFlags == P_DISABLE_ASLR);
    puts("PASS: verified ASLR status and toggle keep cached state unchanged on uncertain writes");
    return 0;
}
'''

fixture = fixture.replace("/* ACTUAL_FUNCTIONS */", functions)
with tempfile.TemporaryDirectory(prefix="eagle-aslr-checked-") as directory:
    source_file = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source_file.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         str(source_file), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
