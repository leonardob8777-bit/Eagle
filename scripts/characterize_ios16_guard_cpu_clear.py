#!/usr/bin/env python3
"""Run the real iOS 16 CPU AST clear helper under fault injection.

A PASS records current behavior, including unsafe cases. It is not a Restore
gate and does not execute kernel writes or a Mach exception on iPhone.
"""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REMOTE = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
SIGNATURE = (
    "static void rc_ios16_clear_guard_ast_from_cpu("
    "uint64_t thread, const char *stage)"
)


def production_function() -> str:
    marker = SIGNATURE + " {"
    assert REMOTE.count(marker) == 1, "CPU clear helper changed; review the fixture"
    start = REMOTE.index(marker)
    cursor = REMOTE.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(REMOTE), "unclosed CPU clear helper"
        depth += (REMOTE[cursor] == "{") - (REMOTE[cursor] == "}")
        cursor += 1
    return REMOTE[start:cursor]


HARNESS = r'''
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

#define RC_IOS16_OFF_CPU_PENDING_AST 0x20
#define RC_IOS16_AST_GUARD 0x1000
#define RC_IOS16_DEBUG_LOG(...) do { if (0) printf(__VA_ARGS__); } while (0)

static const uint64_t thread_address = 0x100000;
static const uint64_t other_thread = 0x101000;
static const uint64_t cpu_address = 0x200000;
static uint64_t cpu_data;
static uint64_t active_thread;
static uint32_t pending_ast;
static int reads, writes, fail_read_at;
static int drop_write, migrate_during_lookup;

static uint64_t rc_ios16_thread_cpu_datap(uint64_t thread) {
    assert(thread == thread_address);
    // Model the CPU switching to another thread while cpuData is resolved.
    if (migrate_during_lookup) active_thread = other_thread;
    return cpu_data;
}
static uint32_t ds_kread32(uint64_t address) {
    assert(address == cpu_address + RC_IOS16_OFF_CPU_PENDING_AST);
    reads++;
    return reads == fail_read_at ? 0 : pending_ast;
}
static void ds_kwrite32(uint64_t address, uint32_t value) {
    assert(address == cpu_address + RC_IOS16_OFF_CPU_PENDING_AST);
    writes++;
    if (!drop_write) pending_ast = value;
}

__PRODUCTION__

static void reset(void) {
    cpu_data = cpu_address;
    active_thread = thread_address;
    pending_ast = RC_IOS16_AST_GUARD | 0x80;
    reads = writes = fail_read_at = drop_write = migrate_during_lookup = 0;
}
int main(void) {
    reset();
    cpu_data = 0;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "no-cpu");
    assert(reads == 0 && writes == 0);

    reset();
    pending_ast = 0x80;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "already-clear");
    assert(reads == 1 && writes == 0 && pending_ast == 0x80);

    reset();
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "success");
    assert(reads == 2 && writes == 1 && pending_ast == 0x80);

    reset();
    drop_write = 1;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "dropped-write");
    assert(reads == 2 && writes == 1 &&
           pending_ast == (RC_IOS16_AST_GUARD | 0x80));

    reset();
    fail_read_at = 1;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "first-read-failed");
    assert(reads == 1 && writes == 0 &&
           pending_ast == (RC_IOS16_AST_GUARD | 0x80));

    reset();
    drop_write = 1;
    fail_read_at = 2;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "late-read-failed");
    assert(reads == 2 && writes == 1 &&
           pending_ast == (RC_IOS16_AST_GUARD | 0x80));

    reset();
    migrate_during_lookup = 1;
    rc_ios16_clear_guard_ast_from_cpu(thread_address, "migrated-cpu");
    assert(active_thread == other_thread && reads == 2 && writes == 1 &&
           pending_ast == 0x80);

    puts("Characterized iOS16 CPU AST clear: dropped write and migrated CPU are not detected");
    return 0;
}
'''


def main() -> None:
    body = production_function()
    assert "RC_IOS16_OFF_CPU_ACTIVE_THREAD" not in body
    assert "rc_kernel_ptr_matches" not in body
    assert REMOTE.count("rc_ios16_clear_guard_ast_from_cpu(") == 7
    assert REMOTE.count("clearguardexc(") == 7
    source = HARNESS.replace("__PRODUCTION__", body)
    with tempfile.TemporaryDirectory(prefix="eagle-ios16-guard-clear-") as temp:
        path = Path(temp) / "cpu_clear.c"
        binary = Path(temp) / "cpu_clear"
        sanitized = Path(temp) / "cpu_clear_sanitized"
        path.write_text(source)
        compiler = ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror"]
        subprocess.run([*compiler, str(path), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
        subprocess.run([*compiler, "-fsanitize=address,undefined",
                        str(path), "-o", str(sanitized)], check=True)
        subprocess.run([str(sanitized)], check=True)
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
        ).strip()
        subprocess.run([*compiler, "-target", "arm64e-apple-ios16.0",
                        "-isysroot", sdk, "-fsyntax-only", str(path)], check=True)


if __name__ == "__main__":
    main()
