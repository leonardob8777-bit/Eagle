#!/usr/bin/env python3
"""Exercise the Swift lara adapter with a fake native shim on the Mac.

The real native engine is neither compiled nor loaded. Native file operations
below use ordinary POSIX access to fixtures in a temporary host directory.
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "EagleSources/EagleAdapters/Access/EagleLaraPrepareEngine.swift"
CORE = ROOT / "EagleSources/EagleCore/Access"
PROTOCOLS = [
    "EaglePrepareEngine.swift", "EagleVFSReadAccess.swift", "EagleVFSWriteAccess.swift",
    "EagleKernelPrimitiveAccess.swift", "EagleSandboxTokenAccess.swift",
    "EagleAPFSOwnershipAccess.swift", "EagleFilePermissionsAccess.swift",
    "EagleVFSOperationGate.swift",
]

HEADER = r'''
#include "lk_shim.h"
bool eagle_rc_lease_begin_operation(void);
void eagle_rc_lease_end_operation(void);
extern int lk_test_init_result, lk_test_proof_result, lk_test_overwrite_result;
extern int lk_test_inits, lk_test_proofs, lk_test_finis, lk_test_overwrites;
extern int lk_test_begins, lk_test_ends, lk_test_reads, lk_test_writes;
extern int lk_test_modes, lk_test_owners, lk_test_mode_result, lk_test_owner_result;
extern int lk_test_pid_calls;
extern mode_t lk_test_last_mode;
extern uid_t lk_test_last_uid;
extern gid_t lk_test_last_gid;
extern bool lk_test_lease_allowed, lk_test_profile_applied;
void lk_test_reset(void);
const char *lk_test_source_path(void);
'''

NATIVE = r'''
#include "mock.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>

int lk_test_init_result, lk_test_proof_result, lk_test_overwrite_result;
int lk_test_inits, lk_test_proofs, lk_test_finis, lk_test_overwrites;
int lk_test_begins, lk_test_ends, lk_test_reads, lk_test_writes;
int lk_test_modes, lk_test_owners, lk_test_mode_result, lk_test_owner_result;
int lk_test_pid_calls;
mode_t lk_test_last_mode;
uid_t lk_test_last_uid;
gid_t lk_test_last_gid;
bool lk_test_lease_allowed, lk_test_profile_applied;
static bool ready, vfs_ready;
static char source_path[PATH_MAX];
static lk_access_log_callback_t log_callback;
static lk_access_progress_callback_t progress_callback;

void lk_test_reset(void) {
    lk_test_init_result = lk_test_proof_result = lk_test_overwrite_result = 0;
    lk_test_inits = lk_test_proofs = lk_test_finis = lk_test_overwrites = 0;
    lk_test_begins = lk_test_ends = lk_test_reads = lk_test_writes = 0;
    lk_test_modes = lk_test_owners = lk_test_mode_result = lk_test_owner_result = 0;
    lk_test_pid_calls = 0;
    lk_test_last_mode = lk_test_last_uid = lk_test_last_gid = 0;
    lk_test_lease_allowed = lk_test_profile_applied = true;
    ready = vfs_ready = false; source_path[0] = 0;
    log_callback = NULL; progress_callback = NULL;
}
const char *lk_test_source_path(void) { return source_path; }
bool eagle_rc_lease_begin_operation(void) {
    lk_test_begins++; return lk_test_lease_allowed;
}
void eagle_rc_lease_end_operation(void) { lk_test_ends++; }
int lk_init(void) {
    lk_test_inits++; ready = lk_test_init_result == 0;
    if (log_callback) log_callback("mock native entry");
    if (progress_callback) progress_callback(0.5);
    return lk_test_init_result;
}
int lk_selftest(void) { lk_test_proofs++; return lk_test_proof_result; }
void lk_fini(void) { lk_test_finis++; ready = vfs_ready = false; }
uint64_t lk_kbase_get(void) { return ready ? 0xfffffff007104000ULL : 0; }
bool lk_access_ready(void) { return ready; }
int lk_sb_pid(void) { lk_test_pid_calls++; return ready ? 77 : -1; }
int lk_sb_open(void) { return ready ? 0 : -1; }
int lk_sb_close(void) { return 0; }
int lk_sb_apply_aura(int s, double x, double y, int shadow,
                     int r, int g, int b, int mode, uint32_t flags) {
    return ready ? (int)flags : -100;
}
bool lk_access_profile_ready(void) { return ready && lk_test_profile_applied; }
uint64_t lk_access_slide(void) { return ready ? 0x100000 : 0; }
uint64_t lk_access_proc(void) { return ready ? 0xfffffff010000000ULL : 0; }
uint64_t lk_access_task(void) { return ready ? 0xfffffff020000000ULL : 0; }
uint64_t lk_access_read64(uint64_t a) { lk_test_reads++; return a; }
uint32_t lk_access_read32(uint64_t a) { lk_test_reads++; return (uint32_t)a; }
void lk_access_write64(uint64_t a, uint64_t v) { lk_test_writes++; }
void lk_access_write32(uint64_t a, uint32_t v) { lk_test_writes++; }
void lk_access_set_callbacks(lk_access_log_callback_t l, lk_access_progress_callback_t p) {
    log_callback = l; progress_callback = p;
}
void lk_access_vfs_set_callbacks(lk_access_log_callback_t l, lk_access_progress_callback_t p) {}
void lk_access_sbx_set_callback(lk_access_log_callback_t l) {}
int lk_access_vfs_init(void) { vfs_ready = ready; return vfs_ready ? 0 : -1; }
bool lk_access_vfs_isready(void) { return ready && vfs_ready; }
int lk_access_vfs_listdir(const char *p, lk_access_vfs_entry_t **out, int *count) {
    *out = calloc(1, sizeof(**out)); strcpy((*out)->name, "fixture");
    (*out)->d_type = 4; *count = 1; return 0;
}
void lk_access_vfs_freelisting(lk_access_vfs_entry_t *p) { free(p); }
int64_t lk_access_vfs_read(const char *p, void *b, size_t n, off_t o) {
    lk_test_reads++; int fd = open(p, O_RDONLY); if (fd < 0) return -1;
    ssize_t r = pread(fd, b, n, o); close(fd); return r;
}
int64_t lk_access_vfs_filesize(const char *p) {
    struct stat s; return stat(p, &s) == 0 ? s.st_size : -1;
}
int lk_access_vfs_overwritefile(const char *target, const char *source) {
    lk_test_overwrites++; snprintf(source_path, sizeof(source_path), "%s", source);
    if (lk_test_overwrite_result) return lk_test_overwrite_result;
    int64_t to = lk_access_vfs_filesize(target), from = lk_access_vfs_filesize(source);
    if (from <= 0 || to < from) return -1;
    char *bytes = calloc(1, to);
    int s = open(source, O_RDONLY), t = open(target, O_WRONLY);
    if (s < 0 || t < 0) { if (s >= 0) close(s); if (t >= 0) close(t); free(bytes); return -1; }
    bool ok = read(s, bytes, from) == from && write(t, bytes, to) == to;
    close(s); close(t); free(bytes); return ok ? 0 : -1;
}
int lk_access_vfs_zerofile(const char *p) {
    int64_t n = lk_access_vfs_filesize(p); if (n < 0) return -1;
    int fd = open(p, O_WRONLY); if (fd < 0) return -1;
    char *bytes = calloc(1, n > 0 ? n : 1); bool ok = write(fd, bytes, n) == n;
    close(fd); free(bytes); return ok ? 0 : -1;
}
int lk_access_vfs_zeropage(const char *p, off_t o) { return lk_access_vfs_zerofile(p); }
int lk_access_sbx_escape(void) { return ready ? 0 : -1; }
uint64_t lk_access_sbx_gettoken(pid_t p) { return 0; }
char *lk_access_sbx_copytoken(pid_t p) { return NULL; }
char *lk_access_sbx_issue_token(const char *c, const char *p) { return NULL; }
void lk_access_sbx_freestr(char *p) { free(p); }
int lk_access_sbx_elevate(void) { return -1; }
int lk_access_apfs_own(const char *p, uid_t u, gid_t g) {
    lk_test_owners++; lk_test_last_uid = u; lk_test_last_gid = g;
    return lk_test_owner_result;
}
int lk_access_apfs_mod(const char *p, mode_t m) {
    lk_test_modes++; lk_test_last_mode = m; return lk_test_mode_result;
}
'''

HARNESS = r'''
import Darwin
import Foundation

nonisolated final class LKProfileUpdater: @unchecked Sendable {
    static let shared = LKProfileUpdater()
    var startupResult = true
    func ensureProfileForStartup() -> Bool { startupResult }
}

@main struct VerifyLaraEngine {
    static func expect(_ ok: @autoclosure () -> Bool, _ label: String) {
        guard ok() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
    }
    static func reset() {
        lk_test_reset(); LKProfileUpdater.shared.startupResult = true
    }
    static func requirePermissions(_ permissions: (any EagleFilePermissionsAccess)?) throws -> any EagleFilePermissionsAccess {
        guard let permissions else { throw NSError(domain: "missing-permissions", code: 1) }
        return permissions
    }
    static func start(_ engine: EagleLaraPrepareEngine) {
        expect(engine.enterNative() == 0, "native entry")
        expect(engine.verifyNativeEntry(returnCode: 0).primitiveVerified, "native verification")
    }
    static func main() throws {
        let engine = EagleLaraPrepareEngine()
        reset(); LKProfileUpdater.shared.startupResult = false
        expect(engine.enterNative() == -10 && lk_test_finis == 1 && lk_test_inits == 0,
               "missing profile closes without entering")
        reset(); lk_test_init_result = -7
        expect(engine.enterNative() == -7 && lk_test_finis == 1 && lk_test_proofs == 0,
               "failed initialization closes")
        reset(); lk_test_proof_result = -1
        expect(engine.enterNative() == -11 && lk_test_finis == 1, "failed kernel proof closes")
        reset(); start(engine)
        expect(lk_test_finis == 0 && engine.verifyCompatibilityData(), "success retains compatible session")
        expect(engine.enterNative() == 0 && lk_test_finis == 1 && lk_test_inits == 2,
               "retry closes earlier lara transport")
        lk_test_profile_applied = false
        expect(!engine.verifyCompatibilityData(), "foreign/missing applied profile rejected")
        expect(!engine.verifyNativeEntry(returnCode: 0).primitiveVerified && !lk_access_ready(),
               "failed final verification closes")

        reset(); start(engine)
        expect(EagleLaraPrepareEngine.currentSpringBoardPID() == 77 && lk_test_pid_calls == 1,
               "PID uses prepared lara session")
        let held = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            EagleVFSOperationGate.withLock {
                held.signal()
                precondition(release.wait(timeout: .now() + 5) == .success)
            }
            finished.signal()
        }
        expect(held.wait(timeout: .now() + 5) == .success, "worker holds native gate")
        expect(EagleLaraPrepareEngine.currentSpringBoardPID() == EagleSpringBoardProcessIdentity.busyPID &&
               EagleLaraPrepareEngine.currentSpringBoardPID(waitUntilAvailable: true) == EagleSpringBoardProcessIdentity.busyPID &&
               lk_test_pid_calls == 1,
               "main-thread PID checks never wait or enter while another operation holds gate")
        release.signal()
        expect(finished.wait(timeout: .now() + 5) == .success, "worker releases native gate")
        lk_test_lease_allowed = false
        expect(EagleLaraPrepareEngine.currentSpringBoardPID() == EagleSpringBoardProcessIdentity.busyPID &&
               lk_test_pid_calls == 1, "busy lease blocks PID without a native read")
        lk_test_lease_allowed = true
        expect(lk_test_begins == lk_test_ends + 1, "only rejected PID lease is not released")

        reset(); start(engine)
        expect(engine.initializeVFS() == 0 && engine.verifyVFS(returnCode: 0), "VFS dispatch")
        expect(engine.openSandbox() == 0 && engine.verifySandbox(returnCode: 0), "sandbox dispatch")
        expect(engine.read64(address: 123) == 123 && lk_test_reads == 1, "kernel read dispatch")
        engine.write64(address: 123, value: 1)
        expect(lk_test_writes == 1 && lk_test_begins == lk_test_ends, "balanced native reservations")
        lk_test_lease_allowed = false
        let reads = lk_test_reads, writes = lk_test_writes, ends = lk_test_ends
        expect(engine.read64(address: 123) == 0, "busy lease blocks read")
        engine.write64(address: 123, value: 1)
        expect(engine.fileSize(path: "/unused") == -1 && !engine.writeFile(path: "/unused", data: Data([1])),
               "busy lease blocks file operations")
        expect(lk_test_reads == reads && lk_test_writes == writes && lk_test_ends == ends,
               "rejected lease does not enter or release native operation")

        reset(); start(engine); _ = engine.initializeVFS()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lara-engine-fixture-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("target")
        try Data(repeating: 65, count: 64).write(to: target)
        let permissions = try requirePermissions(engine.filePermissions)
        expect(permissions.isReadyForPermission(), "lara publishes permission readiness")
        expect(permissions.changeMode(path: target.path, mode: 0o640) &&
               lk_test_modes == 1 && lk_test_last_mode == 0o640,
               "mode dispatch uses only lara permission bits")
        let callsBeforeInvalid = lk_test_modes
        expect(!permissions.changeMode(path: target.path, mode: 0o100640) &&
               !permissions.changeMode(path: target.path + "\0suffix", mode: 0o600) &&
               !permissions.changeMode(path: "", mode: 0o600) && lk_test_modes == callsBeforeInvalid,
               "invalid mode or truncated path rejected before native mutation")
        lk_test_mode_result = -7
        expect(!permissions.changeMode(path: target.path, mode: 0o600), "permission native failure propagated")
        lk_test_mode_result = 0
        lk_test_profile_applied = false
        let callsBeforeProfile = lk_test_modes
        expect(!permissions.isReadyForPermission() && !permissions.changeMode(path: target.path, mode: 0o600) &&
               !permissions.changeOwner(path: target.path, uid: 1, gid: 2) &&
               lk_test_modes == callsBeforeProfile && lk_test_owners == 0,
               "permission calls require applied profile")
        lk_test_profile_applied = true
        let beforeRejectedPermissionBegins = lk_test_begins, beforeRejectedPermissionEnds = lk_test_ends
        lk_test_lease_allowed = false
        expect(!permissions.isReadyForPermission() && !permissions.changeMode(path: target.path, mode: 0o600),
               "busy native lease blocks permissions")
        let rejectedPermissionCalls = lk_test_begins - beforeRejectedPermissionBegins
        expect(lk_test_ends == beforeRejectedPermissionEnds, "rejected permission lease is never released")
        lk_test_lease_allowed = true
        if engine.apfsOwnership.isAPFS(path: target.path) {
            expect(permissions.changeOwner(path: target.path, uid: 501, gid: 20) &&
                   lk_test_owners == 1 && lk_test_last_uid == 501 && lk_test_last_gid == 20,
                   "permission ownership reuses the lara APFS adapter")
            lk_test_owner_result = -7
            expect(!permissions.changeOwner(path: target.path, uid: 501, gid: 20), "ownership failure propagated")
        }
        expect(lk_test_begins - rejectedPermissionCalls == lk_test_ends, "permission native reservations balanced")
        let bytes = Data("EAGLEOK!".utf8)
        expect(engine.writeFile(path: target.path, data: bytes), "write uses native overwrite")
        let result = try Data(contentsOf: target)
        expect(result.count == 64 && result.prefix(8) == bytes && result.dropFirst(8).allSatisfy { $0 == 0 },
               "non-growing overwrite preserves size and native zero remainder")
        let source = String(cString: lk_test_source_path())
        expect(!FileManager.default.fileExists(atPath: source) &&
               !FileManager.default.fileExists(atPath: URL(fileURLWithPath: source).deletingLastPathComponent().path),
               "successful overwrite cleans temporary source and directory")
        expect(!engine.writeFile(path: target.path, data: Data(repeating: 1, count: 65)) && lk_test_overwrites == 1,
               "larger write rejected before native overwrite")
        let missing = folder.appendingPathComponent("missing")
        expect(!engine.writeFile(path: missing.path, data: bytes) && !FileManager.default.fileExists(atPath: missing.path),
               "write cannot create target")
        lk_test_overwrite_result = -9
        expect(!engine.writeFile(path: target.path, data: bytes), "native overwrite failure propagated")
        let failedSource = String(cString: lk_test_source_path())
        expect(!FileManager.default.fileExists(atPath: URL(fileURLWithPath: failedSource).deletingLastPathComponent().path),
               "failed overwrite also cleans source directory")
        expect(engine.writeFile(path: target.path, data: Data()), "empty write dispatches zero")
        let zeroed = try Data(contentsOf: target)
        expect(zeroed.allSatisfy { $0 == 0 }, "zero result")
        expect(engine.readFileChunk(path: target.path, count: 8, offset: -1) == nil,
               "negative chunk offset rejected")
        expect(lk_test_begins - rejectedPermissionCalls == lk_test_ends, "file operation reservations balanced")
        print("PASS: lara Prepare adapter lifecycle, compatibility, lease isolation, permissions and temporary overwrite")
    }
}
'''


def main():
    with tempfile.TemporaryDirectory(prefix="eagle-lara-engine-check-") as directory:
        folder = Path(directory)
        (folder / "mock.h").write_text(HEADER)
        (folder / "mock.c").write_text(NATIVE)
        (folder / "harness.swift").write_text(HARNESS)
        subprocess.run([
            "xcrun", "clang", "-c", str(folder / "mock.c"), "-o", str(folder / "mock.o"),
            "-I", str(ROOT / "EagleSources/LaraKRW"),
        ], check=True)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-import-objc-header", str(folder / "mock.h"),
            "-I", str(ROOT / "EagleSources/LaraKRW"),
            *[str(CORE / source) for source in PROTOCOLS], str(ENGINE),
            str(ROOT / "EagleSources/EagleCore/AuraStudio/EagleSpringBoardAuraAccess.swift"),
            str(folder / "harness.swift"), str(folder / "mock.o"), "-o", str(folder / "check"),
        ], check=True)
        subprocess.run([str(folder / "check")], check=True)


if __name__ == "__main__":
    main()
