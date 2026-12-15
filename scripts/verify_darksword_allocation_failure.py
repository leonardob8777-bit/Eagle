#!/usr/bin/env python3
"""Exercise ds_run's real allocation failure path without entering the exploit."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/darksword.m")).read_text()
start = source.index("int ds_run(void) {")
opening = source.index("{", start)
depth = 1
end = opening + 1
while depth:
    depth += (source[end] == "{") - (source[end] == "}")
    end += 1
function = source[start:end]

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>

#define PAGE_SZ 0x4000ULL

static bool g_ds_ready;
static double g_max_progress;
static uint64_t our_proc, our_task, kernel_base, kernel_slide;
static uint64_t random_marker, wired_page_marker, target_file_size;
static uint8_t *default_file_content;
static uint64_t off_inpcb_inp_depend6_inp6_icmp6filt;
static uint64_t off_socket_so_usecount, off_socket_so_proto, off_protosw_pr_input;
static bool fail_allocation;
static int native_calls, allocation_calls, reset_calls, native_result;
static double last_progress;

static void pe_log(const char *format, ...) { (void)format; }
static void ds_progresssafe(double value) { last_progress = value; }
static void eagle_darksword_reset_process_lookup_cache(void) { reset_calls++; }
static int pe(void) { native_calls++; return native_result; }
static void *controlled_calloc(size_t count, size_t size) {
    allocation_calls++;
    return fail_allocation ? NULL : calloc(count, size);
}

#define calloc controlled_calloc
/* ACTUAL_FUNCTION */
#undef calloc

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL at line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

int main(void) {
    fail_allocation = true;
    g_ds_ready = true;
    our_proc = our_task = kernel_base = kernel_slide = 0xBAD;
    CHECK(ds_run() != 0);
    CHECK(!g_ds_ready && native_calls == 0 && allocation_calls == 1);
    CHECK(our_proc == 0 && our_task == 0 && kernel_base == 0 && kernel_slide == 0);
    CHECK(reset_calls == 1);
    CHECK(default_file_content == NULL && last_progress == 0.99);

    fail_allocation = false;
    native_result = 0;
    CHECK(ds_run() == 0);
    CHECK(native_calls == 1 && allocation_calls == 2);
    CHECK(reset_calls == 2);
    CHECK(default_file_content == NULL);

    native_result = -7;
    CHECK(ds_run() == -7);
    CHECK(native_calls == 2 && default_file_content == NULL);
    CHECK(reset_calls == 3);
    CHECK(last_progress == 0.99);
    puts("PASS: ds_run allocation failure stops before exploit and successful paths clean up");
    return 0;
}
'''
assert fixture.count("/* ACTUAL_FUNCTION */") == 1
fixture = fixture.replace("/* ACTUAL_FUNCTION */", function)

with tempfile.TemporaryDirectory(prefix="eagle-ds-allocation-") as directory:
    work = Path(directory)
    path = work / "main.c"
    executable = work / "verify"
    path.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", str(path), "-o", str(executable)],
        check=True, timeout=60,
    )
    subprocess.run([str(executable)], check=True, timeout=20)
