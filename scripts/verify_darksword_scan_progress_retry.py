#!/usr/bin/env python3
"""Exercise the actual DarkSword scan progress block on repeated searches."""

from pathlib import Path
import re
import subprocess
import sys
import tempfile

from verify_eagle_core_module_build import declaration


repo = Path(__file__).resolve().parents[1]
assert len(sys.argv) <= 2, "Usage: verify_darksword_scan_progress_retry.py [darksword.m]"
source_path = Path(sys.argv[1]) if len(sys.argv) == 2 else repo / "EagleSources/kexploit/darksword.m"
source = source_path.read_text()
scan = declaration(source, "static int64_t find_and_corrupt_socket(")
setter = declaration(source, "void ds_set_progress_callback(ds_progress_callback_t callback) {")
progress = declaration(source, "static void ds_progress(double progress) {")
safe = declaration(source, "static inline void ds_progresssafe(double p) {")

matched = scan.index("const char *matched_marker = NULL;") + len("const char *matched_marker = NULL;")
loop = scan.index("for (uint64_t search_start_idx = 0; search_start_idx < oob_size;)", matched)
preloop = scan[matched:loop].strip()
assert preloop in ("", "uint64_t last_progress_step = 0;"), "Scan progress state moved unexpectedly"
start = scan.index("// ---- progress 0.51", loop)
end = scan.index("void *best_found = NULL;", start)
block = scan[start:end].strip()
assert "ds_progresssafe(stage_progress);" in block
assert "if (progress_bucket > last_progress_step)" in block
assert "uint64_t steps_total = oob_size / 0x400;" in block
assert re.search(r"static uint64_t last_progress_step = 0;", block) or preloop, (
    "Scan lost its monotonic bucket"
)
state = "static double g_max_progress = 0.0;\n" if re.search(
    r"^static double g_max_progress = 0\.0;$", source, re.MULTILINE
) else ""

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef void (*ds_progress_callback_t)(double progress);
static ds_progress_callback_t g_progress_callback = NULL;
/* ACTUAL_STATE */
/* ACTUAL_SETTER */
/* ACTUAL_PROGRESS */
/* ACTUAL_SAFE */

static double observed[16];
static int observed_count;
static void record_progress(double value) {
    if (observed_count >= 16) abort();
    observed[observed_count++] = value;
}
static void scan_progress(void) {
    uint64_t oob_size = 0x4000;
    /* ACTUAL_PRELOOP */
    const uint64_t offsets[] = {0, 0x400, 0x800, 0x400};
    for (size_t i = 0; i < 4; i++) {
        uint64_t search_start_idx = offsets[i];
        /* ACTUAL_BLOCK */
    }
}
static void require(bool value, const char *message) {
    if (value) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}
int main(void) {
    ds_set_progress_callback(record_progress);
    scan_progress();
    require(observed_count == 3 && observed[0] == 0.51 &&
            observed[1] == 0.515 && observed[2] == 0.52,
            "first scan did not emit monotonic bucket progress");

    // ds_run resets the upper attempt filter before the next native scan.
    g_max_progress = 0.0;
    observed_count = 0;
    scan_progress();
    require(observed_count == 3 && observed[0] == 0.51 &&
            observed[1] == 0.515 && observed[2] == 0.52,
            "retry scan inherited its previous invocation's bucket");
    puts("PASS: actual DarkSword scan block emits monotonic progress on both attempts");
    return 0;
}
'''
for marker, body in (
    ("/* ACTUAL_STATE */", state),
    ("/* ACTUAL_SETTER */", setter),
    ("/* ACTUAL_PROGRESS */", progress),
    ("/* ACTUAL_SAFE */", safe),
    ("/* ACTUAL_PRELOOP */", preloop),
    ("/* ACTUAL_BLOCK */", block),
):
    assert fixture.count(marker) == 1
    fixture = fixture.replace(marker, body)

with tempfile.TemporaryDirectory(prefix="eagle-ds-scan-progress-") as folder:
    cfile = Path(folder) / "scan_progress.c"
    binary = Path(folder) / "scan_progress"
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
