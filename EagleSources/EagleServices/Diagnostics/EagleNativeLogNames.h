#ifndef EAGLE_NATIVE_LOG_NAMES_H
#define EAGLE_NATIVE_LOG_NAMES_H

#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// Keep in sync with EagleLogFiles.currentFilename (checked by the log fixture).
#define EAGLE_CURRENT_LOG_FILENAME @"eagle.log"

// The log path is in Documents, which can receive user-supplied entries.
// Never follow a link or open a special file from either native writer.
static inline int EagleOpenNativeLogFile(const char *path) {
    if (!path || !*path) {
        errno = EINVAL;
        return -1;
    }
    const int flags = O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC;
    int fd = open(path, flags);
    if (fd < 0 && errno == ENOENT) {
        fd = open(path, flags | O_CREAT | O_EXCL, 0600);
        if (fd < 0 && errno == EEXIST) fd = open(path, flags);
    }
    if (fd < 0) return -1;
    struct stat status;
    if (fstat(fd, &status) != 0) {
        const int saved_errno = errno;
        close(fd);
        errno = saved_errno;
        return -1;
    }
    if (!S_ISREG(status.st_mode) || status.st_nlink != 1) {
        close(fd);
        errno = EINVAL;
        return -1;
    }
    return fd;
}

#endif
