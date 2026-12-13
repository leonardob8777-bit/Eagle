#import <Foundation/Foundation.h>
#include <assert.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach/mach.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *fixtureRoot;
static NSString *fixtureSeedPath;
static int64_t fixtureSeedResult = 77;
static bool fixtureEmptyDocuments;
static int fixtureMode;
static int fixtureOpened;
static int fixtureClosed;
static int fixtureUnlinked;
static char fixtureMarker[64];
static size_t fixtureMarkerSize;
static bool fixtureExpectMobile;
static char fixtureProductionPath[PATH_MAX];
static NSString *fixtureCurrentPath;
static NSString *fixtureExistingTarget;
static void sbx_log(const char *format, ...) { (void)format; }

static NSArray<NSString *> *fixture_search_paths(NSSearchPathDirectory directory, NSSearchPathDomainMask domains, BOOL expand) {
    (void)directory; (void)domains; (void)expand;
    return fixtureEmptyDocuments ? @[] : @[fixtureRoot];
}
static NSString *fixture_home(void) { return fixtureRoot; }
static int64_t ios16_seed_path(NSString *path) {
    fixtureSeedPath = [path copy];
    return fixtureSeedResult;
}
static NSString *fixtureAccessPath(void) { return fixtureCurrentPath; }
static DIR *fixture_opendir(const char *path) {
    assert(strcmp(path, fixtureRoot.fileSystemRepresentation) == 0);
    return fixtureMode == 1 ? NULL : opendir(path);
}
static int fixture_open(const char *path, int flags, ...) {
    const char *prefix = fixtureExpectMobile
        ? "/var/mobile/.eagle-sandbox-probe-"
        : "/private/var/mobile/Library/Preferences/.eagle-sbx-access-";
    assert(strncmp(path, prefix, strlen(prefix)) == 0);
    const char *suffix = strrchr(path, '-');
    assert(suffix && strlen(++suffix) == 32);
    for (const char *digit = suffix; *digit; digit++) assert(isxdigit(*digit));
    assert(flags == (O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC));
    va_list arguments;
    va_start(arguments, flags);
    mode_t mode = (mode_t)va_arg(arguments, int);
    va_end(arguments);
    assert(mode == 0600);
    fixtureOpened++;
    if (fixtureMode == 2 || fixtureMode == 8 || fixtureMode == 9) {
        errno = fixtureMode == 8 ? ENOSPC : (fixtureMode == 9 ? EPERM : EACCES);
        return -1;
    }
    snprintf(fixtureProductionPath, sizeof(fixtureProductionPath), "%s", path);
    fixtureCurrentPath = [fixtureRoot stringByAppendingPathComponent:
                          [NSString stringWithUTF8String:strrchr(path, '/') + 1]];
    if (fixtureMode == 5) {
        assert([@"existing file" writeToFile:fixtureCurrentPath atomically:YES
                                   encoding:NSUTF8StringEncoding error:nil]);
    } else if (fixtureMode == 6) {
        assert(symlink(fixtureExistingTarget.fileSystemRepresentation,
                       fixtureCurrentPath.fileSystemRepresentation) == 0);
    }
    return open(fixtureCurrentPath.fileSystemRepresentation, flags, mode);
}
static ssize_t fixture_write(int fd, const void *bytes, size_t length) {
    assert(length < sizeof(fixtureMarker));
    memcpy(fixtureMarker, bytes, length); fixtureMarker[length] = '\0'; fixtureMarkerSize = length;
    if (fixtureMode == 3) return 0;
    return write(fd, bytes, length);
}
static int fixture_close(int fd) {
    fixtureClosed++;
    int result = close(fd);
    if (fixtureMode == 7) { errno = EIO; return -1; }
    return result;
}
static int fixture_unlink(const char *path) {
    assert(strcmp(path, fixtureProductionPath) == 0);
    assert(fixtureClosed == 0 && "probe path must be removed while descriptor is open");
    fixtureUnlinked++;
    if (fixtureMode == 4) { errno = EACCES; return -1; }
    return unlink(fixtureCurrentPath.fileSystemRepresentation);
}

static mach_port_t fixture_bootstrap_port = 123;
static mach_port_t fixture_task_self = 456;
static int fixtureLookupCount;
static int fixtureDeallocateCount;
static int fixtureSpringBoardCount;
static int fixtureDebugCount;
static int fixtureRound;
static kern_return_t fixtureLookupResult = KERN_SUCCESS;
static mach_port_t fixtureReturnedPort = MACH_PORT_NULL;
static char fixtureService[128];
static kern_return_t fixture_lookup(mach_port_t bootstrap, const char *name, mach_port_t *port) {
    assert(bootstrap == fixture_bootstrap_port);
    fixtureLookupCount++;
    snprintf(fixtureService, sizeof(fixtureService), "%s", name);
    *port = fixtureReturnedPort;
    return fixtureLookupResult;
}
static kern_return_t fixture_deallocate(mach_port_t task, mach_port_t port) {
    assert(task == fixture_task_self && port == fixtureReturnedPort && port != MACH_PORT_NULL);
    fixtureDeallocateCount++;
    return KERN_SUCCESS;
}
static const char *fixture_error_string(kern_return_t error) { (void)error; return "simulated"; }
static void fixture_debug(const char *format, ...) { (void)format; fixtureDebugCount++; }
static void rc_ios16_poke_springboard_first_exception(const char *stage, int round) {
    assert(strcmp(stage, "wait") == 0);
    fixtureSpringBoardCount++; fixtureRound = round;
}

