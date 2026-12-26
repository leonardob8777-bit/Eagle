#include "EagleTerminusAtomicRead.h"

#include <assert.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    EagleTerminusAtomicReadTransport transport;
    int freeCount;
    int zeroWordCount;
    bool failAtomic;
    bool failFree;
    void *unreleasedAllocation;
} Host;

static bool hostCall(void *opaque, uint64_t function, const uint64_t *args,
                     size_t count, uint64_t *result) {
    Host *host = opaque;
    assert(result);
    if (function == host->transport.mallocFunction) {
        assert(count == 1);
        *result = (uint64_t)(uintptr_t)malloc((size_t)args[0]);
        host->unreleasedAllocation = (void *)(uintptr_t)*result;
    } else if (function == host->transport.freeFunction) {
        assert(count == 1);
        free((void *)(uintptr_t)args[0]);
        host->unreleasedAllocation = NULL;
        host->freeCount++;
        *result = 0; // A void function's scalar result is irrelevant.
        return !host->failFree;
    } else if (function == host->transport.memsetFunction) {
        assert(count == 3);
        *result = (uint64_t)(uintptr_t)memset((void *)(uintptr_t)args[0],
                                               (int)args[1], (size_t)args[2]);
    } else if (function == host->transport.memcpyFunction) {
        assert(count == 3);
        *result = (uint64_t)(uintptr_t)memcpy((void *)(uintptr_t)args[0],
                                               (void *)(uintptr_t)args[1],
                                               (size_t)args[2]);
    } else if (function == host->transport.atomicAdd64Function) {
        assert(count == 2);
        if (host->failAtomic) return false;
        typedef int64_t (*AtomicAdd64)(int64_t, volatile int64_t *);
        AtomicAdd64 add = (AtomicAdd64)(uintptr_t)function;
        *result = (uint64_t)add((int64_t)args[0],
                                (volatile int64_t *)(uintptr_t)args[1]);
        if (*result == 0) host->zeroWordCount++;
    } else {
        assert(false);
    }
    return true;
}

static void configure(Host *host) {
    memset(host, 0, sizeof(*host));
    host->transport.call = hostCall;
    host->transport.context = host;
    host->transport.mallocFunction = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    host->transport.freeFunction = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "free");
    host->transport.memsetFunction = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memset");
    host->transport.memcpyFunction = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "memcpy");
    host->transport.atomicAdd64Function =
        (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "OSAtomicAdd64");
    assert(host->transport.mallocFunction && host->transport.freeFunction &&
           host->transport.memsetFunction && host->transport.memcpyFunction &&
           host->transport.atomicAdd64Function);
}

int main(void) {
    Host host;
    configure(&host);

    // The source is a const object; only the remote malloc scratch is used
    // for the atomic read-modify-write operation.
    static const char readOnly[] = "SpringBoard remote read: zero is valid\0tail";
    uint8_t copied[sizeof(readOnly)];
    memset(copied, 0xa5, sizeof(copied));
    assert(EagleTerminusAtomicRead(&host.transport,
        (uint64_t)(uintptr_t)readOnly, copied, sizeof(copied)) ==
        EagleTerminusAtomicReadOK);
    assert(memcmp(copied, readOnly, sizeof(copied)) == 0);
    assert(host.freeCount == 1);

    uint8_t zeroes[17] = {0};
    uint8_t destination[17];
    memset(destination, 0xa5, sizeof(destination));
    assert(EagleTerminusAtomicRead(&host.transport,
        (uint64_t)(uintptr_t)zeroes, destination, sizeof(destination)) ==
        EagleTerminusAtomicReadOK);
    assert(memcmp(destination, zeroes, sizeof(zeroes)) == 0);
    assert(host.zeroWordCount >= 2);
    assert(host.freeCount == 2);

    memset(destination, 0xa5, sizeof(destination));
    host.failAtomic = true;
    assert(EagleTerminusAtomicRead(&host.transport,
        (uint64_t)(uintptr_t)zeroes, destination, sizeof(destination)) ==
        EagleTerminusAtomicReadCleanupUncertain);
    for (size_t i = 0; i < sizeof(destination); ++i) assert(destination[i] == 0xa5);
    assert(host.freeCount == 2);
    // Only the host harness knows this process's allocation is safe to free.
    // A real failed exception dispatch must quarantine the remote session.
    free(host.unreleasedAllocation);
    host.unreleasedAllocation = NULL;
    host.failAtomic = false;

    host.failFree = true;
    assert(EagleTerminusAtomicRead(&host.transport,
        (uint64_t)(uintptr_t)zeroes, destination, sizeof(destination)) ==
        EagleTerminusAtomicReadCleanupUncertain);
    assert(host.freeCount == 3);

    assert(EagleTerminusAtomicRead(&host.transport, 0, destination, 1) ==
        EagleTerminusAtomicReadInvalidArgument);
    assert(EagleTerminusAtomicRead(&host.transport,
        (uint64_t)(uintptr_t)zeroes, destination, 4097) ==
        EagleTerminusAtomicReadInvalidArgument);
    puts("PASS: libSystem atomic readback, zero data, cleanup and bounded output");
    return 0;
}
