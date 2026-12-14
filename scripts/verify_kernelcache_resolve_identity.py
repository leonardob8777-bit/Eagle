#!/usr/bin/env python3
"""Run the real XPF result publisher with a missing and a known runtime identity.

The fixture contains no kernel access or XPF parser. It verifies that failure
to identify the model/build cannot report success or rewrite saved offsets.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
OFFSETS = ROOT / "EagleSources/kexploit/offsets.m"


def main() -> None:
    source = OFFSETS.read_text()
    resolved = declaration(source, "bool resolvekernoffsets(NSString *kcpath) {")
    assert resolved.index("runtimeidentity()") < resolved.index("xpf_start_with_kernel_path(")
    assert resolved.count("EagleSetEnginePreference(defaults, kkerncacheidentitykey, identity)") == 1

    fixture = r'''
#import <Foundation/Foundation.h>
#import <xpc/xpc.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static NSString *const kkernprockey = @"kernprocoff";
static NSString *const kallprockey = @"allprocoff";
static NSString *const krootvnodekey = @"rootvnodeoff";
static NSString *const kkernprocsize = @"kernproc_size";
static NSString *const kkerncachekey = @"kernelcache_path";
static NSString *const kkerncacheidentitykey = @"kernelcache.runtime_identity";
static NSString *fixtureIdentity;
static NSMutableDictionary<NSString *, id> *stored;
static int starts;
static int stops;
static int writes;
static int synchronizations;
static int refreshes;
uint64_t t1sz_boot;

static struct {
    const char *kernelVersionString;
    uint64_t kernelBase;
    uint64_t kernelEntry;
} gXPF = { "fixture", 0x100000000, 0x100000100 };

static NSString *runtimeidentity(void) { return fixtureIdentity; }
static NSString *offkey(const char *key) {
    return [NSString stringWithFormat:@"offset.%s", key];
}
static void refreshpacmask(void) { refreshes++; }
static int xpf_start_with_kernel_path(const char *path) {
    assert(strcmp(path, "/tmp/fixture-kernelcache") == 0);
    starts++;
    return 0;
}
static const char *xpf_get_error(void) { return "fixture error"; }
static xpc_object_t xpf_construct_offset_dictionary(const char **sets) {
    assert(strcmp(sets[0], "base") == 0);
    return xpc_null_create();
}
static uint64_t xpf_item_resolve(const char *key) {
    if (!strcmp(key, "kernelSymbol.kernproc")) return gXPF.kernelBase + 0x100;
    if (!strcmp(key, "kernelSymbol.allproc")) return gXPF.kernelBase + 0x200;
    if (!strcmp(key, "kernelSymbol.rootvnode")) return gXPF.kernelBase + 0x300;
    if (!strcmp(key, "kernelStruct.proc.struct_size")) return 0x400;
    return 0;
}
static uint64_t xpf_gett1szboot(void) { return 0x23; }
static void xpf_stop(void) { stops++; }
static void EagleSetEnginePreference(NSUserDefaults *defaults, NSString *key, id value) {
    (void)defaults;
    writes++;
    stored[key] = value;
}

/* REAL_RESOLVE */

int main(void) {
    @autoreleasepool {
        stored = [@{@"kernelcache.runtime_identity": @"old-device/old-build",
                    @"kernelcache_path": @"previous-cache"} mutableCopy];
        fixtureIdentity = nil;
        assert(!resolvekernoffsets(@"/tmp/fixture-kernelcache"));
        assert(starts == 0 && stops == 0 && writes == 0 && refreshes == 0 &&
               synchronizations == 0);
        assert([stored[@"kernelcache.runtime_identity"] isEqualToString:@"old-device/old-build"]);
        assert([stored[@"kernelcache_path"] isEqualToString:@"previous-cache"]);

        fixtureIdentity = @"iPhone17,3/22G91";
        assert(resolvekernoffsets(@"/tmp/fixture-kernelcache"));
        assert(starts == 1 && stops == 1 && writes > 0 && refreshes == 1 &&
               synchronizations == 1);
        assert([stored[@"kernelcache.runtime_identity"] isEqualToString:fixtureIdentity]);
        assert([stored[@"kernelcache_path"] isEqualToString:@"/tmp/fixture-kernelcache"]);
        assert([stored[@"kernprocoff"] unsignedLongLongValue] == 0x100);
        puts("PASS: unknown runtime identity does not start XPF, persist offsets or report success");
    }
    return 0;
}
'''
    # The real function uses NSUserDefaults synchronize; the fixture records
    # the saved values and does not touch app-global preferences.
    fixture = fixture.replace("/* REAL_RESOLVE */", resolved.replace(
        "    [defaults synchronize];", "    synchronizations++;", 1
    ))
    with tempfile.TemporaryDirectory(prefix="eagle-kcache-identity-") as directory:
        path = Path(directory) / "Resolve.m"
        executable = Path(directory) / "verify"
        path.write_text(fixture)
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            "-framework", "Foundation", str(path), "-o", str(executable),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
