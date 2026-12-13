#!/usr/bin/env python3
"""Exercise the production VFS init/readiness code across two Prepare attempts.

Only VFS state transitions are extracted. Kernel reads, vnode writes and the
exploit are replaced by controlled, in-memory inputs; no device is touched.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/pe/vfs.m")).read_text()


def function(marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    index = opening + 1
    while depth:
        depth += (source[index] == "{") - (source[index] == "}")
        index += 1
    return source[start:index]


state_start = source.index("static bool g_ready = false;")
state_end = source.index("static uint64_t g_ncache_vp_off = ONC_VP;") + len(
    "static uint64_t g_ncache_vp_off = ONC_VP;"
)
state = source[state_start:state_end]
code = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define ONC_NAME 0x58
#define ONC_VP 0x48

/* ACTUAL_STATE */
/* ACTUAL_POINTER_CHECK */

static uint64_t fake_proc;
static uint64_t fake_task;
static uint64_t fake_scan_proc;
static uint64_t fake_rootvnode;
static bool fake_scan_success;
static bool fake_ncache_success;

static void klog(const char *format, ...) { (void)format; }
static void vfs_progress(double value) { (void)value; }
static uint64_t vfs_effective_proc(void) { return fake_proc; }
static uint64_t vfs_effective_task(uint64_t proc) { (void)proc; return fake_task; }
static int vfs_findprocs(void) {
    if (!fake_scan_success) return -1;
    g_our_proc = fake_scan_proc;
    g_launchd_proc = 0xfffffe0000003000ULL;
    return 0;
}
static uint64_t getrootvnode(void) { return fake_rootvnode; }
static int verifyncache(void) {
    if (!fake_ncache_success) return -1;
    g_ncache_ok = true;
    g_ncache_name_off = 0x88;
    g_ncache_vp_off = 0x50;
    return 0;
}

/* ACTUAL_READINESS */
/* ACTUAL_INIT */

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL at line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

int main(void) {
    /* First attempt succeeds through the existing fallback lookup. */
    fake_scan_success = true;
    fake_scan_proc = 0xfffffe0000001000ULL;
    fake_rootvnode = 0xfffffe0000002000ULL;
    fake_ncache_success = true;
    CHECK(vfs_init() == 0 && vfs_isready());
    CHECK(g_ncache_ok && g_rootvnode == fake_rootvnode);
    CHECK(g_our_proc == fake_scan_proc && g_ncache_name_off == 0x88);

    /* Simulate an older discovery value before a second Prepare attempt. */
    g_heap_prefix = 0x1234000000000000ULL;
    fake_scan_success = false;
    fake_rootvnode = 0;
    fake_ncache_success = false;
    CHECK(vfs_init() == 0 && !vfs_isready());
    CHECK(!g_ncache_ok && g_rootvnode == 0 && g_our_proc == 0);
    CHECK(g_launchd_proc == 0);
    CHECK(g_heap_prefix == 0xFFFFFE0000000000ULL);
    CHECK(g_ncache_name_off == ONC_NAME && g_ncache_vp_off == ONC_VP);

    /* Preserve the existing overwrite-ready meaning when root vnode is absent. */
    fake_proc = 0xfffffe0000004000ULL;
    fake_task = 0xfffffe0000005000ULL;
    CHECK(vfs_init() == 0 && vfs_isready());
    CHECK(!g_ncache_ok && g_rootvnode == 0);

    /* A later namecache failure cannot retain listing readiness. */
    fake_rootvnode = 0xfffffe0000006000ULL;
    CHECK(vfs_init() == 0 && vfs_isready());
    CHECK(!g_ncache_ok && g_rootvnode == fake_rootvnode);

    puts("PASS: production VFS init clears stale state; overwrite readiness preserved");
    return 0;
}
'''

for marker, replacement in (
    ("/* ACTUAL_STATE */", state),
    ("/* ACTUAL_POINTER_CHECK */", function("static inline bool isheappointer(")),
    ("/* ACTUAL_READINESS */", function("bool vfs_isready(void)")),
    ("/* ACTUAL_INIT */", function("int vfs_init(void)")),
):
    assert code.count(marker) == 1, marker
    code = code.replace(marker, replacement)

with tempfile.TemporaryDirectory(prefix="eagle-vfs-prepare-reset-") as directory:
    path = Path(directory)
    fixture = path / "main.c"
    executable = path / "verify"
    fixture.write_text(code)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", str(fixture), "-o", str(executable)],
        check=True, timeout=60,
    )
    subprocess.run([str(executable)], check=True, timeout=20)
