#!/usr/bin/env python3
"""Run the real startup XPF probe with counted start/get/stop calls."""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/utils.m"


def main() -> None:
    source = SOURCE.read_text()
    probe = declaration(source, "void init_offsets(void) {")
    assert probe.index("xpf_start_with_kernel_path(") < probe.index("xpf_gett1szboot()")
    assert probe.count("xpf_stop()") == 2
    success_stop = probe.index("xpf_stop()", probe.index("xpf_gett1szboot()"))
    assert probe.index("xpf_gett1szboot()") < success_stop
    assert success_stop < probe.index('printf("(utils) T1SZ_BOOT:')

    fixture = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <mach/machine.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

#ifndef CPUFAMILY_ARM_HURRICANE
#define CPUFAMILY_ARM_HURRICANE 0x1001
#endif
#ifndef CPUFAMILY_ARM_COLL
#define CPUFAMILY_ARM_COLL 0x1002
#endif
#ifndef CPUFAMILY_ARM_IBIZA
#define CPUFAMILY_ARM_IBIZA 0x1003
#endif
#ifndef CPUFAMILY_ARM_TUPAI
#define CPUFAMILY_ARM_TUPAI 0x1004
#endif
#ifndef CPUFAMILY_ARM_TAHITI
#define CPUFAMILY_ARM_TAHITI 0x1005
#endif
#ifndef CPUFAMILY_ARM_DONAN
#define CPUFAMILY_ARM_DONAN 0x1006
#endif

uint32_t PROC_PID_OFFSET;
uint32_t TASK_TNEXT_OFFSET;
uint32_t THREAD_MUPCB_OFFSET;

static NSString *testPath;
static bool identityMatches = true;
static bool startSucceeds = true;
static int starts, getCount, stops;
static char order[32];
static int orderCount;

static int fakeSysctl(const char *name, void *output, size_t *length,
                      void *unused, size_t unusedSize) {
    (void)unused; (void)unusedSize;
    assert(strcmp(name, "kern.osproductversion") == 0);
    const char *version = "18.6.2";
    assert(*length >= strlen(version) + 1);
    memcpy(output, version, strlen(version) + 1);
    *length = strlen(version) + 1;
    return 0;
}
static cpu_subtype_t fakeFamily(void) { return CPUFAMILY_ARM_HURRICANE; }
static NSString *fakeCachePath(void) { return testPath; }
static bool fakeIdentity(void) { return identityMatches; }
static int fakeStart(const char *path) {
    assert(strcmp(path, testPath.fileSystemRepresentation) == 0);
    starts++;
    order[orderCount++] = 'S';
    return startSucceeds ? 0 : -1;
}
static uint64_t fakeGet(void) {
    assert(starts > stops);
    getCount++;
    order[orderCount++] = 'G';
    return 0x11;
}
static void fakeStop(void) {
    assert(starts > stops);
    stops++;
    order[orderCount++] = 'C';
}
static const char *fakeError(void) {
    assert(starts > stops);
    order[orderCount++] = 'E';
    return "injected startup error";
}

#define sysctlbyname fakeSysctl
#define get_hw_cpufamily fakeFamily
#define kerncachepath fakeCachePath
#define eagle_cached_kernelcache_matches_runtime fakeIdentity
#define xpf_start_with_kernel_path fakeStart
#define xpf_gett1szboot fakeGet
#define xpf_stop fakeStop
#define xpf_get_error fakeError

/* ACTUAL_INIT_OFFSETS */

int main(int argc, const char *argv[]) {
    assert(argc == 2);
    @autoreleasepool {
        testPath = [[NSString stringWithUTF8String:argv[1]]
            stringByAppendingPathComponent:@"kernelcache"];
        init_offsets();
        assert(PROC_PID_OFFSET == 0x60);
        assert(TASK_TNEXT_OFFSET == 0x50);
        assert(THREAD_MUPCB_OFFSET == 0x100);
        assert(starts == 0 && getCount == 0 && stops == 0);

        assert([@"IMG4TEST" writeToFile:testPath atomically:YES
                              encoding:NSUTF8StringEncoding error:NULL]);
        identityMatches = false;
        init_offsets();
        assert(starts == 0 && getCount == 0 && stops == 0);

        identityMatches = true;
        init_offsets();
        assert(starts == 1 && getCount == 1 && stops == 1);
        assert(orderCount == 3 && memcmp(order, "SGC", 3) == 0);

        init_offsets();
        assert(starts == 2 && getCount == 2 && stops == 2);
        assert(orderCount == 6 && memcmp(order, "SGCSGC", 6) == 0);

        startSucceeds = false;
        init_offsets();
        assert(starts == 3 && getCount == 2 && stops == 3);
        assert(orderCount == 9 && memcmp(order, "SGCSGCSEC", 9) == 0);

        startSucceeds = true;
        init_offsets();
        assert(starts == 4 && getCount == 3 && stops == 4);
        assert(orderCount == 12 && memcmp(order, "SGCSGCSECSGC", 12) == 0);
    }
    return 0;
}
'''
    fixture = fixture.replace("/* ACTUAL_INIT_OFFSETS */", probe)
    with tempfile.TemporaryDirectory(prefix="eagle-xpf-startup-lifecycle-") as directory:
        path = Path(directory)
        source_path = path / "Checks.m"
        executable = path / "checks"
        source_path.write_text(fixture)
        subprocess.run(
            ["xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-Wall", "-Wextra",
             "-Werror", "-Wno-sign-compare", str(source_path), "-framework", "Foundation",
             "-o", str(executable)],
            check=True, timeout=60,
        )
        output = subprocess.check_output([str(executable), directory], text=True, timeout=15)
        assert output.count("(utils) T1SZ_BOOT: 0x11") == 3
        assert "injected startup error" in output
    print("PASS: real startup probe closes XPF after success and partial start failure, then retries")


if __name__ == "__main__":
    main()
