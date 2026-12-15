#!/usr/bin/env python3
"""Run the real ds_run body through retry and failed-identity fixtures."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/darksword.m")).read_text()
run = declaration(source, "int ds_run(void) {")
adapter = (root / app_source_path(
    "EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift"
)).read_text()
assert "ds_get_our_proc() != 0" in adapter
assert "ds_get_our_task() != 0" in adapter
assert "ds_get_kernel_base() != 0" in adapter

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define PAGE_SZ 0x4000
#define pe_log(...) ((void)0)

static bool g_ds_ready;
static double g_max_progress;
static uint64_t our_proc, our_task, kernel_base, kernel_slide;
static uint64_t random_marker, wired_page_marker, target_file_size;
static char *default_file_content;
static int control_socket, rw_socket;
static int mode, pe_calls;
static bool allocation_fails;

static void ds_progresssafe(double progress) { (void)progress; }
// Process cache behavior is exercised by verify_darksword_process_cache_reset.
static void eagle_darksword_reset_process_lookup_cache(void) {}
static void *test_calloc(size_t count, size_t size) {
    return allocation_fails ? NULL : calloc(count, size);
}
static int pe(void) {
    pe_calls++;
    if (mode == 0) return -1;
    g_ds_ready = true;
    if (mode == 2) {
        our_proc = 0x1111;
        our_task = 0x2222;
        kernel_base = 0x3333;
        kernel_slide = 0x4444;
    }
    return 0;
}

#define calloc test_calloc
/* ACTUAL_DS_RUN */
#undef calloc

static void require(bool condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}
static void old_state(void) {
    g_ds_ready = true;
    our_proc = 0xAAAA;
    our_task = 0xBBBB;
    kernel_base = 0xCCCC;
    kernel_slide = 0xDDDD;
    control_socket = 11;
    rw_socket = 12;
    pe_calls = 0;
}
static void require_cleared(void) {
    require(our_proc == 0 && our_task == 0 && kernel_base == 0 &&
            kernel_slide == 0, "old validation identity survived retry");
    require(control_socket == 11 && rw_socket == 12,
            "retry changed the existing socket lifetime");
    require(default_file_content == NULL, "temporary content leaked");
}

int main(void) {
    old_state();
    allocation_fails = true;
    require(ds_run() == -1 && pe_calls == 0, "OOM entered native exploit");
    require(!g_ds_ready, "OOM left readiness true");
    require_cleared();

    old_state();
    allocation_fails = false;
    mode = 0;
    require(ds_run() == -1 && pe_calls == 1, "native failure returned success");
    require(!g_ds_ready, "native failure left readiness true");
    require_cleared();

    old_state();
    mode = 1;
    require(ds_run() == 0 && pe_calls == 1, "partial identity fixture failed");
    require_cleared();

    old_state();
    mode = 2;
    require(ds_run() == 0 && pe_calls == 1 && g_ds_ready,
            "new native identity fixture failed");
    require(our_proc == 0x1111 && our_task == 0x2222 &&
            kernel_base == 0x3333 && kernel_slide == 0x4444,
            "new validation identity was lost");
    require(default_file_content == NULL, "success leaked temporary content");
    puts("PASS: ds_run clears old validation identity before OOM, failure and retry");
    return 0;
}
'''.replace("/* ACTUAL_DS_RUN */", run)

with tempfile.TemporaryDirectory(prefix="eagle-ds-validation-") as directory:
    program = Path(directory) / "ds_validation.c"
    binary = Path(directory) / "ds_validation"
    program.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         str(program), "-o", str(binary)],
        check=True, timeout=45,
    )
    subprocess.run([str(binary)], check=True, timeout=45)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
         "-fsyntax-only", str(program)],
        check=True, timeout=45,
    )
