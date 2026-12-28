// Adapted for Eagle from Revealer-team/Terminus PR #15
// (commit ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0, GPL-3.0).
// License and attribution: EagleSources/licenses/LICENSE_Terminus_GPL3.txt,
// EagleSources/licenses/NOTICE_Terminus.md.
#ifndef EAGLE_TERMINUS_DUO_REMOTE_SESSION_H
#define EAGLE_TERMINUS_DUO_REMOTE_SESSION_H

#import <Foundation/Foundation.h>

#import "krw.h"
#import "EagleTerminusDuoWorkerIO.h"

NS_ASSUME_NONNULL_BEGIN

/// True only for exact, statically verified arm64e.x1 layouts.
FOUNDATION_EXPORT BOOL krw_duo_remotecall_milestone_is_supported(void);

/// Layout-correct pointer helpers for the worker-side TRO script.
FOUNDATION_EXPORT BOOL RCDuoWorkerIsKernelPointer(uint64_t value);
FOUNDATION_EXPORT uint64_t RCDuoWorkerCanonicalizePointer(uint64_t raw);

/// Checks that PACIA signs a pointer in this app process without kernel I/O.
FOUNDATION_EXPORT BOOL krw_duo_pac_self_test(
    uint64_t * _Nullable signedValue, NSError **error);

/// Read-only check of the target's thread control port and its kobject.
FOUNDATION_EXPORT BOOL krw_duo_port_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Read-only comparison of a kernel IPC entry signature with this process's
/// PACDA output for the same port pointer and storage modifier.
FOUNDATION_EXPORT BOOL krw_duo_ipc_pac_compare(
    krw_log_block_t _Nullable logger, NSError **error);

/// Routes this module's mapped I/O through the authenticated foreground
/// worker. A failed RPC never falls back to controller-local ANE I/O.
FOUNDATION_EXPORT BOOL krw_duo_attach_worker_io(
    RCDuoWorkerIO *io, NSError **error);
FOUNDATION_EXPORT void krw_duo_detach_worker_io(void);

/// Contained TRO handoff proof using only threads created by this process.
FOUNDATION_EXPORT BOOL krw_duo_owned_helper_probe(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired,
    krw_log_block_t _Nullable logger, NSError **error);
/// Installs one DEFAULT exception action on a prevalidated SpringBoard thread,
/// injects one EXC_GUARD, retains the task-control right carried by the Mach
/// exception message, restores all temporary kernel fields, and retains the
/// one EXC_GUARD action without touching the retired threads_ro allocation.
FOUNDATION_EXPORT BOOL krw_duo_acquire_springboard_task_port(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t targetPID,
    mach_port_t *taskPort, krw_log_block_t _Nullable logger,
    NSError **error);
/// Acquires the same genuine task-control right, but validates only its task,
/// PID, and thread identity. Remote VM operations are deliberately deferred
/// to a platform-signed helper, because AMFI denies them to this app even when
/// the right itself is a valid type-17 task-control port.
FOUNDATION_EXPORT BOOL
krw_duo_acquire_springboard_task_port_for_platform_helper(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired, pid_t targetPID,
    mach_port_t *taskPort, krw_log_block_t _Nullable logger,
    NSError **error);
/// Acquires the host-launched, start-suspended RemoteInjectionAgent task,
/// keeps its exception thread stopped across the reply, registers the native
/// DTX check-in port in that task, and only then resumes it.  The kernel proc
/// name is deliberately matched as "RemoteInjectionA", the exact 16-byte
/// p_comm truncation of RemoteInjectionAgent on this build.
FOUNDATION_EXPORT BOOL krw_duo_prepare_remote_injection_agent(
    RCDuoWorkerIO *io, const _Atomic BOOL * _Nullable expired,
    pid_t agentPID,
    mach_port_t checkinPort, mach_port_t *taskPort,
    krw_log_block_t _Nullable logger, NSError **error);
/// Proves DEFAULT exception delivery plus a direct, verified update of an
/// app-owned thread's internal ARM_SAVED_STATE64 through the worker.
FOUNDATION_EXPORT BOOL krw_duo_owned_saved_state_probe(
    RCDuoWorkerIO *io, const _Atomic BOOL *expired,
    krw_log_block_t _Nullable logger, NSError **error);
FOUNDATION_EXPORT BOOL krw_duo_worker_io_quarantined(void);

/// Exercises the cooperative PAC signer with own or read-only target keys.
FOUNDATION_EXPORT BOOL krw_duo_pac_signer_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Discovers the exact live proc signal-action layout using two temporary
/// handlers in this process, verifies the pointer-auth storage convention,
/// and performs only a permission check against SpringBoard.
FOUNDATION_EXPORT BOOL krw_duo_signal_layout_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Discovers the live thread-to-uu_siglist offset on a disposable blocked
/// pthread, then proves direct pending-signal plus AST_BSD delivery against a
/// second app-owned pthread.  This never modifies another process.
FOUNDATION_EXPORT BOOL krw_duo_signal_injection_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Installs temporary PAC-authenticated SIGUSR1/SIGUSR2 actions in
/// SpringBoard, waits for host-triggered park/kick signals, proves that the
/// selected thread entered and left pause(2), then exact-restores every qword.
FOUNDATION_EXPORT BOOL krw_duo_signal_park_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Resolves and logs the exact local signal trampoline image, bytes, dyld
/// slide, translated target address, and live PID identity without writing
/// any SpringBoard state.
FOUNDATION_EXPORT BOOL krw_duo_signal_address_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Applies the same five direct signal-field writes to this app, delivers one
/// SIGUSR2 through the exact libsystem_platform trampoline, and restores all
/// fields.  No other process is modified.
FOUNDATION_EXPORT BOOL krw_duo_signal_self_call_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Proves the PAC-authenticated catcher -> direct setcontext transition in
/// this app before the same signal-frame transport is used in SpringBoard.
FOUNDATION_EXPORT BOOL krw_duo_signal_setcontext_self_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Temporarily presents an unsandboxed same-UID credential through the exact
/// current-thread credential field consumed by task_for_pid, then
/// exact-restores that field.  No SpringBoard field is modified.
FOUNDATION_EXPORT BOOL krw_duo_task_for_pid_policy_probe(
    mach_port_t *taskPort, krw_log_block_t _Nullable logger,
    NSError **error);

