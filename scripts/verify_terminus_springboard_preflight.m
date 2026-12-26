#import <Foundation/Foundation.h>

#import "EagleTerminusSpringBoardPreflight.h"
#import "EagleNativeRemoteLease.h"
#import "krw.h"

#include <assert.h>
#include <stdlib.h>
#include <unistd.h>

// This host test has no kernel session. The stubs verify that the native
// preflight reports observed state without initializing an exploit.
BOOL krw_is_ready(void) { return NO; }
KRWInfo krw_info(void) { return (KRWInfo){0}; }

static void ExpectRoute(NSString *machine, NSString *build,
                        EagleTerminusSpringBoardDemoRoute route) {
    assert(EagleTerminusSpringBoardDemoRouteForTarget(machine, build) == route);
}

int main(void) {
    @autoreleasepool {
        ExpectRoute(@"iPhone12,8", @"24B156",
                    EagleTerminusSpringBoardDemoRouteLegacy24B156);
        ExpectRoute(@"iPhone19,4", @"24A94425",
                    EagleTerminusSpringBoardDemoRouteDuo24A94425);
        ExpectRoute(@"iPhone19,2", @"24A446",
                    EagleTerminusSpringBoardDemoRouteDuo24A446);
        ExpectRoute(@"iPhone16,2", @"24A446",
                    EagleTerminusSpringBoardDemoRouteDuo24A446Phone16);
        ExpectRoute(@"iPhone16,2", @"24B156",
                    EagleTerminusSpringBoardDemoRouteNone);
        ExpectRoute(@"iPhone12,8", @"24A446",
                    EagleTerminusSpringBoardDemoRouteNone);
        ExpectRoute(@"iPhone19,4", @"24C65",
                    EagleTerminusSpringBoardDemoRouteNone);
        ExpectRoute(@"iPad16,1", @"24B156",
                    EagleTerminusSpringBoardDemoRouteNone);
        ExpectRoute(@"iPhone19,4", @"wrong-build",
                    EagleTerminusSpringBoardDemoRouteNone);

        const char *ownName = getprogname();
        assert(ownName && ownName[0]);
        assert(EagleTerminusObservedPIDForName(ownName) == getpid());
        assert(EagleTerminusObservedPIDForName("") == -1);
        assert(EagleTerminusObservedPIDForName(NULL) == -1);

        uint64_t token = eagle_rc_lease_try_prepare(NULL);
        assert(token != 0);
        EagleTerminusSpringBoardPreflight busy =
            EagleTerminusSpringBoardCapturePreflight();
        assert(!busy.nativeLeaseAcquired);
        assert(!busy.kernelSessionReady);
        eagle_rc_lease_abort_prepare(token);

        EagleTerminusSpringBoardPreflight preflight =
            EagleTerminusSpringBoardCapturePreflight();
        assert(preflight.nativeLeaseAcquired);
        assert(!preflight.kernelSessionReady);
        assert(!preflight.mappedKernelRead);
        assert(!preflight.mappedKernelWrite);
        printf("Terminus SpringBoard preflight: profile and live PID PASS\n");
    }
    return 0;
}
