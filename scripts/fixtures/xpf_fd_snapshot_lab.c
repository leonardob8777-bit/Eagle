// Disposable macOS fixture for a possible iOS XPF input snapshot.
// It exercises the real fclonefileat syscall; Eagle production calls are not changed.
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>

typedef int (*CloneCall)(int, int, const char *, uint32_t);

typedef struct {
    const char *replacement;
    size_t replacementLength;
    bool useSymlink;
    char backup[PATH_MAX];
    char replacementPath[PATH_MAX];
} Mutation;

static int forcedError;
static int xpfStarts;
static int savedPreference;

static void pathJoin(char *output, size_t capacity, const char *directory,
                     const char *name) {
    int written = snprintf(output, capacity, "%s/%s", directory, name);
    assert(written > 0 && (size_t)written < capacity);
}

static void writeNew(const char *path, const void *bytes, size_t length) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    assert(fd >= 0);
    const uint8_t *cursor = bytes;
    while (length) {
        ssize_t written = write(fd, cursor, length);
        assert(written > 0);
        cursor += written;
        length -= (size_t)written;
    }
    assert(close(fd) == 0);
}

static void readExact(const char *path, void *bytes, size_t length) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    assert(fd >= 0);
    uint8_t *cursor = bytes;
    while (length) {
        ssize_t count = read(fd, cursor, length);
        assert(count > 0);
        cursor += count;
        length -= (size_t)count;
    }
    uint8_t extra;
    assert(read(fd, &extra, 1) == 0);
    assert(close(fd) == 0);
}

static void replaceSharedName(const char *sourcePath, Mutation *mutation) {
    assert(rename(sourcePath, mutation->backup) == 0);
    if (mutation->useSymlink) {
        writeNew(mutation->replacementPath, mutation->replacement,
                 mutation->replacementLength);
        assert(symlink(mutation->replacementPath, sourcePath) == 0);
    } else {
        writeNew(sourcePath, mutation->replacement, mutation->replacementLength);
    }
}

static int failClone(int sourceFD, int directoryFD, const char *name,
                     uint32_t flags) {
    (void)sourceFD;
    (void)directoryFD;
    (void)name;
    (void)flags;
    errno = forcedError;
    return -1;
}

