#!/usr/bin/env python3
"""Exercise the real PAC gadget scan across readable and guarded VM pages."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
pac = (root / app_source_path("kexploit/TaskRop/pac.m")).read_text()
scan = declaration(pac, "uint64_t findpacia(void) {")
assert "vm_read_overwrite(" in scan
assert "memcmp(srcbase + offset" not in scan
previous = subprocess.check_output(
    ["git", "show", "2e3f4c97:EagleSources/kexploit/TaskRop/pac.m"],
    cwd=root, text=True,
)
baseline = declaration(previous, "uint64_t findpacia(void) {").replace(
    "uint64_t findpacia(void)", "uint64_t baseline_findpacia(void)", 1
)
assert "memcmp(srcbase + offset" in baseline

fixture = r'''
#include <assert.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static void *symbol;
static sigjmp_buf segvReturn;
static volatile sig_atomic_t caughtSignal;
static void catch_segv(int signum) {
    caughtSignal = signum;
    siglongjmp(segvReturn, 1);
}
static uint64_t nativestrip(uint64_t value) { return value; }
static void *test_dlsym(void *handle, const char *name) {
    (void)handle;
    assert(strcmp(name, "$sSwySWSnySiGciM") == 0);
    return symbol;
}
#define dlsym test_dlsym
/* REAL_SCAN */
/* BASELINE_SCAN */
#undef dlsym

static uint8_t *pages(size_t page) {
    void *address = mmap(NULL, page * 2, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANON, -1, 0);
    assert(address != MAP_FAILED);
    return address;
}

static void gadget(uint8_t *address) {
    const uint32_t opcodes[] = {0xDAC10230, 0xAA1003E0, 0xD65F03C0};
    memcpy(address, opcodes, sizeof(opcodes));
}

int main(void) {
    size_t page = (size_t)sysconf(_SC_PAGESIZE);
    assert(page >= 4096);
    symbol = NULL;
    assert(findpacia() == 0);

    uint8_t *mapped = pages(page);
    symbol = mapped + 64;
    gadget((uint8_t *)symbol + 0x200);
    assert(findpacia() == (uint64_t)(uintptr_t)symbol + 0x200);
    assert(munmap(mapped, page * 2) == 0);

    mapped = pages(page);
    symbol = mapped + 64;
    gadget((uint8_t *)symbol + 0x40);
    assert(mprotect(mapped, page * 2, PROT_READ | PROT_EXEC) == 0);
    assert(findpacia() == (uint64_t)(uintptr_t)symbol + 0x40);
    assert(munmap(mapped, page * 2) == 0);

    // The 4 KiB read crosses an inaccessible page, but an earlier gadget
    // remains discoverable using bounded candidate reads.
    mapped = pages(page);
    symbol = mapped + page - 32;
    gadget((uint8_t *)symbol + 4);
    assert(mprotect(mapped + page, page, PROT_NONE) == 0);
    assert(findpacia() == (uint64_t)(uintptr_t)symbol + 4);
    assert(munmap(mapped, page * 2) == 0);

    // The old direct memcmp would touch the guard page on its first probe.
    mapped = pages(page);
    symbol = mapped + page - 8;
    assert(mprotect(mapped + page, page, PROT_NONE) == 0);
    void (*previousSegv)(int) = signal(SIGSEGV, catch_segv);
    void (*previousBus)(int) = signal(SIGBUS, catch_segv);
    assert(previousSegv != SIG_ERR && previousBus != SIG_ERR);
    int oldFaulted = 0;
    if (sigsetjmp(segvReturn, 1) == 0) {
        (void)baseline_findpacia();
    } else {
        oldFaulted = 1;
    }
    assert(oldFaulted && "The direct baseline scan should cross the guard page");
    assert(caughtSignal == SIGBUS || caughtSignal == SIGSEGV);
    assert(signal(SIGSEGV, previousSegv) != SIG_ERR);
    assert(signal(SIGBUS, previousBus) != SIG_ERR);
    assert(findpacia() == 0);
    printf("BASELINE FAULT: signal %d at guarded mapping; bounded scan returned 0\n",
           (int)caughtSignal);
    assert(munmap(mapped, page * 2) == 0);

    // A gadget can span two adjacent readable VM regions. Keep that result.
    mapped = pages(page);
    symbol = mapped + page - 8;
    gadget((uint8_t *)symbol);
    assert(mprotect(mapped + page, page, PROT_READ) == 0);
    assert(findpacia() == (uint64_t)(uintptr_t)symbol);
    assert(munmap(mapped, page * 2) == 0);

    symbol = (void *)(uintptr_t)1;
    assert(findpacia() == 0);
    puts("PASS: PAC gadget scan stays within readable VM and preserves mapped matches");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-pac-gadget-scan-") as directory:
    source = Path(directory) / "verify.c"
    binary = Path(directory) / "verify"
    source.write_text(fixture.replace("/* REAL_SCAN */", scan).replace(
        "/* BASELINE_SCAN */", baseline
    ))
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
