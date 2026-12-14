// Opt-in device laboratory only. This file is not linked into Eagle.
// Build a small harness with EAGLE_XPF_SNAPSHOT_PROBE_MAIN and pass the
// app-container Library directory. It never opens a real kernelcache or XPF.
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    int setup;
    int parentSyncCreate;
    int sourceSync;
    int clone;
    int snapshotSync;
    int directorySyncCreate;
    int swap;
    int cow;
    int cleanup;
    int directorySyncCleanup;
    int removeDirectory;
    int parentSyncCleanup;
    bool fdIdentity;
    bool cloneBytes;
    bool cowBytes;
} ProbeResult;

static int syncError(int fd) { return fsync(fd) == 0 ? 0 : errno; }

static int writeExact(int fd, const char *bytes, size_t length) {
    size_t offset = 0;
    while (offset < length) {
        ssize_t count = pwrite(fd, bytes + offset, length - offset, (off_t)offset);
        if (count <= 0) return count == 0 ? EIO : errno;
        offset += (size_t)count;
    }
    return 0;
}

static bool readEquals(int fd, const char *expected, size_t length) {
    char bytes[32];
    if (length > sizeof(bytes) || pread(fd, bytes, length, 0) != (ssize_t)length)
        return false;
    return memcmp(bytes, expected, length) == 0;
}

static bool sameFile(const struct stat *left, const struct stat *right) {
    return left->st_dev == right->st_dev && left->st_ino == right->st_ino;
}

// Remove only a file known to have been made by this probe. A replaced name
// is left for inspection rather than deleting an unknown occupant.
static int removeOwned(int dir, const char *name, const struct stat *first,
                       const struct stat *second, const struct stat *third) {
    struct stat current;
    if (fstatat(dir, name, &current, AT_SYMLINK_NOFOLLOW) != 0)
        return errno == ENOENT ? 0 : errno;
    if (!S_ISREG(current.st_mode) ||
        !((first && first->st_ino && sameFile(&current, first)) ||
          (second && second->st_ino && sameFile(&current, second)) ||
          (third && third->st_ino && sameFile(&current, third))))
        return EBUSY;
    return unlinkat(dir, name, 0) == 0 ? 0 : errno;
}

static void printResult(FILE *out, const ProbeResult *r) {
    fprintf(out,
            "{\"setup_errno\":%d,\"parent_fsync_create_errno\":%d,"
            "\"source_fsync_errno\":%d,\"clone_errno\":%d,"
            "\"snapshot_fsync_errno\":%d,\"directory_fsync_create_errno\":%d,"
            "\"swap_errno\":%d,\"cow_errno\":%d,"
            "\"fd_identity_ok\":%s,\"clone_bytes_ok\":%s,\"cow_bytes_ok\":%s,"
            "\"cleanup_errno\":%d,\"directory_fsync_cleanup_errno\":%d,"
            "\"remove_directory_errno\":%d,\"parent_fsync_cleanup_errno\":%d}\n",
            r->setup, r->parentSyncCreate, r->sourceSync, r->clone,
            r->snapshotSync, r->directorySyncCreate, r->swap, r->cow,
            r->fdIdentity ? "true" : "false",
            r->cloneBytes ? "true" : "false",
            r->cowBytes ? "true" : "false", r->cleanup,
            r->directorySyncCleanup, r->removeDirectory, r->parentSyncCleanup);
}

