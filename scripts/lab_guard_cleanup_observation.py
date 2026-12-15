#!/usr/bin/env python3
"""Execute real guard-clear bodies and expose the still-blocked cleanup gate.

Default mode expects the current transport-fault failures and passes only if
they are reproduced. --require-clean exits nonzero until every injected fault
has a verified cleanup; it is intentionally outside verify_release_suite.py.
"""

from pathlib import Path
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
THREAD = (ROOT / "EagleSources/kexploit/TaskRop/thread.m").read_text()
REMOTE = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()


def body(source: str, signature: str) -> str:
    marker = signature + " {"
    assert source.count(marker) == 1, f"review changed function: {signature}"
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), f"unclosed function: {signature}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


PRODUCTION = "\n\n".join((
    body(THREAD, "static bool eagle_guardexc_offsets_ready(bool modern)"),
    body(THREAD, "void clearguardexc(uint64_t thread)"),
    body(REMOTE, "static void rc_ios16_clear_guard_ast_from_cpu("
         "uint64_t thread, const char *stage)"),
))

# Pin the seven production clear sites and the six iOS 16 paired CPU clears.
# If source changes, review the control flow before adjusting this fixture.
assert len(re.findall(r"\bclearguardexc\s*\(", REMOTE)) == 7
assert len(re.findall(r"\brc_ios16_clear_guard_ast_from_cpu\s*\(", REMOTE)) == 7
assert len(re.findall(r"\binjectguardexc\s*\(", REMOTE)) == 4
assert 'strcmp(process, "launchd") == 0 ? 8 : 1' in REMOTE
assert re.findall(r"\bg_rc_ios16_first_landing_pacia_enabled\s*=\s*(?:YES|NO)", REMOTE) == [
    "g_rc_ios16_first_landing_pacia_enabled = NO"
]
assert "statereply(&exc, &exc.threadState);\n        }\n        [self destroyRemoteCall];" in REMOTE

HARNESS = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define AST_GUARD UINT32_C(0x1000)
#define RC_IOS16_AST_GUARD AST_GUARD
#define OS_REASON_GUARD 23
#define RC_IOS16_OFF_CPU_PENDING_AST 0x20
#define SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(version) fixtureModern
#define RC_IOS16_DEBUG_LOG(...) do { if (0) printf(__VA_ARGS__); } while (0)
#define OWNED_THREADS 8

static const uint64_t THREAD_BASE = UINT64_C(0x100000);
static const uint64_t CPU_BASE = UINT64_C(0x200000);
static const uint64_t STRIDE = UINT64_C(0x1000);
static bool fixtureModern;
static uint32_t off_thread_t_tro = 0x80;
static uint32_t off_thread_ast = 0x100;
static uint32_t off_thread_guard_exc_info_code = 0x108;
static uint32_t off_thread_mach_exc_info_os_reason = 0x110;
static uint32_t off_thread_mach_exc_info_exception_type = 0x114;
static uint32_t off_thread_mach_exc_info_code = 0x118;
static uint32_t thread_ast[OWNED_THREADS], cpu_pending[OWNED_THREADS];
static uint64_t guard_code[OWNED_THREADS];
static int drop_thread_write, drop_cpu_write, zero_thread_read, zero_cpu_read;

static int index_for(uint64_t address, uint64_t base, uint64_t offset) {
    if (address < base + offset) return -1;
    uint64_t distance = address - base - offset;
    if (distance % STRIDE != 0 || distance / STRIDE >= OWNED_THREADS) return -1;
    return (int)(distance / STRIDE);
}
static uint64_t thread_address(int index) {
    return THREAD_BASE + (uint64_t)index * STRIDE;
}
static uint64_t cpu_address(int index) {
    return CPU_BASE + (uint64_t)index * STRIDE;
}
static uint64_t thread_get_t_tro(uint64_t thread) {
    int index = index_for(thread, THREAD_BASE, 0);
    assert(index >= 0);
    return UINT64_C(0x300000) + (uint64_t)index * STRIDE;
}
static uint64_t rc_ios16_thread_cpu_datap(uint64_t thread) {
    int index = index_for(thread, THREAD_BASE, 0);
    assert(index >= 0);
    return cpu_address(index);
}
static uint32_t ds_kread32(uint64_t address) {
    int index = index_for(address, THREAD_BASE, 0x100);
    if (index >= 0) return index == zero_thread_read ? 0 : thread_ast[index];
    index = index_for(address, CPU_BASE, RC_IOS16_OFF_CPU_PENDING_AST);
    if (index >= 0) return index == zero_cpu_read ? 0 : cpu_pending[index];
    fprintf(stderr, "unexpected read 0x%llx\n", (unsigned long long)address);
    abort();
}
static void ds_kwrite32(uint64_t address, uint32_t value) {
    int index = index_for(address, THREAD_BASE, 0x100);
    if (index >= 0) {
        if (index != drop_thread_write) thread_ast[index] = value;
        return;
    }
    index = index_for(address, CPU_BASE, RC_IOS16_OFF_CPU_PENDING_AST);
    if (index >= 0) {
        if (index != drop_cpu_write) cpu_pending[index] = value;
        return;
    }
    fprintf(stderr, "unexpected write 0x%llx\n", (unsigned long long)address);
    abort();
}
static void ds_kwrite64(uint64_t address, uint64_t value) {
    int index = index_for(address, THREAD_BASE, 0x108);
    assert(index >= 0);
    guard_code[index] = value;
}

