#!/usr/bin/env python3
"""Exercise the real native VFS overwrite preflight without kernel access."""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/pe/vfs.m"


def extract_function(source: str) -> str:
    start = source.index("int vfs_overwritefile(const char *to, const char *from) {")
    depth = 0
    for index in range(source.index("{", start), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError("vfs_overwritefile body was not closed")


def main() -> None:
    original = extract_function(SOURCE.read_text())
    assert original.count("O_NONBLOCK | O_CLOEXEC") == 2
    assert original.count("fstat(") == 2
    assert "S_ISREG(to_info.st_mode)" in original
    assert "S_ISREG(from_info.st_mode)" in original

    fixture = r'''
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static bool g_ready = true;
static int gettask_calls = 0;
static void klog(const char *format, ...) { (void)format; }
static uint64_t gettask(void) { gettask_calls++; return 0; }
static uint64_t findvmmap(uint64_t task) { (void)task; return 0; }
static uint64_t findvmmapentry(uint64_t map, uint64_t address) {
    (void)map; (void)address; return 0;
}
static void patchentryprot(uint64_t entry, int prot, int maxprot) {
    (void)entry; (void)prot; (void)maxprot;
}

/* ACTUAL_FUNCTION */

static void name(char *out, size_t cap, const char *root, const char *leaf) {
    int count = snprintf(out, cap, "%s/%s", root, leaf);
    assert(count > 0 && (size_t)count < cap);
}

static void put(const char *path, const char *text) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert(fd >= 0);
    size_t length = strlen(text);
    assert(write(fd, text, length) == (ssize_t)length);
    assert(close(fd) == 0);
}

int main(int argc, char **argv) {
    assert(argc == 2);
    char target[1024], source[1024], fifo[1024], empty[1024], directory[1024], large[1024];
    name(target, sizeof(target), argv[1], "target");
    name(source, sizeof(source), argv[1], "source");
    name(fifo, sizeof(fifo), argv[1], "fifo");
    name(empty, sizeof(empty), argv[1], "empty");
    name(directory, sizeof(directory), argv[1], "directory");
    name(large, sizeof(large), argv[1], "large");
    put(target, "ABCD");
    put(source, "XY");
    put(empty, "");
    put(large, "12345678");
    assert(mkfifo(fifo, 0600) == 0);
    assert(mkdir(directory, 0700) == 0);

    // A regular target and source pass preflight. The stub stops before any
    // kernel protection patch or write, so the fixture only claims preflight.
    assert(vfs_overwritefile(target, source) == -1);
    assert(gettask_calls == 1);
    assert(vfs_overwritefile(fifo, source) == -1);
    assert(vfs_overwritefile(target, fifo) == -1);
    assert(vfs_overwritefile(directory, source) == -1);
    assert(vfs_overwritefile(target, directory) == -1);
    assert(vfs_overwritefile(empty, source) == -1);
    assert(vfs_overwritefile(target, empty) == -1);
    assert(vfs_overwritefile(target, large) == -1);
    assert(vfs_overwritefile(NULL, source) == -1);
    assert(vfs_overwritefile(target, NULL) == -1);
    assert(gettask_calls == 1);
    puts("PASS: regular files pass preflight; FIFO, directory, empty, oversized and missing paths fail before mmap");
    return 0;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-vfs-overwrite-") as directory:
        test = Path(directory) / "preflight.c"
        test.write_text(fixture.replace("/* ACTUAL_FUNCTION */", original))
        executable = Path(directory) / "preflight"
        subprocess.run(
            ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
             str(test), "-o", str(executable)],
            cwd=ROOT, check=True, timeout=60,
        )
        subprocess.run([str(executable), directory], cwd=ROOT, check=True, timeout=10)


if __name__ == "__main__":
    main()
