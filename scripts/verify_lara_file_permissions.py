#!/usr/bin/env python3
"""Check the production mode shim with real Darwin descriptors and temp files.

Only the existing APFS data helpers, profile/filesystem checks and selected
fault injections are simulated. getvnodefor uses a real /dev/fd duplicate;
existing APFS getters/setter are mocked using fstat/fchmod of that held object. Tests cover namespace
replacement after open, retained file type, readback and effective read-access
policy. They do not build/load a kernel engine or modify device/system files.

Mode 0000 is deliberately rejected: on an ordinary uid501 Darwin process,
O_RDONLY and O_EVTONLY cannot reopen it for this path-based helper. A held FD's
initial readback is not evidence that the user can restore mode on a later call.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
shim = (ROOT / "EagleSources/LaraKRW/lk_shim.m").read_text()
start = shim.index("int lk_access_apfs_mod(")
opening = shim.index("{", start)
position, depth = opening + 1, 1
while depth:
    depth += (shim[position] == "{") - (shim[position] == "}")
    position += 1
function = shim[start:position]

prefix = r'''
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>

static bool profile_ready = true, is_apfs = true;
static int calls, vnode_calls, fd_reads, namespace_reads, vnode_failure, wrong_mode;
static int changed_identity, failed_readback, duplicate_failure, last_descriptor;
static int metadata_descriptor, read_failure, invalid_fsnode, bad_pointer, metadata_mismatch;
static int rollback_failure;
static uint32_t off_vnode_v_data = 0x88;
static const uint64_t vnode_address = 0xfffffff000001000ULL, fsnode_address = 0xfffffff000002000ULL;
static mode_t received_mode;
static uid_t effective_user;
static gid_t effective_group, groups[2];
static int group_count, groups_error;
static const char *race_original;
static char race_held[PATH_MAX], race_foreign[PATH_MAX];
static int race_stage, race_symlink;
static bool swapped;

static void expect(bool result, const char *label) {
    if (!result) { fprintf(stderr, "FAIL: %s\n", label); exit(1); }
}
bool lk_access_profile_ready(void) { return profile_ready; }
static void swap_namespace(void) {
    expect(!swapped && race_original != NULL, "race setup");
    expect(rename(race_original, race_held) == 0, "rename pinned object");
    if (race_symlink) expect(symlink(race_foreign, race_original) == 0, "replace namespace with symlink");
    else expect(rename(race_foreign, race_original) == 0, "replace namespace with foreign inode");
    swapped = true;
}
static int mock_fstatfs(int descriptor, struct statfs *status) {
    int result = fstatfs(descriptor, status);
    if (result == 0) {
        memset(status->f_fstypename, 0, sizeof(status->f_fstypename));
        strcpy(status->f_fstypename, is_apfs ? "apfs" : "other");
    }
    return result;
}
static int mock_fstat(int descriptor, struct stat *status) {
    fd_reads++;
    if (fd_reads == 1) last_descriptor = descriptor;
    if (fd_reads > 2 && failed_readback) { errno = EBADF; return -1; }
    int result = fstat(descriptor, status);
    if (result == 0 && fd_reads > 2 && changed_identity) status->st_ino++;
    if (result == 0 && fd_reads == 1 && race_stage == 1) swap_namespace();
    return result;
}
static int mock_lstat(const char *path, struct stat *status) {
    namespace_reads++;
    int result = lstat(path, status);
    if (result == 0 && namespace_reads == 1 && race_stage == 2) swap_namespace();
    return result;
}
static int mock_open(const char *path, int flags) {
    if (duplicate_failure && strncmp(path, "/dev/fd/", 8) == 0) { errno = ENOENT; return -1; }
    return open(path, flags);
}
static void mock_sync(void) {}
static uid_t mock_geteuid(void) { return effective_user; }
static gid_t mock_getegid(void) { return effective_group; }
static int mock_getgroups(int capacity, gid_t *destination) {
    if (groups_error) { errno = EINVAL; return -1; }
    if (capacity == 0) return group_count;
    expect(capacity >= group_count, "supplemental group buffer");
    for (int i = 0; i < group_count; i++) destination[i] = groups[i];
    return group_count;
}
uint64_t getvnodefor(const char *path) {
    vnode_calls++;
    expect(strncmp(path, "/dev/fd/", 8) == 0, "vnode helper receives only pinned descriptor path");
    if (vnode_failure) return UINT64_MAX;
    if (race_stage == 3) swap_namespace();
    // Match existing getvnodefor's open/close behavior; a duplicate's fstat
    // identifies the actual object even where path stat is synthetic fdesc.
    int duplicate = open(path, O_RDONLY);
    if (duplicate < 0) return UINT64_MAX;
    char *end = NULL;
    long descriptor = strtol(path + 8, &end, 10);
    expect(end && *end == '\0' && descriptor >= 0 && descriptor <= INT_MAX, "descriptor path syntax");
    struct stat held, original;
    expect(fstat(duplicate, &held) == 0 && fstat((int)descriptor, &original) == 0 &&
           held.st_dev == original.st_dev && held.st_ino == original.st_ino &&
           held.st_mode == original.st_mode, "real helper open duplicates pinned inode");
    close(duplicate);
    metadata_descriptor = (int)descriptor;
    return vnode_address;
}
bool ds_isvalid(uint64_t value) {
    return !bad_pointer && (value == vnode_address || value == fsnode_address);
}
bool ds_kread64_checked(uint64_t address, uint64_t *out) {
    expect(address == vnode_address + off_vnode_v_data, "applied vnode data offset");
    if (read_failure) return false;
    *out = invalid_fsnode ? 0 : fsnode_address;
    return true;
}
static struct stat metadata(uint64_t node) {
    expect(node == fsnode_address, "validated metadata object");
    struct stat info;
    expect(fstat(metadata_descriptor, &info) == 0, "metadata getter uses held inode");
    return info;
}
uint32_t apfs_getuid(uint64_t node) { return metadata(node).st_uid + (metadata_mismatch == 1); }
uint32_t apfs_getgid(uint64_t node) { return metadata(node).st_gid + (metadata_mismatch == 2); }
uint16_t apfs_getmode(uint64_t node) { return metadata(node).st_mode ^ (metadata_mismatch == 3); }
void apfs_setmode(uint64_t node, uint16_t mode) {
    (void)metadata(node);
    calls++; received_mode = mode;
    bool wrong = (calls == 1 && wrong_mode) || (calls > 1 && rollback_failure);
    expect(fchmod(metadata_descriptor, (mode & 07777) ^ (wrong ? 1 : 0)) == 0,
           "mock existing setter changes only our owned held FD");
}
#define fstatfs(...) mock_fstatfs(__VA_ARGS__)
#define fstat(...) mock_fstat(__VA_ARGS__)
#define lstat(...) mock_lstat(__VA_ARGS__)
#define open(...) mock_open(__VA_ARGS__)
#define sync() mock_sync()
#define geteuid() mock_geteuid()
#define getegid() mock_getegid()
#define getgroups(...) mock_getgroups(__VA_ARGS__)
'''

tests = r'''
#undef fstatfs
#undef fstat
#undef lstat
#undef open
#undef sync
#undef geteuid
#undef getegid
#undef getgroups
static void reset(void) {
    profile_ready = is_apfs = true;
    calls = vnode_calls = fd_reads = namespace_reads = vnode_failure = wrong_mode = 0;
    changed_identity = failed_readback = duplicate_failure = 0;
    metadata_descriptor = -1; read_failure = invalid_fsnode = bad_pointer = metadata_mismatch = rollback_failure = 0;
    off_vnode_v_data = 0x88;
    last_descriptor = -1;
    received_mode = 0;
    effective_user = geteuid(); effective_group = getegid();
    group_count = groups_error = 0;
    race_original = NULL; race_stage = race_symlink = 0; swapped = false;
}
static void expect_closed(void) {
    if (last_descriptor >= 0)
        expect(fcntl(last_descriptor, F_GETFD) < 0 && errno == EBADF, "pinned FD closed on return");
}
static void run_race(const char *path, bool directory, int stage, bool symlink) {
    reset();
    race_original = path; race_stage = stage; race_symlink = symlink;
    expect(snprintf(race_held, sizeof(race_held), "%s.held", path) < (int)sizeof(race_held), "held path");
    expect(snprintf(race_foreign, sizeof(race_foreign), "%s.foreign", path) < (int)sizeof(race_foreign), "foreign path");
    mode_t original = directory ? 0755 : 0644;
    mode_t requested = directory ? 0750 : 0640;
    expect(chmod(path, original) == 0, "reset pinned mode");
    if (directory) expect(mkdir(race_foreign, 0700) == 0, "create foreign directory");
    else {
        int fd = open(race_foreign, O_WRONLY | O_CREAT | O_EXCL, 0600);
        expect(fd >= 0, "create foreign file"); close(fd);
    }
    struct stat foreign_before, foreign_after, held;
    expect(lstat(race_foreign, &foreign_before) == 0, "foreign identity before race");
    expect(lk_access_apfs_mod(path, requested) != 0 && swapped, "namespace replacement cannot report success");
    expect(calls == (stage == 1 ? 0 : 2), "pre-helper mismatch rejected, later helper stays pinned");
    expect_closed();
    const char *foreign_location = symlink ? race_foreign : path;
    expect(lstat(foreign_location, &foreign_after) == 0 &&
           foreign_before.st_dev == foreign_after.st_dev && foreign_before.st_ino == foreign_after.st_ino &&
           foreign_before.st_mode == foreign_after.st_mode, "foreign object remains completely untouched");
    expect(lstat(race_held, &held) == 0 &&
           (held.st_mode & 07777) == original, "pinned original restored after namespace mismatch");
    if (symlink) {
        expect(unlink(path) == 0, "remove race symlink");
        expect((directory ? rmdir(race_foreign) : unlink(race_foreign)) == 0, "remove foreign target");
    } else expect((directory ? rmdir(path) : unlink(path)) == 0, "remove foreign replacement");
    expect(rename(race_held, path) == 0, "restore original namespace");
    expect(chmod(path, directory ? 0700 : 0600) == 0, "restore fixture access");
}
int main(int argc, const char **argv) {
    expect(argc == 4, "fixture arguments");
    const char *file = argv[1], *directory = argv[2], *link = argv[3];
    struct stat info;
    reset();
    expect(lk_access_apfs_mod(file, 0640) == 0 && calls == 1 &&
           received_mode == (S_IFREG | 0640), "regular type bits preserved");
    expect_closed();
    expect(lstat(file, &info) == 0 && info.st_mode == (S_IFREG | 0640), "regular permission readback");
    reset();
    expect(lk_access_apfs_mod(directory, 0750) == 0 && calls == 1 &&
           received_mode == (S_IFDIR | 0750), "directory type bits preserved");
    expect_closed();
    // Complete supported cycles retain effective read access at each step.
    reset(); expect(lk_access_apfs_mod(file, 0644) == 0, "cycle starts at0644");
    reset(); expect(lk_access_apfs_mod(file, 0400) == 0, "owner read-only mode");
    reset(); expect(lk_access_apfs_mod(file, 0644) == 0, "reopen and restore0644");
    reset(); expect(lk_access_apfs_mod(directory, 0400) == 0, "directory read-only mode");
    reset(); expect(lk_access_apfs_mod(directory, 0750) == 0, "reopen directory and restore search");
    // Do not mutate to0000 and leave a later path-only restore impossible.
    reset(); expect(lk_access_apfs_mod(file, 0) != 0 && calls == 0, "mode0000 rejected before mutation");
    expect(lstat(file, &info) == 0 && (info.st_mode & 07777) == 0644, "rejected0000 retains0644");
    expect_closed();
    if (geteuid() != 0) {
        int fd = open(file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        expect(fd >= 0 && fchmod(fd, 0) == 0, "owned probe0644 to0000 through already-held FD");
        close(fd);
        errno = 0;
        int reopened = open(file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        expect(reopened < 0 && errno == EACCES, "0000 cannot reopen O_RDONLY for later helper");
        errno = 0;
        int event = open(file, O_EVTONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        expect(event < 0 && errno == EACCES, "O_EVTONLY does not supply a safe0000 restore");
        reset(); expect(lk_access_apfs_mod(file, 0644) != 0 && calls == 0, "later wrapper restore0000 fails safely");
        // Ordinary owner chmod restores only our test fixture. Production never
        // uses this path-based fallback because it would reintroduce the race.
        expect(chmod(file, 0644) == 0, "finish owned standard-API0000 to0644 probe");
    }

    reset();
    expect(lk_access_apfs_mod(file, S_IFREG | 0600) != 0 && calls == 0 && fd_reads == 0,
           "caller cannot supply file-type bits");
    expect(lk_access_apfs_mod(NULL, 0600) != 0 && lk_access_apfs_mod("", 0600) != 0 && calls == 0,
           "empty and null paths rejected");
    reset(); profile_ready = false;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0 && fd_reads == 0, "profile required before file access");
    reset(); is_apfs = false;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0, "foreign filesystem rejected"); expect_closed();
    reset();
    expect(lk_access_apfs_mod(link, 0600) != 0 && calls == 0, "initial symlink target is not mutated");
    reset();
    expect(lk_access_apfs_mod("/dev/null", 0600) != 0 && calls == 0, "special file rejected"); expect_closed();
    reset();
    expect(lk_access_apfs_mod("/missing-lara-permission-fixture", 0600) != 0 && calls == 0, "missing target rejected");
    reset(); duplicate_failure = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0, "unavailable descriptor namespace rejected"); expect_closed();
    reset(); vnode_failure = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0 && vnode_calls == 1, "vnode failure cannot mutate"); expect_closed();
    reset(); wrong_mode = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 2, "wrong mode rolls back before failure"); expect_closed();
    expect(lstat(file, &info) == 0 && (info.st_mode & 07777) == 0644,
           "failed setter readback restores original permissions");
    reset(); changed_identity = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 2, "changed descriptor identity triggers rollback"); expect_closed();
    reset(); failed_readback = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 2, "missing descriptor readback triggers rollback"); expect_closed();

    for (int fault = 0; fault < 6; fault++) {
        reset();
        if (fault == 0) off_vnode_v_data = 0;
        if (fault == 1) bad_pointer = 1;
        if (fault == 2) read_failure = 1;
        if (fault == 3) invalid_fsnode = 1;
        if (fault == 4) metadata_mismatch = 1;
        if (fault == 5) metadata_mismatch = 2;
        expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0, "unverified offset/pointer/metadata cannot mutate");
        expect_closed();
    }
    reset(); metadata_mismatch = 3;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 0, "APFS mode must agree with FD before setter"); expect_closed();
    reset(); wrong_mode = rollback_failure = 1;
    expect(lk_access_apfs_mod(file, 0600) != 0 && calls == 2, "uncertain rollback never reports success"); expect_closed();
    expect(chmod(file, 0644) == 0, "restore fixture after rollback fault");

    // Owner precedence must win over matching group/other read bits.
    reset(); expect(lk_access_apfs_mod(file, 0044) != 0 && calls == 0, "owner cannot rely on group/other read");
    expect(lstat(file, &info) == 0, "credential policy fixture");
    reset(); effective_user = info.st_uid + 1; effective_group = info.st_gid;
    expect(lk_access_apfs_mod(file, 0404) != 0 && calls == 0, "group precedence over other read");
    reset(); effective_user = info.st_uid + 1; effective_group = info.st_gid;
    expect(lk_access_apfs_mod(file, 0040) == 0, "effective group read accepted");
    expect(chmod(file, 0644) == 0, "restore after simulated group credential");
    reset(); effective_user = info.st_uid + 1; effective_group = info.st_gid + 1; groups[0] = info.st_gid; group_count = 1;
    expect(lk_access_apfs_mod(file, 0040) == 0, "supplemental group read accepted");
    expect(chmod(file, 0644) == 0, "restore after simulated supplemental credential");
    reset(); effective_user = info.st_uid + 1; effective_group = info.st_gid + 1;
    expect(lk_access_apfs_mod(file, 0004) == 0, "other read accepted when not in owner/group class");
    expect(chmod(file, 0644) == 0, "restore after simulated other credential");
    reset(); effective_user = info.st_uid + 1; effective_group = info.st_gid + 1; groups_error = 1;
    expect(lk_access_apfs_mod(file, 0040) != 0 && calls == 0, "uncertain supplemental groups fail closed");

    for (int stage = 1; stage <= 3; stage++) {
        for (int symlink = 0; symlink <= 1; symlink++) {
            run_race(file, false, stage, symlink);
            run_race(directory, true, stage, symlink);
        }
    }
    puts("PASS: production shim pins Darwin FDs, preserves identity/type, rejects namespace races and unreadable modes, validates APFS metadata before setter, verifies readback/rollback and closes FDs; real owned-file cycles and supplemental-group precedence checked");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-lara-permissions-") as directory:
    folder = Path(directory)
    source = folder / "check.c"
    binary = folder / "check"
    fixture = folder / "file"
    fixture.write_bytes(b"owned host fixture")
    child = folder / "directory"
    child.mkdir()
    link = folder / "link"
    link.symlink_to(fixture)
    source.write_text(prefix + function + tests)
    subprocess.run(["xcrun", "clang", "-Wall", "-Wextra", "-Werror", str(source), "-o", str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary), str(fixture), str(child), str(link)], check=True, timeout=10)