__PRODUCTION__

static void reset(const char *scenario) {
    fixtureModern = false; // iOS 16 legacy guard layout.
    drop_thread_write = drop_cpu_write = zero_thread_read = zero_cpu_read = -1;
    if (strcmp(scenario, "drop-thread") == 0) drop_thread_write = 5;
    else if (strcmp(scenario, "drop-cpu") == 0) drop_cpu_write = 6;
    else if (strcmp(scenario, "zero-thread-read") == 0) zero_thread_read = 4;
    else if (strcmp(scenario, "zero-cpu-read") == 0) zero_cpu_read = 3;
    else assert(strcmp(scenario, "clean") == 0);
    for (int i = 0; i < OWNED_THREADS; i++) {
        thread_ast[i] = AST_GUARD | 0x40;
        cpu_pending[i] = AST_GUARD | 0x80;
        guard_code[i] = UINT64_C(0xabcdef);
    }
}

int main(int argc, char **argv) {
    assert(argc == 2);
    reset(argv[1]);
    for (int i = 0; i < OWNED_THREADS; i++) {
        uint64_t thread = thread_address(i);
        rc_ios16_clear_guard_ast_from_cpu(thread, "fixture");
        clearguardexc(thread);
    }
    for (int i = 0; i < OWNED_THREADS; i++) {
        if (thread_ast[i] != 0x40 || cpu_pending[i] != 0x80 || guard_code[i] != 0) {
            fprintf(stderr, "CLEANUP_UNOBSERVED scenario=%s slot=%d thread_ast=0x%x "
                    "cpu_pending=0x%x guard_code=0x%llx\n", argv[1], i,
                    thread_ast[i], cpu_pending[i], (unsigned long long)guard_code[i]);
            return 42;
        }
    }
    puts("CLEANUP_OBSERVED all-eight");
    return 0;
}
'''.replace("__PRODUCTION__", PRODUCTION)


def run_case(binary: Path, scenario: str, expected_code: int) -> None:
    result = subprocess.run([str(binary), scenario], capture_output=True,
                            text=True, timeout=15)
    assert result.returncode == expected_code, (scenario, result)
    marker = "CLEANUP_OBSERVED" if expected_code == 0 else "CLEANUP_UNOBSERVED"
    assert marker in result.stdout + result.stderr, (scenario, result)


def main() -> int:
    strict = "--require-clean" in sys.argv[1:]
    assert sys.argv[1:] in ([], ["--require-clean"]), "usage: lab_guard_cleanup_observation.py [--require-clean]"
    blocked = []
    with tempfile.TemporaryDirectory(prefix="eagle-guard-cleanup-observation-") as temp:
        source = Path(temp) / "guard_cleanup.m"
        source.write_text(HARNESS)
        common = ["xcrun", "clang", "-x", "objective-c", "-std=gnu11",
                  "-Wall", "-Wextra", "-Werror"]
        for suffix, extra in (("plain", []),
                              ("sanitized", ["-fsanitize=address,undefined",
                                             "-fno-omit-frame-pointer"])):
            binary = Path(temp) / suffix
            subprocess.run([*common, *extra, str(source), "-o", str(binary)],
                           check=True, timeout=45)
            run_case(binary, "clean", 0)
            for scenario in ("drop-thread", "drop-cpu", "zero-thread-read",
                             "zero-cpu-read"):
                if strict:
                    result = subprocess.run([str(binary), scenario], capture_output=True,
                                            text=True, timeout=15)
                    if result.returncode != 0 or "CLEANUP_OBSERVED" not in result.stdout:
                        blocked.append(f"{suffix}/{scenario}: {result.stderr.strip()}")
                else:
                    run_case(binary, scenario, 42)
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
        ).strip()
        subprocess.run([*common, "-target", "arm64e-apple-ios16.0",
                        "-isysroot", sdk, "-fsyntax-only", str(source)],
                       check=True, timeout=45)
    if blocked:
        print("BLOCKED: productive clear bodies left cleanup unobserved")
        for failure in blocked:
            print(failure)
        return 1
    if strict:
        print("PASS: every injected cleanup was observed")
    else:
        print("BLOCKED: productive void clear bodies leave four injected failures unobserved")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
