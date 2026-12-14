#!/usr/bin/env python3
"""Exercise the real vnode redirect lookup with invalid vnode sentinels."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/pe/vnode.m")).read_text()
function = declaration(source, "bool vn_fileredirect(const char *to, const char *from, uint64_t* orig_to_vnode, uint64_t* orig_to_v_data) {")

fixture = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static const uint64_t off_vnode_v_data = 0x20;
static uint32_t off_filedesc_fd_cdir = 0x48;
static uint32_t off_vnode_v_ncchildren_tqh_first = 0x38;
static uint32_t off_vnode_v_name = 0x40;
static uint64_t directTo, directFrom, dirTo, dirFrom, childTo, childFrom;
static int openCalls, directoryCalls, childCalls, readCalls, writeCalls;

static uint64_t vnodebyopen(const char *path) {
    openCalls++;
    if (strcmp(path, "/to/file") == 0) return directTo;
    assert(strcmp(path, "/from/file") == 0);
    return directFrom;
}
static uint64_t vnodebychdir(const char *path) {
    directoryCalls++;
    if (strcmp(path, "/to") == 0) return dirTo;
    assert(strcmp(path, "/from") == 0);
    return dirFrom;
}
static uint64_t vn_childvnode(uint64_t parent, const char *name,
                              uint64_t blacklist) {
    assert(blacklist == 0 && strcmp(name, "file") == 0);
    childCalls++;
    if (parent == 0x1100) return childTo;
    assert(parent == 0x2200);
    return childFrom;
}
static uint64_t ds_kread64(uint64_t address) {
    readCalls++;
    if (address == 0x1000 + off_vnode_v_data) return 0x1111;
    assert(address == 0x2000 + off_vnode_v_data);
    return 0x2222;
}
static void ds_kwrite64(uint64_t address, uint64_t value) {
    assert(address == 0x1000 + off_vnode_v_data && value == 0x2222);
    writeCalls++;
}

/* ACTUAL_FUNCTION */

static void reset(void) {
    directTo = 0x1000; directFrom = 0x2000;
    dirTo = 0x1100; dirFrom = 0x2200;
    childTo = 0x1000; childFrom = 0x2000;
    off_filedesc_fd_cdir = 0x48;
    off_vnode_v_ncchildren_tqh_first = 0x38;
    off_vnode_v_name = 0x40;
    openCalls = directoryCalls = childCalls = readCalls = writeCalls = 0;
}
static void rejected_before_io(void) {
    uint64_t vnode = 99, data = 99;
    assert(!vn_fileredirect("/to/file", "/from/file", &vnode, &data));
    assert(vnode == 0 && data == 0);
    assert(readCalls == 0 && writeCalls == 0);
}

int main(void) {
    @autoreleasepool {
        uint64_t vnode = 0, data = 0;
        reset();
        assert(vn_fileredirect("/to/file", "/from/file", &vnode, &data));
        assert(vnode == 0x1000 && data == 0x1111);
        assert(openCalls == 2 && directoryCalls == 0 && childCalls == 0);
        assert(readCalls == 2 && writeCalls == 1);

        reset(); off_filedesc_fd_cdir = 0;
        off_vnode_v_ncchildren_tqh_first = 0; off_vnode_v_name = 0;
        assert(vn_fileredirect("/to/file", "/from/file", &vnode, &data));
        assert(readCalls == 2 && writeCalls == 1 && directoryCalls == 0);

        reset(); directTo = UINT64_MAX; off_filedesc_fd_cdir = 0;
        rejected_before_io();
        assert(openCalls == 1 && directoryCalls == 0 && childCalls == 0);

        reset(); directFrom = UINT64_MAX; off_filedesc_fd_cdir = 0;
        rejected_before_io();
        assert(openCalls == 2 && directoryCalls == 0 && childCalls == 0);

        reset(); directTo = UINT64_MAX; off_vnode_v_ncchildren_tqh_first = 0;
        rejected_before_io();
        assert(openCalls == 1 && directoryCalls == 0 && childCalls == 0);

        reset(); directFrom = UINT64_MAX; off_vnode_v_name = 0;
        rejected_before_io();
        assert(openCalls == 2 && directoryCalls == 0 && childCalls == 0);

        reset(); directTo = UINT64_MAX; dirTo = UINT64_MAX;
        rejected_before_io();
        assert(openCalls == 1 && directoryCalls == 1 && childCalls == 0);

        reset(); directTo = 0; dirTo = 0;
        rejected_before_io();
        assert(openCalls == 1 && directoryCalls == 1 && childCalls == 0);

        reset(); directTo = UINT64_MAX; childTo = UINT64_MAX;
        rejected_before_io();
        assert(openCalls == 1 && childCalls == 1);

        reset(); directTo = 0; childTo = 0;
        rejected_before_io();
        assert(openCalls == 1 && childCalls == 1);

        reset(); directFrom = UINT64_MAX; dirFrom = UINT64_MAX;
        rejected_before_io();
        assert(openCalls == 2 && directoryCalls == 1 && childCalls == 0);

        reset(); directFrom = 0; dirFrom = 0;
        rejected_before_io();
        assert(openCalls == 2 && directoryCalls == 1 && childCalls == 0);

        reset(); directFrom = UINT64_MAX; childFrom = UINT64_MAX;
        rejected_before_io();
        assert(openCalls == 2 && childCalls == 1);

        reset(); directFrom = 0; childFrom = 0;
        rejected_before_io();
        assert(openCalls == 2 && childCalls == 1);

        reset(); directTo = UINT64_MAX; directFrom = UINT64_MAX;
        assert(vn_fileredirect("/to/file", "/from/file", &vnode, &data));
        assert(vnode == 0x1000 && data == 0x1111);
        assert(directoryCalls == 2 && childCalls == 2);
        assert(readCalls == 2 && writeCalls == 1);

        reset();
        assert(!vn_fileredirect(NULL, "/from/file", &vnode, &data));
        assert(openCalls == 0 && readCalls == 0 && writeCalls == 0);
        puts("PASS: vnode redirect rejects null/invalid lookup before kernel I/O and preserves valid lookup");
    }
    return 0;
}
'''

fixture = fixture.replace("/* ACTUAL_FUNCTION */", function)
with tempfile.TemporaryDirectory(prefix="eagle-vnode-lookup-") as directory:
    source_file = Path(directory) / "verify.m"
    binary = Path(directory) / "verify"
    source_file.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(source_file), "-o", str(binary)],
        check=True, timeout=60,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
