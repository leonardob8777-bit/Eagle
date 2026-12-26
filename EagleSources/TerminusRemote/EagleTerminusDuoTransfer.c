#include "EagleTerminusDuoTransfer.h"

#include <string.h>

static bool ready(const EagleTerminusDuoTransferOps *ops) {
    return ops->budget(ops->context);
}

static bool call(const EagleTerminusDuoTransferOps *ops,
                 EagleTerminusDuoTransferResult *result, uint64_t function,
                 const uint64_t *arguments, unsigned argumentCount,
                 const uint64_t *calleeSaved, unsigned calleeSavedCount,
                 uint64_t *value) {
    if (!ready(ops)) {
        result->status = EagleTerminusDuoTransferBudgetExpired;
        return false;
    }
    result->callCount++;
    if (ops->dispatch(ops->context, function, arguments, argumentCount,
                      calleeSaved, calleeSavedCount, value)) return true;
    result->status = EagleTerminusDuoTransferDispatchFailed;
    result->cleanupUncertain = true;
    ops->quarantine(ops->context);
    return false;
}

EagleTerminusDuoTransferResult EagleTerminusDuoWriteExact(
    const EagleTerminusDuoTransferFunctions *functions,
    const EagleTerminusDuoTransferOps *ops,
    uint64_t destination, const void *source, size_t length) {
    EagleTerminusDuoTransferResult result = {
        .status = EagleTerminusDuoTransferInvalid,
    };
    if (!functions || !ops || !ops->dispatch || !ops->read || !ops->budget ||
        !ops->quarantine || !destination || !source || !length ||
        length > EagleTerminusDuoTransferMax ||
        !functions->mallocFunction || !functions->setjmpFunction ||
        !functions->memcpyFunction || !functions->freeFunction) return result;

    size_t chunks = (length + EagleTerminusDuoSpillBytes - 1) /
                    EagleTerminusDuoSpillBytes;
    uint64_t arguments[3] = {chunks * EagleTerminusDuoSpillBytes, 0, 0};
    uint64_t scratch = 0;
    if (!call(ops, &result, functions->mallocFunction, arguments, 1,
              NULL, 0, &scratch)) return result;
    if (!scratch) {
        result.status = EagleTerminusDuoTransferAllocationFailed;
        return result;
    }

    for (size_t index = 0; index < chunks; ++index) {
        uint64_t saved[10] = {0};
        size_t offset = index * EagleTerminusDuoSpillBytes;
        size_t amount = length - offset;
        if (amount > EagleTerminusDuoSpillBytes)
            amount = EagleTerminusDuoSpillBytes;
        memcpy(saved, (const uint8_t *)source + offset, amount);
        arguments[0] = scratch + offset;
        if (!call(ops, &result, functions->setjmpFunction, arguments, 1,
                  saved, 10, NULL)) goto finish;
    }

    arguments[0] = destination;
    arguments[1] = scratch;
    arguments[2] = length;
    uint64_t copiedTo = 0;
    if (!call(ops, &result, functions->memcpyFunction, arguments, 3,
              NULL, 0, &copiedTo)) goto finish;
    if (copiedTo != destination) {
        result.status = EagleTerminusDuoTransferMismatch;
        goto finish;
    }
    result.copied = true;

    uint8_t readback[EagleTerminusDuoTransferMax] = {0};
    if (!ready(ops)) {
        result.status = EagleTerminusDuoTransferBudgetExpired;
        goto finish;
    }
    if (!ops->read(ops->context, destination, readback, length)) {
        result.status = EagleTerminusDuoTransferReadFailed;
        result.cleanupUncertain = true;
        ops->quarantine(ops->context);
        goto finish;
    }
    if (memcmp(readback, source, length) != 0) {
        result.status = EagleTerminusDuoTransferMismatch;
        goto finish;
    }
    result.verified = true;
    result.status = EagleTerminusDuoTransferOK;

finish:
    // A failed dispatch or read cannot justify another target call. The
    // transaction owner must recover its pending exception and quarantine.
    if (result.cleanupUncertain) return result;
    if (!ready(ops)) {
        result.status = EagleTerminusDuoTransferBudgetExpired;
        result.cleanupUncertain = true;
        ops->quarantine(ops->context);
        return result;
    }
    arguments[0] = scratch;
    if (!call(ops, &result, functions->freeFunction, arguments, 1,
              NULL, 0, NULL)) {
        if (result.status == EagleTerminusDuoTransferDispatchFailed)
            result.status = EagleTerminusDuoTransferFreeFailed;
        return result;
    }
    result.freed = true;
    return result;
}
