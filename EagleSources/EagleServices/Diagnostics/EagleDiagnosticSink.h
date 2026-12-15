#ifndef EAGLE_DIAGNOSTIC_SINK_H
#define EAGLE_DIAGNOSTIC_SINK_H

#include <stddef.h>
#include <stdint.h>

// One process owner pins the active log inode. Native writers may enqueue
// before the Swift owner appears; return 1 means in-memory, not persisted.
int eagle_diagnostic_sink_claim(uint64_t owner);
int eagle_diagnostic_sink_install(int borrowed_fd, uint64_t owner,
                                  int reset_for_new_session, const char *current_path);
int eagle_diagnostic_sink_append(const void *bytes, size_t length,
                                 int synchronize);
int eagle_diagnostic_sink_clear(void);
int eagle_diagnostic_sink_sync(void);
int eagle_diagnostic_sink_state(void); // 0 file, 1 pending, 2 incomplete, 3 name changed
size_t eagle_diagnostic_sink_pending_bytes(void);
int eagle_diagnostic_sink_snapshot_to_fd(uint64_t owner, const char *current_path,
                                         int destination_fd, size_t maximum_bytes);

#if defined(EAGLE_DIAGNOSTIC_TESTING)
void eagle_diagnostic_sink_fail_next_install(void);
unsigned eagle_diagnostic_sink_test_install_attempts(void);
void eagle_diagnostic_sink_fail_after_first_byte(void);
void eagle_diagnostic_sink_fail_before_write(void);
void eagle_diagnostic_sink_fail_snapshot_after_first_byte(void);
void eagle_diagnostic_sink_test_pause_next_snapshot(void);
void eagle_diagnostic_sink_test_wait_snapshot_pause(void);
void eagle_diagnostic_sink_test_resume_snapshot(void);
#endif

#endif
