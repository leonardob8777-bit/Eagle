#!/usr/bin/env python3
"""Check atomic Terminus session publication and failed-teardown quarantine."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
lease = root / app_source_path("kexploit/TaskRop")
harness = r'''
#include "EagleNativeRemoteLease.h"
#include <assert.h>
#include <pthread.h>
#include <sched.h>
#include <stdbool.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int terminus_identity;
static atomic_bool competitor_started;

static void *foreign_worker_check(void *arg) {
    uint64_t token = *(uint64_t *)arg;
    assert(!eagle_rc_lease_worker_owns_prepare(token));
    return NULL;
}

static uint64_t publish_session(void) {
    uint64_t token = eagle_rc_lease_try_prepare(NULL);
    assert(token && eagle_rc_lease_old_closed(token));
    assert(!eagle_rc_lease_worker_owns_prepare(token));
    assert(eagle_rc_lease_bind_worker(token));
    assert(eagle_rc_lease_worker_owns_prepare(token));
    pthread_t foreign;
    assert(pthread_create(&foreign, NULL, foreign_worker_check, &token) == 0);
    assert(pthread_join(foreign, NULL) == 0);
    eagle_rc_lease_unbind_worker(token);
    assert(!eagle_rc_lease_worker_owns_prepare(token));
    assert(eagle_rc_lease_finish_prepare_with_session(token, &terminus_identity));
    return token;
}

static void *competing_prepare(void *arg) {
    (void)arg;
    atomic_store(&competitor_started, true);
    for (int attempt = 0; attempt < 10000; attempt++) {
        uint64_t token = eagle_rc_lease_try_prepare(NULL);
        assert(token == 0);
    }
    return NULL;
}

static void active_and_clean(void) {
    uint64_t token = eagle_rc_lease_try_prepare(NULL);
    assert(token && eagle_rc_lease_old_closed(token));
    assert(eagle_rc_lease_bind_worker(token));
    eagle_rc_lease_unbind_worker(token);
    pthread_t competitor;
    assert(pthread_create(&competitor, NULL, competing_prepare, NULL) == 0);
    while (!atomic_load(&competitor_started)) sched_yield();
    assert(eagle_rc_lease_finish_prepare_with_session(token, &terminus_identity));
    assert(eagle_rc_lease_begin_operation());
    assert(eagle_rc_lease_try_prepare(&terminus_identity) == 0);
    eagle_rc_lease_end_operation();
    assert(pthread_join(competitor, NULL) == 0);

    uint64_t stop = eagle_rc_lease_try_prepare(&terminus_identity);
    assert(stop);
    assert(!eagle_rc_lease_begin_operation());
    assert(!eagle_rc_lease_register_session(&stop));
    eagle_rc_lease_finish_session(&terminus_identity, true);
    assert(eagle_rc_lease_old_closed(stop));
    assert(eagle_rc_lease_bind_worker(stop));
    eagle_rc_lease_unbind_worker(stop);
    assert(eagle_rc_lease_finish_prepare(stop));
    uint64_t next = eagle_rc_lease_try_prepare(NULL);
    assert(next);
    eagle_rc_lease_abort_prepare(next);
    puts("PASS: persistent session excludes Prepare and closes cleanly");
}

static void failed_teardown(void) {
    publish_session();
    uint64_t stop = eagle_rc_lease_try_prepare(&terminus_identity);
    assert(stop);
    eagle_rc_lease_finish_session(&terminus_identity, false);
    eagle_rc_lease_abort_prepare(stop);
    assert(eagle_rc_lease_try_prepare(NULL) == 0);
    assert(eagle_rc_lease_try_prepare(&terminus_identity) == 0);
    assert(!eagle_rc_lease_begin_operation());
    puts("PASS: failed Terminus teardown quarantines the native gate");
}

static void bad_publish(void) {
    uint64_t token = eagle_rc_lease_try_prepare(NULL);
    assert(token && eagle_rc_lease_old_closed(token));
    assert(eagle_rc_lease_bind_worker(token));
    eagle_rc_lease_unbind_worker(token);
    assert(!eagle_rc_lease_finish_prepare_with_session(token, NULL));
    assert(eagle_rc_lease_try_prepare(NULL) == 0);
    assert(!eagle_rc_lease_begin_operation());
    puts("PASS: invalid prepared-session publication poisons admission");
}

static void scoped_transaction_clean(void) {
    publish_session();
    uint64_t transaction = eagle_rc_lease_try_prepare(&terminus_identity);
    assert(transaction);
    assert(!eagle_rc_lease_begin_operation());
    assert(eagle_rc_lease_try_prepare(NULL) == 0);
    assert(eagle_rc_lease_try_prepare(&terminus_identity) == 0);
    // The published KRW session remains registered. No old_closed or worker
    // bind is performed for a scoped operation within that session.
    eagle_rc_lease_abort_prepare(transaction);
    assert(eagle_rc_lease_begin_operation());
    eagle_rc_lease_end_operation();
    uint64_t stop = eagle_rc_lease_try_prepare(&terminus_identity);
    assert(stop);
    eagle_rc_lease_finish_session(&terminus_identity, true);
    assert(eagle_rc_lease_old_closed(stop));
    assert(eagle_rc_lease_bind_worker(stop));
    eagle_rc_lease_unbind_worker(stop);
    assert(eagle_rc_lease_finish_prepare(stop));
    puts("PASS: scoped transaction excludes operations and preserves KRW session");
}

static void scoped_transaction_uncertain(void) {
    publish_session();
    uint64_t transaction = eagle_rc_lease_try_prepare(&terminus_identity);
    assert(transaction);
    eagle_rc_lease_finish_session(&terminus_identity, false);
    eagle_rc_lease_abort_prepare(transaction);
    assert(!eagle_rc_lease_begin_operation());
    assert(eagle_rc_lease_try_prepare(NULL) == 0);
    assert(eagle_rc_lease_try_prepare(&terminus_identity) == 0);
    puts("PASS: uncertain scoped transaction quarantines the native gate");
}

int main(int argc, char **argv) {
    assert(argc == 2);
    if (strcmp(argv[1], "clean") == 0) active_and_clean();
    else if (strcmp(argv[1], "failed") == 0) failed_teardown();
    else if (strcmp(argv[1], "invalid") == 0) bad_publish();
    else if (strcmp(argv[1], "scoped-clean") == 0) scoped_transaction_clean();
    else if (strcmp(argv[1], "scoped-uncertain") == 0) scoped_transaction_uncertain();
    else assert(false);
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="terminus-session-lease-") as directory:
    fixture = Path(directory) / "fixture.c"
    binary = Path(directory) / "verify"
    fixture.write_text(harness)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pthread",
         "-I", str(lease), str(fixture), str(lease / "EagleNativeRemoteLease.c"),
         "-o", str(binary)], check=True, timeout=55,
    )
    for scenario in ("clean", "failed", "invalid",
                     "scoped-clean", "scoped-uncertain"):
        subprocess.run([str(binary), scenario], check=True, timeout=20)
