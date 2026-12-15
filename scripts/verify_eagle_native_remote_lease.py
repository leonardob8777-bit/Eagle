#!/usr/bin/env python3
"""Exercise the production RemoteCall lease with concurrent native callers."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


root = Path(__file__).resolve().parents[1]
lease_dir = root / app_source_path("kexploit/TaskRop")
harness = r'''
#include "EagleNativeRemoteLease.h"
#include <assert.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int old_session, internal_session, rejected_session, other_session;

typedef struct {
    pthread_mutex_t lock;
    pthread_cond_t changed;
    int stage;
    uint64_t token;
} Worker;

static void set_stage(Worker *worker, int stage) {
    assert(pthread_mutex_lock(&worker->lock) == 0);
    worker->stage = stage;
    assert(pthread_cond_broadcast(&worker->changed) == 0);
    assert(pthread_mutex_unlock(&worker->lock) == 0);
}

static void await_stage(Worker *worker, int stage) {
    assert(pthread_mutex_lock(&worker->lock) == 0);
    while (worker->stage < stage) {
        assert(pthread_cond_wait(&worker->changed, &worker->lock) == 0);
    }
    assert(pthread_mutex_unlock(&worker->lock) == 0);
}

static void *prepare_worker(void *arg) {
    Worker *worker = arg;
    assert(eagle_rc_lease_bind_worker(worker->token));
    set_stage(worker, 1);
    await_stage(worker, 2);
    assert(eagle_rc_lease_register_session(&internal_session));
    assert(!eagle_rc_lease_register_session(&rejected_session));
    set_stage(worker, 3);
    await_stage(worker, 4);
    eagle_rc_lease_finish_session(&internal_session, true);
    eagle_rc_lease_unbind_worker(worker->token);
    set_stage(worker, 5);
    return NULL;
}

static void successful_handoff(void) {
    // The expected old session may remain while the reservation is acquired.
    assert(!eagle_rc_lease_try_prepare(&old_session));
    assert(eagle_rc_lease_register_session(&old_session));
    assert(!eagle_rc_lease_try_prepare(NULL));
    uint64_t old_token = eagle_rc_lease_try_prepare(&old_session);
    assert(old_token);
    assert(!eagle_rc_lease_old_closed(old_token));
    assert(!eagle_rc_lease_register_session(&other_session));
    eagle_rc_lease_finish_session(&old_session, true);
    assert(eagle_rc_lease_old_closed(old_token));
    eagle_rc_lease_abort_prepare(old_token); // No native entry occurred.

    assert(eagle_rc_lease_begin_operation());
    assert(!eagle_rc_lease_try_prepare(NULL));
    assert(eagle_rc_lease_register_session(&other_session));
    eagle_rc_lease_finish_session(&other_session, true);
    eagle_rc_lease_end_operation();

    uint64_t token = eagle_rc_lease_try_prepare(NULL);
    assert(token && token != old_token);
    assert(eagle_rc_lease_old_closed(token));
    Worker worker = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, 0, token};
    pthread_t thread;
    assert(pthread_create(&thread, NULL, prepare_worker, &worker) == 0);
    await_stage(&worker, 1);
    assert(!eagle_rc_lease_register_session(&other_session));
    assert(!eagle_rc_lease_begin_operation());
    set_stage(&worker, 2);
    await_stage(&worker, 3);
    assert(!eagle_rc_lease_register_session(&other_session));
    set_stage(&worker, 4);
    await_stage(&worker, 5);
    assert(pthread_join(thread, NULL) == 0);
    assert(!eagle_rc_lease_finish_prepare(token + 1));
    assert(eagle_rc_lease_finish_prepare(token));

    assert(eagle_rc_lease_register_session(&other_session));
    eagle_rc_lease_finish_session(&other_session, true);
    assert(pthread_cond_destroy(&worker.changed) == 0);
    assert(pthread_mutex_destroy(&worker.lock) == 0);
}

static void browser_generation(void) {
    uint64_t observed = UINT64_MAX;
    assert(!eagle_rc_lease_snapshot_generation(NULL));
    // Zero is a valid generation before the first Prepare admission.
    assert(eagle_rc_lease_snapshot_generation(&observed) && observed == 0);
    assert(eagle_rc_lease_begin_operation_if_generation(observed));
    assert(!eagle_rc_lease_try_prepare(NULL));
    // DarkSword's existing adapter takes an ordinary nested lease.
    assert(eagle_rc_lease_begin_operation());
    eagle_rc_lease_end_operation();
    eagle_rc_lease_end_operation();

    uint64_t first = eagle_rc_lease_try_prepare(NULL);
    assert(first != 0);
    assert(!eagle_rc_lease_snapshot_generation(&observed));
    assert(!eagle_rc_lease_begin_operation_if_generation(0));
    assert(!eagle_rc_lease_begin_operation_if_generation(first));
    eagle_rc_lease_abort_prepare(first);

    // Even an admitted attempt aborted before native entry invalidates an old
    // snapshot, because its offsets could already have changed.
    assert(eagle_rc_lease_snapshot_generation(&observed) && observed == first);
    assert(!eagle_rc_lease_begin_operation_if_generation(0));
    assert(eagle_rc_lease_begin_operation_if_generation(first));
    assert(!eagle_rc_lease_try_prepare(NULL));
    eagle_rc_lease_end_operation();

    uint64_t next = eagle_rc_lease_try_prepare(NULL);
    assert(next != 0 && next != first);
    eagle_rc_lease_abort_prepare(next);
    assert(eagle_rc_lease_snapshot_generation(&observed) && observed == next);
    assert(!eagle_rc_lease_begin_operation_if_generation(first));
    puts("PASS: browser generation rejects stale and busy reads with balanced nested leases");
}

typedef struct {
    pthread_mutex_t lock;
    pthread_cond_t changed;
    int ready;
    bool go;
    uint64_t prepareToken;
    bool sessionRegistered;
} Race;

static void race_start(Race *race) {
    assert(pthread_mutex_lock(&race->lock) == 0);
    race->ready++;
    assert(pthread_cond_broadcast(&race->changed) == 0);
    while (!race->go) {
        assert(pthread_cond_wait(&race->changed, &race->lock) == 0);
    }
    assert(pthread_mutex_unlock(&race->lock) == 0);
}

static void *race_prepare(void *argument) {
    Race *race = argument;
    race_start(race);
    race->prepareToken = eagle_rc_lease_try_prepare(NULL);
    return NULL;
}

static void *race_session(void *argument) {
    Race *race = argument;
    race_start(race);
    race->sessionRegistered = eagle_rc_lease_register_session(&other_session);
    return NULL;
}

static void simultaneous_admission(void) {
    for (int attempt = 0; attempt < 200; attempt++) {
        Race race = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, 0, false, 0, false};
        pthread_t prepare, session;
        assert(pthread_create(&prepare, NULL, race_prepare, &race) == 0);
        assert(pthread_create(&session, NULL, race_session, &race) == 0);
        assert(pthread_mutex_lock(&race.lock) == 0);
        while (race.ready != 2) {
            assert(pthread_cond_wait(&race.changed, &race.lock) == 0);
        }
        race.go = true;
        assert(pthread_cond_broadcast(&race.changed) == 0);
        assert(pthread_mutex_unlock(&race.lock) == 0);
        assert(pthread_join(prepare, NULL) == 0);
        assert(pthread_join(session, NULL) == 0);
        assert((race.prepareToken != 0) != race.sessionRegistered);
        if (race.prepareToken) eagle_rc_lease_abort_prepare(race.prepareToken);
        else eagle_rc_lease_finish_session(&other_session, true);
        assert(pthread_cond_destroy(&race.changed) == 0);
        assert(pthread_mutex_destroy(&race.lock) == 0);
    }
    puts("PASS: racing Prepare and RemoteCall construction never both enter");
}

int main(int argc, char **argv) {
    assert(argc == 2);
    if (strcmp(argv[1], "handoff") == 0) {
        successful_handoff();
        puts("PASS: Prepare excludes unrelated sessions and permits one internal transfer");
    } else if (strcmp(argv[1], "failed-session") == 0) {
        assert(eagle_rc_lease_register_session(&old_session));
        eagle_rc_lease_finish_session(&old_session, false);
        assert(!eagle_rc_lease_try_prepare(&old_session));
        assert(!eagle_rc_lease_register_session(&other_session));
        assert(!eagle_rc_lease_begin_operation());
        uint64_t generation = 0;
        assert(!eagle_rc_lease_snapshot_generation(&generation));
        assert(!eagle_rc_lease_begin_operation_if_generation(0));
        puts("PASS: failed remote cleanup poisons future admission");
    } else if (strcmp(argv[1], "invalid-finish") == 0) {
        uint64_t token = eagle_rc_lease_try_prepare(NULL);
        assert(token && eagle_rc_lease_old_closed(token));
        assert(!eagle_rc_lease_finish_prepare(token));
        assert(!eagle_rc_lease_begin_operation());
        puts("PASS: incomplete Prepare poisons future admission");
    } else if (strcmp(argv[1], "race") == 0) {
        simultaneous_admission();
    } else if (strcmp(argv[1], "browser-generation") == 0) {
        browser_generation();
    } else {
        assert(false);
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-native-remote-lease-") as directory:
    fixture = Path(directory) / "fixture.c"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pthread",
         "-I", str(lease_dir), str(fixture), str(lease_dir / "EagleNativeRemoteLease.c"),
         "-o", str(binary)],
        check=True, timeout=55,
    )
    for scenario in ("handoff", "failed-session", "invalid-finish", "race", "browser-generation"):
        subprocess.run([str(binary), scenario], check=True, timeout=20)
