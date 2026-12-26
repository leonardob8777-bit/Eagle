// Eagle adapter for the setjmp spill used by Terminus's Duo demo.
// Source behavior: Revealer-team/Terminus 0d8a848,
// demo/app/remotecall/duo_milestone.m:8992-9014 (GPL-3.0).
// License and attribution: EagleSources/licenses/LICENSE_Terminus_GPL3.txt,
// EagleSources/licenses/NOTICE_Terminus.md.
#ifndef EAGLE_TERMINUS_DUO_TRANSFER_H
#define EAGLE_TERMINUS_DUO_TRANSFER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { EagleTerminusDuoSpillBytes = 80, EagleTerminusDuoTransferMax = 320 };

typedef enum {
    EagleTerminusDuoTransferOK,
    EagleTerminusDuoTransferInvalid,
    EagleTerminusDuoTransferBudgetExpired,
    EagleTerminusDuoTransferAllocationFailed,
    EagleTerminusDuoTransferDispatchFailed,
    EagleTerminusDuoTransferReadFailed,
    EagleTerminusDuoTransferMismatch,
    EagleTerminusDuoTransferFreeFailed,
} EagleTerminusDuoTransferStatus;

typedef struct {
    uint64_t mallocFunction;
    uint64_t setjmpFunction;
    uint64_t memcpyFunction;
    uint64_t freeFunction;
} EagleTerminusDuoTransferFunctions;

// The callback must dispatch one bounded call through the active Duo
// exception transaction. The function is a local shared-cache address;
// Terminus's RCDuoRemoteDispatch translates it for SpringBoard. A false
// return means transport integrity is unknown, even when x0 happens to be 0.
typedef bool (*EagleTerminusDuoDispatch)(
    void *context, uint64_t function, const uint64_t *arguments,
    unsigned argumentCount, const uint64_t *calleeSaved,
    unsigned calleeSavedCount, uint64_t *result);

// A separate, independently verified target read, e.g. EagleTerminusAtomicRead.
typedef bool (*EagleTerminusDuoRead)(
    void *context, uint64_t source, void *output, size_t length);
typedef bool (*EagleTerminusDuoBudget)(void *context);
typedef void (*EagleTerminusDuoQuarantine)(void *context);

typedef struct {
    void *context;
    EagleTerminusDuoDispatch dispatch;
    EagleTerminusDuoRead read;
    EagleTerminusDuoBudget budget;
    EagleTerminusDuoQuarantine quarantine;
} EagleTerminusDuoTransferOps;

typedef struct {
    EagleTerminusDuoTransferStatus status;
    unsigned callCount;
    bool copied;
    bool verified;
    bool freed;
    bool cleanupUncertain;
} EagleTerminusDuoTransferResult;

// Stages bytes in remote malloc memory through the exact 80-byte setjmp
// spill, then uses remote memcpy for the requested length and reads it back.
// Never points setjmp directly at destination: its fixed spill can overrun
// shorter writes. This is a bounded primitive for an already-active scoped
// transaction, not a SpringBoard session or an Eagle effect admission. The
// dispatcher must impose a finite per-call wait as well as the supplied
// transaction budget. This helper does not restore destination after memcpy;
// an effect owner must snapshot/rollback its target and check that separately.
EagleTerminusDuoTransferResult EagleTerminusDuoWriteExact(
    const EagleTerminusDuoTransferFunctions *functions,
    const EagleTerminusDuoTransferOps *ops,
    uint64_t destination, const void *source, size_t length);

#endif
