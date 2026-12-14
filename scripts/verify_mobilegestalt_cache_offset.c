#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "EagleMobileGestaltCacheOffset.h"

static void require(int condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
}

int main(void) {
    const uint8_t strings[] = "other\0target-extra\0target\0";
    const uint8_t *target = strings + sizeof("other") + sizeof("target-extra");
    uint8_t constants[sizeof(uintptr_t) + 0x9a + sizeof(uint16_t)] = {0};

    require(eagle_mobile_gestalt_cache_offset("target", strings, sizeof(strings),
                                             constants, sizeof(constants)) == -1,
            "a string without a constant pointer was accepted");

    uintptr_t pointer = (uintptr_t)target;
    uint16_t encoded = 17;
    memcpy(constants + sizeof(uintptr_t), &pointer, sizeof(pointer));
    memcpy(constants + sizeof(uintptr_t) + 0x9a, &encoded, sizeof(encoded));
    require(eagle_mobile_gestalt_cache_offset("target", strings, sizeof(strings),
                                             constants, sizeof(constants)) == 136,
            "valid encoded offset was not decoded");
    require(eagle_mobile_gestalt_cache_offset("tar", strings, sizeof(strings),
                                             constants, sizeof(constants)) == -1,
            "prefix matched a different key");
    require(eagle_mobile_gestalt_cache_offset("target-extra", strings, sizeof(strings),
                                             constants, sizeof(constants)) == -1,
            "constant pointer for another key was accepted");
    require(eagle_mobile_gestalt_cache_offset("target", strings, sizeof(strings),
                                             constants, sizeof(constants) - 1) == -1,
            "truncated constant record was read");

    const uint8_t unterminated[] = {'x', 'y'};
    require(eagle_mobile_gestalt_cache_offset("x", unterminated, sizeof(unterminated),
                                             constants, sizeof(constants)) == -1,
            "unterminated string section was accepted");
    require(eagle_mobile_gestalt_cache_offset("target", NULL, 0,
                                             constants, sizeof(constants)) == -1,
            "missing string section was accepted");
    require(eagle_mobile_gestalt_cache_offset(NULL, strings, sizeof(strings),
                                             constants, sizeof(constants)) == -1,
            "null key was accepted");

    char long_key[257];
    memset(long_key, 'x', sizeof(long_key) - 1);
    long_key[sizeof(long_key) - 1] = 0;
    require(eagle_mobile_gestalt_cache_offset(long_key, strings, sizeof(strings),
                                             constants, sizeof(constants)) == -1,
            "oversized key was accepted");

    puts("PASS: MobileGestalt cache offset parser bounds and exact match");
    return 0;
}
