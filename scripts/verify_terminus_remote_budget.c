#include "EagleTerminusLegacyRemoteSession.h"

#include <assert.h>
#include <stdio.h>

int main(void) {
    const uint64_t start = 100000;
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start) == 4000);
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start + 23000) == 1000);
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start + 23750) == 250);
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start + 23751) == 0);
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start + 24000) == 0);
    assert(EagleTerminusLegacyCallTimeoutMillis(start, start - 1) == 0);
    assert(EagleTerminusLegacyCallTimeoutMillis(0, start) == 0);

    assert(EagleTerminusLegacyEndTimeoutMillis(start, start) == 8000);
    assert(EagleTerminusLegacyEndTimeoutMillis(start, start + 35000) == 5000);
    assert(EagleTerminusLegacyEndTimeoutMillis(start, start + 39000) == 1000);
    assert(EagleTerminusLegacyEndTimeoutMillis(start, start + 40000) == 1000);
    assert(EagleTerminusLegacyEndTimeoutMillis(start, start - 1) == 1000);
    assert(EagleTerminusLegacyEndTimeoutMillis(0, start) == 1000);
    puts("PASS: monotonic call budget and emergency cleanup timeout boundaries");
    return 0;
}
