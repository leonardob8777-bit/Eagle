#!/usr/bin/env python3
"""Exercise the real checked KRW read path with socket failures and races.

The fixture compiles only extracted read functions. It never starts DarkSword
or accesses a device kernel.
"""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, signature: str) -> str:
    marker = signature + " {"
    if source.count(marker) != 1:
        raise AssertionError(f"Expected exactly one function: {signature}")
    start = source.index(marker)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        if cursor >= len(source):
            raise AssertionError(f"Unclosed function: {signature}")
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / app_source_path("kexploit/darksword.m")).read_text()
functions = "\n\n".join(
    function(source, signature)
    for signature in (
        "static void early_kread(uint64_t where, void *read_buf, uint64_t size)",
        "static bool early_kread_checked(uint64_t where, void *out, uint64_t size)",
        "bool ds_kread_checked(uint64_t address, void *out, uint64_t size)",
        "bool ds_kread64_checked(uint64_t address, uint64_t *out)",
    )
)

fixture = r'''
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define EARLY_KRW_LENGTH 0x20ULL
#define IPPROTO_ICMPV6 58
#define ICMP6_FILTER 18

static bool g_ds_ready = true;
static int control_socket = 11, rw_socket = 12;
static pthread_mutex_t krwLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic uint64_t selected_target;
static _Atomic int control_calls, read_calls, first_selected, legacy_select_calls;
static bool fail_control, fail_read, short_result, pause_first_selection;

static bool ds_isvalid(uint64_t address) {
    return address >= 0x1000 && address < 0x1000000;
}
static void __attribute__((unused)) pe_log(const char *message, ...) { (void)message; }
static void set_target_kaddr(uint64_t where) {
    atomic_fetch_add(&legacy_select_calls, 1);
    atomic_store(&selected_target, where);
}

static uint64_t value_for_target(uint64_t target) {
    switch (target) {
        case 0x1000: return 0;
        case 0x2000: return 0x1122334455667788ULL;
        case 0x3000: return 0x8877665544332211ULL;
        default: assert(0 && "Unexpected KRW target"); return 0;
    }
}

static int fixture_setsockopt(int socket, int level, int name,
                              const void *data, socklen_t length) {
    assert(socket == control_socket && level == IPPROTO_ICMPV6 && name == ICMP6_FILTER);
    assert(data && length == EARLY_KRW_LENGTH);
    atomic_fetch_add(&control_calls, 1);
    if (fail_control) { errno = EIO; return -1; }
    uint64_t target = 0;
    memcpy(&target, data, sizeof(target));
    atomic_store(&selected_target, target);
    if (pause_first_selection && target == 0x2000) {
        atomic_store(&first_selected, 1);
        usleep(100000);
    }
    return 0;
}

static int fixture_getsockopt(int socket, int level, int name,
                              void *data, socklen_t *length) {
    assert(socket == rw_socket && level == IPPROTO_ICMPV6 && name == ICMP6_FILTER);
    assert(data && length && *length >= 1 && *length <= EARLY_KRW_LENGTH);
    atomic_fetch_add(&read_calls, 1);
    if (fail_read) { errno = EIO; return -1; }
    uint64_t value = value_for_target(atomic_load(&selected_target));
    uint8_t bytes[EARLY_KRW_LENGTH] = {0};
    memcpy(bytes, &value, sizeof(value));
    socklen_t actual = short_result ? *length - 1 : *length;
    memcpy(data, bytes, actual);
    *length = actual;
    return 0;
}

#define setsockopt fixture_setsockopt
#define getsockopt fixture_getsockopt
/* ACTUAL_FUNCTIONS */
#undef setsockopt
#undef getsockopt

static void assert_lock_available(void) {
    assert(pthread_mutex_trylock(&krwLock) == 0);
    assert(pthread_mutex_unlock(&krwLock) == 0);
}

typedef struct { uint64_t address, value; bool ok; } ReadJob;
static void *run_read(void *context) {
    ReadJob *job = context;
    job->value = UINT64_MAX;
    job->ok = ds_kread64_checked(job->address, &job->value);
    return NULL;
}

int main(void) {
    uint64_t value = UINT64_MAX;
    assert(ds_kread64_checked(0x1000, &value) && value == 0);
    value = 0;
    assert(ds_kread64_checked(0x2000, &value) && value == 0x1122334455667788ULL);
    assert_lock_available();

    int before_control = atomic_load(&control_calls);
    int before_read = atomic_load(&read_calls);
    value = UINT64_MAX;
    assert(!ds_kread64_checked(0x2000, NULL));
    assert(!ds_kread64_checked(0, &value));
    assert(!ds_kread64_checked(UINT64_MAX, &value));
    assert(value == UINT64_MAX);
    uint8_t raw[EARLY_KRW_LENGTH];
    memset(raw, 0xA5, sizeof(raw));
    assert(!early_kread_checked(0x2000, raw, 0));
    assert(!early_kread_checked(0x2000, raw, EARLY_KRW_LENGTH + 1));
    assert(atomic_load(&control_calls) == before_control);
    assert(atomic_load(&read_calls) == before_read);
    assert_lock_available();

    // The old oversized path used to return while holding krwLock. Compile
    // the actual legacy function and ensure it exits before selecting target.
    int before_legacy_select = atomic_load(&legacy_select_calls);
    early_kread(0x2000, raw, EARLY_KRW_LENGTH + 1);
    assert(atomic_load(&legacy_select_calls) == before_legacy_select);
    assert(atomic_load(&control_calls) == before_control);
    assert(atomic_load(&read_calls) == before_read);
    for (size_t i = 0; i < sizeof(raw); i++) assert(raw[i] == 0xA5);
    assert_lock_available();

    g_ds_ready = false;
    assert(!ds_kread64_checked(0x2000, &value) && value == UINT64_MAX);
    assert(atomic_load(&control_calls) == before_control);
    g_ds_ready = true;

    fail_control = true;
    assert(!ds_kread64_checked(0x2000, &value) && value == UINT64_MAX);
    assert(atomic_load(&read_calls) == before_read);
    assert_lock_available();
    fail_control = false;

    fail_read = true;
    assert(!ds_kread64_checked(0x2000, &value) && value == UINT64_MAX);
    memset(raw, 0xA5, sizeof(raw));
    assert(!ds_kread_checked(0x2000, raw, sizeof(raw)));
    for (size_t i = 0; i < sizeof(raw); i++) assert(raw[i] == 0xA5);
    assert_lock_available();
    fail_read = false;

    short_result = true;
    assert(!ds_kread64_checked(0x2000, &value) && value == UINT64_MAX);
    assert_lock_available();
    short_result = false;

    assert(ds_kread64_checked(0x3000, &value) && value == 0x8877665544332211ULL);
    assert(ds_kread_checked(0x1000, raw, sizeof(raw)));
    for (size_t i = 0; i < sizeof(raw); i++) assert(raw[i] == 0);
    assert_lock_available();

    pause_first_selection = true;
    atomic_store(&first_selected, 0);
    ReadJob first = { .address = 0x2000 }, second = { .address = 0x3000 };
    pthread_t first_thread, second_thread;
    assert(pthread_create(&first_thread, NULL, run_read, &first) == 0);
    for (int i = 0; i < 1000 && !atomic_load(&first_selected); i++) usleep(1000);
    assert(atomic_load(&first_selected));
    assert(pthread_create(&second_thread, NULL, run_read, &second) == 0);
    assert(pthread_join(first_thread, NULL) == 0);
    assert(pthread_join(second_thread, NULL) == 0);
    assert(first.ok && first.value == 0x1122334455667788ULL);
    assert(second.ok && second.value == 0x8877665544332211ULL);
    assert_lock_available();

    puts("PASS: checked KRW distinguishes zero from read failure and serializes targets");
    return 0;
}
'''

assert fixture.count("/* ACTUAL_FUNCTIONS */") == 1
fixture = fixture.replace("/* ACTUAL_FUNCTIONS */", functions)

with tempfile.TemporaryDirectory(prefix="eagle-ds-checked-read-") as directory:
    path = Path(directory) / "Fixture.m"
    binary = Path(directory) / "verify"
    path.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(path), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
