#import "EagleTerminusSpringBoardPreflight.h"

#import "krw.h"
#import "EagleNativeRemoteLease.h"

#import <stdlib.h>
#import <string.h>
#import <sys/proc.h>
#import <sys/sysctl.h>

// Target identities match Terminus 0d8a848 + PR #15 (ae75bf8d) demo_target.m.
EagleTerminusSpringBoardDemoRoute
EagleTerminusSpringBoardDemoRouteForTarget(NSString *machine,
                                            NSString *build) {
    if ([machine isEqualToString:@"iPhone12,8"] &&
        [build isEqualToString:@"24B156"]) {
        return EagleTerminusSpringBoardDemoRouteLegacy24B156;
    }
    if ([machine isEqualToString:@"iPhone19,4"] &&
        [build isEqualToString:@"24A94425"]) {
        return EagleTerminusSpringBoardDemoRouteDuo24A94425;
    }
    if ([machine isEqualToString:@"iPhone19,2"] &&
        [build isEqualToString:@"24A446"]) {
        return EagleTerminusSpringBoardDemoRouteDuo24A446;
    }
    if ([machine isEqualToString:@"iPhone16,2"] &&
        [build isEqualToString:@"24A446"]) {
        return EagleTerminusSpringBoardDemoRouteDuo24A446Phone16;
    }
    return EagleTerminusSpringBoardDemoRouteNone;
}

static NSString *EagleTerminusSystemValue(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 ||
        size < 2 || size > 256) {
        return @"";
    }
    char value[256] = {0};
    if (sysctlbyname(name, value, &size, NULL, 0) != 0 ||
        size == 0 || size > sizeof(value)) {
        return @"";
    }
    value[sizeof(value) - 1] = '\0';
    return [NSString stringWithUTF8String:value] ?: @"";
}

pid_t EagleTerminusObservedPIDForName(const char * _Nullable name) {
    // Mirrors the bounded live kern.proc.all lookup in Terminus's demo.
    // A sandbox denial is an unknown observation, not an absent process.
    if (!name || !name[0] || strlen(name) >= 16) return -1;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t bytes = 0;
    if (sysctl(mib, 4, NULL, &bytes, NULL, 0) != 0 ||
        bytes == 0 || bytes > 4 * 1024 * 1024) {
        return -1;
    }
    struct kinfo_proc *processes = malloc(bytes);
    if (!processes) return -1;
    if (sysctl(mib, 4, processes, &bytes, NULL, 0) != 0) {
        free(processes);
        return -1;
    }
    pid_t found = -1;
    size_t count = bytes / sizeof(*processes);
    for (size_t index = 0; index < count; ++index) {
        if (strncmp(processes[index].kp_proc.p_comm, name, 16) == 0) {
            found = processes[index].kp_proc.p_pid;
            break;
        }
    }
    free(processes);
    return found;
}

pid_t EagleTerminusObservedSpringBoardPID(void) {
    return EagleTerminusObservedPIDForName("SpringBoard");
}

EagleTerminusSpringBoardPreflight
EagleTerminusSpringBoardCapturePreflight(void) {
    EagleTerminusSpringBoardPreflight result = {0};
    NSString *machine = EagleTerminusSystemValue("hw.machine");
    NSString *build = EagleTerminusSystemValue("kern.osversion");
    result.demoRoute = EagleTerminusSpringBoardDemoRouteForTarget(machine, build);
    result.observedSpringBoardPID = EagleTerminusObservedSpringBoardPID();
    if (!eagle_rc_lease_begin_operation()) return result;
    result.nativeLeaseAcquired = YES;
    result.kernelSessionReady = krw_is_ready();
    if (result.kernelSessionReady) {
        KRWInfo info = krw_info();
        result.mappedKernelRead =
            (info.capabilities & KRWCapabilityArbitraryMappedRead) != 0;
        result.mappedKernelWrite =
            (info.capabilities & KRWCapabilityArbitraryMappedWrite) != 0;
    }
    eagle_rc_lease_end_operation();
    return result;
}
