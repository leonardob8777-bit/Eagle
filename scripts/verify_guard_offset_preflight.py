#!/usr/bin/env python3
"""Exercise production EXC_GUARD bodies with missing-offset fault injection."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("kexploit/TaskRop/thread.m")).read_text()


def function(signature: str) -> str:
    marker = signature + " {"
    if SOURCE.count(marker) != 1:
        raise AssertionError(f"Expected exactly one production function: {signature}")
    start = SOURCE.index(marker)
    cursor = SOURCE.index("{", start) + 1
    depth = 1
    while depth:
        if cursor >= len(SOURCE):
            raise AssertionError(f"Unclosed production function: {signature}")
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


production = "\n\n".join(
    function(signature)
    for signature in (
        "static bool eagle_guardexc_offsets_ready(bool modern)",
        "bool injectguardexc(uint64_t thread, uint64_t code)",
        "void clearguardexc(uint64_t thread)",
    )
)

harness = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define AST_GUARD 0x1000
#define OS_REASON_GUARD 23
#define SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(version) fixtureModern

static bool fixtureModern;
static bool troAvailable;
static unsigned troCalls, readCalls, writeCalls;
static uint32_t off_thread_t_tro;
static uint32_t off_thread_ast;
static uint32_t off_thread_guard_exc_info_code;
static uint32_t off_thread_mach_exc_info_os_reason;
static uint32_t off_thread_mach_exc_info_exception_type;
static uint32_t off_thread_mach_exc_info_code;

typedef struct { uint64_t address, value; } Cell;
static Cell cells[16];
static unsigned cellCount;
static const uint64_t THREAD = 0x100000;

static Cell *cell(uint64_t address) {
    for (unsigned i = 0; i < cellCount; i++)
        if (cells[i].address == address) return &cells[i];
    assert(cellCount < 16);
    cells[cellCount] = (Cell){address, 0};
    return &cells[cellCount++];
}

static uint64_t thread_get_t_tro(uint64_t thread) {
    assert(thread == THREAD);
    troCalls++;
    return troAvailable ? 0x200000 : 0;
}
static uint32_t ds_kread32(uint64_t address) {
    readCalls++;
    return (uint32_t)cell(address)->value;
}
static void ds_kwrite32(uint64_t address, uint32_t value) {
    writeCalls++;
    cell(address)->value = value;
}
static void ds_kwrite64(uint64_t address, uint64_t value) {
    writeCalls++;
    cell(address)->value = value;
}

__PRODUCTION__

static void reset(bool useModern) {
    fixtureModern = useModern;
    troAvailable = true;
    troCalls = readCalls = writeCalls = 0;
    cellCount = 0;
    memset(cells, 0, sizeof(cells));
    off_thread_t_tro = 0x80;
    off_thread_ast = 0x100;
    off_thread_guard_exc_info_code = 0x108;
    off_thread_mach_exc_info_os_reason = 0x110;
    off_thread_mach_exc_info_exception_type = 0x114;
    off_thread_mach_exc_info_code = 0x118;
}

static void assert_no_native_access(void) {
    assert(troCalls == 0 && readCalls == 0 && writeCalls == 0);
}

static void test_missing_offsets(bool useModern) {
    uint32_t *required[] = {
        &off_thread_t_tro, &off_thread_ast,
        useModern ? &off_thread_mach_exc_info_os_reason : &off_thread_guard_exc_info_code,
        &off_thread_mach_exc_info_exception_type, &off_thread_mach_exc_info_code,
    };
    unsigned count = useModern ? 5 : 3;
    for (unsigned i = 0; i < count; i++) {
        reset(useModern);
        *required[i] = 0;
        assert(!injectguardexc(THREAD, 0x1122334455667788ULL));
        assert_no_native_access();
        clearguardexc(THREAD);
        assert_no_native_access();
    }
}

static void test_valid_legacy(void) {
    reset(false);
    cell(THREAD + off_thread_ast)->value = 0x40;
    assert(injectguardexc(THREAD, 0x1122334455667788ULL));
    assert(troCalls == 1 && readCalls == 1 && writeCalls == 2);
    assert(cell(THREAD + off_thread_guard_exc_info_code)->value == 0x1122334455667788ULL);
    assert(cell(THREAD + off_thread_ast)->value == (0x40 | AST_GUARD));
    clearguardexc(THREAD);
    assert(troCalls == 2 && readCalls == 2 && writeCalls == 4);
    assert(cell(THREAD + off_thread_guard_exc_info_code)->value == 0);
    assert((cell(THREAD + off_thread_ast)->value & AST_GUARD) == 0);
}

static void test_valid_modern(void) {
    reset(true);
    cell(THREAD + off_thread_ast)->value = 0x40;
    assert(injectguardexc(THREAD, 0x1122334455667788ULL));
    assert(troCalls == 1 && readCalls == 1 && writeCalls == 4);
    assert(cell(THREAD + off_thread_mach_exc_info_os_reason)->value == OS_REASON_GUARD);
    assert(cell(THREAD + off_thread_mach_exc_info_exception_type)->value == 0);
    assert(cell(THREAD + off_thread_mach_exc_info_code)->value == 0x1122334455667788ULL);
    assert(cell(THREAD + off_thread_ast)->value == (0x40 | AST_GUARD));
    clearguardexc(THREAD);
    assert(troCalls == 2 && readCalls == 4 && writeCalls == 8);
    assert(cell(THREAD + off_thread_mach_exc_info_os_reason)->value == 0);
    assert(cell(THREAD + off_thread_mach_exc_info_code)->value == 0);
    assert((cell(THREAD + off_thread_ast)->value & AST_GUARD) == 0);
}

static void test_dead_tro(void) {
    reset(true);
    troAvailable = false;
    assert(!injectguardexc(THREAD, 0x1122334455667788ULL));
    assert(troCalls == 1 && readCalls == 0 && writeCalls == 0);
}

int main(void) {
    test_missing_offsets(false);
    test_missing_offsets(true);
    test_valid_legacy();
    test_valid_modern();
    test_dead_tro();
    puts("EXC_GUARD production-body preflight: 8 missing-offset cases, both valid layouts, dead TRO passed");
    return 0;
}
'''.replace("__PRODUCTION__", production)

with tempfile.TemporaryDirectory(prefix="eagle-guard-preflight-") as temp:
    source = Path(temp) / "guard_preflight.m"
    binary = Path(temp) / "guard_preflight"
    source.write_text(harness)
    subprocess.run(
        ["clang", "-x", "objective-c", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         str(source), "-o", str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
