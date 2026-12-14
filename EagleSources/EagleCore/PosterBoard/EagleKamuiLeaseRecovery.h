// Recovery of Eagle's temporary App Group Caches lease. Pure POSIX so the
// exact file operation can be exercised with temporary directories on macOS.
#ifndef EAGLE_KAMUI_LEASE_RECOVERY_H
#define EAGLE_KAMUI_LEASE_RECOVERY_H

#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef enum {
    EKLeaseRecoveryClean = 0,
    EKLeaseRecoveryRestored = 1,
    EKLeaseRecoveryBlocked = 2,
    EKLeaseRecoveryFailed = 3,
} EKLeaseRecoveryOutcome;

static inline int EKLeaseIsUUID(const char *value) {
    if (strlen(value) != 36) return 0;
    for (int i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (value[i] != '-') return 0;
        } else if (!((value[i] >= '0' && value[i] <= '9') ||
                     (value[i] >= 'a' && value[i] <= 'f') ||
                     (value[i] >= 'A' && value[i] <= 'F'))) {
            return 0;
        }
    }
    return 1;
}

static inline int EKLeaseIsPosterBoardContainer(const char *target) {
    static const char *const roots[] = {
        "/var/mobile/Containers/Data/Application/",
        "/private/var/mobile/Containers/Data/Application/",
    };
    for (size_t i = 0; i < sizeof(roots) / sizeof(roots[0]); ++i) {
        size_t length = strlen(roots[i]);
        if (strncmp(target, roots[i], length) == 0 &&
            EKLeaseIsUUID(target + length)) return 1;
    }
    return 0;
}

// Do not remove an unowned symlink. A backup directory is the ownership
// marker left by Eagle's move-before-link sequence. The target must also be
// a single PosterBoard container UUID, not a descendant or another path.
typedef void (*EKLeaseBeforeRename)(const char *caches, void *context);

static inline EKLeaseRecoveryOutcome EKLeaseRecoverCachesWithHook(
    const char *caches, const char *backup,
    EKLeaseBeforeRename beforeRename, void *context) {
    struct stat original;
    if (lstat(backup, &original) != 0) {
        if (errno != ENOENT) return EKLeaseRecoveryFailed;
        struct stat current;
        if (lstat(caches, &current) == 0)
            return S_ISDIR(current.st_mode) ? EKLeaseRecoveryClean : EKLeaseRecoveryBlocked;
        return errno == ENOENT ? EKLeaseRecoveryClean : EKLeaseRecoveryFailed;
    }
    if (!S_ISDIR(original.st_mode)) return EKLeaseRecoveryBlocked;

    struct stat current;
    if (lstat(caches, &current) == 0) {
        if (!S_ISLNK(current.st_mode)) return EKLeaseRecoveryBlocked;
        char target[PATH_MAX];
        ssize_t length = readlink(caches, target, sizeof(target) - 1);
        if (length < 0) return EKLeaseRecoveryFailed;
        target[length] = '\0';
        if (!EKLeaseIsPosterBoardContainer(target)) return EKLeaseRecoveryBlocked;
        struct stat checked;
        if (lstat(caches, &checked) != 0) return EKLeaseRecoveryFailed;
        if (!S_ISLNK(checked.st_mode) || checked.st_dev != current.st_dev ||
            checked.st_ino != current.st_ino) return EKLeaseRecoveryBlocked;
        if (unlink(caches) != 0) return EKLeaseRecoveryFailed;
    } else if (errno != ENOENT) {
        return EKLeaseRecoveryFailed;
    }

    // Exclusive rename never overwrites a cache directory created by another
    // process between unlink and restoration.
    if (beforeRename) beforeRename(caches, context);
    if (renamex_np(backup, caches, RENAME_EXCL) != 0) return EKLeaseRecoveryFailed;
    struct stat restored;
    if (lstat(caches, &restored) != 0) return EKLeaseRecoveryFailed;
    if (!S_ISDIR(restored.st_mode) || restored.st_dev != original.st_dev ||
        restored.st_ino != original.st_ino) {
        errno = EAGAIN;
        return EKLeaseRecoveryFailed;
    }
    return EKLeaseRecoveryRestored;
}

static inline EKLeaseRecoveryOutcome EKLeaseRecoverCaches(const char *caches,
                                                            const char *backup) {
    return EKLeaseRecoverCachesWithHook(caches, backup, NULL, NULL);
}

#endif
