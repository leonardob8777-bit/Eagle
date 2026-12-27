#include "../LaraKRW_prefix.h"
//
//  xpaci.m
//  lara
//
//  Created by ruter on 13.04.26.
//

#include <stdbool.h>
#include <sys/sysctl.h>
#include <mach/machine.h>
#import "../krw_bridge.h"
#include "../offsets_profile.h"

static bool ispac(void) {
    cpu_subtype_t cpusubtype = 0;
    size_t sz = sizeof(cpusubtype);

    if (sysctlbyname("hw.cpusubtype", &cpusubtype, &sz, NULL, 0) != 0) {
        return false;
    }

    return (cpusubtype == CPU_SUBTYPE_ARM64E);
}

static bool gispac(void) {
    static bool checked = false;
    static bool result = false;
    
    if (!checked) {
        result = ispac();
        checked = true;
    }
    return result;
}

static uint64_t __attribute((naked)) __xpaci(uint64_t a) {
    asm(".long        0xDAC143E0"); // XPACI X0
    asm("ret");
}

static uint64_t xpaci(uint64_t a) {
    if(!gispac()) return a;

    if (lara_profile_is_wide_va()) {
        // Wide VA: canonicalize the high nibble and preserve the real MTE tag
        // nibble in bits 59:56. Masking the low 42 VA bits already drops PAC
        // signature bits, so do not run XPACI on an already tagged pointer.
        return lara_profile_preserve_ptr(a);
    }

    if ((a & 0xFFFFFF0000000000) == 0xFFFFFF0000000000) {
        return a;
    }
    
    return __xpaci(a);
}