#define NSSearchPathForDirectoriesInDomains fixture_search_paths
#define NSHomeDirectory fixture_home
#define IOS16_TARGET_PATH fixtureRoot.fileSystemRepresentation
#define opendir fixture_opendir
#define open fixture_open
#define write fixture_write
#define close fixture_close
#define unlink fixture_unlink
#define bootstrap_look_up fixture_lookup
#define bootstrap_port fixture_bootstrap_port
#define mach_task_self_ fixture_task_self
#define mach_port_deallocate fixture_deallocate
#define mach_error_string fixture_error_string
#define RC_IOS16_DEBUG_LOG(...) fixture_debug(__VA_ARGS__)

/* ACTUAL_HELPERS */

#undef NSSearchPathForDirectoriesInDomains
#undef NSHomeDirectory
#undef IOS16_TARGET_PATH
#undef opendir
#undef open
#undef write
#undef close
#undef unlink
#undef bootstrap_look_up
#undef bootstrap_port
#undef mach_task_self_
#undef mach_port_deallocate
#undef mach_error_string
#undef RC_IOS16_DEBUG_LOG

static void testSeedProbe(void) {
    NSString *path = [fixtureRoot stringByAppendingPathComponent:@"eagle-sbx-probe"];
    NSString *legacy = [fixtureRoot stringByAppendingPathComponent:@"lara-sbx-probe"];
    [[NSFileManager defaultManager] createDirectoryAtPath:legacy withIntermediateDirectories:NO attributes:nil error:nil];
    NSData *old = [@"old probe evidence" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *legacyEvidence = [legacy stringByAppendingPathComponent:@"evidence"];
    assert([old writeToFile:legacyEvidence atomically:YES]);
    assert(ios16_seed_probe() == 77 && [fixtureSeedPath isEqualToString:path]);
    BOOL directory = NO;
    assert([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&directory] && directory);
    assert([[NSData dataWithContentsOfFile:legacyEvidence] isEqualToData:old]);
    fixtureEmptyDocuments = true;
    fixtureSeedResult = -1;
    assert(ios16_seed_probe() == -1 && [fixtureSeedPath isEqualToString:path]);
    assert([[NSData dataWithContentsOfFile:legacyEvidence] isEqualToData:old]);
    puts("PASS: actual seed probe uses Eagle directory and home fallback; simulated seed result and legacy evidence preserved");
}

static void testAccessProbe(void) {
    NSString *legacy = [fixtureRoot stringByAppendingPathComponent:@"lara-sbx-access.txt"];
    NSData *old = [@"old access evidence" dataUsingEncoding:NSUTF8StringEncoding];
    assert([old writeToFile:legacy atomically:YES]);
    fixtureExistingTarget = [fixtureRoot stringByAppendingPathComponent:@"existing-target"];
    assert([@"target unchanged" writeToFile:fixtureExistingTarget atomically:YES
                                 encoding:NSUTF8StringEncoding error:nil]);
    fixtureExpectMobile = false;
    for (fixtureMode = 0; fixtureMode < 8; fixtureMode++) {
        fixtureOpened = 0; fixtureClosed = 0; fixtureUnlinked = 0; fixtureMarkerSize = 0;
        fixtureCurrentPath = nil;
        fixtureProductionPath[0] = '\0';
        bool result = ios16_test_root_access();
        assert(result == (fixtureMode == 0));
        if (fixtureMode == 2 || fixtureMode == 4) assert(errno == EACCES);
        if (fixtureMode == 3 || fixtureMode == 7) assert(errno == EIO);
        if (fixtureMode == 5 || fixtureMode == 6) assert(errno == EEXIST);
        assert(fixtureOpened == 1);
        bool created = fixtureMode != 2 && fixtureMode != 5 && fixtureMode != 6;
        assert(fixtureClosed == (created ? 1 : 0));
        assert(fixtureUnlinked == (created ? 1 : 0));
        if (created) {
            assert(strcmp(fixtureMarker, "eagle-sbx-test\n") == 0);
            assert(fixtureMarkerSize == strlen("eagle-sbx-test\n"));
        }
        BOOL remains = fixtureAccessPath() &&
            [[NSFileManager defaultManager] fileExistsAtPath:fixtureAccessPath()];
        assert(remains == (fixtureMode == 4 || fixtureMode == 5 || fixtureMode == 6));
        if (fixtureMode == 5) {
            assert([[[NSString alloc] initWithContentsOfFile:fixtureAccessPath()
                            encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"existing file"]);
        }
        if (fixtureMode == 6) {
            assert([[[NSString alloc] initWithContentsOfFile:fixtureExistingTarget
                            encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"target unchanged"]);
        }
        if (remains) assert(unlink(fixtureAccessPath().fileSystemRepresentation) == 0);
        assert([[NSData dataWithContentsOfFile:legacy] isEqualToData:old]);
    }
    fixtureExpectMobile = true;
    for (int mode = 0; mode <= 7; mode += mode == 0 ? 5 : 1) {
        fixtureMode = mode;
        fixtureOpened = 0; fixtureClosed = 0; fixtureUnlinked = 0;
        fixtureCurrentPath = nil;
        sbx_probe_result_t result = sbx_has_existing_mobile_access();
        assert(result == (mode == 0 ? SBX_PROBE_VERIFIED : SBX_PROBE_ERROR));
        assert(fixtureOpened == 1);
        assert(fixtureClosed == (mode == 0 || mode == 7 ? 1 : 0));
        assert(fixtureUnlinked == (mode == 0 || mode == 7 ? 1 : 0));
        if (mode == 5) {
            assert([[[NSString alloc] initWithContentsOfFile:fixtureAccessPath()
                            encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"existing file"]);
        }
        if (mode == 6) {
            assert([[[NSString alloc] initWithContentsOfFile:fixtureExistingTarget
                            encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"target unchanged"]);
        }
        if (mode == 5 || mode == 6) assert(unlink(fixtureAccessPath().fileSystemRepresentation) == 0);
    }
    puts("PASS: exclusive sandbox probes preserve existing files and symlink targets; failures do not report access");
}

static void testProbeGate(void) {
    const int modes[] = {0, 2, 4, 5, 6, 7, 8, 9};
    fixtureExpectMobile = true;
    for (size_t i = 0; i < sizeof(modes) / sizeof(modes[0]); i++) {
        fixtureMode = modes[i];
        fixtureOpened = 0; fixtureClosed = 0; fixtureUnlinked = 0;
        fixtureCurrentPath = nil;
        int result = fixture_sbx_escape_prefix(0);
        int expected = fixtureMode == 0 ? 0 :
            (fixtureMode == 2 || fixtureMode == 9 ? 7 : -1);
        assert(result == expected);
        if (fixtureMode == 4 || fixtureMode == 5 || fixtureMode == 6) {
            assert(unlink(fixtureAccessPath().fileSystemRepresentation) == 0);
        }
    }
    puts("PASS: actual escape gate proceeds only after permission denial; cleanup and resource errors abort before kernel mutation");
}

static void testLookupRouting(void) {
    rc_ios16_poke_first_exception_target(NULL, 0);
    rc_ios16_poke_first_exception_target("other", 0);
    assert(fixtureLookupCount == 0 && fixtureSpringBoardCount == 0);
    rc_ios16_poke_first_exception_target("SpringBoard", 7);
    assert(fixtureLookupCount == 0 && fixtureSpringBoardCount == 1 && fixtureRound == 7);
    rc_ios16_poke_first_exception_target("launchd", 1);
    assert(fixtureLookupCount == 1 && fixtureDebugCount == 0 && fixtureDeallocateCount == 0);
    assert(strcmp(fixtureService, "eagle.rc-ios16.first-exception-poke") == 0);
    fixtureReturnedPort = 789;
    rc_ios16_poke_first_exception_target("launchd", 10);
    assert(fixtureLookupCount == 2 && fixtureDebugCount == 1 && fixtureDeallocateCount == 1);
    fixtureLookupResult = KERN_FAILURE; fixtureReturnedPort = MACH_PORT_NULL;
    rc_ios16_poke_first_exception_target("launchd", 0);
    assert(fixtureLookupCount == 3 && fixtureDebugCount == 2 && fixtureDeallocateCount == 1);
    fixtureReturnedPort = 790;
    rc_ios16_poke_first_exception_target("launchd", 1);
    assert(fixtureLookupCount == 4 && fixtureDebugCount == 2 && fixtureDeallocateCount == 2);
    puts("PASS: actual routing helper keeps target/round/error/port cleanup behavior with simulated bootstrap IPC only");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 2);
        fixtureRoot = [NSString stringWithUTF8String:argv[1]];
        assert(fixtureRoot.length && [[NSFileManager defaultManager] fileExistsAtPath:fixtureRoot]);
        testSeedProbe();
        testAccessProbe();
        testProbeGate();
        testLookupRouting();
    }
    return 0;
}