/// Queues one app-owned complex Mach message and read-only locates its kernel
/// port descriptor, plus SpringBoard's cached task-control port.  No kernel
/// state is modified; this is the bounded preflight for the kmsg port bridge.
FOUNDATION_EXPORT BOOL krw_duo_kmsg_port_bridge_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Arms SIGUSR2 so the kernel enters target pause(2) directly, without a
/// PAC-authenticated handler branch.  The action is intentionally retained;
/// callers must verify the PID externally and restart SpringBoard afterward.
FOUNDATION_EXPORT BOOL krw_duo_signal_direct_pause_probe(
    krw_log_block_t _Nullable logger, NSError **error);
/// Read-only bounded lookup of the one thread parked by the direct-pause
/// probe, including its saved signal ucontext and token registers.
FOUNDATION_EXPORT BOOL krw_duo_signal_direct_pause_inspect(
    krw_log_block_t _Nullable logger, NSError **error);

/// Parks one SpringBoard thread through the normal signal ABI, redirects its
/// exact ARM_SAVED_STATE64 to getpid with a target-key JOP hash, verifies the
/// return after a host kick, then restores and releases the original frame.
FOUNDATION_EXPORT BOOL krw_duo_signal_saved_state_getpid_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Retired fail-closed entry point.  SPTM gives each pmap a distinct PAPT, so
/// there is no safe global physical-to-kernel alias conversion for this path.
FOUNDATION_EXPORT BOOL krw_duo_pmap_alias_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Validates the PACIA0 signal-pointer convention locally, forces the signer
/// through a target-key context switch, arms one returning SIGUSR2 -> getpid
/// call for a short host window, and never reads a target after arming.
FOUNDATION_EXPORT BOOL krw_duo_signal_call_probe(
    krw_log_block_t _Nullable logger, NSError **error);

/// Experimental RemoteCall milestone. Its worker session and target exception
/// action require explicit lifetime management after a target run.
FOUNDATION_EXPORT BOOL krw_duo_remotecall_getpid(
    pid_t * _Nullable remotePID,
    krw_log_block_t _Nullable logger,
    NSError **error);

/// Runs ForceQuit's three-phase SpringBoard overlay through the exact Duo
/// target-key PAC session. Progress values 0...3 match rc_run().
FOUNDATION_EXPORT BOOL krw_duo_remote_call(
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);


typedef struct EagleTerminusDuoScopedContext EagleTerminusDuoScopedContext;

/// Dispatches one shared-cache function in SpringBoard with bounded timeout.
/// `function` is a local shared-cache symbol address; it is translated to
/// SpringBoard's shared-cache slide automatically.
FOUNDATION_EXPORT BOOL EagleTerminusDuoScopedDispatch(
    EagleTerminusDuoScopedContext *context,
    uint64_t function,
    const uint64_t * _Nullable arguments,
    NSUInteger argumentCount,
    const uint64_t * _Nullable calleeSavedData,
    NSUInteger calleeSavedCount,
    uint32_t timeoutMs,
    uint64_t * _Nullable result,
    NSError * _Nullable * _Nullable error,
    NSString *label);

/// Zero-call dyld shared-cache selector translation when the selector resides
/// in the shared cache; returns 0 if unavailable so callers can fall back to
/// remote sel_registerName.
FOUNDATION_EXPORT uint64_t EagleTerminusDuoScopedTranslateSelector(
    EagleTerminusDuoScopedContext *context,
    const char *name);

/// Reads `length` bytes from SpringBoard `source` into `destination` using
/// remote memcpy into preallocated scratch + OSAtomicAdd64 qword readback.
FOUNDATION_EXPORT BOOL EagleTerminusDuoScopedRead(
    EagleTerminusDuoScopedContext *context,
    uint64_t source,
    void *destination,
    size_t length,
    NSError * _Nullable * _Nullable error);

/// Writes `length` bytes from `source` into SpringBoard `destination` using
/// chunked 80-byte setjmp spills into preallocated remote staging memory +
/// remote memcpy for the exact requested byte range.
FOUNDATION_EXPORT BOOL EagleTerminusDuoScopedWrite(
    EagleTerminusDuoScopedContext *context,
    uint64_t destination,
    const void *source,
    size_t length,
    NSError * _Nullable * _Nullable error);

FOUNDATION_EXPORT pid_t EagleTerminusDuoScopedPID(
    const EagleTerminusDuoScopedContext *context);

FOUNDATION_EXPORT uint64_t EagleTerminusDuoScopedTrojanMemory(
    const EagleTerminusDuoScopedContext *context);

typedef BOOL (^EagleTerminusDuoScopedHandler)(
    EagleTerminusDuoScopedContext *context,
    NSError * _Nullable * _Nullable error);

/// Runs one bounded, scoped Duo SpringBoard transaction on the current worker
/// thread using an authenticated in-process socketpair worker. Restores
/// SpringBoard's thread state to its outer run loop before returning.
FOUNDATION_EXPORT BOOL EagleTerminusDuoRunScopedTransaction(
    EagleTerminusDuoScopedHandler handler,
    krw_log_block_t _Nullable logger,
    BOOL * _Nullable cleanupUncertainOut,
    NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END

#endif
