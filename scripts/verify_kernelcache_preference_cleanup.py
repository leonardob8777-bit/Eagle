#!/usr/bin/env python3
"""Exercise the actual kernelcache preference reset with isolated defaults."""

from pathlib import Path
import subprocess
import tempfile
import uuid

from verify_eagle_core_module_build import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/offsets.m"
PREFERENCES = ROOT / "EagleSources/EagleAdapters/Preferences/EagleEnginePreferences.m"
HEADER_DIR = PREFERENCES.parent


def main() -> None:
    source = SOURCE.read_text()
    helper = declaration(source, "void eagle_clear_cached_kernelcache_preferences(void) {")
    legacy_clear = declaration(source, "void clearkerncachedata(void) {")
    assert helper.count("EagleRemoveEnginePreference(defaults,") >= 10
    assert "lstat(backup.fileSystemRepresentation, &backupStatus)" in legacy_clear
    assert legacy_clear.index("lstat(backup.fileSystemRepresentation") < legacy_clear.index(
        "unlink(path.fileSystemRepresentation)"
    )
    helper = helper.replace("[NSUserDefaults standardUserDefaults]", "fixtureDefaults", 1)
    fixture = r'''
#import <Foundation/Foundation.h>
#import "EagleEnginePreferences.h"
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>

static NSUserDefaults *fixtureDefaults;
static NSString *fixtureCachePath;
static NSString *kcpath(void) { return fixtureCachePath; }
static NSString *const kkerncachekey = @"kernelcache_path";
static NSString *const kkernprockey = @"kernprocoff";
static NSString *const kallprockey = @"allprocoff";
static NSString *const krootvnodekey = @"rootvnodeoff";
static NSString *const kkernprocsize = @"kernproc_size";
static NSString *const kmacprocenforcekey = @"mac_proc_enforce_off";
static NSString *const kkerncacheidentitykey = @"kernelcache.runtime_identity";
static NSString *const koffsetidentitykey = @"offset.runtime_identity";
typedef struct { const char *name; uint32_t *value; } off32entry;
typedef struct { const char *name; uint64_t *value; } off64entry;
static off32entry const koff32entries[] = {{"fixture32", NULL}};
static off64entry const koff64entries[] = {{"fixture64", NULL}};
static NSString *offkey(const char *name) {
    return [NSString stringWithFormat:@"offset.%s", name];
}

/* ACTUAL_HELPER */
/* ACTUAL_LEGACY_CLEAR */

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 3);
        NSString *suite = [NSString stringWithUTF8String:argv[1]];
        NSString *root = [NSString stringWithUTF8String:argv[2]];
        fixtureDefaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        assert(fixtureDefaults != nil);
        NSArray<NSString *> *keys = @[
            kkerncachekey, kkernprockey, kallprockey, krootvnodekey,
            kkernprocsize, kmacprocenforcekey, kkerncacheidentitykey,
            koffsetidentitykey, @"offset.fixture32", @"offset.fixture64",
            @"offset.t1sz_boot", @"t1sz_boot"
        ];
        for (NSString *key in keys) {
            EagleSetEnginePreference(fixtureDefaults, key, @42);
        }
        EagleSetEnginePreference(fixtureDefaults, @"unrelated", @"keep");
        eagle_clear_cached_kernelcache_preferences();
        for (NSString *key in keys) {
            assert(EagleEnginePreferenceValue(fixtureDefaults, key) == nil);
        }
        assert([EagleEnginePreferenceString(fixtureDefaults, @"unrelated") isEqualToString:@"keep"]);

        fixtureCachePath = [root stringByAppendingPathComponent:@"kernelcache"];
        NSString *backup = [fixtureCachePath stringByAppendingString:@".eagle-previous"];
        NSString *victim = [root stringByAppendingPathComponent:@"victim"];
        NSData *activeBytes = [@"active-cache" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *previousBytes = [@"previous-cache" dataUsingEncoding:NSUTF8StringEncoding];
        assert([activeBytes writeToFile:fixtureCachePath atomically:NO]);
        assert([previousBytes writeToFile:backup atomically:NO]);
        EagleSetEnginePreference(fixtureDefaults, kkerncachekey, @"keep-active");
        clearkerncachedata();
        assert([[NSData dataWithContentsOfFile:fixtureCachePath] isEqualToData:activeBytes]);
        assert([[NSData dataWithContentsOfFile:backup] isEqualToData:previousBytes]);
        assert([EagleEnginePreferenceString(fixtureDefaults, kkerncachekey) isEqualToString:@"keep-active"]);

        assert(unlink(backup.fileSystemRepresentation) == 0);
        assert([previousBytes writeToFile:victim atomically:NO]);
        assert(symlink(victim.fileSystemRepresentation, backup.fileSystemRepresentation) == 0);
        clearkerncachedata();
        struct stat linkedBackup;
        assert(lstat(backup.fileSystemRepresentation, &linkedBackup) == 0 && S_ISLNK(linkedBackup.st_mode));
        assert([[NSData dataWithContentsOfFile:fixtureCachePath] isEqualToData:activeBytes]);
        assert([[NSData dataWithContentsOfFile:victim] isEqualToData:previousBytes]);
        assert([EagleEnginePreferenceString(fixtureDefaults, kkerncachekey) isEqualToString:@"keep-active"]);

        assert(unlink(backup.fileSystemRepresentation) == 0);
        clearkerncachedata();
        struct stat removedActive;
        assert(lstat(fixtureCachePath.fileSystemRepresentation, &removedActive) != 0 && errno == ENOENT);
        assert(EagleEnginePreferenceValue(fixtureDefaults, kkerncachekey) == nil);

        NSString *notDirectory = [root stringByAppendingPathComponent:@"not-directory"];
        assert([activeBytes writeToFile:notDirectory atomically:NO]);
        fixtureCachePath = [notDirectory stringByAppendingPathComponent:@"kernelcache"];
        EagleSetEnginePreference(fixtureDefaults, kkerncachekey, @"keep-on-lookup-error");
        clearkerncachedata();
        assert([[NSData dataWithContentsOfFile:notDirectory] isEqualToData:activeBytes]);
        assert([EagleEnginePreferenceString(fixtureDefaults, kkerncachekey) isEqualToString:@"keep-on-lookup-error"]);

        [fixtureDefaults removePersistentDomainForName:suite];
        puts("PASS: preference reset and legacy kernelcache clear preserve regular/symlink recovery copies");
    }
    return 0;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-kcache-preferences-") as directory:
        work = Path(directory)
        test = work / "Cleanup.m"
        test.write_text(fixture.replace("/* ACTUAL_HELPER */", helper).replace(
            "/* ACTUAL_LEGACY_CLEAR */", legacy_clear
        ))
        binary = work / "verify"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            "-I", str(HEADER_DIR), str(PREFERENCES), str(test),
            "-framework", "Foundation", "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        files = work / "files"
        files.mkdir()
        subprocess.run([str(binary), "test.eagle.kcache.cleanup." + uuid.uuid4().hex,
                        str(files)],
                       cwd=ROOT, check=True, timeout=30)


if __name__ == "__main__":
    main()
