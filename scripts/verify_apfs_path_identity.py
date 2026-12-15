#!/usr/bin/env python3
"""Run the production APFS path functions against host files and fake KRW."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
APFS = app_source_path("kexploit/pe/apfs.m")
BASE = subprocess.check_output(["git", "show", f"0a75ff8a:{APFS}"], cwd=ROOT, text=True)
CURRENT = (ROOT / APFS).read_text()

HARNESS = r'''
#include "apfs.h"
#include <assert.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

uint32_t off_proc_p_fd = 8;
uint32_t off_filedesc_fd_ofiles = 16;
uint32_t off_fileproc_fp_glob = 24;
uint32_t off_fileglob_fg_data = 32;
uint32_t off_vnode_v_data = 40;

static char selected[PATH_MAX];
static char replacement[PATH_MAX];
static char moved[PATH_MAX];
static bool swap_on_write;
static bool swap_symlink;
static bool zero_vnode;
static bool zero_fsnode;
static bool simulate_mode_mutation;
static int swaps;
static int kernel_writes;
static uint16_t written_mode;

uint64_t ds_get_our_proc(void) { return 0x1000; }
bool islcruntime(void) { return false; }
uint64_t ourproc(void) { return 0; }
uint64_t ds_kread64(uint64_t address) {
    if (address == 0x1000 + off_proc_p_fd + off_filedesc_fd_ofiles) return 0x2000;
    if (address >= 0x2000 && address < 0x3000) return 0x3000;
    if (address == 0x3000 + off_fileproc_fp_glob) return 0x4000;
    if (address == 0x4000 + off_fileglob_fg_data) return zero_vnode ? 0 : 0x5000;
    if (address == 0x5000 + off_vnode_v_data) return zero_fsnode ? 0 : 0x6000;
    return 0;
}
uint32_t ds_kread32(uint64_t address) { (void)address; return 0; }
uint16_t ds_kread16(uint64_t address) { (void)address; return 0; }
void fixture_sync(void) {}

static void swap_path_once(void) {
    if (!swap_on_write || swaps != 0) return;
    if (swap_symlink) {
        assert(unlink(selected) == 0);
        assert(symlink(moved, selected) == 0);
    } else {
        assert(rename(selected, moved) == 0);
        assert(rename(replacement, selected) == 0);
    }
    swaps++;
}
void ds_kwrite32(uint64_t address, uint32_t value) {
    assert(address >= 0x6000 && value <= UINT32_MAX);
    kernel_writes++;
    swap_path_once();
}
void ds_kwrite16(uint64_t address, uint16_t value) {
    assert(address >= 0x6000 && value <= UINT16_MAX);
    kernel_writes++;
    written_mode = value;
    if (simulate_mode_mutation) assert(chmod(selected, value & 07777) == 0);
    swap_path_once();
}

static void create_regular(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0644);
    assert(fd >= 0);
    assert(write(fd, "eagle", 5) == 5);
    assert(close(fd) == 0);
}

int main(int argc, char **argv) {
    assert(argc == 3);
    const char *scenario = argv[1];
    const char *root = argv[2];
    assert(snprintf(selected, sizeof(selected), "%s/selected", root) > 0);
    assert(snprintf(replacement, sizeof(replacement), "%s/replacement", root) > 0);
    assert(snprintf(moved, sizeof(moved), "%s/moved", root) > 0);

    if (strcmp(scenario, "fifo") == 0) {
        assert(mkfifo(selected, 0600) == 0);
        printf("RESULT:%d\n", apfs_own(selected, 501, 501));
        return 0;
    }
    if (strcmp(scenario, "directory") == 0 || strcmp(scenario, "chmod-directory") == 0) {
        assert(mkdir(selected, 0700) == 0);
    } else if (strcmp(scenario, "symlink") == 0 || strcmp(scenario, "swap-symlink") == 0) {
        create_regular(replacement);
        if (strcmp(scenario, "swap-symlink") == 0) {
            create_regular(moved);
            swap_symlink = true;
        }
        assert(symlink(replacement, selected) == 0);
    } else {
        create_regular(selected);
        if (strncmp(scenario, "swap-", 5) == 0) create_regular(replacement);
    }

    struct stat before;
    assert(stat(selected, &before) == 0);
    if (strncmp(scenario, "swap-", 5) == 0) swap_on_write = true;
    if (strcmp(scenario, "zero-vnode-owner") == 0) zero_vnode = true;
    if (strcmp(scenario, "zero-fsnode-mode") == 0) zero_fsnode = true;
    if (strncmp(scenario, "chmod-", 6) == 0) simulate_mode_mutation = true;
    int result;
    if (simulate_mode_mutation) {
        mode_t requested = strcmp(scenario, "chmod-wrong-type") == 0
            ? (S_IFDIR | 0755) : 0755;
        result = apfs_mod(selected, requested);
    } else if (strcmp(scenario, "swap-mode") == 0 || strcmp(scenario, "mode") == 0) {
        result = apfs_mod(selected, before.st_mode);
    } else {
        result = apfs_own(selected, before.st_uid, before.st_gid);
    }
    if (swap_on_write) {
        struct stat changed, old;
        assert(swaps == 1 && stat(selected, &changed) == 0 && stat(moved, &old) == 0);
        assert(changed.st_ino != before.st_ino);
        if (swap_symlink) assert(changed.st_ino == old.st_ino);
        else assert(old.st_ino == before.st_ino);
    }
    if (zero_vnode || zero_fsnode) assert(result == -1 && kernel_writes == 0);
    printf("WRITES:%d\nMODE_WRITE:%u\nRESULT:%d\n", kernel_writes, written_mode, result);
    return 0;
}
'''


def compile_binary(source: str, work: Path, label: str) -> Path:
    apfs = work / f"{label}-apfs.m"
    apfs.write_text(source)
    fixture = work / "fixture.c"
    fixture.write_text(HARNESS)
    binary = work / label
    subprocess.run([
        "xcrun", "clang", "-std=gnu11", "-Dsync=fixture_sync",
        "-I", str(ROOT / app_source_path("kexploit")),
        "-I", str(ROOT / app_source_path("kexploit/pe")),
        str(apfs), str(fixture), "-framework", "Foundation", "-o", str(binary),
    ], check=True, timeout=55)
    return binary


def run_case(binary: Path, scenario: str, work: Path, timeout=5) -> str:
    directory = work / f"{binary.name}-{scenario}"
    directory.mkdir()
    completed = subprocess.run(
        [str(binary), scenario, str(directory)], capture_output=True, text=True, timeout=timeout, check=True
    )
    return completed.stdout


def result(binary: Path, scenario: str, work: Path, timeout=5) -> int:
    output = run_case(binary, scenario, work, timeout)
    marker = "RESULT:"
    assert marker in output, output
    return int(output.split(marker)[-1].strip())


def mode_result(binary: Path, scenario: str, work: Path) -> tuple[int, int, int]:
    output = run_case(binary, scenario, work)
    fields = {}
    for line in output.splitlines():
        for marker in ("WRITES", "MODE_WRITE", "RESULT"):
            if line.startswith(marker + ":"):
                fields[marker] = int(line.split(":", 1)[1])
    return (fields["RESULT"], fields["WRITES"], fields["MODE_WRITE"])


with tempfile.TemporaryDirectory(prefix="eagle-apfs-path-identity-") as temporary:
    work = Path(temporary)
    baseline = compile_binary(BASE, work, "baseline")
    current = compile_binary(CURRENT, work, "current")
    try:
        result(baseline, "fifo", work, timeout=1)
        raise AssertionError("Baseline FIFO did not block")
    except subprocess.TimeoutExpired:
        print("RED baseline: FIFO read-only open blocked without a writer")
    assert result(baseline, "swap-owner", work) == 0
    assert result(baseline, "swap-mode", work) == 0
    assert result(baseline, "swap-symlink", work) == 0
    print("RED baseline: replacement path and retargeted symlink falsely passed readback")

    assert result(current, "fifo", work, timeout=1) == -1
    assert result(current, "swap-owner", work) == -1
    assert result(current, "swap-mode", work) == -1
    assert result(current, "swap-symlink", work) == -1
    assert result(current, "zero-vnode-owner", work) == -1
    assert result(current, "zero-fsnode-mode", work) == -1
    for scenario in ("regular", "directory", "symlink", "mode"):
        assert result(current, scenario, work) == 0, scenario
    print("GREEN: FIFO and zero kernel pointers rejected; replaced paths and retargeted symlink rejected; regular, directory and stable symlink preserved")

    assert mode_result(baseline, "chmod-file", work) == (-1, 1, 0o755)
    assert mode_result(baseline, "chmod-directory", work) == (-1, 1, 0o755)
    print("RED baseline: permission-only Chmod wrote a mode without file type, then reported failure")
    assert mode_result(current, "chmod-file", work) == (0, 1, 0o100755)
    assert mode_result(current, "chmod-directory", work) == (0, 1, 0o40755)
    assert mode_result(current, "chmod-wrong-type", work)[0:2] == (-1, 0)
    print("GREEN: Chmod preserves regular/directory type and rejects an explicit mismatched type")
