#import "EagleTerminusSelfIdentity.h"

#import "../Terminus/sources/krw/krw.h"
#import "../Terminus/sources/krw/target_profile.h"
#import "../kexploit/TaskRop/EagleNativeRemoteLease.h"

#import <mach-o/loader.h>
#import <sys/sysctl.h>
#import <unistd.h>

// Both exact 24B156 socket profiles use this kernelcache static base. Keep
// the resolver detached if a later upstream profile changes that contract.
static const uint64_t kSocketStaticKernelBase = UINT64_C(0xfffffff00700c000);

static EagleTerminusSelfIdentityProof Failure(
    EagleTerminusSelfIdentityStatus status,
    const char *stage,
    int nativeStatus) {
    EagleTerminusSelfIdentityProof result = {
        .status = status,
        .stage = stage,
        .nativeStatus = nativeStatus,
    };
    return result;
}

static BOOL ReadSystemValue(const char *name, char *output, size_t capacity) {
    if (!name || !output || capacity < 2) return NO;
    output[0] = '\0';
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 ||
        size < 2 || size > capacity) return NO;
    if (sysctlbyname(name, output, &size, NULL, 0) != 0 ||
        size < 2 || size > capacity) return NO;
    output[capacity - 1] = '\0';
    return output[0] != '\0';
}

static int ReadLive64(uint64_t address, uint64_t *value, void *context) {
    (void)context;
    if (!value) return KRWStatusInvalidArgument;
    uint64_t observed = 0;
    int status = krw_kreadbuf(address, &observed, sizeof(observed));
    if (status == KRWStatusOK) *value = observed;
    return status;
}

EagleTerminusSelfIdentityProof EagleTerminusReadOwnProcTask(void) {
    char machine[128] = {0};
    char build[128] = {0};
    if (!ReadSystemValue("hw.machine", machine, sizeof(machine)) ||
        !ReadSystemValue("kern.osversion", build, sizeof(build)))
        return Failure(EagleTerminusSelfIdentityUnsupportedTarget,
                       "runtime-identity", 0);
    EagleTerminusSelfProfile route =
        EagleTerminusSelfProfileForTarget(machine, build);
    if (route == EagleTerminusSelfProfileNone)
        return Failure(EagleTerminusSelfIdentityUnsupportedTarget,
                       "exact-target", 0);

    NSString *machineName = [NSString stringWithUTF8String:machine];
    NSString *buildName = [NSString stringWithUTF8String:build];
    const KRWTargetProfile *profile =
        KRWTargetProfileFind(machineName, buildName);
    if (!profile || profile->staticKernelBase != kSocketStaticKernelBase)
        return Failure(EagleTerminusSelfIdentityProfileMismatch,
                       "upstream-profile", 0);

    if (!eagle_rc_lease_begin_operation())
        return Failure(EagleTerminusSelfIdentityNativeBusy,
                       "native-lease", 0);
    @try {
        if (!krw_is_ready())
            return Failure(EagleTerminusSelfIdentityNotReady,
                           "kernel-session", 0);
        KRWInfo info = krw_info();
        size_t expectedSourceGuard =
            (route == EagleTerminusSelfProfileIPhone16_2_24A446) ? 0x30 : 0;
        if ((info.capabilities & KRWCapabilityArbitraryMappedRead) == 0 ||
            info.primitiveReadSize != sizeof(uint64_t) ||
            info.sourceGuardSize != expectedSourceGuard)
            return Failure(EagleTerminusSelfIdentityMissingCapability,
                           expectedSourceGuard == 0
                               ? "socket-read-carrier"
                               : "mapped-read-carrier",
                           0);
        uint64_t expectedBase = 0;
        if (__builtin_add_overflow(profile->staticKernelBase,
                                   info.kernelSlide, &expectedBase) ||
            info.kernelBase != expectedBase)
            return Failure(EagleTerminusSelfIdentityProfileMismatch,
                           "kernel-base-slide", 0);
        uint32_t magic = 0;
        int status = krw_kreadbuf(info.kernelBase, &magic, sizeof(magic));
        if (status != KRWStatusOK)
            return Failure(EagleTerminusSelfIdentityReadFailed,
                           "kernel-mach-o", status);
        if (magic != MH_MAGIC_64)
            return Failure(EagleTerminusSelfIdentityProfileMismatch,
                           "kernel-mach-o", 0);
        return EagleTerminusResolveSelfIdentity24B156(
            route, info.kernelSlide, getpid(), ReadLive64, NULL);
    } @finally {
        eagle_rc_lease_end_operation();
    }
}
