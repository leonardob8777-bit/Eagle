#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "EagleDiagnosticSink.h"

// Swift and both native writers use this descriptor and lock for all file
// mutations. The owner remains alive until process exit, including periods
// when stdout/stderr capture is stopped.
static pthread_mutex_t sink_lock = PTHREAD_MUTEX_INITIALIZER;
static int sink_fd = -1;
static dev_t sink_dev = 0;
static ino_t sink_ino = 0;
static uint64_t sink_owner = 0;
static char sink_path[PATH_MAX];
static bool sink_uncertain = false;
static bool snapshot_active = false;
static uint64_t clear_generation = 0;
#if defined(EAGLE_DIAGNOSTIC_TESTING)
static bool fail_next_install = false;
static unsigned install_attempts = 0;
static bool fail_before_write = false;
static bool fail_after_first_byte = false;
static bool fail_snapshot_after_first_byte = false;
static bool pause_snapshot = false;
static bool snapshot_paused = false;
static pthread_cond_t snapshot_pause_condition = PTHREAD_COND_INITIALIZER;
#endif
static uint8_t pending[65536];
static size_t pending_length = 0;

static bool owned_inode_safe_locked(void) {
    struct stat current;
    return sink_fd >= 0 && fstat(sink_fd, &current) == 0 &&
        S_ISREG(current.st_mode) && current.st_nlink == 1 &&
        current.st_dev == sink_dev && current.st_ino == sink_ino;
}

static bool named_inode_safe_locked(void) {
    if (!sink_path[0]) return false;
    struct stat named;
    return lstat(sink_path, &named) == 0 && S_ISREG(named.st_mode) &&
        named.st_nlink == 1 && named.st_dev == sink_dev &&
        named.st_ino == sink_ino;
}

static int write_locked(const uint8_t *cursor, size_t length) {
#if defined(EAGLE_DIAGNOSTIC_TESTING)
    if (fail_before_write) {
        fail_before_write = false;
        errno = ENOSPC;
        return -1;
    }
#endif
    size_t written = 0;
    while (written < length) {
        size_t requested = length - written;
#if defined(EAGLE_DIAGNOSTIC_TESTING)
        if (fail_after_first_byte && requested > 1) requested = 1;
#endif
        ssize_t count = write(sink_fd, cursor + written, requested);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return -1;
        written += (size_t)count;
#if defined(EAGLE_DIAGNOSTIC_TESTING)
        if (fail_after_first_byte) {
            fail_after_first_byte = false;
            return -1;
        }
#endif
    }
    return 0;
}

