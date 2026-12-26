#include "EagleTerminusDuoTransfer.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { FnMalloc = 1, FnSetjmp = 2, FnMemcpy = 3, FnFree = 4 };

typedef struct {
    uint8_t *scratch;
    unsigned calls;
    unsigned failCall;
    unsigned budgetAfter;
    bool failRead;
    bool corruptRead;
    bool quarantined;
    bool freed;
} Mock;

static bool dispatch(void *opaque, uint64_t function,
                     const uint64_t *arguments, unsigned argumentCount,
                     const uint64_t *saved, unsigned savedCount,
                     uint64_t *result) {
    Mock *mock = opaque;
    mock->calls++;
    if (mock->calls == mock->failCall) return false;
    switch (function) {
    case FnMalloc:
        assert(argumentCount == 1 && savedCount == 0);
        mock->scratch = malloc(arguments[0]);
        assert(mock->scratch);
        if (result) *result = (uint64_t)(uintptr_t)mock->scratch;
        return true;
    case FnSetjmp:
        assert(argumentCount == 1 && savedCount == 10);
        memcpy((void *)(uintptr_t)arguments[0], saved,
               EagleTerminusDuoSpillBytes);
        if (result) *result = 0; // A legitimate zero return is success.
        return true;
    case FnMemcpy:
        assert(argumentCount == 3 && savedCount == 0);
        memcpy((void *)(uintptr_t)arguments[0],
               (const void *)(uintptr_t)arguments[1], arguments[2]);
        if (result) *result = arguments[0];
        return true;
    case FnFree:
        assert(argumentCount == 1 && savedCount == 0);
        assert((uintptr_t)mock->scratch == arguments[0]);
        free(mock->scratch);
        mock->scratch = NULL;
        mock->freed = true;
        return true;
    default:
        assert(false);
        return false;
    }
}

static bool readback(void *opaque, uint64_t address, void *output,
                     size_t length) {
    Mock *mock = opaque;
    if (mock->failRead) return false;
    memcpy(output, (const void *)(uintptr_t)address, length);
    if (mock->corruptRead) ((uint8_t *)output)[0] ^= 1;
    return true;
}

static bool budget(void *opaque) {
    Mock *mock = opaque;
    return mock->budgetAfter == 0 || mock->calls < mock->budgetAfter;
}

static void quarantine(void *opaque) {
    ((Mock *)opaque)->quarantined = true;
}

static const EagleTerminusDuoTransferFunctions functions = {
    FnMalloc, FnSetjmp, FnMemcpy, FnFree,
};

static EagleTerminusDuoTransferResult run(Mock *mock, uint8_t *destination,
                                          const uint8_t *source, size_t length) {
    EagleTerminusDuoTransferOps ops = {
        .context = mock, .dispatch = dispatch, .read = readback,
        .budget = budget, .quarantine = quarantine,
    };
    return EagleTerminusDuoWriteExact(
        &functions, &ops, (uint64_t)(uintptr_t)destination, source, length);
}

static void dispose(Mock *mock) {
    // A failed transport intentionally avoids another remote call. The host
    // fixture owns the simulated allocation and reclaims it after assertions.
    free(mock->scratch);
    mock->scratch = NULL;
}

static void test_length(size_t length) {
    uint8_t source[EagleTerminusDuoTransferMax] = {0};
    uint8_t destination[EagleTerminusDuoTransferMax + 2];
    memset(destination, 0xa5, sizeof(destination));
    for (size_t i = 0; i < length; ++i)
        source[i] = i % 7 == 0 ? 0 : (uint8_t)(i + 1);
    Mock mock = {0};
    EagleTerminusDuoTransferResult result =
        run(&mock, destination + 1, source, length);
    assert(result.status == EagleTerminusDuoTransferOK);
    assert(result.copied && result.verified && result.freed);
    assert(!result.cleanupUncertain && !mock.quarantined);
    assert(destination[0] == 0xa5 && destination[length + 1] == 0xa5);
    assert(memcmp(destination + 1, source, length) == 0);
    size_t chunks = (length + EagleTerminusDuoSpillBytes - 1) /
                    EagleTerminusDuoSpillBytes;
    assert(result.callCount == chunks + 3);
    dispose(&mock);
}

int main(void) {
    test_length(1);
    test_length(79);
    test_length(80);
    test_length(81);
    test_length(320);

    uint8_t source[81] = {0};
    uint8_t destination[82] = {0};
    Mock mock = {.failCall = 2};
    EagleTerminusDuoTransferResult result =
        run(&mock, destination, source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferDispatchFailed);
    assert(result.cleanupUncertain && mock.quarantined && !mock.freed);
    dispose(&mock);

    mock = (Mock){.failRead = true};
    result = run(&mock, destination, source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferReadFailed);
    assert(result.cleanupUncertain && mock.quarantined && !mock.freed);
    dispose(&mock);

    mock = (Mock){.corruptRead = true};
    result = run(&mock, destination, source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferMismatch);
    assert(!result.cleanupUncertain && !mock.quarantined && mock.freed);
    dispose(&mock);

    mock = (Mock){.failCall = 5};
    result = run(&mock, destination, source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferFreeFailed);
    assert(result.cleanupUncertain && mock.quarantined && !mock.freed);
    dispose(&mock);

    mock = (Mock){.budgetAfter = 1};
    result = run(&mock, destination, source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferBudgetExpired);
    assert(result.cleanupUncertain && mock.quarantined && !mock.freed);
    dispose(&mock);

    mock = (Mock){0};
    result = run(&mock, destination, source, EagleTerminusDuoTransferMax + 1);
    assert(result.status == EagleTerminusDuoTransferInvalid);
    assert(mock.calls == 0 && !mock.quarantined);

    EagleTerminusDuoTransferOps missingBudget = {
        .context = &mock, .dispatch = dispatch, .read = readback,
        .quarantine = quarantine,
    };
    result = EagleTerminusDuoWriteExact(
        &functions, &missingBudget, (uint64_t)(uintptr_t)destination,
        source, sizeof(source));
    assert(result.status == EagleTerminusDuoTransferInvalid);
    assert(mock.calls == 0 && !mock.quarantined);

    puts("PASS: Duo exact spill, zero, readback, cleanup and budget");
    return 0;
}
