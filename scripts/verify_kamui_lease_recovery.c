#include "EagleKamuiLeaseRecovery.h"
#include <fcntl.h>
#include <stdlib.h>

static const char *posterBoard =
    "/var/mobile/Containers/Data/Application/01234567-89AB-CDEF-0123-456789ABCDEF";

#define CHECK(value) do { if (!(value)) { \
    fprintf(stderr, "failed at line %d: %s (errno=%d)\n", __LINE__, #value, errno); \
    exit(1); \
} } while (0)

typedef struct {
    char library[PATH_MAX];
    char caches[PATH_MAX];
    char backup[PATH_MAX];
    char sentinel[PATH_MAX];
} Paths;

static Paths paths(const char *root, const char *name) {
    Paths p;
    char directory[PATH_MAX];
    CHECK(snprintf(directory, sizeof(directory), "%s/%s", root, name) > 0);
    CHECK(mkdir(directory, 0700) == 0);
    CHECK(snprintf(p.library, sizeof(p.library), "%s/Library", directory) > 0);
    CHECK(mkdir(p.library, 0700) == 0);
    CHECK(snprintf(p.caches, sizeof(p.caches), "%s/Caches", p.library) > 0);
    CHECK(snprintf(p.backup, sizeof(p.backup), "%s/Caches.eagle-kamui-original", p.library) > 0);
    CHECK(snprintf(p.sentinel, sizeof(p.sentinel), "%s/sentinel", p.caches) > 0);
    return p;
}

static void create_cache(Paths p) {
    CHECK(mkdir(p.caches, 0700) == 0);
    int fd = open(p.sentinel, O_CREAT | O_EXCL | O_WRONLY, 0600);
    CHECK(fd >= 0);
    CHECK(write(fd, "owned", 5) == 5);
    CHECK(close(fd) == 0);
}

static int exists_as(const char *path, mode_t kind) {
    struct stat st;
    return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == kind;
}

static void check_link(const char *path, const char *target) {
    char observed[PATH_MAX];
    ssize_t n = readlink(path, observed, sizeof(observed) - 1);
    CHECK(n >= 0);
    observed[n] = '\0';
    CHECK(strcmp(observed, target) == 0);
}

static void concurrent_cache(const char *path, void *context) {
    (void)context;
    CHECK(mkdir(path, 0700) == 0);
    char foreign[PATH_MAX];
    CHECK(snprintf(foreign, sizeof(foreign), "%s/foreign", path) > 0);
    int fd = open(foreign, O_CREAT | O_EXCL | O_WRONLY, 0600);
    CHECK(fd >= 0);
    CHECK(write(fd, "new", 3) == 3);
    CHECK(close(fd) == 0);
}