// Returns 0 only when every data, FD, sync and cleanup check succeeds.
// -1 in a JSON errno field means that stage was not reached.
int eagle_xpf_snapshot_device_probe(const char *libraryPath, FILE *out) {
    const char original[] = "AAAAAAAA";
    const char replacement[] = "BBBBBBBB";
    const char modified[] = "CCCCCCCC";
    ProbeResult r = {
        .setup = -1, .parentSyncCreate = -1, .sourceSync = -1,
        .clone = -1, .snapshotSync = -1, .directorySyncCreate = -1,
        .swap = -1, .cow = -1, .cleanup = -1,
        .directorySyncCleanup = -1, .removeDirectory = -1,
        .parentSyncCleanup = -1,
    };
    struct stat libraryNamed = {0}, libraryOpened = {0}, probeDirInfo = {0};
    struct stat sourceInfo = {0}, replacementInfo = {0}, snapshotInfo = {0};
    int libraryFD = -1, dirFD = -1, sourceFD = -1, snapshotFD = -1;
    char name[80] = {0};
    bool madeDirectory = false;

    if (!libraryPath || !out) return 64;
    if (lstat(libraryPath, &libraryNamed) != 0) {
        r.setup = errno;
        goto done;
    }
    if (!S_ISDIR(libraryNamed.st_mode)) {
        r.setup = ENOTDIR;
        goto done;
    }
    libraryFD = open(libraryPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (libraryFD < 0 || fstat(libraryFD, &libraryOpened) != 0) {
        r.setup = errno;
        goto done;
    }
    if (!sameFile(&libraryNamed, &libraryOpened)) { r.setup = ESTALE; goto done; }
    for (int attempt = 0; attempt < 8; attempt++) {
        snprintf(name, sizeof(name), "eagle-xpf-probe-%08x%08x",
                 arc4random(), arc4random());
        if (mkdirat(libraryFD, name, 0700) == 0) {
            madeDirectory = true;
            break;
        }
        if (errno != EEXIST) { r.setup = errno; goto done; }
    }
    if (!madeDirectory) { r.setup = EEXIST; goto done; }
    if (fstatat(libraryFD, name, &probeDirInfo, AT_SYMLINK_NOFOLLOW) != 0) {
        r.setup = errno; goto done;
    }
    dirFD = openat(libraryFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    struct stat openedProbeDir;
    if (dirFD < 0 || fstat(dirFD, &openedProbeDir) != 0 ||
        !sameFile(&probeDirInfo, &openedProbeDir)) {
        r.setup = dirFD < 0 ? errno : ESTALE;
        goto done;
    }
    r.setup = 0;
    r.parentSyncCreate = syncError(libraryFD);

    int sourceWriter = openat(dirFD, "source",
                              O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (sourceWriter < 0) { r.setup = errno; goto done; }
    r.setup = fstat(sourceWriter, &sourceInfo) == 0 ? 0 : errno;
    if (r.setup == 0) r.setup = writeExact(sourceWriter, original, sizeof(original));
    if (r.setup == 0) r.sourceSync = syncError(sourceWriter);
    if (r.setup == 0 && fstat(sourceWriter, &sourceInfo) != 0) r.setup = errno;
    if (close(sourceWriter) != 0 && r.setup == 0) r.setup = errno;
    if (r.setup != 0) goto done;
    sourceFD = openat(dirFD, "source", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    struct stat openedSource;
    if (sourceFD < 0 || fstat(sourceFD, &openedSource) != 0) {
        r.setup = errno;
        goto done;
    }
    if (!sameFile(&sourceInfo, &openedSource)) { r.setup = ESTALE; goto done; }
    r.clone = fclonefileat(sourceFD, dirFD, "snapshot", 0) == 0 ? 0 : errno;
    if (r.clone != 0) goto done;
    if (fstatat(dirFD, "snapshot", &snapshotInfo, AT_SYMLINK_NOFOLLOW) != 0) {
        r.setup = errno;
        goto done;
    }
    snapshotFD = openat(dirFD, "snapshot", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    struct stat openedSnapshot;
    if (snapshotFD < 0 || fstat(snapshotFD, &openedSnapshot) != 0) {
        r.setup = errno;
        goto done;
    }
    if (!sameFile(&snapshotInfo, &openedSnapshot)) { r.setup = ESTALE; goto done; }
    r.fdIdentity = S_ISREG(sourceInfo.st_mode) && S_ISREG(snapshotInfo.st_mode) &&
                   sourceInfo.st_nlink == 1 && snapshotInfo.st_nlink == 1 &&
                   sourceInfo.st_size == snapshotInfo.st_size &&
                   !sameFile(&sourceInfo, &snapshotInfo);
    r.cloneBytes = readEquals(snapshotFD, original, sizeof(original));
    r.snapshotSync = syncError(snapshotFD);
    r.directorySyncCreate = syncError(dirFD);

    if (renameat(dirFD, "source", dirFD, "source.old") != 0) {
        r.swap = errno; goto done;
    }
    int replacementFD = openat(dirFD, "source", O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (replacementFD < 0) { r.swap = errno; goto done; }
    r.swap = fstat(replacementFD, &replacementInfo) == 0 ? 0 : errno;
    if (r.swap == 0) r.swap = writeExact(replacementFD, replacement, sizeof(replacement));
    if (r.swap == 0 && !readEquals(replacementFD, replacement, sizeof(replacement))) r.swap = EIO;
    close(replacementFD);
    if (r.swap != 0) goto done;
    if (renameat(dirFD, "source", dirFD, "source.transient") != 0 ||
        renameat(dirFD, "source.old", dirFD, "source") != 0) {
        r.swap = errno; goto done;
    }
    struct stat restored;
    if (fstatat(dirFD, "source", &restored, AT_SYMLINK_NOFOLLOW) != 0) {
        r.swap = errno; goto done;
    }
    if (!sameFile(&sourceInfo, &restored)) { r.swap = ESTALE; goto done; }
    r.swap = 0;
    int inPlaceFD = openat(dirFD, "source", O_WRONLY | O_NOFOLLOW | O_CLOEXEC);
    if (inPlaceFD < 0) { r.cow = errno; goto done; }
    struct stat openedForWrite;
    if (fstat(inPlaceFD, &openedForWrite) != 0) {
        r.cow = errno;
    } else if (!sameFile(&sourceInfo, &openedForWrite)) {
        r.cow = ESTALE;
    } else {
        r.cow = writeExact(inPlaceFD, modified, sizeof(modified));
        if (r.cow == 0) r.cow = syncError(inPlaceFD);
    }
    if (close(inPlaceFD) != 0 && r.cow == 0) r.cow = errno;
    r.cowBytes = r.cow == 0 && readEquals(sourceFD, modified, sizeof(modified)) &&
                 readEquals(snapshotFD, original, sizeof(original));
    struct stat finalSnapshot;
    if (fstatat(dirFD, "snapshot", &finalSnapshot, AT_SYMLINK_NOFOLLOW) != 0 ||
        !sameFile(&snapshotInfo, &finalSnapshot)) r.fdIdentity = false;

done:
    if (snapshotFD >= 0) close(snapshotFD);
    if (sourceFD >= 0) close(sourceFD);
    if (dirFD >= 0) {
        int errors[] = {
            removeOwned(dirFD, "source", &sourceInfo, &replacementInfo, NULL),
            removeOwned(dirFD, "source.old", &sourceInfo, NULL, NULL),
            removeOwned(dirFD, "source.transient", &replacementInfo, NULL, NULL),
            removeOwned(dirFD, "snapshot", &snapshotInfo, NULL, NULL),
        };
        r.cleanup = 0;
        for (size_t i = 0; i < sizeof(errors) / sizeof(errors[0]); i++)
            if (errors[i] && r.cleanup == 0) r.cleanup = errors[i];
        r.directorySyncCleanup = syncError(dirFD);
        close(dirFD);
    }
    if (libraryFD >= 0 && madeDirectory) {
        struct stat namedProbeDir;
        if (fstatat(libraryFD, name, &namedProbeDir, AT_SYMLINK_NOFOLLOW) != 0)
            r.removeDirectory = errno;
        else if (!sameFile(&probeDirInfo, &namedProbeDir))
            r.removeDirectory = ESTALE;
        else
            r.removeDirectory = unlinkat(libraryFD, name, AT_REMOVEDIR) == 0 ? 0 : errno;
        if (r.removeDirectory == 0) r.parentSyncCleanup = syncError(libraryFD);
    }
    if (libraryFD >= 0) close(libraryFD);
    printResult(out, &r);
    return r.setup == 0 && r.parentSyncCreate == 0 && r.sourceSync == 0 &&
           r.clone == 0 && r.snapshotSync == 0 && r.directorySyncCreate == 0 &&
           r.swap == 0 && r.cow == 0 && r.fdIdentity && r.cloneBytes &&
           r.cowBytes && r.cleanup == 0 && r.directorySyncCleanup == 0 &&
           r.removeDirectory == 0 && r.parentSyncCleanup == 0 ? 0 : 1;
}

#ifdef EAGLE_XPF_SNAPSHOT_PROBE_MAIN
int main(int argc, char **argv) {
    if (argc != 2) return 64;
    return eagle_xpf_snapshot_device_probe(argv[1], stdout);
}
#endif
