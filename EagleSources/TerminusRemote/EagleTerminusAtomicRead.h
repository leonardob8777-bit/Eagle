#ifndef EAGLE_TERMINUS_ATOMIC_READ_H
#define EAGLE_TERMINUS_ATOMIC_READ_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Every call must report transport success separately from its 64-bit return
// value. Zero is a valid remote return, including a zero-filled memory word.
// A failed dispatch may leave the target exception session unusable even if
// a later free call succeeds; the session owner must quarantine that state.
typedef bool (*EagleTerminusScalarCall)(void *context, uint64_t function,
                                        const uint64_t *arguments,
                                        size_t argumentCount, uint64_t *result);

typedef struct {
    EagleTerminusScalarCall call;
    void *context;
    uint64_t mallocFunction;
    uint64_t freeFunction;
    uint64_t memsetFunction;
    uint64_t memcpyFunction;
    uint64_t atomicAdd64Function;
} EagleTerminusAtomicReadTransport;

typedef enum {
    EagleTerminusAtomicReadOK = 0,
    EagleTerminusAtomicReadInvalidArgument,
    EagleTerminusAtomicReadAllocationFailed,
    EagleTerminusAtomicReadCleanupUncertain,
} EagleTerminusAtomicReadStatus;

// Copies up to 4096 bytes from an already validated target address. The
// transport uses a remote malloc buffer so the original source may be read
// only. This helper does not validate target mappings or establish a remote
// call session; the session owner must do both and quarantine uncertain calls.
EagleTerminusAtomicReadStatus EagleTerminusAtomicRead(
    const EagleTerminusAtomicReadTransport *transport,
    uint64_t sourceAddress, void *destination, size_t length);

#endif
