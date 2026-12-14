#!/usr/bin/env python3
"""Run the actual iOS 16 CPU AST helper against an observed write failure.

This proves only the helper's diagnostic return value. It does not validate
kernel writes, thread/CPU lifetime, handler detach, or exception recovery.
"""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REMOTE = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
SIGNATURE = (
    "static BOOL rc_ios16_propagate_guard_ast_to_observed_cpu("
    "uint64_t thread, uint64_t cpuData, const char *stage)"
)


def production_function() -> str:
    marker = SIGNATURE + " {"
    assert REMOTE.count(marker) == 1, "CPU AST helper changed; review the fixture"
    start = REMOTE.index(marker)
    cursor = REMOTE.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(REMOTE), "unclosed CPU AST helper"
        depth += (REMOTE[cursor] == "{") - (REMOTE[cursor] == "}")
        cursor += 1
    return REMOTE[start:cursor]


HARNESS = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

typedef int BOOL;
#define YES 1
#define NO 0
#define RC_IOS16_OFF_CPU_ACTIVE_THREAD 0x10
#define RC_IOS16_OFF_CPU_PENDING_AST 0x20
#define RC_IOS16_AST_GUARD 0x1000
static bool log_enabled;
#define RC_IOS16_DEBUG_LOG(...) do { if (log_enabled) printf(__VA_ARGS__); } while (0)

static const uint64_t thread_address = 0x100000;
static const uint64_t cpu_address = 0x200000;
static uint64_t active_thread;
static uint32_t pending_ast;
static bool drop_write;
static unsigned writes;

static bool rc_kernel_ptr_matches(uint64_t value, uint64_t expected) {
    return value == expected;
}
static uint64_t ds_kread64(uint64_t address) {
    assert(address == cpu_address + RC_IOS16_OFF_CPU_ACTIVE_THREAD);
    return active_thread;
}
static uint32_t ds_kread32(uint64_t address) {
    assert(address == thread_address + 0x30 ||
           address == cpu_address + RC_IOS16_OFF_CPU_PENDING_AST);
    return address == thread_address + 0x30 ? 0x80 : pending_ast;
}
static void ds_kwrite32(uint64_t address, uint32_t value) {
    assert(address == cpu_address + RC_IOS16_OFF_CPU_PENDING_AST);
    writes++;
    if (!drop_write) pending_ast = value;
}
static const uint32_t off_thread_ast = 0x30;

__PRODUCTION__

static void reset(void) {
    active_thread = thread_address;
    pending_ast = 0x80;
    drop_write = false;
    writes = 0;
}
int main(void) {
    reset();
    assert(rc_ios16_propagate_guard_ast_to_observed_cpu(thread_address, 0,
                                                       "no-cpu") == NO);
    assert(writes == 0);

    reset();
    active_thread = thread_address + 0x1000;
    assert(rc_ios16_propagate_guard_ast_to_observed_cpu(thread_address,
            cpu_address, "wrong-active") == NO);
    assert(writes == 0 && pending_ast == 0x80);

    reset();
    assert(rc_ios16_propagate_guard_ast_to_observed_cpu(thread_address,
            cpu_address, "success") == YES);
    assert(writes == 1 && pending_ast == (0x80 | RC_IOS16_AST_GUARD));

    reset();
    drop_write = true;
    assert(rc_ios16_propagate_guard_ast_to_observed_cpu(thread_address,
            cpu_address, "dropped-write") == NO);
    assert(writes == 1 && pending_ast == 0x80);

    reset();
    pending_ast |= RC_IOS16_AST_GUARD;
    drop_write = true;
    assert(rc_ios16_propagate_guard_ast_to_observed_cpu(thread_address,
            cpu_address, "already-set") == YES);
    assert(writes == 1 && (pending_ast & RC_IOS16_AST_GUARD));
    puts("PASS: iOS16 guard CPU helper returns the observed AST state");
    return 0;
}
'''


def main() -> None:
    source = HARNESS.replace("__PRODUCTION__", production_function())
    with tempfile.TemporaryDirectory(prefix="eagle-ios16-guard-observation-") as temp:
        path = Path(temp) / "guard_observation.c"
        binary = Path(temp) / "guard_observation"
        path.write_text(source)
        subprocess.run(["xcrun", "clang", "-std=c11", "-Wall", "-Wextra",
                        "-Werror", str(path), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
