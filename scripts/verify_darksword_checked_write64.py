#!/usr/bin/env python3
"""Exercise the production checked 64-bit KRW writer with mocked sockets.

This fixture compiles only the writer. It never starts DarkSword or accesses a
device kernel. The socket mock exposes the 32-byte read/modify/write span.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, signature: str) -> str:
    marker = signature + " {"
    assert source.count(marker) == 1, signature
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(source), signature
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/darksword.m")).read_text()
writer = function(
    source,
    "bool ds_kwrite64_checked_compare(uint64_t address, uint64_t expected, uint64_t desired)",
)

fixture = r'''
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>

#define EARLY_KRW_LENGTH 0x20ULL
#define IPPROTO_ICMPV6 58
#define ICMP6_FILTER 18
#define MEMORY_BASE 0x2000ULL
#define ADDRESS_A (MEMORY_BASE + 0x10ULL)
#define ADDRESS_B (MEMORY_BASE + 0x80ULL)
#define ORIGINAL 0xAABBCCDDEEFF0011ULL
#define DESIRED 0x1122334455667788ULL

typedef enum {
    FaultNone,
    FaultSelectInitial,
    FaultReadInitial,
    FaultShortInitial,
    FaultWrite,
    FaultWriteAfterMutation,
    FaultSelectVerify,
    FaultReadVerify,
    FaultShortVerify,
    FaultVerifyMismatch,
} Fault;

static bool g_ds_ready = true;
static int control_socket = 11, rw_socket = 12;
static pthread_mutex_t krwLock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t kernel_bytes[256];
static _Atomic uint64_t selected_target;
static _Atomic int select_calls, read_calls, write_calls, first_selected;
static Fault fault;
static bool pause_first_selection;

static bool ds_isvalid(uint64_t address) {
    return address >= 0x1000 && address < 0x1000000;
}

static size_t offset_for(uint64_t address, size_t length) {
    assert(address >= MEMORY_BASE);
    size_t offset = (size_t)(address - MEMORY_BASE);
    assert(offset <= sizeof(kernel_bytes));
    assert(length <= sizeof(kernel_bytes) - offset);
    return offset;
}

static void field_set(uint64_t address, uint64_t value) {
    memcpy(kernel_bytes + offset_for(address, sizeof(value)), &value, sizeof(value));
}

static uint64_t field_get(uint64_t address) {
    uint64_t value = 0;
    memcpy(&value, kernel_bytes + offset_for(address, sizeof(value)), sizeof(value));
    return value;
}

static int fixture_setsockopt(int socket, int level, int name,
                              const void *data, socklen_t length) {
    assert(level == IPPROTO_ICMPV6 && name == ICMP6_FILTER);
    assert(data && length == EARLY_KRW_LENGTH);
    if (socket == control_socket) {
        int call = atomic_fetch_add(&select_calls, 1) + 1;
        if ((fault == FaultSelectInitial && call == 1) ||
            (fault == FaultSelectVerify && call == 2)) {
            errno = EIO;
            return -1;
        }
        uint64_t address = 0;
        memcpy(&address, data, sizeof(address));
        atomic_store(&selected_target, address);
        if (pause_first_selection && call == 1) {
            atomic_store(&first_selected, 1);
            struct timespec delay = { .tv_sec = 0, .tv_nsec = 100000000 };
            nanosleep(&delay, NULL);
        }
        return 0;
    }
    assert(socket == rw_socket);
    atomic_fetch_add(&write_calls, 1);
    if (fault == FaultWrite) {
        errno = EIO;
        return -1;
    }
    uint64_t address = atomic_load(&selected_target);
    memcpy(kernel_bytes + offset_for(address, EARLY_KRW_LENGTH), data,
           EARLY_KRW_LENGTH);
    if (fault == FaultWriteAfterMutation) {
        errno = EIO;
        return -1;
    }
    return 0;
}

static int fixture_getsockopt(int socket, int level, int name,
                              void *data, socklen_t *length) {
    assert(socket == rw_socket && level == IPPROTO_ICMPV6 && name == ICMP6_FILTER);
    assert(data && length && (*length == EARLY_KRW_LENGTH || *length == 8));
    int call = atomic_fetch_add(&read_calls, 1) + 1;
    if ((fault == FaultReadInitial && call == 1) ||
        (fault == FaultReadVerify && call == 2)) {
        errno = EIO;
        return -1;
    }
    socklen_t actual = *length;
    if ((fault == FaultShortInitial && call == 1) ||
        (fault == FaultShortVerify && call == 2)) actual--;
    uint64_t address = atomic_load(&selected_target);
    memcpy(data, kernel_bytes + offset_for(address, actual), actual);
    if (fault == FaultVerifyMismatch && call == 2 && actual >= 8) {
        uint64_t wrong = DESIRED ^ 1ULL;
        memcpy(data, &wrong, sizeof(wrong));
    }
    *length = actual;
    return 0;
}

#define setsockopt fixture_setsockopt
#define getsockopt fixture_getsockopt
/* ACTUAL_WRITER */
#undef setsockopt
#undef getsockopt

static void lock_is_released(void) {
    assert(pthread_mutex_trylock(&krwLock) == 0);
    assert(pthread_mutex_unlock(&krwLock) == 0);
}

static void reset(Fault next_fault) {
    fault = next_fault;
    g_ds_ready = true;
    pause_first_selection = false;
    atomic_store(&selected_target, 0);
    atomic_store(&select_calls, 0);
    atomic_store(&read_calls, 0);
    atomic_store(&write_calls, 0);
    atomic_store(&first_selected, 0);
    for (size_t i = 0; i < sizeof(kernel_bytes); i++) kernel_bytes[i] = (uint8_t)i;
    field_set(ADDRESS_A, ORIGINAL);
    field_set(ADDRESS_B, ORIGINAL);
    lock_is_released();
}

static void neighbors_snapshot(uint64_t address, uint8_t out[24]) {
    memcpy(out, kernel_bytes + offset_for(address + 8, 24), 24);
}

static void neighbors_unchanged(uint64_t address, const uint8_t before[24]) {
    assert(memcmp(kernel_bytes + offset_for(address + 8, 24), before, 24) == 0);
}

static void failed_before_write(Fault next_fault) {
    reset(next_fault);
    uint8_t neighbors[24];
    neighbors_snapshot(ADDRESS_A, neighbors);
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    assert(atomic_load(&write_calls) == 0);
    assert(field_get(ADDRESS_A) == ORIGINAL);
    neighbors_unchanged(ADDRESS_A, neighbors);
    lock_is_released();
}

static void failed_after_write(Fault next_fault) {
    reset(next_fault);
    uint8_t neighbors[24];
    neighbors_snapshot(ADDRESS_A, neighbors);
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    assert(atomic_load(&write_calls) == 1);
    if (next_fault == FaultWriteAfterMutation) {
        // A false transport result can still leave the target modified.
        assert(field_get(ADDRESS_A) == DESIRED);
    }
    neighbors_unchanged(ADDRESS_A, neighbors);
    lock_is_released();
}

typedef struct { uint64_t address; bool result; } Job;
static void *run_write(void *context) {
    Job *job = context;
    job->result = ds_kwrite64_checked_compare(job->address, ORIGINAL, DESIRED);
    return NULL;
}

int main(void) {
    reset(FaultNone);
    g_ds_ready = false;
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    g_ds_ready = true;
    control_socket = -1;
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    control_socket = 11;
    rw_socket = -1;
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    rw_socket = 12;
    assert(!ds_kwrite64_checked_compare(0, ORIGINAL, DESIRED));
    assert(!ds_kwrite64_checked_compare(UINT64_MAX, ORIGINAL, DESIRED));
    assert(!ds_kwrite64_checked_compare(0xFFFFF0, ORIGINAL, DESIRED));
    assert(!ds_kwrite64_checked_compare(ADDRESS_A + 1, ORIGINAL, DESIRED));
    assert(atomic_load(&select_calls) == 0 && atomic_load(&read_calls) == 0);
    assert(atomic_load(&write_calls) == 0);
    lock_is_released();

    failed_before_write(FaultSelectInitial);
    failed_before_write(FaultReadInitial);
    failed_before_write(FaultShortInitial);
    reset(FaultNone);
    field_set(ADDRESS_A, ORIGINAL ^ 1ULL);
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    assert(atomic_load(&write_calls) == 0);
    lock_is_released();

    reset(FaultNone);
    uint8_t neighbors[24];
    neighbors_snapshot(ADDRESS_A, neighbors);
    assert(ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, ORIGINAL));
    assert(atomic_load(&write_calls) == 0);
    neighbors_unchanged(ADDRESS_A, neighbors);
    lock_is_released();

    reset(FaultReadVerify);
    assert(!ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, ORIGINAL));
    assert(atomic_load(&write_calls) == 0);
    lock_is_released();

    failed_after_write(FaultWrite);
    failed_after_write(FaultWriteAfterMutation);
    failed_after_write(FaultSelectVerify);
    failed_after_write(FaultReadVerify);
    failed_after_write(FaultShortVerify);
    failed_after_write(FaultVerifyMismatch);

    reset(FaultNone);
    neighbors_snapshot(ADDRESS_A, neighbors);
    assert(ds_kwrite64_checked_compare(ADDRESS_A, ORIGINAL, DESIRED));
    assert(atomic_load(&write_calls) == 1);
    assert(field_get(ADDRESS_A) == DESIRED);
    neighbors_unchanged(ADDRESS_A, neighbors);
    lock_is_released();

    reset(FaultNone);
    uint8_t neighbors_b[24];
    neighbors_snapshot(ADDRESS_A, neighbors);
    neighbors_snapshot(ADDRESS_B, neighbors_b);
    pause_first_selection = true;
    Job first = { .address = ADDRESS_A }, second = { .address = ADDRESS_B };
    pthread_t thread_a, thread_b;
    assert(pthread_create(&thread_a, NULL, run_write, &first) == 0);
    for (int i = 0; i < 1000 && !atomic_load(&first_selected); i++) {
        struct timespec delay = { .tv_sec = 0, .tv_nsec = 1000000 };
        nanosleep(&delay, NULL);
    }
    assert(atomic_load(&first_selected));
    assert(pthread_create(&thread_b, NULL, run_write, &second) == 0);
    assert(pthread_join(thread_a, NULL) == 0);
    assert(pthread_join(thread_b, NULL) == 0);
    assert(first.result && second.result);
    assert(field_get(ADDRESS_A) == DESIRED && field_get(ADDRESS_B) == DESIRED);
    neighbors_unchanged(ADDRESS_A, neighbors);
    neighbors_unchanged(ADDRESS_B, neighbors_b);
    lock_is_released();

    puts("PASS: checked 64-bit KRW write rejects incomplete reads, compares the field, and serializes the 32-byte span");
    return 0;
}
'''

assert fixture.count("/* ACTUAL_WRITER */") == 1
fixture = fixture.replace("/* ACTUAL_WRITER */", writer)
with tempfile.TemporaryDirectory(prefix="eagle-ds-checked-write64-") as directory:
    path = Path(directory) / "Fixture.c"
    binary = Path(directory) / "verify"
    path.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
         "-pthread", str(path), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
