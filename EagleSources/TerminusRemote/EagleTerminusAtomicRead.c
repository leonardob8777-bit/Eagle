#include "EagleTerminusAtomicRead.h"

#include <string.h>

enum { kMaximumRead = 4096, kWordSize = 8 };

static bool call(const EagleTerminusAtomicReadTransport *transport,
                 uint64_t function, const uint64_t *arguments,
                 size_t count, uint64_t *result) {
    uint64_t ignored = 0;
    return transport->call(transport->context, function, arguments, count,
                           result ? result : &ignored);
}

EagleTerminusAtomicReadStatus EagleTerminusAtomicRead(
    const EagleTerminusAtomicReadTransport *transport,
    uint64_t sourceAddress, void *destination, size_t length) {
    if (!transport || !transport->call || !transport->mallocFunction ||
        !transport->freeFunction || !transport->memsetFunction ||
        !transport->memcpyFunction || !transport->atomicAdd64Function ||
        !sourceAddress || !destination || !length || length > kMaximumRead ||
        sourceAddress > UINT64_MAX - length) {
        return EagleTerminusAtomicReadInvalidArgument;
    }

    const size_t paddedLength = (length + kWordSize - 1) & ~(kWordSize - 1);
    uint64_t scratch = 0;
    const uint64_t allocationArguments[] = { paddedLength };
    if (!call(transport, transport->mallocFunction, allocationArguments, 1,
              &scratch)) {
        // A timed-out call may have allocated in the target without returning
        // its pointer. The session owner must quarantine this attempt.
        return EagleTerminusAtomicReadCleanupUncertain;
    }
    if (!scratch) {
        return EagleTerminusAtomicReadAllocationFailed;
    }
    if (scratch % kWordSize != 0 ||
        scratch > UINT64_MAX - paddedLength) {
        // The scalar response is not a plausible malloc buffer. Do not pass
        // the suspect pointer to free inside the target process.
        return EagleTerminusAtomicReadCleanupUncertain;
    }

    uint8_t staged[kMaximumRead] = {0};
    uint64_t result = 0;
    const uint64_t zeroArguments[] = { scratch, 0, paddedLength };
    if (!call(transport, transport->memsetFunction, zeroArguments, 3, &result) ||
        result != scratch) {
        return EagleTerminusAtomicReadCleanupUncertain;
    }
    const uint64_t copyArguments[] = { scratch, sourceAddress, length };
    if (!call(transport, transport->memcpyFunction, copyArguments, 3, &result) ||
        result != scratch) {
        return EagleTerminusAtomicReadCleanupUncertain;
    }
    for (size_t offset = 0; offset < paddedLength; offset += kWordSize) {
        // OSAtomicAdd64(0, scratch + offset) returns the stored word. The
        // scratch allocation is writable, so this works even when the
        // original source was read-only. A returned zero is valid data.
        const uint64_t wordArguments[] = { 0, scratch + offset };
        uint64_t word = 0;
        if (!call(transport, transport->atomicAdd64Function,
                  wordArguments, 2, &word)) {
            return EagleTerminusAtomicReadCleanupUncertain;
        }
        for (size_t byte = 0; byte < kWordSize; ++byte) {
            staged[offset + byte] = (uint8_t)(word >> (byte * 8));
        }
    }

    const uint64_t freeArguments[] = { scratch };
    if (!call(transport, transport->freeFunction, freeArguments, 1, NULL)) {
        return EagleTerminusAtomicReadCleanupUncertain;
    }
    memcpy(destination, staged, length);
    return EagleTerminusAtomicReadOK;
}
