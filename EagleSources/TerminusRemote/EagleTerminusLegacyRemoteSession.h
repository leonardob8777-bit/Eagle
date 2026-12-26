#ifndef EAGLE_TERMINUS_LEGACY_REMOTE_SESSION_H
#define EAGLE_TERMINUS_LEGACY_REMOTE_SESSION_H

#include "EagleTerminusAtomicRead.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Adapted for Eagle from Terminus 0d8a848 demo/app/remotecall.m (GPL-3.0).
// This route exists only for iPhone12,8 / 24B156. It is an experimental
// scoped transaction, not an Eagle SpringBoard effect provider.
typedef struct EagleTerminusLegacyRemoteSession EagleTerminusLegacyRemoteSession;

typedef enum {
    EagleTerminusLegacyRemoteOK = 0,
    EagleTerminusLegacyRemoteUnsupportedTarget,
    EagleTerminusLegacyRemoteKernelUnavailable,
    EagleTerminusLegacyRemoteBusy,
    EagleTerminusLegacyRemoteSpringBoardUnavailable,
    EagleTerminusLegacyRemoteSessionFailed,
    EagleTerminusLegacyRemoteCallFailed,
    EagleTerminusLegacyRemoteCleanupUncertain,
    EagleTerminusLegacyRemoteBudgetExpired,
} EagleTerminusLegacyRemoteStatus;

// SpringBoard's upstream demo describes a roughly 60-second check-in
// watchdog. Stop starting calls after 24 seconds and reserve up to 16 more
// for End, leaving a 20-second margin. These helpers use monotonic millis.
// A timeout in a call already in progress may still overrun this budget.
static inline int EagleTerminusLegacyCallTimeoutMillis(
    uint64_t startedMillis, uint64_t nowMillis) {
    if (!startedMillis || nowMillis < startedMillis) return 0;
    uint64_t elapsed = nowMillis - startedMillis;
    if (elapsed >= 24000 || 24000 - elapsed < 250) return 0;
    uint64_t remaining = 24000 - elapsed;
    return (int)(remaining < 4000 ? remaining : 4000);
}

static inline int EagleTerminusLegacyEndTimeoutMillis(
    uint64_t startedMillis, uint64_t nowMillis) {
    if (!startedMillis || nowMillis < startedMillis) return 1000;
    uint64_t elapsed = nowMillis - startedMillis;
    if (elapsed >= 40000) return 1000;
    uint64_t remaining = 40000 - elapsed;
    if (remaining < 1000) return 1000;
    return (int)(remaining < 8000 ? remaining : 8000);
}

// Begin parks a freshly found SpringBoard thread and checks remote getpid.
// Call, Read and End must run on the same thread as Begin. The caller must
// call End promptly on every successful Begin (well below SpringBoard's
// watchdog interval). A failure after arming the exception quarantines
// Eagle's native gate for this process.
EagleTerminusLegacyRemoteStatus EagleTerminusLegacyRemoteBegin(
    EagleTerminusLegacyRemoteSession **sessionOut);

// A zero result can be a successful call. No caller may infer success from
// the scalar value alone. At most eight integer/pointer arguments are valid.
bool EagleTerminusLegacyRemoteCall(EagleTerminusLegacyRemoteSession *session,
    uint64_t function, const uint64_t *arguments, size_t argumentCount,
    uint64_t *result);

// Uses target memcpy + OSAtomicAdd64 through the scalar-call transport.
// The caller must first establish that the source range is mapped/readable;
// an invalid pointer can fault SpringBoard. A failed call can make the
// session unsafe; End must still be called.
EagleTerminusAtomicReadStatus EagleTerminusLegacyRemoteRead(
    EagleTerminusLegacyRemoteSession *session, uint64_t address,
    void *destination, size_t length);

EagleTerminusLegacyRemoteStatus EagleTerminusLegacyRemoteEnd(
    EagleTerminusLegacyRemoteSession *session);

typedef enum {
    EagleTerminusLegacyProofBegin = 0,
    EagleTerminusLegacyProofPID,
    EagleTerminusLegacyProofAllocation,
    EagleTerminusLegacyProofZeroReturn,
    EagleTerminusLegacyProofNonzeroRead,
    EagleTerminusLegacyProofZeroRead,
    EagleTerminusLegacyProofFree,
    EagleTerminusLegacyProofEnd,
    EagleTerminusLegacyProofComplete,
} EagleTerminusLegacyProofStage;

typedef struct {
    int32_t status; // EagleTerminusLegacyRemoteStatus
    int32_t stage;  // EagleTerminusLegacyProofStage
    uint32_t springBoardPID;
    bool zeroReturnVerified;
    bool nonzeroReadVerified;
    bool zeroReadVerified;
    bool cleanupConfirmed;
    bool budgetExpired;
} EagleTerminusLegacyProofResult;

// Synchronous proof on one caller-owned worker. It never changes a visible
// SpringBoard view. The caller owns the Terminus KRW session before and after.
EagleTerminusLegacyProofResult EagleTerminusLegacyRemoteRunProof(void);

#endif
