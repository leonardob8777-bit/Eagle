// Adapted for Eagle from Revealer-team/Terminus PR #15
// (commit ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0, GPL-3.0).
// License and attribution: EagleSources/licenses/LICENSE_Terminus_GPL3.txt,
// EagleSources/licenses/NOTICE_Terminus.md.
#ifndef EAGLE_TERMINUS_DUO_WORKER_IO_H
#define EAGLE_TERMINUS_DUO_WORKER_IO_H

#import <Foundation/Foundation.h>
#import <stdatomic.h>
#import <stdint.h>

typedef struct {
    int fd;
    uint32_t terminalScriptQuiesced;
    uint32_t sequence;
    uint32_t pendingScriptSequence;
    uint32_t postWakeScriptSequence;
    uint32_t postWakeTriggered;
    uint32_t readSessionActive;
    uint64_t slide;
    uint64_t base;
} RCDuoWorkerIO;

typedef struct {
    uint64_t triggerAddress;
    uint64_t triggerValue;
    uint64_t restoreAddress[2];
    uint64_t restoreValue[2];
    uint64_t reserved[2];
} RCDuoTROPostWakePlan;

typedef struct {
    uint64_t helperThread;
    uint64_t dummyThread;
    uint64_t dummyTro;
    uint64_t targetTro;
    uint64_t masks;
    uint64_t dummyMutex;
    uint32_t ownerCtid;
    uint32_t reserved;
    uint32_t behavior;
    uint32_t flavor;
    RCDuoTROPostWakePlan postWake;
} RCDuoTROPlan;

typedef struct {
    uint64_t kernelSP;
    uint64_t troSlot;
    uint64_t savedTro;
    uint64_t savedMask;
    uint64_t mutexReadback;
    uint32_t phase;
    uint32_t flags;
} RCDuoTROResult;

enum {
    RCDuoTROResultRetargeted = 1u << 0,
    RCDuoTROResultOwnerless = 1u << 1,
    RCDuoTROResultQuiesced = 1u << 2,
    RCDuoTROResultRetargetAttempted = 1u << 3,
    RCDuoTROResultPostWakeArmed = 1u << 4,
    RCDuoTROResultTriggered = 1u << 5,
    RCDuoTROResultRestored = 1u << 6,
};

/// One authenticated localhost connection to the foreground worker.
/// The token is supplied to both signed app processes with --rc-token.
BOOL RCDuoWorkerIOConnect(RCDuoWorkerIO *io,
                          const _Atomic BOOL *expired,
                          NSError **error);
BOOL RCDuoWorkerIORead(RCDuoWorkerIO *io, uint64_t address,
                       void *output, size_t size, NSError **error);
BOOL RCDuoWorkerIOReadSessionBegin(RCDuoWorkerIO *io, NSError **error);
BOOL RCDuoWorkerIOReadSessionEnd(RCDuoWorkerIO *io, NSError **error);
BOOL RCDuoWorkerIOWrite(RCDuoWorkerIO *io, uint64_t address,
                        const void *input, size_t size, NSError **error);
BOOL RCDuoWorkerIOWrite64(RCDuoWorkerIO *io, uint64_t address,
                          uint64_t value, NSError **error);
BOOL RCDuoWorkerIOMax64(RCDuoWorkerIO *io, uint64_t address,
                        uint64_t value, NSError **error);
BOOL RCDuoWorkerIOQuiesce(RCDuoWorkerIO *io, NSError **error);
/// Queue all handoff I/O before the controller's helper takes the dummy lock.
/// Begin returns only after the worker has stored the forged owner. Finish
/// polls a fixed socket frame with MSG_DONTWAIT; it never enters a blocking
/// socket receive while the helper is parked.
BOOL RCDuoWorkerIOTROBegin(RCDuoWorkerIO *io,
                            const RCDuoTROPlan *plan, NSError **error);
BOOL RCDuoWorkerIOTROFinish(RCDuoWorkerIO *io,
                             RCDuoTROResult *result, NSError **error);
/// After the helper has returned from thread_set_exception_ports, tell the
/// autonomous worker to set the prevalidated AST word. Commands and results
/// use fixed, sequence-bound frames and nonblocking timed transfers.
BOOL RCDuoWorkerIOTROTrigger(RCDuoWorkerIO *io, NSError **error);
/// Restore the two prevalidated target words while the exception target is
/// parked, drain the worker carrier, and retire the autonomous script.
BOOL RCDuoWorkerIOTRORestore(RCDuoWorkerIO *io, NSError **error);
void RCDuoWorkerIOClose(RCDuoWorkerIO *io);

/// Foreground service for the exact iPhone19,4 / 24A94425 build.
/// Enables a process-local random token for the in-app worker topology. Call
/// this before starting the server thread. Cross-process callers still use
/// the explicit --rc-token argument.
void RCDuoWorkerIOPrepareLocalToken(void);
void RCDuoWorkerIOServer(void);

/// Eagle in-process AF_UNIX socketpair handoff. Preserves the authenticated
/// nonblocking frame protocol without TCP port TIME_WAIT or network prompts,
/// and requires an already-initialized Terminus KRW session.
BOOL RCDuoWorkerIOStartSocketPair(RCDuoWorkerIO *io, NSError **error);

#endif
