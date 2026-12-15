#!/usr/bin/env python3
"""Exercise Screen Time preference backup and restore with real temporary files."""

from pathlib import Path
import re
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def function(source: str, name: str) -> str:
    match = re.search(r"(?:static )?(?:void|bool) " + name + r"\s*\([^)]*\)\s*\{", source)
    assert match, f"Missing native function {name}"
    cursor = match.end()
    depth = 1
    while depth:
        assert cursor < len(source), f"Unclosed native function {name}"
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[match.start():cursor]


root = Path(__file__).resolve().parents[1]
source = (root / app_source_path("kexploit/screentime.m")).read_text()
functions = "\n".join(function(source, name) for name in (
    "st_valid_prefs_plist", "st_backup_prefs", "st_remove_prefs", "st_restore_prefs",
    "screentime_disable", "screentime_enable",
))

harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <objc/runtime.h>

static const char *kSTBackupPath;
static const char *kSTPrefsPath;
static int patchCalls = 0;
static int ownerCalls = 0;
static int modeCalls = 0;
static int ownerResult = 0;
static int modeResult = 0;
static bool ready = true;
static bool eagle_rc_lease_begin_operation(void) { return true; }
static void eagle_rc_lease_end_operation(void) {}
static bool ds_is_ready(void) { return ready; }
static int apfs_own(const char *path, uid_t uid, gid_t gid) {
    (void)path; (void)uid; (void)gid;
    ownerCalls++;
    return ownerResult;
}
static int apfs_mod(const char *path, mode_t mode) {
    (void)path; (void)mode;
    modeCalls++;
    return modeResult;
}
static void st_killproc(const char *name) { (void)name; }
static bool st_patch_disabled_plist(bool agent, bool usage, bool homed, bool family, bool disabled) {
    (void)agent; (void)usage; (void)homed; (void)family; (void)disabled;
    patchCalls++;
    return true;
}
''' + functions + r'''

