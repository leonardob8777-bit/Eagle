#import <Foundation/Foundation.h>
#import <sys/types.h>

NS_ASSUME_NONNULL_BEGIN

/// Exact device/build routes admitted by Terminus's SpringBoard overlay demo.
/// This identifies upstream demo code; it does not imply an Eagle renderer.
typedef NS_ENUM(NSInteger, EagleTerminusSpringBoardDemoRoute) {
    EagleTerminusSpringBoardDemoRouteNone = 0,
    EagleTerminusSpringBoardDemoRouteLegacy24B156 = 1,
    EagleTerminusSpringBoardDemoRouteDuo24A94425 = 2,
    EagleTerminusSpringBoardDemoRouteDuo24A446 = 3,
    EagleTerminusSpringBoardDemoRouteDuo24A446Phone16 = 4,
};

typedef struct {
    EagleTerminusSpringBoardDemoRoute demoRoute;
    /// False means the KRW fields were not read because native state was busy.
    BOOL nativeLeaseAcquired;
    BOOL kernelSessionReady;
    BOOL mappedKernelRead;
    BOOL mappedKernelWrite;
    /// -1 means the live process list was unavailable or SpringBoard was absent.
    /// It must not be used as a cached kernel proc identity.
    pid_t observedSpringBoardPID;
} EagleTerminusSpringBoardPreflight;

FOUNDATION_EXPORT EagleTerminusSpringBoardDemoRoute
EagleTerminusSpringBoardDemoRouteForTarget(NSString *machine,
                                            NSString *build);

/// Read-only live PID lookup; does not depend on DarkSword's proc offsets.
/// The name must fit the kernel's 16-byte process command field.
FOUNDATION_EXPORT pid_t EagleTerminusObservedPIDForName(const char * _Nullable name);

FOUNDATION_EXPORT pid_t EagleTerminusObservedSpringBoardPID(void);

/// Captures current identity and KRW state. No RemoteCall or renderer is run.
FOUNDATION_EXPORT EagleTerminusSpringBoardPreflight
EagleTerminusSpringBoardCapturePreflight(void);

NS_ASSUME_NONNULL_END