int main(int argc, char **argv) {
    CHECK(argc == 2);
    CHECK(EKLeaseIsPosterBoardContainer(posterBoard));
    CHECK(EKLeaseIsPosterBoardContainer(
        "/private/var/mobile/Containers/Data/Application/01234567-89AB-CDEF-0123-456789ABCDEF"));
    CHECK(!EKLeaseIsPosterBoardContainer("/tmp/unrelated-user-cache"));
    CHECK(!EKLeaseIsPosterBoardContainer(
        "/var/mobile/Containers/Data/Application/01234567-89AB-CDEF-0123-456789ABCDEF/Library"));
    CHECK(!EKLeaseIsPosterBoardContainer(
        "/var/mobile/Containers/Data/Application/01234567-89AB-CDEF-0123-456789ABCDE"));

    Paths normal = paths(argv[1], "normal");
    create_cache(normal);
    CHECK(EKLeaseRecoverCaches(normal.caches, normal.backup) == EKLeaseRecoveryClean);
    CHECK(exists_as(normal.caches, S_IFDIR));
    CHECK(exists_as(normal.sentinel, S_IFREG));

    Paths linked = paths(argv[1], "interrupted-link");
    create_cache(linked);
    struct stat original;
    CHECK(lstat(linked.caches, &original) == 0);
    CHECK(rename(linked.caches, linked.backup) == 0);
    CHECK(symlink(posterBoard, linked.caches) == 0);
    CHECK(EKLeaseRecoverCaches(linked.caches, linked.backup) == EKLeaseRecoveryRestored);
    struct stat restored;
    CHECK(lstat(linked.caches, &restored) == 0);
    CHECK(S_ISDIR(restored.st_mode) && restored.st_ino == original.st_ino);
    CHECK(exists_as(linked.sentinel, S_IFREG));
    CHECK(lstat(linked.backup, &restored) != 0 && errno == ENOENT);
    CHECK(EKLeaseRecoverCaches(linked.caches, linked.backup) == EKLeaseRecoveryClean);

    Paths beforeLink = paths(argv[1], "interrupted-before-link");
    create_cache(beforeLink);
    CHECK(rename(beforeLink.caches, beforeLink.backup) == 0);
    CHECK(EKLeaseRecoverCaches(beforeLink.caches, beforeLink.backup) == EKLeaseRecoveryRestored);
    CHECK(exists_as(beforeLink.sentinel, S_IFREG));

    Paths unrelated = paths(argv[1], "unrelated-link");
    CHECK(symlink("/tmp/unrelated-user-cache", unrelated.caches) == 0);
    CHECK(EKLeaseRecoverCaches(unrelated.caches, unrelated.backup) == EKLeaseRecoveryBlocked);
    check_link(unrelated.caches, "/tmp/unrelated-user-cache");

    Paths fileCache = paths(argv[1], "cache-is-file");
    int cacheFD = open(fileCache.caches, O_CREAT | O_EXCL | O_WRONLY, 0600);
    CHECK(cacheFD >= 0 && close(cacheFD) == 0);
    CHECK(EKLeaseRecoverCaches(fileCache.caches, fileCache.backup) == EKLeaseRecoveryBlocked);
    CHECK(exists_as(fileCache.caches, S_IFREG));

    Paths wrongTarget = paths(argv[1], "wrong-target");
    CHECK(mkdir(wrongTarget.backup, 0700) == 0);
    CHECK(symlink("/tmp/unrelated-user-cache", wrongTarget.caches) == 0);
    CHECK(EKLeaseRecoverCaches(wrongTarget.caches, wrongTarget.backup) == EKLeaseRecoveryBlocked);
    check_link(wrongTarget.caches, "/tmp/unrelated-user-cache");
    CHECK(exists_as(wrongTarget.backup, S_IFDIR));

    Paths descendant = paths(argv[1], "posterboard-descendant");
    CHECK(mkdir(descendant.backup, 0700) == 0);
    char unsafe[PATH_MAX];
    CHECK(snprintf(unsafe, sizeof(unsafe), "%s/Library/Caches", posterBoard) > 0);
    CHECK(symlink(unsafe, descendant.caches) == 0);
    CHECK(EKLeaseRecoverCaches(descendant.caches, descendant.backup) == EKLeaseRecoveryBlocked);
    check_link(descendant.caches, unsafe);

    Paths conflict = paths(argv[1], "live-directory-conflict");
    create_cache(conflict);
    CHECK(mkdir(conflict.backup, 0700) == 0);
    CHECK(EKLeaseRecoverCaches(conflict.caches, conflict.backup) == EKLeaseRecoveryBlocked);
    CHECK(exists_as(conflict.sentinel, S_IFREG));
    CHECK(exists_as(conflict.backup, S_IFDIR));

    Paths fakeBackup = paths(argv[1], "symlink-backup");
    CHECK(symlink("/tmp/unrelated-user-cache", fakeBackup.backup) == 0);
    CHECK(symlink(posterBoard, fakeBackup.caches) == 0);
    CHECK(EKLeaseRecoverCaches(fakeBackup.caches, fakeBackup.backup) == EKLeaseRecoveryBlocked);
    check_link(fakeBackup.backup, "/tmp/unrelated-user-cache");
    check_link(fakeBackup.caches, posterBoard);

    Paths fileBackup = paths(argv[1], "file-backup");
    int backupFD = open(fileBackup.backup, O_CREAT | O_EXCL | O_WRONLY, 0600);
    CHECK(backupFD >= 0 && close(backupFD) == 0);
    CHECK(symlink(posterBoard, fileBackup.caches) == 0);
    CHECK(EKLeaseRecoverCaches(fileBackup.caches, fileBackup.backup) == EKLeaseRecoveryBlocked);
    CHECK(exists_as(fileBackup.backup, S_IFREG));
    check_link(fileBackup.caches, posterBoard);

    Paths replacement = paths(argv[1], "concurrent-replacement");
    create_cache(replacement);
    CHECK(rename(replacement.caches, replacement.backup) == 0);
    CHECK(symlink(posterBoard, replacement.caches) == 0);
    CHECK(EKLeaseRecoverCachesWithHook(replacement.caches, replacement.backup,
                                       concurrent_cache, NULL) == EKLeaseRecoveryFailed);
    CHECK(exists_as(replacement.caches, S_IFDIR));
    CHECK(exists_as(replacement.backup, S_IFDIR));
    char foreign[PATH_MAX];
    char originalSentinel[PATH_MAX];
    CHECK(snprintf(foreign, sizeof(foreign), "%s/foreign", replacement.caches) > 0);
    CHECK(snprintf(originalSentinel, sizeof(originalSentinel), "%s/sentinel", replacement.backup) > 0);
    CHECK(exists_as(foreign, S_IFREG));
    CHECK(exists_as(originalSentinel, S_IFREG));

    Paths absent = paths(argv[1], "absent");
    CHECK(EKLeaseRecoverCaches(absent.caches, absent.backup) == EKLeaseRecoveryClean);

    puts("PASS: interrupted KAMUI lease restored; unknown links, backups and live caches preserved");
    return 0;
}
