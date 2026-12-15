#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Laboratory candidate only. Swift and both extracted native writers call
// these same functions; the one descriptor and lock own all file mutations.
static pthread_mutex_t sink_lock = PTHREAD_MUTEX_INITIALIZER;
static int sink_fd = -1;
static dev_t sink_dev = 0;
static ino_t sink_ino = 0;
static uint64_t sink_owner = 0;
static bool sink_uncertain = false;
static bool fail_before_write = false;
static bool fail_after_first_byte = false;
static uint8_t pending[65536];
static size_t pending_length = 0;

static bool owned_inode_safe_locked(void) {
    struct stat current;
    return sink_fd >= 0 && fstat(sink_fd, &current) == 0 &&
        S_ISREG(current.st_mode) && current.st_nlink == 1 &&
        current.st_dev == sink_dev && current.st_ino == sink_ino;
}

static int write_locked(const uint8_t *cursor, size_t length) {
    if (fail_before_write) {
        fail_before_write = false;
        errno = ENOSPC;
        return -1;
    }
    size_t written = 0;
    while (written < length) {
        size_t requested = length - written;
        if (fail_after_first_byte && requested > 1) requested = 1;
        ssize_t count = write(sink_fd, cursor + written, requested);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return -1;
        written += (size_t)count;
        if (fail_after_first_byte) {
            fail_after_first_byte = false;
            return -1;
        }
    }
    return 0;
}

// One Swift logger owns this process-wide sink, including the period before
// the first safe file open. A second instance must not adopt queued bytes.
int eagle_candidate_claim(uint64_t owner) {
    if (owner == 0) return -1;
    pthread_mutex_lock(&sink_lock);
    int result = 0;
    if (sink_owner == 0) sink_owner = owner;
    else if (sink_owner != owner) result = -1;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

int eagle_candidate_install(int borrowed_fd, uint64_t owner, int reset_for_new_session) {
    if (borrowed_fd < 0 || owner == 0) return -1;
    int owned = fcntl(borrowed_fd, F_DUPFD_CLOEXEC, STDERR_FILENO + 1);
    if (owned < 0) return -1;
    struct stat opened;
    int flags = fcntl(owned, F_GETFL);
    if (fstat(owned, &opened) != 0 || !S_ISREG(opened.st_mode) ||
        opened.st_nlink != 1 || flags < 0 || !(flags & O_APPEND) ||
        (flags & O_ACCMODE) == O_RDONLY) {
        close(owned);
        return -1;
    }
    pthread_mutex_lock(&sink_lock);
    if (sink_uncertain || sink_owner != owner) {
        pthread_mutex_unlock(&sink_lock);
        close(owned);
        return -1;
    }
    if (sink_fd >= 0) {
        bool same = sink_dev == opened.st_dev && sink_ino == opened.st_ino;
        pthread_mutex_unlock(&sink_lock);
        close(owned);
        return same && !reset_for_new_session ? 0 : -1;
    }
    sink_fd = owned;
    sink_dev = opened.st_dev;
    sink_ino = opened.st_ino;
    // Rotation may have preserved the previous session, but native messages
    // may already be queued. Reset the new session before draining that queue.
    if (reset_for_new_session &&
        (ftruncate(sink_fd, 0) != 0 || fsync(sink_fd) != 0)) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (pending_length != 0) {
        if (write_locked(pending, pending_length) != 0 || fsync(sink_fd) != 0) {
            sink_uncertain = true;
            pthread_mutex_unlock(&sink_lock);
            return -1;
        }
        pending_length = 0;
    }
    pthread_mutex_unlock(&sink_lock);
    return 0;
}

int eagle_candidate_append(const void *bytes, size_t length, int synchronize) {
    if (!bytes || length == 0) return -1;
    pthread_mutex_lock(&sink_lock);
    if (sink_uncertain) {
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (sink_fd < 0) {
        if (length > sizeof(pending) - pending_length) {
            sink_uncertain = true;
            pthread_mutex_unlock(&sink_lock);
            return -1;
        }
        memcpy(pending + pending_length, bytes, length);
        pending_length += length;
        pthread_mutex_unlock(&sink_lock);
        return 1; // Queued in memory, not durably written.
    }
    if (!owned_inode_safe_locked()) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (write_locked(bytes, length) != 0) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (synchronize && fsync(sink_fd) != 0) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    pthread_mutex_unlock(&sink_lock);
    return 0;
}

int eagle_candidate_clear(void) {
    pthread_mutex_lock(&sink_lock);
    if (sink_uncertain) {
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (sink_fd < 0) {
        memset(pending, 0, pending_length);
        pending_length = 0;
        pthread_mutex_unlock(&sink_lock);
        return 1; // Pending memory cleared; no log file exists yet.
    }
    if (!owned_inode_safe_locked()) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (ftruncate(sink_fd, 0) != 0 || fsync(sink_fd) != 0) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    pthread_mutex_unlock(&sink_lock);
    return 0;
}

int eagle_candidate_sync(void) {
    pthread_mutex_lock(&sink_lock);
    if (sink_fd < 0 || sink_uncertain) {
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (!owned_inode_safe_locked()) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    int result = fsync(sink_fd) == 0 ? 0 : -1;
    if (result != 0) sink_uncertain = true;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

int eagle_candidate_is_uncertain(void) {
    pthread_mutex_lock(&sink_lock);
    int result = sink_uncertain ? 1 : 0;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

// 0: active file, 1: waiting for a safe file, 2: quarantined. This is an
// availability status, not a claim that an unsynchronized write is durable.
int eagle_candidate_state(void) {
    pthread_mutex_lock(&sink_lock);
    int result = sink_uncertain ? 2 : (sink_fd < 0 ? 1 : 0);
    pthread_mutex_unlock(&sink_lock);
    return result;
}

size_t eagle_candidate_pending_bytes(void) {
    pthread_mutex_lock(&sink_lock);
    size_t result = pending_length;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

void eagle_candidate_fail_after_first_byte(void) {
    pthread_mutex_lock(&sink_lock);
    fail_after_first_byte = true;
    pthread_mutex_unlock(&sink_lock);
}

void eagle_candidate_fail_before_write(void) {
    pthread_mutex_lock(&sink_lock);
    fail_before_write = true;
    pthread_mutex_unlock(&sink_lock);
}
