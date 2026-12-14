#!/usr/bin/env python3
"""Exercise the real startup gate with a fake runtime and XPF entry point."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
OFFSETS = ROOT / "EagleSources/kexploit/offsets.m"
OFFSET_HEADER = ROOT / "EagleSources/kexploit/offsets.h"
UTILS = ROOT / "EagleSources/kexploit/utils.m"


def main() -> None:
    offsets = OFFSETS.read_text()
    utils = UTILS.read_text()
    header = OFFSET_HEADER.read_text()
    key = next(
        line for line in offsets.splitlines()
        if line.startswith("static NSString *const kkerncacheidentitykey =")
    )
    identity = declaration(offsets, "static NSString *runtimeidentity(void) {")
    matches = declaration(offsets, "static bool identitymatches(")
    startup_gate = declaration(offsets, "bool eagle_cached_kernelcache_matches_runtime(void) {")
    preflight = declaration(offsets, "static bool kernelcachefilepreflight(NSString *path, bool requireIMG4) {")
    init_offsets = declaration(utils, "void init_offsets(void) {")
    assert "bool eagle_cached_kernelcache_matches_runtime(void);" in header
    assert init_offsets.index("PROC_PID_OFFSET =") < init_offsets.index(
        "eagle_cached_kernelcache_matches_runtime()"
    ) < init_offsets.index("xpf_start_with_kernel_path(")
    assert init_offsets.index("THREAD_MUPCB_OFFSET =") < init_offsets.index(
        "eagle_cached_kernelcache_matches_runtime()"
    )

    fixture = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <mach/machine.h>
#include <stdbool.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef CPUFAMILY_ARM_HURRICANE
#define CPUFAMILY_ARM_HURRICANE 1
#endif
#ifndef CPUFAMILY_ARM_COLL
#define CPUFAMILY_ARM_COLL 2
#endif
#ifndef CPUFAMILY_ARM_IBIZA
#define CPUFAMILY_ARM_IBIZA 3
#endif
#ifndef CPUFAMILY_ARM_TUPAI
#define CPUFAMILY_ARM_TUPAI 4
#endif
#ifndef CPUFAMILY_ARM_TAHITI
#define CPUFAMILY_ARM_TAHITI 5
#endif
#ifndef CPUFAMILY_ARM_DONAN
#define CPUFAMILY_ARM_DONAN 6
#endif

static NSString *savedIdentity;
static NSString *cachePath;
static int badIdentityMode;
static int xpfStarts;
static int xpfReads;
static int xpfStops;
static int xpfResult;
uint32_t PROC_PID_OFFSET;
uint32_t TASK_TNEXT_OFFSET;
uint32_t THREAD_MUPCB_OFFSET;

static int fake_sysctlbyname(const char *name, void *buffer, size_t *size,
                             void *unused, size_t unusedSize) {
    (void)unused; (void)unusedSize;
    if ((badIdentityMode == 1 && !strcmp(name, "hw.machine")) ||
        (badIdentityMode == 2 && !strcmp(name, "kern.osversion"))) {
        if (!buffer || !size || *size < 128) return -1;
        memset(buffer, 'A', 128);
        *size = 128; // A successful but unterminated sysctl result.
        return 0;
    }
    if (badIdentityMode == 3 && !strcmp(name, "hw.machine")) {
        if (!buffer || !size) return -1;
        *size = 129; // A bad provider reports more bytes than requested.
        return 0;
    }
    const char *value = !strcmp(name, "hw.machine") ? "iPhone17,3" :
                        !strcmp(name, "kern.osversion") ? "22G91" :
                        !strcmp(name, "kern.osproductversion") ? "18.6.2" : NULL;
    if (!value || !buffer || !size || *size < strlen(value) + 1) return -1;
    *size = strlen(value) + 1;
    memcpy(buffer, value, *size);
    return 0;
}
#define sysctlbyname fake_sysctlbyname

NSString *EagleEnginePreferenceString(NSUserDefaults *unused, NSString *key) {
    (void)unused;
    return [key isEqualToString:@"kernelcache.runtime_identity"] ? savedIdentity : nil;
}
static NSString *kerncachepath(void) { return cachePath; }
static NSString *kcpath(void) { return cachePath; }
static bool kernelcachefilepreflight(NSString *path, bool requireIMG4);
cpu_subtype_t get_hw_cpufamily(void) { return 0; }
int xpf_start_with_kernel_path(const char *path) {
    assert(path != NULL);
    xpfStarts++;
    return xpfResult;
}
const char *xpf_get_error(void) { return "fixture XPF failure"; }
uint64_t xpf_gett1szboot(void) { xpfReads++; return 0x23; }
void xpf_stop(void) { xpfStops++; }

/* REAL_KEY */
/* REAL_IDENTITY */
/* REAL_MATCHES */
/* REAL_GATE */
/* REAL_PREFLIGHT */
/* REAL_INIT */

int main(int argc, char **argv) {
    assert(argc == 2);
    @autoreleasepool {
        cachePath = [NSString stringWithUTF8String:argv[1]];
        assert([[NSData dataWithBytes:"IMG4" length:4]
                writeToFile:cachePath atomically:YES]);

        badIdentityMode = 1;
        assert(runtimeidentity() == nil);
        badIdentityMode = 2;
        assert(runtimeidentity() == nil);
        badIdentityMode = 3;
        assert(runtimeidentity() == nil);
        badIdentityMode = 0;
        assert([runtimeidentity() isEqualToString:@"iPhone17,3/22G91"]);

        savedIdentity = @"iPhone17,3/22G90";
        assert(!eagle_cached_kernelcache_matches_runtime());
        init_offsets();
        assert(xpfStarts == 0 && xpfReads == 0 && xpfStops == 0);
        assert(PROC_PID_OFFSET == 0x60 && TASK_TNEXT_OFFSET == 0x50 &&
               THREAD_MUPCB_OFFSET == 0xb8);

        savedIdentity = nil;
        init_offsets();
        assert(xpfStarts == 0 && xpfReads == 0 && xpfStops == 0);

        savedIdentity = @"iPhone17,3/22G91";
        assert(!eagle_cached_kernelcache_matches_runtime());
        init_offsets();
        assert(xpfStarts == 0 && xpfReads == 0 && xpfStops == 0);
        const uint8_t magic[] = {0x30, 0x84, 0, 0, 0, 0};
        assert([[NSData dataWithBytes:magic length:sizeof(magic)]
                writeToFile:cachePath atomically:YES]);
        assert(eagle_cached_kernelcache_matches_runtime());
        NSString *linked = [cachePath stringByAppendingString:@".link"];
        assert(symlink(cachePath.fileSystemRepresentation,
                       linked.fileSystemRepresentation) == 0);
        cachePath = linked;
        init_offsets();
        assert(xpfStarts == 0 && xpfReads == 0 && xpfStops == 0);

        cachePath = [linked substringToIndex:linked.length - 5];
        init_offsets();
        assert(xpfStarts == 1 && xpfReads == 1 && xpfStops == 1);
        const uint8_t macho[] = {0xcf, 0xfa, 0xed, 0xfe, 0, 0};
        assert([[NSData dataWithBytes:macho length:sizeof(macho)]
                writeToFile:cachePath atomically:YES]);
        assert(eagle_cached_kernelcache_matches_runtime());
        init_offsets();
        assert(xpfStarts == 2 && xpfReads == 2 && xpfStops == 2);
        xpfResult = -1;
        init_offsets();
        assert(xpfStarts == 3 && xpfReads == 2 && xpfStops == 3);
        assert(PROC_PID_OFFSET == 0x60 && TASK_TNEXT_OFFSET == 0x50 &&
               THREAD_MUPCB_OFFSET == 0xb8);
        puts("PASS: stale identity, short or linked cache cannot start XPF; legacy Mach-O still reaches XPF");
    }
    return 0;
}
'''
    for marker, source in (
        ("/* REAL_KEY */", key),
        ("/* REAL_IDENTITY */", identity),
        ("/* REAL_MATCHES */", matches),
        ("/* REAL_GATE */", startup_gate),
        ("/* REAL_PREFLIGHT */", preflight),
        ("/* REAL_INIT */", init_offsets),
    ):
        fixture = fixture.replace(marker, source)

    with tempfile.TemporaryDirectory(prefix="eagle-kcache-startup-") as directory:
        work = Path(directory)
        source = work / "Startup.m"
        binary = work / "verify"
        source.write_text(fixture)
        subprocess.run(
            ["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation",
             str(source), "-o", str(binary)],
            cwd=ROOT, check=True, timeout=60,
        )
        subprocess.run([str(binary), str(work / "kernelcache")],
                       cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
