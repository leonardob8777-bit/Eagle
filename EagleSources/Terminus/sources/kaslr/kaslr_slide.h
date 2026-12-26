#ifndef TERMINUS_KASLR_SLIDE_H
#define TERMINUS_KASLR_SLIDE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*KSLideLogCallback)(void *context, const char *message);

typedef enum {
    KSLideStatusPass = 0,
    KSLideStatusNotFound = 1,
    KSLideStatusKernelcacheUnavailable = 2,
    KSLideStatusTriggerUnavailable = 3,
    KSLideStatusError = -1,
} KSLideStatus;

typedef struct {
    uint64_t slide;
    uint64_t staticKernelBase;
    uint64_t runtimeKernelBase;
} KSLideResult;

// Recover the current boot's slide using the freed-page disclosure. The
// kernelcache must be the exact release image for the running machine/build;
// it is checked against kern.uuid or kern.version before any grooming starts.
KSLideStatus kslide_resolve(const char *kernelcachePath,
                            const char *writableDirectory,
                            unsigned timeoutSeconds,
                            KSLideLogCallback callback,
                            void *callbackContext,
                            KSLideResult *result);

const char *kslide_last_reason(void);

#ifdef __cplusplus
}
#endif

#endif
