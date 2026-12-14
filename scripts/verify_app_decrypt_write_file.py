#!/usr/bin/env python3
"""Run the production decrypt writer against real paths and injected I/O faults."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/decrypt.m")).read_text()
writer = declaration(source, "static int write_file(const char *path, uint8_t *data, uint64_t size) {")
assert "O_NOFOLLOW" in writer and "O_TRUNC" not in writer.split("int fd = open(", 1)[1]
assert writer.index("fstat(fd, &target)") < writer.index("ftruncate(fd, 0)")
assert "target.st_nlink != 1" in writer and "S_ISREG(target.st_mode)" in writer
assert "fsync(fd)" in writer and "close(fd)" in writer

fixture = r'''
#define _DARWIN_C_SOURCE 1
#include <assert.h>
#include <errno.h>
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

typedef enum {
    FaultNone, FaultFstat, FaultTruncate, FaultWrite, FaultWriteEINTR,
    FaultWritePartial, FaultSync, FaultSyncEINTR, FaultClose
} Fault;
static Fault fault;
static int open_calls, stat_calls, truncate_calls, write_calls, sync_calls, close_calls, logs;

static void logmsg(const char *message) { (void)message; logs++; }

static int fixture_open(const char *path, int flags, mode_t mode) {
    open_calls++;
    assert((flags & O_NOFOLLOW) && (flags & O_CLOEXEC) && (flags & O_NONBLOCK));
    assert((flags & O_TRUNC) == 0);
    return open(path, flags, mode);
}
static int fixture_fstat(int fd, struct stat *st) {
    stat_calls++;
    if (fault == FaultFstat) { errno = EIO; return -1; }
    return fstat(fd, st);
}
static int fixture_ftruncate(int fd, off_t length) {
    truncate_calls++;
    assert(length == 0);
    if (fault == FaultTruncate) { errno = EIO; return -1; }
    return ftruncate(fd, length);
}
static ssize_t fixture_write(int fd, const void *data, size_t length) {
    write_calls++;
    if (fault == FaultWrite) { errno = EIO; return -1; }
    if (fault == FaultWriteEINTR && write_calls == 1) { errno = EINTR; return -1; }
    if (fault == FaultWritePartial && write_calls == 1) return write(fd, data, 1);
    return write(fd, data, length);
}
static int fixture_fsync(int fd) {
    sync_calls++;
    if (fault == FaultSync) { errno = EIO; return -1; }
    if (fault == FaultSyncEINTR && sync_calls == 1) { errno = EINTR; return -1; }
    return fsync(fd);
}
static int fixture_close(int fd) {
    close_calls++;
    int result = close(fd);
    if (fault == FaultClose) { errno = EIO; return -1; }
    return result;
}

#define open fixture_open
#define fstat fixture_fstat
#define ftruncate fixture_ftruncate
#define write fixture_write
#define fsync fixture_fsync
#define close fixture_close
/* ACTUAL_WRITER */
#undef open
#undef fstat
#undef ftruncate
#undef write
#undef fsync
#undef close

static void reset(Fault next) {
    fault = next;
    open_calls = stat_calls = truncate_calls = write_calls = sync_calls = close_calls = logs = 0;
}

static void path_join(char out[PATH_MAX], const char *root, const char *name) {
    int length = snprintf(out, PATH_MAX, "%s/%s", root, name);
    assert(length > 0 && length < PATH_MAX);
}

static void put_file(const char *path, const char *content) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    assert(fd >= 0);
    size_t size = strlen(content);
    assert(write(fd, content, size) == (ssize_t)size);
    assert(close(fd) == 0);
}

static void expect_file(const char *path, const char *expected) {
    int fd = open(path, O_RDONLY);
    assert(fd >= 0);
    char buffer[64] = {0};
    ssize_t length = read(fd, buffer, sizeof(buffer));
    assert(length == (ssize_t)strlen(expected));
    assert(memcmp(buffer, expected, (size_t)length) == 0);
    assert(close(fd) == 0);
}

int main(void) {
    char root[] = "/tmp/eagle-decrypt-write-XXXXXX";
    assert(mkdtemp(root));
    char output[PATH_MAX], fresh[PATH_MAX], victim[PATH_MAX];
    char symlink_path[PATH_MAX], hardlink_path[PATH_MAX], fifo_path[PATH_MAX];
    path_join(output, root, "output");
    path_join(fresh, root, "fresh");
    path_join(victim, root, "victim");
    path_join(symlink_path, root, "symlink");
    path_join(hardlink_path, root, "hardlink");
    path_join(fifo_path, root, "fifo");
    uint8_t payload[] = {'N', 'E', 'W'};

    put_file(output, "LONG ORIGINAL");
    assert(chmod(output, 0755) == 0);
    reset(FaultNone);
    assert(write_file(output, payload, sizeof(payload)) == 0);
    expect_file(output, "NEW");
    struct stat normal = {0};
    assert(stat(output, &normal) == 0 && (normal.st_mode & 0777) == 0755);
    assert(open_calls == 1 && stat_calls == 1 && truncate_calls == 1 &&
           write_calls == 1 && sync_calls == 1 && close_calls == 1);
    reset(FaultNone);
    mode_t previous_umask = umask(022);
    assert(write_file(fresh, payload, sizeof(payload)) == 0);
    umask(previous_umask);
    expect_file(fresh, "NEW");
    assert(stat(fresh, &normal) == 0 && (normal.st_mode & 0777) == 0644);
    reset(FaultNone);
    assert(write_file(fresh, NULL, 0) == 0);
    expect_file(fresh, "");
    assert(write_calls == 0 && sync_calls == 1);

    put_file(victim, "VICTIM");
    assert(symlink(victim, symlink_path) == 0);
    reset(FaultNone);
    assert(write_file(symlink_path, payload, sizeof(payload)) == -1);
    expect_file(victim, "VICTIM");
    assert(truncate_calls == 0 && write_calls == 0);

    assert(link(victim, hardlink_path) == 0);
    reset(FaultNone);
    assert(write_file(hardlink_path, payload, sizeof(payload)) == -1);
    expect_file(victim, "VICTIM");
    assert(stat_calls == 1 && truncate_calls == 0 && write_calls == 0);

    assert(mkfifo(fifo_path, 0600) == 0);
    reset(FaultNone);
    assert(write_file(fifo_path, payload, sizeof(payload)) == -1);
    assert(truncate_calls == 0 && write_calls == 0);

    put_file(output, "KEEP");
    reset(FaultFstat);
    assert(write_file(output, payload, sizeof(payload)) == -1);
    expect_file(output, "KEEP");
    assert(truncate_calls == 0 && close_calls == 1);
    reset(FaultTruncate);
    assert(write_file(output, payload, sizeof(payload)) == -1);
    expect_file(output, "KEEP");
    assert(write_calls == 0 && close_calls == 1);

    reset(FaultWrite);
    assert(write_file(output, payload, sizeof(payload)) == -1);
    expect_file(output, "");
    assert(sync_calls == 0 && close_calls == 1);
    reset(FaultWriteEINTR);
    assert(write_file(output, payload, sizeof(payload)) == 0);
    expect_file(output, "NEW");
    assert(write_calls == 2 && sync_calls == 1);
    reset(FaultWritePartial);
    assert(write_file(output, payload, sizeof(payload)) == 0);
    expect_file(output, "NEW");
    assert(write_calls == 2 && sync_calls == 1);
    reset(FaultSync);
    assert(write_file(output, payload, sizeof(payload)) == -1);
    expect_file(output, "NEW");
    assert(close_calls == 1);
    reset(FaultSyncEINTR);
    assert(write_file(output, payload, sizeof(payload)) == 0);
    assert(sync_calls == 2 && close_calls == 1);
    reset(FaultClose);
    assert(write_file(output, payload, sizeof(payload)) == -1);
    expect_file(output, "NEW");

    assert(write_file(NULL, payload, sizeof(payload)) == -1);
    assert(write_file(output, NULL, 1) == -1);

    assert(unlink(symlink_path) == 0);
    assert(unlink(hardlink_path) == 0);
    assert(unlink(fifo_path) == 0);
    assert(unlink(victim) == 0);
    assert(unlink(output) == 0);
    assert(unlink(fresh) == 0);
    assert(rmdir(root) == 0);
    puts("PASS: decrypt writer normal/empty, symlink, hardlink, FIFO and injected I/O faults");
    return 0;
}
'''

fixture = fixture.replace("/* ACTUAL_WRITER */", writer)
with tempfile.TemporaryDirectory(prefix="eagle-decrypt-writer-") as directory:
    path = Path(directory) / "Fixture.c"
    binary = Path(directory) / "verify"
    sanitized = Path(directory) / "verify-sanitized"
    path.write_text(fixture)
    common = ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic"]
    subprocess.run(common + [str(path), "-o", str(binary)], check=True, timeout=55)
    subprocess.run([str(binary)], check=True, timeout=20)
    subprocess.run(
        common + ["-fsanitize=address,undefined", "-fno-omit-frame-pointer",
                  str(path), "-o", str(sanitized)],
        check=True, timeout=55,
    )
    subprocess.run([str(sanitized)], check=True, timeout=20)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        common + ["-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
                  "-fsyntax-only", str(path)],
        check=True, timeout=55,
    )
