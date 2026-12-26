#ifndef EAGLE_TERMINUS_SELF_IDENTITY_CORE_H
#define EAGLE_TERMINUS_SELF_IDENTITY_CORE_H

#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    EagleTerminusSelfProfileNone = 0,
    EagleTerminusSelfProfileIPad16_1_24B156,
    EagleTerminusSelfProfileIPhone12_8_24B156,
    EagleTerminusSelfProfileIPhone16_2_24A446,
} EagleTerminusSelfProfile;

typedef enum {
    EagleTerminusSelfIdentityOK = 0,
    EagleTerminusSelfIdentityUnsupportedTarget,
    EagleTerminusSelfIdentityNativeBusy,
    EagleTerminusSelfIdentityNotReady,
    EagleTerminusSelfIdentityMissingCapability,
    EagleTerminusSelfIdentityProfileMismatch,
    EagleTerminusSelfIdentityInvalidArgument,
    EagleTerminusSelfIdentityReadFailed,
    EagleTerminusSelfIdentityInvalidDescriptor,
    EagleTerminusSelfIdentityInvalidPointer,
    EagleTerminusSelfIdentityPIDNotFound,
    EagleTerminusSelfIdentityInvalidTaskChain,
} EagleTerminusSelfIdentityStatus;

typedef struct {
    EagleTerminusSelfIdentityStatus status;
    /// Static stage identifier for reports. Never includes kernel addresses.
    const char *stage;
    /// Terminus KRW status from the failing read, or zero.
    int nativeStatus;
    uint32_t readCount;
    /// Published only after the PID and task/map/pmap chain is verified.
    uint64_t selfProc;
    uint64_t selfTask;
} EagleTerminusSelfIdentityProof;

typedef int (*EagleTerminusSelfRead64)(uint64_t address,
                                      uint64_t *value,
                                      void *context);

EagleTerminusSelfProfile EagleTerminusSelfProfileForTarget(
    const char *machine, const char *build);

/// Mirrors the bounded, exact-build read-only PID-hash chain used by
/// Terminus's 24B156 socket carrier. The callback returns zero on success.
/// This pure resolver does not start KRW or establish the caller's target;
/// use EagleTerminusReadOwnProcTask() for a live process.
EagleTerminusSelfIdentityProof EagleTerminusResolveSelfIdentity24B156(
    EagleTerminusSelfProfile profile,
    uint64_t kernelSlide,
    pid_t expectedPID,
    EagleTerminusSelfRead64 read64,
    void *context);

#ifdef __cplusplus
}
#endif

#endif
