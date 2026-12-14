#!/usr/bin/env python3
"""Exercise the real kernelcache preflight, published-file gate and XPF publisher.

XPF and the device identity are stubbed; native file checks and preference
publication run against temporary filesystem objects.
"""

from pathlib import Path
import subprocess
import tempfile

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
OFFSETS = ROOT / "EagleSources/kexploit/offsets.m"


def main() -> None:
    source = OFFSETS.read_text()
    preflight = declaration(source, "static bool kernelcachefilepreflight(NSString *path, bool requireIMG4) {")
    resolved = declaration(source, "bool resolvekernoffsets(NSString *kcpath) {")
    valid = declaration(source, "bool iskcachevalid(NSString* kc) {")
    soc_fallback = declaration(source, "static uint64_t knownt1szfallback(")
    initialized = declaration(source, "void offsets_init(void) {")
    load = declaration(source, "bool dlkcache(void) {")
    assert resolved.index("runtimeidentity()") < resolved.index("xpf_start_with_kernel_path(")
    assert resolved.index("kernelcachefilepreflight(kcpath, false)") < resolved.index("xpf_start_with_kernel_path(")
    assert resolved.count("EagleSetEnginePreference(defaults, kkerncacheidentitykey, identity)") == 1
    assert load.index("kernelcachefilepreflight(outpath, false)") < load.index("resolvekernoffsets(outpath)")
    assert "grab_kernelcache(" not in load, "Offset resolution must not start an implicit network download"
    assert "t1sz_soc_fallback = knownt1szfallback(" in initialized
    assert initialized.count("t1sz_boot = t1sz_soc_fallback;") == 2

    fixture = r'''
#import <Foundation/Foundation.h>
#import <xpc/xpc.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const kkernprockey = @"kernprocoff";
static NSString *const kallprockey = @"allprocoff";
static NSString *const krootvnodekey = @"rootvnodeoff";
static NSString *const kkernprocsize = @"kernproc_size";
static NSString *const kkerncachekey = @"kernelcache_path";
static NSString *const kkerncacheidentitykey = @"kernelcache.runtime_identity";
static NSString *const kmacprocenforcekey = @"mac_proc_enforce_off";
static NSString *fixtureIdentity;
static NSString *fixturePath;
static NSMutableDictionary<NSString *, id> *stored;
static int starts;
static int stops;
static int writes;
static int removals;
static int synchronizations;
static int refreshes;
static int xpfStartResult;
static bool xpfErrorRead;
static bool missingOptional;
static bool invalidOptional;
static bool publishing;
uint64_t t1sz_boot;
static uint64_t t1sz_soc_fallback;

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
    assert(strcmp(path, fixturePath.fileSystemRepresentation) == 0);
    starts++;
    xpfErrorRead = false;
    return xpfStartResult;
}
static const char *xpf_get_error(void) {
    xpfErrorRead = true;
    return "fixture error";
}
static xpc_object_t xpf_construct_offset_dictionary(const char **sets) {
    assert(strcmp(sets[0], "base") == 0);
    return xpc_null_create();
}
static uint64_t xpf_item_resolve(const char *key) {
    if (!strcmp(key, "kernelSymbol.kernproc")) return gXPF.kernelBase + 0x100;
    if (!strcmp(key, "kernelSymbol.allproc")) {
        return invalidOptional ? gXPF.kernelBase - 0x100 :
               missingOptional ? 0 : gXPF.kernelBase + 0x200;
    }
    if (!strcmp(key, "kernelSymbol.rootvnode")) return gXPF.kernelBase + 0x300;
    if (!strcmp(key, "kernelStruct.proc.struct_size")) return 0x400;
    return 0;
}
static uint64_t xpf_gett1szboot(void) {
    return invalidOptional ? 64 : missingOptional ? 0 : 0x23;
}
static void xpf_stop(void) {
    assert(starts > stops);
    if (xpfStartResult != 0) assert(xpfErrorRead);
    stops++;
}
static void EagleSetEnginePreference(NSUserDefaults *defaults, NSString *key, id value) {
    (void)defaults;
    if (publishing && ![key isEqualToString:kkerncacheidentitykey]) {
        assert(stored[kkerncacheidentitykey] == nil);
    }
    writes++;
    stored[key] = value;
    if ([key isEqualToString:kkerncacheidentitykey]) publishing = false;
}
static void EagleRemoveEnginePreference(NSUserDefaults *defaults, NSString *key) {
    (void)defaults;
    removals++;
    [stored removeObjectForKey:key];
    if ([key isEqualToString:kkerncacheidentitykey]) publishing = true;
}
static NSString *kcpath(void) { return fixturePath; }

/* REAL_PREFLIGHT */
/* REAL_SOC_FALLBACK */
/* REAL_RESOLVE */
/* REAL_VALID */
/* REAL_LOAD */

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        fixturePath = [root stringByAppendingPathComponent:@"kernelcache"];
        const uint8_t magic[] = {0x30, 0x84, 0, 0, 0, 0};
        assert([[NSData dataWithBytes:magic length:sizeof(magic)]
                writeToFile:fixturePath atomically:YES]);
        assert(iskcachevalid(fixturePath));

        NSString *shortPath = [root stringByAppendingPathComponent:@"short"];
        assert([[NSData dataWithBytes:magic length:2] writeToFile:shortPath atomically:YES]);
        assert(!iskcachevalid(shortPath));
        NSString *badPath = [root stringByAppendingPathComponent:@"bad"];
        assert([@"bad image" writeToFile:badPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        assert(!iskcachevalid(badPath));
        assert(kernelcachefilepreflight(badPath, false)); // XPF decides format validity.
        const uint8_t macho[] = {0xcf, 0xfa, 0xed, 0xfe, 0, 0};
        const uint8_t fat[] = {0xca, 0xfe, 0xba, 0xbe, 0, 0};
        NSString *machoPath = [root stringByAppendingPathComponent:@"macho"];
        NSString *fatPath = [root stringByAppendingPathComponent:@"fat"];
        assert([[NSData dataWithBytes:macho length:sizeof(macho)] writeToFile:machoPath atomically:YES]);
        assert([[NSData dataWithBytes:fat length:sizeof(fat)] writeToFile:fatPath atomically:YES]);
        assert(kernelcachefilepreflight(machoPath, false) &&
               kernelcachefilepreflight(fatPath, false));
        assert(!iskcachevalid(machoPath) && !iskcachevalid(fatPath));
        NSString *linked = [root stringByAppendingPathComponent:@"linked"];
        assert(symlink(fixturePath.fileSystemRepresentation, linked.fileSystemRepresentation) == 0);
        assert(!iskcachevalid(linked));
        NSString *hardlinked = [root stringByAppendingPathComponent:@"hardlinked"];
        assert(link(fixturePath.fileSystemRepresentation, hardlinked.fileSystemRepresentation) == 0);
        assert(!iskcachevalid(hardlinked) && !iskcachevalid(fixturePath));
        assert(unlink(hardlinked.fileSystemRepresentation) == 0);
        assert(iskcachevalid(fixturePath));
        NSString *fifo = [root stringByAppendingPathComponent:@"fifo"];
        assert(mkfifo(fifo.fileSystemRepresentation, 0600) == 0);
        assert(!iskcachevalid(fifo) && !iskcachevalid(root));

        // The resolver adds no new size cap to previously admitted cache paths.
        NSString *sparse = [root stringByAppendingPathComponent:@"sparse"];
        int sparseFD = open(sparse.fileSystemRepresentation, O_CREAT | O_EXCL | O_RDWR, 0600);
        assert(sparseFD >= 0 && write(sparseFD, magic, sizeof(magic)) == sizeof(magic));
        assert(ftruncate(sparseFD, 1073741825LL) == 0);
        assert(close(sparseFD) == 0 && iskcachevalid(sparse));

        stored = [@{@"kernelcache.runtime_identity": @"old-device/old-build",
                    @"kernelcache_path": @"previous-cache"} mutableCopy];
        fixtureIdentity = nil;
        assert(!resolvekernoffsets(fixturePath));
        assert(starts == 0 && stops == 0 && writes == 0 && refreshes == 0 &&
               synchronizations == 0);
        assert([stored[@"kernelcache.runtime_identity"] isEqualToString:@"old-device/old-build"]);
        assert([stored[@"kernelcache_path"] isEqualToString:@"previous-cache"]);

        fixtureIdentity = @"iPhone17,3/22G91";
        assert(!resolvekernoffsets(linked));
        assert(!resolvekernoffsets(fifo));
        assert(starts == 0 && writes == 0 && removals == 0);
        stored[kmacprocenforcekey] = @42;
        assert(resolvekernoffsets(fixturePath));
        assert(starts == 1 && stops == 1 && writes > 0 && refreshes == 1 &&
               synchronizations == 1);
        assert([stored[@"kernelcache.runtime_identity"] isEqualToString:fixtureIdentity]);
        assert([stored[@"kernelcache_path"] isEqualToString:fixturePath]);
        assert([stored[@"kernprocoff"] unsignedLongLongValue] == 0x100);
        assert([stored[@"allprocoff"] unsignedLongLongValue] == 0x200);
        assert(stored[kmacprocenforcekey] == nil);

        missingOptional = true;
        t1sz_soc_fallback = knownt1szfallback(true, false, true, false);
        assert(t1sz_soc_fallback == 0x11);
        stored[kmacprocenforcekey] = @42;
        assert(resolvekernoffsets(fixturePath));
        assert(starts == 2 && stops == 2 && refreshes == 2);
        assert(stored[@"allprocoff"] == nil &&
               [stored[@"t1sz_boot"] unsignedLongLongValue] == 0x11 &&
               [stored[@"offset.t1sz_boot"] unsignedLongLongValue] == 0x11 &&
               stored[kmacprocenforcekey] == nil);
        assert(t1sz_boot == 0x11 && stored[kkerncacheidentitykey] != nil);

        missingOptional = false;
        invalidOptional = true;
        // The baseline's A15 fallback begins at iOS 18.0, not 18.1.
        t1sz_soc_fallback = knownt1szfallback(false, false, true, true);
        assert(t1sz_soc_fallback == 0x19);
        assert(resolvekernoffsets(fixturePath));
        assert(stored[@"allprocoff"] == nil &&
               [stored[@"t1sz_boot"] unsignedLongLongValue] == 0x19 &&
               t1sz_boot == 0x19);
        invalidOptional = false;

        // The same A15 on iOS 17.x had no built-in 0x19 fallback.
        t1sz_soc_fallback = knownt1szfallback(false, false, true, false);
        assert(t1sz_soc_fallback == 0);
        missingOptional = true;
        int writesBeforeFailure = writes;
        int removalsBeforeFailure = removals;
        int syncsBeforeFailure = synchronizations;
        assert(!resolvekernoffsets(fixturePath));
        assert(starts == 4 && stops == 4 && writes == writesBeforeFailure &&
               removals == removalsBeforeFailure && synchronizations == syncsBeforeFailure);
        assert(t1sz_boot == 0x19 &&
               [stored[@"t1sz_boot"] unsignedLongLongValue] == 0x19);
        missingOptional = false;

        // A disappeared file or dangling link must fail before XPF and before
        // replacing previously verified offsets or the cache pathname.
        NSDictionary *previousPreferences = [stored copy];
        int previousWrites = writes;
        int previousRemovals = removals;
        int previousSyncs = synchronizations;
        fixturePath = [root stringByAppendingPathComponent:@"dangling"];
        assert(symlink("nonexistent", fixturePath.fileSystemRepresentation) == 0);
        assert(!dlkcache() && starts == 4);
        assert(unlink(fixturePath.fileSystemRepresentation) == 0);
        fixturePath = [root stringByAppendingPathComponent:@"missing"];
        assert(!dlkcache() && starts == 4);
        assert(access(fixturePath.fileSystemRepresentation, F_OK) != 0);
        assert(writes == previousWrites && removals == previousRemovals &&
               synchronizations == previousSyncs && [stored isEqualToDictionary:previousPreferences]);

        // A published file still reaches XPF. XPF decides whether a regular
        // but malformed image can be resolved.
        fixturePath = badPath;
        xpfStartResult = -1;
        assert(!dlkcache() && starts == 5);
        assert(stops == 5);
        assert(writes == previousWrites && removals == previousRemovals &&
               synchronizations == previousSyncs && [stored isEqualToDictionary:previousPreferences]);

        NSString *capturedPath = [root stringByAppendingPathComponent:@"captured"];
        assert([[NSData dataWithBytes:magic length:sizeof(magic)] writeToFile:capturedPath atomically:YES]);
        fixturePath = capturedPath;
        xpfStartResult = 0;
        assert(dlkcache() && starts == 6);
        assert(stops == 6);
        assert(iskcachevalid(fixturePath));
        NSString *importedPath = [root stringByAppendingPathComponent:@"imported"];
        assert([[NSData dataWithBytes:magic length:sizeof(magic)] writeToFile:importedPath atomically:YES]);
        fixturePath = importedPath;
        assert(dlkcache() && starts == 7);
        assert(iskcachevalid(fixturePath));
        int beforeLegacy = starts;
        fixturePath = machoPath;
        assert(dlkcache() && starts == beforeLegacy + 1);
        fixturePath = fatPath;
        assert(dlkcache() && starts == beforeLegacy + 2);
        puts("PASS: native preflight, absent-file rejection, published capture/import resolution, SoC t1sz fallback and offset publication");
    }
    return 0;
}
'''
    # The real function uses NSUserDefaults synchronize; the fixture records
    # the saved values and does not touch app-global preferences.
    for marker, body in (
        ("/* REAL_PREFLIGHT */", preflight),
        ("/* REAL_SOC_FALLBACK */", soc_fallback),
        ("/* REAL_VALID */", valid),
        ("/* REAL_LOAD */", load),
    ):
        fixture = fixture.replace(marker, body)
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
        subprocess.run([str(executable), directory], cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
