#!/usr/bin/env python3
"""Exercise actual process/task cache functions across two Prepare attempts."""

from pathlib import Path
import re
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
utils = (root / "EagleSources/kexploit/utils.m").read_text()
run = (root / "EagleSources/kexploit/darksword.m").read_text()
header = (root / "EagleSources/kexploit/utils.h").read_text()

cache_declarations = re.findall(
    r"^static (?:pid_t|uint64_t) (?:cached_self_pid|cached_self_proc|"
    r"cached_launchd_proc|gSelfProc|gSelfTask) = .*;$",
    utils, re.MULTILINE,
)
assert len(cache_declarations) == 5
assert "void eagle_darksword_reset_process_lookup_cache(void);" in header
ds_run = declaration(run, "int ds_run(void) {")
assert ds_run.index("g_ds_ready = false;") < ds_run.index(
    "eagle_darksword_reset_process_lookup_cache();") < ds_run.index("int result = pe();")

functions = "\n\n".join(declaration(utils, marker) for marker in (
    "uint64_t procbypid(pid_t targetpid) {",
    "uint64_t ourproc(void) {",
    "uint64_t taskbyproc(uint64_t procaddr) {",
    "uint64_t proc_task(uint64_t proc) {",
    "void eagle_darksword_reset_process_lookup_cache(void) {",
    "bool recover_proc_self(uint64_t proc) {",
    "uint64_t proc_self(void) {",
    "uint64_t task_self(void) {",
))

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef int pid_t;
static uint64_t kernel_base = 1;
static uint32_t off_proc_p_pid = 0x28;
static uint32_t off_proc_p_list_le_next = 0x8;
static uint32_t off_proc_p_proc_ro = 0x40;
static uint32_t off_proc_ro_pr_task = 0x18;
static uint64_t launchd_proc = 0x10000;
static uint64_t self_proc = 0x12000;
static int list_reads;
#define utils_log_file(...) ((void)0)
static pid_t getpid(void) { return 42; }
static bool is_kptr(uint64_t value) { return value >= 0x10000; }
static uint64_t S(uint64_t value) { return value; }
static uint64_t kernproc_head(void) { return launchd_proc; }
static uint64_t allproc_head(void) { return launchd_proc; }
static uint64_t procbysock_hardcoded(void) { return 0; }
static uint64_t procbysock(void) { return 0; }
static bool islcruntime(void) { return false; }
static uint32_t ds_kread32(uint64_t address) {
    list_reads++;
    if (address == launchd_proc + off_proc_p_pid) return 1;
    if (address == self_proc + off_proc_p_pid) return 42;
    return 0;
}
static uint64_t ds_kread64(uint64_t address) {
    if (address == launchd_proc + off_proc_p_list_le_next) return self_proc;
    if (address == self_proc + off_proc_p_list_le_next) return 0;
    if (address == self_proc + off_proc_p_proc_ro) return self_proc + 0x1000;
    if (address == self_proc + 0x1000 + off_proc_ro_pr_task) return self_proc + 0x2000;
    return 0;
}

uint64_t procbypid(pid_t targetpid);
uint64_t ourproc(void);
uint64_t taskbyproc(uint64_t procaddr);
uint64_t proc_task(uint64_t proc);
void eagle_darksword_reset_process_lookup_cache(void);
bool recover_proc_self(uint64_t proc);
uint64_t proc_self(void);
uint64_t task_self(void);
/* ACTUAL_CACHE_DECLARATIONS */
/* ACTUAL_FUNCTIONS */

static void require(bool condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}
int main(void) {
    eagle_darksword_reset_process_lookup_cache();
    require(procbypid(1) == 0x10000, "first launchd lookup");
    require(procbypid(42) == 0x12000, "first self lookup");
    require(proc_self() == 0x12000, "first proc_self");
    require(task_self() == 0x14000, "first task_self");

    launchd_proc = 0x20000;
    self_proc = 0x22000;
    list_reads = 0;
    eagle_darksword_reset_process_lookup_cache();
    require(procbypid(1) == 0x20000 && procbypid(42) == 0x22000,
            "second attempt reused old process pointers");
    require(list_reads > 0, "second attempt did not reread process list");
    require(proc_self() == 0x22000 && task_self() == 0x24000,
            "second attempt reused old self task");

    eagle_darksword_reset_process_lookup_cache();
    require(recover_proc_self(0x10000), "recovered path failed new self lookup");
    require(proc_self() == 0x22000 && task_self() == 0x24000,
            "recovered path published old self identity");

    kernel_base = 0;
    eagle_darksword_reset_process_lookup_cache();
    require(procbypid(1) == 0 && proc_self() == 0 && task_self() == 0,
            "missing kernel base reused an old identity");
    puts("PASS: native process and task caches reset across Prepare attempts");
    return 0;
}
'''.replace("/* ACTUAL_CACHE_DECLARATIONS */", "\n".join(cache_declarations)).replace(
    "/* ACTUAL_FUNCTIONS */", functions,
)

with tempfile.TemporaryDirectory(prefix="eagle-proc-cache-") as directory:
    source = Path(directory) / "cache_reset.c"
    binary = Path(directory) / "cache_reset"
    source.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         str(source), "-o", str(binary)],
        check=True, timeout=45,
    )
    subprocess.run([str(binary)], check=True, timeout=45)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
         "-fsyntax-only", str(source)],
        check=True, timeout=45,
    )