// One Swift logger owns this process-wide sink, including the period before
// the first safe file open. A second instance must not adopt queued bytes.
int eagle_diagnostic_sink_claim(uint64_t owner) {
    if (owner == 0) return -1;
    pthread_mutex_lock(&sink_lock);
    int result = 0;
    if (sink_owner == 0) sink_owner = owner;
    else if (sink_owner != owner) result = -1;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

int eagle_diagnostic_sink_install(int borrowed_fd, uint64_t owner,
                                  int reset_for_new_session, const char *current_path) {
    if (borrowed_fd < 0 || owner == 0 || !current_path || !*current_path ||
        strnlen(current_path, sizeof(sink_path)) >= sizeof(sink_path)) {
        errno = EINVAL;
        return -1;
    }
#if defined(EAGLE_DIAGNOSTIC_TESTING)
    pthread_mutex_lock(&sink_lock);
    install_attempts++;
    bool injected_failure = fail_next_install;
    fail_next_install = false;
    pthread_mutex_unlock(&sink_lock);
    if (injected_failure) {
        errno = EMFILE;
        return -1;
    }
#endif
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
        bool same = sink_dev == opened.st_dev && sink_ino == opened.st_ino &&
            strcmp(sink_path, current_path) == 0 && named_inode_safe_locked();
        pthread_mutex_unlock(&sink_lock);
        close(owned);
        return same && !reset_for_new_session ? 0 : -1;
    }
    struct stat named;
    if (lstat(current_path, &named) != 0 || !S_ISREG(named.st_mode) ||
        named.st_nlink != 1 || named.st_dev != opened.st_dev ||
        named.st_ino != opened.st_ino) {
        pthread_mutex_unlock(&sink_lock);
        close(owned);
        errno = EACCES;
        return -1;
    }
    sink_fd = owned;
    sink_dev = opened.st_dev;
    sink_ino = opened.st_ino;
    memcpy(sink_path, current_path, strlen(current_path) + 1);
    // Rotation may have preserved the previous session, but native messages
    // may already be queued. Reset the new session before draining that queue.
    if (reset_for_new_session) {
        if (ftruncate(sink_fd, 0) != 0) {
            sink_uncertain = true;
            pthread_mutex_unlock(&sink_lock);
            return -1;
        }
        clear_generation++;
        if (fsync(sink_fd) != 0) {
            sink_uncertain = true;
            pthread_mutex_unlock(&sink_lock);
            return -1;
        }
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

int eagle_diagnostic_sink_append(const void *bytes, size_t length, int synchronize) {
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
    if (!owned_inode_safe_locked() || !named_inode_safe_locked()) {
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

int eagle_diagnostic_sink_clear(void) {
    pthread_mutex_lock(&sink_lock);
    if (snapshot_active) {
        pthread_mutex_unlock(&sink_lock);
        errno = EBUSY;
        return -1;
    }
    if (sink_uncertain) {
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (sink_fd < 0) {
        pthread_mutex_unlock(&sink_lock);
        errno = EAGAIN;
        return -1; // No owned file exists; preserve the pending evidence.
    }
    if (!owned_inode_safe_locked() || !named_inode_safe_locked()) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    if (ftruncate(sink_fd, 0) != 0) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    clear_generation++;
    if (fsync(sink_fd) != 0) {
        sink_uncertain = true;
        pthread_mutex_unlock(&sink_lock);
        return -1;
    }
    pthread_mutex_unlock(&sink_lock);
    return 0;
}

int eagle_diagnostic_sink_sync(void) {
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

int eagle_diagnostic_sink_is_uncertain(void) {
    pthread_mutex_lock(&sink_lock);
    int result = sink_uncertain ? 1 : 0;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

// 0: active file, 1: waiting for a safe file, 2: quarantined. This is an
// availability status, not a claim that an unsynchronized write is durable.
int eagle_diagnostic_sink_state(void) {
    pthread_mutex_lock(&sink_lock);
    int result = sink_uncertain ? 2 :
        (sink_fd < 0 ? 1 :
            (!owned_inode_safe_locked() ? 2 :
             (named_inode_safe_locked() ? 0 : 3)));
    pthread_mutex_unlock(&sink_lock);
    return result;
}

size_t eagle_diagnostic_sink_pending_bytes(void) {
    pthread_mutex_lock(&sink_lock);
    size_t result = pending_length;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

// Native appends may continue while a user-initiated snapshot copies a fixed
// prefix. Clear rejects EBUSY for the brief life of the snapshot; it never
// waits behind the copy while a Prepare worker is writing diagnostics.
int eagle_diagnostic_sink_snapshot_to_fd(uint64_t owner, const char *current_path,
                                         int destination_fd, size_t maximum_bytes) {
    if (!current_path || !*current_path || destination_fd < 0 || maximum_bytes == 0) {
        errno = EINVAL;
        return -1;
    }
    pthread_mutex_lock(&sink_lock);
    if (snapshot_active) {
        pthread_mutex_unlock(&sink_lock);
        errno = EBUSY;
        return -1;
    }
    if (sink_uncertain || sink_fd < 0 || owner != sink_owner ||
        !owned_inode_safe_locked() || !named_inode_safe_locked() ||
        strcmp(current_path, sink_path) != 0) {
        pthread_mutex_unlock(&sink_lock);
        errno = EACCES;
        return -1;
    }
    struct stat owned;
    struct stat destination;
    if (fstat(sink_fd, &owned) != 0 || fstat(destination_fd, &destination) != 0) {
        int failure = errno;
        pthread_mutex_unlock(&sink_lock);
        errno = failure;
        return -1;
    }
    if (owned.st_size < 0 || (uint64_t)owned.st_size > maximum_bytes) {
        pthread_mutex_unlock(&sink_lock);
        errno = EFBIG;
        return -1;
    }
    int destination_flags = fcntl(destination_fd, F_GETFL);
    if (!S_ISREG(destination.st_mode) || destination.st_nlink != 1 ||
        destination_flags < 0 || (destination_flags & O_ACCMODE) != O_RDWR ||
        (destination.st_dev == sink_dev && destination.st_ino == sink_ino)) {
        pthread_mutex_unlock(&sink_lock);
        errno = EACCES;
        return -1;
    }
    int source = open(current_path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    struct stat readable;
    if (source < 0 || fstat(source, &readable) != 0) {
        int failure = errno;
        if (source >= 0) close(source);
        pthread_mutex_unlock(&sink_lock);
        errno = failure;
        return -1;
    }
    if (!S_ISREG(readable.st_mode) || readable.st_nlink != 1 ||
        readable.st_dev != sink_dev || readable.st_ino != sink_ino) {
        close(source);
        pthread_mutex_unlock(&sink_lock);
        errno = EACCES;
        return -1;
    }
    const off_t snapshot_size = owned.st_size;
    const uint64_t snapshot_generation = clear_generation;
#if defined(EAGLE_DIAGNOSTIC_TESTING)
    bool fail_this_snapshot = fail_snapshot_after_first_byte;
    fail_snapshot_after_first_byte = false;
#endif
    snapshot_active = true;
    pthread_mutex_unlock(&sink_lock);

#if defined(EAGLE_DIAGNOSTIC_TESTING)
    pthread_mutex_lock(&sink_lock);
    if (pause_snapshot) {
        snapshot_paused = true;
        pthread_cond_broadcast(&snapshot_pause_condition);
        while (pause_snapshot) {
            pthread_cond_wait(&snapshot_pause_condition, &sink_lock);
        }
        snapshot_paused = false;
    }
    pthread_mutex_unlock(&sink_lock);
#endif

    int result = 0;
    int failure = 0;
    if (ftruncate(destination_fd, 0) != 0) {
        result = -1;
        failure = errno;
    }
    uint8_t buffer[64 * 1024];
    off_t offset = 0;
    while (result == 0 && offset < snapshot_size) {
        size_t requested = (size_t)(snapshot_size - offset);
        if (requested > sizeof(buffer)) requested = sizeof(buffer);
        ssize_t count = pread(source, buffer, requested, offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) {
            result = -1;
            failure = count < 0 ? errno : EIO;
            break;
        }
        size_t consumed = 0;
        while (consumed < (size_t)count) {
#if defined(EAGLE_DIAGNOSTIC_TESTING)
            if (fail_this_snapshot && consumed > 0) {
                result = -1;
                failure = EIO;
                break;
            }
            size_t write_length = fail_this_snapshot ? 1 : (size_t)count - consumed;
#else
            size_t write_length = (size_t)count - consumed;
#endif
            ssize_t written = write(destination_fd, buffer + consumed, write_length);
            if (written < 0 && errno == EINTR) continue;
            if (written <= 0) {
                result = -1;
                failure = written < 0 ? errno : EIO;
                break;
            }
            consumed += (size_t)written;
        }
        offset += count;
    }
    // Detect in-place edits from outside the Eagle sink while the lock was
    // released. Eagle appends may grow the file, but cannot change this prefix.
    uint8_t check[64 * 1024];
    offset = 0;
    while (result == 0 && offset < snapshot_size) {
        size_t requested = (size_t)(snapshot_size - offset);
        if (requested > sizeof(check)) requested = sizeof(check);
        ssize_t source_count = pread(source, buffer, requested, offset);
        if (source_count < 0 && errno == EINTR) continue;
        ssize_t copy_count = pread(destination_fd, check, requested, offset);
        if (copy_count < 0 && errno == EINTR) continue;
        if (source_count != (ssize_t)requested || copy_count != source_count ||
            memcmp(buffer, check, requested) != 0) {
            result = -1;
            failure = EIO;
            break;
        }
        offset += source_count;
    }
    if (result == 0 && fsync(destination_fd) != 0) {
        result = -1;
        failure = errno;
    }

    // A later append is fine: the copied prefix is stable. A clear, failure,
    // replacement pathname or shrink makes the export incomplete instead.
    pthread_mutex_lock(&sink_lock);
    struct stat final_source;
    bool source_valid = !sink_uncertain && owner == sink_owner &&
        clear_generation == snapshot_generation && owned_inode_safe_locked() &&
        named_inode_safe_locked() &&
        fstat(source, &final_source) == 0 &&
        final_source.st_size >= snapshot_size &&
        final_source.st_dev == sink_dev && final_source.st_ino == sink_ino;
    int named = open(current_path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    struct stat final_name;
    bool name_valid = named >= 0 && fstat(named, &final_name) == 0 &&
        S_ISREG(final_name.st_mode) && final_name.st_nlink == 1 &&
        final_name.st_dev == sink_dev && final_name.st_ino == sink_ino;
    if (named >= 0) close(named);
    snapshot_active = false;
    pthread_mutex_unlock(&sink_lock);
    close(source);
    if (result == 0 && (!source_valid || !name_valid)) {
        result = -1;
        failure = ESTALE;
    }
    if (result != 0) errno = failure;
    return result;
}

#if defined(EAGLE_DIAGNOSTIC_TESTING)
void eagle_diagnostic_sink_fail_next_install(void) {
    pthread_mutex_lock(&sink_lock);
    fail_next_install = true;
    pthread_mutex_unlock(&sink_lock);
}

unsigned eagle_diagnostic_sink_test_install_attempts(void) {
    pthread_mutex_lock(&sink_lock);
    unsigned result = install_attempts;
    pthread_mutex_unlock(&sink_lock);
    return result;
}

void eagle_diagnostic_sink_fail_after_first_byte(void) {
    pthread_mutex_lock(&sink_lock);
    fail_after_first_byte = true;
    pthread_mutex_unlock(&sink_lock);
}

void eagle_diagnostic_sink_fail_before_write(void) {
    pthread_mutex_lock(&sink_lock);
    fail_before_write = true;
    pthread_mutex_unlock(&sink_lock);
}

void eagle_diagnostic_sink_fail_snapshot_after_first_byte(void) {
    pthread_mutex_lock(&sink_lock);
    fail_snapshot_after_first_byte = true;
    pthread_mutex_unlock(&sink_lock);
}

void eagle_diagnostic_sink_test_pause_next_snapshot(void) {
    pthread_mutex_lock(&sink_lock);
    pause_snapshot = true;
    snapshot_paused = false;
    pthread_mutex_unlock(&sink_lock);
}

void eagle_diagnostic_sink_test_wait_snapshot_pause(void) {
    pthread_mutex_lock(&sink_lock);
    while (!snapshot_paused) {
        pthread_cond_wait(&snapshot_pause_condition, &sink_lock);
    }
    pthread_mutex_unlock(&sink_lock);
}

void eagle_diagnostic_sink_test_resume_snapshot(void) {
    pthread_mutex_lock(&sink_lock);
    pause_snapshot = false;
    pthread_cond_broadcast(&snapshot_pause_condition);
    pthread_mutex_unlock(&sink_lock);
}
#endif