static NSString *base;
static IMP originalCopy;
static bool partialBackupCopy;
static bool partialStageCopy;
static BOOL fixtureCopy(id manager, SEL selector, NSString *source,
                        NSString *destination, NSError **error) {
    bool inject = (partialBackupCopy && [destination isEqualToString:@(kSTBackupPath)]) ||
                  (partialStageCopy && [destination containsString:@".eagle-restore-"]);
    if (!inject) {
        return ((BOOL (*)(id, SEL, NSString *, NSString *, NSError **))originalCopy)(
            manager, selector, source, destination, error);
    }
    assert([@"partial" writeToFile:destination atomically:YES
                           encoding:NSUTF8StringEncoding error:nil]);
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:9999 userInfo:nil];
    return NO;
}
static void paths(NSString *prefs, NSString *backup) {
    kSTPrefsPath = strdup(prefs.UTF8String);
    kSTBackupPath = strdup(backup.UTF8String);
    patchCalls = ownerCalls = modeCalls = 0;
    ownerResult = modeResult = 0;
    ready = true;
}
static void writeText(NSString *path, NSString *text) {
    assert([@{ @"value": text } writeToFile:path atomically:YES]);
}
static void expectText(NSString *path, NSString *expected) {
    NSString *actual = [NSDictionary dictionaryWithContentsOfFile:path][@"value"];
    if (![actual isEqualToString:expected]) {
        fprintf(stderr, "Expected original prefs at %s, got %s\n",
                path.UTF8String, actual.UTF8String ?: "<missing>");
        abort();
    }
}
static NSString *scenario(NSString *name) {
    NSString *path = [base stringByAppendingPathComponent:name];
    assert([[NSFileManager defaultManager] createDirectoryAtPath:path
                                     withIntermediateDirectories:YES attributes:nil error:nil]);
    return path;
}
int main(void) {
    @autoreleasepool {
        Method copyMethod = class_getInstanceMethod(NSFileManager.class,
            @selector(copyItemAtPath:toPath:error:));
        originalCopy = method_setImplementation(copyMethod, (IMP)fixtureCopy);
        base = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [@"eagle-st-restore-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        assert([[NSFileManager defaultManager] createDirectoryAtPath:base
                                    withIntermediateDirectories:YES attributes:nil error:nil]);

        NSString *dir = scenario(@"failed-backup");
        NSString *prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        NSString *backup = [dir stringByAppendingPathComponent:@"missing/backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        if (screentime_disable(true, true, false, false) || patchCalls != 0) {
            fprintf(stderr, "disable reported success or patched launchd after backup failure\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"partial-backup-copy");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        partialBackupCopy = true;
        if (screentime_disable(true, true, false, false) || patchCalls != 0) {
            fprintf(stderr, "disable accepted a partial backup copy\n");
            abort();
        }
        partialBackupCopy = false;
        expectText(prefs, @"original");
        assert(access(backup.UTF8String, F_OK) != 0);

        dir = scenario(@"missing-backup");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        if (!screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable failed without an existing backup\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"partial-stage-copy");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        writeText(backup, @"saved");
        partialStageCopy = true;
        if (screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable accepted a partial stage copy\n");
            abort();
        }
        partialStageCopy = false;
        expectText(prefs, @"original");
        NSArray<NSString *> *entries = [[NSFileManager defaultManager]
            contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *entry in entries) {
            assert(![entry containsString:@".eagle-restore-"]);
        }

        dir = scenario(@"successful-backup");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        if (!screentime_disable(true, true, false, false) || patchCalls != 1) {
            fprintf(stderr, "disable failed with valid prefs and backup destination\n");
            abort();
        }
        expectText(backup, @"original");
        assert(access(prefs.UTF8String, F_OK) != 0);

        dir = scenario(@"invalid-backup");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        assert([[NSFileManager defaultManager] createDirectoryAtPath:backup
                                    withIntermediateDirectories:NO attributes:nil error:nil]);
        if (screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable accepted a directory backup\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"malformed-backup");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        assert([@"not a plist" writeToFile:backup atomically:YES
                                   encoding:NSUTF8StringEncoding error:nil]);
        if (screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable accepted a malformed backup\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"directory-target");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        assert([[NSFileManager defaultManager] createDirectoryAtPath:prefs
                                    withIntermediateDirectories:NO attributes:nil error:nil]);
        writeText(backup, @"saved");
        assert(!st_remove_prefs());
        if (screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable replaced a directory at prefs path\n");
            abort();
        }
        struct stat targetInfo;
        assert(lstat(prefs.UTF8String, &targetInfo) == 0 && S_ISDIR(targetInfo.st_mode));

        dir = scenario(@"symlink-target");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        NSString *real = [dir stringByAppendingPathComponent:@"real.plist"];
        paths(prefs, backup);
        writeText(real, @"original");
        writeText(backup, @"saved");
        assert(symlink(real.UTF8String, prefs.UTF8String) == 0);
        assert(!st_remove_prefs());
        if (screentime_enable() || patchCalls != 1) {
            fprintf(stderr, "enable replaced a symlink at prefs path\n");
            abort();
        }
        assert(lstat(prefs.UTF8String, &targetInfo) == 0 && S_ISLNK(targetInfo.st_mode));
        expectText(real, @"original");

        dir = scenario(@"owner-failure");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        writeText(backup, @"saved");
        ownerResult = -1;
        if (screentime_enable() || patchCalls != 1 || ownerCalls != 1 || modeCalls != 0) {
            fprintf(stderr, "enable accepted owner failure or continued to mode/launchd\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"mode-failure");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        writeText(backup, @"saved");
        modeResult = -1;
        if (screentime_enable() || patchCalls != 1 || ownerCalls != 1 || modeCalls != 1) {
            fprintf(stderr, "enable accepted mode failure or patched launchd\n");
            abort();
        }
        expectText(prefs, @"original");

        dir = scenario(@"successful-restore");
        prefs = [dir stringByAppendingPathComponent:@"prefs.plist"];
        backup = [dir stringByAppendingPathComponent:@"backup.plist"];
        paths(prefs, backup);
        writeText(prefs, @"original");
        writeText(backup, @"saved");
        if (!screentime_enable() || patchCalls != 1 || ownerCalls != 1 || modeCalls != 1) {
            fprintf(stderr, "enable failed to restore valid backup\n");
            abort();
        }
        expectText(prefs, @"saved");
        assert([[NSFileManager defaultManager] removeItemAtPath:base error:nil]);
        method_setImplementation(copyMethod, originalCopy);
    }
    puts("PASS: Screen Time preserves prefs on backup/restore failure and reports APFS errors");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-st-prefs-fixture-") as directory:
    fixture = Path(directory) / "Fixture.m"
    fixture.write_text(harness)
    binary = Path(directory) / "verify"
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
         "-framework", "Foundation", str(fixture), "-o", str(binary)],
        check=True, timeout=55,
    )
    subprocess.run([str(binary)], check=True, timeout=20)
