#!/usr/bin/env python3
"""Characterize production EXC_GUARD injection/clear under transport faults.

A PASS confirms the current unsafe behavior; it is not a recovery or device
approval gate. The fixture extracts the actual production function bodies.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
THREAD = (ROOT / app_source_path("kexploit/TaskRop/thread.m")).read_text()
REMOTE = (ROOT / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()


def function(signature: str) -> str:
    marker = signature + " {"
    if THREAD.count(marker) != 1:
        raise AssertionError(f"Expected one production function: {signature}")
    start = THREAD.index(marker)
    cursor = THREAD.index("{", start) + 1
    depth = 1
    while depth:
        if cursor >= len(THREAD):
            raise AssertionError(f"Unclosed production function: {signature}")
        depth += (THREAD[cursor] == "{") - (THREAD[cursor] == "}")
        cursor += 1
    return THREAD[start:cursor]


production = "\n\n".join(function(signature) for signature in (
    "static bool eagle_guardexc_offsets_ready(bool modern)",
    "bool injectguardexc(uint64_t thread, uint64_t code)",
    "void clearguardexc(uint64_t thread)",
))

# The iOS 16 callers can keep scanning after false. A future checked write
# cannot return false after a possible mutation until these callers quarantine.
for marker in (
    "BOOL activeInjectOK = injectguardexc(activeThread, guardCode);",
    "if (!injectguardexc(currThread, guardCode)) {",
    "if (injectguardexc(inactiveFallbackThread, guardCode)) {",
):
    if marker not in REMOTE:
        raise AssertionError(f"iOS 16 injection caller changed: {marker}")

harness = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define AST_GUARD 0x1000
#define OS_REASON_GUARD 23
#define SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(version) fixtureModern

static bool fixtureModern, troAvailable, failAstRead;
static unsigned readCalls, writeCalls, failWriteAt;
static uint32_t off_thread_t_tro = 0x80;
static uint32_t off_thread_ast = 0x100;
static uint32_t off_thread_guard_exc_info_code = 0x108;
static uint32_t off_thread_mach_exc_info_os_reason = 0x110;
static uint32_t off_thread_mach_exc_info_exception_type = 0x114;
static uint32_t off_thread_mach_exc_info_code = 0x118;
static const uint64_t THREAD = 0x100000;
static uint64_t fields[8];

static unsigned index_for(uint64_t address) {
    assert(address >= THREAD + 0x100 && address <= THREAD + 0x118);
    assert(((address - THREAD) & 3) == 0);
    return (unsigned)((address - THREAD - 0x100) / 4);
}
static uint64_t thread_get_t_tro(uint64_t thread) {
    assert(thread == THREAD);
    return troAvailable ? 0x200000 : 0;
}
static uint32_t ds_kread32(uint64_t address) {
    readCalls++;
    if (failAstRead && address == THREAD + off_thread_ast) return 0;
    return (uint32_t)fields[index_for(address)];
}
static void ds_kwrite32(uint64_t address, uint32_t value) {
    writeCalls++;
    if (writeCalls != failWriteAt) fields[index_for(address)] = value;
}
static void ds_kwrite64(uint64_t address, uint64_t value) {
    writeCalls++;
    if (writeCalls != failWriteAt) fields[index_for(address)] = value;
}

__PRODUCTION__

static void reset(bool modern) {
    fixtureModern = modern;
    troAvailable = true;
    failAstRead = false;
    readCalls = writeCalls = failWriteAt = 0;
    for (unsigned i = 0; i < 8; i++) fields[i] = 0;
}

static void test_inject_ast_read_fault(bool modern) {
    reset(modern);
    fields[index_for(THREAD + off_thread_ast)] = 0x2040;
    failAstRead = true;
    assert(injectguardexc(THREAD, 0xABCDEF));
    assert(fields[index_for(THREAD + off_thread_ast)] == AST_GUARD);
    assert(readCalls == 1 && writeCalls == (modern ? 4 : 2));
}

static void test_inject_write_fault(bool modern) {
    reset(modern);
    failWriteAt = 1;
    assert(injectguardexc(THREAD, 0xABCDEF));
    assert(fields[index_for(THREAD + off_thread_ast)] == AST_GUARD);
    if (modern) {
        assert(fields[index_for(THREAD + off_thread_mach_exc_info_os_reason)] == 0);
        assert(fields[index_for(THREAD + off_thread_mach_exc_info_code)] == 0xABCDEF);
    } else {
        assert(fields[index_for(THREAD + off_thread_guard_exc_info_code)] == 0);
    }
}

static void test_clear_ast_read_fault(bool modern) {
    reset(modern);
    fields[index_for(THREAD + off_thread_ast)] = 0x3040;
    failAstRead = true;
    clearguardexc(THREAD);
    assert(fields[index_for(THREAD + off_thread_ast)] == 0);
    assert(writeCalls == (modern ? 1 : 2));
}

static void test_clear_write_fault(bool modern) {
    reset(modern);
    fields[index_for(THREAD + off_thread_ast)] = AST_GUARD | 0x40;
    failWriteAt = 1;
    clearguardexc(THREAD);
    assert(fields[index_for(THREAD + off_thread_ast)] == (AST_GUARD | 0x40));
    assert(writeCalls == (modern ? 1 : 2));
}

static void test_clear_dead_tro_still_writes(void) {
    reset(false);
    troAvailable = false;
    fields[index_for(THREAD + off_thread_ast)] = AST_GUARD;
    clearguardexc(THREAD);
    assert(writeCalls == 2);
}

int main(void) {
    test_inject_ast_read_fault(false);
    test_inject_ast_read_fault(true);
    test_inject_write_fault(false);
    test_inject_write_fault(true);
    test_clear_ast_read_fault(false);
    test_clear_ast_read_fault(true);
    test_clear_write_fault(false);
    test_clear_write_fault(true);
    test_clear_dead_tro_still_writes();
    puts("Characterized current unsafe EXC_GUARD fault behavior in both layouts; no recovery claim");
    return 0;
}
'''.replace("__PRODUCTION__", production)

with tempfile.TemporaryDirectory(prefix="eagle-guard-characterize-") as temp:
    source = Path(temp) / "guard_characterize.m"
    binary = Path(temp) / "guard_characterize"
    source.write_text(harness)
    subprocess.run(
        ["clang", "-x", "objective-c", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         str(source), "-o", str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
