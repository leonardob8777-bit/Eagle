#!/usr/bin/env python3
"""Exercise DarkSword's actual C progress callback across two ds_run starts."""

from pathlib import Path
import re
import subprocess
import sys
import tempfile

from verify_eagle_core_module_build import declaration


repo = Path(__file__).resolve().parents[1]
assert len(sys.argv) <= 2, "Usage: verify_darksword_progress_retry.py [darksword.m]"
source_path = Path(sys.argv[1]) if len(sys.argv) == 2 else repo / "EagleSources/kexploit/darksword.m"
source = source_path.read_text()
run = declaration(source, "int ds_run(void) {")
setter = declaration(source, "void ds_set_progress_callback(ds_progress_callback_t callback) {")
progress = declaration(source, "static void ds_progress(double progress) {")
safe = declaration(source, "static inline void ds_progresssafe(double p) {")

start = run.index("eagle_darksword_reset_process_lookup_cache();") + len(
    "eagle_darksword_reset_process_lookup_cache();"
)
end = run.index("random_marker =", start)
attempt_start = "\n".join(
    line for line in run[start:end].splitlines()
    if line.strip() and not line.lstrip().startswith("//")
).strip()
assert re.fullmatch(
    r"(?:g_max_progress = 0\.0;\s*)?ds_progresssafe\(0\.0\);",
    attempt_start,
), "The ds_run progress-start sequence changed"
assert run.index("g_ds_ready = false;") < start < end < run.index("int result = pe();")

# The baseline keeps this variable local to ds_progress; the fixed code makes
# it file-static so ds_run can reset it before the first callback of a retry.
state = "static double g_max_progress = 0.0;\n" if re.search(
    r"^static double g_max_progress = 0\.0;$", source, re.MULTILINE
) else ""

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define PAGE_SZ 0x4000ULL

typedef void (*ds_progress_callback_t)(double progress);
static ds_progress_callback_t g_progress_callback = NULL;
/* ACTUAL_STATE */
/* ACTUAL_SETTER */
/* ACTUAL_PROGRESS */
/* ACTUAL_SAFE */

static bool g_ds_ready;
static uint64_t our_proc, our_task, kernel_base, kernel_slide;
static uint64_t random_marker, wired_page_marker, target_file_size;
static uint32_t off_inpcb_inp_depend6_inp6_icmp6filt, off_socket_so_usecount;
static uint32_t off_socket_so_proto, off_protosw_pr_input;
static uint8_t *default_file_content;
static int pe_calls;
static double observed[16];
static int observed_count;
static void record_progress(double value) {
    if (observed_count >= 16) abort();
    observed[observed_count++] = value;
}
static void eagle_darksword_reset_process_lookup_cache(void) {}
static void pe_log(const char *format, ...) { (void)format; }
static int pe(void) {
    pe_calls++;
    if (pe_calls == 1) {
        ds_progresssafe(0.40);
        ds_progresssafe(0.30);
        ds_progresssafe(0.99);
    } else {
        ds_progresssafe(0.10);
        ds_progresssafe(0.09);
        ds_progresssafe(0.65);
        ds_progresssafe(0.60);
        ds_progresssafe(0.99);
    }
    return 0;
}
/* ACTUAL_DS_RUN */
static void require(bool value, const char *message) {
    if (value) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}

int main(void) {
    ds_set_progress_callback(record_progress);
    require(ds_run() == 0, "first ds_run failed");
    require(observed_count == 3 && observed[0] == 0.0 &&
            observed[1] == 0.40 && observed[2] == 0.99,
            "first attempt did not keep monotonic native progress");

    require(ds_run() == 0, "second ds_run failed");
    require(observed_count >= 4 && observed[3] == 0.0,
            "second ds_run start did not emit progress reset");
    require(observed_count == 7 && observed[4] == 0.10 &&
            observed[5] == 0.65 && observed[6] == 0.99,
            "retry did not emit monotonic native progress");
    puts("PASS: actual DarkSword C callback resets between attempts and stays monotonic within each");
    return 0;
}
'''
for marker, body in (
    ("/* ACTUAL_STATE */", state),
    ("/* ACTUAL_SETTER */", setter),
    ("/* ACTUAL_PROGRESS */", progress),
    ("/* ACTUAL_SAFE */", safe),
    ("/* ACTUAL_DS_RUN */", run),
):
    assert fixture.count(marker) == 1
    fixture = fixture.replace(marker, body)

with tempfile.TemporaryDirectory(prefix="eagle-ds-progress-retry-") as folder:
    cfile = Path(folder) / "progress_retry.c"
    binary = Path(folder) / "progress_retry"
    cfile.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         str(cfile), "-o", str(binary)],
        check=True, timeout=45,
    )
    subprocess.run([str(binary)], check=True, timeout=30)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
         "-fsyntax-only", str(cfile)],
        check=True, timeout=45,
    )
