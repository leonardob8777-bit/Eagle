#!/usr/bin/env python3
"""Exercise the real pe and ds_run bodies when process identity lookup fails."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/darksword.m")).read_text()
prepare = declaration(source, "static int pe(void) {")
run = declaration(source, "int ds_run(void) {")

fixture = r'''
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sys/utsname.h>
#include <unistd.h>

#define PAGE_SZ 0x4000ULL
#define off_inpcb_inp_list_le_next 0x10ULL
#define off_inpcb_inp_depend6_inp6_icmp6filt 0x18ULL
#define off_inpcb_inp_pcbinfo 0x20ULL
#define off_inpcbinfo_ipi_zone 0x30ULL
#define off_kalloc_type_view_kt_zv_zv_name 0x40ULL
#define off_inpcb_inp_socket 0x50ULL
#define off_socket_so_proto 0x60ULL
#define off_socket_so_usecount 0x68ULL
#define off_protosw_pr_input 0x70ULL

static bool g_ds_ready, is_a18_devices;
static double g_max_progress;
static uint64_t our_proc, our_task, kernel_base, kernel_slide;
static uint64_t random_marker, wired_page_marker, target_file_size;
static uint64_t rw_socket_pcb = 0x1000, control_socket_pcb;
static uint64_t highest_success_idx, success_read_count;
static char *default_file_content;
static uint64_t go_sync_value, race_sync_value;
static uint64_t *go_sync_ptr = &go_sync_value;
static uint64_t *race_sync_ptr = &race_sync_value;
static pthread_t free_thread_jsthread;
static int write_fd = -1, read_fd = -1;

static bool recovered, recovery_succeeds;
static uint64_t found_proc, found_task;
static int proc_calls, task_calls, leak_calls, transfer_calls, exploit_calls;
static bool ready_during_identity_lookup;

static void pe_log(const char *format, ...) { (void)format; }
static void ds_progresssafe(double value) { (void)value; }
// Process cache behavior is exercised by verify_darksword_process_cache_reset.
static void eagle_darksword_reset_process_lookup_cache(void) {}
static bool stashkrw(void) { return recovered; }
static bool recover_krw_primitives(void) {
    if (!recovery_succeeds) return false;
    kernel_base = 0xfffffff007004000ULL;
    kernel_slide = 0x1000;
    return true;
}
static uint64_t procbypid(pid_t pid) {
    (void)pid;
    proc_calls++;
    ready_during_identity_lookup |= g_ds_ready;
    return found_proc;
}
static uint64_t taskbyproc(uint64_t proc) {
    if (!proc) abort();
    task_calls++;
    ready_during_identity_lookup |= g_ds_ready;
    return found_task;
}
static uint64_t proc_self(void) {
    proc_calls++;
    ready_during_identity_lookup |= g_ds_ready;
    return found_proc;
}
static uint64_t task_self(void) {
    if (!our_proc) abort();
    task_calls++;
    ready_during_identity_lookup |= g_ds_ready;
    return found_task;
}
static bool is_pac_supported(void) { return true; }
static void pe_init(void) {}
static void pe_v1(void) { exploit_calls++; }
static void pe_a18(void) { exploit_calls++; }
static uint64_t xpaci(uint64_t value) { return value; }
static int get_darwin_major_version(void) { return 23; }
static void uwrite64(uint64_t address, uint64_t value) {
    *(uint64_t *)(uintptr_t)address = value;
}
static uint64_t early_kread64(uint64_t address) {
    switch (address) {
        case 0x1000 + off_inpcb_inp_list_le_next: return 0x2000;
        case 0x2000 + off_inpcb_inp_pcbinfo: return 0x3000;
        case 0x3000 + off_inpcbinfo_ipi_zone: return 0x4000;
        case 0x4000 + off_kalloc_type_view_kt_zv_zv_name:
            return 0xfffffff007004000ULL;
        case 0xfffffff007004000ULL: return 0x100000cfeedfacfULL;
        case 0xfffffff007004008ULL: return 0xCULL << 32;
        default: abort();
    }
}
static void krw_sockets_leak_forever(void) { leak_calls++; }
static bool transfer_krw_to_launchd(void) { transfer_calls++; return true; }
static int fake_uname(struct utsname *info) {
    memset(info, 0, sizeof(*info));
    strcpy(info->machine, "iPhone16,1");
    return 0;
}
static int fake_pthread_join(pthread_t thread, void **result) {
    (void)thread; (void)result; return 0;
}
static int fake_close(int descriptor) { (void)descriptor; return 0; }
static unsigned int fake_sleep(unsigned int seconds) { (void)seconds; return 0; }

#define uname fake_uname
#define pthread_join fake_pthread_join
#define close fake_close
#define sleep fake_sleep
/* ACTUAL_PE */
/* ACTUAL_DS_RUN */
#undef sleep
#undef close
#undef pthread_join
#undef uname

static void require(bool condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}
static void reset(bool use_recovery, uint64_t proc, uint64_t task) {
    g_ds_ready = true;
    our_proc = 0xAAAA;
    our_task = 0xBBBB;
    kernel_base = 0xCCCC;
    kernel_slide = 0xDDDD;
    recovered = use_recovery;
    recovery_succeeds = true;
    found_proc = proc;
    found_task = task;
    proc_calls = task_calls = leak_calls = transfer_calls = exploit_calls = 0;
    ready_during_identity_lookup = false;
}
static void require_failed_identity(bool use_recovery, bool found_process) {
    require(!g_ds_ready, "failed identity left KRW ready");
    require(!ready_during_identity_lookup, "KRW ready before process/task validation");
    require(our_proc == (found_process ? 0x5000 : 0),
            "unexpected process identity after failure");
    require(our_task == 0, "failed identity retained a task");
    require(proc_calls == 1 && task_calls == (found_process ? 1 : 0),
            "lookup order crossed invalid process");
    require(default_file_content == NULL, "temporary allocation leaked");
    require(exploit_calls == (use_recovery ? 0 : 1),
            "wrong prepare route was executed");
}

int main(void) {
    reset(true, 0, 0x6000);
    require(ds_run() == -1, "recovered missing proc reported success");
    require_failed_identity(true, false);
    require(leak_calls == 0, "recovery unexpectedly changed socket usecounts");

    reset(true, 0x5000, 0);
    require(ds_run() == -1, "recovered missing task reported success");
    require_failed_identity(true, true);

    reset(true, 0x5000, 0x6000);
    require(ds_run() == 0 && g_ds_ready && our_proc == 0x5000 && our_task == 0x6000,
            "valid recovery no longer succeeds");
    require(!ready_during_identity_lookup, "recovery published KRW before identity");
    require(proc_calls == 1 && task_calls == 1 && exploit_calls == 0,
            "valid recovery changed lookup route");

    reset(false, 0, 0x6000);
    require(ds_run() == -1, "new primitive missing proc reported success");
    require_failed_identity(false, false);

    reset(false, 0x5000, 0);
    require(ds_run() == -1, "new primitive missing task reported success");
    require_failed_identity(false, true);

    reset(false, 0x5000, 0x6000);
    require(ds_run() == 0 && g_ds_ready && our_proc == 0x5000 && our_task == 0x6000,
            "valid new primitive no longer succeeds");
    require(!ready_during_identity_lookup, "new primitive published KRW before identity");
    require(proc_calls == 1 && task_calls == 1 && exploit_calls == 1,
            "valid new primitive changed lookup route");
    puts("PASS: pe publishes readiness only after process/task validation in both paths");
    return 0;
}
'''.replace("/* ACTUAL_PE */", prepare).replace("/* ACTUAL_DS_RUN */", run)

with tempfile.TemporaryDirectory(prefix="eagle-ds-identity-") as directory:
    program = Path(directory) / "ds_identity.c"
    binary = Path(directory) / "ds_identity"
    program.write_text(fixture)
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-Wno-sign-compare",
         str(program), "-o", str(binary)],
        check=True, timeout=45,
    )
    subprocess.run([str(binary)], check=True, timeout=45)
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
    ).strip()
    subprocess.run(
        ["xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-Wno-sign-compare",
         "-target", "arm64e-apple-ios16.0", "-isysroot", sdk,
         "-fsyntax-only", str(program)],
        check=True, timeout=45,
    )