// Proposed shape only: validate one FD, then clone that FD into a private
// directory. An XPF path is returned only after the clone's descriptor is
// checked. No fallback reopens the shared source name.
static bool snapshotFromValidatedFD(const char *sourcePath,
                                    const char *privateDirectory,
                                    const char *snapshotName,
                                    CloneCall cloneCall,
                                    Mutation *mutation,
                                    char *snapshotPath,
                                    size_t snapshotPathCapacity,
                                    int *failure) {
    *failure = 0;
    struct stat named;
    if (lstat(sourcePath, &named) != 0 || !S_ISREG(named.st_mode) ||
        named.st_nlink != 1 || named.st_size < 6) return false;
    int sourceFD = open(sourcePath, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
    if (sourceFD < 0) return false;
    struct stat source;
    bool valid = fstat(sourceFD, &source) == 0 && S_ISREG(source.st_mode) &&
        source.st_nlink == 1 && source.st_dev == named.st_dev &&
        source.st_ino == named.st_ino && source.st_size == named.st_size;
    if (!valid) {
        close(sourceFD);
        return false;
    }

    // Deterministically reproduce Files/USB replacing Documents after the
    // FD was validated and before XPF would open a pathname.
    if (mutation) replaceSharedName(sourcePath, mutation);

    int directoryFD = open(privateDirectory,
                           O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (directoryFD < 0) {
        *failure = errno;
        close(sourceFD);
        return false;
    }
    if (cloneCall(sourceFD, directoryFD, snapshotName, 0) != 0) {
        *failure = errno;
        close(directoryFD);
        close(sourceFD);
        return false;
    }

    int cloneFD = openat(directoryFD, snapshotName,
                         O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    struct stat cloned;
    valid = cloneFD >= 0 && fstat(cloneFD, &cloned) == 0 &&
        S_ISREG(cloned.st_mode) && cloned.st_nlink == 1 &&
        cloned.st_size == source.st_size &&
        (cloned.st_dev != source.st_dev || cloned.st_ino != source.st_ino);
    if (cloneFD >= 0) close(cloneFD);
    if (!valid) {
        (void)unlinkat(directoryFD, snapshotName, 0);
        close(directoryFD);
        close(sourceFD);
        return false;
    }
    pathJoin(snapshotPath, snapshotPathCapacity, privateDirectory, snapshotName);
    close(directoryFD);
    close(sourceFD);
    return true;
}

static void fakeXPFAndPreference(const char *snapshotPath,
                                 const uint8_t *expected,
                                 size_t length) {
    xpfStarts++;
    uint8_t observed[16];
    assert(length <= sizeof(observed));
    readExact(snapshotPath, observed, length);
    assert(memcmp(observed, expected, length) == 0);
    savedPreference = 99;
}

static void runSwapCase(const char *root, const char *name,
                        const uint8_t *original, size_t length,
                        bool useSymlink) {
    char caseDirectory[PATH_MAX], sharedDirectory[PATH_MAX];
    char privateDirectory[PATH_MAX], sourcePath[PATH_MAX];
    char snapshotPath[PATH_MAX];
    pathJoin(caseDirectory, sizeof(caseDirectory), root, name);
    pathJoin(sharedDirectory, sizeof(sharedDirectory), caseDirectory, "Documents");
    pathJoin(privateDirectory, sizeof(privateDirectory), caseDirectory, "Library");
    pathJoin(sourcePath, sizeof(sourcePath), sharedDirectory, "kernelcache");
    assert(mkdir(caseDirectory, 0700) == 0);
    assert(mkdir(sharedDirectory, 0700) == 0);
    assert(mkdir(privateDirectory, 0700) == 0);
    writeNew(sourcePath, original, length);
    Mutation mutation = {
        .replacement = "BADBAD",
        .replacementLength = 6,
        .useSymlink = useSymlink,
    };
    pathJoin(mutation.backup, sizeof(mutation.backup), sharedDirectory,
             "previous-kernelcache");
    pathJoin(mutation.replacementPath, sizeof(mutation.replacementPath),
             sharedDirectory, "replacement");
    int failure = 0;
    assert(snapshotFromValidatedFD(sourcePath, privateDirectory, "snapshot",
                                   fclonefileat, &mutation, snapshotPath,
                                   sizeof(snapshotPath), &failure));
    assert(failure == 0);
    uint8_t current[16];
    assert(length <= sizeof(current));
    if (!useSymlink) {
        readExact(sourcePath, current, mutation.replacementLength);
    } else {
        readExact(mutation.replacementPath, current, mutation.replacementLength);
    }
    assert(memcmp(current, mutation.replacement, mutation.replacementLength) == 0);
    // The old inode remains reachable through the backup name. A write to it
    // after cloning must not change the private XPF snapshot (APFS COW).
    int previousFD = open(mutation.backup, O_WRONLY | O_CLOEXEC);
    assert(previousFD >= 0);
    const uint8_t changed[] = {'C', 'H', 'A', 'N', 'G', 'E'};
    assert(pwrite(previousFD, changed, sizeof(changed), 0) == sizeof(changed));
    assert(close(previousFD) == 0);
    savedPreference = 42;
    xpfStarts = 0;
    fakeXPFAndPreference(snapshotPath, original, length);
    assert(xpfStarts == 1 && savedPreference == 99);
    assert(unlink(snapshotPath) == 0);
    puts(name);
}

static void runCloneFailure(const char *root, const char *name,
                            int errorCode) {
    char caseDirectory[PATH_MAX], sharedDirectory[PATH_MAX];
    char privateDirectory[PATH_MAX], sourcePath[PATH_MAX];
    char snapshotPath[PATH_MAX];
    pathJoin(caseDirectory, sizeof(caseDirectory), root, name);
    pathJoin(sharedDirectory, sizeof(sharedDirectory), caseDirectory, "Documents");
    pathJoin(privateDirectory, sizeof(privateDirectory), caseDirectory, "Library");
    pathJoin(sourcePath, sizeof(sourcePath), sharedDirectory, "kernelcache");
    pathJoin(snapshotPath, sizeof(snapshotPath), privateDirectory, "snapshot");
    assert(mkdir(caseDirectory, 0700) == 0);
    assert(mkdir(sharedDirectory, 0700) == 0);
    assert(mkdir(privateDirectory, 0700) == 0);
    const uint8_t original[] = {0x30, 0x84, 'A', 'A', 'A', 'A'};
    writeNew(sourcePath, original, sizeof(original));
    const char occupied[] = "KEEP";
    if (errorCode == EEXIST) {
        writeNew(snapshotPath, occupied, sizeof(occupied));
    }
    forcedError = errorCode;
    savedPreference = 42;
    xpfStarts = 0;
    int failure = 0;
    assert(!snapshotFromValidatedFD(sourcePath, privateDirectory, "snapshot",
                                    failClone, NULL, snapshotPath,
                                    sizeof(snapshotPath), &failure));
    assert(failure == errorCode && xpfStarts == 0 && savedPreference == 42);
    if (errorCode == EEXIST) {
        char unchanged[sizeof(occupied)];
        readExact(snapshotPath, unchanged, sizeof(unchanged));
        assert(memcmp(unchanged, occupied, sizeof(occupied)) == 0);
    } else {
        struct stat missing;
        assert(lstat(snapshotPath, &missing) != 0 && errno == ENOENT);
    }
    puts(name);
}

int main(int argc, char **argv) {
    assert(argc == 2);
    const char *root = argv[1];
    const uint8_t img4[] = {0x30, 0x84, 'A', 'A', 'A', 'A'};
    const uint8_t fat[] = {0xca, 0xfe, 0xba, 0xbe, 'A', 'A'};
    const uint8_t macho[] = {0xcf, 0xfa, 0xed, 0xfe, 'A', 'A'};
    runSwapCase(root, "regular-swap-img4", img4, sizeof(img4), false);
    runSwapCase(root, "symlink-swap-fat", fat, sizeof(fat), true);
    runSwapCase(root, "regular-swap-macho", macho, sizeof(macho), false);
    runCloneFailure(root, "unsupported-volume", ENOTSUP);
    runCloneFailure(root, "no-space", ENOSPC);
    runCloneFailure(root, "occupied-destination", EEXIST);
    puts("PASS: validated FD clone resists pathname replacement and clone failures do not enter XPF");
    return 0;
}
