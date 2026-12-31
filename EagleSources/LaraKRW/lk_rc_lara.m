// ==============================================================
// lk_rc_lara.m  —  GENERADO por scratchpad/gen_lara_renderer.sh
// Copia sellada del renderer de Eagle (EagleSources/kexploit/pe/rc.m)
// compilada contra el transporte de lara. NO editar a mano:
// regenerar con el script. El original en kexploit/ no se modifica.
// ==============================================================
#include "LaraKRW_prefix.h"   // ds_*/remote_*/RemoteCall -> lk_* (backend lara)
#include "lk_rc_externs.h"    // eagle_*/etc -> lk_* (no chocar con DarkSword)

//
//  rc.m
//  Eagle
//
//  Created by ruter on 21.04.26.
//

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <pthread.h>
#import <stdint.h>
#include <errno.h>
#include <math.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/utsname.h>
#import <sys/mman.h>
#import <objc/runtime.h>

#import "pac.h"
#import "rc.h"
#import "EagleIslandFrameReader.h"
#import "EagleAuraSignatureFrames.h"
#import "EagleAdapters/Appearance/EagleIconOutlineGeometry.h"
#import "RemoteCall.h"
#import "PrivateAPI.h"
#import "darksword.h"

extern id objc_retain(id value);

// Aura Studio captures this visual setting on the worker which owns its
// exclusive operation. Keep it scoped to that thread, separate from Gallery.
static __thread int gEagleAuraShadowIntensity[4] = {100, 100, 100, 100};

void eagle_configure_aura_shadow_intensity(int surface, int percent) {
    if (surface < 0 || surface >= 4) return;
    gEagleAuraShadowIntensity[surface] = MAX(0, MIN(100, percent));
}

static CGFloat eagle_aura_shadow_opacity(int surface, CGFloat baseOpacity) {
    if (surface < 0 || surface >= 4) return baseOpacity;
    return baseOpacity * (CGFloat)gEagleAuraShadowIntensity[surface] / 100.0;
}

int ptrace(int _request, pid_t _pid, caddr_t _addr, int _data);
#define PT_DETACH       11
#define PT_ATTACHEXC    14

static bool rc_runtime_is_ios16(void) {
    NSString *version = [[UIDevice currentDevice] systemVersion];
    return [version compare:@"16.0" options:NSNumericSearch] != NSOrderedAscending &&
           [version compare:@"17.0" options:NSNumericSearch] == NSOrderedAscending;
}

static NSInteger rc_runtime_ios_major_version(void) {
    NSString *major = [[[UIDevice currentDevice] systemVersion]
        componentsSeparatedByString:@"."]
        .firstObject;
    return MAX(major.integerValue, 0);
}

// DarkSword's iOS 26 window ends at 26.0.1. Keep the renderer's native
// admission as narrow as the engine even when a caller has an older gate.
static bool rc_runtime_is_ios26_effect_candidate(void) {
    NSOperatingSystemVersion version =
        [[NSProcessInfo processInfo] operatingSystemVersion];
    return (version.majorVersion == 26 && version.minorVersion == 0 && version.patchVersion >= 0 && version.patchVersion <= 1) || version.majorVersion == 27;
}

static void eagle_island_trace(const char *stage, const char *format, ...) {
    struct timespec now = {0};
    struct tm localTime = {0};
    char timestamp[32] = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    localtime_r(&now.tv_sec, &localTime);
    strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &localTime);

    fprintf(stdout,
            "[%s.%03ld] (eagle.island.native) stage=%s",
            timestamp,
            now.tv_nsec / 1000000L,
            stage ? stage : "unknown");
    if (format && format[0]) {
        fputc(' ', stdout);
        va_list args;
        va_start(args, format);
        vfprintf(stdout, format, args);
        va_end(args);
    }
    fputc('\n', stdout);
    fflush(stdout);
}

static bool rc_ios16_require(const char *context, const char *name, uint64_t value) {
    if (value) {
        return true;
    }
    printf("(rc) iOS16: %s missing %s\n", context, name);
    fflush(stdout);
    return false;
}

void status_bar_time_format(RemoteCall *proc, const char *dateFormat) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return;
    }

    uint64_t fmtNSStr = remote_NSString(proc, dateFormat);

    uint64_t selSharedApp   = remote_sel(proc, "sharedApplication");
    uint64_t selAggregator  = remote_sel(proc, "statusBarStateAggregator");
    uint64_t selValueForKey = remote_sel(proc, "valueForKey:");
    uint64_t selSetDateFmt  = remote_sel(proc, "setDateFormat:");
    uint64_t selUpdateTime  = remote_sel(proc, "_updateTimeItems");

    uint64_t uiAppCls = remote_getClass(proc, "UIApplication");
    uint64_t app = remote_msg(proc, uiAppCls, selSharedApp, 0, 0, 0, 0);
    printf("(rc) app = 0x%llx\n", app);

    uint64_t agg = remote_msg(proc, app, selAggregator, 0, 0, 0, 0);
    printf("(rc) aggregator = 0x%llx\n", agg);

    if (agg) {
        uint64_t keyStr = remote_NSString(proc, "_timeItemDateFormatter");
        uint64_t fmtr = remote_msg(proc, agg, selValueForKey, keyStr, 0, 0, 0);
        RemoteArbCall(proc, CFRelease, keyStr);
        printf("(rc) _timeItemDateFormatter = 0x%llx\n", fmtr);

        if (fmtr) {
            remote_msg(proc, fmtr, selSetDateFmt, fmtNSStr, 0, 0, 0);
            printf("(rc) Set format: HH:mm\n");
        }

        uint64_t key2Str = remote_NSString(proc, "_shortTimeItemDateFormatter");
        uint64_t fmtr2 = remote_msg(proc, agg, selValueForKey, key2Str, 0, 0, 0);
        RemoteArbCall(proc, CFRelease, key2Str);
        if (fmtr2) {
            remote_msg(proc, fmtr2, selSetDateFmt, fmtNSStr, 0, 0, 0);
            printf("(rc) Also patched _shortTimeItemDateFormatter\n");
        }

        uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
        remote_msg(proc, agg, selPerform, selUpdateTime, 0 /*nil*/, 0 /*NO*/, 0);
    }

    printf("(rc) done\n");
}

// only works on processes with get_task_allow
int enable_jit(RemoteCall *proc, const char *bid) {
    if (!bid || bid[0] == '\0') {
        return EINVAL;
    }

    uint64_t predcls = remote_getClass(proc, "RBSProcessPredicate");
    uint64_t handlecls = remote_getClass(proc, "RBSProcessHandle");
    if (!predcls || !handlecls) {
        printf("(rc) RunningBoardServices classes not found\n");
        return ENOENT;
    }

    uint64_t bundlestr = remote_NSString(proc, bid);
    if (!bundlestr) {
        return ENOMEM;
    }

    uint64_t selpredmatch = remote_sel(proc, "predicateMatchingBundleIdentifier:");
    uint64_t selhandlefor = remote_sel(proc, "handleForPredicate:error:");
    uint64_t selpid = remote_sel(proc, "rbs_pid");

    uint64_t predicate = remote_msg(proc, predcls, selpredmatch, bundlestr, 0, 0, 0);
    uint64_t process = remote_msg(proc, handlecls, selhandlefor, predicate, 0 /*NSError ** == nil*/, 0, 0);
    uint64_t pid = remote_msg(proc, process, selpid, 0, 0, 0, 0) & 0xffffffffULL;

    RemoteArbCall(proc, CFRelease, bundlestr);

    if (!pid) {
        return ESRCH;
    }

    uint64_t ret = RemoteArbCall(proc, ptrace, PT_ATTACHEXC, pid, 0, 0, 0);
    if (ret == (uint64_t)-1) {
        int err = remote_errno(proc);
        return err > 0 ? err : EPERM;
    }

    usleep(100000);

    ret = RemoteArbCall(proc, ptrace, PT_DETACH, pid, 0, 0, 0);
    if (ret == (uint64_t)-1) {
        int err = remote_errno(proc);
        return err > 0 ? err : EPERM;
    }

    return 0;
}

static int hide_labels_in_view(RemoteCall *proc, uint64_t parentView) {
    if (!parentView) return 0;

    uint64_t selSubviews   = remote_sel(proc, "subviews");
    uint64_t selCount      = remote_sel(proc, "count");
    uint64_t selObjAtIdx   = remote_sel(proc, "objectAtIndex:");
    uint64_t selSetAllows  = remote_sel(proc, "setAllowsLabelArea:");
    uint64_t selResponds   = remote_sel(proc, "respondsToSelector:");

    uint64_t subviews = remote_msg(proc, parentView, selSubviews, 0,0,0,0);
    if (!subviews) return 0;
    uint64_t count = remote_msg(proc, subviews, selCount, 0,0,0,0);
    int hidden = 0;

    for (uint64_t i = 0; i < count && i < 200; i++) {
        uint64_t view = remote_msg(proc, subviews, selObjAtIdx, i, 0,0,0);
        if (!view) continue;
        uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
        if (remote_msg(proc, view, selResponds, selSetAllows, 0,0,0)) {
            remote_msg(proc, view, selPerform, selSetAllows, 0 /*nil=NO*/, 1 /*YES wait*/, 0);
            hidden++;
        }
        uint64_t inner = remote_msg(proc, view, selSubviews, 0,0,0,0);
        uint64_t innerCount = remote_msg(proc, inner, selCount, 0,0,0,0);
        for (uint64_t j = 0; j < innerCount && j < 50; j++) {
            uint64_t v2 = remote_msg(proc, inner, selObjAtIdx, j, 0,0,0);
            if (v2 && remote_msg(proc, v2, selResponds, selSetAllows, 0,0,0)) {
                remote_msg(proc, v2, selPerform, selSetAllows, 0, 1, 0);
                hidden++;
            }
        }
    }
    return hidden;
}

static int hide_icon_labels_swizzle(RemoteCall *proc, bool swizzleSetter) {
    uint64_t clsNSObject = remote_getClass(proc, "NSObject");
    uint64_t clsSBIconView = remote_getClass(proc, "SBIconView");
    int swizzled = 0;

    if (clsNSObject && clsSBIconView) {
        uint64_t selIsProxy = remote_sel(proc, "isProxy");
        uint64_t methodReturn0 = RemoteArbCall(proc, class_getInstanceMethod, clsNSObject, selIsProxy);
        uint64_t impReturn0 = RemoteArbCall(proc, method_getImplementation, methodReturn0);

        uint64_t selAllowsGet = remote_sel(proc, "allowsLabelArea");
        uint64_t methodAllowsGet = RemoteArbCall(proc, class_getInstanceMethod, clsSBIconView, selAllowsGet);
        if (methodAllowsGet && impReturn0) {
            RemoteArbCall(proc, method_setImplementation, methodAllowsGet, impReturn0);
            swizzled++;
            printf("(rc) Swizzled allowsLabelArea to return NO\n");
        }

        if (swizzleSetter) {
            uint64_t selSelf = remote_sel(proc, "self");
            uint64_t methodNoOp = RemoteArbCall(proc, class_getInstanceMethod, clsNSObject, selSelf);
            uint64_t impNoOp = RemoteArbCall(proc, method_getImplementation, methodNoOp);

            uint64_t selSetAllows = remote_sel(proc, "setAllowsLabelArea:");
            uint64_t methodSetAllows = RemoteArbCall(proc, class_getInstanceMethod, clsSBIconView, selSetAllows);
            if (methodSetAllows && impNoOp) {
                RemoteArbCall(proc, method_setImplementation, methodSetAllows, impNoOp);
                swizzled++;
                printf("(rc) Swizzled setAllowsLabelArea: to no-op\n");
            }
        } else {
            printf("(rc) Skipped setAllowsLabelArea: swizzle\n");
        }
    } else {
        printf("(rc) Failed to find SBIconView or NSObject for swizzling\n");
    }

    return swizzled;
}

int hide_icon_labels(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    printf("(rc) Hiding icon labels natively...\n");

    if (rc_runtime_is_ios16()) {
        printf("(rc) iOS16: skip icon view walk; using SBIconView getter swizzle only\n");
        int swizzled = hide_icon_labels_swizzle(proc, false);
        return swizzled ? swizzled : -1;
    }

    uint64_t selShared   = remote_sel(proc, "sharedInstance");
    uint64_t selIconMgr  = remote_sel(proc, "iconManager");
    uint64_t selCount    = remote_sel(proc, "count");
    uint64_t selObjAtIdx = remote_sel(proc, "objectAtIndex:");

    uint64_t ctrlCls = remote_getClass(proc, "SBIconController");
    uint64_t ctrl = remote_msg(proc, ctrlCls, selShared, 0,0,0,0);
    if (!ctrl) { printf("(rc) SBIconController not found\n"); return -1; }
    
    uint64_t mgr = remote_msg(proc, ctrl, selIconMgr, 0,0,0,0);
    int totalHidden = 0;

    uint64_t selRootFC    = remote_sel(proc, "rootFolderController");
    uint64_t selListViews = remote_sel(proc, "iconListViews");
    uint64_t rootFC = 0;
    if (mgr) rootFC = remote_msg(proc, mgr, selRootFC, 0,0,0,0);

    if (rootFC) {
        uint64_t listViews = remote_msg(proc, rootFC, selListViews, 0,0,0,0);
        uint64_t listCount = remote_msg(proc, listViews, selCount, 0,0,0,0);
        for (uint64_t i = 0; i < listCount && i < 20; i++) {
            uint64_t listView = remote_msg(proc, listViews, selObjAtIdx, i, 0,0,0);
            totalHidden += hide_labels_in_view(proc, listView);
        }
    }
    
    printf("(rc) Initial hidden labels: %d\n", totalHidden);

    int swizzled = hide_icon_labels_swizzle(proc, true);

    return totalHidden ? totalHidden : swizzled;
}

// MARK: - Eagle live icon studio
// Uses the same AGPL DarkSword RemoteCall/SBIconView strategy documented by
// Cyanide's live themer, reduced here to Eagle's reversible import + mask flow.

static bool eagle_remote_responds(RemoteCall *proc, uint64_t object, const char *selectorName) {
    if (!proc || !object || !selectorName) return false;
    uint64_t selector = remote_sel(proc, selectorName);
    uint64_t responds = remote_sel(proc, "respondsToSelector:");
    return selector && responds && remote_msg(proc, object, responds, selector, 0, 0, 0) != 0;
}

static uint64_t eagle_safe_remote_msg(RemoteCall *proc,
                                      uint64_t object,
                                      const char *selectorName,
                                      uint64_t a0,
                                      uint64_t a1,
                                      uint64_t a2,
                                      uint64_t a3) {
    if (!eagle_remote_responds(proc, object, selectorName)) return 0;
    return remote_msg(proc, object, remote_sel(proc, selectorName), a0, a1, a2, a3);
}

static int eagle_collect_remote_views(RemoteCall *proc,
                                      uint64_t root,
                                      uint64_t targetClass,
                                      uint64_t *output,
                                      int capacity) {
    if (!proc || !root || !targetClass || !output || capacity <= 0) return 0;

    enum { queueCapacity = 4096 };
    uint64_t queue[queueCapacity];
    int head = 0;
    int tail = 0;
    int found = 0;
    queue[tail++] = root;

    uint64_t subviewsSelector = remote_sel(proc, "subviews");
    uint64_t countSelector = remote_sel(proc, "count");
    uint64_t objectSelector = remote_sel(proc, "objectAtIndex:");
    uint64_t kindSelector = remote_sel(proc, "isKindOfClass:");

    while (head < tail && tail < queueCapacity) {
        uint64_t view = queue[head++];
        if (!view) continue;

        if (remote_msg(proc, view, kindSelector, targetClass, 0, 0, 0)) {
            if (found < capacity) output[found++] = view;
            continue;
        }

        uint64_t subviews = remote_msg(proc, view, subviewsSelector, 0, 0, 0, 0);
        if (!subviews) continue;
        uint64_t count = remote_msg(proc, subviews, countSelector, 0, 0, 0, 0);
        if (count > 256) count = 256;

        for (uint64_t index = 0; index < count && tail < queueCapacity; index++) {
            uint64_t child = remote_msg(proc, subviews, objectSelector, index, 0, 0, 0);
            if (child) queue[tail++] = child;
        }
    }

    return found;
}

static void eagle_append_unique_icon_views(uint64_t *output,
                                           int *count,
                                           int capacity,
                                           const uint64_t *candidates,
                                           int candidateCount) {
    if (!output || !count || !candidates || capacity <= 0) return;
    for (int candidateIndex = 0;
         candidateIndex < candidateCount && *count < capacity;
         candidateIndex++) {
        uint64_t candidate = candidates[candidateIndex];
        if (!candidate) continue;

        bool duplicate = false;
        for (int existingIndex = 0; existingIndex < *count; existingIndex++) {
            if (output[existingIndex] == candidate) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) output[(*count)++] = candidate;
    }
}

static void eagle_collect_icon_views_from_root(RemoteCall *proc,
                                               uint64_t root,
                                               uint64_t iconViewClass,
                                               uint64_t *output,
                                               int *count,
                                               int capacity) {
    if (!root || !output || !count || *count >= capacity) return;
    enum { temporaryCapacity = 512 };
    uint64_t temporary[temporaryCapacity];
    int found = eagle_collect_remote_views(
        proc,
        root,
        iconViewClass,
        temporary,
        MIN(temporaryCapacity, capacity - *count)
    );
    eagle_append_unique_icon_views(output, count, capacity, temporary, found);
}

static void eagle_collect_icon_views_from_collection(RemoteCall *proc,
                                                     uint64_t collection,
                                                     uint64_t iconViewClass,
                                                     uint64_t *output,
                                                     int *count,
                                                     int capacity) {
    if (!collection || !output || !count || *count >= capacity) return;

    uint64_t indexedCollection = collection;
    if (!eagle_remote_responds(proc, indexedCollection, "objectAtIndex:") &&
        eagle_remote_responds(proc, indexedCollection, "allObjects")) {
        indexedCollection = eagle_safe_remote_msg(
            proc,
            indexedCollection,
            "allObjects",
            0,
            0,
            0,
            0
        );
    }
    if (!indexedCollection ||
        !eagle_remote_responds(proc, indexedCollection, "count") ||
        !eagle_remote_responds(proc, indexedCollection, "objectAtIndex:")) {
        return;
    }

    uint64_t itemCount = remote_msg(
        proc,
        indexedCollection,
        remote_sel(proc, "count"),
        0,
        0,
        0,
        0
    );
    if (itemCount > 128) itemCount = 128;
    for (uint64_t index = 0; index < itemCount && *count < capacity; index++) {
        uint64_t root = remote_msg(
            proc,
            indexedCollection,
            remote_sel(proc, "objectAtIndex:"),
            index,
            0,
            0,
            0
        );
        eagle_collect_icon_views_from_root(
            proc,
            root,
            iconViewClass,
            output,
            count,
            capacity
        );
    }
}

static int eagle_collect_controller_icon_views(RemoteCall *proc,
                                               uint64_t iconViewClass,
                                               uint64_t *output,
                                               int capacity) {
    if (!proc || !iconViewClass || !output || capacity <= 0) return 0;

    int found = 0;
    uint64_t controllerClass = remote_getClass(proc, "SBIconController");
    uint64_t controller = eagle_safe_remote_msg(
        proc,
        controllerClass,
        "sharedInstance",
        0,
        0,
        0,
        0
    );
    uint64_t manager = eagle_safe_remote_msg(proc, controller, "iconManager", 0, 0, 0, 0);
    if (!manager) {
        uint64_t managerClass = remote_getClass(proc, "SBHIconManager");
        manager = eagle_safe_remote_msg(proc, managerClass, "sharedInstance", 0, 0, 0, 0);
    }

    uint64_t rootController = eagle_safe_remote_msg(
        proc,
        manager ?: controller,
        "rootFolderController",
        0,
        0,
        0,
        0
    );
    if (!rootController) {
        rootController = eagle_safe_remote_msg(
            proc,
            controller,
            "rootFolderController",
            0,
            0,
            0,
            0
        );
    }

    static const char *collectionSelectors[] = {
        "iconListViews",
        "allIconListViews",
        "visibleIconListViews",
    };
    uint64_t collectionOwners[] = { rootController, manager, controller };
    for (size_t ownerIndex = 0;
         ownerIndex < sizeof(collectionOwners) / sizeof(collectionOwners[0]);
         ownerIndex++) {
        uint64_t owner = collectionOwners[ownerIndex];
        if (!owner) continue;
        for (size_t selectorIndex = 0;
             selectorIndex < sizeof(collectionSelectors) / sizeof(collectionSelectors[0]);
             selectorIndex++) {
            uint64_t collection = eagle_safe_remote_msg(
                proc,
                owner,
                collectionSelectors[selectorIndex],
                0,
                0,
                0,
                0
            );
            eagle_collect_icon_views_from_collection(
                proc,
                collection,
                iconViewClass,
                output,
                &found,
                capacity
            );
        }
    }

    static const char *rootSelectors[] = {
        "currentIconListView",
        "dockListView",
        "floatingDockListView",
        "view",
    };
    for (size_t ownerIndex = 0;
         ownerIndex < sizeof(collectionOwners) / sizeof(collectionOwners[0]);
         ownerIndex++) {
        uint64_t owner = collectionOwners[ownerIndex];
        if (!owner) continue;
        for (size_t selectorIndex = 0;
             selectorIndex < sizeof(rootSelectors) / sizeof(rootSelectors[0]);
             selectorIndex++) {
            uint64_t root = eagle_safe_remote_msg(
                proc,
                owner,
                rootSelectors[selectorIndex],
                0,
                0,
                0,
                0
            );
            eagle_collect_icon_views_from_root(
                proc,
                root,
                iconViewClass,
                output,
                &found,
                capacity
            );
        }
    }

    return found;
}

static int eagle_collect_icon_views(RemoteCall *proc, uint64_t *output, int capacity) {
    if (!proc || !output || capacity <= 0) return 0;

    uint64_t iconViewClass = remote_getClass(proc, "SBIconView");
    if (!iconViewClass) return 0;

    int found = eagle_collect_controller_icon_views(
        proc,
        iconViewClass,
        output,
        capacity
    );
    int controllerFound = found;
    uint64_t appClass = remote_getClass(proc, "UIApplication");
    uint64_t app = eagle_safe_remote_msg(proc, appClass, "sharedApplication", 0, 0, 0, 0);
    uint64_t windows = eagle_safe_remote_msg(proc, app, "windows", 0, 0, 0, 0);
    if (windows) {
        uint64_t count = remote_msg(proc, windows, remote_sel(proc, "count"), 0, 0, 0, 0);
        if (count > 32) count = 32;
        for (uint64_t index = 0; index < count && found < capacity; index++) {
            uint64_t window = remote_msg(proc, windows, remote_sel(proc, "objectAtIndex:"), index, 0, 0, 0);
            if (!window) continue;
            enum { temporaryCapacity = 512 };
            uint64_t temporary[temporaryCapacity];
            int windowFound = eagle_collect_remote_views(
                proc,
                window,
                iconViewClass,
                temporary,
                MIN(temporaryCapacity, capacity - found)
            );
            eagle_append_unique_icon_views(output, &found, capacity, temporary, windowFound);
        }
    }

    if (found == 0) {
        uint64_t keyWindow = eagle_safe_remote_msg(proc, app, "keyWindow", 0, 0, 0, 0);
        if (keyWindow) {
            eagle_collect_icon_views_from_root(
                proc,
                keyWindow,
                iconViewClass,
                output,
                &found,
                capacity
            );
        }
    }

    printf("(eagle.icons) collected controller=%d total=%d\n", controllerFound, found);
    return found;
}

static bool eagle_read_remote_string(RemoteCall *proc,
                                     uint64_t stringObject,
                                     char *output,
                                     size_t capacity) {
    if (!proc || !stringObject || !output || capacity < 2) return false;
    output[0] = '\0';

    if (!eagle_remote_responds(proc, stringObject, "UTF8String") ||
        !eagle_remote_responds(proc, stringObject, "lengthOfBytesUsingEncoding:")) {
        return false;
    }

    uint64_t length = remote_msg(
        proc,
        stringObject,
        remote_sel(proc, "lengthOfBytesUsingEncoding:"),
        NSUTF8StringEncoding,
        0,
        0,
        0
    );
    uint64_t utf8 = remote_msg(proc, stringObject, remote_sel(proc, "UTF8String"), 0, 0, 0, 0);
    if (!utf8 || length == 0) return false;

    size_t readLength = MIN((size_t)length, capacity - 1);
    if (![proc remoteRead:utf8 to:output size:readLength]) return false;
    output[readLength] = '\0';
    return output[0] != '\0';
}

static bool eagle_bundle_identifier_for_icon_view(RemoteCall *proc,
                                                  uint64_t iconView,
                                                  char *output,
                                                  size_t capacity) {
    uint64_t icon = eagle_safe_remote_msg(proc, iconView, "icon", 0, 0, 0, 0);
    if (!icon) return false;

    uint64_t application = eagle_safe_remote_msg(proc, icon, "application", 0, 0, 0, 0);
    uint64_t bundleIdentifier = eagle_safe_remote_msg(
        proc,
        application,
        "bundleIdentifier",
        0,
        0,
        0,
        0
    );

    if (!bundleIdentifier) {
        bundleIdentifier = eagle_safe_remote_msg(proc, icon, "applicationBundleID", 0, 0, 0, 0);
    }
    if (!bundleIdentifier) {
        bundleIdentifier = eagle_safe_remote_msg(proc, icon, "bundleIdentifier", 0, 0, 0, 0);
    }

    return eagle_read_remote_string(proc, bundleIdentifier, output, capacity);
}

static uint64_t eagle_icon_image_view(RemoteCall *proc, uint64_t iconView) {
    uint64_t imageView = eagle_safe_remote_msg(proc, iconView, "_iconImageView", 0, 0, 0, 0);
    if (imageView) return imageView;

    uint64_t objectClass = RemoteArbCall(proc, object_getClass, iconView);
    uint64_t ivarName = remote_alloc_str(proc, "_iconImageView");
    if (!objectClass || !ivarName) return 0;

    uint64_t ivar = RemoteArbCall(proc, class_getInstanceVariable, objectClass, ivarName);
    if (!proc.trojanMemIsStackFallback) {
        RemoteArbCall(proc, free, ivarName);
    }
    if (!ivar) return 0;
    return RemoteArbCall(proc, object_getIvar, iconView, ivar);
}

static bool eagle_set_remote_layer_value(RemoteCall *proc,
                                         uint64_t layer,
                                         NSInteger value,
                                         const char *keyName) {
    if (!proc || !layer || !keyName ||
        !eagle_remote_responds(proc, layer, "setValue:forKey:") ||
        !eagle_remote_responds(proc, layer, "valueForKey:")) {
        return false;
    }

    uint64_t numberClass = remote_getClass(proc, "NSNumber");
    uint64_t number = remote_msg(
        proc,
        numberClass,
        remote_sel(proc, "numberWithInteger:"),
        (uint64_t)value,
        0,
        0,
        0
    );
    uint64_t key = remote_NSString(proc, keyName);
    bool verified = false;
    if (number && key) {
        remote_msg(proc, layer, remote_sel(proc, "setValue:forKey:"), number, key, 0, 0);
        uint64_t valueObject = remote_msg(proc, layer, remote_sel(proc, "valueForKey:"), key, 0, 0, 0);
        if (valueObject && eagle_remote_responds(proc, valueObject, "integerValue")) {
            NSInteger readback = (NSInteger)remote_msg(
                proc,
                valueObject,
                remote_sel(proc, "integerValue"),
                0,
                0,
                0,
                0
            );
            verified = readback == value;
        }
    }
    if (key) RemoteArbCall(proc, CFRelease, key);
    return verified;
}

static bool eagle_apply_shape_to_icon_view(RemoteCall *proc,
                                           uint64_t iconView,
                                           int shape,
                                           bool forceFlatImagePath) {
    uint64_t imageView = eagle_icon_image_view(proc, iconView);
    if (!imageView) return false;

    __block bool applied = false;
    [proc doRemoteCallSyncOnMainThread:^BOOL{
        bool wantsSquareSource = forceFlatImagePath || shape != 0;
        if (eagle_remote_responds(proc, imageView, "setShowsSquareCorners:")) {
            remote_msg(
                proc,
                imageView,
                remote_sel(proc, "setShowsSquareCorners:"),
                wantsSquareSource ? 1 : 0,
                0,
                0,
                0
            );
        }

        eagle_safe_remote_msg(proc, iconView, "setNeedsLayout", 0, 0, 0, 0);
        eagle_safe_remote_msg(proc, iconView, "layoutIfNeeded", 0, 0, 0, 0);

        uint64_t layer = eagle_safe_remote_msg(proc, imageView, "layer", 0, 0, 0, 0);
        if (!layer) return YES;

        NSInteger radius = 0;
        bool masksToBounds = false;
        if (shape == 1) {
            radius = 999;
            masksToBounds = true;
        } else if (shape == 2) {
            radius = 11;
            masksToBounds = true;
        } else if (forceFlatImagePath) {
            radius = 14;
            masksToBounds = true;
        }

        bool radiusApplied = eagle_set_remote_layer_value(proc, layer, radius, "cornerRadius");
        bool maskApplied = false;
        if (eagle_remote_responds(proc, layer, "setMasksToBounds:")) {
            remote_msg(
                proc,
                layer,
                remote_sel(proc, "setMasksToBounds:"),
                masksToBounds ? 1 : 0,
                0,
                0,
                0
            );
            if (eagle_remote_responds(proc, layer, "masksToBounds")) {
                bool readback = remote_msg(
                    proc,
                    layer,
                    remote_sel(proc, "masksToBounds"),
                    0,
                    0,
                    0,
                    0
                ) != 0;
                maskApplied = readback == masksToBounds;
            }
        }
        applied = radiusApplied && maskApplied;
        return YES;
    }];
    return applied;
}

static void eagle_clear_live_icon_override(RemoteCall *proc, uint64_t iconView) {
    [proc doRemoteCallSyncOnMainThread:^BOOL{
        if (eagle_remote_responds(proc, iconView, "setOverrideImage:")) {
            remote_msg(proc, iconView, remote_sel(proc, "setOverrideImage:"), 0, 0, 0, 0);
        }
        if (eagle_remote_responds(proc, iconView, "setOverrideIconImageAppearance:")) {
            remote_msg(proc, iconView, remote_sel(proc, "setOverrideIconImageAppearance:"), 0, 0, 0, 0);
        }
        if (eagle_remote_responds(proc, iconView, "_updateIconImageViewAnimated:")) {
            remote_msg(proc, iconView, remote_sel(proc, "_updateIconImageViewAnimated:"), 0, 0, 0, 0);
        }
        return YES;
    }];
}

static uint64_t eagle_build_remote_image_data(RemoteCall *proc, NSData *bytes, const char *label);

static uint64_t eagle_build_remote_image(RemoteCall *proc, NSData *bytes, const char *label) {
    static const NSUInteger maximumIconBytes = 16 * 1024 * 1024;
    if (!proc || bytes.length == 0 || bytes.length > maximumIconBytes) {
        printf("(eagle.icons) invalid image size for %s: %lu\n", label ?: "?", (unsigned long)bytes.length);
        return 0;
    }

    uint64_t data = 0;
    if (rc_runtime_ios_major_version() == 27) {
        data = eagle_build_remote_image_data(proc, bytes, label);
    } else {
        uint64_t remoteBuffer = RemoteArbCall(proc, malloc, (uint64_t)bytes.length);
        if (!remoteBuffer || ![proc remote_write:remoteBuffer from:bytes.bytes size:bytes.length]) {
            if (remoteBuffer) RemoteArbCall(proc, free, remoteBuffer);
            return 0;
        }
        uint64_t dataClass = remote_getClass(proc, "NSData");
        uint64_t dataAlloc = remote_msg(proc, dataClass, remote_sel(proc, "alloc"), 0, 0, 0, 0);
        data = remote_msg(
            proc, dataAlloc, remote_sel(proc, "initWithBytes:length:"),
            remoteBuffer, (uint64_t)bytes.length, 0, 0);
        RemoteArbCall(proc, free, remoteBuffer);
    }
    if (!data) return 0;
    uint64_t imageClass = remote_getClass(proc, "UIImage");

    uint64_t image = 0;
    if (rc_runtime_ios_major_version() == 27) {
        // Keep +1 ownership across calls. A factory result can leave its
        // autorelease pool before a separate retain reaches SpringBoard.
        uint64_t allocation = remote_msg(
            proc, imageClass, remote_sel(proc, "alloc"), 0, 0, 0, 0);
        image = allocation ? remote_msg(
            proc, allocation, remote_sel(proc, "initWithData:"), data, 0, 0, 0) : 0;
    } else {
        image = remote_msg(proc, imageClass, remote_sel(proc, "imageWithData:"), data, 0, 0, 0);
        if (image) remote_msg(proc, image, remote_sel(proc, "retain"), 0, 0, 0, 0);
    }
    remote_msg(proc, data, remote_sel(proc, "release"), 0, 0, 0, 0);
    return image;
}

static bool eagle_push_live_image(RemoteCall *proc,
                                  uint64_t iconView,
                                  uint64_t image,
                                  int shape) {
    if (!proc || !iconView || !image) return false;

    uint64_t imageView = eagle_icon_image_view(proc, iconView);
    __block bool applied = false;

    [proc doRemoteCallSyncOnMainThread:^BOOL{
    bool useLegacyImageSetter = rc_runtime_ios_major_version() < 26 &&
        eagle_remote_responds(proc, iconView, "setIconImage:");
    if (useLegacyImageSetter) {
        remote_msg(proc, iconView, remote_sel(proc, "setIconImage:"), image, 0, 0, 0);
        applied = true;
    } else if (eagle_remote_responds(proc, iconView, "setOverrideImage:")) {
        uint64_t appearanceClass = remote_getClass(proc, "SBHIconImageAppearance");
        uint64_t lightAppearance = eagle_safe_remote_msg(
            proc,
            appearanceClass,
            "lightAppearance",
            0,
            0,
            0,
            0
        );
        if (lightAppearance && eagle_remote_responds(proc, iconView, "setOverrideIconImageAppearance:")) {
            remote_msg(
                proc,
                iconView,
                remote_sel(proc, "setOverrideIconImageAppearance:"),
                lightAppearance,
                0,
                0,
                0
            );
        }
        if (imageView && eagle_remote_responds(proc, imageView, "setShowsSquareCorners:")) {
            remote_msg(proc, imageView, remote_sel(proc, "setShowsSquareCorners:"), 1, 0, 0, 0);
        }
        remote_msg(proc, iconView, remote_sel(proc, "setOverrideImage:"), image, 0, 0, 0);

        if (imageView && lightAppearance &&
            eagle_remote_responds(proc, imageView, "updateImageContentsWithImage:imageAppearance:animated:")) {
            remote_msg(
                proc,
                imageView,
                remote_sel(proc, "updateImageContentsWithImage:imageAppearance:animated:"),
                image,
                lightAppearance,
                0,
                0
            );
        } else if (imageView && eagle_remote_responds(proc, imageView, "setDisplayedImage:")) {
            remote_msg(proc, imageView, remote_sel(proc, "setDisplayedImage:"), image, 0, 0, 0);
        }
        applied = true;
    } else if (eagle_remote_responds(proc, iconView, "setIconImage:")) {
        remote_msg(proc, iconView, remote_sel(proc, "setIconImage:"), image, 0, 0, 0);
        applied = true;
    } else if (eagle_remote_responds(proc, iconView, "_setIconImage:")) {
        remote_msg(proc, iconView, remote_sel(proc, "_setIconImage:"), image, 0, 0, 0);
        applied = true;
    } else if (imageView && eagle_remote_responds(proc, imageView, "setImage:")) {
        remote_msg(proc, imageView, remote_sel(proc, "setImage:"), image, 0, 0, 0);
        applied = true;
    }
    return YES;
    }];

    if (applied) (void)eagle_apply_shape_to_icon_view(proc, iconView, shape, true);
    return applied;
}

int eagle_apply_live_icon_shape(RemoteCall *proc, int shape) {
    if (!proc || shape < 0 || shape > 2) return -1;

    enum { iconCapacity = 512 };
    uint64_t iconViews[iconCapacity];
    int count = eagle_collect_icon_views(proc, iconViews, iconCapacity);
    int changed = 0;

    for (int index = 0;
         index < count && proc.healthy && !proc.lastCallTimedOut;
         index++) {
        char bundleIdentifier[256] = {0};
        if (!eagle_bundle_identifier_for_icon_view(
                proc,
                iconViews[index],
                bundleIdentifier,
                sizeof(bundleIdentifier))) {
            continue;
        }
        if (eagle_apply_shape_to_icon_view(proc, iconViews[index], shape, false)) {
            changed++;
        }
    }

    printf("(eagle.icons) live shape=%d changed=%d views=%d\n", shape, changed, count);
    return changed;
}

int eagle_apply_live_icon_theme(RemoteCall *proc,
                                NSDictionary<NSString *, NSString *> *iconPathsByBundle,
                                int shape) {
    if (!proc || shape < 0 || shape > 2) return -1;
    if (!iconPathsByBundle) iconPathsByBundle = @{};

    enum { iconCapacity = 512 };
    uint64_t iconViews[iconCapacity];
    int count = eagle_collect_icon_views(proc, iconViews, iconCapacity);
    int changed = 0;
    NSMutableDictionary<NSString *, NSNumber *> *remoteImages = [NSMutableDictionary dictionary];

    for (int index = 0;
         index < count && proc.healthy && !proc.lastCallTimedOut;
         index++) {
        uint64_t iconView = iconViews[index];
        char bundleCString[256] = {0};
        if (!eagle_bundle_identifier_for_icon_view(
                proc,
                iconView,
                bundleCString,
                sizeof(bundleCString))) {
            continue;
        }

        NSString *bundleIdentifier = [NSString stringWithUTF8String:bundleCString];
        NSString *path = bundleIdentifier ? iconPathsByBundle[bundleIdentifier] : nil;
        if (!path.length) {
            // A missing theme entry intentionally restores this icon.
            eagle_clear_live_icon_override(proc, iconView);
            continue;
        }

        uint64_t remoteImage = remoteImages[bundleIdentifier].unsignedLongLongValue;
        if (!remoteImage) {
            NSData *bytes = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
            remoteImage = eagle_build_remote_image(proc, bytes, bundleCString);
            if (remoteImage) remoteImages[bundleIdentifier] = @(remoteImage);
        }
        if (!remoteImage || !proc.healthy || proc.lastCallTimedOut) {
            // Preserve the preceding live image if the replacement artwork
            // could not be decoded or transferred to SpringBoard.
            continue;
        }

        eagle_clear_live_icon_override(proc, iconView);
        if (eagle_push_live_image(proc, iconView, remoteImage, shape)) changed++;
    }

    // A timed-out bridge cannot safely issue cleanup calls into SpringBoard.
    // If that happens, the retained images remain until SpringBoard exits;
    // Swift quarantines the session instead of issuing more remote calls.
    if (proc.healthy && !proc.lastCallTimedOut) {
        for (NSNumber *imagePointer in remoteImages.allValues) {
            uint64_t image = imagePointer.unsignedLongLongValue;
            if (image) remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
        }
    }

    printf("(eagle.icons) live theme changed=%d requested=%lu views=%d\n",
           changed,
           (unsigned long)iconPathsByBundle.count,
           count);
    return changed;
}

static int eagle_set_dock_icon_count_ios27(RemoteCall *proc, int count);

int set_dock_icon_count(RemoteCall *proc, int count) {
    if (rc_runtime_ios_major_version() == 27)
        return eagle_set_dock_icon_count_ios27(proc, count);
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }

    if (count < 1) count = 1;
    if (count > 50) count = 50;

    printf("(eagle.dock) requested capacity=%d\n", count);

    __block int result = -4;
    BOOL mainThreadCall = [proc doRemoteCallSyncOnMainThread:^BOOL{
        uint64_t controllerClass = remote_getClass(proc, "SBIconController");
        uint64_t controller = eagle_safe_remote_msg(
            proc,
            controllerClass,
            "sharedInstance",
            0,
            0,
            0,
            0
        );
        if (!controller) {
            printf("(eagle.dock) SBIconController unavailable\n");
            result = -2;
            return YES;
        }

        uint64_t manager = eagle_safe_remote_msg(proc, controller, "iconManager", 0, 0, 0, 0);
        uint64_t rootController = eagle_safe_remote_msg(
            proc,
            manager ?: controller,
            "rootFolderController",
            0,
            0,
            0,
            0
        );
        if (!rootController) {
            rootController = eagle_safe_remote_msg(
                proc,
                controller,
                "rootFolderController",
                0,
                0,
                0,
                0
            );
        }

        uint64_t dock = eagle_safe_remote_msg(proc, manager, "dockListView", 0, 0, 0, 0);
        if (!dock) dock = eagle_safe_remote_msg(proc, controller, "dockListView", 0, 0, 0, 0);
        if (!dock) dock = eagle_safe_remote_msg(proc, rootController, "dockListView", 0, 0, 0, 0);
        if (!dock) {
            printf("(eagle.dock) dockListView unavailable\n");
            result = -3;
            return YES;
        }

        if (eagle_remote_responds(proc, dock, "setAutomaticallyAdjustsLayoutMetricsToFit:")) {
            remote_msg(
                proc,
                dock,
                remote_sel(proc, "setAutomaticallyAdjustsLayoutMetricsToFit:"),
                0,
                0,
                0,
                0
            );
        }

        bool modelChanged = false;
        uint64_t model = eagle_safe_remote_msg(proc, dock, "model", 0, 0, 0, 0);
        if (!model) model = eagle_safe_remote_msg(proc, dock, "iconListModel", 0, 0, 0, 0);
        if (!model) model = eagle_safe_remote_msg(proc, dock, "displayedModel", 0, 0, 0, 0);
        if (model && eagle_remote_responds(proc, model, "gridSize")) {
            uint64_t oldGrid = remote_msg(
                proc,
                model,
                remote_sel(proc, "gridSize"),
                0,
                0,
                0,
                0
            ) & 0xffffffffULL;
            uint64_t newGrid = (oldGrid & 0xffff0000ULL) | ((uint64_t)count & 0xffffULL);

            if (eagle_remote_responds(proc, model, "setGridSize:")) {
                remote_msg(proc, model, remote_sel(proc, "setGridSize:"), newGrid, 0, 0, 0);
            } else if (eagle_remote_responds(proc, model, "changeGridSize:options:")) {
                remote_msg(
                    proc,
                    model,
                    remote_sel(proc, "changeGridSize:options:"),
                    newGrid,
                    0,
                    0,
                    0
                );
            }

            uint64_t verifiedGrid = remote_msg(
                proc,
                model,
                remote_sel(proc, "gridSize"),
                0,
                0,
                0,
                0
            ) & 0xffffffffULL;
            modelChanged = verifiedGrid == newGrid;
            printf("(eagle.dock) grid 0x%llx -> 0x%llx verified=%d\n",
                   oldGrid,
                   verifiedGrid,
                   modelChanged);
        }

        uint64_t layout = eagle_safe_remote_msg(proc, dock, "layout", 0, 0, 0, 0);
        uint64_t configuration = eagle_safe_remote_msg(
            proc,
            layout,
            "layoutConfiguration",
            0,
            0,
            0,
            0
        );

        if (!configuration) {
            uint64_t provider = eagle_safe_remote_msg(
                proc,
                manager,
                "listLayoutProvider",
                0,
                0,
                0,
                0
            );
            uint64_t dockLocation = remote_NSString(proc, "SBIconLocationDock");
            uint64_t providerLayout = eagle_safe_remote_msg(
                proc,
                provider,
                "layoutForIconLocation:",
                dockLocation,
                0,
                0,
                0
            );
            configuration = eagle_safe_remote_msg(
                proc,
                providerLayout,
                "layoutConfiguration",
                0,
                0,
                0,
                0
            );
            if (dockLocation) RemoteArbCall(proc, CFRelease, dockLocation);
        }

        bool configurationChanged = false;
        if (configuration &&
            eagle_remote_responds(proc, configuration, "setNumberOfPortraitColumns:")) {
            remote_msg(
                proc,
                configuration,
                remote_sel(proc, "setNumberOfPortraitColumns:"),
                (uint64_t)count,
                0,
                0,
                0
            );
            if (eagle_remote_responds(proc, configuration, "setNumberOfLandscapeColumns:")) {
                remote_msg(
                    proc,
                    configuration,
                    remote_sel(proc, "setNumberOfLandscapeColumns:"),
                    (uint64_t)count,
                    0,
                    0,
                    0
                );
            }

            if (eagle_remote_responds(proc, configuration, "numberOfPortraitColumns")) {
                uint64_t verifiedColumns = remote_msg(
                    proc,
                    configuration,
                    remote_sel(proc, "numberOfPortraitColumns"),
                    0,
                    0,
                    0,
                    0
                );
                configurationChanged = verifiedColumns == (uint64_t)count;
            } else {
                configurationChanged = true;
            }
        }

        eagle_safe_remote_msg(proc, dock, "setNeedsLayout", 0, 0, 0, 0);
        eagle_safe_remote_msg(proc, dock, "layoutIfNeeded", 0, 0, 0, 0);
        eagle_safe_remote_msg(proc, rootController, "setNeedsLayout", 0, 0, 0, 0);

        result = (modelChanged || configurationChanged) ? 0 : -4;
        printf("(eagle.dock) capacity=%d model=%d config=%d result=%d\n",
               count,
               modelChanged,
               configurationChanged,
               result);
        return YES;
    }];

    if (!mainThreadCall) {
        printf("(eagle.dock) main-thread call failed\n");
        return -5;
    }
    return result;
}


int five_icon_dock(RemoteCall *proc) {
    return set_dock_icon_count(proc, 5);
}

int enable_upside_down(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    bool isIOS16 = rc_runtime_is_ios16();

    uint64_t clsSBAlertItemRootViewController = remote_getClass(proc, "SBAlertItemRootViewController");
    uint64_t clsSBHomeScreenViewController = remote_getClass(proc, "SBHomeScreenViewController");
    uint64_t clsSBCoverSheetPrimarySlidingViewController = remote_getClass(proc, "SBCoverSheetPrimarySlidingViewController");
    uint64_t clsSBShelfExpansionSwitcherModifier = remote_getClass(proc, "SBShelfExpansionSwitcherModifier");
    uint64_t clsSBTraitsSceneParticipantDelegate = remote_getClass(proc, "SBTraitsSceneParticipantDelegate");
    
    uint64_t selAllowed = remote_sel(proc, "_isAllowedToHavePortraitUpsideDown");
    uint64_t selOrientations = remote_sel(proc, "supportedInterfaceOrientations");
    uint64_t selOrientationMode = remote_sel(proc, "_orientationMode");
    uint64_t selSupportedOrientations = remote_sel(proc, "_supportedOrientations");
    uint64_t selReturn1 = remote_sel(proc, "_canShowWhileLocked");
    uint64_t selReturn6 = remote_sel(proc, "transactionCompletionOptions");
    
    uint64_t methodAllowed = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selAllowed);
    uint64_t methodHomeScreen = RemoteArbCall(proc, class_getInstanceMethod, clsSBHomeScreenViewController, selOrientations);
    uint64_t methodLockScreen = RemoteArbCall(proc, class_getInstanceMethod, clsSBCoverSheetPrimarySlidingViewController, selOrientations);
    uint64_t methodOrientationMode = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selOrientationMode);
    uint64_t methodSupportedOrientations = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selSupportedOrientations);
    uint64_t methodReturn1 = RemoteArbCall(proc, class_getInstanceMethod, clsSBCoverSheetPrimarySlidingViewController, selReturn1);
    uint64_t methodReturn6 = RemoteArbCall(proc, class_getInstanceMethod, clsSBShelfExpansionSwitcherModifier, selReturn6);
    uint64_t methodReturn0x1E = RemoteArbCall(proc, class_getInstanceMethod, clsSBAlertItemRootViewController, selOrientations);

    if (isIOS16) {
        if (!methodAllowed || !methodHomeScreen || !methodLockScreen ||
            !methodOrientationMode || !methodSupportedOrientations ||
            !methodReturn1 || !methodReturn6 || !methodReturn0x1E) {
            printf("(rc) iOS16: enable_upside_down missing method; aborting before method_setImplementation\n");
            fflush(stdout);
            return -1;
        }
    }
    
    // swizzle these to a return 6 gadget aka UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskPortraitUpsideDown
    // -[SBShelfExpansionSwitcherModifier transactionCompletionOptions]:
    //    mov    w0, #0x6
    //    ret
    uint64_t return6Imp = RemoteArbCall(proc, method_getImplementation, methodReturn6);
    if (isIOS16 && !return6Imp) {
        printf("(rc) iOS16: enable_upside_down missing return6 IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodHomeScreen, (uint64_t)return6Imp);
    RemoteArbCall(proc, method_setImplementation, methodLockScreen, (uint64_t)return6Imp);
    
    // swizzle these to a return 1 gadget
    uint64_t return1Imp = RemoteArbCall(proc, method_getImplementation, methodReturn1);
    if (isIOS16 && !return1Imp) {
        printf("(rc) iOS16: enable_upside_down missing return1 IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodAllowed, (uint64_t)return1Imp);
    
    // forward _orientationMode to 0x1e //_supportedOrientations
    //uint64_t supportedImp = RemoteArbCall(proc, method_getImplementation, methodSupportedOrientations);
    uint64_t return0x1EImp = RemoteArbCall(proc, method_getImplementation, methodReturn0x1E);
    if (isIOS16 && !return0x1EImp) {
        printf("(rc) iOS16: enable_upside_down missing return0x1E IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodOrientationMode, (uint64_t)return0x1EImp);
    RemoteArbCall(proc, method_setImplementation, methodSupportedOrientations, (uint64_t)return0x1EImp);
    
    
    /*
     UIInterfaceOrientationMaskPortraitUpsideDown =  1<<2
     find return 6 gadget
     
     SpringBoard`-[SBAlertItemRootViewController supportedInterfaceOrientations]:
         0x21f3392a8    mov    w0, #0x1e
         0x21f3392ac    ret

     
     SpringBoard`-[SBSystemApertureCurtainViewController supportedInterfaceOrientations]:
     ->  0x22e534d78 <+0>: mov    w0, #0x2 ; =2
         0x22e534d7c <+4>: ret
     
     SpringBoard`-[SBSystemApertureViewController supportedInterfaceOrientations]:
     ->  0x22e762134 <+0>: mov    w0, #0x2 ; =2
         0x22e762138 <+4>: ret
     */
    return 0;
}

// FIXME: floating dock does not hide at all
int enable_floating_dock(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    bool isIOS16 = rc_runtime_is_ios16();
    uint64_t clsReturn1 = remote_getClass(proc, "SBCoverSheetPrimarySlidingViewController");
    uint64_t clsSBFloatingDockController = remote_getClass(proc, "SBFloatingDockController");
    uint64_t clsSBIconController = remote_getClass(proc, "SBIconController");
    uint64_t clsSBMainWorkspace = remote_getClass(proc, "SBMainWorkspace");
    
    uint64_t createFloatingDock = remote_sel(proc, "createFloatingDockControllerForWindowScene:");
    uint64_t selDockListView = remote_sel(proc, "dockListView");
    uint64_t selIconMgr   = remote_sel(proc, "iconManager");
    uint64_t selMainWindowScene = remote_sel(proc, "mainWindowScene");
    uint64_t selSharedInstance = remote_sel(proc, "sharedInstance");
    uint64_t selRespondsTo = remote_sel(proc, "respondsToSelector:");
    uint64_t selSupported = remote_sel(proc, "isFloatingDockSupported");
    uint64_t selSupported2 = remote_sel(proc, "isFloatingDockUtilitiesSupported");
    uint64_t selReturn1 = remote_sel(proc, "_canShowWhileLocked");
    
    uint64_t methodSupported = RemoteArbCall(proc, class_getClassMethod, clsSBFloatingDockController, selSupported);
    uint64_t methodSupported2 = RemoteArbCall(proc, class_getClassMethod, clsSBFloatingDockController, selSupported2);
    uint64_t methodReturn1 = RemoteArbCall(proc, class_getInstanceMethod, clsReturn1, selReturn1);

    if (isIOS16 &&
        (!rc_ios16_require("floating dock", "SBFloatingDockController", clsSBFloatingDockController) ||
         !rc_ios16_require("floating dock", "SBIconController", clsSBIconController) ||
         !rc_ios16_require("floating dock", "SBMainWorkspace", clsSBMainWorkspace) ||
         !rc_ios16_require("floating dock", "isFloatingDockSupported method", methodSupported) ||
         !rc_ios16_require("floating dock", "isFloatingDockUtilitiesSupported method", methodSupported2) ||
         !rc_ios16_require("floating dock", "_canShowWhileLocked method", methodReturn1))) {
        return -1;
    }
    
    uint64_t return1Imp = RemoteArbCall(proc, method_getImplementation, methodReturn1);
    if (isIOS16 && !rc_ios16_require("floating dock", "return1 IMP", return1Imp)) {
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodSupported, (uint64_t)return1Imp);
    RemoteArbCall(proc, method_setImplementation, methodSupported2, (uint64_t)return1Imp);
    
    uint64_t workspace = remote_msg(proc, clsSBMainWorkspace, selSharedInstance, 0,0,0,0);
    uint64_t mainWindowScene = remote_msg(proc, workspace, selMainWindowScene, 0,0,0,0);
    uint64_t iconController = remote_msg(proc, clsSBIconController, selSharedInstance, 0,0,0,0);
    if (isIOS16 &&
        (!rc_ios16_require("floating dock", "SBMainWorkspace sharedInstance", workspace) ||
         !rc_ios16_require("floating dock", "mainWindowScene", mainWindowScene) ||
         !rc_ios16_require("floating dock", "SBIconController sharedInstance", iconController))) {
        return -1;
    }
    return ![proc doRemoteCallSyncOnMainThread:^{
        uint64_t dockController;
        if (remote_msg(proc, iconController, selRespondsTo, createFloatingDock, 0,0,0)) {
            // iOS < 26 has -[SBIconController createFloatingDockControllerForWindowScene:]
            dockController = remote_msg(proc, iconController, createFloatingDock, mainWindowScene, 0,0,0);
        } else {
            // iOS 26 has -[SBHomeScreenController createFloatingDockControllerForWindowScene:]
            uint64_t selHomeScreen = remote_sel(proc, "homeScreenController");
            uint64_t homeScreenController = remote_msg(proc, mainWindowScene, selHomeScreen, 0,0,0,0);
            dockController = remote_msg(proc, homeScreenController, createFloatingDock, mainWindowScene, 0,0,0);
        }
        
        uint64_t sceneDelegate = remote_msg(proc, mainWindowScene, remote_sel(proc, "delegate"), 0,0,0,0);
        uint64_t sceneContext = remote_msg(proc, sceneDelegate, remote_sel(proc, "_sbWindowSceneContext"), 0,0,0,0);
        remote_msg(proc, sceneContext, remote_sel(proc, "setFloatingDockController:"), dockController, 0,0,0);
        
        uint64_t iconManager = remote_msg(proc, iconController, selIconMgr, 0,0,0,0);
        uint64_t rfcVC = remote_msg(proc, iconManager, remote_sel(proc, "rootFolderController"), 0,0,0,0);
        if (remote_msg(proc, rfcVC, selRespondsTo, selDockListView, 0,0,0)) {
            uint64_t dlv = remote_msg(proc, rfcVC, selDockListView, 0,0,0,0);
            if (dlv) {
                // Also hide the stock dock background
                uint64_t dockBG = remote_msg(proc, dlv, remote_sel(proc, "superview"), 0,0,0,0);
                remote_msg(proc, dockBG, remote_sel(proc, "setHidden:"), 1, 0,0,0);
            }
        }
        return YES;
    }];
}

int enable_grid_app_switcher(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    bool isIOS16 = rc_runtime_is_ios16();
    uint64_t clsReturn2 = remote_getClass(proc, "SBDeckSwitcherModifier");
    uint64_t clsSBAppSwitcherSettings = remote_getClass(proc, "SBAppSwitcherSettings");
    
    uint64_t selStyle = remote_sel(proc, "switcherStyle");
    uint64_t selReturn2 = remote_sel(proc, "dockUpdateMode");
    
    uint64_t methodSupported = RemoteArbCall(proc, class_getInstanceMethod, clsSBAppSwitcherSettings, selStyle);
    uint64_t methodReturn2 = RemoteArbCall(proc, class_getInstanceMethod, clsReturn2, selReturn2);

    if (isIOS16 &&
        (!rc_ios16_require("grid app switcher", "SBAppSwitcherSettings", clsSBAppSwitcherSettings) ||
         !rc_ios16_require("grid app switcher", "SBDeckSwitcherModifier", clsReturn2) ||
         !rc_ios16_require("grid app switcher", "switcherStyle method", methodSupported) ||
         !rc_ios16_require("grid app switcher", "dockUpdateMode method", methodReturn2))) {
        return -1;
    }
    
    uint64_t return2Imp = RemoteArbCall(proc, method_getImplementation, methodReturn2);
    if (isIOS16 && !rc_ios16_require("grid app switcher", "return2 IMP", return2Imp)) {
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodSupported, (uint64_t)return2Imp);
    
    // <SBSwitcherController: 0x670b5b300>
    // [[0x670b5b300 contentViewController] personality]
    // TODO: fix animation?
    return 0;
}

int enable_debug_overlay(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    bool isIOS16 = rc_runtime_is_ios16();
    uint64_t clsSBMainWorkspace = remote_getClass(proc, "SBMainWorkspace");
    uint64_t clsDebugOverlayWindow = remote_getClass(proc, "UIDebuggingInformationOverlay");
    uint64_t clsDebugOverlayHandler = remote_getClass(proc, "UIDebuggingInformationOverlayInvokeGestureHandler");
    uint64_t clsUIApplication = remote_getClass(proc, "UIApplication");
    uint64_t clsUITapGestureRecognizer = remote_getClass(proc, "UITapGestureRecognizer");
    uint64_t clsUIWindow = remote_getClass(proc, "UIWindow");
    
    uint64_t selAddGestureRecognizer = remote_sel(proc, "addGestureRecognizer:");
    uint64_t selHandleActivation = remote_sel(proc, "_handleActivationGesture:");
    uint64_t selInit = remote_sel(proc, "init");
    uint64_t selInitWithTargetAction = remote_sel(proc, "initWithTarget:action:");
    uint64_t selMainHandler = remote_sel(proc, "mainHandler");
    uint64_t selMainWindowScene = remote_sel(proc, "mainWindowScene");
    uint64_t selOverlay = remote_sel(proc, "overlay");
    uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
    uint64_t selSetNumberOfTapsRequired = remote_sel(proc, "setNumberOfTapsRequired:");
    uint64_t selSetWindowScene = remote_sel(proc, "setWindowScene:");
    uint64_t selSharedApplication = remote_sel(proc, "sharedApplication");
    uint64_t selSharedInstance = remote_sel(proc, "sharedInstance");
    uint64_t selStatusBar = remote_sel(proc, "statusBarForEmbeddedDisplay");
    
    // Swizzle -[UIDebuggingInformationOverlay init] to -[UIWindow init] to bypass internal check
    uint64_t methodWindowInit = RemoteArbCall(proc, class_getInstanceMethod, clsUIWindow, selInit);
    uint64_t methodOverlayInit = RemoteArbCall(proc, class_getInstanceMethod, clsDebugOverlayWindow, selInit);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "SBMainWorkspace", clsSBMainWorkspace) ||
         !rc_ios16_require("debug overlay", "UIDebuggingInformationOverlay", clsDebugOverlayWindow) ||
         !rc_ios16_require("debug overlay", "UIDebuggingInformationOverlayInvokeGestureHandler", clsDebugOverlayHandler) ||
         !rc_ios16_require("debug overlay", "UIApplication", clsUIApplication) ||
         !rc_ios16_require("debug overlay", "UITapGestureRecognizer", clsUITapGestureRecognizer) ||
         !rc_ios16_require("debug overlay", "UIWindow", clsUIWindow) ||
         !rc_ios16_require("debug overlay", "UIWindow init method", methodWindowInit) ||
         !rc_ios16_require("debug overlay", "overlay init method", methodOverlayInit))) {
        return -1;
    }
    uint64_t impWindowInit = RemoteArbCall(proc, method_getImplementation, methodWindowInit);
    if (isIOS16 && !rc_ios16_require("debug overlay", "UIWindow init IMP", impWindowInit)) {
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodOverlayInit, impWindowInit);
    
    // Set windowScene
    uint64_t workspace = remote_msg(proc, clsSBMainWorkspace, selSharedInstance, 0,0,0,0);
    uint64_t mainWindowScene = remote_msg(proc, workspace, selMainWindowScene, 0,0,0,0);
    remote_msg(proc, clsDebugOverlayWindow, selPerform, selOverlay, 0, 1,0); // init window
    uint64_t debugOverlay = remote_msg(proc, clsDebugOverlayWindow, selOverlay, 0,0,0,0);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "SBMainWorkspace sharedInstance", workspace) ||
         !rc_ios16_require("debug overlay", "mainWindowScene", mainWindowScene) ||
         !rc_ios16_require("debug overlay", "overlay", debugOverlay))) {
        return -1;
    }
    remote_msg(proc, debugOverlay, selPerform, selSetWindowScene, mainWindowScene, 1,0);
    
    // register gesture recognizer to the status bar
    uint64_t target = remote_msg(proc, clsDebugOverlayHandler, selMainHandler, 0,0,0,0);
    uint64_t doubleTapGesture = RemoteArbCall(proc, objc_alloc, clsUITapGestureRecognizer);
    doubleTapGesture = remote_msg(proc, doubleTapGesture, selInitWithTargetAction, target, selHandleActivation, 0,0);
    remote_msg(proc, doubleTapGesture, selSetNumberOfTapsRequired, 2, 0,0,0);
    uint64_t app = remote_msg(proc, clsUIApplication, selSharedApplication, 0,0,0,0);
    uint64_t statusBar = remote_msg(proc, app, selStatusBar, 0,0,0,0);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "main handler", target) ||
         !rc_ios16_require("debug overlay", "tap gesture", doubleTapGesture) ||
         !rc_ios16_require("debug overlay", "sharedApplication", app) ||
         !rc_ios16_require("debug overlay", "statusBarForEmbeddedDisplay", statusBar))) {
        return -1;
    }
    remote_msg(proc, statusBar, selPerform, selAddGestureRecognizer, doubleTapGesture, 1,0);
    RemoteArbCall(proc, objc_release, doubleTapGesture);
    
    return 0;
}

static const NSInteger kFreakyDogTag = 0xD06;

static uint64_t freakywindow(RemoteCall *proc) {
    uint64_t clsUIApplication = remote_getClass(proc, "UIApplication");
    if (!clsUIApplication) {
        return 0;
    }

    uint64_t selSharedApplication = remote_sel(proc, "sharedApplication");
    uint64_t selKeyWindow = remote_sel(proc, "keyWindow");
    uint64_t selWindows = remote_sel(proc, "windows");
    uint64_t selFirstObject = remote_sel(proc, "firstObject");
    uint64_t selDelegate = remote_sel(proc, "delegate");
    uint64_t selWindow = remote_sel(proc, "window");

    uint64_t app = remote_msg(proc, clsUIApplication, selSharedApplication, 0, 0, 0, 0);
    if (!app) {
        printf("(rc) freakywindow: UIApplication unavailable\n");
        return 0;
    }

    uint64_t window = remote_msg(proc, app, selKeyWindow, 0, 0, 0, 0);
    if (window) {
        return window;
    }

    uint64_t windows = remote_msg(proc, app, selWindows, 0, 0, 0, 0);
    if (windows) {
        window = remote_msg(proc, windows, selFirstObject, 0, 0, 0, 0);
        if (window) {
            return window;
        }
    }

    uint64_t delegate = remote_msg(proc, app, selDelegate, 0, 0, 0, 0);
    if (delegate) {
        window = remote_msg(proc, delegate, selWindow, 0, 0, 0, 0);
        if (window) {
            return window;
        }
    }

    printf("(rc) freakywindow: no SpringBoard window found\n");
    return 0;
}

static void freakyperform(RemoteCall *proc, uint64_t target, uint64_t sel, uint64_t arg) {
    if (!proc || !target || !sel) {
        return;
    }

    uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
    remote_msg(proc, target, selPerform, sel, arg, 0, 0);
}

uint64_t enable_freaky_dog_overlay(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return 0;
    }

    uint64_t clsUIApplication = remote_getClass(proc, "UIApplication");
    uint64_t clsUIImageView = remote_getClass(proc, "UIImageView");
    if (!clsUIApplication || !clsUIImageView) {
        return 0;
    }

    uint64_t selViewWithTag = remote_sel(proc, "viewWithTag:");
    uint64_t selRemoveFromSuperview = remote_sel(proc, "removeFromSuperview");
    uint64_t selInitWithImage = remote_sel(proc, "initWithImage:");
    uint64_t selAddSubview = remote_sel(proc, "addSubview:");
    uint64_t selSetTag = remote_sel(proc, "setTag:");
    uint64_t selSetContentMode = remote_sel(proc, "setContentMode:");
    uint64_t selSetClipsToBounds = remote_sel(proc, "setClipsToBounds:");
    uint64_t selBringSubviewToFront = remote_sel(proc, "bringSubviewToFront:");
    uint64_t selSetUserInteractionEnabled = remote_sel(proc, "setUserInteractionEnabled:");
    uint64_t selSetHidden = remote_sel(proc, "setHidden:");

    uint64_t window = freakywindow(proc);
    if (!window) {
        return 0;
    }

    UIImage *source = [UIImage imageNamed:@"EagleBrandMark"];
    NSData *bytes = source ? UIImagePNGRepresentation(source) : nil;
    uint64_t image = eagle_build_remote_image(proc, bytes, "eagle-overlay");
    if (!image) {
        printf("(rc) freaky: bundled Eagle image creation failed\n");
        return 0;
    }

    uint64_t existing = remote_msg(proc, window, selViewWithTag, (uint64_t)kFreakyDogTag, 0, 0, 0);
    if (existing) {
        freakyperform(proc, existing, selRemoveFromSuperview, 0);
    }

    uint64_t imageView = RemoteArbCall(proc, objc_alloc, clsUIImageView);
    if (!imageView) {
        remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
        printf("(rc) freaky: UIImageView alloc failed\n");
        return 0;
    }

    imageView = remote_msg(proc, imageView, selInitWithImage, image, 0, 0, 0);
    remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
    if (!imageView) {
        printf("(rc) freaky: UIImageView init failed\n");
        return 0;
    }

    remote_setCGRect(proc, imageView, remote_sel(proc, "setFrame:"), CGRectMake(24, 140, 180, 180));
    remote_msg(proc, imageView, selSetTag, (uint64_t)kFreakyDogTag, 0, 0, 0);
    remote_msg(proc, imageView, selSetContentMode, 1, 0, 0, 0);
    remote_msg(proc, imageView, selSetClipsToBounds, 1, 0, 0, 0);
    remote_msg(proc, imageView, selSetUserInteractionEnabled, 0, 0, 0, 0);
    remote_msg(proc, imageView, selSetHidden, 0, 0, 0, 0);
    freakyperform(proc, window, selAddSubview, imageView);
    freakyperform(proc, window, selBringSubviewToFront, imageView);
    return imageView;
}

int move_freaky_dog_overlay(RemoteCall *proc, uint64_t imageView, int x, int y, int width, int height) {
    if (!proc || !imageView) {
        return -1;
    }

    remote_setCGRect(proc, imageView, remote_sel(proc, "setFrame:"), CGRectMake(x, y, width, height));
    return 0;
}

int disable_freaky_dog_overlay(RemoteCall *proc) {
    if (!proc) {
        return -1;
    }

    uint64_t selViewWithTag = remote_sel(proc, "viewWithTag:");
    uint64_t selRemoveFromSuperview = remote_sel(proc, "removeFromSuperview");

    uint64_t window = freakywindow(proc);
    if (!window) {
        return -1;
    }

    uint64_t existing = remote_msg(proc, window, selViewWithTag, (uint64_t)kFreakyDogTag, 0, 0, 0);
    if (!existing) {
        return 0;
    }

    freakyperform(proc, existing, selRemoveFromSuperview, 0);
    return 0;
}

// MARK: - Eagle Island Aura

typedef struct {
    uint64_t backgroundView;
} EagleIslandViews;

static const NSInteger kEagleIslandAuraTag = 0xEA71A;
static const NSInteger kEagleIslandAuraBloomTag = 0xEA71B;
static const NSInteger kEagleIslandAuraStagingTag = 0xEA71C;
static const NSInteger kEagleIslandAuraRollbackTag = 0xEA71D;
static int gEagleIslandFallbackError = -8;
static bool gEagleIslandRainbowReady = true;

// Aura dimensions are calibrated in Standard-mode points. Display Zoom keeps
// the panel's physical pixel grid but exposes a smaller UIKit drawing space,
// so applying those point constants directly makes every overlay too large.
// nativeBounds/scale reconstructs the Standard logical canvas; comparing it
// with the current bounds yields the per-axis conversion needed to preserve
// the same physical pixels in both display modes.
typedef struct {
    CGRect logicalBounds;
    CGSize nativePixels;
    CGSize standardLogicalSize;
    CGFloat renderScale;
    CGFloat nativeScale;
    CGFloat xFactor;
    CGFloat yFactor;
    CGFloat visualFactor;
    bool displayZoomed;
} EagleDisplayGeometry;

static EagleDisplayGeometry eagle_display_geometry(void) {
    UIScreen *screen = [UIScreen mainScreen];
    CGRect currentBounds = screen.bounds;
    CGRect nativeBounds = screen.nativeBounds;
    CGFloat logicalWidth = MIN(currentBounds.size.width, currentBounds.size.height);
    CGFloat logicalHeight = MAX(currentBounds.size.width, currentBounds.size.height);
    CGFloat nativeWidth = MIN(nativeBounds.size.width, nativeBounds.size.height);
    CGFloat nativeHeight = MAX(nativeBounds.size.width, nativeBounds.size.height);
    CGFloat renderScale = screen.scale;
    CGFloat nativeScale = screen.nativeScale;

    if (logicalWidth < 250.0 || logicalWidth > 600.0 ||
        logicalHeight < 500.0 || logicalHeight > 1500.0) {
        logicalWidth = 393.0;
        logicalHeight = 852.0;
    }
    if (renderScale < 1.0 || renderScale > 4.5) renderScale = 1.0;
    if (nativeScale < 1.0 || nativeScale > 4.5) nativeScale = renderScale;
    if (nativeWidth < 700.0 || nativeHeight < 1200.0) {
        nativeWidth = logicalWidth * renderScale;
        nativeHeight = logicalHeight * renderScale;
    }

    // `scale` is UIKit's natural render scale and stays at 3x when Display
    // Zoom switches to a smaller logical canvas. `nativeScale` instead tracks
    // the effective physical mapping and can change in Zoom, so using it here
    // would incorrectly make the current Zoom canvas look like Standard.
    CGFloat standardWidth = nativeWidth / renderScale;
    CGFloat standardHeight = nativeHeight / renderScale;
    CGFloat xFactor = standardWidth > 0.0 ? logicalWidth / standardWidth : 1.0;
    CGFloat yFactor = standardHeight > 0.0 ? logicalHeight / standardHeight : 1.0;
    if (xFactor < 0.75 || xFactor > 1.015) xFactor = 1.0;
    if (yFactor < 0.75 || yFactor > 1.015) yFactor = 1.0;
    if (xFactor >= 0.985 && yFactor >= 0.985 &&
        nativeScale > renderScale * 1.015) {
        CGFloat uniformFactor = renderScale / nativeScale;
        if (uniformFactor >= 0.75 && uniformFactor < 0.985) {
            xFactor = uniformFactor;
            yFactor = uniformFactor;
        }
    }

    EagleDisplayGeometry geometry = {
        .logicalBounds = CGRectMake(0.0, 0.0, logicalWidth, logicalHeight),
        .nativePixels = CGSizeMake(nativeWidth, nativeHeight),
        .standardLogicalSize = CGSizeMake(standardWidth, standardHeight),
        .renderScale = renderScale,
        .nativeScale = nativeScale,
        .xFactor = xFactor,
        .yFactor = yFactor,
        .visualFactor = (xFactor + yFactor) / 2.0,
        .displayZoomed = xFactor < 0.985 || yFactor < 0.985,
    };
    return geometry;
}

static CGRect eagle_display_scale_standard_rect(EagleDisplayGeometry geometry,
                                                 CGRect standardRect) {
    return CGRectMake(
        standardRect.origin.x * geometry.xFactor,
        standardRect.origin.y * geometry.yFactor,
        standardRect.size.width * geometry.xFactor,
        standardRect.size.height * geometry.yFactor
    );
}

// The first-generation Dynamic Island sits slightly higher than the later
// hardware used to calibrate Eagle's original universal frame. Keep the
// correction explicit and model-scoped so later devices retain their proven
// geometry. `uname` runs in Eagle's own process; no additional remote call is
// introduced into the SpringBoard mutation path.
static bool eagle_aura_uses_iphone14_pro_geometry(void) {
    struct utsname systemInfo = {0};
    if (uname(&systemInfo) != 0) return false;
    return strcmp(systemInfo.machine, "iPhone15,2") == 0 ||
        strcmp(systemInfo.machine, "iPhone15,3") == 0;
}

static bool eagle_ios16_is_iphone_hardware(void) {
    struct utsname systemInfo = {0};
    return uname(&systemInfo) == 0 &&
        strncmp(systemInfo.machine, "iPhone", 6) == 0;
}

// Xcode's device framebuffer profiles place the iPhone 16 (iPhone17,3)
// aperture three logical points above the iPhone 16 Pro reference profile.
// Keep this correction model-scoped: iPhone17,1 remains the physically
// verified Eagle reference and must retain its existing y=13 geometry.
static bool eagle_aura_uses_iphone16_geometry(void) {
    struct utsname systemInfo = {0};
    if (uname(&systemInfo) != 0) return false;
    return strcmp(systemInfo.machine, "iPhone17,3") == 0;
}

// A single Aura operation used to resolve every Objective-C selector and class
// again for every NSInvocation. RemoteCall turns each of those resolutions
// into several exception round-trips, so a successful Island apply could take
// 17 seconds despite issuing fewer than one hundred logical messages. Runtime
// selectors and class objects are immutable for the lifetime of SpringBoard;
// cache them only for the current RemoteCall/PID and discard the cache whenever
// either identity changes. Nothing from one SpringBoard process is reused in a
// later one.
enum {
    kEagleRuntimeCacheCapacity = 128,
    kEagleImageUploadChunkSize = 64 * 1024,
    kEagleMainCallLimit = 180,
    // Native discovery is intentionally allowed to consume the normal budget,
    // but a successful read-only probe must not starve the small transaction
    // that attaches and verifies the fallback Aura. Keep this reserve separate
    // (as cleanup already is) so addSubview:/viewWithTag: cannot silently turn
    // into no-ops at the end of an otherwise healthy RemoteCall session.
    // Retain the verified transaction ceiling used by released Island paths;
    // palette modes do not add any structural read-backs to that transaction.
    kEagleCriticalCallLimit = 64,
    // Rollback and read-back receive a small independent reserve. Exhausting
    // normal Apply work must not prevent Eagle from removing staging views or
    // restoring the previously committed tags, but compensation is still
    // bounded so it cannot become another watchdog-length traversal.
    kEagleCleanupCallLimit = 64,
};

typedef struct {
    const char *name;
    uint64_t value;
} EagleRuntimeCacheEntry;

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    pid_t pid;
    EagleRuntimeCacheEntry selectors[kEagleRuntimeCacheCapacity];
    EagleRuntimeCacheEntry classes[kEagleRuntimeCacheCapacity];
    uint16_t selectorCount;
    uint16_t classCount;
    uint16_t mainCallCount;
    uint16_t criticalCallCount;
    uint16_t cleanupCallCount;
    uint16_t operationDepth;
    uint16_t criticalDepth;
    uint16_t cleanupDepth;
    bool budgetExceeded;
    bool criticalBudgetExceeded;
    bool cleanupBudgetExceeded;
    bool lastMainDispatchSucceeded;
    bool lastMainReturnReadSucceeded;
    uint64_t imageUploadBuffer;
} EagleRuntimeCache;

static __thread EagleRuntimeCache gEagleRuntimeCache = {0};

// Keep the iOS 27 Dock dispatch choice within one synchronous operation.
// Island and the established iOS 16-26 paths retain their existing dispatcher.
static __thread bool gEagleIOS27DockRendererActive = false;

typedef struct {
    bool previous;
} EagleIOS27DockDispatchScope;

static EagleIOS27DockDispatchScope eagle_ios27_dock_dispatch_enter(bool active) {
    EagleIOS27DockDispatchScope scope = {gEagleIOS27DockRendererActive};
    gEagleIOS27DockRendererActive = active;
    return scope;
}

static void eagle_ios27_dock_dispatch_leave(EagleIOS27DockDispatchScope *scope) {
    gEagleIOS27DockRendererActive = scope->previous;
}

static void eagle_runtime_cache_prepare(RemoteCall *proc) {
    pid_t pid = proc ? proc.pid : 0;
    if (gEagleRuntimeCache.proc == proc && gEagleRuntimeCache.pid == pid) return;
    memset(&gEagleRuntimeCache, 0, sizeof(gEagleRuntimeCache));
    gEagleRuntimeCache.proc = proc;
    gEagleRuntimeCache.pid = pid;
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    bool active;
} EagleRuntimeOperationScope;

static EagleRuntimeOperationScope eagle_runtime_operation_enter(
    RemoteCall *proc
) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.operationDepth == 0) {
        gEagleRuntimeCache.mainCallCount = 0;
        gEagleRuntimeCache.criticalCallCount = 0;
        gEagleRuntimeCache.cleanupCallCount = 0;
        gEagleRuntimeCache.criticalDepth = 0;
        gEagleRuntimeCache.cleanupDepth = 0;
        gEagleRuntimeCache.budgetExceeded = false;
        gEagleRuntimeCache.criticalBudgetExceeded = false;
        gEagleRuntimeCache.cleanupBudgetExceeded = false;
    }
    gEagleRuntimeCache.operationDepth++;
    return (EagleRuntimeOperationScope){ .proc = proc, .active = true };
}

static void eagle_runtime_operation_leave(
    EagleRuntimeOperationScope *scope
) {
    if (!scope || !scope->active) return;
    eagle_runtime_cache_prepare(scope->proc);
    if (gEagleRuntimeCache.operationDepth > 0) {
        gEagleRuntimeCache.operationDepth--;
    }
    scope->active = false;
    if (gEagleRuntimeCache.operationDepth == 0 && gEagleRuntimeCache.imageUploadBuffer) {
        uint64_t buffer = gEagleRuntimeCache.imageUploadBuffer;
        gEagleRuntimeCache.imageUploadBuffer = 0;
        if (scope->proc.healthy && !scope->proc.lastCallTimedOut) {
            RemoteArbCall(scope->proc, free, buffer);
        }
    }
}

static void eagle_cleanup_scope_begin(RemoteCall *proc) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.cleanupDepth < UINT16_MAX) {
        gEagleRuntimeCache.cleanupDepth++;
    }
}

static void eagle_critical_scope_begin(RemoteCall *proc) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.criticalDepth < UINT16_MAX) {
        gEagleRuntimeCache.criticalDepth++;
    }
}

static void eagle_critical_scope_end(RemoteCall *proc) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.criticalDepth > 0) {
        gEagleRuntimeCache.criticalDepth--;
    }
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    bool active;
} EagleRuntimeCriticalScope;

static EagleRuntimeCriticalScope eagle_critical_scope_enter(
    RemoteCall *proc
) {
    eagle_critical_scope_begin(proc);
    return (EagleRuntimeCriticalScope){ .proc = proc, .active = true };
}

static void eagle_critical_scope_leave(
    EagleRuntimeCriticalScope *scope
) {
    if (!scope || !scope->active) return;
    eagle_critical_scope_end(scope->proc);
    scope->active = false;
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t object;
} EagleRemoteRetainScope;

static void eagle_remote_retain_scope_leave(
    EagleRemoteRetainScope *scope
) {
    if (!scope || !scope->proc || !scope->object) return;
    if (scope->proc.healthy && !scope->proc.lastCallTimedOut) {
        RemoteArbCall(scope->proc, objc_release, scope->object);
    }
    scope->object = 0;
}

static void eagle_cleanup_scope_end(RemoteCall *proc) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.cleanupDepth > 0) {
        gEagleRuntimeCache.cleanupDepth--;
    }
}

static uint64_t eagle_cached_runtime_value(RemoteCall *proc,
                                           const char *name,
                                           bool isClass) {
    if (!proc || !name || !name[0]) return 0;
    eagle_runtime_cache_prepare(proc);
    EagleRuntimeCacheEntry *entries = isClass
        ? gEagleRuntimeCache.classes
        : gEagleRuntimeCache.selectors;
    uint16_t *count = isClass
        ? &gEagleRuntimeCache.classCount
        : &gEagleRuntimeCache.selectorCount;
    for (uint16_t index = 0; index < *count; index++) {
        if (strcmp(entries[index].name, name) == 0) return entries[index].value;
    }
    uint64_t value = isClass
        ? remote_getClass(proc, name)
        : remote_sel(proc, name);
    // Cache misses too: repeatedly probing a private class absent from this
    // point release is just as expensive as resolving one that exists.
    if (*count < kEagleRuntimeCacheCapacity) {
        entries[*count] = (EagleRuntimeCacheEntry){ .name = name, .value = value };
        (*count)++;
    }
    return value;
}

static uint64_t eagle_cached_sel(RemoteCall *proc, const char *name) {
    return eagle_cached_runtime_value(proc, name, false);
}

static uint64_t eagle_cached_class(RemoteCall *proc, const char *name) {
    return eagle_cached_runtime_value(proc, name, true);
}

static uint64_t eagle_cached_NSString(RemoteCall *proc, const char *string) {
    if (!proc || !string) return 0;
    uint64_t stringClass = eagle_cached_class(proc, "NSString");
    uint64_t constructor = eagle_cached_sel(proc, "stringWithCString:");
    uint64_t remoteString = remote_alloc_str(proc, string);
    if (!stringClass || !constructor || !remoteString) return 0;
    uint64_t value = remote_msg(
        proc, stringClass, constructor, remoteString, 0, 0, 0);
    if (!proc.trojanMemIsStackFallback) {
        RemoteArbCall(proc, free, remoteString);
    }
    return value;
}

static bool eagle_cached_remote_responds(RemoteCall *proc,
                                         uint64_t object,
                                         const char *selectorName) {
    uint64_t selector = eagle_cached_sel(proc, selectorName);
    uint64_t responds = eagle_cached_sel(proc, "respondsToSelector:");
    return object && selector && responds &&
        remote_msg(proc, object, responds, selector, 0, 0, 0) != 0;
}

static uint64_t eagle_cached_safe_remote_msg(RemoteCall *proc,
                                             uint64_t object,
                                             const char *selectorName,
                                             uint64_t a0,
                                             uint64_t a1,
                                             uint64_t a2,
                                             uint64_t a3) {
    if (!eagle_cached_remote_responds(proc, object, selectorName)) return 0;
    return remote_msg(
        proc, object, eagle_cached_sel(proc, selectorName), a0, a1, a2, a3);
}

// Return a +1 NSMutableData containing the exact PNG. Only one fixed scratch
// is written through the transport for the entire outer operation. Foundation
// copies each chunk internally, so seventeen frames cannot consume a new set
// of transfer-cache pages for every full-size image.
static uint64_t eagle_build_remote_image_data(RemoteCall *proc, NSData *bytes, const char *label) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut ||
        bytes.length == 0 || bytes.length > 16 * 1024 * 1024) return 0;
    eagle_runtime_cache_prepare(proc);
    bool shared = gEagleRuntimeCache.operationDepth > 0;
    uint64_t scratch = shared ? gEagleRuntimeCache.imageUploadBuffer : 0;
    if (!scratch) {
        scratch = RemoteArbCall(proc, malloc, (uint64_t)kEagleImageUploadChunkSize);
        if (shared) gEagleRuntimeCache.imageUploadBuffer = scratch;
    }
    if (!scratch) return 0;
    EagleRemoteRetainScope dataOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    @try {
        uint64_t dataClass = eagle_cached_class(proc, "NSMutableData");
        uint64_t allocSelector = eagle_cached_sel(proc, "alloc");
        uint64_t initSelector = eagle_cached_sel(proc, "initWithCapacity:");
        uint64_t appendSelector = eagle_cached_sel(proc, "appendBytes:length:");
        uint64_t lengthSelector = eagle_cached_sel(proc, "length");
        if (!dataClass || !allocSelector || !initSelector || !appendSelector ||
            !lengthSelector || !proc.healthy || proc.lastCallTimedOut) return 0;
        uint64_t allocation = remote_msg(proc, dataClass, allocSelector, 0, 0, 0, 0);
        uint64_t data = allocation ? remote_msg(
            proc, allocation, initSelector, bytes.length, 0, 0, 0) : 0;
        dataOwnership.object = data;
        if (!data || !proc.healthy || proc.lastCallTimedOut) return 0;
        const unsigned char *source = bytes.bytes;
        NSUInteger chunks = 0;
        for (NSUInteger offset = 0; offset < bytes.length;) {
            NSUInteger length = MIN((NSUInteger)kEagleImageUploadChunkSize, bytes.length - offset);
            if (![proc remote_write:scratch from:source + offset size:length] ||
                !proc.healthy || proc.lastCallTimedOut) {
                eagle_island_trace("image.upload", "result=failed label=%s bytes=%lu offset=%lu phase=copy",
                    label ?: "image", (unsigned long)bytes.length, (unsigned long)offset);
                return 0;
            }
            remote_msg(proc, data, appendSelector, scratch, length, 0, 0);
            if (!proc.healthy || proc.lastCallTimedOut) return 0;
            offset += length;
            chunks++;
        }
        uint64_t actualLength = remote_msg(proc, data, lengthSelector, 0, 0, 0, 0);
        if (actualLength != bytes.length || !proc.healthy || proc.lastCallTimedOut) {
            eagle_island_trace("image.upload", "result=failed label=%s bytes=%lu phase=length",
                label ?: "image", (unsigned long)bytes.length);
            return 0;
        }
        dataOwnership.object = 0;
        eagle_island_trace("image.upload", "result=ready label=%s bytes=%lu chunks=%lu shared=%d",
            label ?: "image", (unsigned long)bytes.length, (unsigned long)chunks, shared);
        return data;
    } @finally {
        // Calls outside an explicit renderer operation keep per-call ownership.
        if (!shared && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, free, scratch);
        }
    }
}

static bool eagle_main_budget_take(RemoteCall *proc,
                                   const char *selectorName) {
    eagle_runtime_cache_prepare(proc);
    if (gEagleRuntimeCache.cleanupDepth > 0) {
        if (gEagleRuntimeCache.cleanupCallCount >= kEagleCleanupCallLimit) {
            if (!gEagleRuntimeCache.cleanupBudgetExceeded) {
                gEagleRuntimeCache.cleanupBudgetExceeded = true;
                eagle_island_trace(
                    "cleanup-budget",
                    "result=exhausted calls=%u limit=%d selector=%s pid=%d",
                    gEagleRuntimeCache.cleanupCallCount,
                    kEagleCleanupCallLimit,
                    selectorName ? selectorName : "unknown",
                    proc ? proc.pid : 0
                );
            }
            return false;
        }
        gEagleRuntimeCache.cleanupCallCount++;
        return true;
    }
    if (gEagleRuntimeCache.criticalDepth > 0) {
        if (gEagleRuntimeCache.criticalCallCount >= kEagleCriticalCallLimit) {
            if (!gEagleRuntimeCache.criticalBudgetExceeded) {
                gEagleRuntimeCache.criticalBudgetExceeded = true;
                eagle_island_trace(
                    "critical-budget",
                    "result=exhausted calls=%u limit=%d selector=%s pid=%d",
                    gEagleRuntimeCache.criticalCallCount,
                    kEagleCriticalCallLimit,
                    selectorName ? selectorName : "unknown",
                    proc ? proc.pid : 0
                );
            }
            return false;
        }
        gEagleRuntimeCache.criticalCallCount++;
        return true;
    }
    if (gEagleRuntimeCache.mainCallCount >= kEagleMainCallLimit) {
        if (!gEagleRuntimeCache.budgetExceeded) {
            gEagleRuntimeCache.budgetExceeded = true;
            eagle_island_trace(
                "main-budget",
                "result=exhausted calls=%u limit=%d selector=%s pid=%d",
                gEagleRuntimeCache.mainCallCount,
                kEagleMainCallLimit,
                selectorName ? selectorName : "unknown",
                proc ? proc.pid : 0
            );
        }
        return false;
    }
    gEagleRuntimeCache.mainCallCount++;
    return true;
}

// Invoke synchronously, keeping every UIKit mutation on SpringBoard's main
// thread. The iOS 27 Dock must not create UIKit objects directly on the remote
// worker. When that worker is already main, invoke there without another
// performSelectorOnMainThread round-trip. The check runs in SpringBoard, not
// in Eagle. No asynchronous work is left behind after a failed transaction.
static bool eagle_main_invoke(RemoteCall *proc, uint64_t invocation) {
    if (!proc || !invocation || !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t invokeSelector = eagle_cached_sel(proc, "invoke");
    if (!invokeSelector) return false;
    if (gEagleIOS27DockRendererActive) {
        uint64_t threadClass = eagle_cached_class(proc, "NSThread");
        uint64_t isMainSelector = eagle_cached_sel(proc, "isMainThread");
        if (!threadClass || !isMainSelector || !proc.healthy ||
            proc.lastCallTimedOut) return false;
        bool onMain = remote_msg(
            proc, threadClass, isMainSelector, 0, 0, 0, 0) != 0;
        if (!proc.healthy || proc.lastCallTimedOut) return false;
        if (onMain) {
            remote_msg(proc, invocation, invokeSelector, 0, 0, 0, 0);
            return proc.healthy && !proc.lastCallTimedOut;
        }
    }
    uint64_t performSelector = eagle_cached_sel(
        proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
    if (!performSelector || !proc.healthy || proc.lastCallTimedOut) return false;
    remote_msg(proc, invocation, performSelector, invokeSelector, 0, 1, 0);
    return proc.healthy && !proc.lastCallTimedOut;
}

// UIKit hierarchy reads must run on SpringBoard's main thread on iOS 17+.
// RemoteCall normally owns a dedicated target thread; NSInvocation lets that
// thread synchronously ask main for a result without taking main over.
static uint64_t eagle_main_msg(RemoteCall *proc,
                               uint64_t object,
                               const char *selectorName,
                               uint64_t a0,
                               uint64_t a1,
                               uint64_t a2,
                               uint64_t a3) {
    // Failed early calls must not leave a previous read or dispatch visible
    // to the caller that checks these thread-local results.
    gEagleRuntimeCache.lastMainDispatchSucceeded = false;
    gEagleRuntimeCache.lastMainReturnReadSucceeded = false;
    if (!proc || !proc.creatingExtraThread || !proc.healthy ||
        !object || !selectorName) return 0;
    eagle_runtime_cache_prepare(proc);
    if (!eagle_main_budget_take(proc, selectorName)) return 0;
    uint64_t selector = eagle_cached_sel(proc, selectorName);
    uint64_t signature = remote_msg(
        proc,
        object,
        eagle_cached_sel(proc, "methodSignatureForSelector:"),
        selector,
        0,
        0,
        0
    );
    // A missing private selector must be a clean capability miss. Passing a
    // nil signature to NSInvocation raises an exception inside SpringBoard.
    if (!signature) return 0;
    uint64_t invocationClass = eagle_cached_class(proc, "NSInvocation");
    if (!invocationClass) return 0;
    uint64_t invocation = remote_msg(
        proc,
        invocationClass,
        eagle_cached_sel(proc, "invocationWithMethodSignature:"),
        signature,
        0,
        0,
        0
    );
    if (!invocation) return 0;
    remote_msg(proc, invocation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0);

    remote_msg(proc, invocation, eagle_cached_sel(proc, "setTarget:"), object, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setSelector:"), selector, 0, 0, 0);
    uint64_t argumentCount = remote_msg(
        proc,
        signature,
        eagle_cached_sel(proc, "numberOfArguments"),
        0,
        0,
        0,
        0
    );
    uint64_t userArgumentCount = argumentCount > 2 ? argumentCount - 2 : 0;
    if (userArgumentCount > 4) userArgumentCount = 4;
    uint64_t arguments[4] = {a0, a1, a2, a3};
    uint64_t returnLength = remote_msg(
        proc,
        signature,
        eagle_cached_sel(proc, "methodReturnLength"),
        0,
        0,
        0,
        0
    );
    uint64_t scratchSize = MAX(returnLength, (uint64_t)sizeof(uint64_t));
    uint64_t scratch = (userArgumentCount || returnLength)
        ? RemoteArbCall(proc, malloc, scratchSize)
        : 0;
    bool argumentsReady = true;
    for (uint64_t index = 0; index < userArgumentCount; index++) {
        if (!scratch || ![proc remote_write64:scratch value:arguments[index]]) {
            argumentsReady = false;
        } else {
            remote_msg(
                proc,
                invocation,
                eagle_cached_sel(proc, "setArgument:atIndex:"),
                scratch,
                index + 2,
                0,
                0
            );
        }
    }
    if (!argumentsReady) {
        if (scratch) RemoteArbCall(proc, free, scratch);
        remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
        return 0;
    }
    remote_msg(proc, invocation, eagle_cached_sel(proc, "retainArguments"), 0, 0, 0, 0);

    gEagleRuntimeCache.lastMainDispatchSucceeded =
        eagle_main_invoke(proc, invocation);

    uint64_t result = 0;
    if (gEagleRuntimeCache.lastMainDispatchSucceeded && returnLength > 0 && scratch) {
            bool returnStorageReady = [proc remote_write64:scratch value:0];
            remote_msg(
                proc,
                invocation,
                eagle_cached_sel(proc, "getReturnValue:"),
                scratch,
                0,
                0,
                0
            );
            bool returnReadSucceeded = returnStorageReady &&
                [proc remoteRead:scratch to:&result size:sizeof(result)];
            gEagleRuntimeCache.lastMainReturnReadSucceeded =
                returnReadSucceeded && proc.healthy && !proc.lastCallTimedOut;
    }
    if (scratch) RemoteArbCall(proc, free, scratch);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
    gEagleRuntimeCache.lastMainDispatchSucceeded =
        gEagleRuntimeCache.lastMainDispatchSucceeded &&
        proc.healthy && !proc.lastCallTimedOut;
    return result;
}

static uint64_t eagle_main_read(RemoteCall *proc,
                                uint64_t object,
                                const char *selectorName,
                                uint64_t a0,
                                uint64_t a1,
                                uint64_t a2,
                                uint64_t a3,
                                bool *succeededOut) {
    uint64_t result = eagle_main_msg(
        proc, object, selectorName, a0, a1, a2, a3);
    bool succeeded = gEagleRuntimeCache.proc == proc &&
        gEagleRuntimeCache.lastMainDispatchSucceeded &&
        proc.healthy && !proc.lastCallTimedOut;
    if (succeededOut) *succeededOut = succeeded;
    return result;
}

static bool eagle_main_send(RemoteCall *proc,
                            uint64_t object,
                            const char *selectorName,
                            uint64_t a0,
                            uint64_t a1,
                            uint64_t a2,
                            uint64_t a3) {
    (void)eagle_main_msg(proc, object, selectorName, a0, a1, a2, a3);
    return gEagleRuntimeCache.proc == proc &&
        gEagleRuntimeCache.lastMainDispatchSucceeded &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_main_responds(RemoteCall *proc,
                                uint64_t object,
                                const char *selectorName) {
    if (!object || !selectorName) return false;
    return eagle_main_msg(
        proc,
        object,
        "respondsToSelector:",
        eagle_cached_sel(proc, selectorName),
        0,
        0,
        0
    ) != 0;
}

// UIKit structs travel in floating-point registers on arm64, so the scalar
// helper above cannot marshal them. NSInvocation copies the complete value and
// invokes its setter on SpringBoard's main thread.
static bool eagle_main_set_struct(RemoteCall *proc,
                                  uint64_t object,
                                  const char *selectorName,
                                  const void *value,
                                  size_t valueSize) {
    if (!proc || !proc.creatingExtraThread || !object || !selectorName ||
        !value || valueSize == 0) return false;
    if (!eagle_main_budget_take(proc, selectorName)) return false;
    uint64_t selector = eagle_cached_sel(proc, selectorName);
    uint64_t signature = remote_msg(
        proc,
        object,
        eagle_cached_sel(proc, "methodSignatureForSelector:"),
        selector,
        0,
        0,
        0
    );
    if (!signature) return false;
    uint64_t invocationClass = eagle_cached_class(proc, "NSInvocation");
    if (!invocationClass) return false;
    uint64_t invocation = remote_msg(
        proc,
        invocationClass,
        eagle_cached_sel(proc, "invocationWithMethodSignature:"),
        signature,
        0,
        0,
        0
    );
    if (!invocation) return false;
    remote_msg(proc, invocation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setTarget:"), object, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setSelector:"), selector, 0, 0, 0);

    uint64_t buffer = RemoteArbCall(proc, malloc, valueSize);
    bool ready = buffer && [proc remote_write:buffer from:value size:valueSize];
    if (ready) {
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "setArgument:atIndex:"),
            buffer,
            2,
            0,
            0
        );
        remote_msg(proc, invocation, eagle_cached_sel(proc, "retainArguments"), 0, 0, 0, 0);
        ready = eagle_main_invoke(proc, invocation);
    }
    bool dispatched = ready && proc.healthy && !proc.lastCallTimedOut;
    if (buffer) RemoteArbCall(proc, free, buffer);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
    return dispatched && proc.healthy && !proc.lastCallTimedOut;
}

// Read a UIKit structure through NSInvocation on SpringBoard's main thread.
// Direct arm64 objc_msgSend calls cannot safely receive CGRect because its
// return value uses the floating-point ABI. This mirrors eagle_main_set_struct
// and gives the Island fallback a truthful geometry read-back before commit.
static bool eagle_main_get_struct(RemoteCall *proc,
                                  uint64_t object,
                                  const char *selectorName,
                                  void *valueOut,
                                  size_t valueSize) {
    if (!proc || !proc.creatingExtraThread || !proc.healthy || !object ||
        !selectorName || !valueOut || valueSize == 0) return false;
    if (!eagle_main_budget_take(proc, selectorName)) return false;
    uint64_t selector = eagle_cached_sel(proc, selectorName);
    uint64_t signature = remote_msg(
        proc,
        object,
        eagle_cached_sel(proc, "methodSignatureForSelector:"),
        selector,
        0,
        0,
        0
    );
    uint64_t invocationClass = signature
        ? eagle_cached_class(proc, "NSInvocation")
        : 0;
    uint64_t invocation = invocationClass
        ? remote_msg(
            proc,
            invocationClass,
            eagle_cached_sel(proc, "invocationWithMethodSignature:"),
            signature,
            0,
            0,
            0)
        : 0;
    uint64_t returnLength = signature
        ? remote_msg(
            proc,
            signature,
            eagle_cached_sel(proc, "methodReturnLength"),
            0,
            0,
            0,
            0)
        : 0;
    if (!invocation || returnLength < valueSize) return false;

    remote_msg(proc, invocation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setTarget:"), object, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setSelector:"), selector, 0, 0, 0);
    bool dispatched = eagle_main_invoke(proc, invocation);
    uint64_t buffer = dispatched ? RemoteArbCall(proc, malloc, returnLength) : 0;
    bool read = false;
    if (buffer) {
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "getReturnValue:"),
            buffer,
            0,
            0,
            0
        );
        read = proc.healthy && !proc.lastCallTimedOut &&
            [proc remoteRead:buffer to:valueOut size:valueSize];
        RemoteArbCall(proc, free, buffer);
    }
    remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
    return read && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_main_set_rect(RemoteCall *proc,
                                uint64_t object,
                                const char *selectorName,
                                CGRect value) {
    return eagle_main_set_struct(
        proc, object, selectorName, &value, sizeof(value));
}

static bool eagle_main_set_size(RemoteCall *proc,
                                uint64_t object,
                                const char *selectorName,
                                CGSize value) {
    return eagle_main_set_struct(
        proc, object, selectorName, &value, sizeof(value));
}

#if 0
// Historical spatial-renderer bridge. Palette modes intentionally avoid this
// ABI and reuse Rainbow's scalar-only CAKeyframeAnimation path.
static bool eagle_main_set_point(RemoteCall *proc,
                                 uint64_t object,
                                 const char *selectorName,
                                 CGPoint value) {
    return eagle_main_set_struct(
        proc, object, selectorName, &value, sizeof(value));
}

static uint64_t eagle_main_msg_rect_cgfloat(RemoteCall *proc,
                                            uint64_t object,
                                            const char *selectorName,
                                            CGRect rect,
                                            CGFloat scalar) {
    if (!proc || !proc.creatingExtraThread || !proc.healthy || !object ||
        !selectorName) return 0;
    if (!eagle_main_budget_take(proc, selectorName)) return 0;

    uint64_t selector = eagle_cached_sel(proc, selectorName);
    uint64_t signature = remote_msg(
        proc,
        object,
        eagle_cached_sel(proc, "methodSignatureForSelector:"),
        selector,
        0,
        0,
        0
    );
    uint64_t invocationClass = signature
        ? eagle_cached_class(proc, "NSInvocation")
        : 0;
    uint64_t invocation = invocationClass
        ? remote_msg(
            proc,
            invocationClass,
            eagle_cached_sel(proc, "invocationWithMethodSignature:"),
            signature,
            0,
            0,
            0)
        : 0;
    if (!invocation) return 0;

    remote_msg(proc, invocation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setTarget:"), object, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setSelector:"), selector, 0, 0, 0);

    uint64_t rectBuffer = RemoteArbCall(proc, malloc, sizeof(rect));
    uint64_t scalarBuffer = RemoteArbCall(proc, malloc, sizeof(scalar));
    bool ready = rectBuffer && scalarBuffer &&
        [proc remote_write:rectBuffer from:&rect size:sizeof(rect)] &&
        [proc remote_write:scalarBuffer from:&scalar size:sizeof(scalar)];
    if (ready) {
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "setArgument:atIndex:"),
            rectBuffer,
            2,
            0,
            0
        );
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "setArgument:atIndex:"),
            scalarBuffer,
            3,
            0,
            0
        );
        remote_msg(proc, invocation, eagle_cached_sel(proc, "retainArguments"), 0, 0, 0, 0);
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:"),
            eagle_cached_sel(proc, "invoke"),
            0,
            1,
            0
        );
    }

    uint64_t result = 0;
    uint64_t returnLength = signature
        ? remote_msg(
            proc,
            signature,
            eagle_cached_sel(proc, "methodReturnLength"),
            0,
            0,
            0,
            0)
        : 0;
    uint64_t returnBuffer = ready && returnLength
        ? RemoteArbCall(proc, malloc, MAX(returnLength, sizeof(uint64_t)))
        : 0;
    if (returnBuffer) {
        [proc remote_write64:returnBuffer value:0];
        remote_msg(
            proc,
            invocation,
            eagle_cached_sel(proc, "getReturnValue:"),
            returnBuffer,
            0,
            0,
            0
        );
        result = [proc remoteRead64From:returnBuffer];
    }

    gEagleRuntimeCache.lastMainDispatchSucceeded = ready &&
        proc.healthy && !proc.lastCallTimedOut;
    if (returnBuffer) RemoteArbCall(proc, free, returnBuffer);
    if (scalarBuffer) RemoteArbCall(proc, free, scalarBuffer);
    if (rectBuffer) RemoteArbCall(proc, free, rectBuffer);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
    return gEagleRuntimeCache.lastMainDispatchSucceeded ? result : 0;
}
#endif

// Only the isolated iOS 16 Island candidate opts into the synchronous,
// ABI-correct NSInvocation bridge. Other iOS 16 features keep their existing
// transport; the iOS 17/18/26 renderer paths are unchanged.
static __thread bool gEagleIOS16IslandRendererActive = false;
static __thread bool gEagleIOS16DockRendererActive = false;

static bool eagle_island_main_invocation(void) {
    return rc_runtime_ios_major_version() >= 17 ||
        (rc_runtime_is_ios16() &&
         (gEagleIOS16IslandRendererActive ||
          gEagleIOS16DockRendererActive));
}

static uint64_t eagle_island_ui_msg(RemoteCall *proc,
                                    uint64_t object,
                                    const char *selectorName,
                                    uint64_t a0,
                                    uint64_t a1,
                                    uint64_t a2,
                                    uint64_t a3) {
    if (eagle_island_main_invocation()) {
        return eagle_main_msg(proc, object, selectorName, a0, a1, a2, a3);
    }
    return eagle_safe_remote_msg(proc, object, selectorName, a0, a1, a2, a3);
}

static bool eagle_island_ui_responds(RemoteCall *proc,
                                     uint64_t object,
                                     const char *selectorName) {
    if (eagle_island_main_invocation()) {
        return eagle_main_responds(proc, object, selectorName);
    }
    return eagle_remote_responds(proc, object, selectorName);
}

static uint64_t eagle_remote_object_ivar(RemoteCall *proc,
                                         uint64_t object,
                                         uint64_t objectClass,
                                         const char *name) {
    if (!proc || !object || !objectClass || !name) return 0;
    uint64_t remoteName = remote_alloc_str(proc, name);
    if (!remoteName) return 0;
    uint64_t ivar = RemoteArbCall(proc, class_getInstanceVariable, objectClass, remoteName);
    if (!proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, remoteName);
    if (!ivar) return 0;
    return RemoteArbCall(proc, object_getIvar, object, ivar);
}

static bool eagle_is_aperture_controller(RemoteCall *proc,
                                         uint64_t object,
                                         uint64_t primaryClass,
                                         uint64_t curtainClass) {
    if (!object) return false;
    uint64_t isKind = remote_sel(proc, "isKindOfClass:");
    return (primaryClass && remote_msg(proc, object, isKind, primaryClass, 0, 0, 0)) ||
        (curtainClass && remote_msg(proc, object, isKind, curtainClass, 0, 0, 0));
}

static uint64_t eagle_find_aperture_controller(RemoteCall *proc) {
    uint64_t primaryClass = remote_getClass(proc, "SBSystemApertureViewController");
    uint64_t curtainClass = remote_getClass(proc, "SBSystemApertureCurtainViewController");
    if (!primaryClass && !curtainClass) return 0;

    static const char *ownerClassNames[] = {
        "SBSystemApertureController",
        "SBSystemApertureManager",
    };
    static const char *controllerSelectors[] = {
        "systemApertureViewController",
        "activeViewController",
        "mainViewController",
        "viewController",
    };
    for (size_t ownerIndex = 0;
         ownerIndex < sizeof(ownerClassNames) / sizeof(ownerClassNames[0]);
         ownerIndex++) {
        uint64_t ownerClass = remote_getClass(proc, ownerClassNames[ownerIndex]);
        uint64_t owner = eagle_safe_remote_msg(proc, ownerClass, "sharedInstance", 0, 0, 0, 0);
        if (!owner) owner = eagle_safe_remote_msg(proc, ownerClass, "sharedController", 0, 0, 0, 0);
        for (size_t selectorIndex = 0;
             owner && selectorIndex < sizeof(controllerSelectors) / sizeof(controllerSelectors[0]);
             selectorIndex++) {
            uint64_t controller = eagle_safe_remote_msg(
                proc,
                owner,
                controllerSelectors[selectorIndex],
                0,
                0,
                0,
                0
            );
            if (eagle_is_aperture_controller(
                    proc,
                    controller,
                    primaryClass,
                    curtainClass
                )) {
                return controller;
            }
        }
    }

    uint64_t appClass = remote_getClass(proc, "UIApplication");
    uint64_t app = eagle_safe_remote_msg(proc, appClass, "sharedApplication", 0, 0, 0, 0);
    uint64_t windows = eagle_safe_remote_msg(proc, app, "windows", 0, 0, 0, 0);
    if (!windows ||
        !eagle_remote_responds(proc, windows, "count") ||
        !eagle_remote_responds(proc, windows, "objectAtIndex:")) {
        return 0;
    }

    enum { queueCapacity = 4096 };
    uint64_t queue[queueCapacity];
    int head = 0;
    int tail = 0;
    uint64_t windowCount = remote_msg(proc, windows, remote_sel(proc, "count"), 0, 0, 0, 0);
    if (windowCount > 64) windowCount = 64;
    for (uint64_t index = 0; index < windowCount && tail < queueCapacity; index++) {
        uint64_t window = remote_msg(
            proc,
            windows,
            remote_sel(proc, "objectAtIndex:"),
            index,
            0,
            0,
            0
        );
        if (window) queue[tail++] = window;
    }

    while (head < tail) {
        uint64_t view = queue[head++];
        uint64_t responder = view;
        for (int depth = 0; responder && depth < 8; depth++) {
            if (eagle_is_aperture_controller(
                    proc,
                    responder,
                    primaryClass,
                    curtainClass
                )) {
                return responder;
            }
            responder = eagle_safe_remote_msg(proc, responder, "nextResponder", 0, 0, 0, 0);
        }

        uint64_t subviews = eagle_safe_remote_msg(proc, view, "subviews", 0, 0, 0, 0);
        if (!subviews ||
            !eagle_remote_responds(proc, subviews, "count") ||
            !eagle_remote_responds(proc, subviews, "objectAtIndex:")) {
            continue;
        }
        uint64_t count = remote_msg(proc, subviews, remote_sel(proc, "count"), 0, 0, 0, 0);
        if (count > 256) count = 256;
        for (uint64_t index = 0; index < count && tail < queueCapacity; index++) {
            uint64_t child = remote_msg(
                proc,
                subviews,
                remote_sel(proc, "objectAtIndex:"),
                index,
                0,
                0,
                0
            );
            if (child) queue[tail++] = child;
        }
    }
    return 0;
}

static uint64_t eagle_first_descendant_of_class(RemoteCall *proc,
                                                uint64_t root,
                                                const char *className) {
    uint64_t targetClass = remote_getClass(proc, className);
    if (!root || !targetClass) return 0;
    uint64_t result = 0;
    return eagle_collect_remote_views(proc, root, targetClass, &result, 1) > 0
        ? result
        : 0;
}

static EagleIslandViews eagle_find_island_views(RemoteCall *proc, uint64_t controller) {
    EagleIslandViews result = {0};
    if (!controller) return result;

    uint64_t controllerClass = RemoteArbCall(proc, object_getClass, controller);
    uint64_t controllerView = eagle_safe_remote_msg(proc, controller, "view", 0, 0, 0, 0);
    uint64_t parent = eagle_safe_remote_msg(
        proc,
        controller,
        "containerBackgroundParent",
        0,
        0,
        0,
        0
    );
    if (!parent) {
        parent = eagle_safe_remote_msg(
            proc,
            controller,
            "_containerBackgroundParent",
            0,
            0,
            0,
            0
        );
    }
    if (!parent) {
        parent = eagle_remote_object_ivar(
            proc,
            controller,
            controllerClass,
            "_containerBackgroundParent"
        );
    }

    if (parent) {
        uint64_t subviews = eagle_safe_remote_msg(proc, parent, "subviews", 0, 0, 0, 0);
        if (subviews &&
            eagle_remote_responds(proc, subviews, "count") &&
            eagle_remote_responds(proc, subviews, "objectAtIndex:")) {
            uint64_t count = remote_msg(proc, subviews, remote_sel(proc, "count"), 0, 0, 0, 0);
            if (count > 1) {
                uint64_t branch = remote_msg(
                    proc,
                    subviews,
                    remote_sel(proc, "objectAtIndex:"),
                    1,
                    0,
                    0,
                    0
                );
                uint64_t branchSubviews = eagle_safe_remote_msg(
                    proc,
                    branch,
                    "subviews",
                    0,
                    0,
                    0,
                    0
                );
                if (branchSubviews &&
                    eagle_remote_responds(proc, branchSubviews, "count") &&
                    eagle_remote_responds(proc, branchSubviews, "firstObject")) {
                    uint64_t innerCount = remote_msg(
                        proc,
                        branchSubviews,
                        remote_sel(proc, "count"),
                        0,
                        0,
                        0,
                        0
                    );
                    if (innerCount > 0) {
                        result.backgroundView = remote_msg(
                            proc,
                            branchSubviews,
                            remote_sel(proc, "firstObject"),
                            0,
                            0,
                            0,
                            0
                        );
                    }
                }
            }
        }
    }

    if (!result.backgroundView) {
        static const char *backgroundClassNames[] = {
            "_SBSystemApertureBackgroundView",
            "SBSystemApertureBackgroundView",
            "_SBSystemApertureContainerView",
            "SBSystemApertureContainerView",
        };
        for (size_t index = 0;
             index < sizeof(backgroundClassNames) / sizeof(backgroundClassNames[0]);
             index++) {
            result.backgroundView = eagle_first_descendant_of_class(
                proc,
                controllerView,
                backgroundClassNames[index]
            );
            if (result.backgroundView) break;
        }
    }
    return result;
}

static uint64_t eagle_springboard_windows(RemoteCall *proc);
static uint64_t eagle_visible_aperture_window(RemoteCall *proc);
static int eagle_retain_visible_aperture_windows(RemoteCall *proc,
                                                  uint64_t *output,
                                                  int capacity);

// Aura Apply must never hold SpringBoard's main thread while walking a mutable
// hierarchy. The previous bounded BFS still performed hundreds of remote
// Objective-C calls inside one synchronous main-thread transaction; on device
// that transaction exceeded the watchdog interval and caused a respring. The
// native route is now deliberately selector-only and has a fixed call budget.
static bool eagle_is_exact_remote_class(RemoteCall *proc,
                                        uint64_t object,
                                        const char *const *classNames,
                                        size_t classCount) {
    if (!proc || !object || !classNames) return false;
    for (size_t index = 0; index < classCount; index++) {
        uint64_t cls = eagle_cached_class(proc, classNames[index]);
        if (cls && eagle_main_msg(
                proc, object, "isKindOfClass:", cls, 0, 0, 0)) return true;
    }
    return false;
}

// Return a +1 controller only when it belongs to the exact, live System
// Aperture window. The queue owns every pointer it carries, which prevents a
// SpringBoard transition from turning a +0 childViewControllers result into a
// stale object between remote calls. This is a controller-only search: it
// never walks subviews, nextResponder, recursiveDescription or unrelated
// windows.
static uint64_t eagle_retain_aperture_controller_candidate(
    RemoteCall *proc,
    uint64_t candidate,
    uint64_t apertureWindow,
    const char *const *classNames,
    size_t classCount
) {
    if (!proc || !candidate || !apertureWindow || !classNames ||
        !proc.healthy) return 0;
    uint64_t retained = eagle_main_msg(
        proc, candidate, "retain", 0, 0, 0, 0);
    if (!retained || !proc.healthy || proc.lastCallTimedOut) return 0;
    bool matches = eagle_is_exact_remote_class(
        proc, retained, classNames, classCount);
    uint64_t view = matches
        ? eagle_main_msg(proc, retained, "view", 0, 0, 0, 0)
        : 0;
    uint64_t window = view
        ? eagle_main_msg(proc, view, "window", 0, 0, 0, 0)
        : 0;
    if (matches && view && window == apertureWindow && proc.healthy &&
        !proc.lastCallTimedOut) return retained;
    if (proc.healthy && !proc.lastCallTimedOut) {
        eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
    }
    return 0;
}

static uint64_t eagle_retain_aperture_controller_from_window(
    RemoteCall *proc,
    uint64_t apertureWindow,
    const char *const *classNames,
    size_t classCount,
    int *visitedOut
) {
    if (visitedOut) *visitedOut = 0;
    if (!proc || !apertureWindow || !classNames || classCount == 0 ||
        !proc.healthy) return 0;

    // iOS 18.6 can wrap SBSystemApertureViewController in one or two UIKit
    // containment controllers. Keep the graph deliberately tiny and retain
    // every queued object. A normal device visits 1-4 controllers; the hard
    // limits make malformed containment data a clean capability miss.
    enum { controllerCapacity = 12, maximumDepth = 2 };
    uint64_t queue[controllerCapacity] = {0};
    uint8_t depths[controllerCapacity] = {0};
    int head = 0;
    int tail = 0;
    uint64_t root = eagle_main_msg(
        proc, apertureWindow, "rootViewController", 0, 0, 0, 0);
    uint64_t retainedRoot = root
        ? eagle_main_msg(proc, root, "retain", 0, 0, 0, 0)
        : 0;
    if (retainedRoot) queue[tail++] = retainedRoot;

    uint64_t result = 0;
    while (head < tail && proc.healthy && !proc.lastCallTimedOut &&
           !gEagleRuntimeCache.budgetExceeded) {
        uint64_t controller = queue[head];
        uint8_t depth = depths[head++];
        if (visitedOut) (*visitedOut)++;

        if (eagle_is_exact_remote_class(
                proc, controller, classNames, classCount)) {
            uint64_t view = eagle_main_msg(
                proc, controller, "view", 0, 0, 0, 0);
            uint64_t window = view
                ? eagle_main_msg(proc, view, "window", 0, 0, 0, 0)
                : 0;
            if (view && window == apertureWindow) {
                result = controller;
                queue[head - 1] = 0;
                break;
            }
        }

        if (depth < maximumDepth) {
            uint64_t children = eagle_main_msg(
                proc, controller, "childViewControllers", 0, 0, 0, 0);
            uint64_t childCount = children
                ? eagle_main_msg(proc, children, "count", 0, 0, 0, 0)
                : 0;
            if (childCount > 4) childCount = 4;
            for (uint64_t index = 0;
                 index < childCount && tail < controllerCapacity;
                 index++) {
                uint64_t child = eagle_main_msg(
                    proc, children, "objectAtIndex:", index, 0, 0, 0);
                bool duplicate = child == controller;
                for (int queued = head;
                     child && !duplicate && queued < tail;
                     queued++) {
                    duplicate = queue[queued] == child;
                }
                uint64_t retained = child && !duplicate
                    ? eagle_main_msg(proc, child, "retain", 0, 0, 0, 0)
                    : 0;
                if (retained) {
                    queue[tail] = retained;
                    depths[tail++] = depth + 1;
                }
            }

            if (tail < controllerCapacity) {
                uint64_t presented = eagle_main_msg(
                    proc,
                    controller,
                    "presentedViewController",
                    0,
                    0,
                    0,
                    0
                );
                bool duplicate = presented == controller;
                for (int queued = head;
                     presented && !duplicate && queued < tail;
                     queued++) {
                    duplicate = queue[queued] == presented;
                }
                uint64_t retained = presented && !duplicate
                    ? eagle_main_msg(proc, presented, "retain", 0, 0, 0, 0)
                    : 0;
                if (retained) {
                    queue[tail] = retained;
                    depths[tail++] = depth + 1;
                }
            }
        }
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        queue[head - 1] = 0;
    }

    // Release queued siblings whether discovery succeeded or failed. The
    // matched controller remains retained for the caller.
    for (int index = 0; index < tail; index++) {
        if (queue[index] && queue[index] != result && proc.healthy &&
            !proc.lastCallTimedOut) {
            eagle_main_msg(proc, queue[index], "release", 0, 0, 0, 0);
        }
    }
    return result;
}

static uint64_t eagle_ios18_aperture_controller(RemoteCall *proc,
                                                 uint64_t apertureWindow) {
    if (!proc || !proc.creatingExtraThread || !apertureWindow) return 0;
    static const char *controllerClassNames[] = {
        "SBSystemApertureViewController",
        "_SBSystemApertureViewController",
    };
    bool primaryClassAvailable = eagle_cached_class(
        proc, controllerClassNames[0]) != 0;
    bool privateClassAvailable = eagle_cached_class(
        proc, controllerClassNames[1]) != 0;

    int visited = 0;
    uint64_t retained = eagle_retain_aperture_controller_from_window(
        proc,
        apertureWindow,
        controllerClassNames,
        sizeof(controllerClassNames) / sizeof(controllerClassNames[0]),
        &visited
    );
    if (retained) {
        eagle_island_trace(
            "native.discovery",
            "controller=ready route=aperture-controller-tree visited=%d",
            visited
        );
        return retained;
    }

    eagle_island_trace(
        "native.discovery",
        "controller=missing route=aperture-controller-tree visited=%d publicClass=%d privateClass=%d healthy=%d budget=%d ownerProbe=skipped",
        visited,
        primaryClassAvailable,
        privateClassAvailable,
        proc.healthy,
        gEagleRuntimeCache.budgetExceeded
    );
    return 0;
}

// Returned surface carries one retain. eagle_set_island_aura releases it in
// its existing @finally block.
static uint64_t eagle_ios18_adaptive_surface(RemoteCall *proc,
                                             uint64_t apertureWindow,
                                             bool allowGenericFixedRole,
                                             bool *controllerFoundOut) {
    if (controllerFoundOut) *controllerFoundOut = false;
    uint64_t controller = eagle_ios18_aperture_controller(
        proc, apertureWindow);
    if (!controller) return 0;
    if (controllerFoundOut) *controllerFoundOut = true;

    uint64_t parent = eagle_main_msg(
        proc, controller, "containerBackgroundParent", 0, 0, 0, 0);
    if (!parent) parent = eagle_main_msg(
        proc, controller, "_containerBackgroundParent", 0, 0, 0, 0);
    if (!parent) {
        // iOS 18.6.2 exposes this relationship as a concrete ivar on the
        // verified controller rather than as an Objective-C accessor. Resolve
        // exactly one named ivar; never enumerate ivars or interpret arbitrary
        // remote strings/pointers.
        uint64_t controllerClass = RemoteArbCall(
            proc, object_getClass, controller);
        parent = eagle_remote_object_ivar(
            proc,
            controller,
            controllerClass,
            "_containerBackgroundParent"
        );
        if (parent) {
            eagle_island_trace(
                "native.discovery", "backgroundParent=ready route=exact-ivar");
        }
    }
    if (!parent) {
        eagle_island_trace(
            "native.discovery", "surface=missing reason=no-background-parent");
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        return 0;
    }
    uint64_t retainedParent = eagle_main_msg(
        proc, parent, "retain", 0, 0, 0, 0);
    if (!retainedParent || !proc.healthy || proc.lastCallTimedOut) {
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        return 0;
    }
    parent = retainedParent;

    uint64_t controllerView = eagle_main_msg(
        proc, controller, "view", 0, 0, 0, 0);
    uint64_t parentWindow = eagle_main_msg(
        proc, parent, "window", 0, 0, 0, 0);
    bool parentOwned = controllerView && parentWindow == apertureWindow &&
        (parent == controllerView || eagle_main_msg(
            proc,
            parent,
            "isDescendantOfView:",
            controllerView,
            0,
            0,
            0
        ) != 0);
    if (!parentOwned) {
        eagle_island_trace(
            "native.discovery",
            "surface=missing reason=background-parent-ownership");
        eagle_main_msg(proc, parent, "release", 0, 0, 0, 0);
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        return 0;
    }

    static const char *contentClassNames[] = {
        "_SBSystemApertureContainerViewContentView",
        "SBSystemApertureContainerViewContentView",
        "_SBSystemApertureBackgroundView",
        "SBSystemApertureBackgroundView",
    };
    uint64_t candidate = 0;
    static const char *directSelectors[] = {
        "contentView",
        "backgroundView",
        "_backgroundView",
    };
    for (size_t index = 0;
        index < sizeof(directSelectors) / sizeof(directSelectors[0]) && !candidate;
         index++) {
        uint64_t direct = eagle_main_msg(
            proc, parent, directSelectors[index], 0, 0, 0, 0);
        uint64_t retained = direct
            ? eagle_main_msg(proc, direct, "retain", 0, 0, 0, 0)
            : 0;
        if (retained && eagle_is_exact_remote_class(
                proc,
                retained,
                contentClassNames,
                sizeof(contentClassNames) / sizeof(contentClassNames[0]))) {
            candidate = retained;
        } else if (retained && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
    }

    // Known fixed SpringBoard path. This is not a traversal: at most two array
    // reads are performed and every final object must match an exact class.
    if (!candidate) {
        uint64_t borrowedParentSubviews = eagle_main_msg(
            proc, parent, "subviews", 0, 0, 0, 0);
        uint64_t parentSubviews = borrowedParentSubviews
            ? eagle_main_msg(
                proc, borrowedParentSubviews, "retain", 0, 0, 0, 0)
            : 0;
        EagleRemoteRetainScope parentSubviewsScope
            __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc,
                .object = parentSubviews,
            };
        (void)parentSubviewsScope;
        uint64_t parentCount = eagle_main_msg(
            proc, parentSubviews, "count", 0, 0, 0, 0);
        if (parentCount > 1) {
            uint64_t borrowedBranch = eagle_main_msg(
                proc, parentSubviews, "objectAtIndex:", 1, 0, 0, 0);
            uint64_t branch = borrowedBranch
                ? eagle_main_msg(
                    proc, borrowedBranch, "retain", 0, 0, 0, 0)
                : 0;
            EagleRemoteRetainScope branchScope
                __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                    .proc = proc,
                    .object = branch,
                };
            (void)branchScope;
            uint64_t borrowedBranchSubviews = eagle_main_msg(
                proc, branch, "subviews", 0, 0, 0, 0);
            uint64_t branchSubviews = borrowedBranchSubviews
                ? eagle_main_msg(
                    proc, borrowedBranchSubviews, "retain", 0, 0, 0, 0)
                : 0;
            EagleRemoteRetainScope branchSubviewsScope
                __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                    .proc = proc,
                    .object = branchSubviews,
                };
            (void)branchSubviewsScope;
            uint64_t branchSubviewCount = branchSubviews
                ? eagle_main_msg(
                    proc, branchSubviews, "count", 0, 0, 0, 0)
                : 0;
            uint64_t fixed = eagle_main_msg(
                proc, branchSubviews, "firstObject", 0, 0, 0, 0);
            uint64_t retained = fixed
                ? eagle_main_msg(proc, fixed, "retain", 0, 0, 0, 0)
                : 0;
            bool knownClass = retained && eagle_is_exact_remote_class(
                    proc,
                    retained,
                    contentClassNames,
                    sizeof(contentClassNames) /
                        sizeof(contentClassNames[0]));
            bool exactGenericRole = false;
            if (retained && !knownClass && allowGenericFixedRole) {
                uint64_t actualClass = RemoteArbCall(
                    proc, object_getClass, retained);
                uint64_t uiViewClass = eagle_cached_class(proc, "UIView");
                bool branchSuperviewRead = false;
                uint64_t branchSuperview = eagle_main_read(
                    proc,
                    branch,
                    "superview",
                    0,
                    0,
                    0,
                    0,
                    &branchSuperviewRead
                );
                bool surfaceSuperviewRead = false;
                uint64_t surfaceSuperview = eagle_main_read(
                    proc,
                    retained,
                    "superview",
                    0,
                    0,
                    0,
                    0,
                    &surfaceSuperviewRead
                );
                uint64_t surfaceWindow = eagle_main_msg(
                    proc, retained, "window", 0, 0, 0, 0);
                bool descendant = eagle_main_msg(
                    proc,
                    retained,
                    "isDescendantOfView:",
                    parent,
                    0,
                    0,
                    0
                ) != 0;
                bool hidden = eagle_main_msg(
                    proc, retained, "isHidden", 0, 0, 0, 0) != 0;
                bool interactive = eagle_main_msg(
                    proc,
                    retained,
                    "isUserInteractionEnabled",
                    0,
                    0,
                    0,
                    0
                ) != 0;
                uint64_t childViews = eagle_main_msg(
                    proc, retained, "subviews", 0, 0, 0, 0);
                uint64_t childCount = childViews
                    ? eagle_main_msg(
                        proc, childViews, "count", 0, 0, 0, 0)
                    : UINT64_MAX;
                // A subsequent Apply/Restore may find Eagle's own verified
                // background decoration here. Do not mistake it for activity
                // content, or broaden this role to arbitrary nonempty views.
                bool onlyEagleBackground = false;
                if (childCount == 1) {
                    uint64_t child = eagle_main_msg(
                        proc, childViews, "firstObject", 0, 0, 0, 0);
                    uint64_t tag = eagle_main_msg(proc, child, "tag", 0, 0, 0, 0);
                    uint64_t childClass = child ? RemoteArbCall(proc, object_getClass, child) : 0;
                    uint64_t childLayer = eagle_main_msg(proc, child, "layer", 0, 0, 0, 0);
                    CGFloat zPosition = 0;
                    uint64_t childResizeMask = eagle_main_msg(
                        proc, child, "autoresizingMask", 0, 0, 0, 0);
                    onlyEagleBackground = childClass == uiViewClass &&
                        tag == (uint64_t)kEagleIslandAuraTag &&
                        !eagle_main_msg(proc, child, "isUserInteractionEnabled", 0, 0, 0, 0) &&
                        (childResizeMask == (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight) ||
                         childResizeMask == (UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin)) &&
                        childLayer && eagle_main_get_struct(proc, childLayer, "zPosition",
                            &zPosition, sizeof(zPosition)) && zPosition == -1.0;
                }
                CGRect bounds = CGRectZero;
                bool boundsRead = eagle_main_get_struct(
                    proc, retained, "bounds", &bounds, sizeof(bounds));
                bool localizedBounds = boundsRead &&
                    bounds.size.width >= 80.0 &&
                    bounds.size.width <= 500.0 &&
                    bounds.size.height >= 20.0 &&
                    bounds.size.height <= 400.0;
                exactGenericRole = actualClass == uiViewClass &&
                    branchSuperviewRead && branchSuperview == parent &&
                    surfaceSuperviewRead && surfaceSuperview == branch &&
                    surfaceWindow == apertureWindow && descendant && !hidden &&
                    // Index zero must actually be behind later content. A
                    // lone generic UIView could itself be the activity host.
                    branchSubviewCount > 1 && !interactive &&
                    (childCount == 0 || onlyEagleBackground) && localizedBounds &&
                    proc.healthy && !proc.lastCallTimedOut;
                eagle_island_trace(
                    "native.discovery",
                    "fixedGeneric=%d branch=%d surface=%d window=%d descendant=%d hidden=%d interactive=%d siblings=%llu children=%llu bounds=%d %.1fx%.1f",
                    exactGenericRole,
                    branchSuperviewRead && branchSuperview == parent,
                    surfaceSuperviewRead && surfaceSuperview == branch,
                    surfaceWindow == apertureWindow,
                    descendant,
                    hidden,
                    interactive,
                    branchSubviewCount,
                    childCount,
                    localizedBounds,
                    bounds.size.width,
                    bounds.size.height
                );
            }
            if (retained && (knownClass || exactGenericRole)) {
                candidate = retained;
            } else if (retained && proc.healthy && !proc.lastCallTimedOut) {
                eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
            }
        }
    }

    uint64_t window = candidate
        ? eagle_main_msg(proc, candidate, "window", 0, 0, 0, 0)
        : 0;
    bool hidden = candidate && eagle_main_msg(
        proc, candidate, "isHidden", 0, 0, 0, 0);
    bool owned = candidate && (candidate == controllerView || eagle_main_msg(
        proc,
        candidate,
        "isDescendantOfView:",
        controllerView,
        0,
        0,
        0
    ) != 0);
    if (!candidate || window != apertureWindow || hidden || !owned) {
        eagle_island_trace(
            "native.discovery",
            "surface=missing route=fixed-path candidate=%d windowMatch=%d hidden=%d owned=%d",
            candidate != 0,
            window == apertureWindow,
            hidden,
            owned
        );
        if (candidate && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, candidate, "release", 0, 0, 0, 0);
        }
        eagle_main_msg(proc, parent, "release", 0, 0, 0, 0);
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        return 0;
    }
    eagle_main_msg(proc, parent, "release", 0, 0, 0, 0);
    eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
    eagle_island_trace(
        "native.discovery",
        "surface=ready route=owned-fixed-path windowMatch=1");
    return candidate;
}

// Explicit Island inspection: no preference, native setter or decoration writes.
// Status 0 means the bounded read completed (including missing targets), 1 is a
// partial inspection; negative values mean invalid input, unsupported OS,
// unhealthy channel or an exception. Observations never enable a visual mode.
typedef struct {
    __unsafe_unretained RemoteCall *proc;
    int visits, targets, verifiedTargets, held, peakHeld, released, cleanupUnverified, windowIndex;
    bool budgetStop, limitStop, readStop, lastObjectRead;
} EagleCutoutProbe;

typedef struct {
    EagleCutoutProbe *probe;
    uint64_t object;
} EagleCutoutProbeOwner;

static bool eagle_cutout_probe_ready(EagleCutoutProbe *probe) {
    if (!probe || probe->readStop || !probe->proc.healthy || probe->proc.lastCallTimedOut) return false;
    if (gEagleRuntimeCache.budgetExceeded ||
        gEagleRuntimeCache.mainCallCount >= kEagleMainCallLimit) {
        probe->budgetStop = true;
        return false;
    }
    return true;
}

static void eagle_cutout_probe_limit(EagleCutoutProbe *probe, const char *reason,
    uint64_t observed, uint64_t cap, int windowIndex, int depth) {
    probe->limitStop = true;
    eagle_island_trace("cutout.inspect.limit",
        "inspectionOnly=1 windowIndex=%d reason=%s observed=%llu cap=%llu depth=%d",
        windowIndex, reason, (unsigned long long)observed,
        (unsigned long long)cap, depth);
}

static EagleCutoutProbeOwner eagle_cutout_probe_own(
    EagleCutoutProbe *probe, uint64_t object, bool alreadyOwned
) {
    if (object && !alreadyOwned) {
        object = probe->proc.healthy && !probe->proc.lastCallTimedOut
            ? RemoteArbCall(probe->proc, objc_retain, object) : 0;
    }
    if (object) {
        probe->held++;
        if (probe->held > probe->peakHeld) probe->peakHeld = probe->held;
    }
    return (EagleCutoutProbeOwner){probe, object};
}

static void eagle_cutout_probe_drop(EagleCutoutProbeOwner *owner) {
    if (!owner || !owner->object) return;
    EagleCutoutProbe *probe = owner->probe;
    uint64_t object = owner->object;
    owner->object = 0;
    if (probe->proc.healthy && !probe->proc.lastCallTimedOut) {
        RemoteArbCall(probe->proc, objc_release, object);
        if (probe->proc.healthy && !probe->proc.lastCallTimedOut) probe->released++;
        else probe->cleanupUnverified++;
    } else probe->cleanupUnverified++;
    probe->held--;
}

static uint64_t eagle_cutout_probe_read(EagleCutoutProbe *probe, uint64_t object,
                                       const char *selector, uint64_t argument,
                                       bool *readOut) {
    if (readOut) *readOut = false;
    if (!object || !eagle_cutout_probe_ready(probe)) return 0;
    bool read = false;
    uint64_t value = eagle_main_read(probe->proc, object, selector,
                                     argument, 0, 0, 0, &read);
    read = read && gEagleRuntimeCache.lastMainReturnReadSucceeded;
    if (readOut) *readOut = read;
    if (gEagleRuntimeCache.budgetExceeded) probe->budgetStop = true;
    else if (!read && probe->proc.healthy && !probe->proc.lastCallTimedOut) probe->readStop = true;
    return read ? value : 0;
}

static bool eagle_cutout_probe_responds(EagleCutoutProbe *probe, uint64_t object,
                                       const char *selector) {
    bool read = false;
    return eagle_cutout_probe_read(probe, object, "respondsToSelector:",
        eagle_cached_sel(probe->proc, selector), &read) != 0 && read;
}

// NSInvocationOperation retains its object result across call-local pools.
// start is synchronous on MAIN; no queue, waiting operation or native mutation
// is introduced. Copy the retained array on MAIN before dropping the operation.
static uint64_t eagle_cutout_probe_object(EagleCutoutProbe *probe, uint64_t object,
                                         const char *selector, bool copyArray) {
    probe->lastObjectRead = false;
    if (!object || !eagle_cutout_probe_ready(probe)) return 0;
    uint64_t cls = eagle_cached_class(probe->proc, "NSInvocationOperation");
    uint64_t allocation = cls ? remote_msg(probe->proc, cls,
        eagle_cached_sel(probe->proc, "alloc"), 0, 0, 0, 0) : 0;
    uint64_t operation = allocation ? remote_msg(probe->proc, allocation,
        eagle_cached_sel(probe->proc, "initWithTarget:selector:object:"), object,
        eagle_cached_sel(probe->proc, selector), 0, 0) : 0;
    EagleCutoutProbeOwner operationOwner
        __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, operation, true);
    if (!operation || !eagle_cutout_probe_ready(probe)) {
        if (!operation && probe->proc.healthy && !probe->proc.lastCallTimedOut) probe->readStop = true;
        return 0;
    }
    if (!eagle_main_send(probe->proc, operation, "start", 0, 0, 0, 0)) {
        if (gEagleRuntimeCache.budgetExceeded) probe->budgetStop = true;
        else if (probe->proc.healthy && !probe->proc.lastCallTimedOut) probe->readStop = true;
        return 0;
    }
    uint64_t result = remote_msg(probe->proc, operation,
        eagle_cached_sel(probe->proc, "result"), 0, 0, 0, 0);
    if (!probe->proc.healthy || probe->proc.lastCallTimedOut) return 0;
    probe->lastObjectRead = true;
    if (!result) return 0;
    if (!copyArray) {
        uint64_t retained = RemoteArbCall(probe->proc, objc_retain, result);
        probe->lastObjectRead = retained && probe->proc.healthy && !probe->proc.lastCallTimedOut;
        if (!probe->lastObjectRead && probe->proc.healthy && !probe->proc.lastCallTimedOut)
            probe->readStop = true;
        return retained;
    }
    bool read = false;
    uint64_t copy = eagle_cutout_probe_read(probe, result, "copy", 0, &read);
    probe->lastObjectRead = read;
    // A failed return receipt cannot prove whether copy produced an owner.
    if (!read && !probe->budgetStop) probe->cleanupUnverified++;
    return read ? copy : 0;
}

typedef struct {
    bool present, returnKnown, arg2Known;
    uint64_t nargs;
    char returnKind, arg2Kind;
    size_t returnBytes, arg2Bytes;
} EagleCutoutProbeMethod;

// Only a runtime encoding's first byte is classified. Qualifiers, pointers,
// aggregates and forwarded/missing methods remain unknown, never guessed.
// The byte count is the current compiler ABI's size for the recognized type.
static char eagle_cutout_probe_type_kind(EagleCutoutProbe *probe, uint64_t encoding,
                                         size_t *sizeOut) {
    *sizeOut = 0;
    if (!encoding || !eagle_cutout_probe_ready(probe)) return '?';
    const struct { char code; size_t bytes; } types[] = {
        {@encode(id)[0], sizeof(id)}, {@encode(void)[0], 0},
        {@encode(BOOL)[0], sizeof(BOOL)},
        {@encode(char)[0], sizeof(char)}, {@encode(unsigned char)[0], sizeof(unsigned char)},
        {@encode(short)[0], sizeof(short)}, {@encode(unsigned short)[0], sizeof(unsigned short)},
        {@encode(int)[0], sizeof(int)}, {@encode(unsigned int)[0], sizeof(unsigned int)},
        {@encode(long)[0], sizeof(long)}, {@encode(unsigned long)[0], sizeof(unsigned long)},
        {@encode(long long)[0], sizeof(long long)}, {@encode(unsigned long long)[0], sizeof(unsigned long long)},
        {@encode(float)[0], sizeof(float)}, {@encode(double)[0], sizeof(double)},
    };
    for (size_t i = 0; i < sizeof(types) / sizeof(types[0]) && eagle_cutout_probe_ready(probe); i++) {
        uint64_t match = RemoteArbCall(probe->proc, memchr, encoding, types[i].code, 1);
        if (!probe->proc.healthy || probe->proc.lastCallTimedOut) return '?';
        if (match == encoding) { *sizeOut = types[i].bytes; return types[i].code; }
    }
    return '?';
}

static EagleCutoutProbeMethod eagle_cutout_probe_method(EagleCutoutProbe *probe,
                                                        uint64_t object, const char *selector) {
    EagleCutoutProbeMethod result = {.returnKind = '?', .arg2Kind = '?'};
    if (!object || !selector || !eagle_cutout_probe_ready(probe)) return result;
    uint64_t cls = RemoteArbCall(probe->proc, object_getClass, object);
    uint64_t method = cls && eagle_cutout_probe_ready(probe)
        ? RemoteArbCall(probe->proc, class_getInstanceMethod, cls, eagle_cached_sel(probe->proc, selector)) : 0;
    if (!method || !eagle_cutout_probe_ready(probe)) return result;
    result.present = true;
    result.nargs = RemoteArbCall(probe->proc, method_getNumberOfArguments, method);
    uint64_t encoding = 0;
    @try {
        if (!eagle_cutout_probe_ready(probe)) return result;
        encoding = RemoteArbCall(probe->proc, method_copyReturnType, method);
        result.returnKind = eagle_cutout_probe_type_kind(probe, encoding, &result.returnBytes);
        result.returnKnown = result.returnKind != '?';
    } @finally {
        if (encoding) {
            if (probe->proc.healthy && !probe->proc.lastCallTimedOut)
                RemoteArbCall(probe->proc, free, encoding);
            else probe->cleanupUnverified++;
        }
    }
    if (result.nargs <= 2 || !eagle_cutout_probe_ready(probe)) return result;
    encoding = 0;
    @try {
        encoding = RemoteArbCall(probe->proc, method_copyArgumentType, method, 2);
        result.arg2Kind = eagle_cutout_probe_type_kind(probe, encoding, &result.arg2Bytes);
        result.arg2Known = result.arg2Kind != '?';
    } @finally {
        if (encoding) {
            if (probe->proc.healthy && !probe->proc.lastCallTimedOut)
                RemoteArbCall(probe->proc, free, encoding);
            else probe->cleanupUnverified++;
        }
    }
    return result;
}

static bool eagle_cutout_probe_object_getter(EagleCutoutProbeMethod method) {
    return method.present && method.returnKnown && method.returnKind == @encode(id)[0] &&
        method.returnBytes == sizeof(id) && method.returnBytes == 8 && method.nargs == 2;
}

enum { kEagleCutoutStringLimit = 64, kEagleCutoutStringJSONCapacity = 64 * 6 + 3 };
typedef struct {
    bool present, isString, copied, copyContract, read, tooLong, invalidUnicode, lengthChanged;
    uint64_t preflightLength, length;
    char json[kEagleCutoutStringJSONCapacity];
} EagleCutoutProbeString;

// Consumes raw's +1 on every exit. Raw and copy are TWO ownership rights even
// when NSString's immutable copy is the same pointer. The additional fixed
// peak is two owners (conservative total9 versus the prior total7), with no
// runtime owner-count gate hidden by the diagnostic counters.
static EagleCutoutProbeString eagle_cutout_probe_string_snapshot(EagleCutoutProbe *probe,
                                                                  uint64_t raw) {
    EagleCutoutProbeString result = {.present = raw != 0};
    memcpy(result.json, "null", 5);
    EagleCutoutProbeOwner rawOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, raw, true);
    if (!raw || !eagle_cutout_probe_ready(probe)) return result;
    uint64_t stringClass = eagle_cached_class(probe->proc, "NSString");
    bool read = false;
    result.isString = stringClass && eagle_cutout_probe_read(
        probe, raw, "isKindOfClass:", stringClass, &read) != 0 && read;
    if (!result.isString || !eagle_cutout_probe_ready(probe)) return result;
    // Reject an already-long string before requesting a Foundation copy.
    // A mutable source can still change between messages: recheck the copied
    // length below and discard that result, without claiming an allocation cap.
    result.preflightLength = eagle_cutout_probe_read(probe, raw, "length", 0, &read);
    if (!read || !eagle_cutout_probe_ready(probe)) return result;
    if (result.preflightLength > kEagleCutoutStringLimit) {
        result.tooLong = true;
        return result;
    }
    uint64_t copy = eagle_cutout_probe_read(probe, raw, "copy", 0, &read);
    if (!read && !probe->budgetStop) probe->cleanupUnverified++;
    EagleCutoutProbeOwner copyOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, read ? copy : 0, true);
    result.copied = copyOwner.object != 0;
    if (!result.copied || !eagle_cutout_probe_ready(probe)) return result;
    bool copiedString = eagle_cutout_probe_read(
        probe, copy, "isKindOfClass:", stringClass, &read) != 0 && read;
    if (!copiedString || !eagle_cutout_probe_ready(probe)) return result;
    // NSString/NSCopying supplies the immutable snapshot contract. CF string
    // clusters can report NSMutableString ancestry for immutable values, so
    // ancestry is not a runtime mutability test and must not reject the copy.
    result.copyContract = copiedString;
    int64_t length = (int64_t)RemoteArbCall(probe->proc, CFStringGetLength, copy);
    if (!probe->proc.healthy || probe->proc.lastCallTimedOut || length < 0) return result;
    result.length = (uint64_t)length;
    result.lengthChanged = result.length != result.preflightLength;
    if (length > kEagleCutoutStringLimit) { result.tooLong = true; return result; }
    if (result.lengthChanged) return result;
    uint16_t units[kEagleCutoutStringLimit] = {0};
    for (int64_t i = 0; i < length; i++) {
        if (!eagle_cutout_probe_ready(probe)) return result;
        units[i] = (uint16_t)RemoteArbCall(probe->proc, CFStringGetCharacterAtIndex, copy, i);
        if (!probe->proc.healthy || probe->proc.lastCallTimedOut) return result;
    }
    // Do not emit half a surrogate pair or an invalid Unicode scalar.
    for (int64_t i = 0; i < length; i++) {
        if (units[i] >= 0xD800 && units[i] <= 0xDBFF) {
            if (i + 1 >= length || units[i + 1] < 0xDC00 || units[i + 1] > 0xDFFF) {
                result.invalidUnicode = true; return result;
            }
            i++;
        } else if (units[i] >= 0xDC00 && units[i] <= 0xDFFF) {
            result.invalidUnicode = true; return result;
        }
    }
    size_t offset = 0;
    result.json[offset++] = '"';
    for (int64_t i = 0; i < length; i++) {
        uint16_t ch = units[i];
        if (ch == '"' || ch == '\\') {
            result.json[offset++] = '\\'; result.json[offset++] = (char)ch;
        } else if (ch >= 0x20 && ch <= 0x7E) {
            result.json[offset++] = (char)ch;
        } else {
            snprintf(result.json + offset, sizeof(result.json) - offset, "\\u%04x", (unsigned)ch);
            offset += 6;
        }
    }
    result.json[offset++] = '"'; result.json[offset] = '\0';
    result.read = true;
    return result;
}

static void eagle_cutout_probe_rejected_class(EagleCutoutProbe *probe, uint64_t cls,
                                               int windowIndex, const char *role) {
    if (!cls || !eagle_cutout_probe_ready(probe)) return;
    EagleCutoutProbeMethod method = eagle_cutout_probe_method(probe, cls, "description");
    uint64_t raw = eagle_cutout_probe_object_getter(method)
        ? eagle_cutout_probe_object(probe, cls, "description", false) : 0;
    EagleCutoutProbeString text = eagle_cutout_probe_string_snapshot(probe, raw);
    eagle_island_trace("cutout.inspect.rejectedClass",
        "inspectionOnly=1 windowIndex=%d role=%s classNameRead=%d preUTF16=%llu utf16=%llu lengthChanged=%d tooLong=%d invalidUnicode=%d classJSON=%s",
        windowIndex, role, text.read, (unsigned long long)text.preflightLength,
        (unsigned long long)text.length, text.lengthChanged, text.tooLong, text.invalidUnicode, text.json);
}

static uint64_t eagle_cutout_probe_class(EagleCutoutProbe *probe, uint64_t object,
                                        char name[101]) {
    name[0] = '\0';
    if (!object || !probe->proc.healthy || probe->proc.lastCallTimedOut) return 0;
    uint64_t cls = RemoteArbCall(probe->proc, object_getClass, object);
    uint64_t text = cls ? RemoteArbCall(probe->proc, class_getName, cls) : 0;
    size_t length = text ? RemoteArbCall(probe->proc, strnlen, text, 100) : 0;
    if (length && length <= 100 && probe->proc.healthy &&
        !probe->proc.lastCallTimedOut &&
        [probe->proc remoteRead:text to:name size:length]) {
        name[length] = '\0';
        for (size_t i = 0; i < length; i++) {
            if ((unsigned char)name[i] < 33 || (unsigned char)name[i] > 126) name[i] = '?';
        }
    } else name[0] = '\0';
    return cls;
}

static bool eagle_cutout_probe_named(EagleCutoutProbe *probe, uint64_t cls,
                                     const char *const *names, size_t count) {
    if (!cls) return false;
    for (size_t i = 0; i < count && probe->proc.healthy && !probe->proc.lastCallTimedOut; i++) {
        if (cls == eagle_cached_class(probe->proc, names[i])) return true;
    }
    return false;
}

// Only the three existing, named object roles below are read. No enumeration
// or KVC fallback. The owning controller/view stays retained throughout.
static uint64_t eagle_cutout_probe_ivar(EagleCutoutProbe *probe, uint64_t owner,
                                       uint64_t cls, const char *name) {
    if (!owner || !cls || !eagle_cutout_probe_ready(probe)) return 0;
    uint64_t text = remote_alloc_str(probe->proc, name);
    if (!text) return 0;
    uint64_t result = 0;
    @try {
        if (probe->proc.healthy && !probe->proc.lastCallTimedOut) {
            uint64_t ivar = RemoteArbCall(probe->proc, class_getInstanceVariable, cls, text);
            uint64_t encoding = ivar && probe->proc.healthy && !probe->proc.lastCallTimedOut
                ? RemoteArbCall(probe->proc, ivar_getTypeEncoding, ivar) : 0;
            // Check the runtime's first encoding byte where the metadata lives.
            // This retains the exact object-only rule without copying its
            // bytes into Eagle through the diagnostic-name copy API.
            bool encodingChecked = false;
            bool objectType = false;
            if (encoding && probe->proc.healthy && !probe->proc.lastCallTimedOut) {
                uint64_t match = (uint64_t)(uintptr_t)RemoteArbCall(
                    probe->proc, memchr, encoding, '@', 1);
                encodingChecked = probe->proc.healthy && !probe->proc.lastCallTimedOut;
                objectType = encodingChecked && match == encoding;
            }
            eagle_island_trace("cutout.inspect.ivar",
                "inspectionOnly=1 windowIndex=%d role=%s present=%d encodingPresent=%d encodingChecked=%d objectType=%d",
                probe->windowIndex, name, ivar != 0, encoding != 0, encodingChecked, objectType);
            uint64_t candidate = objectType && probe->proc.healthy && !probe->proc.lastCallTimedOut
                ? RemoteArbCall(probe->proc, object_getIvar, owner, ivar) : 0;
            if (candidate && probe->proc.healthy && !probe->proc.lastCallTimedOut)
                result = RemoteArbCall(probe->proc, objc_retain, candidate);
        }
    } @finally {
        if (!probe->proc.trojanMemIsStackFallback) {
            if (probe->proc.healthy && !probe->proc.lastCallTimedOut)
                RemoteArbCall(probe->proc, free, text);
            else probe->cleanupUnverified++;
        }
    }
    return result;
}

static bool eagle_cutout_probe_view(EagleCutoutProbe *probe, uint64_t view,
                                    uint64_t window, uint64_t ancestor,
                                    int windowIndex, const char *role) {
    if (!view || !eagle_cutout_probe_ready(probe)) return false;
    char name[101]; eagle_cutout_probe_class(probe, view, name);
    bool windowRead = false, parentRead = false, hiddenRead = false, ownedRead = !ancestor;
    uint64_t actualWindow = eagle_cutout_probe_read(probe, view, "window", 0, &windowRead);
    uint64_t parent = eagle_cutout_probe_read(probe, view, "superview", 0, &parentRead);
    bool hidden = eagle_cutout_probe_read(probe, view, "isHidden", 0, &hiddenRead) != 0;
    CGRect bounds = CGRectZero;
    bool boundsRead = eagle_cutout_probe_ready(probe) && eagle_main_get_struct(
        probe->proc, view, "bounds", &bounds, sizeof(bounds));
    if (!boundsRead && !probe->budgetStop && !probe->readStop &&
        probe->proc.healthy && !probe->proc.lastCallTimedOut) {
        if (gEagleRuntimeCache.budgetExceeded) probe->budgetStop = true;
        else probe->readStop = true;
    }
    bool owned = !ancestor || view == ancestor || eagle_cutout_probe_read(
        probe, view, "isDescendantOfView:", ancestor, &ownedRead) != 0;
    bool geometry = boundsRead && isfinite(bounds.origin.x) && isfinite(bounds.origin.y) &&
        isfinite(bounds.size.width) && isfinite(bounds.size.height) &&
        bounds.size.width > 0 && bounds.size.height > 0 &&
        bounds.size.width <= 4096 && bounds.size.height <= 4096;
    bool verified = windowRead && actualWindow == window && parentRead && parent &&
        hiddenRead && geometry && owned && (ownedRead || view == ancestor);
    eagle_island_trace("cutout.inspect.view",
        "inspectionOnly=1 windowIndex=%d role=%s class=%s windowRead=%d windowMatch=%d parentRead=%d parentPresent=%d boundsRead=%d bounds=%.2fx%.2f hiddenRead=%d hidden=%d ownedRead=%d owned=%d verified=%d",
        windowIndex, role, name, windowRead, actualWindow == window, parentRead, parent != 0,
        boundsRead, bounds.size.width, bounds.size.height, hiddenRead, hidden,
        ownedRead, owned, verified);
    return verified;
}

static void eagle_cutout_probe_apis(EagleCutoutProbe *probe, uint64_t view,
                                    int windowIndex, const char *role, bool gainMap) {
    bool colorAPI = eagle_cutout_probe_responds(probe, view, "backgroundColor");
    bool colorRead = false;
    uint64_t color = colorAPI ? eagle_cutout_probe_read(
        probe, view, "backgroundColor", 0, &colorRead) : 0;
    bool colorSetter = eagle_cutout_probe_responds(probe, view, "setBackgroundColor:");
    bool hiddenSetter = eagle_cutout_probe_responds(probe, view, "setHidden:");
    bool renderAPI = false, renderRead = false, renderSetter = false;
    bool renderPresent = false;
    const char *layerRoute = "none";
    EagleCutoutProbeMethod getter = {.returnKind = '?', .arg2Kind = '?'};
    EagleCutoutProbeMethod setter = {.returnKind = '?', .arg2Kind = '?'};
    EagleCutoutProbeString renderText = {0};
    memcpy(renderText.json, "null", 5);
    if (gainMap) {
        const char *layerSelector = eagle_cutout_probe_responds(probe, view, "gainMapLayer")
            ? "gainMapLayer" : "layer";
        layerRoute = layerSelector;
        bool layerRead = false;
        uint64_t layer = eagle_cutout_probe_object(probe, view, layerSelector, false);
        layerRead = probe->lastObjectRead;
        EagleCutoutProbeOwner layerOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
            eagle_cutout_probe_own(probe, layer, true);
        renderAPI = layerRead && layerOwner.object && eagle_cutout_probe_responds(probe, layer, "renderMode");
        renderSetter = layerOwner.object && eagle_cutout_probe_responds(probe, layer, "setRenderMode:");
        getter = eagle_cutout_probe_method(probe, layer, "renderMode");
        setter = eagle_cutout_probe_method(probe, layer, "setRenderMode:");
        if (renderAPI && eagle_cutout_probe_object_getter(getter)) {
            uint64_t raw = eagle_cutout_probe_object(probe, layer, "renderMode", false);
            renderRead = probe->lastObjectRead;
            renderPresent = raw != 0;
            renderText = eagle_cutout_probe_string_snapshot(probe, raw);
        }
    }
    eagle_island_trace("cutout.inspect.api",
        "inspectionOnly=1 windowIndex=%d role=%s colorAPI=%d colorRead=%d colorPresent=%d colorSetter=%d hiddenSetter=%d renderAPI=%d renderRead=%d renderPresent=%d renderSetter=%d",
        windowIndex, role, colorAPI, colorRead, color != 0, colorSetter, hiddenSetter,
        renderAPI, renderRead, renderPresent, renderSetter);
    if (gainMap) {
        eagle_island_trace("cutout.inspect.method",
            "inspectionOnly=1 windowIndex=%d role=%s layerRoute=%s getterPresent=%d getterNargs=%llu getterKind=%c getterBytes=%zu getterKnown=%d setterPresent=%d setterNargs=%llu setterKind=%c setterBytes=%zu setterKnown=%d arg2Kind=%c arg2Bytes=%zu arg2Known=%d",
            windowIndex, role, layerRoute, getter.present, (unsigned long long)getter.nargs,
            getter.returnKind, getter.returnBytes, getter.returnKnown, setter.present,
            (unsigned long long)setter.nargs, setter.returnKind, setter.returnBytes,
            setter.returnKnown, setter.arg2Kind, setter.arg2Bytes, setter.arg2Known);
        eagle_island_trace("cutout.inspect.modeString",
            "inspectionOnly=1 windowIndex=%d role=%s present=%d isString=%d copied=%d copyContract=%d stringRead=%d preUTF16=%llu utf16=%llu lengthChanged=%d tooLong=%d invalidUnicode=%d valueJSON=%s",
            windowIndex, role, renderText.present, renderText.isString, renderText.copied,
            renderText.copyContract, renderText.read, (unsigned long long)renderText.preflightLength,
            (unsigned long long)renderText.length, renderText.lengthChanged,
            renderText.tooLong, renderText.invalidUnicode, renderText.json);
    }
}

static uint64_t eagle_cutout_probe_controller(EagleCutoutProbe *probe, uint64_t controller,
    bool curtain, int depth, uint64_t seen[12], int *seenCount) {
    // Consume one +1 from the caller, including budget/health early exits.
    EagleCutoutProbeOwner owner __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, controller, true);
    if (!controller || !eagle_cutout_probe_ready(probe)) return 0;
    for (int i = 0; i < *seenCount; i++) if (seen[i] == controller) return 0;
    if (probe->visits >= 12 || *seenCount >= 12) {
        eagle_cutout_probe_limit(probe, probe->visits >= 12 ? "controller-visits" : "controller-seen",
            probe->visits >= 12 ? (uint64_t)probe->visits : (uint64_t)*seenCount,
            12, probe->windowIndex, depth);
        return 0;
    }
    seen[(*seenCount)++] = controller; probe->visits++;
    static const char *primary[] = {"SBSystemApertureViewController", "_SBSystemApertureViewController"};
    static const char *curtainNames[] = {"SBSystemApertureCurtainViewController", "_SBSystemApertureCurtainViewController"};
    char name[101]; uint64_t cls = eagle_cutout_probe_class(probe, controller, name);
    if (eagle_cutout_probe_named(probe, cls, curtain ? curtainNames : primary, 2)) {
        uint64_t result = owner.object; owner.object = 0;
        // Transfer the existing +1; the caller adopts it without a second retain.
        probe->held--;
        return result;
    }
    if (depth >= 2) return 0;
    uint64_t childCount = 0;
    {
        EagleCutoutProbeOwner children __attribute__((cleanup(eagle_cutout_probe_drop))) =
            eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, controller, "childViewControllers", true), true);
        bool read = false;
        childCount = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
        if (!read) childCount = 0;
        if (childCount > 4) {
            eagle_cutout_probe_limit(probe, "controller-children", childCount, 4, probe->windowIndex, depth);
            childCount = 4;
        }
    }
    for (uint64_t i = 0; i < childCount && eagle_cutout_probe_ready(probe); i++) {
        // Do not carry an array across recursion or retain the child twice.
        EagleCutoutProbeOwner child __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
        {
            EagleCutoutProbeOwner children __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, controller, "childViewControllers", true), true);
            bool read = false;
            uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
            uint64_t candidate = read && i < count ? eagle_cutout_probe_read(
                probe, children.object, "objectAtIndex:", i, &read) : 0;
            child = eagle_cutout_probe_own(probe, read ? candidate : 0, false);
        }
        uint64_t childObject = child.object;
        if (childObject) { child.object = 0; probe->held--; }
        uint64_t result = eagle_cutout_probe_controller(probe, childObject, curtain, depth + 1, seen, seenCount);
        if (result) return result;
    }
    uint64_t presented = eagle_cutout_probe_object(probe, controller, "presentedViewController", false);
    return eagle_cutout_probe_controller(probe, presented, curtain, depth + 1, seen, seenCount);
}

static bool eagle_cutout_probe_named_view(EagleCutoutProbe *probe, uint64_t candidate,
    uint64_t root, uint64_t window, int windowIndex, const char *role,
    const char *const *names, size_t count, bool gainMap) {
    if (!candidate || !eagle_cutout_probe_ready(probe)) return false;
    // The caller owns either the candidate or its immutable array snapshot.
    char name[101]; uint64_t cls = eagle_cutout_probe_class(probe, candidate, name);
    bool exact = eagle_cutout_probe_named(probe, cls, names, count);
    const char *matchedName = "unknown";
    for (size_t i = 0; exact && i < count && probe->proc.healthy && !probe->proc.lastCallTimedOut; i++) {
        if (cls == eagle_cached_class(probe->proc, names[i])) { matchedName = names[i]; break; }
    }
    if (!exact) {
        eagle_island_trace("cutout.inspect.role", "inspectionOnly=1 windowIndex=%d role=%s class=%s exact=0", windowIndex, role, name);
        eagle_cutout_probe_rejected_class(probe, cls, windowIndex, role);
        return false;
    }
    bool viewTypeRead = false;
    uint64_t viewClass = eagle_cached_class(probe->proc, "UIView");
    bool isView = viewClass && eagle_cutout_probe_read(
        probe, candidate, "isKindOfClass:", viewClass, &viewTypeRead) != 0;
    // Exact role identity admits metadata inspection only. It never grants
    // permission to change a native view or identifies the source of pixels.
    eagle_island_trace("cutout.inspect.role",
        "inspectionOnly=1 windowIndex=%d role=%s exact=1 viewTypeRead=%d isUIView=%d metadataOnly=1 activationPermitted=0 admittedClass=%s",
        windowIndex, role, viewTypeRead, isView, matchedName);
    if (!viewTypeRead || !isView) return false;
    if (!eagle_cutout_probe_view(probe, candidate, window, root, windowIndex, role)) return false;
    probe->verifiedTargets++;
    eagle_cutout_probe_apis(probe, candidate, windowIndex, role, gainMap);
    return true;
}

// Read-only metadata for the exact plain UIView on the known primary fixed
// path. The caller keeps its copied array alive; this helper never adopts or
// releases that borrowed candidate, and never confers functional admission.
static bool eagle_cutout_background_exact(EagleCutoutProbe *probe, uint64_t object,
                                          const char *name) {
    if (!object || !eagle_cutout_probe_ready(probe)) return false;
    uint64_t expected = eagle_cached_class(probe->proc, name);
    uint64_t actual = expected ? RemoteArbCall(probe->proc, object_getClass, object) : 0;
    return expected && actual == expected && probe->proc.healthy && !probe->proc.lastCallTimedOut;
}

static bool eagle_cutout_background_object_abi(EagleCutoutProbe *probe,
                                              uint64_t object, const char *selector) {
    EagleCutoutProbeMethod method = eagle_cutout_probe_method(probe, object, selector);
    bool valid = eagle_cutout_probe_object_getter(method);
    if (!valid && eagle_cutout_probe_ready(probe)) probe->readStop = true;
    return valid;
}

static EagleCutoutProbeOwner eagle_cutout_background_object(EagleCutoutProbe *probe,
    uint64_t object, const char *selector, bool *readOut) {
    if (readOut) *readOut = false;
    EagleCutoutProbeOwner empty = {probe, 0};
    if (!eagle_cutout_probe_ready(probe)) return empty;
    // The invocation and its positive returned owner can overlap. Reserve both
    // explicit rights before invoking the existing object-reader mechanism.
    if (probe->held > 9) {
        eagle_cutout_probe_limit(probe, "background-metadata-owners", probe->held + 2, 11, probe->windowIndex, -1);
        return empty;
    }
    if (!eagle_cutout_background_object_abi(probe, object, selector)) return empty;
    uint64_t result = eagle_cutout_probe_object(probe, object, selector, false);
    bool read = probe->lastObjectRead;
    // The inherited reader cannot expose which failed receipt lost an owner.
    // Record uncertainty locally; never release an unproven return blindly.
    if (!read && !probe->budgetStop && probe->proc.healthy && !probe->proc.lastCallTimedOut)
        probe->cleanupUnverified++;
    if (readOut) *readOut = read;
    return eagle_cutout_probe_own(probe, result, true);
}

static bool eagle_cutout_background_presence(EagleCutoutProbe *probe,
    uint64_t object, const char *selector, bool *readOut) {
    if (readOut) *readOut = false;
    if (!eagle_cutout_probe_ready(probe) ||
        !eagle_cutout_background_object_abi(probe, object, selector)) return false;
    // Presence only: do not retain, describe, dereference or decode the result.
    return eagle_cutout_probe_read(probe, object, selector, 0, readOut) != 0;
}

static bool eagle_cutout_background_struct(EagleCutoutProbe *probe, uint64_t object,
    const char *selector, void *out, size_t size, char scalarKind) {
    if (!eagle_cutout_probe_ready(probe)) return false;
    if (scalarKind) {
        EagleCutoutProbeMethod method = eagle_cutout_probe_method(probe, object, selector);
        if (!method.present || !method.returnKnown || method.nargs != 2 ||
            method.returnKind != scalarKind || method.returnBytes != size) {
            if (eagle_cutout_probe_ready(probe)) probe->readStop = true;
            return false;
        }
    }
    // CGRect getters are the public SDK contract of an exact UIView; the
    // existing typed get-struct reader is used without a global ABI change.
    bool read = eagle_main_get_struct(probe->proc, object, selector, out, size);
    if (!read && !probe->readStop && probe->proc.healthy && !probe->proc.lastCallTimedOut) {
        if (gEagleRuntimeCache.budgetExceeded) probe->budgetStop = true;
        else probe->readStop = true;
    }
    return read;
}

// NSObject's public Class argument uses '#', which the shared primitive-only
// diagnostic decoder intentionally does not classify. Check that one byte
// locally; do not change the shared ABI table or infer a different encoding.
static bool eagle_cutout_background_class_argument(EagleCutoutProbe *probe, uint64_t object) {
    if (!eagle_cutout_probe_ready(probe)) return false;
    uint64_t cls = RemoteArbCall(probe->proc, object_getClass, object);
    uint64_t method = cls ? RemoteArbCall(probe->proc, class_getInstanceMethod, cls,
        eagle_cached_sel(probe->proc, "isKindOfClass:")) : 0;
    uint64_t encoding = 0; bool valid = false;
    @try {
        encoding = method && eagle_cutout_probe_ready(probe)
            ? RemoteArbCall(probe->proc, method_copyArgumentType, method, 2) : 0;
        valid = encoding && eagle_cutout_probe_ready(probe) &&
            RemoteArbCall(probe->proc, memchr, encoding, @encode(Class)[0], 1) == encoding;
    } @finally {
        if (encoding) {
            if (probe->proc.healthy && !probe->proc.lastCallTimedOut)
                RemoteArbCall(probe->proc, free, encoding);
            else probe->cleanupUnverified++;
        }
    }
    return valid && probe->proc.healthy && !probe->proc.lastCallTimedOut;
}

static void eagle_cutout_probe_fixed_background(EagleCutoutProbe *probe,
    uint64_t candidate, uint64_t branch, uint64_t root, uint64_t window, int windowIndex) {
    const char *reason = "structure";
    bool structure = false, frameRead = false, layerRead = false, layerExact = false;
    bool colorRead = false, colorPresent = false, colorKindRead = false, isUIColor = false;
    bool contentsRead = false, contentsPresent = false, maskRead = false, maskPresent = false;
    bool sublayersRead = false, sublayersPresent = false, borderRead = false, shadowRead = false;
    bool branchLayerRead = false, branchLayerExact = false, branchColorRead = false, branchColorPresent = false;
    bool branchContentsRead = false, branchContentsPresent = false;
    CGRect bounds = CGRectZero, frame = CGRectZero; CGFloat border = NAN; float shadow = NAN;
    EagleCutoutProbeOwner layer __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
    EagleCutoutProbeOwner color __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
    EagleCutoutProbeOwner branchLayer __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
    eagle_island_trace("cutout.inspect.fixedBackground.begin",
        "inspectionOnly=1 metadataOnly=1 activationPermitted=0 windowIndex=%d route=primary-fixed-path nativeFillOwner=unknown", windowIndex);
    do {
        if (!eagle_cutout_background_exact(probe, candidate, "UIView") ||
            !eagle_cutout_background_exact(probe, branch, "UIView")) break;
        bool windowRead = false, parentRead = false, ownedRead = false, hiddenRead = false, branchWindowRead = false;
        uint64_t actualWindow = eagle_cutout_probe_read(probe, candidate, "window", 0, &windowRead);
        uint64_t parent = eagle_cutout_probe_read(probe, candidate, "superview", 0, &parentRead);
        bool owned = eagle_cutout_probe_read(probe, candidate, "isDescendantOfView:", root, &ownedRead) != 0;
        bool hidden = eagle_cutout_probe_read(probe, candidate, "isHidden", 0, &hiddenRead) != 0;
        bool boundsRead = eagle_cutout_background_struct(probe, candidate, "bounds", &bounds, sizeof(bounds), 0);
        frameRead = eagle_cutout_background_struct(probe, candidate, "frame", &frame, sizeof(frame), 0);
        uint64_t branchWindow = eagle_cutout_probe_read(probe, branch, "window", 0, &branchWindowRead);
        bool geometry = boundsRead && frameRead && isfinite(bounds.origin.x) && isfinite(bounds.origin.y) &&
            isfinite(bounds.size.width) && isfinite(bounds.size.height) && bounds.size.width > 0 && bounds.size.height > 0 &&
            bounds.size.width <= 4096 && bounds.size.height <= 4096 &&
            isfinite(frame.origin.x) && isfinite(frame.origin.y) && isfinite(frame.size.width) && isfinite(frame.size.height);
        structure = windowRead && actualWindow == window && branchWindowRead && branchWindow == window &&
            parentRead && parent == branch && ownedRead && owned && hiddenRead && geometry;
        eagle_island_trace("cutout.inspect.fixedBackground.geometry",
            "inspectionOnly=1 metadataOnly=1 activationPermitted=0 windowIndex=%d admittedClass=UIView windowRead=%d windowMatch=%d branchWindowRead=%d branchWindowMatch=%d parentRead=%d parentMatch=%d descendantRead=%d descendant=%d hiddenRead=%d hidden=%d boundsRead=%d bounds=%.6f,%.6f,%.6f,%.6f frameRead=%d frame=%.6f,%.6f,%.6f,%.6f structureVerified=%d",
            windowIndex, windowRead, actualWindow == window, branchWindowRead, branchWindow == window,
            parentRead, parent == branch, ownedRead, owned, hiddenRead, hidden,
            boundsRead, bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height,
            frameRead, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, structure);
        if (!structure) break;
        reason = "layer";
        layer = eagle_cutout_background_object(probe, candidate, "layer", &layerRead);
        layerExact = layerRead && eagle_cutout_background_exact(probe, layer.object, "CALayer");
        if (!layerExact) break;
        reason = "target-paint";
        color = eagle_cutout_background_object(probe, candidate, "backgroundColor", &colorRead);
        colorPresent = color.object != 0;
        if (colorRead && colorPresent && eagle_cutout_probe_ready(probe)) {
            EagleCutoutProbeMethod kind = eagle_cutout_probe_method(probe, color.object, "isKindOfClass:");
            bool booleanKind = kind.returnKind == @encode(BOOL)[0] || kind.returnKind == 'c' || kind.returnKind == 'B';
            bool abi = kind.present && kind.returnKnown && booleanKind && kind.returnBytes == sizeof(BOOL) &&
                kind.nargs == 3 && eagle_cutout_background_class_argument(probe, color.object);
            uint64_t colorClass = abi ? eagle_cached_class(probe->proc, "UIColor") : 0;
            if (abi && colorClass) isUIColor = eagle_cutout_probe_read(probe, color.object, "isKindOfClass:",
                colorClass, &colorKindRead) != 0;
            else probe->readStop = true;
        }
        eagle_cutout_probe_drop(&color);
        contentsPresent = eagle_cutout_background_presence(probe, layer.object, "contents", &contentsRead);
        maskPresent = eagle_cutout_background_presence(probe, layer.object, "mask", &maskRead);
        sublayersPresent = eagle_cutout_background_presence(probe, layer.object, "sublayers", &sublayersRead);
        borderRead = eagle_cutout_background_struct(probe, layer.object, "borderWidth", &border, sizeof(border), @encode(CGFloat)[0]);
        shadowRead = eagle_cutout_background_struct(probe, layer.object, "shadowOpacity", &shadow, sizeof(shadow), @encode(float)[0]);
        eagle_cutout_probe_drop(&layer);
        reason = "branch-paint";
        branchLayer = eagle_cutout_background_object(probe, branch, "layer", &branchLayerRead);
        branchLayerExact = branchLayerRead && eagle_cutout_background_exact(probe, branchLayer.object, "CALayer");
        if (!branchLayerExact) break;
        branchColorPresent = eagle_cutout_background_presence(probe, branch, "backgroundColor", &branchColorRead);
        branchContentsPresent = eagle_cutout_background_presence(probe, branchLayer.object, "contents", &branchContentsRead);
        reason = "read-complete";
    } while (0);
    bool complete = structure && frameRead && layerRead && layerExact && colorRead &&
        (!colorPresent || colorKindRead) && contentsRead && maskRead && sublayersRead && borderRead && shadowRead &&
        branchLayerRead && branchLayerExact && branchColorRead && branchContentsRead;
    if (!complete && !probe->budgetStop && !probe->limitStop && probe->proc.healthy && !probe->proc.lastCallTimedOut)
        probe->readStop = true;
    eagle_island_trace("cutout.inspect.fixedBackground.paint",
        "inspectionOnly=1 metadataOnly=1 activationPermitted=0 windowIndex=%d layerRead=%d layerExactCALayer=%d colorRead=%d colorPresent=%d colorKindRead=%d isUIColor=%d colorComponents=unknown contentsRead=%d contentsPresent=%d maskRead=%d maskPresent=%d sublayersRead=%d sublayersPresent=%d payloadRead=0 borderRead=%d borderFinite=%d border=%.6f shadowRead=%d shadowFinite=%d shadow=%.6f",
        windowIndex, layerRead, layerExact, colorRead, colorPresent, colorKindRead, isUIColor,
        contentsRead, contentsPresent, maskRead, maskPresent, sublayersRead, sublayersPresent,
        borderRead, borderRead && isfinite(border), border, shadowRead, shadowRead && isfinite(shadow), (double)shadow);
    eagle_island_trace("cutout.inspect.fixedBackground.branchPaint",
        "inspectionOnly=1 metadataOnly=1 activationPermitted=0 windowIndex=%d layerRead=%d layerExactCALayer=%d colorRead=%d colorPresent=%d colorComponents=unknown contentsRead=%d contentsPresent=%d payloadRead=0",
        windowIndex, branchLayerRead, branchLayerExact, branchColorRead, branchColorPresent, branchContentsRead, branchContentsPresent);
    eagle_island_trace("cutout.inspect.fixedBackground.end",
        "inspectionOnly=1 metadataOnly=1 activationPermitted=0 windowIndex=%d metadataComplete=%d reason=%s nativeFillOwner=unknown mainCalls=%u peakOwned=%d setters=0",
        windowIndex, complete, reason, gEagleRuntimeCache.mainCallCount, probe->peakHeld);
}

static void eagle_cutout_probe_roles(EagleCutoutProbe *probe, uint64_t controller,
                                     uint64_t window, int windowIndex, bool curtain) {
    bool loadedRead = false, viewRead = false;
    bool loaded = eagle_cutout_probe_read(probe, controller, "isViewLoaded", 0, &loadedRead) != 0;
    uint64_t view = eagle_cutout_probe_object(probe, controller, "viewIfLoaded", false);
    viewRead = probe->lastObjectRead;
    EagleCutoutProbeOwner viewOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, view, true);
    char name[101]; eagle_cutout_probe_class(probe, controller, name);
    eagle_island_trace("cutout.inspect.controller",
        "inspectionOnly=1 windowIndex=%d role=%s class=%s loadedRead=%d loaded=%d viewIfLoadedRead=%d viewPresent=%d",
        windowIndex, curtain ? "curtain" : "primary", name, loadedRead, loaded, viewRead, view != 0);
    if (!loadedRead || !loaded || !viewOwner.object ||
        !eagle_cutout_probe_view(probe, view, window, 0, windowIndex, "controller-root")) return;
    static const char *backgroundNames[] = {"_SBSystemApertureContainerViewContentView",
        "SBSystemApertureContainerViewContentView", "_SBSystemApertureBackgroundView", "SBSystemApertureBackgroundView"};
    static const char *curtainNames[] = {"_SBSystemApertureMagiciansCurtainView", "SBSystemApertureMagiciansCurtainView",
        "_SBSystemApertureGainMapView", "SBSystemApertureGainMapView"};
    static const char *gainNames[] = {"_SBGainMapView", "SBGainMapView"};
    if (!curtain) {
        uint64_t parent = 0;
        const char *parentSelectors[] = {"containerBackgroundParent", "_containerBackgroundParent"};
        for (int i = 0; i < 2 && !parent && eagle_cutout_probe_ready(probe); i++) {
            if (eagle_cutout_probe_responds(probe, controller, parentSelectors[i]))
                parent = eagle_cutout_probe_object(probe, controller, parentSelectors[i], false);
        }
        if (!parent && eagle_cutout_probe_ready(probe)) {
            char className[101]; uint64_t cls = eagle_cutout_probe_class(probe, controller, className);
            parent = eagle_cutout_probe_ivar(probe, controller, cls, "_containerBackgroundParent");
        }
        EagleCutoutProbeOwner parentOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
            eagle_cutout_probe_own(probe, parent, true);
        if (!parent || !eagle_cutout_probe_view(probe, parent, window, view, windowIndex, "background-parent")) {
            eagle_island_trace("cutout.inspect.role", "inspectionOnly=1 windowIndex=%d role=background present=0 reason=parent-missing-or-unverified", windowIndex);
            return;
        }
        const char *selectors[] = {"contentView", "backgroundView", "_backgroundView"};
        for (int i = 0; i < 3 && eagle_cutout_probe_ready(probe); i++) {
            EagleCutoutProbeOwner candidate __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_responds(probe, parent, selectors[i])
                    ? eagle_cutout_probe_object(probe, parent, selectors[i], false) : 0, true);
            if (eagle_cutout_probe_named_view(probe, candidate.object, view, window, windowIndex,
                "background", backgroundNames, 4, false)) return;
        }
        // Existing named fixed path only: parent.subviews[1].subviews[0].
        // Every array is copied, every index checked, and the final class is
        // still exact. A generic UIView never becomes a background target.
        EagleCutoutProbeOwner branch __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
        {
            EagleCutoutProbeOwner children __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, parent, "subviews", true), true);
            bool read = false;
            uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
            uint64_t candidate = read && count > 1 ? eagle_cutout_probe_read(probe, children.object, "objectAtIndex:", 1, &read) : 0;
            branch = eagle_cutout_probe_own(probe, read ? candidate : 0, false);
        }
        if (branch.object && eagle_cutout_probe_view(probe, branch.object, window, parent, windowIndex, "background-branch")) {
            EagleCutoutProbeOwner children __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, branch.object, "subviews", true), true);
            bool read = false;
            uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
            uint64_t candidate = read && count > 0 ? eagle_cutout_probe_read(probe, children.object, "objectAtIndex:", 0, &read) : 0;
            // Only this copied-array fixed path may inspect the observed exact
            // plain UIView. It never enters the general named-role admission.
            if (candidate && eagle_cutout_background_exact(probe, candidate, "UIView")) {
                eagle_cutout_probe_fixed_background(probe, candidate, branch.object, view, window, windowIndex);
                return;
            }
            if (eagle_cutout_probe_named_view(probe, candidate, view, window, windowIndex,
                "background", backgroundNames, 4, false)) return;
        }
        eagle_island_trace("cutout.inspect.role", "inspectionOnly=1 windowIndex=%d role=background present=0 reason=named-target-missing", windowIndex);
        return;
    }
    uint64_t anchor = view;
    char anchorName[101]; uint64_t anchorClass = eagle_cutout_probe_class(probe, anchor, anchorName);
    EagleCutoutProbeOwner anchorOwner __attribute__((cleanup(eagle_cutout_probe_drop))) = {probe, 0};
    if (!eagle_cutout_probe_named(probe, anchorClass, curtainNames, 4)) {
        anchor = 0;
        const char *selectors[] = {"magiciansCurtainView", "_magiciansCurtainView", "gainMapView", "_gainMapView"};
        for (int i = 0; i < 4 && !anchor && eagle_cutout_probe_ready(probe); i++) {
            uint64_t candidate = eagle_cutout_probe_responds(probe, controller, selectors[i])
                ? eagle_cutout_probe_object(probe, controller, selectors[i], false) : 0;
            if (!candidate && eagle_cutout_probe_responds(probe, view, selectors[i]))
                candidate = eagle_cutout_probe_object(probe, view, selectors[i], false);
            EagleCutoutProbeOwner candidateOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, candidate, true);
            char candidateName[101]; uint64_t cls = eagle_cutout_probe_class(probe, candidate, candidateName);
            if (eagle_cutout_probe_named(probe, cls, curtainNames, 4)) {
                anchor = candidate; anchorOwner = candidateOwner; candidateOwner.object = 0;
            }
        }
        if (!anchor && eagle_cutout_probe_ready(probe)) {
            EagleCutoutProbeOwner children __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, view, "subviews", true), true);
            bool read = false;
            uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
            if (count > 4) {
                eagle_cutout_probe_limit(probe, "curtain-anchor-children", count, 4, windowIndex, 0);
                count = 4;
            }
            for (uint64_t i = 0; read && i < count && !anchor && eagle_cutout_probe_ready(probe); i++) {
                uint64_t candidate = eagle_cutout_probe_read(probe, children.object, "objectAtIndex:", i, &read);
                char candidateName[101]; uint64_t cls = eagle_cutout_probe_class(probe, candidate, candidateName);
                if (eagle_cutout_probe_named(probe, cls, curtainNames, 4)) anchor = candidate;
            }
            anchorOwner = eagle_cutout_probe_own(probe, anchor, false);
        }
    }
    @try {
        if (!anchor || !eagle_cutout_probe_view(probe, anchor, window, view, windowIndex, "curtain-anchor")) {
            eagle_island_trace("cutout.inspect.role", "inspectionOnly=1 windowIndex=%d role=gain-map present=0 reason=curtain-anchor-missing-or-unverified", windowIndex);
            return;
        }
        uint64_t seen[4] = {0}; int seenCount = 0;
        const char *selectors[] = {"gainMapView", "_gainMapView"};
        for (int i = 0; i < 2 && eagle_cutout_probe_ready(probe); i++) {
            EagleCutoutProbeOwner candidateOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_responds(probe, anchor, selectors[i])
                    ? eagle_cutout_probe_object(probe, anchor, selectors[i], false) : 0, true);
            uint64_t candidate = candidateOwner.object;
            bool duplicate = false;
            for (int j = 0; j < seenCount; j++) if (seen[j] == candidate) duplicate = true;
            if (!candidate || duplicate) continue;
            if (probe->targets >= 4) {
                eagle_cutout_probe_limit(probe, "direct-candidates", probe->targets, 4, windowIndex, 0);
                break;
            }
            seen[seenCount++] = candidate; probe->targets++;
            eagle_cutout_probe_named_view(probe, candidate, anchor, window, windowIndex,
                "gain-map", gainNames, 2, true);
        }
        const char *ivars[] = {"_gainMapView", "_clonedGainMapSubstituteView"};
        char className[101]; uint64_t cls = eagle_cutout_probe_class(probe, anchor, className);
        for (int i = 0; i < 2 && eagle_cutout_probe_ready(probe); i++) {
            EagleCutoutProbeOwner candidateOwner __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(probe, eagle_cutout_probe_ivar(probe, anchor, cls, ivars[i]), true);
            uint64_t candidate = candidateOwner.object;
            bool duplicate = false;
            for (int j = 0; j < seenCount; j++) if (seen[j] == candidate) duplicate = true;
            if (!candidate || duplicate) continue;
            if (probe->targets >= 4) {
                eagle_cutout_probe_limit(probe, "direct-candidates", probe->targets, 4, windowIndex, 0);
                break;
            }
            seen[seenCount++] = candidate; probe->targets++;
            // Observed on the exact existing substitute ivar. Both names
            // remain inspection-only, with UIView/window/ancestry/bounds checks.
            const char *substituteNames[] = {"UIView", "SBGainMapSubstituteView"};
            eagle_cutout_probe_named_view(probe, candidate, anchor, window, windowIndex,
                i ? "gain-map-substitute" : "gain-map", i ? substituteNames : gainNames, 2, true);
        }
    } @finally { eagle_cutout_probe_drop(&anchorOwner); }
}

int eagle_probe_island_cutouts(RemoteCall *proc) {
    if (!proc || !proc.creatingExtraThread) return -1;
    if (rc_runtime_ios_major_version() != 27) return -2;
    if (!proc.healthy || proc.lastCallTimedOut) return -3;
    EagleRuntimeOperationScope operationScope __attribute__((cleanup(eagle_runtime_operation_leave))) = eagle_runtime_operation_enter(proc);
    EagleIOS27DockDispatchScope dispatchScope __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) = eagle_ios27_dock_dispatch_enter(true);
    EagleCutoutProbe probe = {.proc = proc, .windowIndex = -1};
    int result = 0, windowCount = 0, indices[2] = {0};
    EagleCutoutProbeOwner windows[2] = {{&probe, 0}, {&probe, 0}};
    eagle_island_trace("cutout.inspect.begin", "inspectionOnly=1 os=27 setters=0 modeEnable=0");
    @try {
        uint64_t appClass = eagle_cached_class(proc, "UIApplication");
        uint64_t app = eagle_cutout_probe_read(&probe, appClass, "sharedApplication", 0, NULL);
        {
            EagleCutoutProbeOwner array __attribute__((cleanup(eagle_cutout_probe_drop))) =
                eagle_cutout_probe_own(&probe, eagle_cutout_probe_object(&probe, app, "windows", true), true);
            bool read = false;
            uint64_t count = array.object ? eagle_cutout_probe_read(&probe, array.object, "count", 0, &read) : 0;
            if (count > 16) {
                eagle_cutout_probe_limit(&probe, "application-windows", count, 16, -1, -1);
                count = 16;
            }
            uint64_t exactClass = eagle_cached_class(proc, "SBSystemApertureWindow");
            for (uint64_t i = 0; read && i < count && eagle_cutout_probe_ready(&probe); i++) {
                uint64_t window = eagle_cutout_probe_read(&probe, array.object, "objectAtIndex:", i, &read);
                char name[101]; uint64_t cls = eagle_cutout_probe_class(&probe, window, name);
                bool exact = exactClass && cls == exactClass, hiddenRead = false;
                bool hidden = exact && eagle_cutout_probe_read(&probe, window, "isHidden", 0, &hiddenRead) != 0;
                eagle_island_trace("cutout.inspect.window",
                    "inspectionOnly=1 windowIndex=%llu class=%s exact=%d hiddenRead=%d hidden=%d selected=%d",
                    i, name, exact, hiddenRead, hidden, exact && hiddenRead && !hidden && windowCount < 2);
                if (exact && hiddenRead && !hidden) {
                    if (windowCount < 2) {
                        indices[windowCount] = (int)i;
                        windows[windowCount++] = eagle_cutout_probe_own(&probe, window, false);
                    } else eagle_cutout_probe_limit(&probe, "selected-aperture-windows",
                        (uint64_t)windowCount + 1, 2, (int)i, -1);
                }
            }
        }
        for (int i = 0; i < windowCount && eagle_cutout_probe_ready(&probe); i++) {
            probe.windowIndex = indices[i];
            for (int kind = 0; kind < 2 && eagle_cutout_probe_ready(&probe); kind++) {
                uint64_t seen[12] = {0}; int seenCount = 0;
                uint64_t root = eagle_cutout_probe_object(&probe, windows[i].object, "rootViewController", false);
                EagleCutoutProbeOwner controller __attribute__((cleanup(eagle_cutout_probe_drop))) =
                    eagle_cutout_probe_own(&probe, eagle_cutout_probe_controller(&probe, root, kind != 0, 0, seen, &seenCount), true);
                if (controller.object) eagle_cutout_probe_roles(&probe, controller.object, windows[i].object, indices[i], kind != 0);
                else eagle_island_trace("cutout.inspect.controller",
                    "inspectionOnly=1 windowIndex=%d role=%s present=0", indices[i], kind ? "curtain" : "primary");
            }
        }
    } @catch (NSException *exception) {
        (void)exception; result = -4;
    } @finally {
        for (int i = 0; i < 2; i++) eagle_cutout_probe_drop(&windows[i]);
    }
    if (!proc.healthy || proc.lastCallTimedOut) result = -3;
    else if (result == 0 && (probe.budgetStop || probe.limitStop || probe.readStop)) result = 1;
    eagle_island_trace("cutout.inspect.end",
        "inspectionOnly=1 result=%d windows=%d controllerVisits=%d directCandidates=%d verifiedTargets=%d budgetStop=%d limitStop=%d readStop=%d mainCalls=%u criticalCalls=%u cleanupCalls=%u peakOwned=%d pendingOwned=%d cleanupUnverified=%d setters=0 modeEnable=0",
        result, windowCount, probe.visits, probe.targets, probe.verifiedTargets, probe.budgetStop, probe.limitStop, probe.readStop,
        gEagleRuntimeCache.mainCallCount, gEagleRuntimeCache.criticalCallCount,
        gEagleRuntimeCache.cleanupCallCount, probe.peakHeld, probe.held, probe.cleanupUnverified);
    return result;
}
// End explicit Island inspection.

// Explicit conditional Island own-background operation.
// Forward declarations only; the shared utility has the sole definitions.
static bool eagle_aura_is_dock_tag(NSInteger tag);
static bool eagle_native_background_ready(RemoteCall *proc);
static EagleCutoutProbeOwner eagle_native_background_retain(EagleCutoutProbe *ledger, uint64_t object);
static uint64_t eagle_native_background_read(RemoteCall *proc, uint64_t object,
    const char *selector, uint64_t argument, bool *readOut);
static bool eagle_native_background_struct(RemoteCall *proc, uint64_t object,
    const char *selector, void *out, size_t size);
static EagleCutoutProbeOwner eagle_native_background_object(EagleCutoutProbe *ledger,
    uint64_t object, const char *selector, uint64_t argument, bool copyArray, bool *readOut);
static int eagle_native_background_color_apply(EagleCutoutProbe *ledger,
    uint64_t target, uint64_t layer, uint64_t window, const char *receiptKey,
    bool hidden, bool (*revalidate)(EagleCutoutProbe *, uint64_t, uint64_t, uint64_t, void *),
    void *context, uint16_t validationMainLimit);

// Island own-fill candidate. Only the shared UIColor transaction may write.
// No container hiding, opacity, gain-map, preference or activity mutation.
#define EINF_OWNER(name, expression) \
    EagleCutoutProbeOwner name __attribute__((cleanup(eagle_cutout_probe_drop))) = (expression)

enum { EINFWindow, EINFController, EINFBranch, EINFTarget, EINFLayer, EINFCount };
typedef struct {
    EagleCutoutProbe *ledger;
    EagleCutoutProbeOwner owners[EINFCount];
    uint64_t rootIdentity, rootClass, parentIdentity, parentClass, controllerClass, parentIvar;
    const char *guardReason, *primaryName;
    bool coverageLimited;
} EagleIslandNativeFill;

static void eagle_island_native_fill_drop(EagleIslandNativeFill *context) {
    for (int i = EINFCount; i > 0; i--) eagle_cutout_probe_drop(&context->owners[i - 1]);
}

static bool eagle_island_native_fill_fail(EagleIslandNativeFill *context, const char *reason) {
    context->guardReason = reason;
    eagle_island_trace("native.background.island.guard",
        "propertyOnly=1 reason=%s coverageLimited=%d targetAdmission=0", reason, context->coverageLimited);
    return false;
}

static bool eagle_island_native_fill_exact(RemoteCall *proc, uint64_t object, const char *name) {
    if (!object || !eagle_native_background_ready(proc)) return false;
    uint64_t expected = eagle_cached_class(proc, name);
    uint64_t actual = expected ? RemoteArbCall(proc, object_getClass, object) : 0;
    return expected && actual == expected && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_island_native_fill_eagle_tag(NSInteger tag) {
    return tag == kEagleIslandAuraTag || tag == kEagleIslandAuraBloomTag ||
        tag == kEagleIslandAuraStagingTag || tag == kEagleIslandAuraRollbackTag ||
        eagle_aura_is_dock_tag(tag);
}

// Only the two observed primary-branch footprints are admitted. This is not
// general expansion support; target/local extent must match the same footprint.
static int eagle_island_native_fill_footprint(CGRect bounds) {
    const CGFloat tolerance = 1.0 / 3.0 + 0.0001;
    if (!isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        fabs(bounds.origin.x) > tolerance || fabs(bounds.origin.y) > tolerance ||
        fabs(bounds.size.height - 36.666667) > tolerance) return 0;
    if (fabs(bounds.size.width - 125.333333) <= tolerance) return 1;
    if (fabs(bounds.size.width - 172.0) <= tolerance) return 2;
    return 0;
}

static bool eagle_island_native_fill_same_rect(CGRect a, CGRect b) {
    const CGFloat tolerance = 1.0 / 3.0 + 0.0001;
    return isfinite(a.origin.x) && isfinite(a.origin.y) &&
        isfinite(a.size.width) && isfinite(a.size.height) &&
        fabs(a.origin.x - b.origin.x) <= tolerance &&
        fabs(a.origin.y - b.origin.y) <= tolerance &&
        fabs(a.size.width - b.size.width) <= tolerance &&
        fabs(a.size.height - b.size.height) <= tolerance;
}

// Fresh scope-aware parent read. The Ivar is the already-validated, named UI
// role; no offset arithmetic, field enumeration or fallback is introduced.
static EagleCutoutProbeOwner eagle_island_native_fill_parent(EagleIslandNativeFill *context,
                                                            bool *readOut) {
    EagleCutoutProbe *ledger = context->ledger;
    RemoteCall *proc = ledger->proc;
    if (readOut) *readOut = false;
    uint64_t controller = context->owners[EINFController].object;
    if (!controller || !eagle_native_background_ready(proc) ||
        RemoteArbCall(proc, object_getClass, controller) != context->controllerClass)
        return (EagleCutoutProbeOwner){ledger, 0};
    if (!context->parentIvar) return (EagleCutoutProbeOwner){ledger, 0};
    uint64_t raw = RemoteArbCall(proc, object_getIvar, controller, context->parentIvar);
    EagleCutoutProbeOwner parent = eagle_native_background_retain(ledger, raw);
    if (readOut) *readOut = proc.healthy && !proc.lastCallTimedOut && (raw == 0 || parent.object != 0);
    return parent;
}

static bool eagle_island_native_fill_parent_route(EagleIslandNativeFill *context) {
    EagleCutoutProbe *ledger = context->ledger;
    RemoteCall *proc = ledger->proc;
    uint64_t controller = context->owners[EINFController].object;
    context->controllerClass = RemoteArbCall(proc, object_getClass, controller);
    const char *names[] = {"SBSystemApertureViewController", "_SBSystemApertureViewController"};
    for (int i = 0; i < 2 && proc.healthy && !proc.lastCallTimedOut; i++) {
        if (context->controllerClass == eagle_cached_class(proc, names[i])) {
            context->primaryName = names[i]; break;
        }
    }
    if (!context->primaryName) return eagle_island_native_fill_fail(context, "primary-class-changed");
    // Functional scope is the exact object-typed ivar observed on this phone.
    // Unknown layouts remain read-only failures; no new selector fallback.
    if (!eagle_cutout_probe_ready(ledger)) return false;
    uint64_t name = remote_alloc_str(proc, "_containerBackgroundParent");
    if (!name) return eagle_island_native_fill_fail(context, "parent-role-name");
    uint64_t ivar = 0;
    @try {
        ivar = RemoteArbCall(proc, class_getInstanceVariable, context->controllerClass, name);
        uint64_t encoding = ivar && proc.healthy && !proc.lastCallTimedOut
            ? RemoteArbCall(proc, ivar_getTypeEncoding, ivar) : 0;
        uint64_t objectType = encoding && proc.healthy && !proc.lastCallTimedOut
            ? RemoteArbCall(proc, memchr, encoding, '@', 1) : 0;
        if (!encoding || objectType != encoding) ivar = 0;
    } @finally {
        if (!proc.trojanMemIsStackFallback && proc.healthy && !proc.lastCallTimedOut)
            RemoteArbCall(proc, free, name);
    }
    context->parentIvar = ivar;
    return ivar && proc.healthy && !proc.lastCallTimedOut;
}

// All five persistent owners belong to the caller. Root and parent are dropped
// before a copied array is requested, so callback temporaries never exceed3.
// This function uses scope-aware reads; failed normal flags are never reset.
static bool eagle_island_native_fill_revalidate(EagleCutoutProbe *ledger,
    uint64_t target, uint64_t layer, uint64_t window, void *opaque) {
    EagleIslandNativeFill *context = opaque;
    RemoteCall *proc = ledger->proc;
    uint64_t branch = context->owners[EINFBranch].object;
    uint64_t controller = context->owners[EINFController].object;
    if (target != context->owners[EINFTarget].object || layer != context->owners[EINFLayer].object ||
        window != context->owners[EINFWindow].object ||
        !eagle_island_native_fill_exact(proc, target, "UIView") ||
        !eagle_island_native_fill_exact(proc, layer, "CALayer") ||
        !eagle_island_native_fill_exact(proc, branch, "UIView"))
        return eagle_island_native_fill_fail(context, "exact-view-layer");
    bool read = false;
    {
        EINF_OWNER(root, eagle_native_background_object(ledger, controller, "viewIfLoaded", 0, false, &read));
        if (!read || !root.object || root.object != context->rootIdentity ||
            RemoteArbCall(proc, object_getClass, root.object) != context->rootClass)
            return eagle_island_native_fill_fail(context, "loaded-root-changed");
        EINF_OWNER(parent, eagle_island_native_fill_parent(context, &read));
        if (!read || !parent.object || parent.object != context->parentIdentity ||
            RemoteArbCall(proc, object_getClass, parent.object) != context->parentClass)
            return eagle_island_native_fill_fail(context, "parent-role-changed");
        uint64_t parentWindow = eagle_native_background_read(proc, parent.object, "window", 0, &read);
        if (!read || parentWindow != window ||
            !eagle_native_background_read(proc, parent.object, "isDescendantOfView:", root.object, &read) || !read)
            return eagle_island_native_fill_fail(context, "parent-window-ancestor");
        if (eagle_native_background_read(proc, branch, "superview", 0, &read) != parent.object || !read)
            return eagle_island_native_fill_fail(context, "branch-parent");
    }
    CGRect branchBounds = CGRectZero, bounds = CGRectZero, frame = CGRectZero;
    bool branchBoundsRead = eagle_native_background_struct(proc, branch, "bounds", &branchBounds, sizeof(branchBounds));
    int branchFootprint = branchBoundsRead ? eagle_island_native_fill_footprint(branchBounds) : 0;
    eagle_island_trace("native.background.island.geometry.branch",
        "metadataOnly=1 boundsRead=%d bounds=%.6f,%.6f,%.6f,%.6f footprint=%d admittedWidths=125.333333,172.0 admittedHeight=36.666667",
        branchBoundsRead, branchBounds.origin.x, branchBounds.origin.y,
        branchBounds.size.width, branchBounds.size.height, branchFootprint);
    if (!branchBoundsRead || !branchFootprint)
        return eagle_island_native_fill_fail(context, "branch-compact-bounds");
    uint64_t branchLayer = eagle_native_background_read(proc, branch, "layer", 0, &read);
    if (!read || !eagle_island_native_fill_exact(proc, branchLayer, "CALayer"))
        return eagle_island_native_fill_fail(context, "branch-layer");
    if (eagle_native_background_read(proc, target, "superview", 0, &read) != branch || !read ||
        eagle_native_background_read(proc, target, "window", 0, &read) != window || !read)
        return eagle_island_native_fill_fail(context, "target-parent-window");
    bool boundsRead = eagle_native_background_struct(proc, target, "bounds", &bounds, sizeof(bounds));
    bool frameRead = boundsRead && eagle_native_background_struct(proc, target, "frame", &frame, sizeof(frame));
    // UIView.bounds is local to the target; its origin is not parent placement.
    // Compare local extent only, and target.frame to the actual branch bounds.
    CGRect targetExtent = bounds;
    targetExtent.origin = branchBounds.origin;
    CGRect targetLocalExtent = bounds;
    targetLocalExtent.origin = CGPointZero;
    bool fullFootprint = eagle_island_native_fill_footprint(targetLocalExtent) == branchFootprint &&
        eagle_island_native_fill_same_rect(targetExtent, branchBounds) &&
        eagle_island_native_fill_same_rect(frame, branchBounds);
    // The physical125-point branch also has one observed2/3-point inset leaf.
    // This exact profile is not inferred for the172-point branch. Keep absolute
    // extent checks as well as relative checks, so tolerances never accumulate.
    CGRect insetFrame = CGRectInset(branchBounds, 2.0 / 3.0, 2.0 / 3.0);
    CGRect insetTargetExtent = bounds;
    insetTargetExtent.origin = insetFrame.origin;
    bool observedInset = branchFootprint == 1 &&
        eagle_island_native_fill_same_rect(targetLocalExtent, CGRectMake(0, 0, 124.0, 106.0 / 3.0)) &&
        eagle_island_native_fill_same_rect(insetTargetExtent, insetFrame) &&
        eagle_island_native_fill_same_rect(frame, insetFrame);
    int geometryProfile = fullFootprint ? branchFootprint : (observedInset ? 3 : 0);
    eagle_island_trace("native.background.island.geometry",
        "metadataOnly=1 branchBoundsRead=1 branchBounds=%.6f,%.6f,%.6f,%.6f targetBoundsRead=%d targetBounds=%.6f,%.6f,%.6f,%.6f targetFrameRead=%d targetFrame=%.6f,%.6f,%.6f,%.6f geometryProfile=%d",
        branchBounds.origin.x, branchBounds.origin.y, branchBounds.size.width, branchBounds.size.height,
        boundsRead, bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height,
        frameRead, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, geometryProfile);
    if (!boundsRead || !frameRead || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) || !geometryProfile)
        return eagle_island_native_fill_fail(context, "target-compact-bounds");
    uint64_t hidden = eagle_native_background_read(proc, target, "isHidden", 0, &read);
    eagle_island_trace("native.background.island.visibility",
        "metadataOnly=1 hiddenRead=%d hiddenValue=%llu knownHidden=%d readUnknown=%d",
        read, (unsigned long long)hidden, read && hidden != 0, !read);
    if (!read || hidden) return eagle_island_native_fill_fail(context, "target-not-visible");
    CGFloat alpha = NAN;
    if (!eagle_native_background_struct(proc, target, "alpha", &alpha, sizeof(alpha)) ||
        !isfinite(alpha) || alpha <= 0 || alpha > 1)
        return eagle_island_native_fill_fail(context, "target-alpha");
    if (eagle_native_background_read(proc, target, "layer", 0, &read) != layer || !read)
        return eagle_island_native_fill_fail(context, "target-layer-changed");
    {
        EINF_OWNER(children, eagle_native_background_object(ledger, target, "subviews", 0, true, &read));
        if (!read || !children.object ||
            eagle_native_background_read(proc, children.object, "count", 0, &read) != 0 || !read)
            return eagle_island_native_fill_fail(context, "target-not-leaf");
    }
    // Presence-only reads. No contents/mask/sublayer payload is decoded.
    bool contentsRead = false, sublayersRead = false;
    bool contentsPresent = eagle_native_background_read(proc, layer, "contents", 0, &contentsRead) != 0;
    bool sublayersPresent = contentsRead && !contentsPresent
        ? eagle_native_background_read(proc, layer, "sublayers", 0, &sublayersRead) != 0 : false;
    eagle_island_trace("native.background.island.paint",
        "metadataOnly=1 role=target contentsRead=%d contentsPresent=%d sublayersRead=%d sublayersPresent=%d payloadRead=0",
        contentsRead, contentsPresent, sublayersRead, sublayersPresent);
    if (!contentsRead || contentsPresent || !sublayersRead || sublayersPresent)
        return eagle_island_native_fill_fail(context, "target-payload-present-or-unreadable");
    bool maskPresent = eagle_native_background_read(proc, layer, "mask", 0, &read) != 0;
    eagle_island_trace("native.background.island.paint",
        "metadataOnly=1 role=target maskRead=%d maskPresent=%d conservativeGuard=1 maskPaintOwner=unknown", read, maskPresent);
    if (maskPresent || !read) return eagle_island_native_fill_fail(context, "target-mask-conservative");
    CGFloat border = NAN; float shadow = NAN;
    bool borderRead = eagle_native_background_struct(proc, layer, "borderWidth", &border, sizeof(border));
    bool shadowRead = borderRead && eagle_native_background_struct(proc, layer, "shadowOpacity", &shadow, sizeof(shadow));
    eagle_island_trace("native.background.island.paint",
        "metadataOnly=1 role=target borderRead=%d borderFinite=%d border=%.6f shadowRead=%d shadowFinite=%d shadow=%.6f",
        borderRead, borderRead && isfinite(border), border, shadowRead, shadowRead && isfinite(shadow), (double)shadow);
    if (!borderRead || !shadowRead || !isfinite(border) || border != 0 || !isfinite(shadow) || shadow != 0)
        return eagle_island_native_fill_fail(context, "target-decoration-present-or-unreadable");
    bool branchColorRead = false, branchContentsRead = false;
    bool branchColorPresent = eagle_native_background_read(proc, branch, "backgroundColor", 0, &branchColorRead) != 0;
    bool branchContentsPresent = branchColorRead && !branchColorPresent
        ? eagle_native_background_read(proc, branchLayer, "contents", 0, &branchContentsRead) != 0 : false;
    eagle_island_trace("native.background.island.paint",
        "metadataOnly=1 role=branch colorRead=%d colorPresent=%d colorComponents=unknown contentsRead=%d contentsPresent=%d payloadRead=0",
        branchColorRead, branchColorPresent, branchContentsRead, branchContentsPresent);
    if (!branchColorRead || branchColorPresent || !branchContentsRead || branchContentsPresent)
        return eagle_island_native_fill_fail(context, "branch-paint-source-present-or-unreadable");
    {
        EINF_OWNER(children, eagle_native_background_object(ledger, branch, "subviews", 0, true, &read));
        if (!read || !children.object ||
            eagle_native_background_read(proc, children.object, "count", 0, &read) != 1 || !read)
            return eagle_island_native_fill_fail(context, "branch-other-children");
        // target.superview was checked above; one child means that same target.
    }
    {
        EINF_OWNER(layers, eagle_native_background_object(ledger, branchLayer, "sublayers", 0, true, &read));
        if (!read || !layers.object ||
            eagle_native_background_read(proc, layers.object, "count", 0, &read) != 1 || !read ||
            eagle_native_background_read(proc, layers.object, "objectAtIndex:", 0, &read) != layer || !read)
            return eagle_island_native_fill_fail(context, "branch-other-layers");
    }
    context->guardReason = "verified-compact-structure";
    return eagle_native_background_ready(proc);
}

static bool eagle_island_native_fill_resolve(EagleIslandNativeFill *context) {
    EagleCutoutProbe *ledger = context->ledger;
    RemoteCall *proc = ledger->proc;
    EagleCutoutProbeOwner windows[2] = {{ledger, 0}, {ledger, 0}};
    int windowCount = 0, selectedIndex = -1, indices[2] = {-1, -1};
    bool found = false;
    @try {
        uint64_t app = eagle_cutout_probe_read(ledger, eagle_cached_class(proc, "UIApplication"), "sharedApplication", 0, NULL);
        {
            EINF_OWNER(array, eagle_cutout_probe_own(ledger, eagle_cutout_probe_object(ledger, app, "windows", true), true));
            bool read = false;
            uint64_t count = array.object ? eagle_cutout_probe_read(ledger, array.object, "count", 0, &read) : 0;
            if (!read) return eagle_island_native_fill_fail(context, "windows-unreadable");
            if (count > 16) {
                context->coverageLimited = true;
                eagle_island_trace("native.background.island.coverage", "coverageLimited=1 observed=%llu cap=16", (unsigned long long)count);
                count = 16;
            }
            uint64_t expectedWindowClass = eagle_cached_class(proc, "SBSystemApertureWindow");
            for (uint64_t i = 0; i < count && eagle_cutout_probe_ready(ledger); i++) {
                uint64_t window = eagle_cutout_probe_read(ledger, array.object, "objectAtIndex:", i, &read);
                if (!read || !window) return eagle_island_native_fill_fail(context, "window-element");
                if (RemoteArbCall(proc, object_getClass, window) != expectedWindowClass) continue;
                bool hidden = eagle_cutout_probe_read(ledger, window, "isHidden", 0, &read) != 0;
                if (!read) return eagle_island_native_fill_fail(context, "window-visibility");
                if (hidden) continue;
                if (windowCount == 2) { context->coverageLimited = true; continue; }
                indices[windowCount] = (int)i;
                windows[windowCount++] = eagle_native_background_retain(ledger, window);
            }
        }
        for (int i = 0; i < windowCount && eagle_cutout_probe_ready(ledger); i++) {
            EINF_OWNER(rootController, eagle_cutout_probe_own(ledger,
                eagle_cutout_probe_object(ledger, windows[i].object, "rootViewController", false), true));
            uint64_t seen[12] = {0}; int seenCount = 0;
            uint64_t root = rootController.object;
            rootController.object = 0; if (root) ledger->held--;
            EINF_OWNER(primary, eagle_cutout_probe_own(ledger,
                eagle_cutout_probe_controller(ledger, root, false, 0, seen, &seenCount), true));
            if (ledger->limitStop) return eagle_island_native_fill_fail(context, "controller-search-limited");
            if (!primary.object) continue;
            if (found) return eagle_island_native_fill_fail(context, "ambiguous-primary");
            context->owners[EINFController] = primary; primary.object = 0;
            selectedIndex = i; found = true;
        }
        if (!found || selectedIndex < 0 || !eagle_cutout_probe_ready(ledger))
            return eagle_island_native_fill_fail(context, "primary-not-found");
        context->owners[EINFWindow] = windows[selectedIndex]; windows[selectedIndex].object = 0;
        for (int i = 0; i < 2; i++) eagle_cutout_probe_drop(&windows[i]);
        ledger->windowIndex = indices[selectedIndex];
        if (!eagle_island_native_fill_parent_route(context))
            return eagle_island_native_fill_fail(context, "primary-parent-route");
        bool read = false;
        EINF_OWNER(rootView, eagle_native_background_object(ledger, context->owners[EINFController].object,
            "viewIfLoaded", 0, false, &read));
        if (!read || !rootView.object) return eagle_island_native_fill_fail(context, "primary-not-loaded");
        if (!eagle_native_background_read(proc, rootView.object, "isKindOfClass:", eagle_cached_class(proc, "UIView"), &read) || !read)
            return eagle_island_native_fill_fail(context, "primary-root-type");
        context->rootIdentity = rootView.object;
        context->rootClass = RemoteArbCall(proc, object_getClass, rootView.object);
        EINF_OWNER(parent, eagle_island_native_fill_parent(context, &read));
        if (!read || !parent.object) return eagle_island_native_fill_fail(context, "primary-parent");
        if (!eagle_native_background_read(proc, parent.object, "isKindOfClass:", eagle_cached_class(proc, "UIView"), &read) || !read)
            return eagle_island_native_fill_fail(context, "primary-parent-type");
        context->parentIdentity = parent.object;
        context->parentClass = RemoteArbCall(proc, object_getClass, parent.object);
        {
            EINF_OWNER(children, eagle_native_background_object(ledger, parent.object, "subviews", 0, true, &read));
            if (!read || !children.object ||
                eagle_native_background_read(proc, children.object, "count", 0, &read) <= 1 || !read)
                return eagle_island_native_fill_fail(context, "fixed-branch-missing");
            uint64_t branch = eagle_native_background_read(proc, children.object, "objectAtIndex:", 1, &read);
            if (!read || !branch) return eagle_island_native_fill_fail(context, "fixed-branch-unreadable");
            context->owners[EINFBranch] = eagle_native_background_retain(ledger, branch);
        }
        if (!eagle_island_native_fill_exact(proc, context->owners[EINFBranch].object, "UIView"))
            return eagle_island_native_fill_fail(context, "fixed-branch-class");
        uint64_t branchTag = eagle_native_background_read(proc, context->owners[EINFBranch].object, "tag", 0, &read);
        if (!read || eagle_island_native_fill_eagle_tag((NSInteger)branchTag))
            return eagle_island_native_fill_fail(context, "fixed-branch-owned-or-unreadable-tag");
        {
            EINF_OWNER(children, eagle_native_background_object(ledger, context->owners[EINFBranch].object,
                "subviews", 0, true, &read));
            if (!read || !children.object ||
                eagle_native_background_read(proc, children.object, "count", 0, &read) != 1 || !read)
                return eagle_island_native_fill_fail(context, "fixed-target-ambiguous");
            uint64_t target = eagle_native_background_read(proc, children.object, "objectAtIndex:", 0, &read);
            if (!read || !target) return eagle_island_native_fill_fail(context, "fixed-target-missing");
            context->owners[EINFTarget] = eagle_native_background_retain(ledger, target);
        }
        uint64_t target = context->owners[EINFTarget].object;
        if (!eagle_island_native_fill_exact(proc, target, "UIView") ||
            target == context->owners[EINFBranch].object || target == parent.object ||
            target == rootView.object || target == context->owners[EINFWindow].object)
            return eagle_island_native_fill_fail(context, "fixed-target-class-or-container");
        uint64_t targetTag = eagle_native_background_read(proc, target, "tag", 0, &read);
        if (!read || eagle_island_native_fill_eagle_tag((NSInteger)targetTag))
            return eagle_island_native_fill_fail(context, "fixed-target-owned-or-unreadable-tag");
        context->owners[EINFLayer] = eagle_native_background_object(ledger, target, "layer", 0, false, &read);
        if (!read || !eagle_island_native_fill_exact(proc, context->owners[EINFLayer].object, "CALayer"))
            return eagle_island_native_fill_fail(context, "fixed-layer-missing");
        eagle_island_trace("native.background.island.candidate",
            "propertyOnly=1 metadataOnly=1 beforeWrite=1 admittedPrimary=%s admittedTarget=UIView admittedLayer=CALayer windowIndex=%d coverageLimited=%d",
            context->primaryName, ledger->windowIndex, context->coverageLimited);
        return true;
    } @finally { for (int i = 0; i < 2; i++) eagle_cutout_probe_drop(&windows[i]); }
}

// Operation/Dispatch scopes belong to the public dispatcher; no count resets.
static int eagle_island_native_background_hidden(RemoteCall *proc, bool hidden) {
    if (!proc || !proc.creatingExtraThread) return -1;
    if (rc_runtime_ios_major_version() != 27) return -2;
    EagleCutoutProbe ledger = {.proc = proc, .windowIndex = -1};
    EagleIslandNativeFill context __attribute__((cleanup(eagle_island_native_fill_drop))) = {.ledger = &ledger};
    for (int i = 0; i < EINFCount; i++) context.owners[i].probe = &ledger;
    int result = -20; bool transactionEntered = false;
    @try {
        if (proc && proc.healthy && !proc.lastCallTimedOut &&
            eagle_island_native_fill_resolve(&context) && eagle_cutout_probe_ready(&ledger)) {
            transactionEntered = true;
            result = eagle_native_background_color_apply(&ledger,
                context.owners[EINFTarget].object, context.owners[EINFLayer].object,
                context.owners[EINFWindow].object, "eagle.native.background.island.v1", hidden,
                eagle_island_native_fill_revalidate, &context, 30);
        }
    } @catch (NSException *exception) { (void)exception; result = -24; }
    eagle_island_native_fill_drop(&context);
    if (!proc || !proc.healthy || proc.lastCallTimedOut) result = -3;
    else if (ledger.held || ledger.cleanupUnverified) result = -24;
    eagle_island_trace("native.background.island.result",
        "propertyOnly=1 result=%d requestedHidden=%d coverageLimited=%d transactionEntered=%d reason=%s mainCalls=%u criticalCalls=%u cleanupCalls=%u pendingOwned=%d peakOwned=%d visualEffect=unverified",
        result, hidden, context.coverageLimited, transactionEntered,
        context.guardReason ?: "guard-not-reached", gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount, gEagleRuntimeCache.cleanupCallCount,
        ledger.held, ledger.peakHeld);
    return result;
}

#undef EINF_OWNER

// End conditional Island own-background operation.



typedef struct {
    int discovered;
    int renderModeUpdated;
    int hiddenFallbackUpdated;
    int markedObjects;
    bool verified;
} EagleIslandGainMapResult;

static uint64_t eagle_island_associated_value(RemoteCall *proc,
                                              uint64_t object,
                                              const char *keyName) {
    uint64_t key = remote_sel(proc, keyName);
    return key && object
        ? RemoteArbCall(proc, objc_getAssociatedObject, object, key)
        : 0;
}

static void eagle_island_associate(RemoteCall *proc,
                                   uint64_t object,
                                   const char *keyName,
                                   uint64_t value,
                                   uintptr_t policy) {
    uint64_t key = remote_sel(proc, keyName);
    if (!key || !object) return;
    RemoteArbCall(
        proc,
        objc_setAssociatedObject,
        object,
        key,
        value,
        policy
    );
}

static uint64_t eagle_remote_global_object(RemoteCall *proc,
                                           const char *symbolName) {
    if (!proc || !symbolName || !symbolName[0]) return 0;
    uint64_t remoteName = remote_alloc_str(proc, symbolName);
    if (!remoteName) return 0;
    uint64_t symbolAddress = RemoteArbCall(
        proc, dlsym, (uint64_t)-2, remoteName);
    if (!proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, remoteName);
    return symbolAddress ? [proc remoteRead64From:symbolAddress] : 0;
}

static uint64_t eagle_springboard_windows(RemoteCall *proc) {
    uint64_t appClass = eagle_cached_class(proc, "UIApplication");
    uint64_t app = eagle_island_ui_msg(proc, appClass, "sharedApplication", 0, 0, 0, 0);
    return eagle_island_ui_msg(proc, app, "windows", 0, 0, 0, 0);
}

static void eagle_append_unique_pointer(uint64_t *output,
                                        int *count,
                                        int capacity,
                                        uint64_t candidate) {
    if (!output || !count || !candidate || *count >= capacity) return;
    for (int index = 0; index < *count; index++) {
        if (output[index] == candidate) return;
    }
    output[(*count)++] = candidate;
}

static uint64_t eagle_visible_aperture_window(RemoteCall *proc) {
    uint64_t windows = eagle_springboard_windows(proc);
    uint64_t apertureWindowClass = eagle_cached_class(proc, "SBSystemApertureWindow");
    uint64_t count = eagle_main_msg(proc, windows, "count", 0, 0, 0, 0);
    // SpringBoard normally owns only a handful of windows. Keep a hard budget
    // so a corrupted/stale array can never produce a watchdog-length series of
    // synchronous NSInvocations.
    if (count > 16) count = 16;
    for (uint64_t index = 0;
         windows && apertureWindowClass && index < count;
         index++) {
        uint64_t window = eagle_main_msg(
            proc, windows, "objectAtIndex:", index, 0, 0, 0);
        bool matches = window && eagle_main_msg(
            proc,
            window,
            "isKindOfClass:",
            apertureWindowClass,
            0,
            0,
            0
        );
        bool hidden = matches && eagle_main_msg(
            proc, window, "isHidden", 0, 0, 0, 0);
        if (matches && !hidden) return window;
    }
    return 0;
}

// Collect only visible instances of the exact SBSystemApertureWindow class.
// SpringBoard commonly uses distinct windows for the primary adaptive surface
// and the Magicians Curtain/gain-map surface. Treating the first one as both
// hosts made Tint unavailable even though both exact hosts were live. Each
// returned pointer carries +1 ownership and must be released by the caller.
static int eagle_retain_visible_aperture_windows(RemoteCall *proc,
                                                 uint64_t *output,
                                                 int capacity) {
    if (!proc || !output || capacity <= 0 || !proc.healthy) return 0;
    // SpringBoard exposes one primary and one Curtain aperture window on the
    // supported phones. UIKit appends these system windows after its general
    // windows, so inspect newest-to-oldest and stop after those two exact
    // hosts instead of messaging every one of the 16 entries seen on device.
    int targetCapacity = MIN(capacity, 2);
    uint64_t windows = eagle_springboard_windows(proc);
    uint64_t apertureWindowClass = eagle_cached_class(
        proc, "SBSystemApertureWindow");
    uint64_t count = eagle_main_msg(
        proc, windows, "count", 0, 0, 0, 0);
    if (count > 16) count = 16;
    int found = 0;
    int inspected = 0;
    for (int64_t index = (int64_t)count - 1;
         windows && apertureWindowClass && index >= 0 &&
             found < targetCapacity &&
             proc.healthy && !proc.lastCallTimedOut;
         index--) {
        inspected++;
        uint64_t candidate = eagle_main_msg(
            proc, windows, "objectAtIndex:", (uint64_t)index, 0, 0, 0);
        uint64_t retained = candidate
            ? eagle_main_msg(proc, candidate, "retain", 0, 0, 0, 0)
            : 0;
        uint64_t actualClass = retained
            ? RemoteArbCall(proc, object_getClass, retained)
            : 0;
        bool matches = actualClass && actualClass == apertureWindowClass;
        bool visibilityRead = false;
        bool stillVisible = retained && matches && !eagle_main_read(
            proc,
            retained,
            "isHidden",
            0,
            0,
            0,
            0,
            &visibilityRead
        ) && visibilityRead;
        if (retained && stillVisible) {
            output[found++] = retained;
        } else if (retained && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
    }
    eagle_island_trace(
        "native.discovery",
        "apertureWindows=%d inspected=%d total=%llu order=reverse cap=%d visibleExactOnly=1",
        found,
        inspected,
        count,
        targetCapacity
    );
    return found;
}

static uint64_t eagle_find_direct_curtain_controller(
    RemoteCall *proc,
    uint64_t apertureWindow
) {
    if (!proc || !apertureWindow) return 0;
    static const char *controllerClassNames[] = {
        "SBSystemApertureCurtainViewController",
        "_SBSystemApertureCurtainViewController",
    };
    int visited = 0;
    uint64_t retained = eagle_retain_aperture_controller_from_window(
        proc,
        apertureWindow,
        controllerClassNames,
        sizeof(controllerClassNames) / sizeof(controllerClassNames[0]),
        &visited
    );
    if (retained) {
        eagle_island_trace(
            "tint.discovery",
            "curtain=ready route=aperture-controller-tree visited=%d",
            visited
        );
        return retained;
    }

    static const char *ownerClassNames[] = {
        "SBSystemApertureController",
        "SBSystemApertureManager",
    };
    static const char *curtainSelectors[] = {
        "systemApertureCurtainViewController",
        "_systemApertureCurtainViewController",
        "curtainViewController",
        "_curtainViewController",
        "activeCurtainViewController",
    };
    for (size_t classIndex = 0;
         classIndex < sizeof(ownerClassNames) / sizeof(ownerClassNames[0]);
         classIndex++) {
        uint64_t ownerClass = eagle_cached_class(proc, ownerClassNames[classIndex]);
        uint64_t owner = eagle_main_msg(
            proc, ownerClass, "sharedInstance", 0, 0, 0, 0);
        if (!owner) owner = eagle_main_msg(
            proc, ownerClass, "sharedController", 0, 0, 0, 0);
        for (size_t selectorIndex = 0;
             owner && selectorIndex <
                 sizeof(curtainSelectors) / sizeof(curtainSelectors[0]);
            selectorIndex++) {
            uint64_t controller = eagle_main_msg(
                proc, owner, curtainSelectors[selectorIndex], 0, 0, 0, 0);
            uint64_t retained = eagle_retain_aperture_controller_candidate(
                    proc,
                    controller,
                    apertureWindow,
                    controllerClassNames,
                    sizeof(controllerClassNames) /
                        sizeof(controllerClassNames[0])
                );
            if (!retained) continue;
            eagle_island_trace(
                "tint.discovery",
                "curtain=ready route=owner selector=%s",
                curtainSelectors[selectorIndex]
            );
            return retained;
        }
    }

    eagle_island_trace(
        "tint.discovery",
        "curtain=%s route=aperture-controller-tree visited=%d publicClass=%d privateClass=%d",
        retained ? "ready" : "missing",
        visited,
        eagle_cached_class(proc, controllerClassNames[0]) != 0,
        eagle_cached_class(proc, controllerClassNames[1]) != 0
    );
    if (retained) return retained;
    return 0;
}

static bool eagle_append_direct_gain_map(RemoteCall *proc,
                                         uint64_t candidate,
                                         uint64_t anchor,
                                         uint64_t apertureWindow,
                                         uint64_t *output,
                                         int *count,
                                         int capacity) {
    static const char *gainMapClassNames[] = {
        "_SBGainMapView",
        "SBGainMapView",
    };
    if (!candidate || !anchor || !output || !count || *count >= capacity) {
        return false;
    }
    uint64_t retained = eagle_main_msg(
        proc, candidate, "retain", 0, 0, 0, 0);
    if (!retained || !proc.healthy || proc.lastCallTimedOut) return false;
    bool exactGainMap = eagle_is_exact_remote_class(
        proc,
        retained,
        gainMapClassNames,
        sizeof(gainMapClassNames) / sizeof(gainMapClassNames[0]));
    uint64_t window = eagle_main_msg(
        proc, retained, "window", 0, 0, 0, 0);
    bool descendant = eagle_main_msg(
        proc, retained, "isDescendantOfView:", anchor, 0, 0, 0) != 0;
    if (!exactGainMap || window != apertureWindow || !descendant) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
        return false;
    }
    for (int index = 0; index < *count; index++) {
        if (output[index] == retained) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
            return true;
        }
    }
    output[(*count)++] = retained;
    return true;
}

static bool eagle_append_direct_curtain_substitute(RemoteCall *proc,
                                                    uint64_t candidate,
                                                    uint64_t anchor,
                                                    uint64_t apertureWindow,
                                                    uint64_t *output,
                                                    int *count,
                                                    int capacity) {
    if (!proc || !candidate || !anchor || !apertureWindow || !output ||
        !count || *count >= capacity) return false;
    // _clonedGainMapSubstituteView is intentionally a concrete UIView in
    // SpringBoard, not a _SBGainMapView. Accept it only through that exact ivar
    // role and only when its runtime class is exactly UIView; accepting an
    // arbitrary UIView subclass here could hide music/timer content.
    uint64_t retained = eagle_main_msg(
        proc, candidate, "retain", 0, 0, 0, 0);
    if (!retained || !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t actualClass = RemoteArbCall(proc, object_getClass, retained);
    uint64_t uiViewClass = eagle_cached_class(proc, "UIView");
    if (!actualClass || actualClass != uiViewClass) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
        return false;
    }
    uint64_t window = eagle_main_msg(
        proc, retained, "window", 0, 0, 0, 0);
    bool descendant = eagle_main_msg(
        proc, retained, "isDescendantOfView:", anchor, 0, 0, 0) != 0;
    if (window != apertureWindow || !descendant) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
        return false;
    }
    for (int index = 0; index < *count; index++) {
        if (output[index] == retained) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
            return true;
        }
    }
    output[(*count)++] = retained;
    return true;
}

// Resolve only the Magicians Curtain view owned by the exact Curtain
// controller. iOS 18.6 keeps _gainMapView on this object, not necessarily on
// controller.view. Search direct selectors and at most four immediate
// children; never recurse into the mutable aperture UIView tree.
static uint64_t eagle_retain_magicians_curtain_view(RemoteCall *proc,
                                                     uint64_t controller,
                                                     uint64_t apertureWindow) {
    if (!proc || !controller || !apertureWindow) return 0;
    static const char *classNames[] = {
        "_SBSystemApertureMagiciansCurtainView",
        "SBSystemApertureMagiciansCurtainView",
        "_SBSystemApertureGainMapView",
        "SBSystemApertureGainMapView",
    };
    uint64_t rootCandidate = eagle_main_msg(
        proc, controller, "view", 0, 0, 0, 0);
    uint64_t root = rootCandidate
        ? eagle_main_msg(proc, rootCandidate, "retain", 0, 0, 0, 0)
        : 0;
    if (!root || eagle_main_msg(
            proc, root, "window", 0, 0, 0, 0) != apertureWindow) {
        if (root && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, root, "release", 0, 0, 0, 0);
        }
        return 0;
    }
    if (eagle_is_exact_remote_class(
            proc,
            root,
            classNames,
            sizeof(classNames) / sizeof(classNames[0]))) {
        eagle_island_trace(
            "tint.discovery", "magiciansCurtain=ready route=controller-view");
        return root;
    }

    static const char *selectorNames[] = {
        "magiciansCurtainView",
        "_magiciansCurtainView",
        "gainMapView",
        "_gainMapView",
    };
    for (size_t index = 0;
         index < sizeof(selectorNames) / sizeof(selectorNames[0]);
         index++) {
        uint64_t candidate = eagle_main_msg(
            proc, controller, selectorNames[index], 0, 0, 0, 0);
        if (!candidate) candidate = eagle_main_msg(
            proc, root, selectorNames[index], 0, 0, 0, 0);
        uint64_t retained = candidate
            ? eagle_main_msg(proc, candidate, "retain", 0, 0, 0, 0)
            : 0;
        bool matches = retained && eagle_is_exact_remote_class(
            proc,
            retained,
            classNames,
            sizeof(classNames) / sizeof(classNames[0]));
        uint64_t window = matches
            ? eagle_main_msg(proc, retained, "window", 0, 0, 0, 0)
            : 0;
        bool owned = matches && eagle_main_msg(
            proc, retained, "isDescendantOfView:", root, 0, 0, 0) != 0;
        if (matches && window == apertureWindow && owned) {
            eagle_main_msg(proc, root, "release", 0, 0, 0, 0);
            eagle_island_trace(
                "tint.discovery",
                "magiciansCurtain=ready route=exact-selector selector=%s",
                selectorNames[index]
            );
            return retained;
        }
        if (retained && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
    }

    uint64_t subviews = eagle_main_msg(
        proc, root, "subviews", 0, 0, 0, 0);
    uint64_t count = subviews
        ? eagle_main_msg(proc, subviews, "count", 0, 0, 0, 0)
        : 0;
    if (count > 4) count = 4;
    for (uint64_t index = 0; index < count; index++) {
        uint64_t candidate = eagle_main_msg(
            proc, subviews, "objectAtIndex:", index, 0, 0, 0);
        uint64_t retained = candidate
            ? eagle_main_msg(proc, candidate, "retain", 0, 0, 0, 0)
            : 0;
        bool matches = retained && eagle_is_exact_remote_class(
            proc,
            retained,
            classNames,
            sizeof(classNames) / sizeof(classNames[0]));
        uint64_t window = matches
            ? eagle_main_msg(proc, retained, "window", 0, 0, 0, 0)
            : 0;
        bool owned = matches && eagle_main_msg(
            proc, retained, "isDescendantOfView:", root, 0, 0, 0) != 0;
        if (matches && window == apertureWindow && owned) {
            eagle_main_msg(proc, root, "release", 0, 0, 0, 0);
            eagle_island_trace(
                "tint.discovery",
                "magiciansCurtain=ready route=direct-child index=%llu",
                index
            );
            return retained;
        }
        if (retained && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, retained, "release", 0, 0, 0, 0);
        }
    }
    if (proc.healthy && !proc.lastCallTimedOut) {
        eagle_main_msg(proc, root, "release", 0, 0, 0, 0);
    }
    eagle_island_trace(
        "tint.discovery", "magiciansCurtain=missing route=bounded-direct");
    return 0;
}

static int eagle_collect_island_gain_map_views_in_window(
    RemoteCall *proc,
    uint64_t apertureWindow,
    uint64_t *output,
    int capacity
) {
    if (!proc || !apertureWindow || !output || capacity <= 0) return 0;
    uint64_t controller = eagle_find_direct_curtain_controller(
        proc, apertureWindow);
    uint64_t anchor = controller
        ? eagle_retain_magicians_curtain_view(
            proc, controller, apertureWindow)
        : 0;
    if (!anchor) {
        if (controller && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
        }
        eagle_island_trace(
            "tint.discovery", "gainMapViews=0 route=direct-no-curtain");
        return 0;
    }

    int found = 0;
    static const char *gainMapSelectorNames[] = {
        "gainMapView",
        "_gainMapView",
    };
    for (size_t selectorIndex = 0;
         selectorIndex < sizeof(gainMapSelectorNames) /
             sizeof(gainMapSelectorNames[0]) &&
             found < capacity;
         selectorIndex++) {
        uint64_t candidate = eagle_main_msg(
            proc,
            anchor,
            gainMapSelectorNames[selectorIndex],
            0,
            0,
            0,
            0
        );
        eagle_append_direct_gain_map(
            proc,
            candidate,
            anchor,
            apertureWindow,
            output,
            &found,
            capacity
        );
    }

    // The iOS 18.6 Curtain view keeps its gain-map references as private
    // ivars. Query only the two exact, known names on this retained controller
    // view, then require the candidate to be _SBGainMapView/SBGainMapView,
    // live in the same aperture window and descended from the same anchor.
    // No ivar enumeration, KVC fallback, view traversal or raw-address scan is
    // permitted here.
    uint64_t anchorClass = RemoteArbCall(proc, object_getClass, anchor);
    if (anchorClass && found < capacity) {
        uint64_t candidate = eagle_remote_object_ivar(
            proc, anchor, anchorClass, "_gainMapView");
        eagle_append_direct_gain_map(
            proc,
            candidate,
            anchor,
            apertureWindow,
            output,
            &found,
            capacity
        );
    }
    if (anchorClass && found < capacity) {
        uint64_t substitute = eagle_remote_object_ivar(
            proc,
            anchor,
            anchorClass,
            "_clonedGainMapSubstituteView"
        );
        eagle_append_direct_curtain_substitute(
            proc,
            substitute,
            anchor,
            apertureWindow,
            output,
            &found,
            capacity
        );
    }
    if (proc.healthy && !proc.lastCallTimedOut) {
        eagle_main_msg(proc, anchor, "release", 0, 0, 0, 0);
        eagle_main_msg(proc, controller, "release", 0, 0, 0, 0);
    }
    eagle_island_trace(
        "tint.discovery",
        "gainMapViews=%d route=exact-selectors+ivars traversal=disabled",
        found
    );
    return found;
}

static int eagle_collect_island_gain_map_views(RemoteCall *proc,
                                               uint64_t preferredWindow,
                                               uint64_t *output,
                                               int capacity) {
    if (!proc || !output || capacity <= 0) return 0;
    int found = preferredWindow
        ? eagle_collect_island_gain_map_views_in_window(
            proc, preferredWindow, output, capacity)
        : 0;
    if (found > 0 || !proc.healthy || proc.lastCallTimedOut ||
        gEagleRuntimeCache.budgetExceeded) return found;

    uint64_t windows[4] = {0};
    int windowCount = eagle_retain_visible_aperture_windows(
        proc, windows, 4);
    int triedAlternate = 0;
    for (int index = 0;
         index < windowCount && found == 0 && proc.healthy &&
             !proc.lastCallTimedOut && !gEagleRuntimeCache.budgetExceeded;
         index++) {
        if (windows[index] == preferredWindow) continue;
        triedAlternate++;
        found = eagle_collect_island_gain_map_views_in_window(
            proc, windows[index], output, capacity);
    }
    for (int index = 0; index < windowCount; index++) {
        if (windows[index] && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_msg(proc, windows[index], "release", 0, 0, 0, 0);
        }
    }
    eagle_island_trace(
        "tint.discovery",
        "gainMapViews=%d preferred=%d alternateWindows=%d",
        found,
        preferredWindow != 0,
        triedAlternate
    );
    return found;
}

static bool eagle_collect_direct_island_tint_targets(
    RemoteCall *proc,
    uint64_t preferredWindow,
    uint64_t *views,
    int capacity,
    int *countOut
) {
    if (countOut) *countOut = 0;
    if (!proc || !views || capacity <= 0) return false;
    int count = eagle_collect_island_gain_map_views(
        proc, preferredWindow, views, capacity);
    if (countOut) *countOut = count;
    bool capable = false;
    for (int index = 0; index < count; index++) {
        uint64_t view = views[index];
        uint64_t layer = eagle_main_responds(proc, view, "gainMapLayer")
            ? eagle_main_msg(proc, view, "gainMapLayer", 0, 0, 0, 0)
            : eagle_main_msg(proc, view, "layer", 0, 0, 0, 0);
        bool renderCapable = layer &&
            eagle_main_responds(proc, layer, "setRenderMode:") &&
            eagle_main_responds(proc, layer, "renderMode");
        bool hiddenCapable = eagle_main_responds(proc, view, "setHidden:") &&
            eagle_main_responds(proc, view, "isHidden");
        capable = capable || renderCapable || hiddenCapable;
    }
    eagle_island_trace(
        "tint.preflight",
        "directTargets=%d capable=%d retained=1 traversal=disabled",
        count,
        capable
    );
    return capable;
}

static bool eagle_remote_objects_equal(RemoteCall *proc,
                                       uint64_t left,
                                       uint64_t right) {
    if (!left || !right) return left == right;
    return eagle_main_msg(proc, left, "isEqual:", right, 0, 0, 0) != 0;
}

static uint64_t eagle_island_gainmap_marker_host(RemoteCall *proc) {
    uint64_t appClass = eagle_cached_class(proc, "UIApplication");
    return eagle_main_msg(
        proc, appClass, "sharedApplication", 0, 0, 0, 0);
}

// Glow, Pulse and Rainbow do not need to rediscover the Magicians Curtain
// unless a previous verified Tint operation left an owned snapshot. On the
// physical iOS 18.6.2 trace, doing that full discovery with expectedTint=0
// consumed most of the bounded main-thread session immediately before the
// fallback attach. The associated marker is Eagle-owned and is therefore the
// authoritative, constant-time answer.
static bool eagle_island_gainmap_restore_needed(RemoteCall *proc,
                                                bool *readSucceededOut) {
    if (readSucceededOut) *readSucceededOut = false;
    uint64_t appClass = eagle_cached_class(proc, "UIApplication");
    bool markerHostRead = false;
    uint64_t markerHost = eagle_main_read(
        proc,
        appClass,
        "sharedApplication",
        0,
        0,
        0,
        0,
        &markerHostRead
    );
    uint64_t snapshot = markerHost
        ? eagle_island_associated_value(
            proc,
            markerHost,
            "eagle.island.gainmap.window.snapshot")
        : 0;
    // Include the associated-object read itself in the transport verdict. A
    // healthy sharedApplication response followed by a failed marker read is
    // not evidence that no Tint snapshot exists.
    bool readSucceeded = markerHostRead && markerHost && proc.healthy &&
        !proc.lastCallTimedOut && !gEagleRuntimeCache.budgetExceeded;
    eagle_island_trace(
        "tint.restore.preflight",
        "needed=%d read=%d calls=%u budget=%d",
        snapshot != 0,
        readSucceeded,
        gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.budgetExceeded
    );
    if (readSucceededOut) *readSucceededOut = readSucceeded;
    return snapshot != 0;
}

// Tint selects QuartzCore's explicit None render mode. Glow/Pulse/Rainbow and
// Remove restore only objects carrying Eagle's marker, using their exact saved
// value (including nil) and clearing the snapshot only after read-back.
// Consume the caller's retained targets exactly once. Keeping the verified
// objects alive from preflight through mutation avoids a second controller /
// window discovery pass and closes the transition race between capability
// detection and Apply.
static EagleIslandGainMapResult eagle_set_island_gain_map_tint_with_targets(
    RemoteCall *proc,
    uint64_t *gainMapViews,
    int discovered,
    bool tintEnabled
) {
    EagleIslandGainMapResult result = {0};
    result.discovered = MAX(0, MIN(discovered, 4));
    uint64_t markerHost = eagle_island_gainmap_marker_host(proc);
    if (!markerHost) {
        for (int index = 0; index < result.discovered; index++) {
            if (gainMapViews[index] && proc.healthy &&
                !proc.lastCallTimedOut) {
                eagle_main_msg(
                    proc, gainMapViews[index], "release", 0, 0, 0, 0);
            }
        }
        return result;
    }
    uint64_t windowSnapshot = eagle_island_associated_value(
        proc, markerHost, "eagle.island.gainmap.window.snapshot");
    bool expectedTintState = windowSnapshot != 0;
    uint64_t noneMode = tintEnabled
        ? eagle_remote_global_object(proc, "kCAGainMapLayerRenderModeNone")
        : 0;
    if (result.discovered == 0) {
        for (int index = 0; index < result.discovered; index++) {
            eagle_main_msg(
                proc, gainMapViews[index], "release", 0, 0, 0, 0);
        }
        result.verified = !tintEnabled && !expectedTintState;
        eagle_island_trace(
            "tint.gainmap",
            "enabled=%d discovered=%d expected=%d noneConstant=%d verified=%d",
            tintEnabled,
            result.discovered,
            expectedTintState,
            noneMode != 0,
            result.verified
        );
        return result;
    }

    uint64_t numberClass = eagle_cached_class(proc, "NSNumber");
    uint64_t nullClass = eagle_cached_class(proc, "NSNull");
    uint64_t nullObject = eagle_main_msg(proc, nullClass, "null", 0, 0, 0, 0);
    if (tintEnabled && !windowSnapshot) {
        windowSnapshot = eagle_main_msg(
            proc,
            numberClass,
            "numberWithBool:",
            1,
            0,
            0,
            0
        );
        if (!windowSnapshot) {
            for (int index = 0; index < result.discovered; index++) {
                eagle_main_msg(
                    proc, gainMapViews[index], "release", 0, 0, 0, 0);
            }
            return result;
        }
        eagle_island_associate(
            proc,
            markerHost,
            "eagle.island.gainmap.window.snapshot",
            windowSnapshot,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
        expectedTintState = true;
    }

    bool allVerified = true;
    for (int index = 0; index < result.discovered; index++) {
        uint64_t view = gainMapViews[index];
        uint64_t liveWindow = eagle_main_msg(
            proc, view, "window", 0, 0, 0, 0);
        uint64_t apertureWindowClass = eagle_cached_class(
            proc, "SBSystemApertureWindow");
        uint64_t liveWindowClass = liveWindow
            ? RemoteArbCall(proc, object_getClass, liveWindow)
            : 0;
        bool windowExact = liveWindowClass && apertureWindowClass &&
            liveWindowClass == apertureWindowClass;
        bool windowVisible = windowExact && !eagle_main_msg(
            proc, liveWindow, "isHidden", 0, 0, 0, 0);
        if (!windowVisible || !proc.healthy || proc.lastCallTimedOut) {
            allVerified = false;
            if (proc.healthy && !proc.lastCallTimedOut) {
                eagle_main_msg(proc, view, "release", 0, 0, 0, 0);
            }
            continue;
        }
        uint64_t layer = eagle_main_responds(proc, view, "gainMapLayer")
            ? eagle_main_msg(proc, view, "gainMapLayer", 0, 0, 0, 0)
            : eagle_main_msg(proc, view, "layer", 0, 0, 0, 0);
        bool renderVerified = false;
        bool hiddenVerified = false;
        uint64_t renderSnapshot = layer
            ? eagle_island_associated_value(
                proc, layer, "eagle.island.gainmap.render.snapshot")
            : 0;
        uint64_t hiddenSnapshot = eagle_island_associated_value(
            proc, view, "eagle.island.gainmap.hidden.snapshot");
        bool hadRenderSnapshot = renderSnapshot != 0;
        bool hadHiddenSnapshot = hiddenSnapshot != 0;

        if (layer &&
            eagle_main_responds(proc, layer, "setRenderMode:") &&
            eagle_main_responds(proc, layer, "renderMode") &&
            (tintEnabled || renderSnapshot)) {
            if (tintEnabled && !renderSnapshot) {
                uint64_t originalMode = eagle_main_msg(
                    proc, layer, "renderMode", 0, 0, 0, 0);
                renderSnapshot = originalMode ? originalMode : nullObject;
                eagle_island_associate(
                    proc,
                    layer,
                    "eagle.island.gainmap.render.snapshot",
                    renderSnapshot,
                    OBJC_ASSOCIATION_RETAIN_NONATOMIC
                );
                hadRenderSnapshot = renderSnapshot != 0;
            }
            uint64_t targetMode = tintEnabled
                ? 0
                : (eagle_remote_objects_equal(proc, renderSnapshot, nullObject)
                   ? 0
                   : renderSnapshot);
            eagle_main_msg(
                proc, layer, "setRenderMode:", targetMode, 0, 0, 0);
            uint64_t readback = eagle_main_msg(
                proc, layer, "renderMode", 0, 0, 0, 0);
            renderVerified = eagle_remote_objects_equal(
                proc, readback, targetMode);
            // The known Dynamic Island intervention uses nil. Some QuartzCore
            // builds normalize that to the exported explicit None object, so
            // retry with the constant only when nil did not stick.
            if (tintEnabled && !renderVerified && noneMode) {
                targetMode = noneMode;
                eagle_main_msg(
                    proc, layer, "setRenderMode:", targetMode, 0, 0, 0);
                readback = eagle_main_msg(
                    proc, layer, "renderMode", 0, 0, 0, 0);
                renderVerified = eagle_remote_objects_equal(
                    proc, readback, targetMode);
            }
            if (renderVerified) {
                result.renderModeUpdated++;
                if (!tintEnabled) {
                    eagle_island_associate(
                        proc,
                        layer,
                        "eagle.island.gainmap.render.snapshot",
                        0,
                        OBJC_ASSOCIATION_RETAIN_NONATOMIC
                    );
                }
            }
        }

        if (((tintEnabled && !renderVerified) ||
             (!tintEnabled && hiddenSnapshot)) &&
            eagle_main_responds(proc, view, "setHidden:") &&
            eagle_main_responds(proc, view, "isHidden")) {
            if (tintEnabled && !hiddenSnapshot) {
                bool originalHidden = eagle_main_msg(
                    proc, view, "isHidden", 0, 0, 0, 0) != 0;
                hiddenSnapshot = eagle_main_msg(
                    proc,
                    numberClass,
                    "numberWithBool:",
                    originalHidden,
                    0,
                    0,
                    0
                );
                if (hiddenSnapshot) {
                    eagle_island_associate(
                        proc,
                        view,
                        "eagle.island.gainmap.hidden.snapshot",
                        hiddenSnapshot,
                        OBJC_ASSOCIATION_RETAIN_NONATOMIC
                    );
                    hadHiddenSnapshot = true;
                }
            }
            if (hiddenSnapshot) {
                bool targetHidden = tintEnabled;
                if (!tintEnabled) {
                    targetHidden = eagle_main_msg(
                        proc, hiddenSnapshot, "boolValue", 0, 0, 0, 0) != 0;
                }
                eagle_main_msg(
                    proc, view, "setHidden:", targetHidden, 0, 0, 0);
                bool readback = eagle_main_msg(
                    proc, view, "isHidden", 0, 0, 0, 0) != 0;
                hiddenVerified = readback == targetHidden;
                if (hiddenVerified) {
                    result.hiddenFallbackUpdated++;
                    if (!tintEnabled) {
                        eagle_island_associate(
                            proc,
                            view,
                            "eagle.island.gainmap.hidden.snapshot",
                            0,
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC
                        );
                    }
                }
            }
        }

        bool hadSnapshot = hadRenderSnapshot || hadHiddenSnapshot;
        if (hadSnapshot) result.markedObjects++;
        bool objectVerified = tintEnabled
            ? (renderVerified || hiddenVerified)
            : ((!hadRenderSnapshot || renderVerified) &&
               (!hadHiddenSnapshot || hiddenVerified));
        allVerified = allVerified && objectVerified;
        eagle_main_msg(proc, view, "release", 0, 0, 0, 0);
    }
    result.verified = tintEnabled
        ? (allVerified &&
           result.renderModeUpdated + result.hiddenFallbackUpdated > 0)
        : (allVerified &&
           (!expectedTintState || result.markedObjects > 0 ||
            result.discovered > 0));
    if (!tintEnabled && result.verified && windowSnapshot) {
        eagle_island_associate(
            proc,
            markerHost,
            "eagle.island.gainmap.window.snapshot",
            0,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }
    eagle_island_trace(
        "tint.gainmap",
        "enabled=%d discovered=%d expectedTint=%d marked=%d renderMode=%d hiddenFallback=%d verified=%d",
        tintEnabled,
        result.discovered,
        expectedTintState,
        result.markedObjects,
        result.renderModeUpdated,
        result.hiddenFallbackUpdated,
        result.verified
    );
    return result;
}

static EagleIslandGainMapResult eagle_set_island_gain_map_tint(
    RemoteCall *proc,
    uint64_t preferredWindow,
    bool tintEnabled
) {
    uint64_t targets[4] = {0};
    int discovered = eagle_collect_island_gain_map_views(
        proc, preferredWindow, targets, 4);
    return eagle_set_island_gain_map_tint_with_targets(
        proc, targets, discovered, tintEnabled);
}

static int eagle_collect_island_content_views(RemoteCall *proc,
                                              uint64_t *output,
                                              int capacity) {
    if (!proc || !output || capacity <= 0) return 0;
    uint64_t windows = eagle_springboard_windows(proc);
    if (!windows ||
        !eagle_remote_responds(proc, windows, "count") ||
        !eagle_remote_responds(proc, windows, "objectAtIndex:")) {
        return 0;
    }

    static const char *primaryClassNames[] = {
        "_SBSystemApertureContainerViewContentView",
        "SBSystemApertureContainerViewContentView",
    };
    static const char *compatibilityClassNames[] = {
        "_SBSystemApertureBackgroundView",
        "SBSystemApertureBackgroundView",
    };
    uint64_t apertureWindowClass = remote_getClass(proc, "SBSystemApertureWindow");
    uint64_t windowCount = remote_msg(proc, windows, remote_sel(proc, "count"), 0, 0, 0, 0);
    if (windowCount > 64) windowCount = 64;
    int found = 0;

    // Prefer the exact content view used by SpringBoard. Only look for the
    // broader background classes when that class does not exist on this iOS
    // build; styling both creates a doubled outline.
    for (int classGroup = 0; classGroup < 2 && found == 0; classGroup++) {
        const char **classNames = classGroup == 0
            ? primaryClassNames
            : compatibilityClassNames;
        size_t classNameCount = classGroup == 0
            ? sizeof(primaryClassNames) / sizeof(primaryClassNames[0])
            : sizeof(compatibilityClassNames) / sizeof(compatibilityClassNames[0]);

        // First search the dedicated aperture windows. Only if they expose no
        // matching surface do we walk the remaining SpringBoard windows.
        for (int windowPass = 0; windowPass < 2 && found == 0; windowPass++) {
            for (uint64_t windowIndex = 0;
                 windowIndex < windowCount && found < capacity;
                 windowIndex++) {
                uint64_t window = remote_msg(
                    proc,
                    windows,
                    remote_sel(proc, "objectAtIndex:"),
                    windowIndex,
                    0,
                    0,
                    0
                );
                if (!window) continue;
                bool isApertureWindow = apertureWindowClass && remote_msg(
                    proc,
                    window,
                    remote_sel(proc, "isKindOfClass:"),
                    apertureWindowClass,
                    0,
                    0,
                    0
                );
                if ((windowPass == 0 && !isApertureWindow) ||
                    (windowPass == 1 && isApertureWindow)) continue;

                for (size_t classIndex = 0;
                     classIndex < classNameCount;
                     classIndex++) {
                    uint64_t contentClass = remote_getClass(proc, classNames[classIndex]);
                    if (!contentClass) continue;
                    enum { temporaryCapacity = 32 };
                    uint64_t temporary[temporaryCapacity];
                    int count = eagle_collect_remote_views(
                        proc,
                        window,
                        contentClass,
                        temporary,
                        MIN(temporaryCapacity, capacity - found)
                    );
                    for (int index = 0; index < count; index++) {
                        eagle_append_unique_pointer(output, &found, capacity, temporary[index]);
                    }
                }
            }
        }
    }
    printf("(eagle.island) direct content surfaces=%d\n", found);
    return found;
}

static uint64_t eagle_find_island_fallback_parent(RemoteCall *proc) {
    // A fallback Aura is global only when it lives in the exact System
    // Aperture window. Never attach it to an arbitrary key/status-bar window:
    // those hosts can disappear during app transitions and previously caused
    // both false success and SpringBoard instability.
    uint64_t window = eagle_visible_aperture_window(proc);
    if (window) return window;
    gEagleIslandFallbackError = -2;
    eagle_island_trace(
        "host.reject",
        "reason=no-visible-aperture-window ios=%ld unverifiedFallbacks=disabled",
        (long)rc_runtime_ios_major_version()
    );
    return 0;
}

// iOS 16 candidate: retain one exact, visible System Aperture window and
// require a readable coordinate space before any Eagle tag is changed. The
// caller owns the returned +1 reference for the entire transaction.
static uint64_t eagle_ios16_island_host(RemoteCall *proc) {
    if (!proc || !proc.creatingExtraThread || !proc.healthy ||
        proc.lastCallTimedOut || !rc_runtime_is_ios16()) return 0;
    uint64_t windows[1] = {0};
    if (eagle_retain_visible_aperture_windows(proc, windows, 1) != 1) {
        eagle_island_trace("ios16.host", "ready=0 reason=no-exact-visible-window noMutation=1");
        return 0;
    }
    uint64_t window = windows[0];
    CGRect bounds = CGRectZero;
    bool boundsRead = eagle_main_get_struct(
        proc, window, "bounds", &bounds, sizeof(bounds));
    bool ready = boundsRead && isfinite(bounds.size.width) &&
        isfinite(bounds.size.height) &&
        bounds.size.width >= 250.0 && bounds.size.width <= 600.0 &&
        bounds.size.height >= 20.0 && bounds.size.height <= 1500.0 &&
        proc.healthy && !proc.lastCallTimedOut;
    eagle_island_trace(
        "ios16.host",
        "ready=%d exact=1 visible=1 boundsRead=%d bounds=%.1fx%.1f noMutation=%d",
        ready, boundsRead, bounds.size.width, bounds.size.height, !ready);
    if (!ready) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, window);
        }
        return 0;
    }
    return window;
}

// Explicit +1 arguments for the iOS 27 operation only. The legacy borrowed
// factories below keep their contracts. These constructors are also shared
// by Gallery Live; their definitions remain unchanged below.
static uint64_t eagle_dock_gallery_owned_string(RemoteCall *proc, const char *text);
static bool eagle_dock_gallery_set_owned_animation_decimal(RemoteCall *proc,
    uint64_t animation, const char *keyName, const char *value);

static uint64_t eagle_aura_owned_decimal(RemoteCall *proc, const char *value) {
    EagleRemoteRetainScope textOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = eagle_dock_gallery_owned_string(proc, value)
    };
    if (!textOwner.object || !proc.healthy || proc.lastCallTimedOut) return 0;
    uint64_t cls = eagle_cached_class(proc, "NSDecimalNumber");
    uint64_t allocation = cls ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
    return allocation ? remote_msg(proc, allocation, eagle_cached_sel(proc, "initWithString:"),
        textOwner.object, 0, 0, 0) : 0;
}

static uint64_t eagle_remote_decimal(RemoteCall *proc, const char *value) {
    uint64_t numberClass = eagle_cached_class(proc, "NSDecimalNumber");
    uint64_t valueString = eagle_cached_NSString(proc, value);
    return eagle_cached_safe_remote_msg(
        proc,
        numberClass,
        "decimalNumberWithString:",
        valueString,
        0,
        0,
        0
    );
}

static bool eagle_set_decimal_layer_value(RemoteCall *proc,
                                          uint64_t layer,
                                          const char *keyName,
                                          const char *value) {
    if (rc_runtime_ios_major_version() == 27) {
        EagleRemoteRetainScope numberOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = eagle_aura_owned_decimal(proc, value)
        };
        EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = eagle_dock_gallery_owned_string(proc, keyName)
        };
        if (!numberOwner.object || !keyOwner.object ||
            !eagle_cached_remote_responds(proc, layer, "setValue:forKey:")) return false;
        return eagle_main_send(proc, layer, "setValue:forKey:", numberOwner.object, keyOwner.object, 0, 0);
    }
    uint64_t number = eagle_remote_decimal(proc, value);
    uint64_t key = eagle_cached_NSString(proc, keyName);
    if (!number || !key ||
        !eagle_cached_remote_responds(proc, layer, "setValue:forKey:")) return false;
    if (eagle_island_main_invocation()) {
        // Critical properties are read back once by the module-level verifier.
        // Re-reading every intermediate numeric KVC setter doubled the main
        // thread traffic without improving the final success contract.
        return eagle_main_send(
            proc, layer, "setValue:forKey:", number, key, 0, 0);
    }
    remote_msg(
        proc, layer, eagle_cached_sel(proc, "setValue:forKey:"), number, key, 0, 0);
    return eagle_cached_safe_remote_msg(
        proc, layer, "valueForKey:", key, 0, 0, 0) != 0;
}

// CAAnimation objects are configured before they are attached to a live
// SpringBoard layer. They are plain Core Animation objects and do not require
// UIKit's main thread. Routing every numeric property through eagle_main_msg
// made Rainbow perform dozens of unnecessary synchronous main-thread hops on
// iOS 17/18 and could make SpringBoard drop the animation before attachment.
static bool eagle_set_remote_decimal_value(RemoteCall *proc,
                                           uint64_t object,
                                           const char *keyName,
                                           const char *value) {
    if (rc_runtime_ios_major_version() == 27)
        return eagle_dock_gallery_set_owned_animation_decimal(proc, object, keyName, value);
    uint64_t number = eagle_remote_decimal(proc, value);
    uint64_t key = eagle_cached_NSString(proc, keyName);
    if (!number || !key ||
        !eagle_cached_remote_responds(proc, object, "setValue:forKey:")) return false;
    // Detached CAAnimation objects are private to this operation. The
    // capability check above is sufficient; the installed animation key is
    // verified after the layer is attached to a live window.
    remote_msg(
        proc,
        object,
        eagle_cached_sel(proc, "setValue:forKey:"),
        number,
        key,
        0,
        0
    );
    return true;
}

static bool eagle_set_cgfloat_layer_value(RemoteCall *proc,
                                          uint64_t layer,
                                          const char *keyName,
                                          CGFloat value) {
    char decimal[32] = {0};
    snprintf(decimal, sizeof(decimal), "%.4f", (double)value);
    return eagle_set_decimal_layer_value(proc, layer, keyName, decimal);
}

static uint64_t eagle_remote_rgba(RemoteCall *proc,
                                  int red,
                                  int green,
                                  int blue,
                                  CGFloat alpha) {
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    return remote_msg_with_four_CGFloats(
        proc,
        colorClass,
        eagle_cached_sel(proc, "colorWithRed:green:blue:alpha:"),
        (CGFloat)red / 255.0,
        (CGFloat)green / 255.0,
        (CGFloat)blue / 255.0,
        alpha
    );
}

// Same four-CGFloat argument ABI as the established UIColor constructor,
// with an init-family +1 result that survives the next call's pool drain.
static uint64_t eagle_aura_owned_rgba(RemoteCall *proc,
                                      int red, int green, int blue, CGFloat alpha) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return 0;
    uint64_t cls = eagle_cached_class(proc, "UIColor");
    uint64_t allocation = cls ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
    return allocation ? remote_msg_with_four_CGFloats(proc, allocation,
        eagle_cached_sel(proc, "initWithRed:green:blue:alpha:"),
        (CGFloat)red / 255.0, (CGFloat)green / 255.0, (CGFloat)blue / 255.0, alpha) : 0;
}

static void eagle_aura_trace(const char *stage, const char *format, ...);

// Avoid colorWithRed:green:blue:alpha: for Dock. That four-CGFloat private
// call is the first operation that traps on this iOS 18.6 SpringBoard even
// when the RemoteCall session and Dock host are healthy. A named UIKit color
// uses a zero-argument selector and is dispatched through NSInvocation so the
// Objective-C runtime performs method-cache/PAC authentication. The selected
// RGB is mapped to the nearest system palette family.
static uint64_t eagle_dock_palette_color(RemoteCall *proc,
                                         int red,
                                         int green,
                                         int blue) {
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    if (!colorClass) return 0;
    const char *selector = "systemCyanColor";
    const char *fallback = "cyanColor";
    int average = (red + green + blue) / 3;
    if (red > 205 && green < 125 && blue < 155) {
        selector = "systemRedColor"; fallback = "redColor";
    } else if (red > 205 && green < 120 && blue > 100) {
        // Evaluate pink before purple. Eagle's Hot Pink preset otherwise
        // matched the broad purple family first.
        selector = "systemPinkColor"; fallback = "magentaColor";
    } else if (green > 180 && red < 145 && blue < 175) {
        selector = "systemGreenColor"; fallback = "greenColor";
    } else if (blue > 185 && red < 145 && green < 180) {
        selector = "systemBlueColor"; fallback = "blueColor";
    } else if (red > 205 && green > 195 && blue < 135) {
        // Yellow also satisfies orange's thresholds; resolve it first.
        selector = "systemYellowColor"; fallback = "yellowColor";
    } else if (red > 180 && green > 125 && blue < 120) {
        selector = "systemOrangeColor"; fallback = "orangeColor";
    } else if (red >= 150 && blue > 155 && green < 155) {
        // Ultra Violet is 158,64,255. The former `red > 160` threshold
        // rejected Eagle's own preset and silently fell back to cyan.
        selector = "systemPurpleColor"; fallback = "purpleColor";
    } else if (average > 215) {
        selector = "whiteColor"; fallback = "whiteColor";
    } else if (average < 55) {
        selector = "blackColor"; fallback = "blackColor";
    }
    eagle_aura_trace(
        "dock.color",
        "palette=%s receiver=0x%llx selector=0x%llx phase=before-msgsend",
        selector,
        colorClass,
        eagle_cached_sel(proc, selector)
    );
    uint64_t color = eagle_main_msg(
        proc, colorClass, selector, 0, 0, 0, 0);
    if (!color && strcmp(selector, fallback) != 0) {
        eagle_aura_trace(
            "dock.color",
            "palette=%s receiver=0x%llx selector=0x%llx phase=before-fallback-msgsend",
            fallback,
            colorClass,
            eagle_cached_sel(proc, fallback)
        );
        color = eagle_main_msg(
            proc, colorClass, fallback, 0, 0, 0, 0);
    }
    eagle_aura_trace(
        "dock.color",
        "palette=%s fallback=%s value=%d healthy=%d timeout=%d",
        selector,
        fallback,
        color != 0,
        proc.healthy,
        proc.lastCallTimedOut
    );
    return color;
}

static uint64_t eagle_remote_island_tint_fill(RemoteCall *proc,
                                              int red,
                                              int green,
                                              int blue) {
    int brightest = MAX(red, MAX(green, blue));
    CGFloat scale = brightest > 112
        ? 112.0 / (CGFloat)brightest
        : 1.0;
    return eagle_remote_rgba(
        proc,
        (int)lround((CGFloat)red * scale),
        (int)lround((CGFloat)green * scale),
        (int)lround((CGFloat)blue * scale),
        1.0
    );
}

static void eagle_remove_island_pulse(RemoteCall *proc, uint64_t layer) {
    uint64_t key = eagle_cached_NSString(proc, "eagle.islandAura.pulse");
    if (eagle_island_main_invocation()) {
        eagle_main_msg(proc, layer, "removeAnimationForKey:", key, 0, 0, 0);
        return;
    }
    eagle_cached_safe_remote_msg(
        proc, layer, "removeAnimationForKey:", key, 0, 0, 0);
}

static bool eagle_perform_island_update(RemoteCall *proc,
                                        uint64_t target,
                                        const char *selectorName,
                                        uint64_t argument) {
    if (!proc || !target || !selectorName) return false;
    if (eagle_island_main_invocation()) {
        // Do not pass scalar setters such as setTag: or
        // setUserInteractionEnabled: through withObject:. SpringBoard treats
        // that slot as an Objective-C object and will dereference values such
        // as 0xEA71A. NSInvocation preserves the destination method's real ABI.
        return eagle_main_send(
            proc, target, selectorName, argument, 0, 0, 0);
    }
    uint64_t selector = remote_sel(proc, selectorName);
    uint64_t perform = remote_sel(
        proc,
        "performSelectorOnMainThread:withObject:waitUntilDone:"
    );
    // Never wait synchronously for SpringBoard's main thread. RemoteCall can
    // occasionally be serviced from a main-thread context; waitUntilDone=YES
    // would then deadlock SpringBoard until the watchdog resprings it.
    remote_msg(proc, target, perform, selector, argument, 0, 0);
    return proc.healthy && !proc.lastCallTimedOut;
}

static void eagle_add_island_pulse(RemoteCall *proc, uint64_t layer) {
    uint64_t animationClass = eagle_cached_class(proc, "CABasicAnimation");
    // Animate only the light. Animating the surface opacity would also fade
    // music artwork, timers and recording indicators on the adaptive route.
    uint64_t opacityKey = eagle_cached_NSString(proc, "shadowOpacity");
    uint64_t animation = eagle_cached_safe_remote_msg(
        proc,
        animationClass,
        "animationWithKeyPath:",
        opacityKey,
        0,
        0,
        0
    );
    if (!animation) return;

    uint64_t from = eagle_remote_decimal(proc, "0.35");
    uint64_t to = eagle_remote_decimal(proc, "0.95");
    eagle_cached_safe_remote_msg(
        proc, animation, "setFromValue:", from, 0, 0, 0);
    eagle_cached_safe_remote_msg(
        proc, animation, "setToValue:", to, 0, 0, 0);
    if (eagle_cached_remote_responds(proc, animation, "setAutoreverses:")) {
        remote_msg(
            proc, animation, eagle_cached_sel(proc, "setAutoreverses:"), 1, 0, 0, 0);
    }
    eagle_set_remote_decimal_value(proc, animation, "duration", "1.15");
    eagle_set_remote_decimal_value(proc, animation, "repeatCount", "999999");
    uint64_t animationKey = eagle_cached_NSString(proc, "eagle.islandAura.pulse");
    if (eagle_island_main_invocation()) {
        eagle_main_msg(proc, layer, "addAnimation:forKey:", animation, animationKey, 0, 0);
        return;
    }
    eagle_cached_safe_remote_msg(
        proc, layer, "addAnimation:forKey:", animation, animationKey, 0, 0);
}

static bool eagle_verify_island_pulse(RemoteCall *proc, uint64_t layer) {
    if (!proc || !layer || !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t key = eagle_cached_NSString(proc, "eagle.islandAura.pulse");
    uint64_t animation = eagle_island_main_invocation()
        ? eagle_main_msg(proc, layer, "animationForKey:", key, 0, 0, 0)
        : eagle_cached_safe_remote_msg(
            proc, layer, "animationForKey:", key, 0, 0, 0);
    return animation != 0 && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_start_verified_island_pulse(RemoteCall *proc, uint64_t view, uint64_t layer) {
    if (!proc || !view || !layer || !proc.healthy || proc.lastCallTimedOut) return false;
    // A detached candidate can lose its animation when it joins the window.
    // Start Pulse only on the attached candidate, before replacing the old Aura.
    if (!eagle_main_msg(proc, view, "window", 0, 0, 0, 0)) return false;
    eagle_add_island_pulse(proc, layer);
    for (int attempt = 0; attempt < 2; attempt++) {
        if (attempt) usleep(40 * 1000);
        if (eagle_verify_island_pulse(proc, layer)) return true;
        if (!proc.healthy || proc.lastCallTimedOut) return false;
    }
    return false;
}

enum {
    EagleIslandAuraGlacier = 5,
    EagleIslandAuraEmber = 6,
    EagleIslandAuraAurora = 7,
    EagleIslandAuraPhotoGalaxy = 8,
    EagleIslandAuraPhoto = EagleIslandAuraPhotoGalaxy,
    EagleIslandAuraPhotoRainbow = 9,
    EagleIslandAuraPhotoInferno = 10,
    EagleIslandAuraPhotoSky = 11,
    EagleIslandAuraPhotoVortex = 12,
    EagleIslandAuraPhotoBubblegum = 13,
    EagleIslandAuraPhotoTraffic = 14,
    EagleDockGalleryBubblegum = 15,
    EagleDockGallerySpringfield = 16,
    EagleDockGalleryBikiniBottom = 17,
    EagleDockGalleryNeonChase = 18,
    EagleDockGalleryNeonDrift = 19,
    EagleDockGalleryGlitchOrbit = 20,
    EagleDockGalleryPopGlasses = 21,
    EagleDockGalleryInfernoWings = 22,
    EagleDockGalleryCoolCat = 23,
    EagleDockGalleryCyberLove = 24,
    EagleDockGalleryPaddedRoom = 25,
    EagleDockGalleryNoirVision = 26,
    EagleDockGalleryThirstyCat = 27,
    EagleDockGalleryDuckMood = 28,
    EagleDockGalleryBlueScreen = 29,
    EagleDockGalleryWalkingFlame = 30,
    EagleDockGalleryPrismBlur = 31,
    EagleIslandAuraPhotoDuckMood = 32,
    EagleIslandAuraPhotoBlueScreen = 33,
    EagleIslandAuraPhotoWalkingFlame = 34,
    EagleDockGalleryRemote = 35,
    EagleIslandGalleryLive = 36,
    EagleIslandAuraSignature = 37,
};

// Island media has its own configuration; selecting it cannot replace a Dock
// directory, intensity, frame set, or animation key.
static pthread_mutex_t eagle_island_live_lock = PTHREAD_MUTEX_INITIALIZER;
static char eagle_island_live_directory[4096] = {0};
static unsigned char eagle_island_live_hashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
static bool eagle_island_live_configured = false;
static int gEagleIslandGalleryShadowIntensity = 72;

static int eagle_gallery_hex_digit(char value) {
    if (value >= '0' && value <= '9') return value - '0';
    if (value >= 'a' && value <= 'f') return value - 'a' + 10;
    return -1;
}

bool eagle_configure_island_live_gallery(const char *directory, const char *frameSHA256) {
    pthread_mutex_lock(&eagle_island_live_lock);
    eagle_island_live_directory[0] = '\0';
    memset(eagle_island_live_hashes, 0, sizeof(eagle_island_live_hashes));
    eagle_island_live_configured = false;
    bool cleared = !directory && !frameSHA256;
    if (directory && frameSHA256 && directory[0] != '\0' &&
        strnlen(directory, sizeof(eagle_island_live_directory)) < sizeof(eagle_island_live_directory) &&
        strnlen(frameSHA256, 17 * 64 + 1) == 17 * 64) {
        bool valid = true;
        for (int index = 0; index < 17 * CC_SHA256_DIGEST_LENGTH; index++) {
            int upper = eagle_gallery_hex_digit(frameSHA256[index * 2]);
            int lower = eagle_gallery_hex_digit(frameSHA256[index * 2 + 1]);
            if (upper < 0 || lower < 0) { valid = false; break; }
            eagle_island_live_hashes[index / CC_SHA256_DIGEST_LENGTH][index % CC_SHA256_DIGEST_LENGTH] =
                (unsigned char)((upper << 4) | lower);
        }
        if (valid) {
            strlcpy(eagle_island_live_directory, directory, sizeof(eagle_island_live_directory));
            eagle_island_live_configured = true;
        }
    }
    bool result = cleared || eagle_island_live_configured;
    pthread_mutex_unlock(&eagle_island_live_lock);
    return result;
}

void eagle_set_island_gallery_shadow_intensity(int intensity) {
    gEagleIslandGalleryShadowIntensity = MAX(0, MIN(100, intensity));
}

static pthread_mutex_t eagle_remote_dock_lock = PTHREAD_MUTEX_INITIALIZER;
#include "EagleGalleryPosition.h"
static pthread_mutex_t eagle_gallery_position_lock = PTHREAD_MUTEX_INITIALIZER;
static CGPoint eagle_gallery_positions[2] = {{0, 0}, {0, 0}};

void eagle_configure_gallery_position(int surface, double x, double y) {
    if (surface < 0 || surface > 1) return;
    pthread_mutex_lock(&eagle_gallery_position_lock);
    eagle_gallery_positions[surface] = CGPointMake(
        eagle_gallery_position_component(x),
        eagle_gallery_position_component(y));
    pthread_mutex_unlock(&eagle_gallery_position_lock);
}

static CGRect eagle_gallery_position_rect(CGRect frame, int surface) {
    pthread_mutex_lock(&eagle_gallery_position_lock);
    CGPoint offset = eagle_gallery_positions[surface];
    pthread_mutex_unlock(&eagle_gallery_position_lock);
    return CGRectOffset(frame, offset.x, offset.y);
}

static int gEagleDockGalleryIntensity = 72;
#include "DockGalleryGlow.h"

double eagle_dock_gallery_glow_padding(void) { return EAGLE_DOCK_GLOW_PADDING; }

UIImage *eagle_dock_gallery_glow_image(int red, int green, int blue, double width, double height) {
    // Admit both the existing canvas and the live iPhone material footprint.
    // Material dimensions need not equal the enclosing Dock minus an inset.
    // Keep a bounded raster while avoiding a hard-coded device calibration.
    if (!isfinite(width) || !isfinite(height) || width < 160 || width > 600 ||
        height < 24 || height > 180) return nil;
    red = MAX(0, MIN(255, red));
    green = MAX(0, MIN(255, green));
    blue = MAX(0, MIN(255, blue));
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 12;
        cache.totalCostLimit = 24 * 1024 * 1024;
    });
    NSString *key = [NSString stringWithFormat:@"%d,%d,%d:%.4f,%.4f", red, green, blue, width, height];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;
    const double scale = 3.0;
    const size_t pixelWidth = (size_t)ceil((width + 2 * EAGLE_DOCK_GLOW_PADDING) * scale);
    const size_t pixelHeight = (size_t)ceil((height + 2 * EAGLE_DOCK_GLOW_PADDING) * scale);
    NSMutableData *pixels = [NSMutableData dataWithLength:pixelWidth * pixelHeight * 4];
    if (!pixels) return nil;
    uint8_t *rgba = pixels.mutableBytes;
    for (size_t y = 0; y < pixelHeight; y++) {
        for (size_t x = 0; x < pixelWidth; x++) {
            double alpha = eagle_dock_glow_alpha(
                ((double)x + 0.5) / scale - EAGLE_DOCK_GLOW_PADDING - width / 2.0,
                ((double)y + 0.5) / scale - EAGLE_DOCK_GLOW_PADDING - height / 2.0, width, height);
            size_t i = (y * pixelWidth + x) * 4;
            rgba[i] = (uint8_t)lround(red * alpha);
            rgba[i + 1] = (uint8_t)lround(green * alpha);
            rgba[i + 2] = (uint8_t)lround(blue * alpha);
            rgba[i + 3] = (uint8_t)lround(255 * alpha);
        }
    }
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef cg = CGImageCreate(pixelWidth, pixelHeight, 8, 32, pixelWidth * 4, space,
        kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
        provider, NULL, false, kCGRenderingIntentDefault);
    UIImage *image = cg ? [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp] : nil;
    if (cg) CGImageRelease(cg);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (image) [cache setObject:image forKey:key cost:pixels.length];
    return image;
}
static char eagle_remote_dock_directory[4096] = {0};
static int eagle_remote_dock_frame_count = 0;
static double eagle_remote_dock_duration = 0.0;
static unsigned char eagle_remote_dock_hashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
static bool eagle_remote_dock_configured = false;

bool eagle_configure_remote_dock_gallery(const char *directory, int frameCount,
                                         double duration, const char *frameSHA256) {
    pthread_mutex_lock(&eagle_remote_dock_lock);
    eagle_remote_dock_directory[0] = '\0';
    eagle_remote_dock_frame_count = 0;
    eagle_remote_dock_duration = 0.0;
    memset(eagle_remote_dock_hashes, 0, sizeof(eagle_remote_dock_hashes));
    eagle_remote_dock_configured = false;
    bool cleared = !directory && !frameSHA256;
    if (directory && frameSHA256 && directory[0] != '\0' &&
        (frameCount == 1 || frameCount == 17) && isfinite(duration) && duration > 0.0 &&
        strnlen(directory, sizeof(eagle_remote_dock_directory)) < sizeof(eagle_remote_dock_directory) &&
        strnlen(frameSHA256, frameCount * 64 + 1) == frameCount * 64) {
        bool valid = true;
        for (int index = 0; index < frameCount * CC_SHA256_DIGEST_LENGTH; index++) {
            int upper = eagle_gallery_hex_digit(frameSHA256[index * 2]);
            int lower = eagle_gallery_hex_digit(frameSHA256[index * 2 + 1]);
            if (upper < 0 || lower < 0) { valid = false; break; }
            eagle_remote_dock_hashes[index / CC_SHA256_DIGEST_LENGTH][index % CC_SHA256_DIGEST_LENGTH] =
                (unsigned char)((upper << 4) | lower);
        }
        if (valid) {
            strlcpy(eagle_remote_dock_directory, directory, sizeof(eagle_remote_dock_directory));
            eagle_remote_dock_frame_count = frameCount;
            eagle_remote_dock_duration = duration;
            eagle_remote_dock_configured = true;
        }
    }
    bool result = cleared || eagle_remote_dock_configured;
    pthread_mutex_unlock(&eagle_remote_dock_lock);
    return result;
}

void eagle_set_dock_gallery_intensity(int intensity) {
    if (intensity < 0) intensity = 0;
    if (intensity > 100) intensity = 100;
    gEagleDockGalleryIntensity = intensity;
}

static bool eagle_remote_dock_is_bubblegum(void) {
    bool isBubblegum = false;
    pthread_mutex_lock(&eagle_remote_dock_lock);
    if (eagle_remote_dock_directory[0] != '\0') {
        isBubblegum = strstr(
            eagle_remote_dock_directory,
            "/bubblegum-v"
        ) != NULL;
    }
    pthread_mutex_unlock(&eagle_remote_dock_lock);
    return isBubblegum;
}

static bool eagle_island_uses_photo_texture(int mode) {
    return (mode >= EagleIslandAuraPhotoGalaxy &&
            mode <= EagleIslandAuraPhotoTraffic) ||
        (mode >= EagleIslandAuraPhotoDuckMood &&
         mode <= EagleIslandAuraPhotoWalkingFlame) ||
        mode == EagleIslandGalleryLive;
}

static bool eagle_is_dock_gallery_mode(int mode) {
    return (mode >= EagleDockGalleryBubblegum &&
            mode <= EagleDockGalleryPrismBlur) ||
        mode == EagleDockGalleryRemote;
}

static bool eagle_is_island_gallery_mode(int mode) {
    return (mode >= EagleIslandAuraPhotoRainbow &&
            mode <= EagleIslandAuraPhotoTraffic) ||
        (mode >= EagleIslandAuraPhotoDuckMood &&
         mode <= EagleIslandAuraPhotoWalkingFlame) ||
        mode == EagleIslandGalleryLive;
}

static uint64_t eagle_island_full_color(RemoteCall *proc,
                                        int mode,
                                        int red,
                                        int green,
                                        int blue) {
    if (mode == EagleIslandAuraSignature) {
        uint64_t color = eagle_island_ui_msg(proc, eagle_cached_class(proc, "UIColor"),
            "whiteColor", 0, 0, 0, 0);
        if (rc_runtime_ios_major_version() == 27)
            return color && proc.healthy && !proc.lastCallTimedOut ? RemoteArbCall(proc, objc_retain, color) : 0;
        return color;
    }
    // Each bundled photo owns one fixed, high-contrast light sampled from its
    // dominant color. The installer still performs the exact same one-layer
    // transaction and geometry verification used by the approved Galaxy.
    if (mode == EagleIslandAuraPhotoGalaxy) {
        red = 175;
        green = 82;
        blue = 222;
    } else if (mode == EagleIslandAuraPhotoRainbow) {
        red = 255;
        green = 45;
        blue = 170;
    } else if (mode == EagleIslandAuraPhotoInferno) {
        red = 255;
        green = 36;
        blue = 36;
    } else if (mode == EagleIslandAuraPhotoSky) {
        red = 39;
        green = 176;
        blue = 255;
    } else if (mode == EagleIslandAuraPhotoVortex) {
        red = 92;
        green = 255;
        blue = 20;
    } else if (mode == EagleIslandAuraPhotoBubblegum) {
        red = 255;
        green = 64;
        blue = 154;
    } else if (mode == EagleIslandAuraPhotoTraffic) {
        red = 255;
        green = 82;
        blue = 20;
    } else if (mode == EagleIslandAuraPhotoDuckMood) {
        red = 255;
        green = 120;
        blue = 20;
    } else if (mode == EagleIslandAuraPhotoBlueScreen) {
        red = 26;
        green = 71;
        blue = 255;
    } else if (mode == EagleIslandAuraPhotoWalkingFlame) {
        red = 255;
        green = 77;
        blue = 15;
    }
    return rc_runtime_ios_major_version() == 27
        ? eagle_aura_owned_rgba(proc, red, green, blue, 1.0)
        : eagle_remote_rgba(proc, red, green, blue, 1.0);
}

static void eagle_remove_aura_rainbow(RemoteCall *proc, uint64_t layer) {
    if (!proc || !layer) return;
    const char *keyNames[] = {
        "eagle.aura.rainbow.border",
        "eagle.aura.rainbow.shadow",
        "eagle.aura.rainbow.background",
    };
    for (size_t index = 0;
         index < sizeof(keyNames) / sizeof(keyNames[0]);
         index++) {
        bool owned27 = rc_runtime_ios_major_version() == 27;
        EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, keyNames[index]) : 0
        };
        uint64_t key = owned27 ? keyOwner.object : eagle_cached_NSString(proc, keyNames[index]);
        if (owned27 && !key) continue;
        if (eagle_island_main_invocation()) {
            eagle_main_msg(proc, layer, "removeAnimationForKey:", key, 0, 0, 0);
        } else {
            eagle_cached_safe_remote_msg(
                proc, layer, "removeAnimationForKey:", key, 0, 0, 0);
        }
    }
}

static uint64_t eagle_aura_palette_values(RemoteCall *proc,
                                          CGFloat alpha,
                                          size_t phaseOffset,
                                          int mode) {
    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    bool owned27 = rc_runtime_ios_major_version() == 27;
    uint64_t allocation = owned27 ? eagle_cached_safe_remote_msg(proc, arrayClass, "alloc", 0, 0, 0, 0) : 0;
    uint64_t values = owned27
        ? (allocation ? eagle_cached_safe_remote_msg(proc, allocation, "initWithCapacity:", 9, 0, 0, 0) : 0)
        : eagle_cached_safe_remote_msg(proc, arrayClass, "arrayWithCapacity:", 9, 0, 0, 0);
    EagleRemoteRetainScope valuesOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? values : 0
    };
    if (!values) return 0;

    static const int rainbow[][3] = {
        {255, 45, 85},
        {255, 149, 0},
        {255, 214, 10},
        {48, 209, 88},
        {50, 215, 255},
        {10, 132, 255},
        {191, 90, 242},
        {255, 55, 95},
    };
    // Custom Island modes deliberately reuse Rainbow's proven keyframe
    // transport. Only the RGB values differ; object classes, selectors,
    // animation keys, timing, attachment and readback remain identical.
    static const int glacier[][3] = {
        {238, 253, 255},
        {98, 232, 255},
        {20, 184, 255},
        {20, 104, 255},
        {98, 232, 255},
        {238, 253, 255},
        {20, 184, 255},
        {20, 104, 255},
    };
    static const int ember[][3] = {
        {255, 59, 48},
        {255, 105, 32},
        {255, 149, 0},
        {255, 204, 0},
        {255, 149, 0},
        {255, 105, 32},
        {255, 59, 48},
        {255, 179, 64},
    };
    static const int aurora[][3] = {
        {48, 209, 88},
        {40, 224, 170},
        {50, 215, 255},
        {86, 128, 255},
        {175, 82, 222},
        {50, 215, 255},
        {40, 224, 170},
        {48, 209, 88},
    };
    const int (*colors)[3] = rainbow;
    if (mode == EagleIslandAuraGlacier) colors = glacier;
    if (mode == EagleIslandAuraEmber) colors = ember;
    if (mode == EagleIslandAuraAurora) colors = aurora;
    const size_t colorCount = sizeof(rainbow) / sizeof(rainbow[0]);
    // Add one repeated value at the end so each phase loops without a jump.
    for (size_t index = 0; index <= colorCount; index++) {
        size_t colorIndex = (index + phaseOffset) % colorCount;
        // The iOS 16 candidates do not use the unverified four-CGFloat
        // RemoteCall ABI, including for the animated palette. Match each
        // frame to a named UIKit color on SpringBoard's main thread. The
        // existing precise palette remains unchanged on 17/18/26.
        bool ios16Candidate = rc_runtime_is_ios16() &&
            (gEagleIOS16IslandRendererActive ||
             gEagleIOS16DockRendererActive);
        uint64_t color = ios16Candidate
            ? eagle_dock_palette_color(
                proc,
                colors[colorIndex][0],
                colors[colorIndex][1],
                colors[colorIndex][2])
            : owned27 ? eagle_aura_owned_rgba(
                proc, colors[colorIndex][0], colors[colorIndex][1], colors[colorIndex][2], alpha)
            : eagle_remote_rgba(
                proc,
                colors[colorIndex][0],
                colors[colorIndex][1],
                colors[colorIndex][2],
                alpha);
        EagleRemoteRetainScope colorOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? color : 0
        };
        uint64_t cgColor = color
            ? (ios16Candidate
                ? eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0)
                : eagle_cached_safe_remote_msg(
                    proc, color, "CGColor", 0, 0, 0, 0))
            : 0;
        if (!cgColor) return 0;
        eagle_cached_safe_remote_msg(
            proc, values, "addObject:", cgColor, 0, 0, 0);
    }
    valuesOwner.object = 0; // iOS27 caller adopts +1; legacy stays borrowed.
    return values;
}

static bool eagle_add_aura_palette(RemoteCall *proc,
                                   uint64_t layer,
                                   bool animateBackground,
                                   size_t phaseOffset,
                                   int mode) {
    if (!proc || !layer) return false;
    // Callers reconcile existing keys before styling; newly created staging
    // layers have no keys. Removing all three here again cost three needless
    // synchronous main-thread calls on every Rainbow apply.
    uint64_t values = eagle_aura_palette_values(
        proc, 1.0, phaseOffset, mode);
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope valuesOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? values : 0
    };
    bool ios16Candidate = rc_runtime_is_ios16() &&
        (gEagleIOS16IslandRendererActive ||
         gEagleIOS16DockRendererActive);
    // The two animations use identical values with no later mutation. Reuse it on
    // iOS 16 so the candidate does not spend half its bounded main-thread
    // budget constructing the same named-color palette twice.
    uint64_t backgroundValues = animateBackground
        ? (ios16Candidate
            ? values
            : eagle_aura_palette_values(proc, 1.0, phaseOffset, mode))
        : 0;
    EagleRemoteRetainScope backgroundOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? backgroundValues : 0
    };
    uint64_t animationClass = eagle_cached_class(proc, "CAKeyframeAnimation");
    EagleRemoteRetainScope linearOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "linear") : 0
    };
    uint64_t linear = owned27 ? linearOwner.object : eagle_cached_NSString(proc, "linear");
    if (!values || (animateBackground && !backgroundValues) ||
        !animationClass || !linear) return false;

    const char *paths[] = {"borderColor", "shadowColor", "backgroundColor"};
    const char *keys[] = {
        "eagle.aura.rainbow.border",
        "eagle.aura.rainbow.shadow",
        "eagle.aura.rainbow.background",
    };
    size_t count = animateBackground ? 3 : 2;
    size_t installedCount = 0;
    for (size_t index = 0; index < count; index++) {
        EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, paths[index]) : 0
        };
        uint64_t path = owned27 ? pathOwner.object : eagle_cached_NSString(proc, paths[index]);
        uint64_t allocation = owned27 ? eagle_cached_safe_remote_msg(proc, animationClass, "alloc", 0, 0, 0, 0) : 0;
        uint64_t animation = owned27
            ? (allocation ? eagle_cached_safe_remote_msg(proc, allocation, "init", 0, 0, 0, 0) : 0)
            : eagle_cached_safe_remote_msg(
            proc,
            animationClass,
            "animationWithKeyPath:",
            path,
            0,
            0,
            0
        );
        EagleRemoteRetainScope animationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? animation : 0
        };
        if (!animation || (owned27 && !path)) continue;
        if (owned27) remote_msg(proc, animation, eagle_cached_sel(proc, "setKeyPath:"), path, 0, 0, 0);
        eagle_cached_safe_remote_msg(
            proc,
            animation,
            "setValues:",
            index == 2 ? backgroundValues : values,
            0,
            0,
            0
        );
        eagle_cached_safe_remote_msg(
            proc, animation, "setCalculationMode:", linear, 0, 0, 0);
        bool timingReady =
            eagle_set_remote_decimal_value(proc, animation, "duration", "4.8") &&
            eagle_set_remote_decimal_value(
                proc, animation, "repeatCount", "999999");
        if (!timingReady) continue;
        EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, keys[index]) : 0
        };
        uint64_t animationKey = owned27 ? keyOwner.object : eagle_cached_NSString(proc, keys[index]);
        if (owned27 && !animationKey) continue;
        if (eagle_island_main_invocation()) {
            eagle_main_msg(
                proc,
                layer,
                "addAnimation:forKey:",
                animation,
                animationKey,
                0,
                0
            );
        } else {
            eagle_cached_safe_remote_msg(
                proc,
                layer,
                "addAnimation:forKey:",
                animation,
                animationKey,
                0,
                0
            );
        }
        // Do not query animationForKey: here. A newly created, detached layer
        // can legitimately return nil until its view joins a window. Every
        // caller verifies the keys after attachment/transaction flush.
        installedCount++;
    }
    return installedCount == count;
}

static bool eagle_add_aura_rainbow(RemoteCall *proc,
                                   uint64_t layer,
                                   bool animateBackground,
                                   size_t phaseOffset) {
    return eagle_add_aura_palette(
        proc, layer, animateBackground, phaseOffset, 4);
}

static bool eagle_verify_aura_rainbow(RemoteCall *proc,
                                      uint64_t layer,
                                      bool animateBackground) {
    if (!proc || !layer) return false;
    const char *keys[] = {
        "eagle.aura.rainbow.border",
        "eagle.aura.rainbow.shadow",
        "eagle.aura.rainbow.background",
    };
    size_t count = animateBackground ? 3 : 2;
    for (size_t index = 0; index < count; index++) {
        bool owned27 = rc_runtime_ios_major_version() == 27;
        EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, keys[index]) : 0
        };
        uint64_t key = owned27 ? keyOwner.object : eagle_cached_NSString(proc, keys[index]);
        if (owned27 && !key) return false;
        uint64_t animation = eagle_island_main_invocation()
            ? eagle_main_msg(proc, layer, "animationForKey:", key, 0, 0, 0)
            : eagle_cached_safe_remote_msg(
                proc, layer, "animationForKey:", key, 0, 0, 0);
        if (!animation) return false;
    }
    return true;
}

static bool eagle_island_uses_compact_custom_style(int mode) {
    return (mode >= EagleIslandAuraGlacier &&
            mode <= EagleIslandAuraPhotoTraffic) ||
        (mode >= EagleIslandAuraPhotoDuckMood &&
         mode <= EagleIslandAuraPhotoWalkingFlame) ||
        mode == EagleIslandGalleryLive;
}

static bool eagle_island_uses_rainbow_motion(int mode) {
    return mode == 4 ||
        (mode >= EagleIslandAuraGlacier && mode <= EagleIslandAuraAurora) ||
        mode == EagleIslandAuraPhotoRainbow;
}

static bool eagle_island_rainbow_degraded(int mode) {
    return eagle_island_uses_rainbow_motion(mode) &&
        !gEagleIslandRainbowReady;
}

#if 0
// Retained only as historical diagnostics. The spatial renderer introduced
// additional layer classes and readback paths that were not reliable across
// supported devices. Custom styles now use the proven Rainbow transport.
static uint64_t eagle_aura_spatial_colors(RemoteCall *proc, int mode) {
    static const int chase[][3] = {
        {20, 224, 255},
        {25, 143, 255},
        {255, 151, 35},
        {255, 78, 72},
        {20, 224, 255},
    };
    static const int comet[][3] = {
        {255, 255, 255},
        {104, 245, 255},
        {61, 124, 255},
        {178, 80, 255},
        {255, 255, 255},
    };
    const int (*palette)[3] = mode == EagleIslandAuraComet ? comet : chase;
    size_t count = mode == EagleIslandAuraComet
        ? sizeof(comet) / sizeof(comet[0])
        : sizeof(chase) / sizeof(chase[0]);
    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    uint64_t colors = eagle_cached_safe_remote_msg(
        proc, arrayClass, "arrayWithCapacity:", count, 0, 0, 0);
    if (!colors) return 0;
    for (size_t index = 0; index < count; index++) {
        uint64_t color = eagle_remote_rgba(
            proc,
            palette[index][0],
            palette[index][1],
            palette[index][2],
            1.0
        );
        uint64_t cgColor = color
            ? eagle_cached_safe_remote_msg(
                proc, color, "CGColor", 0, 0, 0, 0)
            : 0;
        if (!cgColor) return 0;
        eagle_cached_safe_remote_msg(
            proc, colors, "addObject:", cgColor, 0, 0, 0);
    }
    return colors;
}

static uint64_t eagle_aura_dash_pattern(RemoteCall *proc, int mode) {
    const char *chaseValues[] = { "11.0", "7.0" };
    const char *cometValues[] = { "26.0", "12.0" };
    const char **values = mode == EagleIslandAuraComet
        ? cometValues
        : chaseValues;
    size_t count = 2;
    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    uint64_t pattern = eagle_cached_safe_remote_msg(
        proc, arrayClass, "arrayWithCapacity:", count, 0, 0, 0);
    if (!pattern) return 0;
    for (size_t index = 0; index < count; index++) {
        uint64_t value = eagle_remote_decimal(proc, values[index]);
        if (!value) return 0;
        eagle_cached_safe_remote_msg(
            proc, pattern, "addObject:", value, 0, 0, 0);
    }
    return pattern;
}

static bool eagle_add_aura_spatial_animation(RemoteCall *proc,
                                             uint64_t layer,
                                             const char *keyPathName,
                                             const char *fromValue,
                                             const char *toValue,
                                             const char *duration,
                                             bool autoreverses,
                                             const char *animationKeyName) {
    uint64_t animationClass = eagle_cached_class(proc, "CABasicAnimation");
    uint64_t keyPath = eagle_cached_NSString(proc, keyPathName);
    uint64_t animation = eagle_cached_safe_remote_msg(
        proc,
        animationClass,
        "animationWithKeyPath:",
        keyPath,
        0,
        0,
        0
    );
    uint64_t from = eagle_remote_decimal(proc, fromValue);
    uint64_t to = eagle_remote_decimal(proc, toValue);
    if (!animation || !from || !to) return false;
    eagle_cached_safe_remote_msg(
        proc, animation, "setFromValue:", from, 0, 0, 0);
    eagle_cached_safe_remote_msg(
        proc, animation, "setToValue:", to, 0, 0, 0);
    eagle_cached_safe_remote_msg(
        proc,
        animation,
        "setAutoreverses:",
        autoreverses ? 1 : 0,
        0,
        0,
        0
    );

    uint64_t timingClass = eagle_cached_class(proc, "CAMediaTimingFunction");
    uint64_t linearName = eagle_cached_NSString(proc, "linear");
    uint64_t timing = eagle_cached_safe_remote_msg(
        proc, timingClass, "functionWithName:", linearName, 0, 0, 0);
    if (timing) {
        eagle_cached_safe_remote_msg(
            proc, animation, "setTimingFunction:", timing, 0, 0, 0);
    }
    bool configured =
        eagle_set_remote_decimal_value(proc, animation, "duration", duration) &&
        eagle_set_remote_decimal_value(
            proc, animation, "repeatCount", "999999");
    if (!configured) return false;

    uint64_t animationKey = eagle_cached_NSString(proc, animationKeyName);
    if (eagle_island_main_invocation()) {
        return eagle_main_send(
            proc,
            layer,
            "addAnimation:forKey:",
            animation,
            animationKey,
            0,
            0
        );
    }
    eagle_cached_safe_remote_msg(
        proc,
        layer,
        "addAnimation:forKey:",
        animation,
        animationKey,
        0,
        0
    );
    return proc.healthy && !proc.lastCallTimedOut;
}

#if 0
// Retained only as a forensic reference for R39 diagnostics. This
// CAReplicatorLayer route trapped SpringBoard on iOS 18.6.2 before attachment
// and is intentionally excluded from the binary.
// Orbit deliberately differs from the outline-only spatial renderer: its
// compact capsule is solid white and clips a stream of replicated black dots.
// CAReplicatorLayer gives every dot the same bounded path with a time offset,
// so the motion loops continuously without allocating five independent
// animations in SpringBoard.
static bool eagle_install_aura_white_orbit(RemoteCall *proc,
                                           uint64_t baseLayer,
                                           CGRect frame,
                                           uint64_t *effectRootOut,
                                           uint64_t *animatedLayerOut,
                                           uint64_t *maskOut) {
    uint64_t layerClass = eagle_cached_class(proc, "CALayer");
    uint64_t replicatorClass = eagle_cached_class(proc, "CAReplicatorLayer");
    uint64_t shapeClass = eagle_cached_class(proc, "CAShapeLayer");
    uint64_t pathClass = eagle_cached_class(proc, "UIBezierPath");
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    if (!layerClass || !replicatorClass || !shapeClass || !pathClass ||
        !colorClass) return false;

    // These Core Animation objects are detached and private to this operation;
    // only their eventual attachment to the live base layer is main-threaded.
    uint64_t mask = eagle_cached_safe_remote_msg(
        proc, shapeClass, "new", 0, 0, 0, 0);
    uint64_t replicator = eagle_cached_safe_remote_msg(
        proc, replicatorClass, "new", 0, 0, 0, 0);
    uint64_t dot = eagle_cached_safe_remote_msg(
        proc, layerClass, "new", 0, 0, 0, 0);
    if (!mask || !replicator || !dot) {
        if (mask) RemoteArbCall(proc, objc_release, mask);
        if (replicator) RemoteArbCall(proc, objc_release, replicator);
        if (dot) RemoteArbCall(proc, objc_release, dot);
        return false;
    }

    CGRect bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    CGRect pathRect = CGRectInset(bounds, 0.5, 0.5);
    uint64_t path = eagle_main_msg_rect_cgfloat(
        proc,
        pathClass,
        "bezierPathWithRoundedRect:cornerRadius:",
        pathRect,
        pathRect.size.height / 2.0
    );
    uint64_t cgPath = path
        ? eagle_main_msg(proc, path, "CGPath", 0, 0, 0, 0)
        : 0;
    uint64_t white = eagle_cached_safe_remote_msg(
        proc, colorClass, "whiteColor", 0, 0, 0, 0);
    uint64_t black = eagle_cached_safe_remote_msg(
        proc, colorClass, "blackColor", 0, 0, 0, 0);
    uint64_t whiteCG = white
        ? eagle_cached_safe_remote_msg(proc, white, "CGColor", 0, 0, 0, 0)
        : 0;
    uint64_t blackCG = black
        ? eagle_cached_safe_remote_msg(proc, black, "CGColor", 0, 0, 0, 0)
        : 0;
    if (!cgPath || !whiteCG || !blackCG) {
        RemoteArbCall(proc, objc_release, mask);
        RemoteArbCall(proc, objc_release, replicator);
        RemoteArbCall(proc, objc_release, dot);
        return false;
    }

    const CGFloat dotSize = 9.5;
    CGRect dotFrame = CGRectMake(
        12.0,
        (frame.size.height - dotSize) / 2.0,
        dotSize,
        dotSize
    );
    bool configured =
        eagle_main_set_rect(proc, mask, "setFrame:", bounds) &&
        eagle_main_send(proc, mask, "setPath:", cgPath, 0, 0, 0) &&
        eagle_main_send(proc, mask, "setFillColor:", whiteCG, 0, 0, 0) &&
        eagle_main_send(proc, mask, "setStrokeColor:", 0, 0, 0, 0) &&
        eagle_main_send(proc, baseLayer, "setMask:", mask, 0, 0, 0) &&
        eagle_main_send(
            proc, baseLayer, "setBackgroundColor:", whiteCG, 0, 0, 0) &&
        eagle_main_send(
            proc, baseLayer, "setShadowColor:", whiteCG, 0, 0, 0) &&
        eagle_main_set_rect(proc, replicator, "setFrame:", bounds) &&
        eagle_main_send(
            proc, replicator, "setInstanceCount:", 5, 0, 0, 0) &&
        eagle_set_decimal_layer_value(
            proc, replicator, "instanceDelay", "0.30") &&
        eagle_main_set_rect(proc, dot, "setFrame:", dotFrame) &&
        eagle_main_send(
            proc, dot, "setBackgroundColor:", blackCG, 0, 0, 0) &&
        eagle_set_cgfloat_layer_value(
            proc, dot, "cornerRadius", dotSize / 2.0) &&
        eagle_main_send(proc, replicator, "addSublayer:", dot, 0, 0, 0) &&
        eagle_main_send(
            proc, baseLayer, "addSublayer:", replicator, 0, 0, 0);

    char toPosition[32] = {0};
    snprintf(
        toPosition,
        sizeof(toPosition),
        "%.4f",
        (double)MAX(18.0, frame.size.width - 18.0)
    );
    bool animated = configured && eagle_add_aura_spatial_animation(
        proc,
        dot,
        "position.x",
        "18.0",
        toPosition,
        "1.85",
        true,
        "eagle.aura.spatial.orbit"
    );

    if (effectRootOut) *effectRootOut = replicator;
    if (animatedLayerOut) *animatedLayerOut = dot;
    if (maskOut) *maskOut = mask;
    // Ownership has moved to the live layer hierarchy and mask property.
    RemoteArbCall(proc, objc_release, dot);
    RemoteArbCall(proc, objc_release, replicator);
    RemoteArbCall(proc, objc_release, mask);
    return configured && animated && proc.healthy && !proc.lastCallTimedOut;
}
#endif

static bool eagle_install_aura_spatial_style(RemoteCall *proc,
                                             uint64_t baseLayer,
                                             CGRect frame,
                                             int mode,
                                             uint64_t *effectRootOut,
                                             uint64_t *animatedLayerOut,
                                             uint64_t *maskOut) {
    if (!proc || !baseLayer || !eagle_island_uses_spatial_style(mode)) {
        return false;
    }
    uint64_t gradientClass = eagle_cached_class(proc, "CAGradientLayer");
    uint64_t shapeClass = eagle_cached_class(proc, "CAShapeLayer");
    uint64_t pathClass = eagle_cached_class(proc, "UIBezierPath");
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    if (!gradientClass || !shapeClass || !pathClass || !colorClass) {
        return false;
    }

    uint64_t gradient = eagle_main_msg(
        proc, gradientClass, "new", 0, 0, 0, 0);
    uint64_t mask = eagle_main_msg(
        proc, shapeClass, "new", 0, 0, 0, 0);
    if (!gradient || !mask) {
        if (gradient) eagle_main_msg(proc, gradient, "release", 0, 0, 0, 0);
        if (mask) eagle_main_msg(proc, mask, "release", 0, 0, 0, 0);
        return false;
    }

    CGRect bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    // Rotate a square colour field behind a fixed capsule mask. Rotating the
    // capsule's own rectangular layer would clip the gradient at 90/270° and
    // visually tilt the Island even though its UIView frame stayed correct.
    CGFloat gradientSide = MAX(frame.size.width, frame.size.height);
    CGRect gradientFrame = CGRectMake(
        (frame.size.width - gradientSide) / 2.0,
        (frame.size.height - gradientSide) / 2.0,
        gradientSide,
        gradientSide
    );
    CGFloat lineWidth = mode == EagleIslandAuraComet ? 4.6 : 5.2;
    CGFloat inset = (lineWidth / 2.0) + 0.6;
    CGRect pathRect = CGRectInset(bounds, inset, inset);
    uint64_t path = eagle_main_msg_rect_cgfloat(
        proc,
        pathClass,
        "bezierPathWithRoundedRect:cornerRadius:",
        pathRect,
        pathRect.size.height / 2.0
    );
    uint64_t cgPath = path
        ? eagle_main_msg(proc, path, "CGPath", 0, 0, 0, 0)
        : 0;
    uint64_t colors = eagle_aura_spatial_colors(proc, mode);
    uint64_t white = eagle_main_msg(
        proc, colorClass, "whiteColor", 0, 0, 0, 0);
    uint64_t whiteCG = white
        ? eagle_main_msg(proc, white, "CGColor", 0, 0, 0, 0)
        : 0;
    uint64_t conic = eagle_cached_NSString(proc, "conic");
    uint64_t round = eagle_cached_NSString(proc, "round");
    if (!cgPath || !colors || !whiteCG || !conic || !round) {
        eagle_main_msg(proc, gradient, "release", 0, 0, 0, 0);
        eagle_main_msg(proc, mask, "release", 0, 0, 0, 0);
        return false;
    }

    bool configured =
        eagle_main_set_rect(proc, gradient, "setFrame:", gradientFrame) &&
        eagle_main_set_point(
            proc, gradient, "setStartPoint:", CGPointMake(0.5, 0.5)) &&
        eagle_main_set_point(
            proc, gradient, "setEndPoint:", CGPointMake(0.5, 0.0)) &&
        eagle_main_send(proc, gradient, "setType:", conic, 0, 0, 0) &&
        eagle_main_send(proc, gradient, "setColors:", colors, 0, 0, 0) &&
        eagle_main_set_rect(proc, mask, "setFrame:", bounds) &&
        eagle_main_send(proc, mask, "setPath:", cgPath, 0, 0, 0) &&
        eagle_main_send(proc, mask, "setFillColor:", 0, 0, 0, 0) &&
        eagle_main_send(proc, mask, "setStrokeColor:", whiteCG, 0, 0, 0) &&
        eagle_set_cgfloat_layer_value(
            proc, mask, "lineWidth", lineWidth) &&
        eagle_main_send(proc, mask, "setLineCap:", round, 0, 0, 0) &&
        eagle_main_send(proc, baseLayer, "setMask:", mask, 0, 0, 0) &&
        eagle_main_send(proc, baseLayer, "addSublayer:", gradient, 0, 0, 0);

    if (configured) {
        uint64_t pattern = eagle_aura_dash_pattern(proc, mode);
        configured = pattern && eagle_main_send(
            proc, mask, "setLineDashPattern:", pattern, 0, 0, 0);
    }

    bool animated = configured && eagle_add_aura_spatial_animation(
        proc,
        mask,
        "lineDashPhase",
        "0",
        mode == EagleIslandAuraComet ? "-92" : "-36",
        mode == EagleIslandAuraComet ? "2.20" : "1.45",
        false,
        mode == EagleIslandAuraComet
            ? "eagle.aura.spatial.comet"
            : "eagle.aura.spatial.chase"
    );

    if (effectRootOut) *effectRootOut = gradient;
    if (animatedLayerOut) *animatedLayerOut = mask;
    if (maskOut) *maskOut = mask;
    // The base layer owns both the gradient and its fixed capsule mask.
    eagle_main_msg(proc, gradient, "release", 0, 0, 0, 0);
    eagle_main_msg(proc, mask, "release", 0, 0, 0, 0);
    return configured && animated && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_verify_aura_spatial_style(RemoteCall *proc,
                                            uint64_t baseLayer,
                                            uint64_t effectRoot,
                                            uint64_t animatedLayer,
                                            uint64_t mask,
                                            int mode) {
    if (!proc || !baseLayer || !effectRoot || !animatedLayer || !mask ||
        !eagle_island_uses_spatial_style(mode)) return false;
    uint64_t superlayer = eagle_main_msg(
        proc, effectRoot, "superlayer", 0, 0, 0, 0);
    uint64_t installedMask = eagle_main_msg(
        proc, baseLayer, "mask", 0, 0, 0, 0);
    uint64_t animatedParent = effectRoot;
    const char *keyName = mode == EagleIslandAuraComet
        ? "eagle.aura.spatial.comet"
        : "eagle.aura.spatial.chase";
    uint64_t key = eagle_cached_NSString(proc, keyName);
    uint64_t animation = eagle_main_msg(
        proc,
        animatedLayer,
        "animationForKey:",
        key,
        0,
        0,
        0
    );
    return superlayer == baseLayer && installedMask == mask &&
        animatedParent == effectRoot && animation &&
        proc.healthy && !proc.lastCallTimedOut;
}
#endif

static bool eagle_island_tag_is_absent(RemoteCall *proc,
                                       uint64_t parent,
                                       NSInteger tag) {
    if (!proc || !parent) return false;
    if (eagle_island_main_invocation()) {
        bool readSucceeded = false;
        uint64_t value = eagle_main_read(
            proc,
            parent,
            "viewWithTag:",
            (uint64_t)tag,
            0,
            0,
            0,
            &readSucceeded
        );
        return readSucceeded && value == 0;
    }
    return proc.healthy && eagle_island_ui_msg(
        proc, parent, "viewWithTag:", (uint64_t)tag, 0, 0, 0) == 0;
}

static uint64_t eagle_remove_island_fallback(RemoteCall *proc,
                                             uint64_t preferredParent,
                                             bool removeCore,
                                             bool *verifiedOut) {
    if (verifiedOut) *verifiedOut = false;
    eagle_cleanup_scope_begin(proc);
    // Never scan every SpringBoard window for our tags. Each iOS 17/18 lookup
    // is an NSInvocation round-trip to the main thread; the old 64-window scan
    // took more than ten seconds on real devices and doubled in the two-view
    // build. Resolve the one safe host and reconcile only that subtree.
    uint64_t parent = preferredParent
        ? preferredParent
        : eagle_find_island_fallback_parent(proc);
    if (!parent) {
        eagle_island_trace("cleanup.fast", "host=missing");
        eagle_cleanup_scope_end(proc);
        return 0;
    }
    // Always discard an interrupted staging view. A rollback-tagged old view
    // is promoted back to the authoritative tag only when no committed view
    // exists; otherwise it is a stale predecessor and can be removed.
    uint64_t staging = eagle_island_ui_msg(
        proc, parent, "viewWithTag:",
        (uint64_t)kEagleIslandAuraStagingTag, 0, 0, 0);
    if (staging) eagle_main_send(
        proc, staging, "removeFromSuperview", 0, 0, 0, 0);
    uint64_t committed = eagle_island_ui_msg(
        proc, parent, "viewWithTag:",
        (uint64_t)kEagleIslandAuraTag, 0, 0, 0);
    uint64_t rollback = eagle_island_ui_msg(
        proc, parent, "viewWithTag:",
        (uint64_t)kEagleIslandAuraRollbackTag, 0, 0, 0);
    if (rollback) {
        if (committed) {
            eagle_main_send(
                proc, rollback, "removeFromSuperview", 0, 0, 0, 0);
        } else {
            eagle_main_send(
                proc, rollback, "setTag:",
                (uint64_t)kEagleIslandAuraTag, 0, 0, 0);
        }
    }
    const NSInteger tags[] = { kEagleIslandAuraBloomTag, kEagleIslandAuraTag };
    size_t tagCount = removeCore ? 2 : 1;
    for (size_t tagIndex = 0; tagIndex < tagCount; tagIndex++) {
        uint64_t existing = eagle_island_ui_msg(
            proc,
            parent,
            "viewWithTag:",
            (uint64_t)tags[tagIndex],
            0,
            0,
            0
        );
        if (existing) {
            if (eagle_island_main_invocation()) {
                eagle_main_send(
                    proc, existing, "removeFromSuperview", 0, 0, 0, 0);
            } else {
                eagle_perform_island_update(
                    proc, existing, "removeFromSuperview", 0);
            }
        }
    }
    bool stagingAbsent = eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraStagingTag);
    bool rollbackAbsent = eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraRollbackTag);
    bool bloomAbsent = eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraBloomTag);
    bool coreReady = !removeCore || eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraTag);
    bool verified = proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.cleanupBudgetExceeded &&
        stagingAbsent && rollbackAbsent && bloomAbsent && coreReady;
    if (verifiedOut) *verifiedOut = verified;
    eagle_island_trace(
        "cleanup.fast",
        "host=ready removeCore=%d verified=%d staging=%d rollback=%d bloom=%d core=%d",
        removeCore,
        verified,
        stagingAbsent,
        rollbackAbsent,
        bloomAbsent,
        coreReady
    );
    eagle_cleanup_scope_end(proc);
    return parent;
}

// A solid Glow uses the selected opaque color on both the native background
// and Eagle's decoration. Other styles keep their existing background rules.
static uint64_t eagle_island_background_color(int mode,
                                              uint64_t fullColor,
                                              uint64_t tintColor,
                                              uint64_t defaultColor) {
    return mode == 1 ? fullColor : (mode == 3 ? tintColor : defaultColor);
}

static bool eagle_style_island_surface(RemoteCall *proc,
                                       uint64_t surface,
                                       uint64_t fullColor,
                                       uint64_t tintFillColor,
                                       uint64_t blackColor,
                                       int mode) {
    if (!surface) return false;
    uint64_t layer = eagle_island_ui_msg(proc, surface, "layer", 0, 0, 0, 0);
    if (!layer) return false;

    eagle_remove_island_pulse(proc, layer);
    eagle_remove_aura_rainbow(proc, layer);
    if (mode == 0) {
        eagle_set_decimal_layer_value(proc, layer, "borderWidth", "0");
        eagle_set_decimal_layer_value(proc, layer, "shadowOpacity", "0");
        eagle_set_decimal_layer_value(proc, layer, "shadowRadius", "0");
        eagle_perform_island_update(proc, layer, "setBorderColor:", 0);
        eagle_perform_island_update(proc, layer, "setShadowColor:", 0);
        if (blackColor &&
            eagle_cached_remote_responds(proc, surface, "setBackgroundColor:")) {
            eagle_perform_island_update(proc, surface, "setBackgroundColor:", blackColor);
        }
        eagle_perform_island_update(proc, surface, "setNeedsDisplay", 0);
        return true;
    }

    uint64_t cgColor = eagle_island_ui_msg(proc, fullColor, "CGColor", 0, 0, 0, 0);
    if (!cgColor) return false;
    bool scheduled = false;
    if (eagle_cached_remote_responds(proc, layer, "setBorderColor:")) {
        eagle_perform_island_update(proc, layer, "setBorderColor:", cgColor);
        scheduled = true;
    }
    if (eagle_cached_remote_responds(proc, layer, "setShadowColor:")) {
        eagle_perform_island_update(proc, layer, "setShadowColor:", cgColor);
    }
    if (eagle_cached_remote_responds(proc, layer, "setMasksToBounds:")) {
        eagle_perform_island_update(proc, layer, "setMasksToBounds:", 0);
    }
    if (rc_runtime_ios_major_version() >= 18) {
        eagle_main_set_size(
            proc,
            layer,
            "setShadowOffset:",
            CGSizeMake(0.0, 1.0)
        );
    }
    // The native aperture remains adaptive while music, timers and recording
    // expand it. An 8 pt luminous core and broader halo strengthen Aura
    // without resizing Apple's content or changing its adaptive layout.
    eagle_set_cgfloat_layer_value(
        proc, layer, "borderWidth", 8.0);
    eagle_set_cgfloat_layer_value(
        proc, layer, "shadowRadius", 38.0);
    char auraShadowOpacity[32] = {0};
    snprintf(auraShadowOpacity, sizeof(auraShadowOpacity), "%.4f", (double)eagle_aura_shadow_opacity(1, 1.0));
    eagle_set_decimal_layer_value(proc, layer, "shadowOpacity", auraShadowOpacity);

    // Tint is a real opaque replacement for the software-black capsule. It is
    // not a translucent foreground wash. The gain-map path below removes the
    // remaining software fill while the physical camera cutouts stay black.
    uint64_t backgroundColor = eagle_island_background_color(
        mode, fullColor, tintFillColor, blackColor);
    if (backgroundColor &&
        eagle_cached_remote_responds(proc, surface, "setBackgroundColor:")) {
        eagle_perform_island_update(proc, surface, "setBackgroundColor:", backgroundColor);
    }
    if (mode == 2) eagle_add_island_pulse(proc, layer);
    if (mode == 4) {
        bool rainbowScheduled = eagle_add_aura_rainbow(
            proc, layer, true, 0);
        if (!rainbowScheduled) {
            gEagleIslandRainbowReady = false;
            eagle_remove_aura_rainbow(proc, layer);
        }
        eagle_island_trace(
            "native.rainbow",
            "scheduled=%d background=animated",
            rainbowScheduled
        );
    }

    eagle_perform_island_update(proc, surface, "setNeedsDisplay", 0);
    eagle_perform_island_update(proc, surface, "setNeedsLayout", 0);
    eagle_perform_island_update(proc, layer, "setNeedsDisplay", 0);
    return scheduled;
}

static bool eagle_island_surface_is_renderable(RemoteCall *proc, uint64_t surface) {
    if (!surface) return false;
    if (rc_runtime_ios_major_version() >= 18) {
        bool hidden = eagle_island_ui_msg(
            proc, surface, "isHidden", 0, 0, 0, 0);
        uint64_t window = eagle_island_ui_msg(proc, surface, "window", 0, 0, 0, 0);
        return !hidden && window != 0;
    }
    if (eagle_remote_responds(proc, surface, "isHidden") &&
        remote_msg(proc, surface, remote_sel(proc, "isHidden"), 0, 0, 0, 0)) {
        return false;
    }
    uint64_t window = eagle_safe_remote_msg(proc, surface, "window", 0, 0, 0, 0);
    if (!window || !eagle_remote_responds(proc, surface, "bounds")) return false;
    CGRect bounds = remote_getCGRect(proc, surface, remote_sel(proc, "bounds"));
    return bounds.size.width >= 20.0 && bounds.size.width <= 1500.0 &&
           bounds.size.height >= 10.0 && bounds.size.height <= 1500.0;
}

static bool eagle_verify_island_surface(RemoteCall *proc,
                                        uint64_t surface,
                                        int mode,
                                        uint64_t expectedBackgroundColor) {
    uint64_t layer = eagle_island_ui_msg(proc, surface, "layer", 0, 0, 0, 0);
    uint64_t borderColor = eagle_island_ui_msg(proc, layer, "borderColor", 0, 0, 0, 0);
    bool rainbowReady = mode != 4 ||
        eagle_verify_aura_rainbow(proc, layer, true);
    if (mode == 4) {
        if (!rainbowReady) {
            gEagleIslandRainbowReady = false;
            eagle_remove_aura_rainbow(proc, layer);
        }
        eagle_island_trace(
            "native.rainbow.verify",
            "ready=%d background=animated",
            rainbowReady);
    }
    uint64_t actualBackground = expectedBackgroundColor &&
        eagle_island_ui_responds(proc, surface, "backgroundColor")
        ? eagle_island_ui_msg(proc, surface, "backgroundColor", 0, 0, 0, 0)
        : 0;
    bool backgroundReady = !expectedBackgroundColor ||
        (actualBackground && eagle_island_ui_msg(
            proc,
            actualBackground,
            "isEqual:",
            expectedBackgroundColor,
            0,
            0,
            0
        ));
    bool renderable = eagle_island_surface_is_renderable(proc, surface);
    float actualShadowOpacity = -1;
    float expectedShadowOpacity = mode == 0 ? 0 : (float)eagle_aura_shadow_opacity(1, 1.0);
    bool shadowReady = layer && eagle_main_get_struct(proc, layer, "shadowOpacity",
        &actualShadowOpacity, sizeof(actualShadowOpacity)) && isfinite(actualShadowOpacity) &&
        fabsf(actualShadowOpacity - expectedShadowOpacity) <= 0.0001f;
    eagle_island_trace(
        "native.verify",
        "mode=%d border=%d background=%d renderable=%d",
        mode,
        borderColor != 0,
        backgroundReady,
        renderable
    );
    return borderColor != 0 && backgroundReady && renderable && shadowReady;
}

static bool eagle_verify_island_restore(RemoteCall *proc,
                                        uint64_t surface,
                                        uint64_t blackColor) {
    if (!surface || !blackColor) return false;
    uint64_t layer = eagle_island_ui_msg(
        proc, surface, "layer", 0, 0, 0, 0);
    uint64_t background = eagle_island_ui_msg(
        proc, surface, "backgroundColor", 0, 0, 0, 0);
    uint64_t borderColor = eagle_island_ui_msg(
        proc, layer, "borderColor", 0, 0, 0, 0);
    uint64_t shadowColor = eagle_island_ui_msg(
        proc, layer, "shadowColor", 0, 0, 0, 0);
    const char *animationKeyNames[] = {
        "eagle.islandAura.pulse",
        "eagle.aura.rainbow.border",
        "eagle.aura.rainbow.shadow",
        "eagle.aura.rainbow.background",
    };
    bool animationsRemoved = true;
    for (size_t index = 0;
         layer && index < sizeof(animationKeyNames) / sizeof(animationKeyNames[0]);
         index++) {
        uint64_t key = remote_NSString(proc, animationKeyNames[index]);
        if (eagle_island_ui_msg(
                proc, layer, "animationForKey:", key, 0, 0, 0)) {
            animationsRemoved = false;
            break;
        }
    }
    bool backgroundBlack = eagle_remote_objects_equal(
        proc, background, blackColor);
    bool verified = layer && backgroundBlack &&
        borderColor == 0 && shadowColor == 0 && animationsRemoved;
    eagle_island_trace(
        "restore.surface",
        "background=%d borderRemoved=%d shadowRemoved=%d animationsRemoved=%d verified=%d",
        backgroundBlack,
        borderColor == 0,
        shadowColor == 0,
        animationsRemoved,
        verified
    );
    return verified;
}

// Issue #10: a half-point lift for Aura and Island Gallery on reported models.
// Apply to the final frame so Gallery's artwork clamp cannot swallow the offset.
static CGRect eagle_issue10_aura_frame(CGRect frame, const char *machine) {
    if (machine &&
        (strcmp(machine, "iPhone16,2") == 0 || strcmp(machine, "iPhone17,3") == 0)) {
        frame.origin.y -= 0.5;
    }
    return frame;
}

static CGRect eagle_island_fallback_frame(RemoteCall *proc, uint64_t parent) {
    if (eagle_island_main_invocation()) {
        EagleDisplayGeometry display = eagle_display_geometry();
        bool firstGenerationIsland =
            eagle_aura_uses_iphone14_pro_geometry();
        bool iphone16Island = eagle_aura_uses_iphone16_geometry();
        // iPhone 14 Pro/Max uses a model-scoped vertical calibration. Keep its
        // 39-point capsule close to the hardware instead of the oversized
        // 45-point frame used by the first correction.
        CGFloat frameY = firstGenerationIsland
            ? 10.0
            : (iphone16Island ? 10.0 : 13.0);
        CGFloat frameHeight = 39.0;
        // The physical System Aperture does not resize when Display Zoom is
        // changed. Build the Aura directly in the live SpringBoard host's
        // coordinate space and keep its point geometry fixed. Applying the
        // display factor here used to shrink and offset the light while the
        // hardware Island stayed in exactly the same place.
        CGRect hostBounds = CGRectZero;
        bool hostBoundsRead = parent && eagle_main_get_struct(
            proc, parent, "bounds", &hostBounds, sizeof(hostBounds));
        CGFloat hostWidth = hostBoundsRead &&
            hostBounds.size.width >= 250.0 &&
            hostBounds.size.width <= 600.0
            ? hostBounds.size.width
            : display.logicalBounds.size.width;
        CGRect hostFrame = CGRectMake(
            (hostWidth - 134.0) / 2.0,
            frameY,
            134.0,
            frameHeight
        );
        eagle_island_trace(
            "geometry.profile",
            "profile=%s source=fixed-host hostWidth=%.2f frame=%.2f,%.2f,%.2f,%.2f",
            firstGenerationIsland
                ? "iphone14-pro"
                : (iphone16Island ? "iphone16" : "default"),
            hostWidth,
            hostFrame.origin.x,
            hostFrame.origin.y,
            hostFrame.size.width,
            hostFrame.size.height
        );
        return hostFrame;
    }
    CGRect bounds = CGRectZero;
    if (eagle_remote_responds(proc, parent, "bounds")) {
        bounds = remote_getCGRect(proc, parent, remote_sel(proc, "bounds"));
    }
    if (!(bounds.size.width >= 250 && bounds.size.width <= 1500)) {
        uint64_t screenClass = remote_getClass(proc, "UIScreen");
        uint64_t screen = eagle_safe_remote_msg(proc, screenClass, "mainScreen", 0, 0, 0, 0);
        if (screen && eagle_remote_responds(proc, screen, "bounds")) {
            bounds = remote_getCGRect(proc, screen, remote_sel(proc, "bounds"));
        }
    }

    CGFloat width = bounds.size.width >= 250 && bounds.size.width <= 1500
        ? bounds.size.width
        : 390.0;
    CGFloat parentHeight = bounds.size.height >= 20 && bounds.size.height <= 1500
        ? bounds.size.height
        : 54.0;
    CGFloat auraWidth = 132.0;
    CGFloat auraHeight = 38.0;
    CGFloat y = parentHeight > 120.0
        ? 10.0
        : MAX(4.0, MIN(14.0, (parentHeight - auraHeight) / 2.0));
    return CGRectMake((width - auraWidth) / 2.0, y, auraWidth, auraHeight);
}

static uint64_t eagle_new_island_fallback_view(RemoteCall *proc,
                                                uint64_t viewClass) {
    uint64_t view = eagle_island_main_invocation()
        ? eagle_main_msg(proc, viewClass, "new", 0, 0, 0, 0)
        : RemoteArbCall(proc, objc_alloc, viewClass);
    if (view && !eagle_island_main_invocation()) {
        view = eagle_safe_remote_msg(proc, view, "init", 0, 0, 0, 0);
    }
    return view;
}

// Photo Aura keeps the same single UIView/CALayer fallback used by the
// verified compact styles. The app decodes the bundled PNG locally, copies
// only its bytes into SpringBoard, and assigns the resulting CGImage directly
// to that existing layer. No gradient, mask, image subview, or extra remote
// hierarchy is introduced.
static bool eagle_verify_island_live_animation(RemoteCall *proc, uint64_t layer) {
    if (!proc || !layer || !proc.healthy || proc.lastCallTimedOut) return false;
    if (UIAccessibilityIsReduceMotionEnabled()) return true;
    bool ownedLive = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope keyOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "eagle.islandGallery.live") : 0
    };
    uint64_t key = ownedLive ? keyOwnership.object : eagle_cached_NSString(proc, "eagle.islandGallery.live");
    uint64_t animation = key
        ? eagle_main_msg(proc, layer, "animationForKey:", key, 0, 0, 0)
        : 0;
    uint64_t values = animation
        ? eagle_cached_safe_remote_msg(proc, animation, "values", 0, 0, 0, 0) : 0;
    uint64_t count = values
        ? eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0) : 0;
    return animation != 0 && count == 17 && proc.healthy && !proc.lastCallTimedOut;
}

// The proven photo layer owns the loop, using the same contents animation as
// Dock. Frames already carry Vortex's exact 1200x500 alpha mask. No new host,
// player, view hierarchy, geometry, or remote-call mechanism is introduced.
static bool eagle_install_island_live_texture(RemoteCall *proc, uint64_t layer, bool startAnimation) {
    if (!proc || !layer || !proc.healthy || proc.lastCallTimedOut) return false;
    bool ownedLive = rc_runtime_ios_major_version() == 27;
    char path[4096] = {0};
    unsigned char expectedHashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
    pthread_mutex_lock(&eagle_island_live_lock);
    strlcpy(path, eagle_island_live_directory, sizeof(path));
    bool configured = eagle_island_live_configured;
    memcpy(expectedHashes, eagle_island_live_hashes, sizeof(expectedHashes));
    pthread_mutex_unlock(&eagle_island_live_lock);
    if (!configured || path[0] == '\0') {
        eagle_island_trace("island.live", "result=failed reason=missing-receipt");
        return false;
    }
    int directoryFD = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (directoryFD < 0) {
        eagle_island_trace("island.live", "result=failed reason=invalid-directory");
        return false;
    }
    @try {
    bool reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    // Stage a still image while the candidate is detached. Core Animation
    // motion is started only after its UIView belongs to the verified window.
    int count = (!startAnimation || reduceMotion) ? 1 : 17;
    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    EagleRemoteRetainScope valuesOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    uint64_t values = 0;
    if (ownedLive) {
        uint64_t allocation = eagle_cached_safe_remote_msg(
            proc, arrayClass, "alloc", 0, 0, 0, 0);
        values = allocation ? eagle_cached_safe_remote_msg(
            proc, allocation, "initWithCapacity:", count, 0, 0, 0) : 0;
        valuesOwnership.object = values;
    } else {
        values = eagle_cached_safe_remote_msg(
            proc, arrayClass, "arrayWithCapacity:", count, 0, 0, 0);
    }
    if (!values) {
        eagle_island_trace("island.live", "result=failed reason=array-create path=%s", path);
        return false;
    }
    for (int index = 1; index <= count; index++) {
        @autoreleasepool {
            // The directory FD and frame bytes stay pinned across the digest
            // check and UIImage decode. A swapped valid PNG cannot pass on
            // dimensions alone.
            NSData *bytes = eagle_island_read_verified_frame(directoryFD, index, expectedHashes[index - 1]);
            if (!bytes) {
                eagle_island_trace("island.live", "result=failed reason=frame-integrity index=%d", index);
                return false;
            }
            UIImage *frame = [UIImage imageWithData:bytes];
            if (!frame.CGImage || CGImageGetWidth(frame.CGImage) != 1200 ||
                CGImageGetHeight(frame.CGImage) != 500) {
                eagle_island_trace("island.live", "result=failed reason=frame-decode index=%d bytes=%lu", index, (unsigned long)bytes.length);
                return false;
            }
            // The compact Island is rendered below 600 physical pixels wide
            // on the supported phones. Keep the original package/mask and
            // 17-frame timing, but avoid retaining 40.8 MB of decoded textures
            // inside SpringBoard for a 174-point overlay (10.2 MB at 600x250).
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
            format.scale = 1;
            format.opaque = NO;
            format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
                initWithSize:CGSizeMake(600, 250) format:format];
            UIImage *texture = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                CGContextSetInterpolationQuality(context.CGContext, kCGInterpolationHigh);
                [frame drawInRect:CGRectMake(0, 0, 600, 250)];
            }];
            NSData *textureBytes = texture ? UIImagePNGRepresentation(texture) : nil;
            uint64_t image = textureBytes
                ? eagle_build_remote_image(proc, textureBytes, "island-gallery-live") : 0;
            uint64_t cgImage = image ? remote_msg(
                proc, image, eagle_cached_sel(proc, "CGImage"), 0, 0, 0, 0) : 0;
            if (cgImage) {
                eagle_cached_safe_remote_msg(proc, values, "addObject:", cgImage, 0, 0, 0);
            }
            if (image) remote_msg(proc, image, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
            if (!cgImage || !proc.healthy || proc.lastCallTimedOut) {
                eagle_island_trace("island.live", "result=failed reason=remote-frame index=%d image=%llu cg=%llu healthy=%d timeout=%d", index, image, cgImage, proc.healthy, proc.lastCallTimedOut);
                return false;
            }
        }
    }
    uint64_t actualCount = eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0);
    uint64_t first = actualCount == (uint64_t)count
        ? eagle_cached_safe_remote_msg(proc, values, "objectAtIndex:", 0, 0, 0, 0) : 0;
    EagleRemoteRetainScope gravityOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "resizeAspectFill") : 0
    };
    uint64_t gravity = ownedLive ? gravityOwnership.object : eagle_cached_NSString(proc, "resizeAspectFill");
    if (!first || !gravity ||
        !eagle_main_send(proc, layer, "setContents:", first, 0, 0, 0) ||
        !eagle_main_send(proc, layer, "setContentsGravity:", gravity, 0, 0, 0)) {
        eagle_island_trace("island.live", "result=failed reason=static-install count=%llu first=%llu gravity=%llu healthy=%d timeout=%d", actualCount, first, gravity, proc.healthy, proc.lastCallTimedOut);
        return false;
    }
    if (!startAnimation || reduceMotion) {
        eagle_island_trace("island.live", "stage=poster ready=1 motionRequested=%d reduceMotion=%d", startAnimation, reduceMotion);
        return proc.healthy && !proc.lastCallTimedOut;
    }
    uint64_t animationClass = eagle_cached_class(proc, "CAKeyframeAnimation");
    EagleRemoteRetainScope contentsOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "contents") : 0
    };
    uint64_t contents = ownedLive ? contentsOwnership.object : eagle_cached_NSString(proc, "contents");
    EagleRemoteRetainScope animationOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    uint64_t animation = 0;
    if (ownedLive) {
        uint64_t allocation = eagle_cached_safe_remote_msg(proc, animationClass, "alloc", 0, 0, 0, 0);
        animation = allocation ? eagle_cached_safe_remote_msg(proc, allocation, "init", 0, 0, 0, 0) : 0;
        animationOwnership.object = animation;
        if (!animation || !contents || !eagle_cached_remote_responds(proc, animation, "setKeyPath:")) return false;
        remote_msg(proc, animation, eagle_cached_sel(proc, "setKeyPath:"), contents, 0, 0, 0);
    } else {
        animation = eagle_cached_safe_remote_msg(proc, animationClass, "animationWithKeyPath:", contents, 0, 0, 0);
    }
    EagleRemoteRetainScope discreteOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
    };
    uint64_t discrete = ownedLive ? discreteOwnership.object : eagle_cached_NSString(proc, "discrete");
    if (!animation || !discrete) {
        eagle_island_trace("island.live", "result=failed reason=animation-create animation=%llu discrete=%llu", animation, discrete);
        return false;
    }
    eagle_cached_safe_remote_msg(proc, animation, "setValues:", values, 0, 0, 0);
    eagle_cached_safe_remote_msg(proc, animation, "setCalculationMode:", discrete, 0, 0, 0);
    if (!proc.healthy || proc.lastCallTimedOut ||
        !(ownedLive
            ? (eagle_dock_gallery_set_owned_animation_decimal(proc, animation, "duration", "2.833333") &&
               eagle_dock_gallery_set_owned_animation_decimal(proc, animation, "repeatCount", "999999"))
            : (eagle_set_remote_decimal_value(proc, animation, "duration", "2.833333") &&
               eagle_set_remote_decimal_value(proc, animation, "repeatCount", "999999")))) {
        eagle_island_trace("island.live", "result=failed reason=animation-config healthy=%d timeout=%d", proc.healthy, proc.lastCallTimedOut);
        return false;
    }
    EagleRemoteRetainScope keyOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "eagle.islandGallery.live") : 0
    };
    uint64_t key = ownedLive ? keyOwnership.object : eagle_cached_NSString(proc, "eagle.islandGallery.live");
    bool attached = key && eagle_main_send(proc, layer, "addAnimation:forKey:", animation, key, 0, 0);
    bool verified = attached && eagle_verify_island_live_animation(proc, layer);
    eagle_island_trace("island.live", "result=%d reason=animation-verify key=%llu attached=%d verified=%d healthy=%d timeout=%d", verified, key, attached, verified, proc.healthy, proc.lastCallTimedOut);
    return verified;
    } @finally {
        close(directoryFD);
    }
}

static bool eagle_install_island_static_texture(RemoteCall *proc,
                                                 uint64_t layer,
                                                 UIImage *source,
                                                 const char *label,
                                                 uint64_t *imageOwnerOut,
                                                 uint64_t *contentsOut) {
    if (imageOwnerOut) *imageOwnerOut = 0;
    if (contentsOut) *contentsOut = 0;
    if (!proc || !layer || !source.CGImage || !proc.healthy || proc.lastCallTimedOut) return false;
    NSData *bytes = UIImagePNGRepresentation(source);
    uint64_t image = eagle_build_remote_image(proc, bytes, label);
    if (!image) return false;
    // Transfer the existing +1 before any later getter or setter can throw.
    // Its caller keeps the CGImage owner alive through attach and verification.
    bool callerOwnsImage = imageOwnerOut && contentsOut;
    if (callerOwnsImage) *imageOwnerOut = image;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope localImageOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 && !callerOwnsImage ? image : 0
    };
    uint64_t cgImage = eagle_main_msg(proc, image, "CGImage", 0, 0, 0, 0);
    if (contentsOut) *contentsOut = cgImage;
    EagleRemoteRetainScope gravityOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "resizeAspectFill") : 0
    };
    uint64_t gravity = owned27 ? gravityOwner.object : eagle_cached_NSString(proc, "resizeAspectFill");
    bool installed = cgImage && gravity &&
        eagle_main_send(proc, layer, "setContents:", cgImage, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setContentsGravity:", gravity, 0, 0, 0);
    if (!callerOwnsImage && !owned27) {
        remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
    }
    return installed && proc.healthy && !proc.lastCallTimedOut;
}

// Eagle frames are generated locally and use the established contents pipeline.

static bool eagle_install_photo_aura_texture(RemoteCall *proc,
                                             uint64_t layer,
                                             int mode,
                                             uint64_t *imageOwnerOut,
                                             uint64_t *contentsOut) {
    if (imageOwnerOut) *imageOwnerOut = 0;
    if (contentsOut) *contentsOut = 0;
    if (!proc || !layer || !proc.healthy || proc.lastCallTimedOut) return false;
    if (mode == EagleIslandGalleryLive) return eagle_install_island_live_texture(proc, layer, false);
    NSString *assetName = nil;
    switch (mode) {
        case EagleIslandAuraPhotoGalaxy:
            assetName = @"PhotoAuraGalaxy";
            break;
        case EagleIslandAuraPhotoRainbow:
            assetName = @"PhotoAuraRainbow";
            break;
        case EagleIslandAuraPhotoInferno:
            assetName = @"PhotoAuraInferno";
            break;
        case EagleIslandAuraPhotoSky:
            assetName = @"PhotoAuraSky";
            break;
        case EagleIslandAuraPhotoVortex:
            assetName = @"PhotoAuraVortex";
            break;
        case EagleIslandAuraPhotoBubblegum:
            assetName = @"PhotoAuraBubblegum";
            break;
        case EagleIslandAuraPhotoTraffic:
            assetName = @"PhotoAuraTraffic";
            break;
        case EagleIslandAuraPhotoDuckMood:
            assetName = @"PhotoAuraDuckMood";
            break;
        case EagleIslandAuraPhotoBlueScreen:
            assetName = @"PhotoAuraBlueScreen";
            break;
        case EagleIslandAuraPhotoWalkingFlame:
            assetName = @"PhotoAuraWalkingFlame";
            break;
        default:
            return false;
    }
    UIImage *source = [UIImage imageNamed:assetName];
    return eagle_install_island_static_texture(
        proc, layer, source, "photo-aura", imageOwnerOut, contentsOut);
}

// Dock Gallery uses the same local-to-remote image transfer as Photo Aura,
// but installs the texture on the proven Dock overlay. The bundled image is
// already rendered at the exact 382x106-point (@3x) Dock aspect ratio, so Core
// Animation never has to stretch it.
// Detached Live animation objects cross multiple calls. Give their strings
// and numeric KVC arguments explicit ownership rather than relying on the
// lifetime of a factory's autorelease pool. Other renderers keep their APIs.
static uint64_t eagle_dock_gallery_owned_string(RemoteCall *proc, const char *text) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut || !text) return 0;
    uint64_t buffer = remote_alloc_str(proc, text);
    if (!buffer) return 0;
    @try {
        uint64_t cls = eagle_cached_class(proc, "NSString");
        uint64_t allocation = cls ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
        return allocation ? remote_msg(proc, allocation,
            eagle_cached_sel(proc, "initWithUTF8String:"), buffer, 0, 0, 0) : 0;
    } @finally {
        if (proc.healthy && !proc.lastCallTimedOut && !proc.trojanMemIsStackFallback)
            RemoteArbCall(proc, free, buffer);
    }
}

static bool eagle_dock_gallery_set_owned_animation_decimal(RemoteCall *proc,
                                                              uint64_t animation,
                                                              const char *keyName,
                                                              const char *value) {
    EagleRemoteRetainScope valueOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = eagle_dock_gallery_owned_string(proc, value)
    };
    EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = eagle_dock_gallery_owned_string(proc, keyName)
    };
    EagleRemoteRetainScope numberOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    if (!valueOwner.object || !keyOwner.object ||
        !eagle_cached_remote_responds(proc, animation, "setValue:forKey:")) return false;
    uint64_t cls = eagle_cached_class(proc, "NSDecimalNumber");
    uint64_t allocation = cls ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
    numberOwner.object = allocation ? remote_msg(proc, allocation,
        eagle_cached_sel(proc, "initWithString:"), valueOwner.object, 0, 0, 0) : 0;
    if (!numberOwner.object || !proc.healthy || proc.lastCallTimedOut) return false;
    remote_msg(proc, animation, eagle_cached_sel(proc, "setValue:forKey:"),
        numberOwner.object, keyOwner.object, 0, 0);
    return proc.healthy && !proc.lastCallTimedOut;
}

// PNG byte length does not bound decoded memory. Keep remote Live's 17-frame
// set below 32 MiB by canonicalizing only high-depth/excess-stride frames.
// Standard frames, static artwork and other renderers retain their pixels.
static UIImage *eagle_dock_gallery_bounded_live_frame(UIImage *frame, bool remoteLive) {
    if (!remoteLive) return frame;
    CGImageRef input = frame.CGImage;
    if (!input) return nil;
    size_t width = CGImageGetWidth(input), height = CGImageGetHeight(input);
    if (width != 1146 || height != 318 || width > SIZE_MAX / 4) return nil;
    size_t row = CGImageGetBytesPerRow(input);
    const size_t decodedSetLimit = 32 * 1024 * 1024;
    size_t rowLimit = width * 4 + 63;
    bool bounded = row > 0 && row <= rowLimit && height <= SIZE_MAX / row &&
        row * height <= decodedSetLimit / 17;
    if (CGImageGetBitsPerComponent(input) <= 8 && CGImageGetBitsPerPixel(input) <= 32 && bounded) return frame;
    size_t outputRow = width * 4;
    if (height > SIZE_MAX / outputRow || outputRow * height > decodedSetLimit / 17) return nil;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = colorSpace ? CGBitmapContextCreate(NULL, width, height, 8, outputRow,
        colorSpace, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    if (colorSpace) CGColorSpaceRelease(colorSpace);
    if (!context) return nil;
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), input);
    CGImageRef output = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    UIImage *result = output ? [UIImage imageWithCGImage:output scale:frame.scale orientation:frame.imageOrientation] : nil;
    if (output) CGImageRelease(output);
    if (!result.CGImage || CGImageGetBitsPerComponent(result.CGImage) > 8 ||
        CGImageGetBitsPerPixel(result.CGImage) > 32 || CGImageGetBytesPerRow(result.CGImage) != outputRow) return nil;
    eagle_island_trace("dock.gallery.frame-format",
        "normalized=1 width=%zu height=%zu inputBpc=%zu inputBpp=%zu inputRow=%zu outputBpc=%zu outputBpp=%zu outputRow=%zu decodedSet=%zu limit=%zu",
        width, height, CGImageGetBitsPerComponent(input), CGImageGetBitsPerPixel(input), row,
        CGImageGetBitsPerComponent(result.CGImage), CGImageGetBitsPerPixel(result.CGImage),
        CGImageGetBytesPerRow(result.CGImage), outputRow * height * 17, decodedSetLimit);
    return result;
}

static bool eagle_install_dock_gallery_texture(RemoteCall *proc,
                                               uint64_t layer,
                                               int mode) {
    if (!proc || !layer || !eagle_is_dock_gallery_mode(mode) ||
        !proc.healthy || proc.lastCallTimedOut) return false;
    NSString *assetName = nil;
    bool remoteFrames = false;
    const char *animationFramePrefix = NULL;
    const char *animationKeyName = NULL;
    int animationFrameCount = 17;
    double animationDuration = 2.833333;
    char remoteDirectoryPath[4096] = {0};
    unsigned char remoteHashes[17][CC_SHA256_DIGEST_LENGTH] = {{0}};
    int directoryFD = -1;
    switch (mode) {
        case EagleDockGalleryBubblegum:
            assetName = @"DockGalleryBubblegum";
            break;
        case EagleDockGallerySpringfield:
            assetName = @"DockGallerySpringfield";
            break;
        case EagleDockGalleryBikiniBottom:
            assetName = @"DockGalleryBikiniBottom";
            break;
        case EagleDockGalleryNeonChase:
            assetName = @"DockGalleryNeonChase01";
            animationFramePrefix = "DockGalleryNeonChase";
            animationKeyName = "eagle.dockGallery.neonChase";
            break;
        case EagleDockGalleryNeonDrift:
            assetName = @"DockGalleryNeonDrift01";
            animationFramePrefix = "DockGalleryNeonDrift";
            animationKeyName = "eagle.dockGallery.neonDrift";
            break;
        case EagleDockGalleryGlitchOrbit:
            assetName = @"DockGalleryGlitchOrbit01";
            animationFramePrefix = "DockGalleryGlitchOrbit";
            animationKeyName = "eagle.dockGallery.glitchOrbit";
            break;
        case EagleDockGalleryPopGlasses:
            assetName = @"DockGalleryPopGlasses01";
            animationFramePrefix = "DockGalleryPopGlasses";
            animationKeyName = "eagle.dockGallery.popGlasses";
            break;
        case EagleDockGalleryInfernoWings:
            assetName = @"DockGalleryInfernoWings01";
            animationFramePrefix = "DockGalleryInfernoWings";
            animationKeyName = "eagle.dockGallery.infernoWings";
            break;
        case EagleDockGalleryCoolCat:
            assetName = @"DockGalleryCoolCat01";
            animationFramePrefix = "DockGalleryCoolCat";
            animationKeyName = "eagle.dockGallery.coolCat";
            break;
        case EagleDockGalleryCyberLove:
            assetName = @"DockGalleryCyberLove01";
            animationFramePrefix = "DockGalleryCyberLove";
            animationKeyName = "eagle.dockGallery.cyberLove";
            break;
        case EagleDockGalleryPaddedRoom:
            assetName = @"DockGalleryPaddedRoom01";
            animationFramePrefix = "DockGalleryPaddedRoom";
            animationKeyName = "eagle.dockGallery.paddedRoom";
            break;
        case EagleDockGalleryNoirVision:
            assetName = @"DockGalleryNoirVision01";
            animationFramePrefix = "DockGalleryNoirVision";
            animationKeyName = "eagle.dockGallery.noirVision";
            break;
        case EagleDockGalleryThirstyCat:
            assetName = @"DockGalleryThirstyCat01";
            animationFramePrefix = "DockGalleryThirstyCat";
            animationKeyName = "eagle.dockGallery.thirstyCat";
            break;
        case EagleDockGalleryDuckMood:
            assetName = @"DockGalleryDuckMood";
            break;
        case EagleDockGalleryBlueScreen:
            assetName = @"DockGalleryBlueScreen";
            break;
        case EagleDockGalleryWalkingFlame:
            assetName = @"DockGalleryWalkingFlame";
            break;
        case EagleDockGalleryPrismBlur:
            assetName = @"DockGalleryPrismBlur01";
            animationFramePrefix = "DockGalleryPrismBlur";
            animationKeyName = "eagle.dockGallery.prismBlur";
            break;
        case EagleDockGalleryRemote: {
            pthread_mutex_lock(&eagle_remote_dock_lock);
            strlcpy(remoteDirectoryPath,
                    eagle_remote_dock_directory,
                    sizeof(remoteDirectoryPath));
            animationFrameCount = eagle_remote_dock_frame_count;
            animationDuration = eagle_remote_dock_duration;
            bool configured = eagle_remote_dock_configured;
            memcpy(remoteHashes, eagle_remote_dock_hashes, sizeof(remoteHashes));
            pthread_mutex_unlock(&eagle_remote_dock_lock);
            if (!configured || remoteDirectoryPath[0] == '\0' ||
                (animationFrameCount != 1 && animationFrameCount != 17) ||
                animationDuration <= 0.0) return false;
            directoryFD = open(remoteDirectoryPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (directoryFD < 0) return false;
            remoteFrames = true;
            animationKeyName = "eagle.dockGallery.remote";
            break;
        }
        default:
            return false;
    }
    @try {
    NSData *remoteFirstBytes = remoteFrames
        ? eagle_read_verified_gallery_frame(directoryFD, 1, remoteHashes[0],
                                            16 * 1024 * 1024, 1146, 318)
        : nil;
    UIImage *source = remoteFrames
        ? (remoteFirstBytes ? [UIImage imageWithData:remoteFirstBytes] : nil)
        : [UIImage imageNamed:assetName];
    if (remoteFrames && (!source.CGImage ||
        CGImageGetWidth(source.CGImage) != 1146 || CGImageGetHeight(source.CGImage) != 318)) return false;
    bool boundedRemoteLive = rc_runtime_ios_major_version() == 27 && remoteFrames && animationFrameCount == 17;
    source = eagle_dock_gallery_bounded_live_frame(source, boundedRemoteLive);
    if (!source) return false;
    NSData *bytes = source ? UIImagePNGRepresentation(source) : nil;
    uint64_t image = eagle_build_remote_image(proc, bytes, "dock-gallery");
    if (!image) return false;
    bool ownsPoster = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope posterOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = ownsPoster ? image : 0
        };

    uint64_t cgImage = eagle_main_msg(proc, image, "CGImage", 0, 0, 0, 0);
    bool ownedLive = ownsPoster && (animationFramePrefix || (remoteFrames && animationFrameCount == 17));
    EagleRemoteRetainScope gravityOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownsPoster ? eagle_dock_gallery_owned_string(proc, "resizeAspectFill") : 0
    };
    uint64_t gravity = ownsPoster ? gravityOwnership.object : eagle_cached_NSString(proc, "resizeAspectFill");
    bool installed = cgImage && gravity &&
        eagle_main_send(proc, layer, "setContents:", cgImage, 0, 0, 0) &&
        eagle_main_send(
            proc, layer, "setContentsGravity:", gravity, 0, 0, 0);
    if (!ownsPoster) remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
    if (!installed || (!animationFramePrefix && !remoteFrames) ||
        !animationKeyName) {
        return installed && proc.healthy && !proc.lastCallTimedOut;
    }
    if (remoteFrames && animationFrameCount == 1) {
        return proc.healthy && !proc.lastCallTimedOut;
    }

    // Each supplied clip is sampled to 17 exact-size PNG frames over 2.83 s.
    // Core Animation owns the loop after Apply, so SpringBoard never opens a
    // media file, creates an AVPlayer, or performs video decoding. Keep the
    // static first frame when Reduce Motion is enabled.
    if (UIAccessibilityIsReduceMotionEnabled()) {
        return proc.healthy && !proc.lastCallTimedOut;
    }

    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    EagleRemoteRetainScope valuesOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    uint64_t values = 0;
    if (ownsPoster) {
        uint64_t allocation = eagle_cached_safe_remote_msg(
            proc, arrayClass, "alloc", 0, 0, 0, 0);
        values = allocation ? eagle_cached_safe_remote_msg(
            proc, allocation, "initWithCapacity:", animationFrameCount, 0, 0, 0) : 0;
        valuesOwnership.object = values;
    } else {
        values = eagle_cached_safe_remote_msg(
            proc, arrayClass, "arrayWithCapacity:", 17, 0, 0, 0);
    }
    if (!values) return false;
    // The verified poster already is frame 1. Keep its owner alive and reuse
    // that CGImage instead of transferring/decoding the same PNG twice.
    int firstFrame = 1;
    if (ownsPoster) {
        eagle_cached_safe_remote_msg(proc, values, "addObject:", cgImage, 0, 0, 0);
        uint64_t count = eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0);
        if (count != 1 || !proc.healthy || proc.lastCallTimedOut) return false;
        firstFrame = 2;
    }
    for (int index = firstFrame; index <= animationFrameCount; index++) {
        @autoreleasepool {
        NSString *frameName = remoteFrames
            ? nil
            : [NSString stringWithFormat:@"%s%02d", animationFramePrefix, index];
        NSData *remoteFrameBytes = remoteFrames
            ? eagle_read_verified_gallery_frame(directoryFD, index, remoteHashes[index - 1],
                                                16 * 1024 * 1024, 1146, 318)
            : nil;
        UIImage *frame = remoteFrames
            ? (remoteFrameBytes ? [UIImage imageWithData:remoteFrameBytes] : nil)
            : [UIImage imageNamed:frameName];
        if (remoteFrames && (!frame.CGImage ||
            CGImageGetWidth(frame.CGImage) != 1146 || CGImageGetHeight(frame.CGImage) != 318)) return false;
        frame = eagle_dock_gallery_bounded_live_frame(frame, boundedRemoteLive);
        if (!frame) return false;
        NSData *frameBytes = frame ? UIImagePNGRepresentation(frame) : nil;
        // Highly detailed frames can exceed the stable per-operation transfer
        // envelope even though each PNG is individually valid. Keep the full
        // resolution first frame, but transfer complex motion frames at the
        // Dock's 2x pixel size. The layer retains the same verified geometry,
        // aspect ratio and capsule mask while remote traffic stays bounded.
        if (frameBytes.length > 448 * 1024) {
            CGSize transferSize = CGSizeMake(764.0, 212.0);
            UIGraphicsBeginImageContextWithOptions(transferSize, NO, 1.0);
            [frame drawInRect:(CGRect){ .origin = CGPointZero,
                                        .size = transferSize }];
            UIImage *reducedFrame = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            NSData *reducedBytes = reducedFrame
                ? UIImagePNGRepresentation(reducedFrame)
                : nil;
            if (reducedBytes.length > 0) frameBytes = reducedBytes;
        }
        uint64_t remoteFrame = eagle_build_remote_image(
            proc, frameBytes, "dock-gallery-animation");
        uint64_t remoteCGImage = remoteFrame
            ? remote_msg(
                proc, remoteFrame, eagle_cached_sel(proc, "CGImage"), 0, 0, 0, 0)
            : 0;
        if (remoteCGImage) {
            eagle_cached_safe_remote_msg(
                proc, values, "addObject:", remoteCGImage, 0, 0, 0);
        }
        bool appended = remoteCGImage && proc.healthy && !proc.lastCallTimedOut;
        if (remoteFrame) {
            remote_msg(
                proc, remoteFrame, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
        }
        if (!appended || !proc.healthy || proc.lastCallTimedOut) return false;
        }
    }

    if (ownsPoster) {
        uint64_t count = eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0);
        if (count != (uint64_t)animationFrameCount || !proc.healthy || proc.lastCallTimedOut) return false;
    }
    uint64_t animationClass = eagle_cached_class(proc, "CAKeyframeAnimation");
    EagleRemoteRetainScope contentsOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "contents") : 0
    };
    uint64_t contentsPath = ownedLive ? contentsOwnership.object : eagle_cached_NSString(proc, "contents");
    EagleRemoteRetainScope animationOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    uint64_t animation = 0;
    if (ownedLive) {
        uint64_t allocation = eagle_cached_safe_remote_msg(proc, animationClass, "alloc", 0, 0, 0, 0);
        animation = allocation ? eagle_cached_safe_remote_msg(proc, allocation, "init", 0, 0, 0, 0) : 0;
        animationOwnership.object = animation;
        if (!animation || !contentsPath || !eagle_cached_remote_responds(proc, animation, "setKeyPath:")) return false;
        remote_msg(proc, animation, eagle_cached_sel(proc, "setKeyPath:"), contentsPath, 0, 0, 0);
    } else {
        animation = eagle_cached_safe_remote_msg(proc, animationClass, "animationWithKeyPath:", contentsPath, 0, 0, 0);
    }
    EagleRemoteRetainScope discreteOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
    };
    uint64_t discrete = ownedLive ? discreteOwnership.object : eagle_cached_NSString(proc, "discrete");
    if (!animation || !discrete) return false;
    eagle_cached_safe_remote_msg(
        proc, animation, "setValues:", values, 0, 0, 0);
    eagle_cached_safe_remote_msg(
        proc, animation, "setCalculationMode:", discrete, 0, 0, 0);
    char durationString[32] = {0};
    snprintf(durationString, sizeof(durationString), "%.6f", animationDuration);
    bool configured = proc.healthy && !proc.lastCallTimedOut &&
        (ownedLive
            ? (eagle_dock_gallery_set_owned_animation_decimal(proc, animation, "duration", durationString) &&
               eagle_dock_gallery_set_owned_animation_decimal(proc, animation, "repeatCount", "999999"))
            : (eagle_set_remote_decimal_value(proc, animation, "duration", durationString) &&
               eagle_set_remote_decimal_value(proc, animation, "repeatCount", "999999")));
    if (!configured) return false;

    EagleRemoteRetainScope keyOwnership __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = ownedLive ? eagle_dock_gallery_owned_string(proc, animationKeyName) : 0
    };
    uint64_t animationKey = ownedLive ? keyOwnership.object : eagle_cached_NSString(proc, animationKeyName);
    if (!animationKey || !proc.healthy || proc.lastCallTimedOut) return false;
    bool attached = eagle_main_send(
        proc,
        layer,
        "addAnimation:forKey:",
        animation,
        animationKey,
        0,
        0
    );
    uint64_t verified = attached
        ? eagle_main_msg(
            proc, layer, "animationForKey:", animationKey, 0, 0, 0)
        : 0;
    return verified != 0 && proc.healthy && !proc.lastCallTimedOut;
    } @finally {
        if (directoryFD >= 0) close(directoryFD);
    }
}

static bool eagle_prepare_island_fallback_view(RemoteCall *proc,
                                                uint64_t view,
                                               CGRect frame,
                                               NSInteger tag) {
    bool frameSet = eagle_island_main_invocation()
        ? eagle_main_set_rect(proc, view, "setFrame:", frame)
        : (remote_setCGRect(proc, view, remote_sel(proc, "setFrame:"), frame), true);
    if (!frameSet) return false;
    bool prepared = true;
    if (eagle_island_main_invocation()) {
        prepared = eagle_main_send(
            proc, view, "setTag:", (uint64_t)tag, 0, 0, 0) &&
            eagle_main_send(
                proc, view, "setUserInteractionEnabled:", 0, 0, 0, 0) &&
            eagle_main_send(
                proc, view, "setClipsToBounds:", 0, 0, 0, 0);
    } else {
        prepared = eagle_perform_island_update(
            proc, view, "setTag:", (uint64_t)tag) &&
            eagle_perform_island_update(
                proc, view, "setUserInteractionEnabled:", 0) &&
            eagle_perform_island_update(
                proc, view, "setClipsToBounds:", 0);
    }
    if (!prepared) return false;
    if (eagle_island_ui_responds(proc, view, "setAccessibilityElementsHidden:")) {
        eagle_perform_island_update(
            proc, view, "setAccessibilityElementsHidden:", 1);
    }
    return true;
}

// Eagle uses Glow's ordinary filled capsule. Its setter failures stop this
// operation before animation or attachment; other modes keep their existing policy.
static bool eagle_signature_base_setter_ready(RemoteCall *proc, const char *step,
                                               const char *selector, bool sent) {
    bool ready = sent && proc && proc.healthy && !proc.lastCallTimedOut;
    eagle_island_trace("signature.base", "phase=end result=%s step=%s selector=%s",
        ready ? "ready" : "failed", step, selector);
    return ready;
}

static bool eagle_style_island_fallback_view(RemoteCall *proc,
                                             uint64_t view,
                                             uint64_t backgroundColor,
                                             uint64_t cgColor,
                                             CGRect frame,
                                             CGFloat borderWidth,
                                             CGFloat shadowRadius,
                                             const char *shadowOpacity,
                                             const char *zPosition,
                                             int mode,
                                             size_t rainbowPhase,
                                             uint64_t *layerOut,
                                             bool verifySignatureSetters) {
    bool signature = verifySignatureSetters;
    if (signature) eagle_island_trace("signature.base", "phase=begin selector=style-island-fallback");
    uint64_t layer = eagle_island_ui_msg(proc, view, "layer", 0, 0, 0, 0);
    if (!layer || !cgColor) {
        if (signature) eagle_island_trace("signature.base", "result=failed step=layer");
        return false;
    }
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=background selector=setBackgroundColor:");
    bool backgroundSet = eagle_perform_island_update(
        proc, view, "setBackgroundColor:", backgroundColor);
    if (signature && !eagle_signature_base_setter_ready(proc, "background", "setBackgroundColor:", backgroundSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=border selector=setBorderColor:");
    bool borderSet = eagle_perform_island_update(
        proc, layer, "setBorderColor:", cgColor);
    if (signature && !eagle_signature_base_setter_ready(proc, "border", "setBorderColor:", borderSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=shadow selector=setShadowColor:");
    bool shadowSet = eagle_perform_island_update(
        proc, layer, "setShadowColor:", cgColor);
    if (signature && !eagle_signature_base_setter_ready(proc, "shadow", "setShadowColor:", shadowSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=masks selector=setMasksToBounds:");
    bool maskSet = eagle_perform_island_update(
        proc, layer, "setMasksToBounds:", 0);
    if (signature && !eagle_signature_base_setter_ready(proc, "masks", "setMasksToBounds:", maskSet)) return false;
    bool offsetSet = true;
    if (eagle_island_main_invocation()) {
        if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=offset selector=setShadowOffset:");
        offsetSet = eagle_main_set_size(
            proc, layer, "setShadowOffset:", CGSizeZero);
        if (signature && !eagle_signature_base_setter_ready(proc, "offset", "setShadowOffset:", offsetSet)) return false;
    }
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=radius selector=cornerRadius");
    bool radiusSet = eagle_set_cgfloat_layer_value(
        proc, layer, "cornerRadius", frame.size.height / 2.0);
    if (signature && !eagle_signature_base_setter_ready(proc, "radius", "cornerRadius", radiusSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=width selector=borderWidth");
    bool widthSet = eagle_set_cgfloat_layer_value(
        proc, layer, "borderWidth", borderWidth);
    if (signature && !eagle_signature_base_setter_ready(proc, "width", "borderWidth", widthSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=shadow-radius selector=shadowRadius");
    bool shadowRadiusSet = eagle_set_cgfloat_layer_value(
        proc, layer, "shadowRadius", shadowRadius);
    if (signature && !eagle_signature_base_setter_ready(proc, "shadow-radius", "shadowRadius", shadowRadiusSet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=opacity selector=shadowOpacity");
    bool opacitySet = eagle_set_decimal_layer_value(
        proc, layer, "shadowOpacity", shadowOpacity);
    if (signature && !eagle_signature_base_setter_ready(proc, "opacity", "shadowOpacity", opacitySet)) return false;
    if (signature) eagle_island_trace("signature.base.setter", "phase=begin step=z-position selector=zPosition");
    bool zPositionSet = eagle_set_decimal_layer_value(
        proc, layer, "zPosition", zPosition);
    if (signature && !eagle_signature_base_setter_ready(proc, "z-position", "zPosition", zPositionSet)) return false;
    bool photoWidthSet = true;
    if (eagle_island_uses_photo_texture(mode)) {
        // The texture owns its filled capsule and antialiased edges. Keep the
        // border out of the image and retain the style's selected shadow.
        photoWidthSet = eagle_set_cgfloat_layer_value(
            proc, layer, "borderWidth", 0.0);
    }
    bool settersReady = backgroundSet && borderSet && shadowSet && maskSet &&
        offsetSet && radiusSet && widthSet && shadowRadiusSet && opacitySet &&
        zPositionSet && photoWidthSet && proc.healthy && !proc.lastCallTimedOut;
    if (signature) eagle_island_trace("signature.base",
        "result=%s step=setters background=%d border=%d shadow=%d masks=%d offset=%d radius=%d width=%d shadowRadius=%d opacity=%d zPosition=%d healthy=%d timedOut=%d",
        settersReady ? "ready" : "failed", backgroundSet, borderSet, shadowSet, maskSet,
        offsetSet, radiusSet, widthSet, shadowRadiusSet, opacitySet, zPositionSet,
        proc.healthy, proc.lastCallTimedOut);
    if ((gEagleIOS16IslandRendererActive || signature) &&
        (!backgroundSet || !borderSet || !shadowSet || !maskSet ||
         !offsetSet || !radiusSet || !widthSet || !shadowRadiusSet ||
         !opacitySet || !zPositionSet || !photoWidthSet ||
         !proc.healthy || proc.lastCallTimedOut)) return false;
    if (mode == 4 &&
        !eagle_add_aura_rainbow(
            proc, layer, true, rainbowPhase)) return false;
    if (layerOut) *layerOut = layer;
    return true;
}

// Remove a rejected candidate and prove that the hierarchy is exactly back at
// its pre-Apply state. `-12` is consumed by Swift as a safe, retryable result,
// so it may only describe this fully verified outcome. A transport/budget/read
// failure returns false and the caller reports `-24`, which keeps the safety
// lock closed because the visible state is then unknown.
static bool eagle_rollback_island_fallback_candidate(RemoteCall *proc,
                                                      uint64_t parent,
                                                      uint64_t candidate,
                                                      uint64_t previous,
                                                      uint64_t previousParent,
                                                      bool previousBehindContent) {
    if (!proc || !parent || !candidate || !proc.healthy ||
        proc.lastCallTimedOut) return false;
    eagle_cleanup_scope_begin(proc);

    bool candidateRemovalSent = eagle_main_send(
        proc, candidate, "removeFromSuperview", 0, 0, 0, 0);
    bool previousRestored = true;
    if (previous) {
        bool parentDescendantRead = previousParent == parent;
        uint64_t parentDescendant = previousParent == parent ? 1 :
            (previousParent ? eagle_main_read(
                proc, previousParent, "isDescendantOfView:", parent,
                0, 0, 0, &parentDescendantRead) : 0);
        bool previousSuperviewRead = false;
        uint64_t previousSuperview = eagle_main_read(
            proc,
            previous,
            "superview",
            0,
            0,
            0,
            0,
            &previousSuperviewRead
        );
        if (!parentDescendantRead || !parentDescendant) {
            previousRestored = false;
        } else if (previousSuperviewRead && !previousSuperview) {
            previousRestored = eagle_main_send(
                proc, previousParent, "addSubview:", previous, 0, 0, 0);
        } else {
            previousRestored = previousSuperviewRead &&
                previousSuperview == previousParent;
        }
        previousRestored = previousRestored && eagle_main_send(
            proc,
            previous,
            "setTag:",
            (uint64_t)kEagleIslandAuraTag,
            0,
            0,
            0
        );
        if (previousRestored) {
            previousRestored = eagle_main_send(
                proc, previousParent,
                previousBehindContent ? "sendSubviewToBack:" : "bringSubviewToFront:",
                previous, 0, 0, 0);
        }
        if (previousRestored) {
            bool restoredSuperviewRead = false;
            uint64_t restoredSuperview = eagle_main_read(
                proc, previous, "superview", 0, 0, 0, 0,
                &restoredSuperviewRead);
            previousRestored = restoredSuperviewRead &&
                restoredSuperview == previousParent;
        }
    }

    bool candidateSuperviewRead = false;
    uint64_t candidateSuperview = eagle_main_read(
        proc,
        candidate,
        "superview",
        0,
        0,
        0,
        0,
        &candidateSuperviewRead
    );
    bool finalRead = false;
    uint64_t finalView = eagle_main_read(
        proc,
        parent,
        "viewWithTag:",
        (uint64_t)kEagleIslandAuraTag,
        0,
        0,
        0,
        &finalRead
    );
    bool stagingAbsent = eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraStagingTag);
    bool rollbackAbsent = eagle_island_tag_is_absent(
        proc, parent, kEagleIslandAuraRollbackTag);
    bool previousStateReady = previous
        ? finalView == previous
        : finalView == 0;
    bool verified = candidateRemovalSent && previousRestored &&
        candidateSuperviewRead && candidateSuperview == 0 && finalRead &&
        previousStateReady && stagingAbsent && rollbackAbsent &&
        proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.cleanupBudgetExceeded;
    eagle_island_trace(
        "fallback.rollback",
        "verified=%d previous=%d candidateDetached=%d final=%d stagingAbsent=%d rollbackAbsent=%d healthy=%d timedOut=%d cleanupBudget=%d",
        verified,
        previous != 0,
        candidateSuperviewRead && candidateSuperview == 0,
        finalRead && previousStateReady,
        stagingAbsent,
        rollbackAbsent,
        proc.healthy,
        proc.lastCallTimedOut,
        gEagleRuntimeCache.cleanupBudgetExceeded
    );
    eagle_cleanup_scope_end(proc);
    return verified;
}

// Match Gallery's visible capsule measured on the device, not its larger
// transparent artwork canvas. Insets stay constant as Apple's background
// expands; its content geometry is untouched.
static CGRect eagle_aura_gallery_capsule_frame(CGRect bounds) {
    const CGFloat compactWidth = 134.0;
    const CGFloat compactHeight = 44.0;
    CGFloat width = MAX(compactWidth, bounds.size.width);
    CGFloat height = MAX(compactHeight, bounds.size.height + compactHeight - 39.0);
    return CGRectMake(CGRectGetMidX(bounds) - width / 2.0,
                      CGRectGetMidY(bounds) - height / 2.0,
                      width, height);
}

static bool eagle_island_uses_gallery_sized_aura(int mode) {
    // Legacy Tint keeps its existing native/gain-map implementation.
    return mode == 1 || mode == 2 || mode == 4 || mode == EagleIslandAuraSignature;
}

// Local frames are transferred through the existing Gallery UIImage/contents
// primitive before a candidate touches the current appearance. No target path,
// shape, gradient, media player, or archived geometry is created.
typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t values;
    uint64_t first;
    uint64_t animation;
    uint64_t key;
    uint64_t shadowOwner;
    uint64_t shadowColor;
    bool reduceMotion;
    bool ready;
} EagleSignatureContents;

static void eagle_signature_contents_leave(EagleSignatureContents *prepared) {
    if (!prepared) return;
    if (prepared->proc && prepared->proc.healthy && !prepared->proc.lastCallTimedOut) {
        const uint64_t owned[] = {prepared->animation, prepared->values, prepared->key, prepared->shadowOwner};
        for (size_t index = 0; index < sizeof(owned) / sizeof(owned[0]); index++) {
            if (owned[index]) RemoteArbCall(prepared->proc, objc_release, owned[index]);
        }
    }
    prepared->values = prepared->first = prepared->animation = prepared->key = 0;
    prepared->shadowOwner = prepared->shadowColor = 0;
    prepared->ready = false;
}

static bool eagle_prepare_signature_contents(RemoteCall *proc, EagleSignatureContents *prepared) {
    if (!prepared || !proc || !proc.healthy || proc.lastCallTimedOut) return false;
    prepared->proc = proc;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    prepared->reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    NSArray<UIImage *> *frames = EagleAuraSignatureFrames();
    if (frames.count != EagleAuraSignatureFrameCount) return false;
    int count = prepared->reduceMotion ? 1 : EagleAuraSignatureFrameCount;
    eagle_island_trace("signature.frames", "phase=begin count=%d renderer=local-white-orbit", count);
    uint64_t color = eagle_island_ui_msg(proc, eagle_cached_class(proc, "UIColor"), "blackColor", 0, 0, 0, 0);
    prepared->shadowOwner = color ? eagle_island_ui_msg(proc, color, "retain", 0, 0, 0, 0) : 0;
    prepared->shadowColor = prepared->shadowOwner
        ? eagle_island_ui_msg(proc, prepared->shadowOwner, "CGColor", 0, 0, 0, 0) : 0;
    uint64_t allocation = eagle_cached_safe_remote_msg(
        proc, eagle_cached_class(proc, "NSMutableArray"), "alloc", 0, 0, 0, 0);
    prepared->values = allocation ? eagle_cached_safe_remote_msg(
        proc, allocation, "initWithCapacity:", count, 0, 0, 0) : 0;
    if (!prepared->shadowColor || !prepared->values) return false;
    for (int index = 0; index < count; index++) {
        @autoreleasepool {
            UIImage *frame = frames[(NSUInteger)index];
            if (!frame.CGImage || CGImageGetWidth(frame.CGImage) != 402 || CGImageGetHeight(frame.CGImage) != 132) return false;
            uint64_t image = eagle_build_remote_image(proc, UIImagePNGRepresentation(frame), "aura-eagle-orbit");
            uint64_t cg = image ? remote_msg(proc, image, eagle_cached_sel(proc, "CGImage"), 0, 0, 0, 0) : 0;
            if (cg) eagle_cached_safe_remote_msg(proc, prepared->values, "addObject:", cg, 0, 0, 0);
            if (image && proc.healthy && !proc.lastCallTimedOut)
                remote_msg(proc, image, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
            if (!cg || !proc.healthy || proc.lastCallTimedOut) {
                eagle_island_trace("signature.frames", "result=failed step=transfer index=%d", index);
                return false;
            }
        }
    }
    uint64_t actual = eagle_cached_safe_remote_msg(proc, prepared->values, "count", 0, 0, 0, 0);
    prepared->first = actual == (uint64_t)count ? eagle_cached_safe_remote_msg(
        proc, prepared->values, "objectAtIndex:", 0, 0, 0, 0) : 0;
    if (!prepared->first) return false;
    if (!prepared->reduceMotion) {
        EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "contents") : 0
        };
        EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
        };
        if (owned27) {
            uint64_t allocation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "CAKeyframeAnimation"), "alloc", 0, 0, 0, 0);
            prepared->animation = allocation ? eagle_cached_safe_remote_msg(proc, allocation, "init", 0, 0, 0, 0) : 0;
            prepared->key = eagle_dock_gallery_owned_string(proc, "eagle.aura.signature.contents");
            if (!pathOwner.object || !calculationOwner.object || !prepared->animation || !prepared->key) return false;
            remote_msg(proc, prepared->animation, eagle_cached_sel(proc, "setKeyPath:"), pathOwner.object, 0, 0, 0);
        } else {
            uint64_t animation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "CAKeyframeAnimation"),
                "animationWithKeyPath:", eagle_cached_NSString(proc, "contents"), 0, 0, 0);
            prepared->animation = animation ? remote_msg(proc, animation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0) : 0;
            uint64_t key = eagle_cached_NSString(proc, "eagle.aura.signature.contents");
            prepared->key = key ? remote_msg(proc, key, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0) : 0;
        }
        if (!prepared->animation || !prepared->key) return false;
        eagle_cached_safe_remote_msg(proc, prepared->animation, "setValues:", prepared->values, 0, 0, 0);
        eagle_cached_safe_remote_msg(proc, prepared->animation, "setCalculationMode:",
            owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "discrete"), 0, 0, 0);
        if (!eagle_set_remote_decimal_value(proc, prepared->animation, "duration", "2.4") ||
            !eagle_set_remote_decimal_value(proc, prepared->animation, "repeatCount", "999999")) return false;
    }
    prepared->ready = proc.healthy && !proc.lastCallTimedOut;
    eagle_island_trace("signature.frames", "result=%s count=%d body=white thread=black shadow=black",
        prepared->ready ? "ready" : "failed", count);
    return prepared->ready;
}

static bool eagle_install_signature_poster(RemoteCall *proc, uint64_t layer, const EagleSignatureContents *prepared) {
    if (!prepared || !prepared->ready || prepared->proc != proc || !layer) return false;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope gravityOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "resizeAspectFill") : 0
    };
    bool installed = (!owned27 || gravityOwner.object) && eagle_main_send(proc, layer, "setContents:", prepared->first, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setContentsGravity:", owned27 ? gravityOwner.object : eagle_cached_NSString(proc, "resizeAspectFill"), 0, 0, 0);
    uint64_t actual = installed ? eagle_main_msg(proc, layer, "contents", 0, 0, 0, 0) : 0;
    bool verified = actual == prepared->first && proc.healthy && !proc.lastCallTimedOut;
    eagle_island_trace("signature.poster", "result=%s", verified ? "ready" : "failed");
    return verified;
}

static bool eagle_verify_signature_contents(RemoteCall *proc, uint64_t layer, const EagleSignatureContents *prepared) {
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "contents") : 0
    };
    EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
    };
    uint64_t animation = eagle_main_msg(proc, layer, "animationForKey:", prepared->key, 0, 0, 0);
    uint64_t values = animation ? eagle_cached_safe_remote_msg(proc, animation, "values", 0, 0, 0, 0) : 0;
    uint64_t count = values ? eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0) : 0;
    uint64_t path = animation ? eagle_cached_safe_remote_msg(proc, animation, "keyPath", 0, 0, 0, 0) : 0;
    uint64_t calculation = animation ? eagle_cached_safe_remote_msg(proc, animation, "calculationMode", 0, 0, 0, 0) : 0;
    double duration = 0;
    return animation && count == EagleAuraSignatureFrameCount &&
        eagle_remote_objects_equal(proc, path, owned27 ? pathOwner.object : eagle_cached_NSString(proc, "contents")) &&
        eagle_remote_objects_equal(proc, calculation, owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "discrete")) &&
        eagle_main_get_struct(proc, animation, "duration", &duration, sizeof(duration)) &&
        isfinite(duration) && fabs(duration - EAGLE_AURA_SIGNATURE_DURATION) <= 0.000001 &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_start_verified_signature_contents(RemoteCall *proc, uint64_t view, uint64_t layer,
                                                      const EagleSignatureContents *prepared) {
    if (!prepared || !prepared->ready || prepared->proc != proc || !view || !layer ||
        !proc.healthy || proc.lastCallTimedOut) return false;
    bool attached = eagle_main_msg(proc, view, "window", 0, 0, 0, 0) != 0;
    if (!attached || !proc.healthy || proc.lastCallTimedOut) return false;
    if (prepared->reduceMotion) return eagle_main_msg(proc, layer, "contents", 0, 0, 0, 0) == prepared->first &&
        proc.healthy && !proc.lastCallTimedOut;
    bool installed = eagle_main_send(proc, layer, "addAnimation:forKey:", prepared->animation, prepared->key, 0, 0);
    bool ready = installed && eagle_verify_signature_contents(proc, layer, prepared);
    if (ready) {
        usleep(60 * 1000);
        ready = eagle_verify_signature_contents(proc, layer, prepared);
    }
    eagle_island_trace("signature.motion", "result=%s frames=48 duration=2.4 interval=checked", ready ? "ready" : "failed");
    return ready;
}

static CGRect eagle_signature_compact_frame(CGRect anchor) {
    return CGRectMake(CGRectGetMidX(anchor) - 67.0,
                      CGRectGetMidY(anchor) - 22.0, 134.0, 44.0);
}

static bool eagle_install_island_decoration(RemoteCall *proc,
                                          uint64_t parent,
                                          uint64_t fullColor,
                                          uint64_t tintColor,
                                          int mode,
                                          bool adaptiveBackground) {
    gEagleIslandFallbackError = -8;
    EagleSignatureContents signatureContents
        __attribute__((cleanup(eagle_signature_contents_leave))) = { .proc = proc };
    if (mode == EagleIslandAuraSignature && !eagle_prepare_signature_contents(proc, &signatureContents)) {
        gEagleIslandFallbackError = -11;
        return false;
    }
    // Controller/gain-map discovery may legitimately use most of the normal
    // main-thread budget on iOS 18. The actual mutation is a bounded, atomic
    // transaction with its own reserve so it can either attach+verify or roll
    // back; it must never merely log "scheduled" after its dispatch was denied.
    EagleRuntimeCriticalScope criticalScope
        __attribute__((cleanup(eagle_critical_scope_leave))) =
        eagle_critical_scope_enter(proc);
    (void)criticalScope;
    if (!parent) parent = eagle_find_island_fallback_parent(proc);
    uint64_t viewClass = remote_getClass(proc, "UIView");
    uint64_t clearColorClass = remote_getClass(proc, "UIColor");
    if (!parent) {
        eagle_island_trace("fallback.host", "result=missing error=%d", gEagleIslandFallbackError);
        return false;
    }
    eagle_island_trace("fallback.host", "result=ready ios=%ld", (long)rc_runtime_ios_major_version());
    printf("(eagle.island) stage=host parent=0x%llx\n", parent);
    if (!viewClass || !clearColorClass) {
        gEagleIslandFallbackError = -9;
        return false;
    }

    CGRect adaptiveBounds = CGRectZero;
    if (adaptiveBackground) {
        uint64_t parentLayer = eagle_island_ui_msg(proc, parent, "layer", 0, 0, 0, 0);
        bool boundsRead = eagle_main_get_struct(
            proc, parent, "bounds", &adaptiveBounds, sizeof(adaptiveBounds));
        bool clippedRead = false;
        uint64_t clipped = parentLayer ? eagle_main_read(
            proc, parentLayer, "masksToBounds", 0, 0, 0, 0, &clippedRead) : 1;
        bool maskRead = false;
        uint64_t mask = parentLayer ? eagle_main_read(
            proc, parentLayer, "mask", 0, 0, 0, 0, &maskRead) : 1;
        if (!eagle_island_uses_gallery_sized_aura(mode) || !boundsRead ||
            !isfinite(adaptiveBounds.origin.x) || !isfinite(adaptiveBounds.origin.y) ||
            !isfinite(adaptiveBounds.size.width) || !isfinite(adaptiveBounds.size.height) ||
            adaptiveBounds.size.width < 80.0 || adaptiveBounds.size.width > 500.0 ||
            adaptiveBounds.size.height < 20.0 || adaptiveBounds.size.height > 400.0 ||
            !clippedRead || clipped || !maskRead || mask) {
            gEagleIslandFallbackError = -12;
            return false;
        }
    }

    // Build a complete staging view while the previous verified Aura remains
    // visible. Only exchange their tags after geometry, color and optional
    // motion read back successfully. A rejected update therefore preserves
    // the old light instead of first deleting it or restyling it in place.
    uint64_t oldAura = eagle_island_ui_msg(
        proc, parent, "viewWithTag:", (uint64_t)kEagleIslandAuraTag, 0, 0, 0);
    EagleRemoteRetainScope oldAuraOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    uint64_t oldAuraParent = 0;
    bool oldAuraBehindContent = false;
    EagleRemoteRetainScope oldAuraParentOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    if (oldAura) {
        oldAura = eagle_main_msg(proc, oldAura, "retain", 0, 0, 0, 0);
        if (!oldAura || !proc.healthy || proc.lastCallTimedOut) {
            gEagleIslandFallbackError = -24;
            eagle_island_trace(
                "fallback.view",
                "result=failed reason=predecessor-retain");
            return false;
        }
        oldAuraOwnership.object = oldAura;
        bool oldParentRead = false, oldDescendantRead = false;
        oldAuraParent = eagle_main_read(
            proc, oldAura, "superview", 0, 0, 0, 0, &oldParentRead);
        uint64_t oldDescendant = eagle_main_read(
            proc, oldAura, "isDescendantOfView:", parent,
            0, 0, 0, &oldDescendantRead);
        uint64_t oldLayer = eagle_island_ui_msg(
            proc, oldAura, "layer", 0, 0, 0, 0);
        CGFloat oldZ = 0;
        bool oldZRead = oldLayer && eagle_main_get_struct(
            proc, oldLayer, "zPosition", &oldZ, sizeof(oldZ));
        if (oldAura == parent || !oldParentRead || !oldAuraParent ||
            !oldDescendantRead || !oldDescendant || !oldZRead || !isfinite(oldZ)) {
            gEagleIslandFallbackError = -24;
            eagle_island_trace(
                "fallback.view", "result=failed reason=predecessor-parent");
            return false;
        }
        oldAuraBehindContent = oldZ < 0;
        if (oldAuraParent != parent) {
            oldAuraParent = eagle_main_msg(
                proc, oldAuraParent, "retain", 0, 0, 0, 0);
            if (!oldAuraParent || !proc.healthy || proc.lastCallTimedOut) {
                gEagleIslandFallbackError = -24;
                eagle_island_trace(
                    "fallback.view", "result=failed reason=predecessor-parent-retain");
                return false;
            }
            oldAuraParentOwnership.object = oldAuraParent;
        }
    }
    uint64_t aura = eagle_new_island_fallback_view(proc, viewClass);
    if (!aura) {
        gEagleIslandFallbackError = -10;
        eagle_island_trace("fallback.view", "result=failed");
        return false;
    }
    eagle_island_trace(
        "fallback.view", "result=ready staged=1 replacing=%d layers=1",
        oldAura != 0);
    EagleDisplayGeometry display = eagle_display_geometry();
    CGRect auraFrame = adaptiveBackground && mode == EagleIslandAuraSignature
        ? eagle_signature_compact_frame(adaptiveBounds)
        : eagle_island_fallback_frame(proc, parent);
    bool expandedStudioAura = (mode >= 1 && mode <= 4) || mode == EagleIslandAuraSignature;
    bool requiresTexture = eagle_island_uses_photo_texture(mode);
    if (eagle_island_uses_photo_texture(mode)) {
        // The 1200x500 user artwork keeps its native 2.4:1 proportion and has
        // transparent side padding. A 184x77 canvas therefore renders the
        // visible galaxy ring at roughly 143 points wide: about 15% larger
        // than the physical aperture without horizontally stretching it.
        CGFloat centerX = CGRectGetMidX(auraFrame);
        CGFloat photoY = MAX(
            -8.0,
            CGRectGetMidY(auraFrame) - 38.5 - 4.0
        );
        auraFrame = CGRectMake(centerX - 90.0, photoY, 184.0, 77.0);
        auraFrame = CGRectInset(auraFrame, 2.0, 2.0);
        auraFrame.origin.x -= 1.0;
        auraFrame.origin.y -= 1.0;
        auraFrame = CGRectInset(auraFrame, 1.0, 1.0);
        auraFrame.origin.x -= 0.5;
        auraFrame.origin.y -= 0.5;
        auraFrame = CGRectInset(auraFrame, 1.0, 1.0);
        // Shared Gallery calibration proven with Starlight: move every edge
        // inward by one point, then place every photo on the same horizontal
        // centerline used by that reference style.
        auraFrame = CGRectInset(auraFrame, 1.0, 1.0);
        auraFrame.origin.x -= 0.5;
    } else if (expandedStudioAura) {
        auraFrame = eagle_aura_gallery_capsule_frame(auraFrame);
    }
    if (eagle_island_main_invocation()) {
        struct utsname systemInfo = {0};
        if (uname(&systemInfo) == 0) {
            auraFrame = eagle_issue10_aura_frame(auraFrame, systemInfo.machine);
        }
    }
    if (mode == EagleIslandAuraSignature) {
        // Eagle's image capsule stays compact while flexible margins keep
        // it centered as an activity's content container expands.
        auraFrame = eagle_signature_compact_frame(auraFrame);
    }
    // A zero offset preserves every existing profile. The scoped caller may
    // request the same bounded placement for Gallery or Aura Studio.
    auraFrame = eagle_gallery_position_rect(auraFrame, 1);
    if (adaptiveBackground) {
        // Use the native background's local coordinates, not window coordinates.
        CGRect backgroundFrame = mode == EagleIslandAuraSignature
            ? eagle_signature_compact_frame(adaptiveBounds)
            : eagle_aura_gallery_capsule_frame(adaptiveBounds);
        auraFrame = eagle_gallery_position_rect(backgroundFrame, 1);
    }
    if (!eagle_prepare_island_fallback_view(
            proc, aura, auraFrame, kEagleIslandAuraStagingTag)) {
        gEagleIslandFallbackError = -10;
        RemoteArbCall(proc, objc_release, aura);
        return false;
    }
    NSUInteger resizeMask = mode == EagleIslandAuraSignature
        ? (UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
            UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin)
        : (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight);
    if (adaptiveBackground && !eagle_perform_island_update(
            proc, aura, "setAutoresizingMask:", resizeMask)) {
        gEagleIslandFallbackError = -10;
        RemoteArbCall(proc, objc_release, aura);
        return false;
    }
    eagle_island_trace(
        "fallback.frame",
        "result=set core=%.2f,%.2f,%.2f,%.2f zoomed=%d scale=%.4f,%.4f",
        auraFrame.origin.x,
        auraFrame.origin.y,
        auraFrame.size.width,
        auraFrame.size.height,
        display.displayZoomed,
        display.xFactor,
        display.yFactor
    );
    printf("(eagle.island) stage=frame-set\n");

    uint64_t clearColor = eagle_island_main_invocation()
        ? eagle_main_msg(proc, clearColorClass, "clearColor", 0, 0, 0, 0)
        : eagle_safe_remote_msg(proc, clearColorClass, "clearColor", 0, 0, 0, 0);
    uint64_t cgColor = mode == EagleIslandAuraSignature ? signatureContents.shadowColor :
        (eagle_island_main_invocation()
            ? eagle_main_msg(proc, fullColor, "CGColor", 0, 0, 0, 0)
            : eagle_safe_remote_msg(proc, fullColor, "CGColor", 0, 0, 0, 0));
    if (!clearColor || !cgColor) {
        gEagleIslandFallbackError = -11;
        RemoteArbCall(proc, objc_release, aura);
        return false;
    }
    uint64_t auraLayer = 0;
    uint64_t studioBackground = mode == EagleIslandAuraSignature
        ? fullColor
        : (adaptiveBackground
            ? eagle_island_ui_msg(proc, clearColorClass, "blackColor", 0, 0, 0, 0)
            : clearColor);
    if (!studioBackground) {
        gEagleIslandFallbackError = -11;
        RemoteArbCall(proc, objc_release, aura);
        return false;
    }
    int baseMode = eagle_island_uses_rainbow_motion(mode) ? 1 : mode;
    int styleMode = mode == EagleIslandAuraSignature ? 1 :
        (eagle_island_uses_photo_texture(mode) ? mode : baseMode);
    char shadowOpacity[32] = {0};
    snprintf(shadowOpacity, sizeof(shadowOpacity), "%.4f", (double)eagle_aura_shadow_opacity(1,
        mode == EagleIslandAuraSignature ? EAGLE_AURA_SIGNATURE_SHADOW_OPACITY : 1.0));
    if (eagle_is_island_gallery_mode(mode)) {
        snprintf(
            shadowOpacity,
            sizeof(shadowOpacity),
            "%.3f",
            (CGFloat)gEagleIslandGalleryShadowIntensity / 100.0
        );
    }
    bool styled = eagle_style_island_fallback_view(
        proc,
        aura,
        eagle_island_background_color(mode, fullColor, tintColor, studioBackground),
        cgColor,
        auraFrame,
        mode == EagleIslandAuraSignature ? 0.0 : (expandedStudioAura ? 8.0 : 5.8),
        mode == EagleIslandAuraSignature ? EAGLE_AURA_SIGNATURE_SHADOW_RADIUS : (expandedStudioAura ? 38.0 : 34.0),
        shadowOpacity,
        adaptiveBackground ? "-1" : "2000",
        styleMode,
        0,
        &auraLayer,
        mode == EagleIslandAuraSignature
    );
    bool retainedStaticPhoto = rc_runtime_ios_major_version() == 27 &&
        requiresTexture && mode != EagleIslandGalleryLive;
    EagleRemoteRetainScope photoImageOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    uint64_t expectedPhotoContents = 0;
    bool drawingReady = styled && (mode == EagleIslandAuraSignature
        ? eagle_install_signature_poster(proc, auraLayer, &signatureContents)
        : (!eagle_island_uses_photo_texture(mode) ||
           eagle_install_photo_aura_texture(
               proc, auraLayer, mode,
               retainedStaticPhoto ? &photoImageOwnership.object : NULL,
               retainedStaticPhoto ? &expectedPhotoContents : NULL)));
    if (!drawingReady) {
        gEagleIslandFallbackError = -11;
        RemoteArbCall(proc, objc_release, aura);
        eagle_island_trace(
            "fallback.style",
            "result=failed photo=%d",
            eagle_island_uses_photo_texture(mode));
        return false;
    }
    eagle_island_trace(
        "fallback.style", "result=scheduled mode=%d layers=1", mode);
    printf("(eagle.island) stage=layer-styled\n");

    bool addSent = eagle_perform_island_update(
        proc, parent, "addSubview:", aura);
    bool frontSent = addSent && eagle_perform_island_update(
        proc, parent, adaptiveBackground ? "sendSubviewToBack:" : "bringSubviewToFront:", aura);
    bool photoLayoutReady = !retainedStaticPhoto ||
        (addSent && frontSent && eagle_main_send(
            proc, aura, "layoutIfNeeded", 0, 0, 0, 0));
    eagle_island_trace(
        "fallback.attach",
        "add=%d front=%d healthy=%d timedOut=%d normalCalls=%u criticalCalls=%u normalBudget=%d criticalBudget=%d",
        addSent,
        frontSent,
        proc.healthy,
        proc.lastCallTimedOut,
        gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount,
        gEagleRuntimeCache.budgetExceeded,
        gEagleRuntimeCache.criticalBudgetExceeded
    );
    // addSubview: is synchronous. Verify the exact +1 candidate first so a
    // transient recursive tag lookup cannot erase the useful reason for a
    // rejection. Success still requires the parent's tag lookup to resolve to
    // the same object; this preserves deterministic cleanup on the next run.
    bool superviewRead = false;
    uint64_t superview = addSent && frontSent
        ? eagle_main_read(
            proc, aura, "superview", 0, 0, 0, 0, &superviewRead)
        : 0;
    bool tagRead = false;
    uint64_t actualTag = addSent && frontSent
        ? eagle_main_read(proc, aura, "tag", 0, 0, 0, 0, &tagRead)
        : 0;
    CGRect actualFrame = CGRectZero;
    bool frameRead = addSent && frontSent && eagle_main_get_struct(
        proc, aura, "frame", &actualFrame, sizeof(actualFrame));
    uint64_t verifiedLayer = addSent && frontSent
        ? eagle_island_ui_msg(proc, aura, "layer", 0, 0, 0, 0)
        : 0;
    uint64_t verifiedBorder = verifiedLayer
        ? eagle_island_ui_msg(
            proc, verifiedLayer, "borderColor", 0, 0, 0, 0)
        : 0;
    bool shadowReady = true;
    if (verifiedLayer) {
        // CALayer stores Float, so decimal NSNumber equality rejects ordinary
        // settings such as 72%. Read the real floating-point return via ABI-safe
        // invocation and allow its rounding error; zero must remain exactly zero.
        float actual = -1.0f;
        float expected = eagle_is_island_gallery_mode(mode)
            ? (float)gEagleIslandGalleryShadowIntensity / 100.0f
            : (float)eagle_aura_shadow_opacity(1,
                mode == EagleIslandAuraSignature ? EAGLE_AURA_SIGNATURE_SHADOW_OPACITY : 1.0);
        shadowReady = eagle_main_get_struct(proc, verifiedLayer, "shadowOpacity",
            &actual, sizeof(actual)) && isfinite(actual) &&
            (expected == 0 ? actual == 0 : fabsf(actual - expected) <= 0.0001f);
    }
    bool photoContentsRead = !requiresTexture;
    uint64_t verifiedPhotoContents = 0;
    EagleRemoteRetainScope photoGravityOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = retainedStaticPhoto ? eagle_dock_gallery_owned_string(proc, "resizeAspectFill") : 0
    };
    // Rebind after attachment/layout while the source UIImage is still owned.
    // A nonzero placeholder or stale contents must never verify as this theme.
    bool photoRebound = !retainedStaticPhoto ||
        (photoLayoutReady && photoImageOwnership.object && expectedPhotoContents && verifiedLayer && photoGravityOwner.object &&
         eagle_main_send(proc, verifiedLayer, "setContents:", expectedPhotoContents, 0, 0, 0) &&
         eagle_main_send(proc, verifiedLayer, "setContentsGravity:",
             photoGravityOwner.object, 0, 0, 0));
    if (requiresTexture && verifiedLayer) {
        verifiedPhotoContents = eagle_main_read(
            proc,
            verifiedLayer,
            "contents",
            0,
            0,
            0,
            0,
            &photoContentsRead
        );
    }
    bool lookupRead = false;
    uint64_t verified = addSent && frontSent
        ? eagle_main_read(
            proc,
            parent,
            "viewWithTag:",
            (uint64_t)kEagleIslandAuraStagingTag,
            0,
            0,
            0,
            &lookupRead)
        : 0;
    bool frameMatches = frameRead &&
        fabs(actualFrame.origin.x - auraFrame.origin.x) <= 0.5 &&
        fabs(actualFrame.origin.y - auraFrame.origin.y) <= 0.5 &&
        fabs(actualFrame.size.width - auraFrame.size.width) <= 0.5 &&
        fabs(actualFrame.size.height - auraFrame.size.height) <= 0.5;
    bool backgroundRoleReady = true;
    if (adaptiveBackground) {
        CGFloat actualZ = 0;
        bool interactionRead = false, autoresizingRead = false;
        uint64_t interaction = eagle_main_read(
            proc, aura, "isUserInteractionEnabled", 0, 0, 0, 0, &interactionRead);
        uint64_t autoresizing = eagle_main_read(
            proc, aura, "autoresizingMask", 0, 0, 0, 0, &autoresizingRead);
        backgroundRoleReady = verifiedLayer && eagle_main_get_struct(
            proc, verifiedLayer, "zPosition", &actualZ, sizeof(actualZ)) &&
            actualZ == -1.0 && interactionRead && !interaction && autoresizingRead &&
            autoresizing == resizeMask;
    }
    bool fillReady = true;
    if (mode == 1 || mode == EagleIslandAuraSignature) {
        bool backgroundRead = false;
        uint64_t background = eagle_main_read(
            proc, aura, "backgroundColor", 0, 0, 0, 0, &backgroundRead);
        uint64_t expectedFill = mode == EagleIslandAuraSignature ? studioBackground : fullColor;
        fillReady = backgroundRead && eagle_remote_objects_equal(proc, background, expectedFill);
    }
    bool photoReady = !requiresTexture ||
        (photoContentsRead && verifiedPhotoContents != 0 &&
         (!retainedStaticPhoto || (photoRebound && verifiedPhotoContents == expectedPhotoContents)));
    if (retainedStaticPhoto) {
        eagle_island_trace("photo.content.verify",
            "ready=%d rebound=%d identity=%d owner=%d layout=%d",
            photoReady, photoRebound,
            verifiedPhotoContents == expectedPhotoContents && expectedPhotoContents != 0,
            photoImageOwnership.object != 0, photoLayoutReady);
    }
    bool geometryVerified = superviewRead && superview == parent &&
        tagRead && actualTag == (uint64_t)kEagleIslandAuraStagingTag &&
        frameMatches && verifiedLayer && verifiedBorder && lookupRead &&
        verified == aura && photoReady && fillReady && shadowReady && backgroundRoleReady && proc.healthy &&
        !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.criticalBudgetExceeded;
    eagle_island_trace(
        "fallback.attach.verify",
        "result=%d superview=%d tag=%d frame=%d border=%d photo=%d shadow=%d lookup=%d normalCalls=%u criticalCalls=%u criticalBudget=%d",
        geometryVerified,
        superviewRead && superview == parent,
        tagRead && actualTag == (uint64_t)kEagleIslandAuraStagingTag,
        frameMatches,
        verifiedBorder != 0,
        photoReady,
        shadowReady,
        lookupRead && verified == aura,
        gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount,
        gEagleRuntimeCache.criticalBudgetExceeded
    );
    if (!geometryVerified) {
        bool rollbackVerified = eagle_rollback_island_fallback_candidate(
            proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
        gEagleIslandFallbackError = rollbackVerified ? -12 : -24;
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, aura);
        }
        eagle_island_trace(
            "fallback.verify",
            "result=0 geometry=0 rollbackVerified=%d error=%d found=%d healthy=%d timedOut=%d normalCalls=%u criticalCalls=%u normalBudget=%d criticalBudget=%d",
            rollbackVerified,
            gEagleIslandFallbackError,
            verified != 0,
            proc.healthy,
            proc.lastCallTimedOut,
            gEagleRuntimeCache.mainCallCount,
            gEagleRuntimeCache.criticalCallCount,
            gEagleRuntimeCache.budgetExceeded,
            gEagleRuntimeCache.criticalBudgetExceeded
        );
        return false;
    }

    if (mode == 2) {
        bool pulseReady = eagle_start_verified_island_pulse(proc, aura, verifiedLayer);
        eagle_island_trace("fallback.pulse", "ready=%d", pulseReady);
        if (!pulseReady) {
            bool rollbackVerified = eagle_rollback_island_fallback_candidate(
                proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
            gEagleIslandFallbackError = rollbackVerified ? -12 : -24;
            if (proc.healthy && !proc.lastCallTimedOut) RemoteArbCall(proc, objc_release, aura);
            return false;
        }
    }

    if (mode == EagleIslandAuraSignature) {
        bool motionReady = eagle_start_verified_signature_contents(proc, aura, verifiedLayer, &signatureContents);
        if (!motionReady) {
            bool rollbackVerified = eagle_rollback_island_fallback_candidate(
                proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
            gEagleIslandFallbackError = rollbackVerified ? -12 : -24;
            if (proc.healthy && !proc.lastCallTimedOut) RemoteArbCall(proc, objc_release, aura);
            return false;
        }
    }

    // Live is mandatory for this style (except the explicit Reduce Motion
    // still-image mode). Keep the previous Island until motion survives a
    // frame interval on the attached candidate, then promote the new view.
    if (mode == EagleIslandGalleryLive) {
        uint64_t liveWindow = eagle_main_msg(proc, aura, "window", 0, 0, 0, 0);
        bool liveReady = liveWindow &&
            eagle_install_island_live_texture(proc, verifiedLayer, true);
        if (liveReady && !UIAccessibilityIsReduceMotionEnabled()) {
            usleep(200 * 1000);
            liveReady = eagle_verify_island_live_animation(proc, verifiedLayer);
        }
        eagle_island_trace("fallback.live", "window=%d ready=%d reduceMotion=%d", liveWindow != 0, liveReady, UIAccessibilityIsReduceMotionEnabled());
        if (!liveReady) {
            bool rollbackVerified = eagle_rollback_island_fallback_candidate(
                proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
            gEagleIslandFallbackError = rollbackVerified ? -12 : -24;
            if (proc.healthy && !proc.lastCallTimedOut) {
                RemoteArbCall(proc, objc_release, aura);
            }
            eagle_island_trace("fallback.live", "result=failed rollbackVerified=%d error=%d", rollbackVerified, gEagleIslandFallbackError);
            return false;
        }
    }

    // Rainbow is installed only after the layer has a live window. Failure of
    // optional motion must not invalidate the verified static core.
    bool rainbowReady = true;
    if (eagle_island_uses_rainbow_motion(mode)) {
        // The iPhone 14 Pro generation uses Eagle's verified fallback view.
        // Animating its background turns the whole fallback into one solid
        // colored pill. Keep that generation transparent and animate only
        // border + shadow; later verified devices retain their existing fill.
        bool animateRainbowBackground = mode == 4 &&
            !eagle_aura_uses_iphone14_pro_geometry();
        rainbowReady = eagle_add_aura_palette(
            proc, verifiedLayer, animateRainbowBackground, 0, mode);
        if (rainbowReady) {
            for (int attempt = 0; attempt < 2; attempt++) {
                if (attempt) usleep(40 * 1000);
                if (eagle_verify_aura_rainbow(
                        proc,
                        verifiedLayer,
                        animateRainbowBackground)) {
                    break;
                }
                if (attempt == 1) rainbowReady = false;
            }
        }
        if (!rainbowReady) {
            eagle_remove_aura_rainbow(proc, verifiedLayer);
        }
        eagle_island_trace(
            "fallback.rainbow",
            "ready=%d background=%s",
            rainbowReady,
            animateRainbowBackground ? "animated" : "clear");
        gEagleIslandRainbowReady = rainbowReady;
    }

    if (oldAura) {
        eagle_main_send(
            proc,
            oldAura,
            "setTag:",
            (uint64_t)kEagleIslandAuraRollbackTag,
            0,
            0,
            0
        );
    }
    bool promoted = eagle_main_send(
        proc,
        aura,
        "setTag:",
        (uint64_t)kEagleIslandAuraTag,
        0,
        0,
        0
    );
    bool commitReadSucceeded = false;
    uint64_t committed = promoted
        ? eagle_main_read(
            proc, parent, "viewWithTag:",
            (uint64_t)kEagleIslandAuraTag, 0, 0, 0,
            &commitReadSucceeded)
        : 0;
    if (!commitReadSucceeded || committed != aura) {
        bool rollbackVerified = eagle_rollback_island_fallback_candidate(
            proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, aura);
        }
        gEagleIslandFallbackError = rollbackVerified ? -12 : -24;
        eagle_island_trace(
            "fallback.commit",
            "result=0 phase=promote rollbackVerified=%d previous=%d error=%d",
            rollbackVerified,
            oldAura != 0,
            gEagleIslandFallbackError
        );
        return false;
    }
    bool predecessorRemoved = true;
    if (oldAura) {
        eagle_cleanup_scope_begin(proc);
        bool removalSent = eagle_main_send(
            proc, oldAura, "removeFromSuperview", 0, 0, 0, 0);
        bool superviewRead = false;
        uint64_t oldSuperview = eagle_main_read(
            proc, oldAura, "superview", 0, 0, 0, 0, &superviewRead);
        bool rollbackRead = false;
        uint64_t rollback = eagle_main_read(
            proc,
            parent,
            "viewWithTag:",
            (uint64_t)kEagleIslandAuraRollbackTag,
            0,
            0,
            0,
            &rollbackRead
        );
        predecessorRemoved = removalSent && superviewRead && !oldSuperview &&
            rollbackRead && !rollback && proc.healthy;
        eagle_cleanup_scope_end(proc);
    }
    bool predecessorRollbackVerified = true;
    if (!predecessorRemoved) {
        predecessorRollbackVerified =
            eagle_rollback_island_fallback_candidate(
                proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent);
    }
    if (!predecessorRemoved) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, aura);
        }
        gEagleIslandFallbackError = predecessorRollbackVerified ? -12 : -24;
        eagle_island_trace(
            "fallback.commit",
            "result=0 phase=predecessor rollbackVerified=%d error=%d",
            predecessorRollbackVerified,
            gEagleIslandFallbackError
        );
        return false;
    }
    eagle_island_trace(
        "fallback.commit", "result=1 replaced=%d", oldAura != 0);

    gEagleIslandFallbackError = 0;
    RemoteArbCall(proc, objc_release, aura);
    eagle_island_trace(
        "fallback.verify",
        "result=1 geometry=1 rainbow=%d normalCalls=%u criticalCalls=%u",
        rainbowReady,
        gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount
    );
    return true;
}

static bool eagle_install_island_fallback(RemoteCall *proc,
                                          uint64_t parent,
                                          uint64_t fullColor,
                                          uint64_t tintColor,
                                          int mode) {
    return eagle_install_island_decoration(proc, parent, fullColor, tintColor, mode, false);
}

static bool eagle_install_adaptive_aura_decoration(RemoteCall *proc,
                                                   uint64_t surface,
                                                   uint64_t fullColor,
                                                   uint64_t tintColor,
                                                   uint64_t black,
                                                   int mode) {
    if (!eagle_install_island_decoration(
            proc, surface, fullColor, tintColor, mode, true)) return false;
    // CALayer draws its border above its sublayers. Remove the smaller native
    // outline only after the larger decoration has attached and verified.
    // The native view's frame, bounds, transform and children remain intact.
    bool neutralized = eagle_style_island_surface(proc, surface, 0, 0, black, 0) &&
        eagle_verify_island_restore(proc, surface, black);
    if (!neutralized) {
        bool removed = false;
        eagle_remove_island_fallback(proc, surface, true, &removed);
        gEagleIslandFallbackError = -18;
        return false;
    }
    return true;
}

// This is an isolated candidate. It shares the tagged overlay transaction
// with the newer exact-window route, but opts its helpers into NSInvocation
// so iOS 16 never sends a scalar through withObject:.
static int eagle_set_island_aura_ios16_candidate(
    RemoteCall *proc, int red, int green, int blue, int mode
) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return -23;
    if (!proc.creatingExtraThread) return -13;
    if (!eagle_aura_uses_iphone14_pro_geometry()) return -2;
    if (mode == 3) return -17; // Native Tint target is unverified on iOS 16.
    if (gEagleIOS16IslandRendererActive) return -24;
    gEagleIOS16IslandRendererActive = true;
    @try {
        EagleRemoteRetainScope hostOwnership
            __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc,
                .object = eagle_ios16_island_host(proc)
            };
        uint64_t parent = hostOwnership.object;
        if (!parent) return mode == 0 ? -18 : -2;
        if (mode == 0) {
            bool verified = false;
            (void)eagle_remove_island_fallback(
                proc, parent, true, &verified);
            eagle_island_trace(
                "ios16.result", "restoreVerified=%d route=exact-window-overlay",
                verified);
            return verified ? 0 : -18;
        }

        const NSInteger staleTags[] = {
            kEagleIslandAuraStagingTag,
            kEagleIslandAuraRollbackTag,
            kEagleIslandAuraBloomTag
        };
        for (size_t index = 0;
             index < sizeof(staleTags) / sizeof(staleTags[0]);
             index++) {
            bool read = false;
            uint64_t stale = eagle_main_read(
                proc, parent, "viewWithTag:",
                (uint64_t)staleTags[index], 0, 0, 0, &read);
            if (!read || stale || !proc.healthy ||
                proc.lastCallTimedOut) {
                eagle_island_trace(
                    "ios16.preflight",
                    "result=ambiguous tag=0x%lx read=%d noMutation=1",
                    (unsigned long)staleTags[index], read);
                return -24;
            }
        }
        // The four-CGFloat RemoteCall color ABI has no iOS 16 SpringBoard
        // receipt. Named UIKit colors keep this candidate on NSInvocation;
        // the selected RGB is approximated by the existing palette mapper.
        uint64_t fullColor = mode == EagleIslandAuraSignature
            ? eagle_island_full_color(proc, mode, red, green, blue)
            : eagle_dock_palette_color(proc, red, green, blue);
        uint64_t tintColor = fullColor;
        if (!fullColor || !tintColor || !proc.healthy ||
            proc.lastCallTimedOut) return -6;
        bool installed = eagle_install_island_fallback(
            proc, parent, fullColor, tintColor, mode);
        eagle_island_trace(
            "ios16.result",
            "installed=%d error=%d route=exact-window-overlay visibleEffect=unverified",
            installed, gEagleIslandFallbackError);
        return installed
            ? (eagle_island_rainbow_degraded(mode) ? 4 : 3)
            : gEagleIslandFallbackError;
    } @finally {
        gEagleIOS16IslandRendererActive = false;
    }
}

int eagle_set_island_aura(RemoteCall *proc, int red, int green, int blue, int mode) {
    @autoreleasepool {
    @try {
    NSInteger iosMajor = rc_runtime_ios_major_version();
    eagle_island_trace("entry", "ios=%ld mode=%d rgb=%d,%d,%d", (long)iosMajor, mode, red, green, blue);
    if (!proc) {
        eagle_island_trace("validation", "result=failed reason=nil-process");
        return -1;
    }
    // The iOS 18 controller path must never receive iOS 26. The latter has a
    // separate exact-window overlay candidate and never touches the native
    // adaptive surface or gain map.
    bool ios26Candidate = (iosMajor == 26 || iosMajor == 27) &&
        rc_runtime_is_ios26_effect_candidate();
    if (iosMajor != 16 && iosMajor != 17 && iosMajor != 18 &&
        !ios26Candidate) {
        eagle_island_trace("validation", "result=unsupported-ios noMutation=1");
        return -5;
    }
    gEagleIslandRainbowReady = true;
    EagleRuntimeOperationScope operationScope
        __attribute__((cleanup(eagle_runtime_operation_leave))) =
        eagle_runtime_operation_enter(proc);
    (void)operationScope;
    if (mode < 0 || (mode > EagleIslandAuraPhotoTraffic && mode != EagleIslandAuraSignature &&
                    !eagle_island_uses_photo_texture(mode))) {
        eagle_island_trace("validation", "result=failed reason=invalid-mode mode=%d", mode);
        return -7;
    }
    if (iosMajor == 17 && !proc.creatingExtraThread) {
        eagle_island_trace("validation", "result=failed reason=no-isolated-thread ios=17");
        return -13;
    }
    red = MAX(0, MIN(red, 255));
    green = MAX(0, MIN(green, 255));
    blue = MAX(0, MIN(blue, 255));

    if (iosMajor == 16) {
        return eagle_set_island_aura_ios16_candidate(
            proc, red, green, blue, mode);
    }

    uint64_t fallbackParent = 0;

    if (ios26Candidate) {
        if (!proc.creatingExtraThread) return -13;
        if (!proc.healthy || proc.lastCallTimedOut) return -23;
        // Tint requires the private native background. Its iOS 18 setters
        // have no verified iOS 26 target, so leave the current theme intact.
        if (mode == 3) return -17;

        // Only a visible System Aperture window can own the candidate. A
        // missing or implausible host is a capability miss before mutation.
        fallbackParent = eagle_find_island_fallback_parent(proc);
        CGRect hostBounds = CGRectZero;
        bool boundsRead = fallbackParent && eagle_main_get_struct(
            proc, fallbackParent, "bounds", &hostBounds,
            sizeof(hostBounds));
        bool hostReady = boundsRead &&
            isfinite(hostBounds.size.width) &&
            isfinite(hostBounds.size.height) &&
            hostBounds.size.width >= 250.0 &&
            hostBounds.size.width <= 600.0 &&
            hostBounds.size.height >= 20.0 &&
            hostBounds.size.height <= 1500.0 &&
            proc.healthy && !proc.lastCallTimedOut;
        eagle_island_trace(
            "ios26.host",
            "ready=%d boundsRead=%d width=%.1f height=%.1f noMutation=%d",
            hostReady, boundsRead, hostBounds.size.width,
            hostBounds.size.height, !hostReady);
        if (!hostReady) return mode == 0 ? -18 : -2;

        if (mode == 0) {
            // Restore owns all Eagle tags and requires complete readback.
            bool cleanupVerified = false;
            fallbackParent = eagle_remove_island_fallback(
                proc, fallbackParent, true, &cleanupVerified);
            if (!cleanupVerified) return -18;
            eagle_island_trace("ios26.result", "restore=verified route=exact-window-overlay");
            return 0;
        }
        // Do not run the generic pre-Apply cleanup here: even with
        // removeCore=false it removes the old bloom. Refuse an interrupted
        // staging state instead, leaving every prior layer untouched.
        const NSInteger staleTags[] = {
            kEagleIslandAuraStagingTag,
            kEagleIslandAuraRollbackTag,
            kEagleIslandAuraBloomTag
        };
        for (size_t index = 0;
             index < sizeof(staleTags) / sizeof(staleTags[0]);
             index++) {
            bool tagRead = false;
            uint64_t stale = eagle_main_read(
                proc, fallbackParent, "viewWithTag:",
                (uint64_t)staleTags[index], 0, 0, 0, &tagRead);
            if (!tagRead || stale || !proc.healthy ||
                proc.lastCallTimedOut) {
                eagle_island_trace(
                    "ios26.preflight",
                    "result=ambiguous tag=0x%lx read=%d noMutation=1",
                    (unsigned long)staleTags[index], tagRead);
                return -24;
            }
        }
        uint64_t fullColor = eagle_island_full_color(
            proc, mode, red, green, blue);
        bool owned27 = iosMajor == 27;
        EagleRemoteRetainScope fullColorOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? fullColor : 0
        };
        uint64_t tintColor = owned27 ? eagle_aura_owned_rgba(proc, red, green, blue, 0.28)
            : eagle_remote_rgba(proc, red, green, blue, 0.28);
        EagleRemoteRetainScope tintColorOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? tintColor : 0
        };
        if (!fullColor || !tintColor) return -6;
        bool installed = eagle_install_island_fallback(
            proc, fallbackParent, fullColor, tintColor, mode);
        eagle_island_trace(
            "ios26.result",
            "installed=%d error=%d route=exact-window-overlay visibleEffect=unverified",
            installed, gEagleIslandFallbackError);
        return installed
            ? (eagle_island_rainbow_degraded(mode) ? 4 : 3)
            : gEagleIslandFallbackError;
    }

    // iOS 17 gets a deliberately bounded compatibility route. It touches only
    // a visible SBSystemApertureWindow on SpringBoard's main thread and never
    // walks the mutable global view hierarchy used by older experiments.
    if (iosMajor == 17) {
        if (mode == 3) {
            eagle_island_trace(
                "tint.reject",
                "reason=native-background-unavailable ios=17 preserved=1"
            );
            return -17;
        }
        eagle_island_trace("cleanup.begin", "ios=17 route=fallback-host");
        bool fallbackCleanupVerified = false;
        fallbackParent = eagle_remove_island_fallback(
            proc, 0, mode == 0, &fallbackCleanupVerified);
        eagle_island_trace("cleanup.end", "ios=17");
        eagle_island_trace("route", "name=ios17-safe-overlay-v1");
        if (!fallbackCleanupVerified) {
            // No visible aperture host is a read-only capability miss during
            // Apply. Restore is stricter because absence of the host cannot
            // prove that a previous Aura was removed.
            return mode == 0 || fallbackParent ? -18 : -2;
        }
        if (mode == 0) {
            eagle_island_trace(
                "result", "value=%d action=restore verified=%d",
                0,
                true
            );
            return 0;
        }
        uint64_t fullColor = eagle_island_full_color(
            proc, mode, red, green, blue);
        uint64_t tintColor = eagle_remote_rgba(proc, red, green, blue, 0.28);
        if (!fullColor || !tintColor) {
            eagle_island_trace("colors", "result=failed");
            return -6;
        }
        eagle_island_trace("colors", "result=ready");
        bool installed = eagle_install_island_fallback(
            proc, fallbackParent, fullColor, tintColor, mode);
        eagle_island_trace(
            "result",
            "value=%d installed=%d fallbackError=%d",
            installed ? 3 : gEagleIslandFallbackError,
            installed,
            gEagleIslandFallbackError
        );
        return installed
            ? (eagle_island_rainbow_degraded(mode) ? 4 : 3)
            : gEagleIslandFallbackError;
    }

    // iOS 18 mutates the System Aperture hierarchy while apps transition.
    // Never walk the full tree. Resolve only the documented controller path on
    // main; its native content layer follows music, recording and timer sizes.
    // If that exact path is unavailable, retain the verified compact fallback.
    if (iosMajor == 18) {
        if (!proc.creatingExtraThread) return -13;
        printf("(eagle.island) route=ios18-owned-controller-v6\n");
        // Read Eagle's Tint marker before native discovery. Glow, Pulse and
        // Rainbow still attempt the adaptive surface because it follows live
        // music/timer/recording expansion, but they must not discover or
        // rewrite the Curtain gain-map when no Eagle-owned Tint exists.
        bool gainMapMarkerRead = mode == 3;
        bool gainMapRestoreNeeded = false;
        if (mode != 3) {
            gainMapRestoreNeeded = eagle_island_gainmap_restore_needed(
                proc, &gainMapMarkerRead);
            if (!gainMapMarkerRead) {
                eagle_island_trace(
                    "restore.reject",
                    "reason=gainmap-marker-unreadable noMutation=1");
                return -18;
            }
        }
        uint64_t apertureWindows[4] = {0};
        int apertureWindowCount = eagle_retain_visible_aperture_windows(
            proc, apertureWindows, 2);
        uint64_t apertureWindow = apertureWindowCount > 0
            ? apertureWindows[0]
            : 0;
        uint64_t surface = 0;
        bool primaryControllerFound = false;
        for (int windowIndex = 0;
             windowIndex < apertureWindowCount && !surface &&
                 !primaryControllerFound && proc.healthy &&
                 !proc.lastCallTimedOut &&
                 !gEagleRuntimeCache.budgetExceeded;
             windowIndex++) {
            bool foundInWindow = false;
            surface = eagle_ios18_adaptive_surface(
                proc,
                apertureWindows[windowIndex],
                // A generic UIView is never enough for Glow/Pulse/Rainbow.
                // Only Tint/restore may use the separately proven fixed role.
                mode == 3 || gainMapRestoreNeeded,
                &foundInWindow
            );
            if (foundInWindow) {
                // There is exactly one primary aperture controller. Once it
                // is identified, a missing fixed background path is a
                // capability miss; probing the Curtain cannot produce the
                // primary surface and only burns watchdog budget.
                primaryControllerFound = true;
                apertureWindow = apertureWindows[windowIndex];
            }
        }
        uint64_t tintTargets[4] = {0};
        int tintTargetCount = 0;
        bool tintTargetsConsumed = false;
        @try {
        // When the native surface exists, its window is the exact safe host.
        // The aperture window was resolved first and retained, so controller,
        // surface and gain-map discovery all share one ownership root.
        uint64_t surfaceWindow = surface
            ? eagle_island_ui_msg(proc, surface, "window", 0, 0, 0, 0)
            : 0;
        if (surface && surfaceWindow != apertureWindow) {
            eagle_island_trace(
                "host.reject",
                "reason=surface-window-changed noMutation=1");
            return -17;
        }
        // Tint is allowed to mutate the native surface only after both exact
        // hosts pass a read-only, selector-only capability check. If the point
        // release hides either host, return an explicit unsupported result and
        // preserve the currently active Aura exactly as it is.
        bool tintCapable = mode != 3 ||
            (surface && apertureWindow &&
             eagle_collect_direct_island_tint_targets(
                 proc,
                 apertureWindow,
                 tintTargets,
                 4,
                 &tintTargetCount
             ));
        if (mode == 3 && !tintCapable) {
            eagle_island_trace(
                "tint.reject",
                "reason=no-direct-safe-target surface=%d window=%d targets=%d preserved=1",
                surface != 0,
                apertureWindow != 0,
                tintTargetCount
            );
            return -17;
        }
        if (!surface && !apertureWindow) {
            gEagleIslandFallbackError = -2;
            eagle_island_trace(
                "host.reject",
                "reason=no-native-or-fallback-host mode=%d noMutation=1",
                mode
            );
            return mode == 0 ? -18 : -2;
        }
        eagle_island_trace(
            "cleanup.begin", "ios=18 preferred=%d", apertureWindow != 0);
        bool fallbackCleanupVerified = false;
        fallbackParent = eagle_remove_island_fallback(
            proc,
            apertureWindow,
            mode == 0,
            &fallbackCleanupVerified
        );
        eagle_island_trace("cleanup.end", "ios=18");
        if (!fallbackCleanupVerified) return -18;
        uint64_t colorClass = remote_getClass(proc, "UIColor");
        uint64_t black = eagle_main_msg(proc, colorClass, "blackColor", 0, 0, 0, 0);
        if (mode == 0) {
            EagleIslandGainMapResult gainRestore = {
                .verified = apertureWindow != 0
            };
            if (gainMapRestoreNeeded) {
                gainRestore = eagle_set_island_gain_map_tint(
                    proc, apertureWindow, false);
            }
            bool surfaceRestored = true;
            if (surface) {
                bool styled = eagle_style_island_surface(
                    proc, surface, 0, 0, black, 0);
                surfaceRestored = styled && eagle_verify_island_restore(
                    proc, surface, black);
            }
            eagle_island_trace(
                "restore.verify",
                "surface=%d gainMap=%d surfaceReady=%d fallbackRemoved=%d",
                surface != 0,
                gainRestore.verified,
                surfaceRestored,
                fallbackCleanupVerified
            );
            return fallbackCleanupVerified && gainRestore.verified &&
                surfaceRestored ? 0 : -18;
        }
        uint64_t fullColor = eagle_island_full_color(
            proc, mode, red, green, blue);
        uint64_t tintColor = eagle_remote_rgba(proc, red, green, blue, 0.28);
        uint64_t tintFillColor = eagle_remote_island_tint_fill(
            proc, red, green, blue);
        if (!fullColor || !tintColor || !tintFillColor) return -6;

        if (eagle_island_uses_compact_custom_style(mode)) {
            // Custom styles are deliberately fixed compact overlays. Do not
            // place their effects on Apple's adaptive content view; restore
            // that native surface first, then install one verified tagged
            // overlay in the aperture window.
            bool nativeReady = true;
            if (surface) {
                nativeReady = eagle_style_island_surface(
                    proc, surface, 0, 0, black, 0) &&
                    eagle_verify_island_restore(proc, surface, black);
            }
            EagleIslandGainMapResult gainRestore = { .verified = true };
            if (gainMapRestoreNeeded) {
                gainRestore = eagle_set_island_gain_map_tint(
                    proc, apertureWindow, false);
            }
            if (!nativeReady || !gainRestore.verified) {
                eagle_island_trace(
                    "palette.rollback",
                    "native=%d gainMap=%d noFallbackMutation=1",
                    nativeReady,
                    gainRestore.verified
                );
                return -18;
            }
            bool installed = eagle_install_island_fallback(
                proc,
                fallbackParent,
                fullColor,
                tintColor,
                mode
            );
            eagle_island_trace(
                "palette.result",
                "mode=%d installed=%d error=%d",
                mode,
                installed,
                gEagleIslandFallbackError
            );
            return installed ? 3 : gEagleIslandFallbackError;
        }

        if (surface) {
            bool styled = eagle_style_island_surface(
                proc,
                surface,
                fullColor,
                tintFillColor,
                black,
                mode
            );
            EagleIslandGainMapResult gainMap = {0};
            if (mode == 3) {
                tintTargetsConsumed = true;
                gainMap = eagle_set_island_gain_map_tint_with_targets(
                    proc,
                    tintTargets,
                    tintTargetCount,
                    true
                );
            } else if (gainMapRestoreNeeded) {
                gainMap = eagle_set_island_gain_map_tint(
                    proc, apertureWindow, false);
            } else {
                gainMap.verified = true;
            }
            uint64_t expectedBackground = eagle_island_background_color(
                mode, fullColor, tintFillColor, black);
            bool verified = styled && gainMap.verified &&
                eagle_verify_island_surface(
                    proc, surface, mode, expectedBackground);
            printf(
                "(eagle.island) adaptive mode=%d rgb=%d,%d,%d styled=%d gainMap=%d verified=%d\n",
                mode,
                red,
                green,
                blue,
                styled,
                gainMap.verified,
                verified
            );
            if (verified) {
                bool fallbackRemoved = false;
                eagle_remove_island_fallback(
                    proc, fallbackParent, true, &fallbackRemoved);
                if (!fallbackRemoved) {
                    // Do not report a doubled native + fallback Aura. Return
                    // the native surface to its verified system state; the old
                    // committed fallback remains authoritative.
                    EagleIslandGainMapResult gainRollback = {
                        .verified = true
                    };
                    if (mode == 3 && apertureWindow) {
                        gainRollback = eagle_set_island_gain_map_tint(
                            proc, apertureWindow, false);
                    }
                    bool nativeRolledBack = eagle_style_island_surface(
                        proc, surface, 0, 0, black, 0) &&
                        eagle_verify_island_restore(proc, surface, black) &&
                        gainRollback.verified;
                    eagle_island_trace(
                        "native.commit",
                        "fallbackRemoved=0 nativeRolledBack=%d gainMap=%d",
                        nativeRolledBack,
                        gainRollback.verified
                    );
                    return -18;
                }
                if (eagle_island_uses_gallery_sized_aura(mode) &&
                    !eagle_install_adaptive_aura_decoration(
                        proc, surface, fullColor, tintColor, black, mode)) {
                    return gEagleIslandFallbackError;
                }
                return eagle_island_rainbow_degraded(mode) ? 4 : 1;
            }
            if (mode == 3) {
                // Tint is atomic: if either the native fill or the scoped
                // gain-map read-back fails, restore the black system center
                // and keep a verified Glow instead of leaving a color wash on
                // top of live music/timer content.
                EagleIslandGainMapResult gainRestore = { .verified = true };
                if (apertureWindow) {
                    gainRestore = eagle_set_island_gain_map_tint(
                        proc, apertureWindow, false);
                }
                bool glowRestored = eagle_style_island_surface(
                    proc, surface, fullColor, 0, black, 1) &&
                    eagle_verify_island_surface(proc, surface, 1, fullColor) &&
                    gainRestore.verified;
                eagle_island_trace(
                    "tint.rollback",
                    "glowRestored=%d surface=%d window=%d gainMap=%d",
                    glowRestored,
                    surface != 0,
                    apertureWindow != 0,
                    gainRestore.verified
                );
                return glowRestored ? -16 : -18;
            }
            if (!gainMap.verified && gainMap.markedObjects > 0) {
                eagle_island_trace(
                    "restore.reject",
                    "reason=gainmap-readback-failed mode=%d",
                    mode
                );
                return -18;
            }
            // Glow/Pulse/Rainbow may fall back to the tagged compact capsule,
            // but only after the rejected native attempt has returned to a
            // verified black/no-light state. This prevents doubled outlines or
            // a half-applied animation when one private setter disappears.
            bool nativeRolledBack = eagle_style_island_surface(
                proc, surface, 0, 0, black, 0) &&
                eagle_verify_island_restore(proc, surface, black);
            eagle_island_trace(
                "native.rollback",
                "mode=%d verified=%d beforeFallback=1",
                mode,
                nativeRolledBack
            );
            if (!nativeRolledBack) return -18;
        }

        // A fixed foreground capsule cannot safely implement Tint: it would
        // cover artwork and controls when the Island expands. Only the native
        // adaptive background route may report Tint as applied.
        if (mode == 3) {
            eagle_island_trace(
                "tint.reject",
                "reason=native-background-unavailable ios=18 preserved=1"
            );
            return -17;
        }

        if (!surface && gainMapRestoreNeeded) {
            EagleIslandGainMapResult gainRestore =
                eagle_set_island_gain_map_tint(proc, apertureWindow, false);
            if (!gainRestore.verified) return -18;
        }

        bool installed = eagle_install_island_fallback(
            proc,
            fallbackParent,
            fullColor,
            tintColor,
            mode
        );
        printf(
            "(eagle.island) iOS18 safe overlay mode=%d rgb=%d,%d,%d installed=%d error=%d\n",
            mode,
            red,
            green,
            blue,
            installed,
            gEagleIslandFallbackError
        );
        return installed
            ? (eagle_island_rainbow_degraded(mode) ? 4 : 3)
            : gEagleIslandFallbackError;
        } @finally {
            bool cleanupTransportReady = proc.healthy &&
                !proc.lastCallTimedOut;
            if (surface && cleanupTransportReady) {
                RemoteArbCall(proc, objc_release, surface);
            }
            if (!tintTargetsConsumed && cleanupTransportReady) {
                for (int targetIndex = 0;
                     targetIndex < tintTargetCount;
                     targetIndex++) {
                    if (tintTargets[targetIndex]) {
                        RemoteArbCall(
                            proc, objc_release, tintTargets[targetIndex]);
                    }
                }
            }
            for (int windowIndex = 0;
                 cleanupTransportReady &&
                     windowIndex < apertureWindowCount;
                 windowIndex++) {
                if (apertureWindows[windowIndex]) {
                    RemoteArbCall(
                        proc, objc_release, apertureWindows[windowIndex]);
                }
            }
        }
    }

    if (mode == 3) {
        eagle_island_trace(
            "tint.reject",
            "reason=native-background-unavailable ios=%ld preserved=1",
            (long)iosMajor
        );
        return -17;
    }
    eagle_island_trace("cleanup.begin", "ios=%ld route=legacy", (long)iosMajor);
    bool fallbackCleanupVerified = false;
    fallbackParent = eagle_remove_island_fallback(
        proc, 0, mode == 0, &fallbackCleanupVerified);
    eagle_island_trace("cleanup.end", "ios=%ld", (long)iosMajor);
    uint64_t surfaces[32];
    int surfaceCount = eagle_collect_island_content_views(proc, surfaces, 32);
    int strategy = surfaceCount > 0 ? 1 : 0;

    // Compatibility route for iOS builds that still expose the controller but
    // use a different private content-view class name.
    if (surfaceCount == 0) {
        uint64_t controller = eagle_find_aperture_controller(proc);
        if (controller) {
            EagleIslandViews views = eagle_find_island_views(proc, controller);
            eagle_append_unique_pointer(surfaces, &surfaceCount, 32, views.backgroundView);
            if (surfaceCount > 0) strategy = 2;
        }
    }

    uint64_t colorClass = remote_getClass(proc, "UIColor");
    uint64_t black = eagle_safe_remote_msg(proc, colorClass, "blackColor", 0, 0, 0, 0);

    if (mode == 0) {
        for (int index = 0; index < surfaceCount; index++) {
            eagle_style_island_surface(
                proc, surfaces[index], 0, 0, black, 0);
        }
        usleep(80 * 1000);
        uint64_t transactionClass = remote_getClass(proc, "CATransaction");
        eagle_safe_remote_msg(proc, transactionClass, "flush", 0, 0, 0, 0);
        printf("(eagle.island) restore surfaces=%d\n", surfaceCount);
        return 0;
    }

    uint64_t fullColor = eagle_island_full_color(
        proc, mode, red, green, blue);
    uint64_t tintColor = eagle_remote_rgba(proc, red, green, blue, 0.28);
    if (!fullColor || !tintColor) return -6;

    if (eagle_island_uses_compact_custom_style(mode)) {
        bool nativeRestored = true;
        for (int index = 0; index < surfaceCount; index++) {
            nativeRestored = eagle_style_island_surface(
                proc, surfaces[index], 0, 0, black, 0) &&
                eagle_verify_island_restore(proc, surfaces[index], black) &&
                nativeRestored;
        }
        if (!nativeRestored) return -18;
        bool fallbackInstalled = eagle_install_island_fallback(
            proc,
            fallbackParent,
            fullColor,
            tintColor,
            mode
        );
        return fallbackInstalled ? 3 : gEagleIslandFallbackError;
    }

    bool scheduledSurfaces[32] = { false };
    for (int index = 0; index < surfaceCount; index++) {
        scheduledSurfaces[index] = eagle_style_island_surface(
            proc,
            surfaces[index],
            fullColor,
            0,
            black,
            mode
        );
    }
    usleep(120 * 1000);
    uint64_t transactionClass = remote_getClass(proc, "CATransaction");
    eagle_safe_remote_msg(proc, transactionClass, "flush", 0, 0, 0, 0);

    int verifiedSurfaces = 0;
    for (int index = 0; index < surfaceCount; index++) {
        if (scheduledSurfaces[index] &&
            eagle_verify_island_surface(
                proc, surfaces[index], mode, mode == 1 ? fullColor : black)) {
            verifiedSurfaces++;
        }
    }

    if (verifiedSurfaces > 0) {
        printf(
            "(eagle.island) native strategy=%d mode=%d rgb=%d,%d,%d verified=%d/%d\n",
            strategy,
            mode,
            red,
            green,
            blue,
            verifiedSurfaces,
            surfaceCount
        );
        return eagle_island_rainbow_degraded(mode) ? 4 : strategy;
    }

    // Last resort: install a tagged, non-interactive capsule in the aperture
    // window (or status bar). Its presence is read back before reporting
    // success, so the UI can no longer claim an invisible effect was applied.
    bool fallbackInstalled = eagle_install_island_fallback(
        proc,
        fallbackParent,
        fullColor,
        tintColor,
        mode
    );
    eagle_safe_remote_msg(proc, transactionClass, "flush", 0, 0, 0, 0);
    printf(
        "(eagle.island) fallback mode=%d rgb=%d,%d,%d installed=%d nativeSurfaces=%d\n",
        mode,
        red,
        green,
        blue,
        fallbackInstalled,
        surfaceCount
    );
    return fallbackInstalled
        ? (eagle_island_rainbow_degraded(mode) ? 4 : 3)
        : gEagleIslandFallbackError;
    } @catch (NSException *exception) {
        const char *name = exception.name ? exception.name.UTF8String : "unknown";
        const char *reason = exception.reason ? exception.reason.UTF8String : "unknown";
        eagle_island_trace("exception", "name=%s reason=%s", name, reason);
        return -14;
    }
    }
}

// MARK: - Eagle Aura Studio

enum {
    EagleAuraStudioIsland      = 1u << 0,
    EagleAuraStudioScreen      = 1u << 1,
    EagleAuraStudioBatteryHalo = 1u << 2,
    // Bits 3 and 4 are intentionally unused to preserve saved flag values.
    EagleAuraStudioDock        = 1u << 5,
    EagleAuraStudioLock        = 1u << 6,
    EagleAuraStudioMotionDegraded = 1u << 30,
};

static const NSInteger kEagleScreenAuraTag = 0xEA720;
static const NSInteger kEagleBatteryHaloTag = 0xEA721;
static const NSInteger kEagleLegacyVolumeAuraTag = 0xEA722;
static const NSInteger kEagleLegacyNotificationAuraTag = 0xEA723;
static const NSInteger kEagleLockAuraTag = 0xEA724;
static const NSInteger kEagleDockAuraTag = 0xEA725;
static const NSInteger kEagleDockAuraGlowTag = 0xEA726;
static const NSInteger kEagleDockAuraStagingTag = 0xEA727;
static const NSInteger kEagleDockAuraGlowStagingTag = 0xEA728;
static const NSInteger kEagleDockAuraRollbackTag = 0xEA729;
static const NSInteger kEagleDockAuraGlowRollbackTag = 0xEA72A;

enum {
    EagleDockAuraSolidGlow = 38,
    EagleDockAuraSolidRainbow = 39,
    EagleDockAuraSignature = 40,
};
#include "EagleDockAuraGeometry.h"
#import "EagleDockSignatureFrames.h"

static bool eagle_aura_is_solid_dock_mode(int mode) {
    return mode == EagleDockAuraSolidGlow || mode == EagleDockAuraSolidRainbow || mode == EagleDockAuraSignature;
}

// `-[UIView viewWithTag:]` performs a recursive traversal. The physical r7
// diagnostic proves that sending it to SpringBoard's root dockListView traps
// the RemoteCall thread on the very first reconciliation read, before Eagle
// creates or mutates an Aura view. Eagle's Dock views are always direct
// children, so recursively walking the private icon hierarchy is both
// unnecessary and unsafe. Keep Dock ownership lookup bounded to one immutable
// `subviews` snapshot and exact direct-child `tag` reads.
static bool eagle_aura_is_dock_tag(NSInteger tag) {
    switch (tag) {
        case kEagleDockAuraTag:
        case kEagleDockAuraGlowTag:
        case kEagleDockAuraStagingTag:
        case kEagleDockAuraGlowStagingTag:
        case kEagleDockAuraRollbackTag:
        case kEagleDockAuraGlowRollbackTag:
            return true;
        default:
            return false;
    }
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t snapshot;
    uint64_t outline;
    uint64_t glow;
    uint64_t outlineParent;
    uint64_t glowParent;
    uint64_t outlineStaging;
    uint64_t glowStaging;
    uint64_t outlineRollback;
    uint64_t glowRollback;
    uint64_t childCount;
    uint64_t directChildren[16];
    bool verified;
} EagleAuraDockChildren;

// The iOS 18.6 dockListView can trap on any subviews/array inspection. Keep
// only Eagle's own committed pointers per SpringBoard PID instead of walking
// that private hierarchy on every Apply. A PID change invalidates the cache.
typedef struct {
    pid_t pid;
    uint64_t host;
    uint64_t outline;
    uint64_t glow;
} EagleDockAuraMemory;

static EagleDockAuraMemory gEagleDockAuraMemory
    __attribute__((unused)) = {0};

static void eagle_aura_dock_children_release(
    EagleAuraDockChildren *children
) {
    if (!children || !children->snapshot || !children->proc) return;
    if (children->proc.healthy && !children->proc.lastCallTimedOut) {
        RemoteArbCall(children->proc, objc_release, children->snapshot);
    }
    children->snapshot = 0;
}

static bool eagle_aura_assign_dock_child(EagleAuraDockChildren *children,
                                         NSInteger tag,
                                         uint64_t child) {
    if (!children || !child) return false;
    uint64_t *slot = NULL;
    switch (tag) {
        case kEagleDockAuraTag: slot = &children->outline; break;
        case kEagleDockAuraGlowTag: slot = &children->glow; break;
        case kEagleDockAuraStagingTag:
            slot = &children->outlineStaging;
            break;
        case kEagleDockAuraGlowStagingTag:
            slot = &children->glowStaging;
            break;
        case kEagleDockAuraRollbackTag:
            slot = &children->outlineRollback;
            break;
        case kEagleDockAuraGlowRollbackTag:
            slot = &children->glowRollback;
            break;
        default: return true;
    }
    if (*slot && *slot != child) return false;
    *slot = child;
    return true;
}

// Forward declaration: snapshot diagnostics are emitted before the shared
// Aura trace helper's definition below.
static void eagle_aura_trace(const char *stage, const char *format, ...);

static EagleAuraDockChildren eagle_aura_read_dock_children(RemoteCall *proc,
                                                            uint64_t parent) {
    EagleAuraDockChildren result = {0};
    if (!proc || !parent || !proc.healthy || proc.lastCallTimedOut) {
        return result;
    }

    // These reads only inspect the already-resolved Dock container. Use the
    // direct selector path here: on iOS 18.6, routing even a harmless
    // `respondsToSelector:` probe through the remote object can deliver an
    // unrelated trap before the renderer is reached. These are read-only,
    // known UIKit/Foundation selectors; mutations below still stay on main.
    eagle_aura_trace("dock.snapshot", "phase=before-subviews");
    uint64_t subviewsSelector = eagle_cached_sel(proc, "subviews");
    uint64_t subviews = subviewsSelector
        ? remote_msg(proc, parent, subviewsSelector, 0, 0, 0, 0)
        : 0;
    bool subviewsRead = subviews != 0 && proc.healthy &&
        !proc.lastCallTimedOut;
    eagle_aura_trace(
        "dock.snapshot",
        "phase=after-subviews available=%d healthy=%d timeout=%d",
        subviewsRead,
        proc.healthy,
        proc.lastCallTimedOut
    );
    if (!subviewsRead) {
        return result;
    }
    // Do not retain the NSArray remotely. On iOS 18.6 that otherwise harmless
    // retain can trap on the same Dock object. The parent remains retained by
    // discovery and owns all direct children while we read their tags. Apply
    // is transactional below: existing children stay attached until the new
    // pair has been verified, so no detached pointer depends on this array.
    result.proc = proc;
    result.snapshot = 0;

    uint64_t countSelector = eagle_cached_sel(proc, "count");
    uint64_t count = countSelector
        ? remote_msg(proc, subviews, countSelector, 0, 0, 0, 0)
        : 0;
    bool countRead = proc.healthy && !proc.lastCallTimedOut;
    // 16 accommodates Eagle's expanded-Dock option while bounding a complete
    // scan to 35 main calls (subviews+retain+count+2 per direct child). That
    // leaves 29 of the 64 cleanup calls for a complete paired rollback.
    const uint64_t maximumDirectChildren = 16;
    bool complete = countRead && count <= maximumDirectChildren;
    for (uint64_t index = 0; complete && index < count; index++) {
        uint64_t objectAtIndexSelector = eagle_cached_sel(
            proc, "objectAtIndex:");
        uint64_t child = objectAtIndexSelector
            ? remote_msg(
                proc, subviews, objectAtIndexSelector, index, 0, 0, 0)
            : 0;
        bool childRead = child != 0 && proc.healthy &&
            !proc.lastCallTimedOut;
        uint64_t tagSelector = eagle_cached_sel(proc, "tag");
        uint64_t childTag = childRead && tagSelector
            ? remote_msg(proc, child, tagSelector, 0, 0, 0, 0)
            : 0;
        bool tagRead = childRead && proc.healthy &&
            !proc.lastCallTimedOut;
        complete = childRead && child && tagRead &&
            eagle_aura_assign_dock_child(
                &result, (NSInteger)childTag, child) &&
            proc.healthy && !proc.lastCallTimedOut;
    }

    result.childCount = count;
    result.verified = complete && proc.healthy && !proc.lastCallTimedOut;
    return result;
}

static bool eagle_aura_view_is_detached(RemoteCall *proc, uint64_t view) {
    if (!view) return true;
    bool superviewRead = false;
    uint64_t superview = eagle_main_read(
        proc, view, "superview", 0, 0, 0, 0, &superviewRead);
    return superviewRead && superview == 0 && proc.healthy &&
        !proc.lastCallTimedOut;
}

static uint64_t eagle_aura_owned_child_with_tag(RemoteCall *proc,
                                                 uint64_t parent,
                                                 NSInteger tag,
                                                 bool *readSucceededOut) {
    if (eagle_aura_is_dock_tag(tag)) {
        // Dock callers must reconcile one retained direct-child snapshot. Do
        // not silently fall back to UIView's recursive viewWithTag: traversal.
        if (readSucceededOut) *readSucceededOut = false;
        return 0;
    }
    bool readSucceeded = false;
    uint64_t value = eagle_main_read(
        proc,
        parent,
        "viewWithTag:",
        (uint64_t)tag,
        0,
        0,
        0,
        &readSucceeded
    );
    if (readSucceededOut) *readSucceededOut = readSucceeded;
    return value;
}

static void eagle_aura_trace(const char *stage, const char *format, ...) {
    struct timespec now = {0};
    struct tm localTime = {0};
    char timestamp[32] = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    localtime_r(&now.tv_sec, &localTime);
    strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &localTime);

    fprintf(stdout,
            "[%s.%03ld] (eagle.aura.native) stage=%s",
            timestamp,
            now.tv_nsec / 1000000L,
            stage ? stage : "unknown");
    if (format && format[0]) {
        fputc(' ', stdout);
        va_list args;
        va_start(args, format);
        vfprintf(stdout, format, args);
        va_end(args);
    }
    fputc('\n', stdout);
    fflush(stdout);
}

static void eagle_aura_trace_module_exception(const char *module,
                                              NSException *exception) {
    eagle_aura_trace(
        "module.exception",
        "name=%s exception=%s reason=%s",
        module ? module : "unknown",
        exception.name ? exception.name.UTF8String : "unknown",
        exception.reason ? exception.reason.UTF8String : "unknown"
    );
}

static uint64_t eagle_aura_springboard_app(RemoteCall *proc) {
    uint64_t appClass = remote_getClass(proc, "UIApplication");
    return eagle_main_msg(proc, appClass, "sharedApplication", 0, 0, 0, 0);
}

// Global overlays must live in the dedicated System Aperture window. Falling
// back to a Home Screen or status-bar view can verify locally yet disappear as
// soon as another app becomes foreground, which would recreate Battery Aura's
// false-success problem under a different name.
static uint64_t __attribute__((unused))
eagle_aura_global_host(RemoteCall *proc) {
    uint64_t host = eagle_find_island_fallback_parent(proc);
    uint64_t apertureWindowClass = remote_getClass(proc, "SBSystemApertureWindow");
    bool valid = host && apertureWindowClass && eagle_main_msg(
        proc, host, "isKindOfClass:", apertureWindowClass, 0, 0, 0) != 0;
    eagle_aura_trace("host.global", "available=%d", valid);
    return valid ? host : 0;
}

static void eagle_aura_remove_overlay(RemoteCall *proc,
                                      uint64_t parent,
                                      NSInteger tag) {
    if (!proc || !parent) return;
    bool existingRead = false;
    uint64_t existing = eagle_aura_owned_child_with_tag(
        proc, parent, tag, &existingRead);
    if (!existingRead) return;
    if (existing) {
        eagle_main_send(proc, existing, "removeFromSuperview", 0, 0, 0, 0);
    }
}

static void eagle_aura_remove_overlay_safely(RemoteCall *proc,
                                             uint64_t parent,
                                             NSInteger tag,
                                             const char *surfaceName) {
    @try {
        eagle_aura_remove_overlay(proc, parent, tag);
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception(surfaceName, exception);
    }
}

static bool eagle_aura_install_overlay(RemoteCall *proc,
                                       uint64_t parent,
                                       NSInteger tag,
                                       CGRect frame,
                                       uint64_t fullColor,
                                       uint64_t tintColor,
                                       int mode,
                                       CGFloat cornerRadius,
                                       CGFloat borderWidth,
                                       CGFloat shadowRadius,
                                       CGFloat dockZ,
                                       bool allowsTint,
                                       const char *surfaceName,
                                       bool *rainbowReadyOut,
                                       uint64_t *installedViewOut,
                                       uint64_t *installedLayerOut) {
    if (installedViewOut) *installedViewOut = 0;
    if (installedLayerOut) *installedLayerOut = 0;
    if (!proc || !parent || !fullColor || mode < 1 || mode > 4) return false;
    if (rainbowReadyOut) *rainbowReadyOut = mode != 4;
    bool dockOwned = eagle_aura_is_dock_tag(tag);
    bool ios16Dock = dockOwned && gEagleIOS16DockRendererActive;
    bool ios27Dock = dockOwned && rc_runtime_ios_major_version() == 27;
    bool mainThreadDock = ios16Dock || ios27Dock;
    if (ios27Dock && !isfinite(dockZ)) return false;
    // Dock reconciliation already removed both staging children from its one
    // bounded snapshot. Do not rescan the direct-child array independently
    // for each of the two new cores.
    if (!dockOwned) eagle_aura_remove_overlay(proc, parent, tag);

    uint64_t viewClass = eagle_cached_class(proc, "UIView");
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    // A UIView must be created on main. The iOS 27 Dock operation selects the
    // synchronous dispatcher above instead of the failed off-main alloc/init
    // experiment; candidate ownership and the existing rollback stay intact.
    eagle_aura_trace(
        "overlay.create",
        "surface=%s phase=before-view-new dock=%d",
        surfaceName,
        dockOwned
    );
    uint64_t view = eagle_main_msg(proc, viewClass, "new", 0, 0, 0, 0);
    // The iOS 26 Dock transaction needs this +1 pointer even when a later
    // attach/readback fails. Transfer it before any operation that can
    // attach the view or throw. NULL-output callers keep local ownership.
    bool callerOwnsView = installedViewOut && view;
    if (callerOwnsView) *installedViewOut = view;
    eagle_aura_trace(
        "overlay.create",
        "surface=%s phase=after-view-new view=%d healthy=%d timeout=%d",
        surfaceName,
        view != 0,
        proc.healthy,
        proc.lastCallTimedOut
    );
    uint64_t clearSelector = eagle_cached_sel(proc, "clearColor");
    uint64_t clearColor = mainThreadDock
        ? eagle_main_msg(proc, colorClass, "clearColor", 0, 0, 0, 0)
        : dockOwned && colorClass && clearSelector
        ? remote_msg(proc, colorClass, clearSelector, 0, 0, 0, 0)
        : eagle_cached_safe_remote_msg(
            proc, colorClass, "clearColor", 0, 0, 0, 0);
    eagle_aura_trace(
        "overlay.create",
        "surface=%s phase=after-clear-color color=%d healthy=%d timeout=%d",
        surfaceName,
        clearColor != 0,
        proc.healthy,
        proc.lastCallTimedOut
    );
    bool frameSet = false;
    uint64_t frameSelector = eagle_cached_sel(proc, "setFrame:");
    if (mainThreadDock && view) {
        frameSet = eagle_main_set_rect(proc, view, "setFrame:", frame);
    } else if (dockOwned && view && frameSelector) {
        // The object is detached and newly allocated, so its first geometry
        // write does not need UIKit's main-thread dispatch. Keeping this
        // write on the direct ABI-safe CGRect path avoids the second
        // NSInvocation trap observed in r19 (UIView creation succeeded but
        // the create stage still returned before overlay.layer).
        remote_setCGRect(proc, view, frameSelector, frame);
        frameSet = proc.healthy && !proc.lastCallTimedOut;
    } else if (view) {
        frameSet = eagle_main_set_rect(proc, view, "setFrame:", frame);
    }
    eagle_aura_trace(
        "overlay.create",
        "surface=%s phase=after-frame frameSet=%d healthy=%d timeout=%d",
        surfaceName,
        frameSet,
        proc.healthy,
        proc.lastCallTimedOut
    );
    if (!view || !clearColor || !frameSet) {
        if (view && !callerOwnsView) {
            RemoteArbCall(proc, objc_release, view);
        }
        eagle_aura_trace("overlay.create", "surface=%s result=failed", surfaceName);
        return false;
    }

    uint64_t backgroundColor =
        allowsTint && (mode == 3 || mode == 4) && tintColor
            ? tintColor : clearColor;
    bool viewPrepared = eagle_perform_island_update(
        proc, view, "setTag:", (uint64_t)tag);
    bool interactionSet = eagle_perform_island_update(
        proc, view, "setUserInteractionEnabled:", 0);
    bool accessibilitySet = eagle_main_send(
        proc, view, "setAccessibilityElementsHidden:", 1, 0, 0, 0);
    bool clippingSet = eagle_perform_island_update(
        proc, view, "setClipsToBounds:", 0);
    bool backgroundSet = eagle_perform_island_update(
        proc, view, "setBackgroundColor:", backgroundColor);
    eagle_aura_trace(
        "overlay.config",
        "surface=%s tag=%d interact=%d a11y=%d clip=%d bg=%d healthy=%d timeout=%d",
        surfaceName, viewPrepared, interactionSet, accessibilitySet,
        clippingSet, backgroundSet, proc.healthy, proc.lastCallTimedOut);
    if (mainThreadDock && (!viewPrepared || !interactionSet ||
        !accessibilitySet || !clippingSet || !backgroundSet ||
        !proc.healthy || proc.lastCallTimedOut)) {
        if (!callerOwnsView && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, view);
        }
        return false;
    }

    uint64_t layer = eagle_main_msg(proc, view, "layer", 0, 0, 0, 0);
    // UIView owns its readonly backing layer. A caller holding the +1 view
    // can reuse this exact layer through styling and transaction completion.
    if (installedLayerOut && callerOwnsView) *installedLayerOut = layer;
    eagle_aura_trace(
        "overlay.layer",
        "surface=%s phase=after-layer layer=%d healthy=%d timeout=%d",
        surfaceName, layer != 0, proc.healthy, proc.lastCallTimedOut);
    uint64_t cgColor = mainThreadDock
        ? eagle_main_msg(proc, fullColor, "CGColor", 0, 0, 0, 0)
        : eagle_cached_safe_remote_msg(
            proc, fullColor, "CGColor", 0, 0, 0, 0);
    if (!layer || !cgColor) {
        if (!callerOwnsView) {
            RemoteArbCall(proc, objc_release, view);
        }
        eagle_aura_trace(
            "overlay.layer",
            "surface=%s result=failed layer=%d cgColor=%d healthy=%d timeout=%d",
            surfaceName, layer != 0, cgColor != 0, proc.healthy,
            proc.lastCallTimedOut);
        return false;
    }
    bool layerStyled = eagle_perform_island_update(
        proc, layer, "setBorderColor:", cgColor);
    bool shadowSet = eagle_perform_island_update(
        proc, layer, "setShadowColor:", cgColor);
    bool maskSet = eagle_perform_island_update(
        proc, layer, "setMasksToBounds:", 0);
    bool offsetSet = eagle_main_set_size(
        proc, layer, "setShadowOffset:", CGSizeZero);
    bool radiusSet = eagle_set_cgfloat_layer_value(
        proc, layer, "cornerRadius", cornerRadius);
    bool borderSet = eagle_set_cgfloat_layer_value(
        proc, layer, "borderWidth", borderWidth);
    bool shadowRadiusSet = eagle_set_cgfloat_layer_value(
        proc, layer, "shadowRadius", shadowRadius);
    char overlayShadowOpacity[32] = {0};
    snprintf(overlayShadowOpacity, sizeof(overlayShadowOpacity), "%.4f",
        (double)(dockOwned ? eagle_aura_shadow_opacity(0, 1.0) : 1.0));
    bool opacitySet = eagle_set_decimal_layer_value(
        proc, layer, "shadowOpacity", overlayShadowOpacity);
    char dockZText[48] = {0};
    if (ios27Dock) snprintf(dockZText, sizeof(dockZText), "%.17g", (double)dockZ);
    bool zPositionSet = eagle_set_decimal_layer_value(
        proc, layer, "zPosition", ios27Dock ? dockZText : "2200");
    if (mainThreadDock && (!layerStyled || !shadowSet || !maskSet ||
        !offsetSet || !radiusSet || !borderSet || !shadowRadiusSet ||
        !opacitySet || !zPositionSet || !proc.healthy ||
        proc.lastCallTimedOut)) {
        if (!callerOwnsView && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, view);
        }
        return false;
    }
    if (mode == 2) eagle_add_island_pulse(proc, layer);

    bool addSent = eagle_main_send(
        proc, parent, "addSubview:", view, 0, 0, 0);
    bool frontSent = eagle_main_send(
        proc, parent, ios27Dock ? "sendSubviewToBack:" : "bringSubviewToFront:", view, 0, 0, 0);
    if (mainThreadDock && (!addSent || !frontSent)) {
        if (!callerOwnsView && proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_send(
                proc, view, "removeFromSuperview", 0, 0, 0, 0);
            RemoteArbCall(proc, objc_release, view);
        }
        return false;
    }

    bool verifiedRead = false;
    uint64_t verified = 0;
    uint64_t superview = 0;
    bool tagRead = false;
    uint64_t verifiedTag = 0;
    if (mainThreadDock) {
        superview = eagle_main_read(
            proc, view, "superview", 0, 0, 0, 0, &verifiedRead);
        verifiedTag = eagle_main_read(
            proc, view, "tag", 0, 0, 0, 0, &tagRead);
        verified = verifiedRead && tagRead &&
            verifiedTag == (uint64_t)tag ? view : 0;
    } else if (dockOwned) {
        uint64_t superviewSelector = eagle_cached_sel(proc, "superview");
        uint64_t tagSelector = eagle_cached_sel(proc, "tag");
        superview = superviewSelector
            ? remote_msg(proc, view, superviewSelector, 0, 0, 0, 0)
            : 0;
        verifiedTag = tagSelector
            ? remote_msg(proc, view, tagSelector, 0, 0, 0, 0)
            : 0;
        verifiedRead = superviewSelector != 0 &&
            proc.healthy && !proc.lastCallTimedOut;
        tagRead = tagSelector != 0 && proc.healthy &&
            !proc.lastCallTimedOut;
        verified = verifiedRead && tagRead &&
            verifiedTag == (uint64_t)tag ? view : 0;
    } else {
        for (int attempt = 0; attempt < 2 && !verified; attempt++) {
            if (attempt) usleep(40 * 1000);
            verified = eagle_aura_owned_child_with_tag(
                proc, parent, tag, &verifiedRead);
            if (!verifiedRead) break;
        }
        superview = verified
            ? eagle_main_msg(proc, verified, "superview", 0, 0, 0, 0)
            : 0;
    }
    uint64_t verifiedLayer = verified ? layer : 0;
    uint64_t verifiedBorder = 0;
    if (verified) {
        uint64_t borderSelector = eagle_cached_sel(proc, "borderColor");
        verifiedBorder = mainThreadDock
            ? eagle_main_msg(proc, layer, "borderColor", 0, 0, 0, 0)
            : borderSelector
            ? remote_msg(proc, layer, borderSelector, 0, 0, 0, 0)
            : 0;
    }
    float actualOverlayShadow = -1;
    bool overlayShadowReady = !dockOwned || (verifiedLayer &&
        eagle_main_get_struct(proc, verifiedLayer, "shadowOpacity", &actualOverlayShadow, sizeof(actualOverlayShadow)) &&
        isfinite(actualOverlayShadow) && fabsf(actualOverlayShadow - (float)eagle_aura_shadow_opacity(0, 1.0)) <= 0.0001f);
    CGFloat actualOverlayZ = NAN;
    bool stackingReady = !ios27Dock || (verifiedLayer &&
        eagle_main_get_struct(proc, verifiedLayer, "zPosition", &actualOverlayZ, sizeof(actualOverlayZ)) &&
        isfinite(actualOverlayZ) && fabs(actualOverlayZ - dockZ) <= 0.000001);
    bool installed = verifiedRead && verified && superview == parent && overlayShadowReady &&
        verifiedBorder != 0 && stackingReady &&
        proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.budgetExceeded;
    bool rainbowReady = mode != 4;
    // Dock commits its two static cores atomically first. Rainbow is added to
    // both committed layers afterwards; a motion failure then degrades to the
    // already verified static cores instead of aborting the whole Dock Aura.
    if (installed && mode == 4 && !dockOwned) {
        rainbowReady = eagle_add_aura_rainbow(
            proc, verifiedLayer, allowsTint, 0);
        if (rainbowReady) {
            for (int attempt = 0; attempt < 2; attempt++) {
                if (attempt) usleep(40 * 1000);
                if (eagle_verify_aura_rainbow(
                        proc, verifiedLayer, allowsTint)) break;
                if (attempt == 1) rainbowReady = false;
            }
        }
        if (!rainbowReady) {
            eagle_remove_aura_rainbow(proc, verifiedLayer);
        }
    }
    if (rainbowReadyOut) *rainbowReadyOut = rainbowReady;
    // The Dock transaction owns the +1 candidate even after failed readback.
    // A NULL-output caller retains the previous local cleanup behavior.
    if (!installed) {
        // Attempt immediate removal. The caller-owned path repeats and
        // verifies cleanup in its transaction's finally block.
        eagle_main_send(proc, view, "removeFromSuperview", 0, 0, 0, 0);
    }
    if (!callerOwnsView) RemoteArbCall(proc, objc_release, view);
    eagle_aura_trace(
        "overlay.verify",
        "surface=%s installed=%d rainbow=%d coreAuthoritative=1 x=%.1f y=%.1f width=%.1f height=%.1f",
        surfaceName,
        installed,
        rainbowReady,
        frame.origin.x,
        frame.origin.y,
        frame.size.width,
        frame.size.height
    );
    return installed;
}

// These lookups exist only to remove overlays produced by the first Aura
// Studio build. New builds never create or style HUD/banner windows.
static uint64_t __attribute__((unused))
eagle_aura_legacy_volume_parent(RemoteCall *proc) {
    uint64_t app = eagle_aura_springboard_app(proc);
    uint64_t controller = eagle_main_msg(proc, app, "HUDController", 0, 0, 0, 0);
    if (!controller) controller = eagle_main_msg(proc, app, "_HUDController", 0, 0, 0, 0);
    uint64_t window = eagle_main_msg(proc, controller, "HUDWindow", 0, 0, 0, 0);
    eagle_aura_trace("cleanup.legacy-volume", "host=%d", window != 0);
    return window;
}

static uint64_t __attribute__((unused))
eagle_aura_legacy_notification_parent(RemoteCall *proc) {
    uint64_t app = eagle_aura_springboard_app(proc);
    uint64_t manager = eagle_main_msg(proc, app, "bannerManager", 0, 0, 0, 0);
    uint64_t scene = eagle_main_msg(proc, app, "_mainDisplayWindowScene", 0, 0, 0, 0);
    uint64_t window = manager && scene
        ? eagle_main_msg(proc, manager, "bannerWindowInWindowScene:", scene, 0, 0, 0)
        : 0;
    eagle_aura_trace("cleanup.legacy-notification", "host=%d", window != 0);
    return window;
}

static uint64_t __attribute__((unused))
eagle_aura_lock_parent(RemoteCall *proc) {
    uint64_t managerClass = remote_getClass(proc, "SBLockScreenManager");
    uint64_t manager = eagle_main_msg(
        proc, managerClass, "sharedInstanceIfExists", 0, 0, 0, 0);
    if (!manager) {
        manager = eagle_main_msg(proc, managerClass, "sharedInstance", 0, 0, 0, 0);
    }
    uint64_t controller = eagle_main_msg(
        proc, manager, "coverSheetViewController", 0, 0, 0, 0);
    uint64_t view = eagle_main_msg(proc, controller, "view", 0, 0, 0, 0);
    eagle_aura_trace("host.lock", "available=%d", view != 0);
    return view;
}

// Restore the exact discovery order from f33bd8a, the last revision captured
// with a working Dock Aura on this device. Every Objective-C invocation stays
// behind the NSInvocation/main-thread bridge; no resolved IMP is branched to
// directly and the returned Dock remains a manager-owned borrowed reference.
static uint64_t eagle_aura_dock_view(RemoteCall *proc) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return 0;
    uint64_t controllerClass = remote_getClass(proc, "SBIconController");
    eagle_aura_trace(
        "host.dock.call",
        "route=SBIconController.sharedInstance receiver=0x%llx selector=0x%llx",
        controllerClass,
        eagle_cached_sel(proc, "sharedInstance")
    );
    uint64_t controller = eagle_main_msg(
        proc, controllerClass, "sharedInstance", 0, 0, 0, 0);
    if (!controller || !proc.healthy || proc.lastCallTimedOut) return 0;

    eagle_aura_trace(
        "host.dock.call",
        "route=controller.iconManager receiver=0x%llx selector=0x%llx",
        controller,
        eagle_cached_sel(proc, "iconManager")
    );
    uint64_t manager = eagle_main_msg(
        proc, controller, "iconManager", 0, 0, 0, 0);
    if (!proc.healthy || proc.lastCallTimedOut) return 0;

    uint64_t rootOwner = manager ? manager : controller;
    eagle_aura_trace(
        "host.dock.call",
        "route=rootOwner.rootFolderController receiver=0x%llx selector=0x%llx",
        rootOwner,
        eagle_cached_sel(proc, "rootFolderController")
    );
    uint64_t rootController = eagle_main_msg(
        proc, rootOwner, "rootFolderController", 0, 0, 0, 0);
    if (!rootController && manager) {
        eagle_aura_trace(
            "host.dock.call",
            "route=controller.rootFolderController receiver=0x%llx selector=0x%llx",
            controller,
            eagle_cached_sel(proc, "rootFolderController")
        );
        rootController = eagle_main_msg(
            proc, controller, "rootFolderController", 0, 0, 0, 0);
    }
    if (!proc.healthy || proc.lastCallTimedOut) return 0;

    typedef struct {
        uint64_t receiver;
        const char *route;
        const char *selector;
    } EagleDockWorkingRoute;
    EagleDockWorkingRoute routes[] = {
        { manager, "manager.dockView", "dockView" },
        { controller, "controller.dockView", "dockView" },
        { rootController, "root.dockView", "dockView" },
        { manager, "manager.dockListView", "dockListView" },
        { controller, "controller.dockListView", "dockListView" },
        { rootController, "root.dockListView", "dockListView" },
    };
    for (size_t index = 0;
         index < sizeof(routes) / sizeof(routes[0]);
         index++) {
        if (!routes[index].receiver) continue;
        uint64_t selector = eagle_cached_sel(proc, routes[index].selector);
        eagle_aura_trace(
            "host.dock.call",
            "index=%zu route=%s receiver=0x%llx selector=0x%llx phase=before-msgsend",
            index,
            routes[index].route,
            routes[index].receiver,
            selector
        );
        uint64_t dock = eagle_main_msg(
            proc,
            routes[index].receiver,
            routes[index].selector,
            0,
            0,
            0,
            0
        );
        eagle_aura_trace(
            "host.dock.call",
            "index=%zu route=%s result=0x%llx healthy=%d timeout=%d phase=after-msgsend",
            index,
            routes[index].route,
            dock,
            proc.healthy,
            proc.lastCallTimedOut
        );
        if (!proc.healthy || proc.lastCallTimedOut) return 0;
        if (dock) {
            eagle_aura_trace(
                "host.dock",
                "available=1 route=%s ownership=borrowed renderer=f33bd8a",
                routes[index].route
            );
            return dock;
        }
    }
    eagle_aura_trace(
        "host.dock", "available=0 route=f33bd8a-main selectors=6");
    return 0;
}

// Read a live object's class name on the main thread: [obj class] ->
// [cls description] (which is the class name) -> the UTF8String reader that is
// known to work here. The previous RemoteArbCall(class_getName) path returned
// blank in this context (frames read fine, class names did not), so every probe
// node logged class=?. This path uses the same message/readback primitives that
// successfully read frames and bundle identifiers.
static bool eagle_read_object_class_name(RemoteCall *proc, uint64_t object,
                                         char *out, size_t cap) {
    if (out && cap) out[0] = '\0';
    if (!proc || !object || !out || cap < 2 ||
        !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t cls = eagle_main_msg(proc, object, "class", 0, 0, 0, 0);
    if (!cls) return false;
    uint64_t desc = eagle_main_msg(proc, cls, "description", 0, 0, 0, 0);
    if (!desc) return false;
    return eagle_read_remote_string(proc, desc, out, cap);
}

// Return the Dock owned by `owner` via -dockView, validated as a live, Dock-sized
// view, or 0. On iOS 27 the Dock's class may no longer be SBDockView, so bounds +
// a live window decide, not the class. `where` tags the trace so the field report
// shows which owner yielded the Dock.
static uint64_t eagle_dock_from_owner(RemoteCall *proc, uint64_t owner,
                                      uint64_t dockClass, const char *where) {
    if (!proc || !owner || !proc.healthy || proc.lastCallTimedOut) return 0;
    if (!eagle_main_responds(proc, owner, "dockView")) return 0;
    uint64_t dock = eagle_main_msg(proc, owner, "dockView", 0, 0, 0, 0);
    if (!dock) return 0;
    char dockName[128] = {0};
    eagle_read_object_class_name(proc, dock, dockName, sizeof(dockName));
    CGRect db = CGRectZero;
    bool boundsRead = eagle_main_get_struct(proc, dock, "bounds", &db, sizeof(db));
    uint64_t window = eagle_main_responds(proc, dock, "window")
        ? eagle_main_msg(proc, dock, "window", 0, 0, 0, 0) : 0;
    bool isSBDock = dockClass && eagle_main_msg(
        proc, dock, "isKindOfClass:", dockClass, 0, 0, 0) != 0;
    bool ready = boundsRead && window &&
        isfinite(db.size.width) && isfinite(db.size.height) &&
        db.size.width >= 200.0 && db.size.width <= 1000.0 &&
        db.size.height >= 30.0 && db.size.height <= 260.0 &&
        proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace(
        "ios27.dock.chain",
        "step=dockView where=%s class=%s isSBDockView=%d bounds=%.1fx%.1f window=%d ready=%d",
        where, dockName, isSBDock, db.size.width, db.size.height,
        window != 0, ready);
    return ready ? dock : 0;
}

// iOS 27 reorganized SpringBoard's Home controllers: SBIconController ->
// iconManager (SBHIconManager) -> rootFolderController (SBRootFolderController) ->
// view is now an SBFolderContainerView, not the SBRootFolderView it used to be, so
// the old Dock lookup failed (rootMatches=0) and -dockView is no longer on that
// view. The SBRootFolderView that actually owns -dockView is now a direct child of
// that container. This follows the chain, then asks -dockView on the root view and, failing
// that, on each direct child — returning the live, Dock-sized view from whichever
// owner has it (the SBRootFolderView child on iOS 27). It accepts a Dock whose
// class is no longer SBDockView (a rename must not block Apply), never mutates, and
// is bounded to a handful of calls, well under the RemoteCall budget (the earlier
// full tree walk hit mainCalls=180/budgetExceeded before ever reaching the Dock).
// On iOS 27, defer intermediate class/frame diagnostics until a host miss so
// successful discovery leaves those calls available to the Dock transaction.
// Final Dock readiness reads remain mandatory. Other runtime versions retain
// the detailed chain trace. iOS 18 never reaches this path and iOS 26 proper
// returns earlier with ready=1.
static uint64_t eagle_aura_dock_view_ios27_fallback(RemoteCall *proc,
                                                    uint64_t dockClass) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return 0;
    char name[128] = {0};
    bool deferDetails = rc_runtime_ios_major_version() == 27;
    uint64_t lastSubview = 0, lastSubviewIndex = 0;
    eagle_aura_trace(
        "ios27.dock.probe", "stage=begin dockClassExists=%d", dockClass != 0);

    uint64_t controllerClass = remote_getClass(proc, "SBIconController");
    uint64_t controller = controllerClass
        ? eagle_main_msg(proc, controllerClass, "sharedInstance", 0, 0, 0, 0)
        : 0;
    if (!deferDetails) eagle_read_object_class_name(proc, controller, name, sizeof(name));
    eagle_aura_trace(
        "ios27.dock.chain", "step=controller class=%s",
        controller ? (deferDetails ? "deferred" : name) : "nil");

    uint64_t manager = controller && proc.healthy && !proc.lastCallTimedOut
        ? eagle_main_msg(proc, controller, "iconManager", 0, 0, 0, 0) : 0;
    if (!deferDetails) eagle_read_object_class_name(proc, manager, name, sizeof(name));
    eagle_aura_trace(
        "ios27.dock.chain", "step=iconManager class=%s",
        manager ? (deferDetails ? "deferred" : name) : "nil");

    uint64_t rootController = manager && proc.healthy && !proc.lastCallTimedOut
        ? eagle_main_msg(proc, manager, "rootFolderController", 0, 0, 0, 0) : 0;
    if (!rootController && controller && proc.healthy && !proc.lastCallTimedOut) {
        rootController = eagle_main_msg(
            proc, controller, "rootFolderController", 0, 0, 0, 0);
    }
    if (!deferDetails) eagle_read_object_class_name(proc, rootController, name, sizeof(name));
    eagle_aura_trace(
        "ios27.dock.chain", "step=rootFolderController class=%s",
        rootController ? (deferDetails ? "deferred" : name) : "nil");

    uint64_t rootView = rootController && proc.healthy && !proc.lastCallTimedOut
        ? eagle_main_msg(proc, rootController, "view", 0, 0, 0, 0) : 0;
    bool respondsDockView = rootView &&
        eagle_main_responds(proc, rootView, "dockView");
    if (!deferDetails) eagle_read_object_class_name(proc, rootView, name, sizeof(name));
    CGRect rvf = CGRectZero;
    bool rootFrameRead = !deferDetails &&
        eagle_main_get_struct(proc, rootView, "frame", &rvf, sizeof(rvf));
    eagle_aura_trace(
        "ios27.dock.chain",
        "step=rootView class=%s frameRead=%d frame=%.0fx%.0f respondsDockView=%d",
        rootView ? (deferDetails ? "deferred" : name) : "nil",
        rootFrameRead, rvf.size.width, rvf.size.height, respondsDockView);

    // Ask -dockView on the root view first (the iOS 26 shape), then, since iOS 27
    // moved the Dock owner down a level, on each direct child. Return the first
    // live, Dock-sized view any of them yields — the SBRootFolderView child on
    // iOS 27. Detailed iOS 27 diagnostics are read only after every host misses.
    uint64_t dock = eagle_dock_from_owner(proc, rootView, dockClass, "rootView");
    if (dock) {
        eagle_aura_trace(
            "ios27.dock.probe", "stage=end found=1 route=rootView");
        return dock;
    }

    if (rootView && proc.healthy && !proc.lastCallTimedOut) {
        uint64_t subs = eagle_main_responds(proc, rootView, "subviews")
            ? eagle_main_msg(proc, rootView, "subviews", 0, 0, 0, 0) : 0;
        uint64_t subCount = subs
            ? eagle_main_msg(proc, subs, "count", 0, 0, 0, 0) : 0;
        if (subCount > 16) subCount = 16;
        for (uint64_t i = 0;
             i < subCount && proc.healthy && !proc.lastCallTimedOut; i++) {
            uint64_t sv = eagle_main_msg(
                proc, subs, "objectAtIndex:", (uint64_t)i, 0, 0, 0);
            if (!sv) continue;
            lastSubview = sv;
            lastSubviewIndex = i;
            char svName[128] = {0};
            if (!deferDetails) eagle_read_object_class_name(proc, sv, svName, sizeof(svName));
            CGRect f = CGRectZero;
            bool frameRead = !deferDetails &&
                eagle_main_get_struct(proc, sv, "frame", &f, sizeof(f));
            eagle_aura_trace(
                "ios27.dock.rootsub",
                "i=%llu class=%s frameRead=%d frame=%.0f,%.0f,%.0fx%.0f",
                (unsigned long long)i, deferDetails ? "deferred" : (svName[0] ? svName : "?"),
                frameRead, f.origin.x, f.origin.y, f.size.width, f.size.height);
            uint64_t childDock = eagle_dock_from_owner(
                proc, sv, dockClass, "rootsub");
            if (childDock) {
                eagle_aura_trace(
                    "ios27.dock.probe",
                    "stage=end found=1 route=rootsub i=%llu",
                    (unsigned long long)i);
                return childDock;
            }
        }
    }

    if (deferDetails && proc.healthy && !proc.lastCallTimedOut) {
        uint64_t detailViews[] = { rootView, lastSubview };
        const char *detailSteps[] = { "rootView", "lastRootSubview" };
        for (size_t index = 0; index < 2 && proc.healthy && !proc.lastCallTimedOut; index++) {
            if (!detailViews[index]) continue;
            char detailName[128] = {0};
            bool classRead = eagle_read_object_class_name(
                proc, detailViews[index], detailName, sizeof(detailName));
            CGRect detailFrame = CGRectZero;
            bool frameRead = eagle_main_get_struct(
                proc, detailViews[index], "frame", &detailFrame, sizeof(detailFrame));
            eagle_aura_trace("ios27.dock.chain.detail",
                "step=%s i=%llu classRead=%d class=%s frameRead=%d frame=%.0f,%.0f,%.0fx%.0f",
                detailSteps[index], (unsigned long long)lastSubviewIndex,
                classRead, classRead ? detailName : "unreadable", frameRead,
                detailFrame.origin.x, detailFrame.origin.y,
                detailFrame.size.width, detailFrame.size.height);
        }
    }
    eagle_aura_trace("ios27.dock.probe", "stage=end found=0 route=chain");
    return 0;
}

// Dock capacity on iOS 27 uses the same bounded UIKit host and synchronous
// main-thread dispatch as its renderer, independently of the legacy route.
typedef struct { uint16_t columns, rows; } EagleDockCapacityGrid;

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t objects[6];
    size_t count;
} EagleDockCapacityOwnership;

static void eagle_dock_capacity_ownership_leave(EagleDockCapacityOwnership *scope) {
    if (!scope) return;
    for (size_t index = 0; index < scope->count; index++) {
        uint64_t object = scope->objects[index];
        scope->objects[index] = 0;
        if (object && scope->proc.healthy && !scope->proc.lastCallTimedOut)
            RemoteArbCall(scope->proc, objc_release, object);
    }
    scope->count = 0;
}

static uint64_t eagle_dock_capacity_hold(EagleDockCapacityOwnership *scope, uint64_t object) {
    if (!scope || !object || scope->count >= 6 || !scope->proc.healthy || scope->proc.lastCallTimedOut) return 0;
    uint64_t retained = RemoteArbCall(scope->proc, objc_retain, object);
    if (retained && scope->proc.healthy && !scope->proc.lastCallTimedOut)
        scope->objects[scope->count++] = retained;
    return retained;
}

static bool eagle_dock_capacity_read(RemoteCall *proc, uint64_t object,
                                      const char *selector, uint64_t argument, uint64_t *valueOut) {
    bool dispatched = false;
    uint64_t value = eagle_main_read(proc, object, selector, argument, 0, 0, 0, &dispatched);
    if (valueOut) *valueOut = value;
    return dispatched && gEagleRuntimeCache.lastMainReturnReadSucceeded &&
        proc.healthy && !proc.lastCallTimedOut;
}

// Validate the known two-unsigned-short grid ABI without depending on its
// private typedef name. Runtime encodings have static class-owned storage.
static bool eagle_dock_capacity_grid_type(const char *type) {
    if (!type) return false;
    while (*type && strchr("rnNoORV", *type)) type++;
    if (*type == 'I') return sizeof(unsigned int) == sizeof(EagleDockCapacityGrid);
    if (*type++ != '{') return false;
    while (*type && *type != '=') type++;
    if (*type++ != '=') return false;
    for (int field = 0; field < 2; field++) {
        if (*type == '"') { type++; while (*type && *type != '"') type++; if (*type) type++; }
        if (*type++ != 'S') return false;
    }
    return *type == '}';
}

enum { kEagleDockCapacityMetadataCallLimit = 512 };
typedef struct {
    uint16_t genericCalls, reservedCalls, fallbackCount;
    bool exceeded, cleanupUnverified;
} EagleDockCapacityMetadataBudget;

static NSMethodSignature *eagle_dock_capacity_signature(RemoteCall *proc, uint64_t object,
                                                        const char *selector, EagleDockCapacityMetadataBudget *budget) {
    const char *phase = "class", *copyKind = "none";
    uint64_t cls = 0, method = 0, encoding = 0, length = 0, string = 0;
    bool copied = false, cleanupUnverified = false;
    NSMethodSignature *signature = nil;
    char text[160] = {0};
    @try {
        do {
            if (!proc || !proc.healthy || proc.lastCallTimedOut) { phase = "health"; break; }
            cls = object ? RemoteArbCall(proc, object_getClass, object) : 0;
            if (!cls || !proc.healthy || proc.lastCallTimedOut) break;
            phase = "method";
            method = RemoteArbCall(proc, class_getInstanceMethod, cls, eagle_cached_sel(proc, selector));
            if (!method || !proc.healthy || proc.lastCallTimedOut) break;
            phase = "encoding";
            encoding = RemoteArbCall(proc, method_getTypeEncoding, method);
            if (!encoding || !proc.healthy || proc.lastCallTimedOut) break;
            phase = "length";
            length = RemoteArbCall(proc, strlen, encoding);
            if (!length || length >= sizeof(text) || !proc.healthy || proc.lastCallTimedOut) break;
            phase = "byte-copy";
            copied = [proc remoteRead:encoding to:text size:(size_t)length + 1];
            if (!proc.healthy || proc.lastCallTimedOut) break;
            if (copied) copyKind = "bytes";
            else {
                // Method encodings have runtime-owned immutable storage. Copy
                // only the already-bounded bytes through Foundation when the
                // byte-copy API cannot provide a snapshot. No ABI is inferred
                // from a pointer or from an unverified getter return value.
                phase = "foundation-budget";
                unsigned required = (unsigned)length + 3; // Create, length, characters, release.
                if (!budget || required > kEagleDockCapacityMetadataCallLimit - budget->reservedCalls) {
                    if (budget) budget->exceeded = true;
                    break;
                }
                budget->reservedCalls += required; budget->fallbackCount++;
                phase = "foundation-create"; budget->genericCalls++;
                string = RemoteArbCall(proc, CFStringCreateWithBytes, 0, encoding,
                    length, kCFStringEncodingUTF8, false);
                if (!proc.healthy || proc.lastCallTimedOut) {
                    cleanupUnverified = true; break;
                }
                if (!string) break;
                copyKind = "foundation";
                phase = "foundation-length";
                budget->genericCalls++;
                int64_t units = (int64_t)RemoteArbCall(proc, CFStringGetLength, string);
                if (!proc.healthy || proc.lastCallTimedOut || units != (int64_t)length) break;
                phase = "foundation-ascii";
                bool valid = true;
                for (uint64_t index = 0; index < length; index++) {
                    budget->genericCalls++;
                    UniChar unit = (UniChar)RemoteArbCall(proc, CFStringGetCharacterAtIndex, string, index);
                    if (!proc.healthy || proc.lastCallTimedOut || unit < 0x20 || unit > 0x7E) {
                        valid = false; break;
                    }
                    text[index] = (char)unit;
                }
                if (!valid) break;
                text[length] = '\0'; copied = true;
            }
            if (!copied) break;
            phase = "parse";
            signature = [NSMethodSignature signatureWithObjCTypes:text];
            if (signature) phase = "complete";
        } while (0);
    } @catch (NSException *exception) { (void)exception; phase = "exception"; signature = nil; }
    @finally {
        if (string) {
            if (proc.healthy && !proc.lastCallTimedOut) {
                budget->genericCalls++;
                RemoteArbCall(proc, objc_release, string);
                if (!proc.healthy || proc.lastCallTimedOut) cleanupUnverified = true;
            } else cleanupUnverified = true;
        }
    }
    if (budget && cleanupUnverified) budget->cleanupUnverified = true;
    if (!proc || !proc.healthy || proc.lastCallTimedOut || cleanupUnverified) signature = nil;
    if (!signature || strcmp(copyKind, "foundation") == 0)
        eagle_aura_trace("ios27.dock.capacity.signature", "selector=%s classPresent=%d methodPresent=%d encodingPresent=%d length=%llu copied=%d copyKind=%s signaturePresent=%d cleanupUnverified=%d phase=%s",
            selector ?: "none", cls != 0, method != 0, encoding != 0,
            (unsigned long long)length, copied, copyKind, signature != nil, cleanupUnverified, phase);
    return signature;
}

static bool eagle_dock_capacity_grid_api(RemoteCall *proc, uint64_t object,
                                          const char *selector, bool setter, bool hasOptions, EagleDockCapacityMetadataBudget *metadata) {
    @try {
        NSMethodSignature *signature = eagle_dock_capacity_signature(proc, object, selector, metadata);
        if (!signature || signature.numberOfArguments != (setter ? (hasOptions ? 4 : 3) : 2)) return false;
        const char *type = setter ? [signature getArgumentTypeAtIndex:2] : signature.methodReturnType;
        NSUInteger size = 0;
        NSGetSizeAndAlignment(type, &size, NULL);
        if (size != sizeof(EagleDockCapacityGrid) || !eagle_dock_capacity_grid_type(type)) return false;
        if (hasOptions) {
            const char *options = [signature getArgumentTypeAtIndex:3];
            if (*options != 'Q' && *options != 'q' && *options != 'L' && *options != 'l') return false;
        }
        return proc.healthy && !proc.lastCallTimedOut;
    } @catch (NSException *exception) { return false; }
}

static bool eagle_dock_capacity_scalar_type(const char *type, bool boolean) {
    if (!type) return false;
    while (*type && strchr("rnNoORV", *type)) type++;
    if (boolean) return *type == 'B' || *type == 'c' || *type == 'C';
    return strchr("QqLlIiSs", *type) != NULL && *type != '\0';
}

static bool eagle_dock_capacity_scalar_api(RemoteCall *proc, uint64_t object,
                                            const char *getter, const char *setter, bool boolean, EagleDockCapacityMetadataBudget *metadata) {
    NSMethodSignature *read = eagle_dock_capacity_signature(proc, object, getter, metadata);
    if (!read || read.numberOfArguments != 2 || read.methodReturnLength > sizeof(uint64_t) ||
        !eagle_dock_capacity_scalar_type(read.methodReturnType, boolean)) return false;
    if (!setter) return proc.healthy && !proc.lastCallTimedOut;
    NSMethodSignature *write = eagle_dock_capacity_signature(proc, object, setter, metadata);
    return write && write.numberOfArguments == 3 &&
        eagle_dock_capacity_scalar_type([write getArgumentTypeAtIndex:2], boolean) &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_dock_capacity_write_grid(RemoteCall *proc, uint64_t model,
                                            const char *setter, EagleDockCapacityGrid grid) {
    if (strcmp(setter, "setGridSize:") == 0)
        return eagle_main_set_struct(proc, model, setter, &grid, sizeof(grid));
    uint32_t packed = 0;
    memcpy(&packed, &grid, sizeof(grid));
    return eagle_main_send(proc, model, setter, packed, 0, 0, 0);
}

static bool eagle_dock_capacity_verify(RemoteCall *proc, uint64_t list, uint64_t model,
                                        uint64_t config, EagleDockCapacityGrid grid, bool modelGridReadable,
                                        const EagleDockCapacityGrid *alternateModelGrid, bool portrait, uint64_t portraitColumns,
                                        bool landscape, uint64_t landscapeColumns,
                                        bool automatic, uint64_t automaticValue,
                                        bool effectiveColumns, uint64_t effectiveValue,
                                        const char *effectiveGridSelector, EagleDockCapacityGrid effectiveGrid,
                                        bool modelMaximum, uint64_t maximumValue) {
    EagleDockCapacityGrid actual = {0};
    uint64_t value = 0;
    if (modelGridReadable) {
        if (!eagle_main_get_struct(proc, model, "gridSize", &actual, sizeof(actual))) return false;
        bool originalOrTarget = actual.columns == grid.columns && actual.rows == grid.rows;
        if (!originalOrTarget && alternateModelGrid)
            originalOrTarget = actual.columns == alternateModelGrid->columns && actual.rows == alternateModelGrid->rows;
        if (!originalOrTarget) return false;
    }
    if (portrait && (!eagle_dock_capacity_read(proc, config, "numberOfPortraitColumns", 0, &value) || value != portraitColumns)) return false;
    if (landscape && (!eagle_dock_capacity_read(proc, config, "numberOfLandscapeColumns", 0, &value) || value != landscapeColumns)) return false;
    if (automatic && (!eagle_dock_capacity_read(proc, list, "automaticallyAdjustsLayoutMetricsToFit", 0, &value) || value != automaticValue)) return false;
    if (effectiveColumns && (!eagle_dock_capacity_read(proc, list, "iconColumnsForCurrentOrientation", 0, &value) || value != effectiveValue)) return false;
    if (effectiveGridSelector && (!eagle_main_get_struct(proc, list, effectiveGridSelector, &actual, sizeof(actual)) ||
        actual.columns != effectiveGrid.columns || actual.rows != effectiveGrid.rows)) return false;
    if (modelMaximum && (!eagle_dock_capacity_read(proc, model, "maxNumberOfIcons", 0, &value) || value != maximumValue)) return false;
    return proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_dock_capacity_host_matches(RemoteCall *proc, uint64_t dock, uint64_t list,
                                               uint64_t window, uint64_t model, const char *modelGetter,
                                               uint64_t layout, uint64_t config) {
    uint64_t value = 0;
    return eagle_dock_capacity_read(proc, dock, "dockListView", 0, &value) && value == list &&
        eagle_dock_capacity_read(proc, list, modelGetter, 0, &value) && value == model &&
        eagle_dock_capacity_read(proc, list, "layout", 0, &value) && value == layout &&
        eagle_dock_capacity_read(proc, layout, "layoutConfiguration", 0, &value) && value == config &&
        eagle_dock_capacity_read(proc, list, "window", 0, &value) && value == window &&
        eagle_dock_capacity_read(proc, list, "isDescendantOfView:", dock, &value) && value;
}

// Local tri-state for the existing model candidates: -1 unknown metadata,
//0 known incompatible ABI,1 compatible. No global decoder policy changes.
static int eagle_dock_capacity_model_signature_state(NSMethodSignature *signature,
    bool objectGetter, bool setter, bool hasOptions) {
    if (!signature) {
        eagle_aura_trace("ios27.dock.capacity.signatureState", "reason=signature-missing state=unknown");
        return -1;
    }
    @try {
        if (signature.numberOfArguments != (objectGetter ? 2 : (setter ? (hasOptions ? 4 : 3) : 2))) return 0;
        const char *type = setter ? [signature getArgumentTypeAtIndex:2] : signature.methodReturnType;
        if (!type || !*type) {
            eagle_aura_trace("ios27.dock.capacity.signatureState", "reason=%s state=unknown", type ? "type-empty" : "type-null");
            return -1;
        }
        while (*type && strchr("rnNoORV", *type)) type++;
        if (!*type) {
            eagle_aura_trace("ios27.dock.capacity.signatureState", "reason=type-qualifier-only state=unknown");
            return -1;
        }
        NSUInteger size = 0; NSGetSizeAndAlignment(type, &size, NULL);
        if (!size && *type != 'v') return -1;
        if (objectGetter) return *type == @encode(id)[0] && size == sizeof(id) &&
            signature.methodReturnLength == sizeof(id) ? 1 : 0;
        if (size != sizeof(EagleDockCapacityGrid) || !eagle_dock_capacity_grid_type(type)) return 0;
        if (setter) {
            const char *returned = signature.methodReturnType;
            while (*returned && strchr("rnNoORV", *returned)) returned++;
            bool voidReturn = *returned == 'v' && signature.methodReturnLength == 0;
            bool boolReturn = (*returned == 'B' || *returned == 'c' || *returned == 'C') && signature.methodReturnLength == sizeof(BOOL);
            if (!voidReturn && !boolReturn) return 0;
        }
        if (hasOptions) {
            const char *options = [signature getArgumentTypeAtIndex:3];
            if (*options != 'Q' && *options != 'q' && *options != 'L' && *options != 'l') return 0;
        }
        return 1;
    } @catch (NSException *exception) { (void)exception; return -1; }
}

static bool eagle_dock_capacity_model_responds(RemoteCall *proc, uint64_t object,
    const char *selector, bool *known) {
    uint64_t value = 0;
    uint64_t selectorValue = eagle_cached_sel(proc, selector);
    if (!selectorValue) { *known = false; return false; }
    *known = eagle_dock_capacity_read(proc, object, "respondsToSelector:", selectorValue, &value);
    return *known && value != 0;
}

static int eagle_set_dock_icon_count_ios27(RemoteCall *proc, int count) {
    if (count < 4 || count > 6) return -101;
    if (!proc || !proc.creatingExtraThread || !proc.healthy || proc.lastCallTimedOut) return -5;
    EagleRuntimeOperationScope operationScope __attribute__((cleanup(eagle_runtime_operation_leave))) = eagle_runtime_operation_enter(proc);
    EagleIOS27DockDispatchScope dispatchScope __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) = eagle_ios27_dock_dispatch_enter(true);
    EagleDockCapacityOwnership ownership __attribute__((cleanup(eagle_dock_capacity_ownership_leave))) = { .proc = proc };
    // A single deferred configuration-only candidate owns one existing trial
    // right while the remaining known getters are checked for a mutable model.
    EagleDockCapacityOwnership readOnlyCandidate __attribute__((cleanup(eagle_dock_capacity_ownership_leave))) = { .proc = proc };
    (void)operationScope; (void)dispatchScope;
    uint64_t dock = 0, list = 0, window = 0, model = 0, layout = 0, config = 0;
    const char *modelGetter = NULL, *gridSetter = NULL, *effectiveGridSelector = NULL;
    const char *phase = "host";
    EagleDockCapacityGrid oldGrid = {0}, oldEffectiveGrid = {0};
    uint64_t oldPortrait = 0, oldLandscape = 0, oldAutomatic = 0, oldEffectiveColumns = 0;
    bool portrait = false, landscape = false, automatic = false, effectiveColumns = false, touched = false;
    bool modelEditable = false, modelGridReadable = false, modelMaximum = false;
    uint64_t oldMaximum = 0;
    bool modelAttempted = false, portraitAttempted = false, landscapeAttempted = false, automaticAttempted = false;
    int result = -4;
    EagleDockCapacityMetadataBudget metadata = {0};
    @try {
        do {
            dock = eagle_dock_capacity_hold(&ownership, eagle_aura_dock_view_ios27_fallback(proc, eagle_cached_class(proc, "SBDockView")));
            uint64_t value = 0;
            if (!dock || !eagle_main_responds(proc, dock, "dockListView") ||
                !eagle_dock_capacity_read(proc, dock, "dockListView", 0, &list) || !list) { result = -3; break; }
            list = eagle_dock_capacity_hold(&ownership, list);
            uint64_t listClass = eagle_cached_class(proc, "SBIconListView");
            if (!list || !listClass || !eagle_dock_capacity_read(proc, list, "isKindOfClass:", listClass, &value) || !value ||
                !eagle_dock_capacity_read(proc, dock, "window", 0, &window) || !window) { result = -3; break; }
            window = eagle_dock_capacity_hold(&ownership, window);
            if (!window || !eagle_dock_capacity_read(proc, list, "window", 0, &value) || value != window ||
                !eagle_dock_capacity_read(proc, list, "isDescendantOfView:", dock, &value) || !value) { result = -3; break; }
            phase = "model";
            const char *modelGetters[] = { "model", "iconListModel", "displayedModel" };
            bool modelUnknown = false, readOnlyGridReadable = false;
            const char *readOnlyGetter = NULL;
            EagleDockCapacityGrid readOnlyGrid = {0};
            for (size_t index = 0; index < 3 && !model; index++) {
                EagleDockCapacityOwnership trial __attribute__((cleanup(eagle_dock_capacity_ownership_leave))) = { .proc = proc };
                bool getterKnown = false, getterPresent = false, objectRead = false, objectPresent = false;
                bool gridKnown = false, gridPresent = false, gridRead = false, owned = false;
                int getterABI = -1, gridABI = -1, setterABI = -1;
                EagleDockCapacityGrid trialGrid = {0};
                const char *trialSetter = NULL, *reason = "getter";
                @try {
                    do {
                        getterPresent = eagle_dock_capacity_model_responds(proc, list, modelGetters[index], &getterKnown);
                        if (!getterKnown) { modelUnknown = true; reason = "getter-presence-unknown"; break; }
                        if (!getterPresent) { reason = "getter-missing"; break; }
                        getterABI = eagle_dock_capacity_model_signature_state(eagle_dock_capacity_signature(proc, list, modelGetters[index], &metadata), true, false, false);
                        if (getterABI < 0) { modelUnknown = true; reason = "getter-abi-unknown"; break; }
                        if (!getterABI) { reason = "getter-abi-incompatible"; break; }
                        uint64_t raw = 0;
                        objectRead = eagle_dock_capacity_read(proc, list, modelGetters[index], 0, &raw);
                        objectPresent = objectRead && raw != 0;
                        if (!objectRead) { modelUnknown = true; reason = "object-read-unknown"; break; }
                        if (!raw) { reason = "model-nil"; break; }
                        uint64_t candidate = eagle_dock_capacity_hold(&trial, raw);
                        owned = candidate && trial.count == 1;
                        if (!owned || !proc.healthy || proc.lastCallTimedOut) { modelUnknown = true; reason = "model-owner-unknown"; break; }
                        gridPresent = eagle_dock_capacity_model_responds(proc, candidate, "gridSize", &gridKnown);
                        if (!gridKnown) { modelUnknown = true; reason = "grid-presence-unknown"; break; }
                        if (!gridPresent) {
                            // Absence is known, not a failed read. Config-only
                            // needs model identity but never a fabricated grid.
                            if (!readOnlyCandidate.count) {
                                readOnlyCandidate.objects[0] = candidate; readOnlyCandidate.count = 1;
                                trial.objects[0] = 0; trial.count = 0;
                                readOnlyGetter = modelGetters[index]; readOnlyGridReadable = false;
                            }
                            reason = "known-no-grid-config-candidate"; break;
                        }
                        gridABI = eagle_dock_capacity_model_signature_state(eagle_dock_capacity_signature(proc, candidate, "gridSize", &metadata), false, false, false);
                        if (gridABI < 0) { modelUnknown = true; reason = "grid-abi-unknown"; break; }
                        if (!gridABI) { reason = "grid-abi-incompatible"; break; }
                        bool setterKnown = false;
                        bool setterPresent = eagle_dock_capacity_model_responds(proc, candidate, "setGridSize:", &setterKnown);
                        if (!setterKnown) { modelUnknown = true; reason = "setter-presence-unknown"; break; }
                        if (setterPresent) {
                            setterABI = eagle_dock_capacity_model_signature_state(eagle_dock_capacity_signature(proc, candidate, "setGridSize:", &metadata), false, true, false);
                            if (setterABI < 0) { modelUnknown = true; reason = "setter-abi-unknown"; break; }
                            if (setterABI) trialSetter = "setGridSize:";
                        }
                        if (!trialSetter) {
                            setterPresent = eagle_dock_capacity_model_responds(proc, candidate, "changeGridSize:options:", &setterKnown);
                            if (!setterKnown) { modelUnknown = true; reason = "setter-presence-unknown"; break; }
                            if (setterPresent) {
                                setterABI = eagle_dock_capacity_model_signature_state(eagle_dock_capacity_signature(proc, candidate, "changeGridSize:options:", &metadata), false, true, true);
                                if (setterABI < 0) { modelUnknown = true; reason = "setter-abi-unknown"; break; }
                                if (setterABI) trialSetter = "changeGridSize:options:";
                            }
                        }
                        gridRead = eagle_main_get_struct(proc, candidate, "gridSize", &trialGrid, sizeof(trialGrid));
                        if (!gridRead) { modelUnknown = true; reason = "grid-read-unknown"; break; }
                        if (trialGrid.columns < 1 || trialGrid.columns > 50 || trialGrid.rows < 1 || trialGrid.rows > 16) { reason = "grid-range-incompatible"; break; }
                        if (!trialSetter) {
                            if (!readOnlyCandidate.count) {
                                readOnlyCandidate.objects[0] = candidate; readOnlyCandidate.count = 1;
                                trial.objects[0] = 0; trial.count = 0;
                                readOnlyGetter = modelGetters[index]; readOnlyGrid = trialGrid; readOnlyGridReadable = true;
                            }
                            reason = "known-readonly-grid-config-candidate"; break;
                        }
                        // Transfer the single accepted right; reject/drop each
                        // other candidate before trying the next known getter.
                        if (ownership.count >= 6) { modelUnknown = true; reason = "ownership-cap"; break; }
                        ownership.objects[ownership.count++] = candidate;
                        trial.objects[0] = 0; trial.count = 0;
                        model = candidate; modelGetter = modelGetters[index]; gridSetter = trialSetter; oldGrid = trialGrid;
                        modelEditable = modelGridReadable = true;
                        reason = "selected";
                    } while (0);
                } @finally {
                    eagle_aura_trace("ios27.dock.capacity.model", "getter=%s index=%zu getterKnown=%d getterPresent=%d getterABI=%d objectRead=%d objectPresent=%d owned=%d gridKnown=%d gridPresent=%d gridABI=%d setter=%s setterABI=%d gridRead=%d columns=%u rows=%u selected=%d unknown=%d reason=%s",
                        modelGetters[index], index, getterKnown, getterPresent, getterABI, objectRead, objectPresent, owned,
                        gridKnown, gridPresent, gridABI, trialSetter ?: "none", setterABI, gridRead,
                        trialGrid.columns, trialGrid.rows, model != 0, modelUnknown, reason);
                }
                if (modelUnknown) break;
            }
            if (modelUnknown) { result = -5; break; }
            if (!model && readOnlyCandidate.count == 1 && readOnlyGetter) {
                model = readOnlyCandidate.objects[0];
                if (ownership.count >= 6) { result = -5; break; }
                ownership.objects[ownership.count++] = model;
                readOnlyCandidate.objects[0] = 0; readOnlyCandidate.count = 0;
                modelGetter = readOnlyGetter; oldGrid = readOnlyGrid; modelGridReadable = readOnlyGridReadable;
            }
            // A stronger mutable candidate wins. Drop any deferred right
            // before acquiring layout/config; the final scope still owns6.
            eagle_dock_capacity_ownership_leave(&readOnlyCandidate);
            if (!model || !modelGetter || (modelEditable && !gridSetter)) break;
            eagle_aura_trace("ios27.dock.capacity.selection", "getter=%s modelEditable=%d modelGridReadable=%d configurationOnly=%d rowsKnown=%d",
                modelGetter, modelEditable, modelGridReadable, !modelEditable, modelGridReadable);
            phase = "configuration";
            if (!eagle_main_responds(proc, list, "layout") || !eagle_dock_capacity_read(proc, list, "layout", 0, &layout) || !layout) break;
            layout = eagle_dock_capacity_hold(&ownership, layout);
            if (!layout || !eagle_main_responds(proc, layout, "layoutConfiguration") ||
                !eagle_dock_capacity_read(proc, layout, "layoutConfiguration", 0, &config) || !config) break;
            config = eagle_dock_capacity_hold(&ownership, config);
            if (!config) break;
            portrait = eagle_main_responds(proc, config, "numberOfPortraitColumns") && eagle_main_responds(proc, config, "setNumberOfPortraitColumns:") &&
                eagle_dock_capacity_scalar_api(proc, config, "numberOfPortraitColumns", "setNumberOfPortraitColumns:", false, &metadata);
            landscape = eagle_main_responds(proc, config, "numberOfLandscapeColumns") && eagle_main_responds(proc, config, "setNumberOfLandscapeColumns:") &&
                eagle_dock_capacity_scalar_api(proc, config, "numberOfLandscapeColumns", "setNumberOfLandscapeColumns:", false, &metadata);
            if ((!portrait && !landscape) ||
                (portrait && (!eagle_dock_capacity_read(proc, config, "numberOfPortraitColumns", 0, &oldPortrait) || oldPortrait < 1 || oldPortrait > 50)) ||
                (landscape && (!eagle_dock_capacity_read(proc, config, "numberOfLandscapeColumns", 0, &oldLandscape) || oldLandscape < 1 || oldLandscape > 50))) break;
            automatic = eagle_main_responds(proc, list, "automaticallyAdjustsLayoutMetricsToFit") && eagle_main_responds(proc, list, "setAutomaticallyAdjustsLayoutMetricsToFit:") &&
                eagle_dock_capacity_scalar_api(proc, list, "automaticallyAdjustsLayoutMetricsToFit", "setAutomaticallyAdjustsLayoutMetricsToFit:", true, &metadata);
            if (automatic && (!eagle_dock_capacity_read(proc, list, "automaticallyAdjustsLayoutMetricsToFit", 0, &oldAutomatic) || oldAutomatic > 1)) break;
            effectiveColumns = eagle_main_responds(proc, list, "iconColumnsForCurrentOrientation") &&
                eagle_dock_capacity_scalar_api(proc, list, "iconColumnsForCurrentOrientation", NULL, false, &metadata);
            if (effectiveColumns && (!eagle_dock_capacity_read(proc, list, "iconColumnsForCurrentOrientation", 0, &oldEffectiveColumns) ||
                oldEffectiveColumns < 1 || oldEffectiveColumns > 50)) effectiveColumns = false;
            const char *effectiveGetters[] = { "gridSizeForCurrentOrientation", "boundedGridSizeForCurrentOrientation" };
            for (size_t index = 0; index < 2 && !effectiveColumns && !effectiveGridSelector; index++) {
                if (eagle_main_responds(proc, list, effectiveGetters[index]) && eagle_dock_capacity_grid_api(proc, list, effectiveGetters[index], false, false, &metadata) &&
                    eagle_main_get_struct(proc, list, effectiveGetters[index], &oldEffectiveGrid, sizeof(oldEffectiveGrid)) &&
                    oldEffectiveGrid.columns >= 1 && oldEffectiveGrid.columns <= 50 && oldEffectiveGrid.rows >= 1 && oldEffectiveGrid.rows <= 16)
                    effectiveGridSelector = effectiveGetters[index];
            }
            if ((!effectiveColumns && !effectiveGridSelector) ||
                !eagle_main_responds(proc, list, "setNeedsLayout") || !eagle_main_responds(proc, list, "layoutIfNeeded")) break;
            // Configuration-only must confirm the model insertion limit as
            // well as layout columns. A known scalar original is required for
            // exact rollback; this never writes the model or fabricates a grid.
            if (!modelEditable) {
                phase = "maximum";
                bool maximumKnown = false;
                bool maximumPresent = eagle_dock_capacity_model_responds(proc, model, "maxNumberOfIcons", &maximumKnown);
                if (!maximumKnown) { result = -5; break; }
                if (!maximumPresent) break;
                if (!eagle_dock_capacity_scalar_api(proc, model, "maxNumberOfIcons", NULL, false, &metadata) ||
                    !eagle_dock_capacity_read(proc, model, "maxNumberOfIcons", 0, &oldMaximum)) { result = -5; break; }
                if (oldMaximum < 1 || oldMaximum > 50) break;
                modelMaximum = true;
            }
            // Mutable: six writes/layout + six identity + five value reads.
            // Config-only: five writes/layout + six identity + at most six
            // value reads, including maximum. Both fit the unchanged17 reserve.
            // Reject before mutation if
            // a caller has already consumed the space needed for recovery.
            if (metadata.exceeded || metadata.cleanupUnverified || gEagleRuntimeCache.budgetExceeded || gEagleRuntimeCache.criticalBudgetExceeded || gEagleRuntimeCache.cleanupBudgetExceeded ||
                gEagleRuntimeCache.criticalCallCount > kEagleCriticalCallLimit - 17 ||
                gEagleRuntimeCache.cleanupCallCount > kEagleCleanupCallLimit - 17) break;
            phase = "commit";
            EagleRuntimeCriticalScope commitScope __attribute__((cleanup(eagle_critical_scope_leave))) = eagle_critical_scope_enter(proc);
            (void)commitScope;
            EagleDockCapacityGrid target = { (uint16_t)count, oldGrid.rows };
            EagleDockCapacityGrid targetEffective = { (uint16_t)count, oldEffectiveGrid.rows };
            if (automatic) {
                touched = automaticAttempted = true;
                if (!eagle_main_send(proc, list, "setAutomaticallyAdjustsLayoutMetricsToFit:", 0, 0, 0, 0)) break;
            }
            if (portrait) {
                touched = portraitAttempted = true;
                if (!eagle_main_send(proc, config, "setNumberOfPortraitColumns:", count, 0, 0, 0)) break;
            }
            if (landscape) {
                touched = landscapeAttempted = true;
                if (!eagle_main_send(proc, config, "setNumberOfLandscapeColumns:", count, 0, 0, 0)) break;
            }
            if (modelEditable) {
                touched = modelAttempted = true;
                if (!eagle_dock_capacity_write_grid(proc, model, gridSetter, target)) break;
            }
            touched = true;
            if (!eagle_main_send(proc, list, "setNeedsLayout", 0, 0, 0, 0) || !eagle_main_send(proc, list, "layoutIfNeeded", 0, 0, 0, 0)) break;
            phase = "readback";
            if (!eagle_dock_capacity_host_matches(proc, dock, list, window, model, modelGetter, layout, config) ||
                !eagle_dock_capacity_verify(proc, list, model, config, modelEditable ? target : oldGrid, modelGridReadable,
                    !modelEditable && modelGridReadable ? &target : NULL, portrait, count, landscape, count,
                    automatic, 0, effectiveColumns, count, effectiveGridSelector, targetEffective, modelMaximum, count) ||
                gEagleRuntimeCache.criticalBudgetExceeded) break;
            result = 0;
        } while (0);
    } @catch (NSException *exception) { result = -5; }
    @finally {
        if (result != 0 && touched && proc.healthy && !proc.lastCallTimedOut) {
            eagle_cleanup_scope_begin(proc);
            bool verified = false;
            @try {
                bool restored = !modelAttempted || eagle_dock_capacity_write_grid(proc, model, gridSetter, oldGrid);
                bool portraitRestored = !portraitAttempted || eagle_main_send(proc, config, "setNumberOfPortraitColumns:", oldPortrait, 0, 0, 0);
                bool landscapeRestored = !landscapeAttempted || eagle_main_send(proc, config, "setNumberOfLandscapeColumns:", oldLandscape, 0, 0, 0);
                bool autoRestored = !automaticAttempted || eagle_main_send(proc, list, "setAutomaticallyAdjustsLayoutMetricsToFit:", oldAutomatic, 0, 0, 0);
                bool layoutRestored = eagle_main_send(proc, list, "setNeedsLayout", 0, 0, 0, 0) && eagle_main_send(proc, list, "layoutIfNeeded", 0, 0, 0, 0);
                verified = restored && portraitRestored && landscapeRestored && autoRestored && layoutRestored &&
                    eagle_dock_capacity_host_matches(proc, dock, list, window, model, modelGetter, layout, config) &&
                    eagle_dock_capacity_verify(proc, list, model, config, oldGrid, modelGridReadable, NULL,
                        portrait, oldPortrait, landscape, oldLandscape,
                        automatic, oldAutomatic, effectiveColumns, oldEffectiveColumns, effectiveGridSelector, oldEffectiveGrid, modelMaximum, oldMaximum) &&
                    !gEagleRuntimeCache.cleanupBudgetExceeded;
            } @catch (NSException *exception) { verified = false; }
            @finally { eagle_cleanup_scope_end(proc); }
            eagle_aura_trace("ios27.dock.capacity.rollback", "verified=%d requested=%d", verified, count);
            result = verified ? -6 : -7;
        } else if (result != 0 && touched) result = -7;
    }
    eagle_aura_trace("ios27.dock.capacity", "requested=%d result=%d phase=%s portrait=%d landscape=%d effectiveColumns=%d effectiveGrid=%d modelEditable=%d modelGridReadable=%d maximumRead=%d maximumBefore=%llu verificationTier=%s mainCalls=%u criticalCalls=%u nativeReadback=%d visibleCapacity=unverified",
        count, result, phase, portrait, landscape, effectiveColumns, effectiveGridSelector != NULL,
        modelEditable, modelGridReadable, modelMaximum, (unsigned long long)oldMaximum,
        !model ? "none" : (modelEditable ? "model-config-effective" : "configuration-effective-maximum"),
        gEagleRuntimeCache.mainCallCount, gEagleRuntimeCache.criticalCallCount, result == 0);
    eagle_aura_trace("ios27.dock.capacity.metadataBudget", "fallbacks=%u genericCalls=%u reservedCalls=%u limit=%u exceeded=%d cleanupUnverified=%d mainExtra=0",
        metadata.fallbackCount, metadata.genericCalls, metadata.reservedCalls,
        kEagleDockCapacityMetadataCallLimit, metadata.exceeded, metadata.cleanupUnverified);
    return result;
}

// iOS 26 has a different Dock owner: the offline SpringBoardHome symbols
// expose SBRootFolderView.dockView, while the older manager/controller routes
// lead to dockListView. Only an exact live SBDockView with plausible bounds is
// a candidate. If the point release changes the hierarchy, fail before any
// theme mutation and let the caller report a host capability miss.
static uint64_t eagle_aura_dock_view_ios26(RemoteCall *proc) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return 0;
    uint64_t controllerClass = remote_getClass(proc, "SBIconController");
    uint64_t rootClass = remote_getClass(proc, "SBRootFolderView");
    uint64_t dockClass = remote_getClass(proc, "SBDockView");
    if (!controllerClass || !rootClass || !dockClass) return 0;
    uint64_t controller = eagle_main_msg(
        proc, controllerClass, "sharedInstance", 0, 0, 0, 0);
    uint64_t manager = controller
        ? eagle_main_msg(proc, controller, "iconManager", 0, 0, 0, 0)
        : 0;
    uint64_t rootController = manager
        ? eagle_main_msg(proc, manager, "rootFolderController", 0, 0, 0, 0)
        : 0;
    if (!rootController && controller && proc.healthy &&
        !proc.lastCallTimedOut) {
        rootController = eagle_main_msg(
            proc, controller, "rootFolderController", 0, 0, 0, 0);
    }
    uint64_t root = rootController && proc.healthy &&
        !proc.lastCallTimedOut
        ? eagle_main_msg(proc, rootController, "view", 0, 0, 0, 0)
        : 0;
    bool rootMatches = root && eagle_main_msg(
        proc, root, "isKindOfClass:", rootClass, 0, 0, 0);
    uint64_t dock = rootMatches && eagle_main_responds(
        proc, root, "dockView")
        ? eagle_main_msg(proc, root, "dockView", 0, 0, 0, 0)
        : 0;
    bool dockMatches = dock && eagle_main_msg(
        proc, dock, "isKindOfClass:", dockClass, 0, 0, 0);
    uint64_t window = dockMatches
        ? eagle_main_msg(proc, dock, "window", 0, 0, 0, 0)
        : 0;
    CGRect bounds = CGRectZero;
    bool boundsRead = dockMatches && window &&
        eagle_main_get_struct(
            proc, dock, "bounds", &bounds, sizeof(bounds));
    bool ready = boundsRead && isfinite(bounds.size.width) &&
        isfinite(bounds.size.height) &&
        bounds.size.width >= 250.0 && bounds.size.width <= 600.0 &&
        bounds.size.height >= 50.0 && bounds.size.height <= 180.0 &&
        proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace(
        "ios26.dock.host",
        "ready=%d root=%d dockClass=%d window=%d bounds=%.1fx%.1f noMutation=%d",
        ready, rootMatches, dockMatches, window != 0,
        bounds.size.width, bounds.size.height, !ready);
    if (ready) return dock;
    // iOS 27 breaks the controller navigation above (rootMatches=0), so the
    // Dock is never reached. SBDockView still exists, so look for a live one in
    // the window tree. iOS 18 never reaches this function (it uses
    // eagle_aura_dock_view), and iOS 26 proper returns above with ready=1, so
    // this fallback only engages on the broken iOS 27 path.
    if (proc.healthy && !proc.lastCallTimedOut) {
        uint64_t fallback = eagle_aura_dock_view_ios27_fallback(proc, dockClass);
        if (fallback) return fallback;
    }
    return 0;
}

// iOS 16 has no device-proven Dock owner. Probe only the bounded controller
// chain already used by Eagle, then accept an exact SBDockView that belongs
// to a live UIWindow and has Dock-sized bounds. A hidden Home window still
// permits selective Restore while Eagle is foreground. Return +1 ownership.
static uint64_t eagle_aura_dock_view_ios16(RemoteCall *proc) {
    if (!proc || !proc.creatingExtraThread || !proc.healthy ||
        proc.lastCallTimedOut || !rc_runtime_is_ios16() ||
        !eagle_ios16_is_iphone_hardware()) return 0;
    uint64_t controllerClass = eagle_cached_class(
        proc, "SBIconController");
    uint64_t dockClass = eagle_cached_class(proc, "SBDockView");
    if (!controllerClass || !dockClass) return 0;
    uint64_t controller = eagle_main_msg(
        proc, controllerClass, "sharedInstance", 0, 0, 0, 0);
    uint64_t manager = controller ? eagle_main_msg(
        proc, controller, "iconManager", 0, 0, 0, 0) : 0;
    uint64_t rootController = manager ? eagle_main_msg(
        proc, manager, "rootFolderController", 0, 0, 0, 0) : 0;
    if (!rootController && controller && proc.healthy &&
        !proc.lastCallTimedOut) {
        rootController = eagle_main_msg(
            proc, controller, "rootFolderController", 0, 0, 0, 0);
    }
    uint64_t rootView = rootController && proc.healthy &&
        !proc.lastCallTimedOut ? eagle_main_msg(
            proc, rootController, "view", 0, 0, 0, 0) : 0;
    uint64_t rootClass = eagle_cached_class(proc, "SBRootFolderView");
    bool rootMatches = rootView && rootClass && eagle_main_msg(
        proc, rootView, "isKindOfClass:", rootClass, 0, 0, 0);
    if (!rootMatches || !proc.healthy || proc.lastCallTimedOut) {
        eagle_aura_trace(
            "ios16.dock.host",
            "ready=0 reason=no-root-folder-view noMutation=1");
        return 0;
    }
    typedef struct {
        uint64_t receiver;
        const char *selector;
    } EagleIOS16DockRoute;
    EagleIOS16DockRoute routes[] = {
        { rootView, "dockView" },
        { manager, "dockView" },
        { controller, "dockView" },
        { rootController, "dockView" },
        { manager, "dockListView" },
        { controller, "dockListView" },
        { rootController, "dockListView" },
    };
    for (size_t index = 0;
         index < sizeof(routes) / sizeof(routes[0]) &&
             proc.healthy && !proc.lastCallTimedOut;
         index++) {
        if (!routes[index].receiver) continue;
        uint64_t candidate = eagle_main_msg(
            proc, routes[index].receiver, routes[index].selector,
            0, 0, 0, 0);
        uint64_t dock = candidate ? eagle_main_msg(
            proc, candidate, "retain", 0, 0, 0, 0) : 0;
        if (!dock) continue;
        bool exact = RemoteArbCall(
            proc, object_getClass, dock) == dockClass;
        uint64_t superview = exact ? eagle_main_msg(
            proc, dock, "superview", 0, 0, 0, 0) : 0;
        bool rootOwned = superview && eagle_main_msg(
            proc, dock, "isDescendantOfView:", rootView, 0, 0, 0);
        uint64_t window = exact ? eagle_main_msg(
            proc, dock, "window", 0, 0, 0, 0) : 0;
        uint64_t rootWindow = rootOwned ? eagle_main_msg(
            proc, rootView, "window", 0, 0, 0, 0) : 0;
        uint64_t windowClass = eagle_cached_class(proc, "UIWindow");
        bool windowMatches = window && window == rootWindow &&
            windowClass && eagle_main_msg(
            proc, window, "isKindOfClass:", windowClass, 0, 0, 0);
        CGRect bounds = CGRectZero;
        bool boundsRead = windowMatches &&
            eagle_main_get_struct(
                proc, dock, "bounds", &bounds, sizeof(bounds));
        bool ready = exact && rootOwned && boundsRead &&
            isfinite(bounds.size.width) &&
            isfinite(bounds.size.height) &&
            bounds.size.width >= 250.0 && bounds.size.width <= 600.0 &&
            bounds.size.height >= 50.0 && bounds.size.height <= 180.0 &&
            proc.healthy && !proc.lastCallTimedOut;
        eagle_aura_trace(
            "ios16.dock.host",
            "ready=%d route=%zu exact=%d rootOwned=%d window=%d bounds=%.1fx%.1f noMutation=%d",
            ready, index, exact, rootOwned, windowMatches,
            bounds.size.width, bounds.size.height, !ready);
        if (ready) return dock;
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, dock);
        }
    }
    return 0;
}


// Dock Aura is one user-facing effect backed by two tagged child views. Treat
// their removal as one transaction: retain both predecessors, move them to
// rollback tags, prove the final tags are empty, then detach both and verify
// the entire tag set. If any healthy call fails, reattach the retained pair
// under their authoritative tags. This prevents a half-Dock (outline without
// bloom, or bloom without outline) after a failed Remove or session handoff.
static bool __attribute__((unused))
eagle_aura_remove_dock_pair_atomic(RemoteCall *proc,
                                                uint64_t dock,
                                                uint64_t oldOutline,
                                                uint64_t oldGlow) {
    if (!proc || !dock || !proc.healthy) return false;
    eagle_cleanup_scope_begin(proc);
    bool outlineRetained = !oldOutline || eagle_main_send(
        proc, oldOutline, "retain", 0, 0, 0, 0);
    bool glowRetained = !oldGlow || eagle_main_send(
        proc, oldGlow, "retain", 0, 0, 0, 0);
    bool staged = outlineRetained && glowRetained && proc.healthy;
    if (staged && oldOutline) {
        staged = eagle_main_send(
            proc,
            oldOutline,
            "setTag:",
            (uint64_t)kEagleDockAuraRollbackTag,
            0,
            0,
            0
        );
    }
    if (staged && oldGlow) {
        staged = eagle_main_send(
            proc,
            oldGlow,
            "setTag:",
            (uint64_t)kEagleDockAuraGlowRollbackTag,
            0,
            0,
            0
        );
    }
    bool outlineRollbackTagRead = false;
    uint64_t outlineRollbackTag = staged && oldOutline
        ? eagle_main_read(
            proc,
            oldOutline,
            "tag",
            0,
            0,
            0,
            0,
            &outlineRollbackTagRead)
        : 0;
    bool glowRollbackTagRead = false;
    uint64_t glowRollbackTag = staged && oldGlow
        ? eagle_main_read(
            proc,
            oldGlow,
            "tag",
            0,
            0,
            0,
            0,
            &glowRollbackTagRead)
        : 0;
    staged = staged && (!oldOutline ||
            (outlineRollbackTagRead && outlineRollbackTag ==
                (uint64_t)kEagleDockAuraRollbackTag)) &&
        (!oldGlow || (glowRollbackTagRead && glowRollbackTag ==
            (uint64_t)kEagleDockAuraGlowRollbackTag));
    bool outlineDetached = staged && (!oldOutline || eagle_main_send(
        proc, oldOutline, "removeFromSuperview", 0, 0, 0, 0));
    bool glowDetached = staged && (!oldGlow || eagle_main_send(
        proc, oldGlow, "removeFromSuperview", 0, 0, 0, 0));
    bool committed = outlineDetached && glowDetached &&
        eagle_aura_view_is_detached(proc, oldOutline) &&
        eagle_aura_view_is_detached(proc, oldGlow) &&
        proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.cleanupBudgetExceeded;
    bool recovered = committed;
    if (!committed && proc.healthy &&
        !gEagleRuntimeCache.cleanupBudgetExceeded) {
        if (oldOutline) {
            eagle_main_send(
                proc,
                oldOutline,
                "setTag:",
                (uint64_t)kEagleDockAuraTag,
                0,
                0,
                0
            );
            bool superviewRead = false;
            uint64_t superview = eagle_main_read(
                proc, oldOutline, "superview", 0, 0, 0, 0, &superviewRead);
            if (superviewRead && superview != dock) eagle_main_send(
                proc, dock, "addSubview:", oldOutline, 0, 0, 0);
        }
        if (oldGlow) {
            eagle_main_send(
                proc,
                oldGlow,
                "setTag:",
                (uint64_t)kEagleDockAuraGlowTag,
                0,
                0,
                0
            );
            bool superviewRead = false;
            uint64_t superview = eagle_main_read(
                proc, oldGlow, "superview", 0, 0, 0, 0, &superviewRead);
            if (superviewRead && superview != dock) eagle_main_send(
                proc, dock, "addSubview:", oldGlow, 0, 0, 0);
            eagle_main_send(proc, dock, "sendSubviewToBack:", oldGlow, 0, 0, 0);
        }
        if (oldOutline) eagle_main_send(
            proc, dock, "bringSubviewToFront:", oldOutline, 0, 0, 0);
        bool outlineSuperviewRead = false;
        uint64_t outlineSuperview = oldOutline ? eagle_main_read(
            proc, oldOutline, "superview", 0, 0, 0, 0,
            &outlineSuperviewRead) : 0;
        bool glowSuperviewRead = false;
        uint64_t glowSuperview = oldGlow ? eagle_main_read(
            proc, oldGlow, "superview", 0, 0, 0, 0,
            &glowSuperviewRead) : 0;
        bool outlineTagRead = false;
        uint64_t outlineTag = oldOutline ? eagle_main_read(
            proc, oldOutline, "tag", 0, 0, 0, 0, &outlineTagRead) : 0;
        bool glowTagRead = false;
        uint64_t glowTag = oldGlow ? eagle_main_read(
            proc, oldGlow, "tag", 0, 0, 0, 0, &glowTagRead) : 0;
        recovered = (!oldOutline ||
                (outlineSuperviewRead && outlineSuperview == dock &&
                 outlineTagRead &&
                 outlineTag == (uint64_t)kEagleDockAuraTag)) &&
            (!oldGlow || (glowSuperviewRead && glowSuperview == dock &&
                glowTagRead &&
                glowTag == (uint64_t)kEagleDockAuraGlowTag)) &&
            proc.healthy && !proc.lastCallTimedOut &&
            !gEagleRuntimeCache.cleanupBudgetExceeded;
    }

    eagle_aura_trace(
        committed ? "dock.remove.commit" : "dock.remove.rollback",
        "committed=%d recovered=%d previous=%d,%d",
        committed,
        recovered,
        oldOutline != 0,
        oldGlow != 0
    );
    eagle_cleanup_scope_end(proc);
    if (oldOutline && outlineRetained && proc.healthy &&
        !proc.lastCallTimedOut) {
        RemoteArbCall(proc, objc_release, oldOutline);
    }
    if (oldGlow && glowRetained && proc.healthy &&
        !proc.lastCallTimedOut) {
        RemoteArbCall(proc, objc_release, oldGlow);
    }
    return committed;
}

static bool __attribute__((unused))
eagle_aura_recover_dock_pair(RemoteCall *proc, uint64_t dock) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return false;
    eagle_cleanup_scope_begin(proc);
    EagleAuraDockChildren state
        __attribute__((cleanup(eagle_aura_dock_children_release))) =
            eagle_aura_read_dock_children(proc, dock);
    if (!state.verified) {
        eagle_cleanup_scope_end(proc);
        return false;
    }

    uint64_t outline = state.outlineRollback
        ? state.outlineRollback
        : state.outline;
    uint64_t glow = state.glowRollback ? state.glowRollback : state.glow;
    bool stagingRemoved = (!state.outlineStaging || eagle_main_send(
            proc,
            state.outlineStaging,
            "removeFromSuperview",
            0,
            0,
            0,
            0)) &&
        (!state.glowStaging || eagle_main_send(
            proc,
            state.glowStaging,
            "removeFromSuperview",
            0,
            0,
            0,
            0));
    bool rejectedOutlineRemoved = !state.outlineRollback || !state.outline ||
        state.outline == outline || eagle_main_send(
            proc, state.outline, "removeFromSuperview", 0, 0, 0, 0);
    bool rejectedGlowRemoved = !state.glowRollback || !state.glow ||
        state.glow == glow || eagle_main_send(
            proc, state.glow, "removeFromSuperview", 0, 0, 0, 0);
    bool rejectedOutlineDetached = rejectedOutlineRemoved &&
        (!state.outlineRollback || !state.outline || state.outline == outline ||
         eagle_aura_view_is_detached(proc, state.outline));
    bool rejectedGlowDetached = rejectedGlowRemoved &&
        (!state.glowRollback || !state.glow || state.glow == glow ||
         eagle_aura_view_is_detached(proc, state.glow));

    bool outlineRestored = true;
    if (outline) {
        outlineRestored = eagle_main_send(
            proc,
            outline,
            "setTag:",
            (uint64_t)kEagleDockAuraTag,
            0,
            0,
            0);
        bool superviewRead = false;
        uint64_t superview = outlineRestored ? eagle_main_read(
            proc, outline, "superview", 0, 0, 0, 0,
            &superviewRead) : 0;
        if (outlineRestored && superviewRead && superview != dock) {
            outlineRestored = eagle_main_send(
                proc, dock, "addSubview:", outline, 0, 0, 0);
        } else {
            outlineRestored = outlineRestored && superviewRead &&
                superview == dock;
        }
    }
    bool glowRestored = true;
    if (glow) {
        glowRestored = eagle_main_send(
            proc,
            glow,
            "setTag:",
            (uint64_t)kEagleDockAuraGlowTag,
            0,
            0,
            0);
        bool superviewRead = false;
        uint64_t superview = glowRestored ? eagle_main_read(
            proc, glow, "superview", 0, 0, 0, 0,
            &superviewRead) : 0;
        if (glowRestored && superviewRead && superview != dock) {
            glowRestored = eagle_main_send(
                proc, dock, "addSubview:", glow, 0, 0, 0);
        } else {
            glowRestored = glowRestored && superviewRead && superview == dock;
        }
        if (glowRestored) eagle_main_send(
            proc, dock, "sendSubviewToBack:", glow, 0, 0, 0);
    }
    if (outlineRestored && outline) eagle_main_send(
        proc, dock, "bringSubviewToFront:", outline, 0, 0, 0);

    bool outlineTagRead = false;
    uint64_t outlineTag = outline ? eagle_main_read(
        proc, outline, "tag", 0, 0, 0, 0, &outlineTagRead) : 0;
    bool glowTagRead = false;
    uint64_t glowTag = glow ? eagle_main_read(
        proc, glow, "tag", 0, 0, 0, 0, &glowTagRead) : 0;

    bool recovered = stagingRemoved && rejectedOutlineDetached &&
        rejectedGlowDetached && outlineRestored && glowRestored &&
        (!outline || (outlineTagRead &&
            outlineTag == (uint64_t)kEagleDockAuraTag)) &&
        (!glow || (glowTagRead &&
            glowTag == (uint64_t)kEagleDockAuraGlowTag)) &&
        eagle_aura_view_is_detached(proc, state.outlineStaging) &&
        eagle_aura_view_is_detached(proc, state.glowStaging) &&
        proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.cleanupBudgetExceeded;
    eagle_cleanup_scope_end(proc);
    return recovered;
}

// Kept for legacy callers outside the stable renderer; the active path now
// commits replacements before detaching predecessors and does not need this
// detached-pointer recovery routine.
static bool __attribute__((unused))
eagle_aura_restore_previous_dock_pair(RemoteCall *proc,
                                      uint64_t dock,
                                      uint64_t oldOutline,
                                      uint64_t oldGlow) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return false;
    eagle_cleanup_scope_begin(proc);
    bool restored = true;
    uint64_t views[] = { oldGlow, oldOutline };
    NSInteger tags[] = { kEagleDockAuraGlowTag, kEagleDockAuraTag };
    for (size_t index = 0; index < 2; index++) {
        uint64_t view = views[index];
        if (!view) continue;
        bool viewRestored = eagle_main_send(
            proc, view, "setTag:", (uint64_t)tags[index], 0, 0, 0
        );
        bool superviewRead = false;
        uint64_t superview = viewRestored ? eagle_main_read(
            proc, view, "superview", 0, 0, 0, 0, &superviewRead
        ) : 0;
        if (!superviewRead) {
            viewRestored = false;
        } else if (superview != dock) {
            viewRestored = eagle_main_send(
                proc, dock, "addSubview:", view, 0, 0, 0
            );
        }
        restored = viewRestored && restored;
    }
    if (restored && oldGlow) {
        restored = eagle_main_send(
            proc, dock, "sendSubviewToBack:", oldGlow, 0, 0, 0
        ) && restored;
    }
    if (restored && oldOutline) {
        restored = eagle_main_send(
            proc, dock, "bringSubviewToFront:", oldOutline, 0, 0, 0
        ) && restored;
    }

    bool outlineSuperviewRead = false;
    uint64_t outlineSuperview = oldOutline ? eagle_main_read(
        proc, oldOutline, "superview", 0, 0, 0, 0,
        &outlineSuperviewRead) : 0;
    bool glowSuperviewRead = false;
    uint64_t glowSuperview = oldGlow ? eagle_main_read(
        proc, oldGlow, "superview", 0, 0, 0, 0,
        &glowSuperviewRead) : 0;
    bool outlineTagRead = false;
    uint64_t outlineTag = oldOutline ? eagle_main_read(
        proc, oldOutline, "tag", 0, 0, 0, 0, &outlineTagRead) : 0;
    bool glowTagRead = false;
    uint64_t glowTag = oldGlow ? eagle_main_read(
        proc, oldGlow, "tag", 0, 0, 0, 0, &glowTagRead) : 0;
    restored = restored &&
        (!oldOutline || (outlineSuperviewRead && outlineSuperview == dock &&
            outlineTagRead && outlineTag == (uint64_t)kEagleDockAuraTag)) &&
        (!oldGlow || (glowSuperviewRead && glowSuperview == dock &&
            glowTagRead && glowTag == (uint64_t)kEagleDockAuraGlowTag)) &&
        proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace(
        "dock.stable.rollback",
        "restored=%d previous=%d,%d boundedDirectChildren=1",
        restored,
        oldOutline != 0,
        oldGlow != 0
    );
    eagle_cleanup_scope_end(proc);
    return restored;
}

static bool eagle_dock_set_decimal(RemoteCall *proc,
                                   uint64_t object,
                                   const char *keyName,
                                   const char *value) {
    if (!proc || !object || !keyName || !value) return false;
    uint64_t number = eagle_remote_decimal(proc, value);
    uint64_t key = eagle_cached_NSString(proc, keyName);
    uint64_t selector = eagle_cached_sel(proc, "setValue:forKey:");
    eagle_aura_trace(
        "dock.call",
        "operation=numeric receiver=0x%llx selector=0x%llx key=%s phase=before-msgsend",
        object,
        selector,
        keyName
    );
    bool sent = number && key && eagle_main_send(
        proc, object, "setValue:forKey:", number, key, 0, 0);
    eagle_aura_trace(
        "dock.call",
        "operation=numeric key=%s sent=%d healthy=%d timeout=%d phase=after-msgsend",
        keyName,
        sent,
        proc.healthy,
        proc.lastCallTimedOut
    );
    return sent;
}

static bool eagle_aura_remove_dock_overlay(RemoteCall *proc,
                                           uint64_t dock,
                                           NSInteger tag) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t selector = eagle_cached_sel(proc, "viewWithTag:");
    eagle_aura_trace(
        "dock.call",
        "operation=remove.lookup receiver=0x%llx selector=0x%llx tag=0x%lx phase=before-msgsend",
        dock,
        selector,
        (unsigned long)tag
    );
    uint64_t existing = eagle_main_msg(
        proc, dock, "viewWithTag:", (uint64_t)tag, 0, 0, 0);
    bool lookupSucceeded = gEagleRuntimeCache.proc == proc &&
        gEagleRuntimeCache.lastMainDispatchSucceeded &&
        gEagleRuntimeCache.lastMainReturnReadSucceeded &&
        proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace(
        "dock.call",
        "operation=remove.lookup tag=0x%lx result=0x%llx read=%d healthy=%d timeout=%d phase=after-msgsend",
        (unsigned long)tag,
        existing,
        lookupSucceeded,
        proc.healthy,
        proc.lastCallTimedOut
    );
    if (!lookupSucceeded) return false;
    if (!existing) return true;
    return eagle_main_send(
        proc, existing, "removeFromSuperview", 0, 0, 0, 0);
}

static uint64_t eagle_aura_reset_working_dock_layer(RemoteCall *proc,
                                                 uint64_t dock) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return 0;
    uint64_t layer = eagle_main_msg(proc, dock, "layer", 0, 0, 0, 0);
    if (!layer) return 0;
    eagle_remove_island_pulse(proc, layer);
    eagle_remove_aura_rainbow(proc, layer);
    eagle_dock_set_decimal(proc, layer, "borderWidth", "0");
    eagle_dock_set_decimal(proc, layer, "shadowOpacity", "0");
    eagle_dock_set_decimal(proc, layer, "shadowRadius", "0");
    eagle_main_send(proc, layer, "setBorderColor:", 0, 0, 0, 0);
    eagle_main_send(proc, layer, "setShadowColor:", 0, 0, 0, 0);
    return layer;
}

static bool eagle_aura_dock_read_owned_tag(RemoteCall *proc, uint64_t dock,
                                           NSInteger tag, uint64_t *viewOut) {
    bool read = false;
    uint64_t view = eagle_main_read(proc, dock, "viewWithTag:", tag, 0, 0, 0, &read);
    bool verified = read && gEagleRuntimeCache.proc == proc &&
        gEagleRuntimeCache.lastMainDispatchSucceeded &&
        gEagleRuntimeCache.lastMainReturnReadSucceeded && proc.healthy && !proc.lastCallTimedOut;
    if (viewOut) *viewOut = verified ? view : 0;
    return verified;
}

// Restore also owns interrupted staging and promotion views. Repeated exact
// tag lookup accepts duplicates without enumerating the private icon tree.
// After detach, do not dereference the borrowed view; the next verified tag
// lookup proves progress and eventual absence. Sixteen removals are shared
// across all six tags, within the existing cleanup reserve.
static bool eagle_aura_restore_all_dock_overlays(RemoteCall *proc, uint64_t dock) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return false;
    const NSInteger tags[] = { kEagleDockAuraTag, kEagleDockAuraGlowTag,
        kEagleDockAuraStagingTag, kEagleDockAuraGlowStagingTag,
        kEagleDockAuraRollbackTag, kEagleDockAuraGlowRollbackTag };
    size_t removedCount = 0;
    bool verified = true;
    eagle_cleanup_scope_begin(proc);
    @try {
        for (size_t index = 0; index < 6 && verified; index++) {
            while (verified) {
                uint64_t view = 0;
                verified = eagle_aura_dock_read_owned_tag(proc, dock, tags[index], &view);
                if (!verified || !view) break;
                if (removedCount >= 16) { verified = false; break; }
                bool parentRead = false;
                uint64_t parent = eagle_main_read(proc, view, "superview", 0, 0, 0, 0, &parentRead);
                verified = parentRead && gEagleRuntimeCache.lastMainReturnReadSucceeded && parent == dock &&
                    eagle_main_send(proc, view, "removeFromSuperview", 0, 0, 0, 0);
                if (verified) removedCount++;
            }
        }
        if (verified) {
            uint64_t layer = eagle_aura_reset_working_dock_layer(proc, dock);
            CGFloat borderWidth = -1, shadowRadius = -1;
            float shadowOpacity = -1;
            verified = layer &&
                eagle_main_get_struct(proc, layer, "borderWidth", &borderWidth, sizeof(borderWidth)) && borderWidth == 0 &&
                eagle_main_get_struct(proc, layer, "shadowRadius", &shadowRadius, sizeof(shadowRadius)) && shadowRadius == 0 &&
                eagle_main_get_struct(proc, layer, "shadowOpacity", &shadowOpacity, sizeof(shadowOpacity)) && shadowOpacity == 0;
        }
        verified = verified && proc.healthy && !proc.lastCallTimedOut && !gEagleRuntimeCache.cleanupBudgetExceeded;
        eagle_aura_trace("dock.restore.all", "verified=%d removed=%zu limit=16 ownedTags=6",
            verified, removedCount);
        return verified;
    } @finally {
        eagle_cleanup_scope_end(proc);
    }
}

static bool eagle_aura_solid_dock_has_clean_tags(RemoteCall *proc, uint64_t dock, int *resultOut) {
    const NSInteger transientTags[] = { kEagleDockAuraStagingTag, kEagleDockAuraGlowStagingTag,
        kEagleDockAuraRollbackTag, kEagleDockAuraGlowRollbackTag };
    for (size_t index = 0; index < 4; index++) {
        uint64_t view = 0;
        bool read = eagle_aura_dock_read_owned_tag(proc, dock, transientTags[index], &view);
        if (!read || view) {
            if (resultOut) *resultOut = read ? -21 : -24;
            eagle_aura_trace("dock.full.admission", "verified=0 reason=%s tag=0x%lx noMutation=1",
                read ? "restore-required" : "unreadable-owned-tag",
                (unsigned long)transientTags[index]);
            return false;
        }
    }
    return true;
}

typedef struct {
    EagleDockAuraGeometry geometry;
    uint64_t material;
    uint64_t owner;
    uint64_t cornerCurve;
    uint64_t layer;
    uint64_t ownerLayer;
    uint64_t dockBranch;
    uint64_t dockBranchLayer;
    bool verified;
} EagleAuraDockMaterial;

// Read only the live Dock and at most two direct ancestors. Never enumerate
// the icon hierarchy. A material rectangle is translated through verified
// identity transforms into the exact coordinate space that owns Eagle's view.
static EagleAuraDockMaterial eagle_aura_dock_material(RemoteCall *proc, uint64_t dock) {
    EagleAuraDockMaterial result = {0};
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return result;
    uint64_t window = eagle_main_msg(proc, dock, "window", 0, 0, 0, 0);
    CGRect windowBounds = CGRectZero;
    if (!window || !eagle_main_get_struct(proc, window, "bounds", &windowBounds, sizeof(windowBounds))) return result;
    uint64_t owner = dock;
    CGPoint translation = CGPointZero;
    uint64_t owners[3] = {0};
    uint64_t ownerLayers[3] = {0};
    CGPoint translations[3] = {0};
    const char *selectors[] = { "backgroundView", "_backgroundView" };
    for (size_t depth = 0; depth < 3 && owner; depth++) {
        owners[depth] = owner;
        translations[depth] = translation;
        for (size_t route = 0; route < 2; route++) {
            bool respondsRead = false;
            uint64_t responds = eagle_main_read(proc, owner, "respondsToSelector:",
                eagle_cached_sel(proc, selectors[route]), 0, 0, 0, &respondsRead);
            if (!respondsRead || !proc.healthy || proc.lastCallTimedOut) return result;
            if (!responds) continue;
            bool materialRead = false;
            uint64_t material = eagle_main_read(proc, owner, selectors[route],
                0, 0, 0, 0, &materialRead);
            if (!materialRead || !proc.healthy || proc.lastCallTimedOut) return result;
            if (!material) continue;
            bool parentRead = false;
            uint64_t parent = eagle_main_read(proc, material, "superview", 0, 0, 0, 0, &parentRead);
            if (!parentRead || parent != owner) continue;
            CGRect frame = CGRectZero;
            CGAffineTransform transform = CGAffineTransformIdentity;
            uint64_t layer = eagle_main_msg(proc, material, "layer", 0, 0, 0, 0);
            CGFloat radius = 0;
            bool measured = layer &&
                eagle_main_get_struct(proc, material, "frame", &frame, sizeof(frame)) &&
                eagle_main_get_struct(proc, material, "transform", &transform, sizeof(transform)) &&
                CGAffineTransformIsIdentity(transform) &&
                eagle_main_get_struct(proc, layer, "cornerRadius", &radius, sizeof(radius));
            if (!measured || !eagle_dock_aura_geometry_resolve(
                    frame, radius, translation, windowBounds.size, &result.geometry)) continue;
            bool visible = true;
            for (size_t ancestor = 0; ancestor <= depth && visible; ancestor++) {
                uint64_t ancestorView = owners[ancestor];
                uint64_t ancestorLayer = eagle_main_msg(proc, ancestorView, "layer", 0, 0, 0, 0);
                ownerLayers[ancestor] = ancestorLayer;
                CGRect bounds = CGRectZero;
                bool clipRead = false, layerClipRead = false, maskRead = false;
                uint64_t clips = eagle_main_read(proc, ancestorView, "clipsToBounds", 0, 0, 0, 0, &clipRead);
                uint64_t layerClips = ancestorLayer ? eagle_main_read(proc, ancestorLayer,
                    "masksToBounds", 0, 0, 0, 0, &layerClipRead) : 0;
                uint64_t mask = ancestorLayer ? eagle_main_read(proc, ancestorLayer,
                    "mask", 0, 0, 0, 0, &maskRead) : 0;
                CGRect ancestorFrame = CGRectOffset(result.geometry.frame,
                    -translations[ancestor].x, -translations[ancestor].y);
                visible = ancestorLayer && clipRead && layerClipRead && maskRead &&
                    eagle_main_get_struct(proc, ancestorView, "bounds", &bounds, sizeof(bounds)) &&
                    eagle_dock_aura_material_visible(bounds, ancestorFrame, clips != 0, layerClips != 0, mask != 0);
            }
            if (!visible) {
                eagle_aura_trace("dock.material", "verified=0 reason=ancestor-clipping depth=%zu noMutation=1", depth);
                return (EagleAuraDockMaterial){0};
            }
            bool curveRespondsRead = false;
            uint64_t curveResponds = eagle_main_read(proc, layer, "respondsToSelector:",
                eagle_cached_sel(proc, "cornerCurve"), 0, 0, 0, &curveRespondsRead);
            if (!curveRespondsRead) return (EagleAuraDockMaterial){0};
            result.cornerCurve = curveResponds
                ? eagle_main_msg(proc, layer, "cornerCurve", 0, 0, 0, 0) : 0;
            result.material = material;
            result.owner = owner;
            result.layer = layer;
            result.ownerLayer = ownerLayers[depth];
            result.dockBranch = depth ? owners[depth - 1] : dock;
            result.dockBranchLayer = depth ? ownerLayers[depth - 1] : ownerLayers[0];
            result.verified = proc.healthy && !proc.lastCallTimedOut;
            eagle_aura_trace("dock.material", "verified=%d source=%s depth=%zu frame=%.3f,%.3f,%.3f,%.3f radius=%.3f curve=%d",
                result.verified, selectors[route], depth, result.geometry.frame.origin.x,
                result.geometry.frame.origin.y, result.geometry.frame.size.width,
                result.geometry.frame.size.height, radius, result.cornerCurve != 0);
            return result;
        }
        if (depth == 2 || !proc.healthy || proc.lastCallTimedOut) break;
        CGRect frame = CGRectZero, bounds = CGRectZero;
        CGAffineTransform transform = CGAffineTransformIdentity;
        bool geometryRead = eagle_main_get_struct(proc, owner, "frame", &frame, sizeof(frame)) &&
            eagle_main_get_struct(proc, owner, "bounds", &bounds, sizeof(bounds)) &&
            eagle_main_get_struct(proc, owner, "transform", &transform, sizeof(transform));
        if (!geometryRead || !eagle_dock_aura_owner_translation(frame, bounds, transform, &translation)) break;
        bool parentRead = false;
        uint64_t parent = eagle_main_read(proc, owner, "superview", 0, 0, 0, 0, &parentRead);
        if (!parentRead || !parent || parent == owner) break;
        owner = parent;
    }
    eagle_aura_trace("dock.material", "verified=0 noMutation=1 fallback=calibrated-existing-only");
    return result;
}

static bool eagle_aura_solid_dock_position(RemoteCall *proc, uint64_t dock,
                                           uint64_t view, EagleAuraDockMaterial material) {
    if (!view || !material.verified) return false;
    uint64_t layer = eagle_main_msg(proc, view, "layer", 0, 0, 0, 0);
    bool ready = layer && eagle_dock_set_decimal(proc, layer, "zPosition", "0");
    if (ready && material.cornerCurve) {
        ready = eagle_main_send(proc, layer, "setCornerCurve:", material.cornerCurve, 0, 0, 0);
    }
    return ready && (material.owner == dock
        ? eagle_main_send(proc, dock, "insertSubview:aboveSubview:", view, material.material, 0, 0)
        : eagle_main_send(proc, dock, "sendSubviewToBack:", view, 0, 0, 0));
}

static bool eagle_aura_copy_dock_curve(RemoteCall *proc, uint64_t view,
                                       EagleAuraDockMaterial material) {
    if (!material.verified || !material.cornerCurve) return true;
    uint64_t layer = view ? eagle_main_msg(proc, view, "layer", 0, 0, 0, 0) : 0;
    return layer && eagle_main_send(proc, layer, "setCornerCurve:", material.cornerCurve, 0, 0, 0);
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t dock;
    uint64_t oldOutline;
    uint64_t oldGlow;
    uint64_t outline;
    uint64_t glow;
    EagleAuraDockMaterial material;
    bool active;
    bool committed;
    bool promotionStarted;
    bool oldDetachAttempted;
    int *resultOut;
} EagleAuraSolidDockTransaction;

static bool eagle_aura_solid_dock_matches(RemoteCall *proc, uint64_t view,
                                          uint64_t dock, NSInteger tag);

static void eagle_aura_solid_dock_leave(EagleAuraSolidDockTransaction *transaction) {
    if (!transaction || !transaction->proc) return;
    RemoteCall *proc = transaction->proc;
    if (transaction->active && !transaction->committed && transaction->resultOut) {
        *transaction->resultOut = -24;
    }
    if (transaction->active && !transaction->committed && proc.healthy && !proc.lastCallTimedOut) {
        eagle_cleanup_scope_begin(proc);
        bool removed = true;
        uint64_t candidates[] = { transaction->outline, transaction->glow };
        for (size_t index = 0; index < 2; index++) {
            if (candidates[index]) removed = eagle_main_send(proc, candidates[index],
                "removeFromSuperview", 0, 0, 0, 0) && removed;
            if (candidates[index]) {
                bool parentRead = false;
                uint64_t parent = eagle_main_read(proc, candidates[index], "superview", 0, 0, 0, 0, &parentRead);
                removed = parentRead && parent == 0 && removed;
            }
        }
        removed = eagle_aura_remove_dock_overlay(proc, transaction->dock,
            kEagleDockAuraStagingTag) && removed;
        removed = eagle_aura_remove_dock_overlay(proc, transaction->dock,
            kEagleDockAuraGlowStagingTag) && removed;
        bool outlineRead = false, glowRead = false;
        uint64_t outline = eagle_main_read(proc, transaction->dock, "viewWithTag:",
            kEagleDockAuraStagingTag, 0, 0, 0, &outlineRead);
        uint64_t glow = eagle_main_read(proc, transaction->dock, "viewWithTag:",
            kEagleDockAuraGlowStagingTag, 0, 0, 0, &glowRead);
        removed = removed && outlineRead && glowRead && !outline && !glow;
        bool restored = true;
        if (transaction->promotionStarted && !transaction->oldDetachAttempted) {
            // Before detach only the previous tags changed. Restore those
            // tags in place; never restyle or reorder the previous profile.
            if (transaction->oldOutline) restored = eagle_main_send(proc, transaction->oldOutline,
                "setTag:", kEagleDockAuraTag, 0, 0, 0);
            if (transaction->oldGlow) restored = eagle_main_send(proc, transaction->oldGlow,
                "setTag:", kEagleDockAuraGlowTag, 0, 0, 0) && restored;
        } else if (transaction->oldDetachAttempted) {
            // The existing detached-pair helper owns its own cleanup scope.
            // Re-enter ours before any following verification reads.
            eagle_cleanup_scope_end(proc);
            restored = eagle_aura_restore_previous_dock_pair(proc, transaction->dock,
                transaction->oldOutline, transaction->oldGlow);
            eagle_cleanup_scope_begin(proc);
        }
        bool oldOutlineReady = !transaction->oldOutline || eagle_aura_solid_dock_matches(
            proc, transaction->oldOutline, transaction->dock, kEagleDockAuraTag);
        bool oldGlowReady = !transaction->oldGlow || eagle_aura_solid_dock_matches(
            proc, transaction->oldGlow, transaction->dock, kEagleDockAuraGlowTag);
        bool verified = removed && restored && oldOutlineReady && oldGlowReady && !transaction->oldDetachAttempted;
        if (transaction->resultOut) *transaction->resultOut = verified ? -21 : -24;
        eagle_aura_trace("dock.full.rollback", "removed=%d restored=%d verified=%d detachedPrevious=%d previous=%d,%d",
            removed, restored, verified,
            transaction->oldDetachAttempted,
            transaction->oldOutline != 0, transaction->oldGlow != 0);
        eagle_cleanup_scope_end(proc);
    }
    uint64_t retained[] = { transaction->oldOutline, transaction->oldGlow,
                            transaction->outline, transaction->glow };
    for (size_t index = 0; index < 4; index++) {
        if (retained[index] && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, retained[index]);
        }
    }
}

static bool eagle_aura_solid_dock_capture(EagleAuraSolidDockTransaction *transaction) {
    RemoteCall *proc = transaction->proc;
    uint64_t outline = 0, glow = 0;
    bool outlineRead = eagle_aura_dock_read_owned_tag(proc, transaction->dock, kEagleDockAuraTag, &outline);
    bool glowRead = eagle_aura_dock_read_owned_tag(proc, transaction->dock, kEagleDockAuraGlowTag, &glow);
    if (!outlineRead || !glowRead) {
        if (transaction->resultOut) *transaction->resultOut = -24;
        return false;
    }
    if (!!outline != !!glow) {
        if (transaction->resultOut) *transaction->resultOut = -21;
        eagle_aura_trace("dock.full.admission", "verified=0 reason=restore-required partialPair=1 noMutation=1");
        return false;
    }
    transaction->oldOutline = outline
        ? eagle_main_msg(proc, outline, "retain", 0, 0, 0, 0) : 0;
    transaction->oldGlow = glow
        ? eagle_main_msg(proc, glow, "retain", 0, 0, 0, 0) : 0;
    if ((outline && !transaction->oldOutline) || (glow && !transaction->oldGlow) ||
        !proc.healthy || proc.lastCallTimedOut) return false;
    transaction->active = true;
    return true;
}

static bool eagle_aura_solid_dock_matches(RemoteCall *proc, uint64_t view,
                                          uint64_t dock, NSInteger tag) {
    bool parentRead = false, tagRead = false;
    uint64_t parent = eagle_main_read(proc, view, "superview", 0, 0, 0, 0, &parentRead);
    uint64_t actualTag = eagle_main_read(proc, view, "tag", 0, 0, 0, 0, &tagRead);
    return parentRead && tagRead && parent == dock && actualTag == (uint64_t)tag &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_aura_solid_dock_promote(EagleAuraSolidDockTransaction *transaction) {
    RemoteCall *proc = transaction->proc;
    bool ready = transaction->outline && transaction->glow;
    transaction->promotionStarted = ready;
    if (ready && transaction->oldOutline) ready = eagle_main_send(proc, transaction->oldOutline,
        "setTag:", kEagleDockAuraRollbackTag, 0, 0, 0);
    if (ready && transaction->oldGlow) ready = eagle_main_send(proc, transaction->oldGlow,
        "setTag:", kEagleDockAuraGlowRollbackTag, 0, 0, 0);
    ready = ready && eagle_main_send(proc, transaction->outline, "setTag:", kEagleDockAuraTag, 0, 0, 0) &&
        eagle_main_send(proc, transaction->glow, "setTag:", kEagleDockAuraGlowTag, 0, 0, 0) &&
        eagle_aura_solid_dock_matches(proc, transaction->outline, transaction->dock, kEagleDockAuraTag) &&
        eagle_aura_solid_dock_matches(proc, transaction->glow, transaction->dock, kEagleDockAuraGlowTag);
    uint64_t oldViews[] = { transaction->oldOutline, transaction->oldGlow };
    for (size_t index = 0; index < 2 && ready; index++) {
        if (!oldViews[index]) continue;
        transaction->oldDetachAttempted = true;
        bool parentRead = false;
        ready = eagle_main_send(proc, oldViews[index], "removeFromSuperview", 0, 0, 0, 0);
        uint64_t parent = ready ? eagle_main_read(proc, oldViews[index], "superview", 0, 0, 0, 0, &parentRead) : 1;
        ready = ready && parentRead && parent == 0;
    }
    transaction->committed = ready && proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace("dock.full.commit", "verified=%d previous=%d,%d",
        transaction->committed, transaction->oldOutline != 0, transaction->oldGlow != 0);
    return transaction->committed;
}

static bool eagle_aura_solid_dock_animation(RemoteCall *proc, uint64_t animation,
                                            const char *expectedPath) {
    if (!animation) return false;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, expectedPath) : 0
    };
    EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "linear") : 0
    };
    uint64_t values = eagle_cached_safe_remote_msg(proc, animation, "values", 0, 0, 0, 0);
    uint64_t count = values ? eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0) : 0;
    uint64_t path = eagle_cached_safe_remote_msg(proc, animation, "keyPath", 0, 0, 0, 0);
    uint64_t calculation = eagle_cached_safe_remote_msg(proc, animation, "calculationMode", 0, 0, 0, 0);
    double duration = 0;
    float repeatCount = 0;
    return count == 9 && path && calculation &&
        eagle_cached_safe_remote_msg(proc, path, "isEqual:", owned27 ? pathOwner.object : eagle_cached_NSString(proc, expectedPath), 0, 0, 0) &&
        eagle_cached_safe_remote_msg(proc, calculation, "isEqual:", owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "linear"), 0, 0, 0) &&
        eagle_main_get_struct(proc, animation, "duration", &duration, sizeof(duration)) &&
        fabs(duration - 4.8) <= 0.0001 &&
        eagle_main_get_struct(proc, animation, "repeatCount", &repeatCount, sizeof(repeatCount)) &&
        repeatCount == 999999 && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_aura_solid_dock_rainbow(RemoteCall *proc, uint64_t outlineLayer, uint64_t glowLayer) {
    if (UIAccessibilityIsReduceMotionEnabled()) return proc.healthy && !proc.lastCallTimedOut;
    // Dock's device-proven named UIColor constructor avoids the float color
    // initializer. Keep Rainbow 4/Island unchanged. One immutable palette and
    // three configured animations are shared across the two owned layers.
    static const int palette[][3] = {
        {255,59,48}, {255,149,0}, {255,214,10}, {48,209,88},
        {50,215,255}, {10,132,255}, {191,90,242}, {255,59,48},
    };
    bool owned27 = rc_runtime_ios_major_version() == 27;
    uint64_t allocation = owned27 ? eagle_cached_safe_remote_msg(proc,
        eagle_cached_class(proc, "NSMutableArray"), "alloc", 0, 0, 0, 0) : 0;
    uint64_t values = owned27 ? (allocation ? eagle_cached_safe_remote_msg(proc, allocation, "initWithCapacity:", 9, 0, 0, 0) : 0)
        : eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "NSMutableArray"), "arrayWithCapacity:", 9, 0, 0, 0);
    EagleRemoteRetainScope valuesOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? values : 0
    };
    if (!values) return false;
    uint64_t colors[7] = {0};
    for (size_t index = 0; index < 7; index++) {
        uint64_t color = eagle_dock_palette_color(proc, palette[index][0], palette[index][1], palette[index][2]);
        colors[index] = color ? eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0) : 0;
        if (!colors[index]) return false;
    }
    for (size_t index = 0; index < 9; index++) {
        eagle_cached_safe_remote_msg(proc, values, "addObject:", colors[index < 7 ? index : 0], 0, 0, 0);
    }
    const char *paths[] = { "borderColor", "shadowColor", "backgroundColor" };
    const char *keys[] = { "eagle.aura.rainbow.border", "eagle.aura.rainbow.shadow", "eagle.aura.rainbow.background" };
    EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "linear") : 0
    };
    if (owned27 && !calculationOwner.object) return false;
    bool ready = proc.healthy && !proc.lastCallTimedOut;
    for (size_t index = 0; index < 3 && ready; index++) {
        EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, paths[index]) : 0
        };
        EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, keys[index]) : 0
        };
        uint64_t animationAllocation = owned27 ? eagle_cached_safe_remote_msg(proc,
            eagle_cached_class(proc, "CAKeyframeAnimation"), "alloc", 0, 0, 0, 0) : 0;
        uint64_t animation = owned27 ? (animationAllocation ? eagle_cached_safe_remote_msg(proc, animationAllocation, "init", 0, 0, 0, 0) : 0)
            : eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "CAKeyframeAnimation"),
                "animationWithKeyPath:", eagle_cached_NSString(proc, paths[index]), 0, 0, 0);
        EagleRemoteRetainScope animationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? animation : 0
        };
        if (!animation) return false;
        if (owned27) {
            if (!pathOwner.object || !keyOwner.object) return false;
            remote_msg(proc, animation, eagle_cached_sel(proc, "setKeyPath:"), pathOwner.object, 0, 0, 0);
        }
        eagle_cached_safe_remote_msg(proc, animation, "setValues:", values, 0, 0, 0);
        eagle_cached_safe_remote_msg(proc, animation, "setCalculationMode:", owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "linear"), 0, 0, 0);
        ready = eagle_set_remote_decimal_value(proc, animation, "duration", "4.8") &&
            eagle_set_remote_decimal_value(proc, animation, "repeatCount", "999999") &&
            eagle_main_send(proc, outlineLayer, "addAnimation:forKey:", animation,
                owned27 ? keyOwner.object : eagle_cached_NSString(proc, keys[index]), 0, 0);
        if (ready && index < 2) ready = eagle_main_send(proc, glowLayer, "addAnimation:forKey:",
            animation, owned27 ? keyOwner.object : eagle_cached_NSString(proc, keys[index]), 0, 0);
    }
    for (size_t attempt = 0; ready && attempt < 2; attempt++) {
        if (attempt) usleep(40 * 1000);
        bool verified = true;
        for (size_t index = 0; index < 3 && verified; index++) {
            bool outlineRead = false, glowRead = false;
            EagleRemoteRetainScope keyOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, keys[index]) : 0
            };
            uint64_t key = owned27 ? keyOwner.object : eagle_cached_NSString(proc, keys[index]);
            if (owned27 && !key) return false;
            uint64_t outlineAnimation = eagle_main_read(proc, outlineLayer, "animationForKey:",
                key, 0, 0, 0, &outlineRead);
            uint64_t glowAnimation = index < 2 ? eagle_main_read(proc, glowLayer, "animationForKey:",
                key, 0, 0, 0, &glowRead) : 1;
            verified = outlineRead && eagle_aura_solid_dock_animation(proc, outlineAnimation, paths[index]) &&
                (index == 2 || (glowRead && eagle_aura_solid_dock_animation(proc, glowAnimation, paths[index])));
        }
        if (verified) return true;
    }
    return false;
}

static bool eagle_prepare_dock_signature_contents(RemoteCall *proc, EagleSignatureContents *prepared,
                                                   EagleAuraDockMaterial material) {
    if (!proc || !prepared || !material.verified || !proc.healthy || proc.lastCallTimedOut) return false;
    prepared->proc = proc;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    prepared->reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    EagleRemoteRetainScope continuousOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "continuous") : 0
    };
    EagleRemoteRetainScope circularOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "circular") : 0
    };
    bool continuous = material.cornerCurve && eagle_remote_objects_equal(proc, material.cornerCurve,
        owned27 ? continuousOwner.object : eagle_cached_NSString(proc, "continuous"));
    if (material.cornerCurve && !continuous && !eagle_remote_objects_equal(proc, material.cornerCurve,
            owned27 ? circularOwner.object : eagle_cached_NSString(proc, "circular"))) return false;
    NSArray<UIImage *> *frames = EagleDockSignatureFrames(material.geometry.frame.size,
        material.geometry.cornerRadius, continuous);
    if (frames.count != EagleDockSignatureFrameCount) return false;
    uint64_t color = eagle_main_msg(proc, eagle_cached_class(proc, "UIColor"), "blackColor", 0, 0, 0, 0);
    prepared->shadowOwner = color ? eagle_cached_safe_remote_msg(proc, color, "retain", 0, 0, 0, 0) : 0;
    prepared->shadowColor = prepared->shadowOwner
        ? eagle_main_msg(proc, prepared->shadowOwner, "CGColor", 0, 0, 0, 0) : 0;
    uint64_t allocation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "NSMutableArray"), "alloc", 0, 0, 0, 0);
    int count = prepared->reduceMotion ? 1 : EagleDockSignatureFrameCount;
    prepared->values = allocation ? eagle_cached_safe_remote_msg(proc, allocation, "initWithCapacity:",
        prepared->reduceMotion ? 1 : EagleDockSignatureValueCount, 0, 0, 0) : 0;
    if (!prepared->values || !prepared->shadowColor) return false;
    size_t width = CGImageGetWidth(frames.firstObject.CGImage), height = CGImageGetHeight(frames.firstObject.CGImage);
    if (!width || !height || width > SIZE_MAX / height / 4 / (EagleDockSignatureFrameCount + 1) ||
        width * height * 4 * (EagleDockSignatureFrameCount + 1) > EAGLE_DOCK_SIGNATURE_DECODED_LIMIT) return false;
    for (int index = 0; index < count; index++) {
        @autoreleasepool {
            UIImage *frame = frames[(NSUInteger)index];
            if (!frame.CGImage || CGImageGetWidth(frame.CGImage) != width || CGImageGetHeight(frame.CGImage) != height) return false;
            uint64_t image = eagle_build_remote_image(proc, UIImagePNGRepresentation(frame), "aura-dock-eagle-orbit");
            uint64_t cg = image ? remote_msg(proc, image, eagle_cached_sel(proc, "CGImage"), 0, 0, 0, 0) : 0;
            if (cg) eagle_cached_safe_remote_msg(proc, prepared->values, "addObject:", cg, 0, 0, 0);
            if (image && proc.healthy && !proc.lastCallTimedOut)
                remote_msg(proc, image, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
            if (!cg || !proc.healthy || proc.lastCallTimedOut) return false;
        }
    }
    prepared->first = eagle_cached_safe_remote_msg(proc, prepared->values, "objectAtIndex:", 0, 0, 0, 0);
    if (!prepared->first) return false;
    if (!prepared->reduceMotion) {
        eagle_cached_safe_remote_msg(proc, prepared->values, "addObject:", prepared->first, 0, 0, 0);
        EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "contents") : 0
        };
        EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
        };
        if (owned27) {
            uint64_t allocation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "CAKeyframeAnimation"), "alloc", 0, 0, 0, 0);
            prepared->animation = allocation ? eagle_cached_safe_remote_msg(proc, allocation, "init", 0, 0, 0, 0) : 0;
            prepared->key = eagle_dock_gallery_owned_string(proc, "eagle.dockAura.signature.contents");
            if (!pathOwner.object || !calculationOwner.object || !prepared->animation || !prepared->key) return false;
            remote_msg(proc, prepared->animation, eagle_cached_sel(proc, "setKeyPath:"), pathOwner.object, 0, 0, 0);
        } else {
            uint64_t animation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "CAKeyframeAnimation"),
                "animationWithKeyPath:", eagle_cached_NSString(proc, "contents"), 0, 0, 0);
            prepared->animation = animation ? eagle_cached_safe_remote_msg(proc, animation, "retain", 0, 0, 0, 0) : 0;
            uint64_t key = eagle_cached_NSString(proc, "eagle.dockAura.signature.contents");
            prepared->key = key ? eagle_cached_safe_remote_msg(proc, key, "retain", 0, 0, 0, 0) : 0;
        }
        if (!prepared->animation || !prepared->key) return false;
        uint64_t timesAllocation = eagle_cached_safe_remote_msg(proc, eagle_cached_class(proc, "NSMutableArray"), "alloc", 0, 0, 0, 0);
        uint64_t times = timesAllocation ? eagle_cached_safe_remote_msg(proc, timesAllocation, "initWithCapacity:", EagleDockSignatureValueCount, 0, 0, 0) : 0;
        if (!times) return false;
        @try {
        for (NSUInteger index = 0; index < EagleDockSignatureValueCount; index++) {
            char value[40] = {0}; snprintf(value, sizeof(value), "%.12f", (double)index / (double)EagleDockSignatureFrameCount);
            uint64_t time = owned27 ? eagle_aura_owned_decimal(proc, value) : eagle_remote_decimal(proc, value);
            EagleRemoteRetainScope timeOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc, .object = owned27 ? time : 0
            };
            if (!time) return false;
            eagle_cached_safe_remote_msg(proc, times, "addObject:", time, 0, 0, 0);
        }
        eagle_cached_safe_remote_msg(proc, prepared->animation, "setValues:", prepared->values, 0, 0, 0);
        eagle_cached_safe_remote_msg(proc, prepared->animation, "setKeyTimes:", times, 0, 0, 0);
        eagle_cached_safe_remote_msg(proc, prepared->animation, "setCalculationMode:",
            owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "discrete"), 0, 0, 0);
        if (!eagle_set_remote_decimal_value(proc, prepared->animation, "duration", "2.4") ||
            !eagle_set_remote_decimal_value(proc, prepared->animation, "repeatCount", "999999")) return false;
        } @finally {
            if (proc.healthy && !proc.lastCallTimedOut) RemoteArbCall(proc, objc_release, times);
        }
    }
    uint64_t actualCount = eagle_cached_safe_remote_msg(proc, prepared->values, "count", 0, 0, 0, 0);
    prepared->ready = actualCount == (prepared->reduceMotion ? 1 : EagleDockSignatureValueCount) && proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace("dock.signature.prepare", "verified=%d frames=%llu pixelSize=%zux%zu curve=%s decodedLimit=33554432",
        prepared->ready, actualCount, width, height, continuous ? "continuous" : "circular");
    return prepared->ready;
}

static bool eagle_verify_dock_signature_contents(RemoteCall *proc, uint64_t layer, const EagleSignatureContents *prepared) {
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope pathOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "contents") : 0
    };
    EagleRemoteRetainScope calculationOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "discrete") : 0
    };
    bool read = false;
    uint64_t animation = eagle_main_read(proc, layer, "animationForKey:", prepared->key, 0, 0, 0, &read);
    uint64_t values = animation ? eagle_cached_safe_remote_msg(proc, animation, "values", 0, 0, 0, 0) : 0;
    uint64_t count = values ? eagle_cached_safe_remote_msg(proc, values, "count", 0, 0, 0, 0) : 0;
    uint64_t times = animation ? eagle_cached_safe_remote_msg(proc, animation, "keyTimes", 0, 0, 0, 0) : 0;
    uint64_t timesCount = times ? eagle_cached_safe_remote_msg(proc, times, "count", 0, 0, 0, 0) : 0;
    uint64_t path = animation ? eagle_cached_safe_remote_msg(proc, animation, "keyPath", 0, 0, 0, 0) : 0;
    uint64_t calculation = animation ? eagle_cached_safe_remote_msg(proc, animation, "calculationMode", 0, 0, 0, 0) : 0;
    uint64_t last = count == EagleDockSignatureValueCount
        ? eagle_cached_safe_remote_msg(proc, values, "objectAtIndex:", EagleDockSignatureFrameCount, 0, 0, 0) : 0;
    double duration = 0;
    float repeatCount = 0;
    return read && animation && count == EagleDockSignatureValueCount && timesCount == EagleDockSignatureValueCount &&
        last == prepared->first && path && calculation &&
        eagle_cached_safe_remote_msg(proc, path, "isEqual:", owned27 ? pathOwner.object : eagle_cached_NSString(proc, "contents"), 0, 0, 0) &&
        eagle_cached_safe_remote_msg(proc, calculation, "isEqual:", owned27 ? calculationOwner.object : eagle_cached_NSString(proc, "discrete"), 0, 0, 0) &&
        eagle_main_get_struct(proc, animation, "duration", &duration, sizeof(duration)) && fabs(duration - 2.4) < .000001 &&
        eagle_main_get_struct(proc, animation, "repeatCount", &repeatCount, sizeof(repeatCount)) && repeatCount == 999999 &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_start_dock_signature_contents(RemoteCall *proc, uint64_t view, uint64_t layer, const EagleSignatureContents *prepared) {
    if (!prepared || !prepared->ready || !view || !layer || prepared->proc != proc) return false;
    bool read = false;
    bool owned27 = rc_runtime_ios_major_version() == 27;
    EagleRemoteRetainScope gravityOwner __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
        .proc = proc, .object = owned27 ? eagle_dock_gallery_owned_string(proc, "resize") : 0
    };
    bool ready = (!owned27 || gravityOwner.object) && eagle_main_msg(proc, view, "window", 0, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setContents:", prepared->first, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setContentsGravity:", owned27 ? gravityOwner.object : eagle_cached_NSString(proc, "resize"), 0, 0, 0);
    uint64_t poster = ready ? eagle_main_read(proc, layer, "contents", 0, 0, 0, 0, &read) : 0;
    ready = ready && read && poster == prepared->first;
    if (ready && !prepared->reduceMotion) {
        ready = eagle_main_send(proc, layer, "addAnimation:forKey:", prepared->animation, prepared->key, 0, 0) &&
            eagle_verify_dock_signature_contents(proc, layer, prepared);
        if (ready) { usleep(60 * 1000); ready = eagle_verify_dock_signature_contents(proc, layer, prepared); }
    }
    eagle_aura_trace("dock.signature.motion", "verified=%d reduceMotion=%d values=49 interval=checked", ready, prepared->reduceMotion);
    return ready && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_style_dock_signature_shadow(RemoteCall *proc, uint64_t layer, uint64_t glowLayer,
                                               const EagleSignatureContents *prepared) {
    if (!prepared || !prepared->ready || !prepared->shadowColor) return false;
    double opacity = eagle_aura_shadow_opacity(0, EAGLE_DOCK_SIGNATURE_SHADOW_OPACITY);
    char text[32] = {0}; snprintf(text, sizeof(text), "%.6f", opacity);
    bool ready = eagle_main_send(proc, layer, "setShadowColor:", prepared->shadowColor, 0, 0, 0) &&
        eagle_dock_set_decimal(proc, layer, "shadowRadius", "14") &&
        eagle_dock_set_decimal(proc, layer, "shadowOpacity", text) &&
        eagle_dock_set_decimal(proc, glowLayer, "borderWidth", "0") &&
        eagle_dock_set_decimal(proc, glowLayer, "shadowOpacity", "0");
    bool read = false;
    uint64_t color = ready ? eagle_main_read(proc, layer, "shadowColor", 0, 0, 0, 0, &read) : 0;
    float actualOpacity = -1;
    return ready && read && color == prepared->shadowColor &&
        eagle_main_get_struct(proc, layer, "shadowOpacity", &actualOpacity, sizeof(actualOpacity)) &&
        fabs(actualOpacity - opacity) < .00001 && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_aura_prepare_solid_dock(RemoteCall *proc, uint64_t dock,
                                          uint64_t outline, uint64_t glow,
                                          uint64_t fullColor, int mode,
                                          EagleAuraDockMaterial material,
                                          CGRect frame, CGFloat radius,
                                          const EagleSignatureContents *signatureContents,
                                          uint64_t knownOutlineLayer,
                                          uint64_t knownGlowLayer) {
    uint64_t outlineLayer = knownOutlineLayer ? knownOutlineLayer :
        (outline ? eagle_main_msg(proc, outline, "layer", 0, 0, 0, 0) : 0);
    uint64_t glowLayer = knownGlowLayer ? knownGlowLayer :
        (glow ? eagle_main_msg(proc, glow, "layer", 0, 0, 0, 0) : 0);
    bool stagingBehindIcons = rc_runtime_ios_major_version() == 27;
    bool styled = outlineLayer && glowLayer &&
        (mode != EagleDockAuraSignature || eagle_main_send(proc, outline, "setHidden:", 1, 0, 0, 0)) &&
        (mode != EagleDockAuraSignature || eagle_style_dock_signature_shadow(proc, outlineLayer, glowLayer, signatureContents)) &&
        eagle_dock_set_decimal(proc, outlineLayer, "borderWidth", "0") &&
        (stagingBehindIcons
            ? (!material.cornerCurve ||
               (eagle_main_send(proc, glowLayer, "setCornerCurve:", material.cornerCurve, 0, 0, 0) &&
                eagle_main_send(proc, outlineLayer, "setCornerCurve:", material.cornerCurve, 0, 0, 0)))
            : (eagle_aura_solid_dock_position(proc, dock, glow, material) &&
               eagle_aura_solid_dock_position(proc, dock, outline, material))) &&
        eagle_main_send(proc, outline, "setBackgroundColor:", fullColor, 0, 0, 0);
    bool bodyRead = false;
    uint64_t body = styled ? eagle_main_read(proc, outline, "backgroundColor", 0, 0, 0, 0, &bodyRead) : 0;
    CGRect actualFrame = CGRectZero;
    CGFloat actualRadius = 0;
    bool shapeReady = styled && bodyRead && eagle_remote_objects_equal(proc, body, fullColor) &&
        eagle_main_get_struct(proc, outline, "frame", &actualFrame, sizeof(actualFrame)) &&
        CGRectEqualToRect(actualFrame, frame) &&
        eagle_main_get_struct(proc, outlineLayer, "cornerRadius", &actualRadius, sizeof(actualRadius)) &&
        fabs(actualRadius - radius) <= 0.0001;
    if (shapeReady && material.cornerCurve) {
        uint64_t actualCurve = eagle_main_msg(proc, outlineLayer, "cornerCurve", 0, 0, 0, 0);
        shapeReady = eagle_remote_objects_equal(proc, actualCurve, material.cornerCurve);
    }
    bool motionReady = shapeReady && (mode != EagleDockAuraSolidRainbow ||
        eagle_aura_solid_dock_rainbow(proc, outlineLayer, glowLayer));
    if (motionReady && mode == EagleDockAuraSignature) motionReady =
        eagle_start_dock_signature_contents(proc, outline, outlineLayer, signatureContents);
    if (motionReady && mode == EagleDockAuraSignature) {
        bool hiddenRead = false;
        motionReady = eagle_main_send(proc, outline, "setHidden:", 0, 0, 0, 0);
        uint64_t hidden = motionReady ? eagle_main_read(proc, outline, "isHidden", 0, 0, 0, 0, &hiddenRead) : 1;
        motionReady = motionReady && hiddenRead && hidden == 0;
    }
    eagle_aura_trace("dock.full.verify", "mode=%d shape=%d motion=%d opaque=1 reduceMotion=%d",
        mode, shapeReady, motionReady, UIAccessibilityIsReduceMotionEnabled());
    return motionReady && proc.healthy && !proc.lastCallTimedOut;
}

// Dock-only copy of the pre-Display-Zoom overlay path. Keeping it separate
// prevents later Island geometry or animation work from changing this known
// working renderer again.
static bool eagle_aura_install_working_dock_overlay(
    RemoteCall *proc,
    uint64_t dock,
    NSInteger tag,
    CGRect frame,
    uint64_t fullColor,
    uint64_t tintColor,
    int mode,
    const char *cornerRadius,
    const char *borderWidth,
    const char *shadowRadius,
    bool allowsTint,
    const char *surfaceName
) {
    bool solidFill = eagle_aura_is_solid_dock_mode(mode);
    if (!proc || !dock || !fullColor || mode < 1 || (mode > 3 && !solidFill) ||
        !proc.healthy || proc.lastCallTimedOut) return false;
    if (!eagle_aura_remove_dock_overlay(proc, dock, tag) ||
        !proc.healthy || proc.lastCallTimedOut) return false;

    uint64_t viewClass = eagle_cached_class(proc, "UIView");
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    eagle_aura_trace(
        "dock.call",
        "operation=view.new surface=%s receiver=0x%llx selector=0x%llx phase=before-msgsend",
        surfaceName,
        viewClass,
        eagle_cached_sel(proc, "new")
    );
    uint64_t view = eagle_main_msg(
        proc, viewClass, "new", 0, 0, 0, 0);
    eagle_aura_trace(
        "dock.call",
        "operation=view.new surface=%s result=0x%llx healthy=%d timeout=%d phase=after-msgsend",
        surfaceName,
        view,
        proc.healthy,
        proc.lastCallTimedOut
    );
    if (!view || !proc.healthy || proc.lastCallTimedOut) return false;

    eagle_aura_trace(
        "dock.call",
        "operation=color.clear surface=%s receiver=0x%llx selector=0x%llx phase=before-msgsend",
        surfaceName,
        colorClass,
        eagle_cached_sel(proc, "clearColor")
    );
    uint64_t clearColor = eagle_main_msg(
        proc, colorClass, "clearColor", 0, 0, 0, 0);
    bool frameSet = clearColor && eagle_main_set_rect(
        proc, view, "setFrame:", frame);
    if (!clearColor || !frameSet || !proc.healthy || proc.lastCallTimedOut) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, view);
        }
        eagle_aura_trace(
            "dock.overlay.create", "surface=%s result=failed", surfaceName);
        return false;
    }

    eagle_main_send(proc, view, "setTag:", (uint64_t)tag, 0, 0, 0);
    eagle_main_send(
        proc, view, "setUserInteractionEnabled:", 0, 0, 0, 0);
    eagle_main_send(
        proc, view, "setAccessibilityElementsHidden:", 1, 0, 0, 0);
    eagle_main_send(proc, view, "setClipsToBounds:", 0, 0, 0, 0);
    eagle_main_send(
        proc,
        view,
        "setBackgroundColor:",
        allowsTint && mode == 3 && tintColor ? tintColor : clearColor,
        0,
        0,
        0
    );

    uint64_t layer = eagle_main_msg(proc, view, "layer", 0, 0, 0, 0);
    eagle_aura_trace(
        "dock.call",
        "operation=color.CGColor surface=%s receiver=0x%llx selector=0x%llx phase=before-msgsend",
        surfaceName,
        fullColor,
        eagle_cached_sel(proc, "CGColor")
    );
    uint64_t cgColor = eagle_main_msg(
        proc, fullColor, "CGColor", 0, 0, 0, 0);
    if (!layer || !cgColor || !proc.healthy || proc.lastCallTimedOut) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, view);
        }
        eagle_aura_trace(
            "dock.overlay.layer", "surface=%s result=failed", surfaceName);
        return false;
    }

    char workingShadowOpacity[32] = {0};
    snprintf(workingShadowOpacity, sizeof(workingShadowOpacity), "%.4f", (double)eagle_aura_shadow_opacity(0, 1.0));
    bool styled =
        eagle_main_send(proc, layer, "setBorderColor:", cgColor, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setShadowColor:", cgColor, 0, 0, 0) &&
        eagle_main_send(proc, layer, "setMasksToBounds:", 0, 0, 0, 0) &&
        eagle_main_set_size(proc, layer, "setShadowOffset:", CGSizeZero) &&
        eagle_dock_set_decimal(proc, layer, "cornerRadius", cornerRadius) &&
        eagle_dock_set_decimal(proc, layer, "borderWidth", borderWidth) &&
        eagle_dock_set_decimal(proc, layer, "shadowRadius", shadowRadius) &&
        eagle_dock_set_decimal(proc, layer, "shadowOpacity", workingShadowOpacity) &&
        eagle_dock_set_decimal(proc, layer, "zPosition", "2200");
    if (!styled || !proc.healthy || proc.lastCallTimedOut ||
        !eagle_main_send(proc, dock, "addSubview:", view, 0, 0, 0) ||
        !eagle_main_send(
            proc, dock, "bringSubviewToFront:", view, 0, 0, 0)) {
        if (proc.healthy && !proc.lastCallTimedOut) {
            eagle_main_send(
                proc, view, "removeFromSuperview", 0, 0, 0, 0);
            RemoteArbCall(proc, objc_release, view);
        }
        return false;
    }
    // Attach first, then add Pulse. Detached Core Animation layers can return
    // no animation even though the call itself succeeded, which previously
    // let Aura Studio report Pulse as applied with no visible movement.
    if (mode == 2) eagle_add_island_pulse(proc, layer);

    uint64_t verified = 0;
    for (int attempt = 0; attempt < 12 && !verified; attempt++) {
        if (attempt) usleep(50 * 1000);
        eagle_aura_trace(
            "dock.call",
            "operation=verify.lookup surface=%s receiver=0x%llx selector=0x%llx tag=0x%lx attempt=%d phase=before-msgsend",
            surfaceName,
            dock,
            eagle_cached_sel(proc, "viewWithTag:"),
            (unsigned long)tag,
            attempt
        );
        verified = eagle_main_msg(
            proc, dock, "viewWithTag:", (uint64_t)tag, 0, 0, 0);
        if (!proc.healthy || proc.lastCallTimedOut) break;
    }
    uint64_t superview = verified
        ? eagle_main_msg(proc, verified, "superview", 0, 0, 0, 0)
        : 0;
    uint64_t verifiedLayer = verified
        ? eagle_main_msg(proc, verified, "layer", 0, 0, 0, 0)
        : 0;
    uint64_t verifiedBorder = verifiedLayer
        ? eagle_main_msg(proc, verifiedLayer, "borderColor", 0, 0, 0, 0)
        : 0;
    bool pulseReady = mode != 2;
    if (mode == 2 && verifiedLayer) {
        for (int attempt = 0; attempt < 2 && !pulseReady; attempt++) {
            if (attempt) usleep(40 * 1000);
            pulseReady = eagle_verify_island_pulse(proc, verifiedLayer);
        }
    }
    float actualWorkingShadow = -1;
    bool workingShadowReady = verifiedLayer &&
        eagle_main_get_struct(proc, verifiedLayer, "shadowOpacity", &actualWorkingShadow, sizeof(actualWorkingShadow)) &&
        isfinite(actualWorkingShadow) && fabsf(actualWorkingShadow - (float)eagle_aura_shadow_opacity(0, 1.0)) <= 0.0001f;
    bool installed = verified && superview == dock && verifiedBorder && workingShadowReady &&
        pulseReady &&
        proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.budgetExceeded;
    if (!installed && proc.healthy && !proc.lastCallTimedOut) {
        eagle_main_send(
            proc, view, "removeFromSuperview", 0, 0, 0, 0);
    }
    if (proc.healthy && !proc.lastCallTimedOut) {
        RemoteArbCall(proc, objc_release, view);
    }
    eagle_aura_trace(
        "dock.overlay.verify",
        "surface=%s installed=%d pulse=%d view=0x%llx layer=0x%llx border=0x%llx frame=%.1f,%.1f,%.1f,%.1f",
        surfaceName,
        installed,
        pulseReady,
        verified,
        verifiedLayer,
        verifiedBorder,
        frame.origin.x,
        frame.origin.y,
        frame.size.width,
        frame.size.height
    );
    return installed;
}

static bool eagle_aura_install_dock(RemoteCall *proc,
                                    uint64_t dock,
                                    uint64_t fullColor,
                                    uint64_t tintColor,
                                    int mode,
                                    bool *rainbowReadyOut,
                                    int red, int green, int blue,
                                    int *resultOut) {
    if (resultOut) *resultOut = mode == 0 ? -24 : -21;
    if (rainbowReadyOut) *rainbowReadyOut = true;
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return false;
    if (mode == 0) {
        bool restored = eagle_aura_restore_all_dock_overlays(proc, dock);
        if (resultOut) *resultOut = restored ? 0 : -24;
        return restored;
    }
    // Rainbow was never device-proven for Dock. A stale persisted value is
    // rendered as the known static Glow and can no longer enter its animation
    // path; Dynamic Island retains the current Rainbow implementation.
    bool galleryMode = eagle_is_dock_gallery_mode(mode);
    bool solidFill = eagle_aura_is_solid_dock_mode(mode);
    if (solidFill && !eagle_aura_solid_dock_has_clean_tags(proc, dock, resultOut)) return false;
    EagleAuraDockMaterial material = (!galleryMode && mode != 0)
        ? eagle_aura_dock_material(proc, dock) : (EagleAuraDockMaterial){0};
    EagleSignatureContents signatureContents
        __attribute__((cleanup(eagle_signature_contents_leave))) = { .proc = proc };
    EagleAuraSolidDockTransaction transaction
        __attribute__((cleanup(eagle_aura_solid_dock_leave))) = {
            .proc = proc, .dock = dock, .material = material, .resultOut = resultOut
        };
    // New filled styles require a measured material. Reject before removing
    // any existing Eagle overlay when the point release hides that geometry.
    if (solidFill && !material.verified) {
        if (resultOut) *resultOut = -20;
        return false;
    }
    if (mode == EagleDockAuraSignature && !eagle_prepare_dock_signature_contents(proc, &signatureContents, material)) {
        if (resultOut) *resultOut = proc.healthy && !proc.lastCallTimedOut ? -21 : -24;
        return false;
    }
    if (solidFill && !eagle_aura_solid_dock_capture(&transaction)) return false;
    NSInteger outlineTag = solidFill ? kEagleDockAuraStagingTag : kEagleDockAuraTag;
    NSInteger glowTag = solidFill ? kEagleDockAuraGlowStagingTag : kEagleDockAuraGlowTag;
    int staticMode = (mode == 4 || galleryMode || solidFill) ? 1 : mode;
    eagle_aura_trace(
        "dock.working.begin",
        "mode=%d effectiveMode=%d gallery=%d engine=f33bd8a zoomScaling=disabled rainbow=disabled",
        mode,
        staticMode,
        galleryMode
    );

    bool outlineRemoved = solidFill || eagle_aura_remove_dock_overlay(
        proc, dock, kEagleDockAuraTag);
    bool glowRemoved = solidFill || eagle_aura_remove_dock_overlay(
        proc, dock, kEagleDockAuraGlowTag);
    if (!solidFill) eagle_aura_reset_working_dock_layer(proc, dock);
    if (!outlineRemoved || !glowRemoved || !proc.healthy ||
        proc.lastCallTimedOut) return false;
    if (staticMode == 0 || !fullColor) {
        eagle_aura_trace(
            "dock.restore", "result=1 renderer=f33bd8a-main");
        return true;
    }

    // Deliberately use the current logical screen width with unscaled
    // constants. iPhone 14 Pro/Max uses a slightly tighter inset because its
    // live Dock material is narrower than the later calibration device.
    EagleDisplayGeometry display = eagle_display_geometry();
    CGFloat screenWidth = display.logicalBounds.size.width;
    bool firstGenerationIsland = eagle_aura_uses_iphone14_pro_geometry();
    // All Gallery styles preserve the approved stock Dock footprint.
    // Bubblegum also keeps its original one-pixel optical x correction.
    bool bubblegumCalibration = galleryMode &&
        (mode == EagleDockGalleryBubblegum ||
         (mode == EagleDockGalleryRemote &&
          eagle_remote_dock_is_bubblegum()));
    CGFloat outlineInset;
    CGFloat glowInset;
    CGFloat outlineY;
    CGFloat glowY;
    CGFloat outlineHeight;
    CGFloat glowHeight;
    if (bubblegumCalibration) {
        // Match the measured stock footprint. The fractional values preserve
        // the exact 307-pixel height and one-pixel optical x correction at
        // the iPhone 16 Pro's @3x scale.
        outlineInset = 15.0;
        glowInset = 19.0;
        // Move the calibrated artwork and its light down exactly one point.
        // Preserve the footprint, horizontal alignment and corner radius.
        outlineY = -3.0;
        glowY = 4.333333;
        outlineHeight = 102.333333;
        glowHeight = 88.0;
    } else if (galleryMode) {
        outlineInset = 15.0;
        glowInset = 19.0;
        outlineY = -3.0;
        glowY = 4.333333;
        outlineHeight = 102.333333;
        glowHeight = 88.0;
    } else {
        outlineInset = firstGenerationIsland ? 18.0 : 15.0;
        glowInset = firstGenerationIsland ? 24.0 : 22.0;
        outlineY = firstGenerationIsland ? 3.0 : 1.0;
        glowY = firstGenerationIsland ? 10.0 : 8.0;
        outlineHeight = firstGenerationIsland ? 90.0 : 94.0;
        glowHeight = firstGenerationIsland ? 76.0 : 80.0;
    }
    CGFloat outlineWidth = screenWidth - (outlineInset * 2.0);
    CGFloat glowWidth = screenWidth - (glowInset * 2.0);
    if (!material.verified && (outlineWidth < 250.0 || outlineWidth > 570.0 ||
        glowWidth < 230.0 || glowWidth > 560.0)) {
        eagle_aura_trace(
            "dock.geometry",
            "valid=0 logicalWidth=%.1f outlineWidth=%.1f glowWidth=%.1f",
            screenWidth,
            outlineWidth,
            glowWidth
        );
        return false;
    }
    CGFloat outlineX = outlineInset -
        (bubblegumCalibration ? 0.333333 : 0.0);
    CGRect outlineFrame = CGRectMake(
        outlineX, outlineY, outlineWidth, outlineHeight);
    CGRect glowFrame = CGRectMake(
        glowInset, glowY, glowWidth, glowHeight);
    CGFloat outlineRadius = firstGenerationIsland ? 32.0 : 33.0;
    CGFloat glowRadius = firstGenerationIsland ? 27.0 : 28.0;
    if (!galleryMode && material.verified) {
        outlineFrame = material.geometry.frame;
        outlineRadius = material.geometry.cornerRadius;
        glowFrame = CGRectInset(outlineFrame, 7.0, 7.0);
        glowRadius = MAX(0, outlineRadius - 7.0);
    }
    outlineFrame = eagle_gallery_position_rect(outlineFrame, 0);
    if (galleryMode) {
        glowFrame = CGRectInset(outlineFrame, -EAGLE_DOCK_GLOW_PADDING, -EAGLE_DOCK_GLOW_PADDING);
    } else {
        glowFrame = eagle_gallery_position_rect(glowFrame, 0);
    }
    char outlineRadiusText[32] = {0}, glowRadiusText[32] = {0};
    snprintf(outlineRadiusText, sizeof(outlineRadiusText), "%.6f", outlineRadius);
    snprintf(glowRadiusText, sizeof(glowRadiusText), "%.6f", glowRadius);
    int galleryIntensity = gEagleDockGalleryIntensity;
    char galleryShadowOpacity[32] = {0};
    snprintf(galleryShadowOpacity, sizeof(galleryShadowOpacity), "%.3f",
             (CGFloat)galleryIntensity / 100.0);
    if (!solidFill) {
        eagle_main_send(proc, dock, "setClipsToBounds:", 0, 0, 0, 0);
        uint64_t dockLayer = eagle_main_msg(proc, dock, "layer", 0, 0, 0, 0);
        if (dockLayer) eagle_main_send(proc, dockLayer, "setMasksToBounds:", 0, 0, 0, 0);
    }
    eagle_aura_trace(
        "dock.geometry",
        "valid=1 profile=%s source=%s logicalWidth=%.1f zoomed=%d outline=%.1f,%.1f,%.1f,%.1f glow=%.1f,%.1f,%.1f,%.1f",
        bubblegumCalibration
            ? "bubblegum-calibration"
            : (firstGenerationIsland ? "iphone14-pro" : "default"),
        material.verified ? "live-material" : "calibrated-fallback",
        screenWidth,
        display.displayZoomed,
        outlineFrame.origin.x,
        outlineFrame.origin.y,
        outlineFrame.size.width,
        outlineFrame.size.height,
        glowFrame.origin.x,
        glowFrame.origin.y,
        glowFrame.size.width,
        glowFrame.size.height
    );

    bool glowInstalled = eagle_aura_install_working_dock_overlay(
        proc,
        dock,
        glowTag,
        glowFrame,
        fullColor,
        tintColor,
        staticMode,
        glowRadiusText,
        mode == EagleDockAuraSignature ? "0" : "0.8",
        "26",
        true,
        "dock-inner-glow"
    );
    uint64_t glowView = glowInstalled ? eagle_main_msg(
        proc,
        dock,
        "viewWithTag:",
        (uint64_t)glowTag,
        0,
        0,
        0
    ) : 0;
    if (solidFill && glowView) {
        transaction.glow = eagle_main_msg(proc, glowView, "retain", 0, 0, 0, 0);
        glowInstalled = glowInstalled && transaction.glow != 0;
    }
    if (glowView && tintColor && !galleryMode && !solidFill) {
        eagle_main_send(
            proc, glowView, "setBackgroundColor:", tintColor, 0, 0, 0);
        // The PAC-safe palette object is opaque. Match the former 0.20-alpha
        // tint without another four-CGFloat color constructor.
        eagle_dock_set_decimal(proc, glowView, "alpha", "0.20");
        uint64_t glowLayer = eagle_main_msg(
            proc, glowView, "layer", 0, 0, 0, 0);
        if (glowLayer) {
            eagle_dock_set_decimal(proc, glowLayer, "zPosition", "-1");
        }
        eagle_main_send(
            proc, dock, "sendSubviewToBack:", glowView, 0, 0, 0);
    }
    if (galleryMode && !glowView) glowInstalled = false;
    if (galleryMode && glowView) {
        // Transfer the exact same sRGB/alpha image used by the preview.
        // Named UIColor palette fallbacks and CA shadow clipping are bypassed.
        uint64_t glowLayer = eagle_main_msg(
            proc, glowView, "layer", 0, 0, 0, 0);
        UIImage *halo = eagle_dock_gallery_glow_image(red, green, blue, outlineWidth, outlineHeight);
        uint64_t image = halo ? eagle_build_remote_image(proc, UIImagePNGRepresentation(halo), "dock-gallery-glow") : 0;
        uint64_t cg = image ? eagle_main_msg(proc, image, "CGImage", 0, 0, 0, 0) : 0;
        uint64_t gravity = eagle_cached_NSString(proc, "resize");
        glowInstalled = glowLayer && cg && gravity &&
            eagle_main_send(proc, glowLayer, "setBackgroundColor:", 0, 0, 0, 0) &&
            eagle_main_send(proc, glowLayer, "setContents:", cg, 0, 0, 0) &&
            eagle_main_send(proc, glowLayer, "setContentsGravity:", gravity, 0, 0, 0) &&
            eagle_dock_set_decimal(proc, glowLayer, "cornerRadius", "0") &&
            eagle_dock_set_decimal(proc, glowLayer, "borderWidth", "0") &&
            eagle_dock_set_decimal(proc, glowLayer, "shadowOpacity", "0") &&
            eagle_dock_set_decimal(proc, glowLayer, "shadowRadius", "0") &&
            eagle_dock_set_decimal(proc, glowLayer, "zPosition", "0") &&
            eagle_dock_set_decimal(proc, glowView, "alpha", galleryShadowOpacity);
        bool glowContentsRead = false;
        uint64_t installedContents = glowInstalled ? eagle_main_read(
            proc, glowLayer, "contents", 0, 0, 0, 0, &glowContentsRead) : 0;
        glowInstalled = glowInstalled && glowContentsRead && installedContents != 0;
        if (image && proc.healthy && !proc.lastCallTimedOut) {
            remote_msg(proc, image, remote_sel(proc, "release"), 0, 0, 0, 0);
        }
        eagle_aura_trace("dock.glow", "raster=%d rgb=%d,%d,%d intensity=%d outline=%.3fx%.3f padding=56",
            glowInstalled, red, green, blue, galleryIntensity, outlineWidth, outlineHeight);
    }
    bool outlineInstalled = eagle_aura_install_working_dock_overlay(
        proc,
        dock,
        outlineTag,
        outlineFrame,
        fullColor,
        tintColor,
        solidFill ? mode : staticMode,
        outlineRadiusText,
        solidFill ? "0" : "3.4",
        "22",
        false,
        "dock-outline"
    );
    if (!solidFill && !galleryMode && material.verified && outlineInstalled) {
        uint64_t outline = eagle_main_msg(proc, dock, "viewWithTag:", outlineTag, 0, 0, 0);
        outlineInstalled = eagle_aura_copy_dock_curve(proc, outline, material);
        glowInstalled = glowInstalled && eagle_aura_copy_dock_curve(proc, glowView, material);
    }
    if (solidFill && outlineInstalled && glowInstalled) {
        uint64_t outline = eagle_main_msg(proc, dock, "viewWithTag:", outlineTag, 0, 0, 0);
        transaction.outline = outline ? eagle_main_msg(proc, outline, "retain", 0, 0, 0, 0) : 0;
        outlineInstalled = transaction.outline && transaction.glow &&
            eagle_aura_prepare_solid_dock(proc, dock, outline, glowView,
                fullColor, mode, material, outlineFrame, outlineRadius, &signatureContents, 0, 0);
        if (rainbowReadyOut) *rainbowReadyOut = outlineInstalled;
    }
    bool textureInstalled = !galleryMode;
    if (galleryMode && outlineInstalled && proc.healthy &&
        !proc.lastCallTimedOut) {
        uint64_t outlineView = eagle_main_msg(
            proc,
            dock,
            "viewWithTag:",
            (uint64_t)kEagleDockAuraTag,
            0,
            0,
            0
        );
        uint64_t outlineLayer = outlineView
            ? eagle_main_msg(proc, outlineView, "layer", 0, 0, 0, 0)
            : 0;
        // Full-bleed artwork owns the existing 40-point circular mask.
        // No solid palette color may show through its antialiased edges.
        bool artworkBackgroundCleared = outlineLayer &&
             eagle_main_send(
                 proc,
                 outlineLayer,
                 "setBackgroundColor:",
                 0,
                 0,
                 0,
                 0);
        textureInstalled = artworkBackgroundCleared && outlineLayer &&
            eagle_install_dock_gallery_texture(proc, outlineLayer, mode) &&
            eagle_main_send(
                proc,
                outlineLayer,
                "setMasksToBounds:",
                galleryMode ? 1 : 0,
                0,
                0,
                0) &&
            eagle_dock_set_decimal(
                proc,
                outlineLayer,
                "cornerRadius",
                galleryMode ? "40" : "53") &&
            eagle_dock_set_decimal(
                proc, outlineLayer, "borderWidth", "0") &&
            eagle_dock_set_decimal(
                proc, outlineLayer, "shadowOpacity",
                galleryMode ? "0" : "1.0") &&
            eagle_dock_set_decimal(
                proc, outlineLayer, "shadowRadius", "26") &&
            eagle_dock_set_decimal(
                proc, outlineLayer, "zPosition", "0");
        if (textureInstalled) {
            // Artwork stays behind every app icon. The diffuse color view is
            // sent behind it last, so it becomes the neon halo rather than a
            // tint covering the artwork.
            textureInstalled = eagle_main_send(
                proc, dock, "sendSubviewToBack:", outlineView, 0, 0, 0);
            if (textureInstalled && glowView) {
                textureInstalled = eagle_main_send(
                    proc, dock, "sendSubviewToBack:", glowView, 0, 0, 0);
            }
        }
        bool contentsRead = false;
        uint64_t contents = textureInstalled && outlineLayer
            ? eagle_main_read(
                proc,
                outlineLayer,
                "contents",
                0,
                0,
                0,
                0,
                &contentsRead)
            : 0;
        textureInstalled = textureInstalled && contentsRead && contents != 0;
    }
    bool installed = glowInstalled && outlineInstalled && textureInstalled &&
        proc.healthy &&
        !proc.lastCallTimedOut && !gEagleRuntimeCache.budgetExceeded;
    if (installed && solidFill) installed = eagle_aura_solid_dock_promote(&transaction);
    if (installed && resultOut) *resultOut = 1;
    if (!installed && !solidFill && proc.healthy && !proc.lastCallTimedOut) {
        (void)eagle_aura_remove_dock_overlay(
            proc, dock, kEagleDockAuraTag);
        (void)eagle_aura_remove_dock_overlay(
            proc, dock, kEagleDockAuraGlowTag);
    }
    eagle_aura_trace(
        "dock.verify",
        "installed=%d innerGlow=%d outline=%d texture=%d gallery=%d renderer=f33bd8a-main zoomScaling=disabled rainbow=disabled",
        installed,
        glowInstalled,
        outlineInstalled,
        textureInstalled,
        galleryMode
    );
    return installed;
}

static bool eagle_aura_ios26_dock_view_matches(RemoteCall *proc,
                                                uint64_t view,
                                                uint64_t dock,
                                                NSInteger tag) {
    if (!view || !dock || !proc || !proc.healthy ||
        proc.lastCallTimedOut) return false;
    bool superviewRead = false;
    uint64_t superview = eagle_main_read(
        proc, view, "superview", 0, 0, 0, 0, &superviewRead);
    bool tagRead = false;
    uint64_t actualTag = eagle_main_read(
        proc, view, "tag", 0, 0, 0, 0, &tagRead);
    return superviewRead && superview == dock && tagRead &&
        actualTag == (uint64_t)tag && proc.healthy &&
        !proc.lastCallTimedOut;
}

static bool eagle_aura_ios26_restore_prior_dock_view(
    RemoteCall *proc, uint64_t dock, uint64_t view, NSInteger tag
) {
    if (!view) return true;
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return false;
    bool tagSet = eagle_main_send(
        proc, view, "setTag:", (uint64_t)tag, 0, 0, 0);
    bool superviewRead = false;
    uint64_t superview = tagSet ? eagle_main_read(
        proc, view, "superview", 0, 0, 0, 0, &superviewRead) : 0;
    bool attached = superviewRead &&
        (superview == dock || eagle_main_send(
            proc, dock, "addSubview:", view, 0, 0, 0));
    return attached && eagle_aura_ios26_dock_view_matches(
        proc, view, dock, tag);
}

typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t views[16];
    NSInteger tags[16];
    int count;
    uint64_t childCount;
    bool verified;
} EagleAuraIOS26DockSnapshot;

static void eagle_aura_ios26_dock_snapshot_release(
    EagleAuraIOS26DockSnapshot *snapshot
) {
    if (!snapshot || !snapshot->proc) return;
    for (int index = 0; index < snapshot->count; index++) {
        if (snapshot->views[index] && snapshot->proc.healthy &&
            !snapshot->proc.lastCallTimedOut) {
            RemoteArbCall(
                snapshot->proc, objc_release, snapshot->views[index]);
        }
        snapshot->views[index] = 0;
    }
    snapshot->count = 0;
}

// A zero NSArray count is meaningful only when NSInvocation dispatched and
// its return storage was read successfully. The ordinary eagle_main_read
// checks dispatch but does not require the separate return-read receipt.
static uint64_t eagle_aura_ios26_dock_read(
    RemoteCall *proc, uint64_t object, const char *selector,
    uint64_t argument, bool *readOut
) {
    bool dispatched = false;
    uint64_t value = eagle_main_read(
        proc, object, selector, argument, 0, 0, 0, &dispatched);
    if (readOut) {
        *readOut = dispatched &&
            gEagleRuntimeCache.lastMainReturnReadSucceeded &&
            proc.healthy && !proc.lastCallTimedOut;
    }
    return value;
}

// Apply must read the iOS 26 UIKit hierarchy on SpringBoard's main thread.
// A zero child count or tag is valid only with a successful return-read
// receipt. Keep this separate from the iOS 17/18 Dock snapshot route.
static EagleAuraDockChildren eagle_aura_ios26_read_dock_children(
    RemoteCall *proc, uint64_t dock
) {
    EagleAuraDockChildren result = { .proc = proc };
    if (!proc || !dock || !proc.healthy ||
        proc.lastCallTimedOut) return result;
    @try {
        bool subviewsRead = false;
        uint64_t subviews = eagle_aura_ios26_dock_read(
            proc, dock, "subviews", 0, &subviewsRead);
        bool countRead = false;
        uint64_t count = subviewsRead && subviews
            ? eagle_aura_ios26_dock_read(
                proc, subviews, "count", 0, &countRead)
            : 0;
        if (!subviewsRead || !subviews || !countRead ||
            count > 16) return result;
        for (uint64_t index = 0;
             index < count && proc.healthy && !proc.lastCallTimedOut;
             index++) {
            bool childRead = false;
            uint64_t child = eagle_aura_ios26_dock_read(
                proc, subviews, "objectAtIndex:", index, &childRead);
            bool tagRead = false;
            uint64_t rawTag = childRead && child
                ? eagle_aura_ios26_dock_read(
                    proc, child, "tag", 0, &tagRead)
                : 0;
            if (!childRead || !child || !tagRead ||
                !eagle_aura_assign_dock_child(
                    &result, (NSInteger)rawTag, child)) return result;
            result.directChildren[index] = child;
        }
        result.childCount = count;
        result.outlineParent = result.outline ? dock : 0;
        result.glowParent = result.glow ? dock : 0;
        result.verified = proc.healthy && !proc.lastCallTimedOut &&
            !gEagleRuntimeCache.budgetExceeded &&
            !gEagleRuntimeCache.cleanupBudgetExceeded;
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception(
            "ios26-dock-apply-snapshot", exception);
        result.verified = false;
    }
    return result;
}

// A Dock decoration must follow the native icon branch's layer plane, rather
// than assuming its zPosition is zero. Retain the bounded path while staging
// so a relayout can be rejected without dereferencing a detached predecessor.
typedef struct {
    __unsafe_unretained RemoteCall *proc;
    uint64_t nativeDock;
    uint64_t iconList;
    uint64_t anchor;
    uint64_t anchorLayer;
    uint64_t artHost;
    uint64_t glowHost;
    uint64_t artAnchor;
    uint64_t glowAnchor;
    uint64_t artAnchorLayer;
    uint64_t glowHostLayer;
    uint64_t nodes[3];
    uint64_t parents[3];
    CGFloat alphas[3];
    bool hidden[3];
    size_t count;
    CGFloat zPosition;
    CGFloat materialZPosition;
    CGFloat dockBranchZPosition;
    CGFloat artZPosition;
    CGRect artFrame;
    bool artLayerParentRead;
    bool artLayerParentDirect;
    bool glowLayerParentRead;
    bool glowLayerParentDirect;
    bool splitHosts;
    bool verified;
} EagleAuraDockIconPlane;

static void eagle_aura_dock_icon_plane_leave(EagleAuraDockIconPlane *plane) {
    if (!plane) return;
    for (size_t index = 0; index < plane->count; index++) {
        if (plane->nodes[index] && plane->proc.healthy && !plane->proc.lastCallTimedOut)
            RemoteArbCall(plane->proc, objc_release, plane->nodes[index]);
        plane->nodes[index] = 0;
    }
    plane->count = 0;
    plane->verified = false;
}

static bool eagle_aura_dock_icon_state(RemoteCall *proc, uint64_t view,
                                       uint64_t *parent, bool *hidden, CGFloat *alpha) {
    bool parentRead = false, hiddenRead = false;
    *parent = eagle_aura_ios26_dock_read(proc, view, "superview", 0, &parentRead);
    uint64_t value = eagle_aura_ios26_dock_read(proc, view, "isHidden", 0, &hiddenRead);
    *hidden = value != 0;
    return parentRead && hiddenRead &&
        eagle_main_get_struct(proc, view, "alpha", alpha, sizeof(*alpha)) &&
        isfinite(*alpha) && *alpha >= 0 && *alpha <= 1 &&
        proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_aura_dock_native_layer_order(
    RemoteCall *proc, uint64_t ownerLayer, uint64_t behindLayer, uint64_t frontLayer,
    uint64_t *layerCountOut, int64_t *behindIndexOut, int64_t *frontIndexOut,
    const char **reasonOut
) {
    *layerCountOut = 0;
    *behindIndexOut = -1;
    *frontIndexOut = -1;
    *reasonOut = "missing-native-layer-plane";
    if (!ownerLayer || !behindLayer || !frontLayer) return false;
    if (behindLayer == frontLayer) {
        *reasonOut = "common-plane-alias";
        return false;
    }
    // UIKit's subviews array can differ from its backing layer order. The
    // compositor breaks equal-z ties using the actual common layer's array.
    // Bound that array without enumerating standalone native layers.
    bool arrayRead = false, countRead = false, behindRead = false, frontRead = false;
    uint64_t array = eagle_aura_ios26_dock_read(proc, ownerLayer, "sublayers", 0, &arrayRead);
    uint64_t count = arrayRead && array
        ? eagle_aura_ios26_dock_read(proc, array, "count", 0, &countRead) : 0;
    if (!arrayRead || (array && !countRead)) {
        *reasonOut = "unreadable-native-layer-plane";
        return false;
    }
    *layerCountOut = count;
    if (!array || count < 2) return false;
    if (count > 64) {
        *reasonOut = "oversized-native-layer-plane";
        return false;
    }
    uint64_t behindIndex = eagle_aura_ios26_dock_read(
        proc, array, "indexOfObjectIdenticalTo:", behindLayer, &behindRead);
    uint64_t frontIndex = eagle_aura_ios26_dock_read(
        proc, array, "indexOfObjectIdenticalTo:", frontLayer, &frontRead);
    if (behindRead && behindIndex < count) *behindIndexOut = (int64_t)behindIndex;
    if (frontRead && frontIndex < count) *frontIndexOut = (int64_t)frontIndex;
    if (!behindRead || !frontRead || !proc.healthy || proc.lastCallTimedOut) {
        *reasonOut = "unreadable-native-layer-plane";
        return false;
    }
    if (behindIndex >= count || frontIndex >= count) return false;
    *reasonOut = "contradictory-native-plane";
    return behindIndex < frontIndex;
}

static EagleAuraDockIconPlane eagle_aura_dock_icon_plane(
    RemoteCall *proc, uint64_t dock, EagleAuraDockMaterial material,
    const EagleAuraDockChildren *children
) {
    EagleAuraDockIconPlane result = {
        .proc = proc, .nativeDock = dock, .zPosition = NAN,
        .materialZPosition = NAN, .dockBranchZPosition = NAN,
        .artZPosition = NAN
    };
    const char *reason = "missing-icon-list";
    uint64_t layerCount = 0;
    int64_t layerIndexMaterial = -1, layerIndexFront = -1;
    do {
        if (!proc || !dock || !material.verified || !children || !children->verified ||
            !proc.healthy || proc.lastCallTimedOut) break;
        uint64_t iconClass = eagle_cached_class(proc, "SBIconListView");
        if (!iconClass || !eagle_main_responds(proc, dock, "dockListView")) break;
        bool listRead = false, classRead = false;
        result.iconList = eagle_aura_ios26_dock_read(proc, dock, "dockListView", 0, &listRead);
        uint64_t isIconList = listRead && result.iconList
            ? eagle_aura_ios26_dock_read(proc, result.iconList, "isKindOfClass:", iconClass, &classRead) : 0;
        reason = "wrong-icon-list-class";
        if (!listRead || !classRead || !isIconList) break;
        uint64_t current = result.iconList;
        reason = "icon-list-outside-dock";
        for (size_t depth = 0; depth < 3 && current && current != dock; depth++) {
            uint64_t retained = RemoteArbCall(proc, objc_retain, current);
            if (!retained || !proc.healthy || proc.lastCallTimedOut) break;
            size_t index = result.count++;
            result.nodes[index] = retained;
            if (!eagle_aura_dock_icon_state(proc, retained, &result.parents[index],
                    &result.hidden[index], &result.alphas[index])) break;
            if (result.parents[index] == dock) {
                result.anchor = retained;
                break;
            }
            if (!result.parents[index] || result.parents[index] == current) break;
            current = result.parents[index];
        }
        bool anchorFound = false, materialFound = material.owner != dock;
        for (uint64_t index = 0; index < children->childCount && index < 16; index++) {
            anchorFound |= children->directChildren[index] == result.anchor;
            materialFound |= children->directChildren[index] == material.material;
        }
        if (!result.anchor || !anchorFound || !materialFound) break;
        reason = "owned-icon-branch";
        if (result.anchor == children->outline || result.anchor == children->glow ||
            result.anchor == children->outlineStaging || result.anchor == children->glowStaging ||
            result.anchor == children->outlineRollback || result.anchor == children->glowRollback) break;
        reason = "unreadable-layer-plane";
        result.anchorLayer = eagle_main_msg(proc, result.anchor, "layer", 0, 0, 0, 0);
        if (!result.anchorLayer || !eagle_main_get_struct(proc, result.anchorLayer,
                "zPosition", &result.zPosition, sizeof(result.zPosition)) || !isfinite(result.zPosition) ||
            !material.layer) break;
        if (material.layer == result.anchorLayer) result.materialZPosition = result.zPosition;
        else if (!eagle_main_get_struct(proc, material.layer,
                "zPosition", &result.materialZPosition, sizeof(result.materialZPosition)) ||
            !isfinite(result.materialZPosition)) break;
        result.artHost = result.glowHost = dock;
        result.artAnchor = result.glowAnchor = result.anchor;
        result.artAnchorLayer = result.anchorLayer;
        result.artZPosition = result.zPosition;
        uint64_t frontBranch = result.anchor;
        uint64_t frontLayer = result.anchorLayer;
        CGFloat frontZ = result.zPosition;
        if (material.owner != dock) {
            reason = "material-owner-outside-dock-path";
            frontBranch = material.dockBranch;
            bool branchParentRead = false;
            uint64_t branchParent = frontBranch ? eagle_aura_ios26_dock_read(
                proc, frontBranch, "superview", 0, &branchParentRead) : 0;
            if (!frontBranch || !branchParentRead || branchParent != material.owner ||
                !material.dockBranchLayer || !eagle_main_get_struct(proc, material.dockBranchLayer,
                    "zPosition", &frontZ, sizeof(frontZ)) || !isfinite(frontZ)) break;
            result.dockBranchZPosition = frontZ;
            frontLayer = material.dockBranchLayer;
        }
        if (material.material == frontBranch || material.layer == frontLayer) {
            // Some native Docks put the icon list inside their background.
            // Keep artwork inside that background below the retained icon
            // branch; put the halo outside it so native clipping stays intact.
            reason = "unsupported-common-plane-alias";
            if (material.owner != dock || material.material != result.anchor ||
                material.layer != result.anchorLayer || result.count < 2 ||
                result.parents[result.count - 2] != material.material) break;
            result.artHost = material.material;
            result.artAnchor = result.nodes[result.count - 2];
            result.artAnchorLayer = eagle_main_msg(proc, result.artAnchor, "layer", 0, 0, 0, 0);
            reason = "unreadable-artwork-plane";
            if (!result.artAnchorLayer || !eagle_main_get_struct(proc, result.artAnchorLayer,
                    "zPosition", &result.artZPosition, sizeof(result.artZPosition)) ||
                !isfinite(result.artZPosition)) break;
            uint64_t artLayerParent = eagle_aura_ios26_dock_read(proc,
                result.artAnchorLayer, "superlayer", 0, &result.artLayerParentRead);
            uint64_t glowLayerParent = eagle_aura_ios26_dock_read(proc,
                result.anchorLayer, "superlayer", 0, &result.glowLayerParentRead);
            // UIKit owns these backing-layer relationships. Its verified
            // UIView sibling path anchors insertion; native CALayer parents
            // are observations, not an additional admission contract.
            result.artLayerParentDirect = result.artLayerParentRead && artLayerParent == material.layer;
            result.glowLayerParentDirect = result.glowLayerParentRead && glowLayerParent == material.ownerLayer;
            result.glowHostLayer = material.ownerLayer;
            reason = "incoherent-artwork-bounds";
            if (!eagle_main_get_struct(proc, result.artHost, "bounds", &result.artFrame, sizeof(result.artFrame)) ||
                !isfinite(result.artFrame.origin.x) || !isfinite(result.artFrame.origin.y) ||
                !isfinite(result.artFrame.size.width) || !isfinite(result.artFrame.size.height) ||
                result.artFrame.size.width <= 0 || result.artFrame.size.height <= 0 ||
                fabs(result.artFrame.size.width - material.geometry.frame.size.width) > 0.0001 ||
                fabs(result.artFrame.size.height - material.geometry.frame.size.height) > 0.0001) break;
            result.splitHosts = true;
        } else {
            reason = "contradictory-native-plane";
            if (result.materialZPosition > frontZ ||
            (result.materialZPosition == frontZ &&
             !eagle_aura_dock_native_layer_order(proc, material.ownerLayer, material.layer,
                 frontLayer, &layerCount, &layerIndexMaterial, &layerIndexFront, &reason))) break;
        }
        result.verified = proc.healthy && !proc.lastCallTimedOut;
        reason = result.verified ? "ready" : "transport-unavailable";
    } while (0);
    char listClassName[96] = "none";
    if (!result.verified && result.iconList && proc.healthy && !proc.lastCallTimedOut)
        eagle_read_object_class_name(proc, result.iconList, listClassName, sizeof(listClassName));
    eagle_aura_trace("ios27.dock.icons",
        "verified=%d reason=%s list=0x%llx anchor=0x%llx material=0x%llx owner=0x%llx z=%.9g materialZ=%.9g branchZ=%.9g depth=%zu materialIsAnchor=%d materialLayerIsAnchor=%d layerIndexMaterial=%lld layerIndexFront=%lld layerCount=%llu splitHosts=%d artZ=%.9g artParentRead=%d artParentDirect=%d glowParentRead=%d glowParentDirect=%d rejectedClass=%s",
        result.verified, reason, result.iconList, result.anchor, material.material, material.owner,
        (double)result.zPosition, (double)result.materialZPosition,
        (double)result.dockBranchZPosition, result.count,
        material.material && material.material == result.anchor,
        material.layer && material.layer == result.anchorLayer,
        (long long)layerIndexMaterial, (long long)layerIndexFront,
        (unsigned long long)layerCount, result.splitHosts,
        (double)result.artZPosition,
        result.artLayerParentRead, result.artLayerParentDirect,
        result.glowLayerParentRead, result.glowLayerParentDirect, listClassName);
    return result;
}

static bool eagle_aura_dock_icon_plane_unchanged(
    RemoteCall *proc, uint64_t dock, const EagleAuraDockIconPlane *plane
) {
    if (!plane || !plane->verified || plane->nativeDock != dock || !plane->anchor || !plane->anchorLayer ||
        !plane->count || plane->count > 3) return false;
    // The retained UIView keeps its readonly backing layer alive. Reuse that
    // layer so checking the current dockListView identity costs no extra call.
    // This recheck covers the icon path; material ancestry/order is admitted
    // before staging and is never changed by the renderer.
    bool listRead = false;
    uint64_t currentList = eagle_aura_ios26_dock_read(proc, dock, "dockListView", 0, &listRead);
    bool unchanged = listRead && currentList == plane->iconList && proc.healthy && !proc.lastCallTimedOut;
    for (size_t index = 0; index < plane->count && unchanged; index++) {
        uint64_t parent = 0;
        bool hidden = false;
        CGFloat alpha = NAN;
        unchanged = eagle_aura_dock_icon_state(proc, plane->nodes[index], &parent, &hidden, &alpha) &&
            parent == plane->parents[index] && hidden == plane->hidden[index] &&
            fabs(alpha - plane->alphas[index]) <= 0.000001;
    }
    CGFloat z = NAN;
    unchanged = unchanged && plane->parents[plane->count - 1] == dock &&
        eagle_main_get_struct(proc, plane->anchorLayer, "zPosition", &z, sizeof(z)) &&
        isfinite(z) && fabs(z - plane->zPosition) <= 0.000001;
    bool artParentRead = false, artParentDirect = false;
    bool glowParentRead = false, glowParentDirect = false;
    if (unchanged && plane->splitHosts) {
        CGFloat artZ = NAN;
        CGRect artFrame = CGRectZero;
        uint64_t artLayerParent = eagle_aura_ios26_dock_read(proc,
            plane->artAnchorLayer, "superlayer", 0, &artParentRead);
        uint64_t glowLayerParent = eagle_aura_ios26_dock_read(proc,
            plane->anchorLayer, "superlayer", 0, &glowParentRead);
        artParentDirect = artParentRead && artLayerParent == plane->anchorLayer;
        glowParentDirect = glowParentRead && glowLayerParent == plane->glowHostLayer;
        // Adding a UIView may let UIKit update its native layer topology.
        // Revalidate the UIView path, z and bounds, not those layer parents.
        unchanged = eagle_main_get_struct(proc, plane->artAnchorLayer, "zPosition", &artZ, sizeof(artZ)) &&
            isfinite(artZ) && fabs(artZ - plane->artZPosition) <= 0.000001 &&
            eagle_main_get_struct(proc, plane->artHost, "bounds", &artFrame, sizeof(artFrame)) &&
            isfinite(artFrame.origin.x) && isfinite(artFrame.origin.y) &&
            isfinite(artFrame.size.width) && isfinite(artFrame.size.height) &&
            fabs(artFrame.origin.x - plane->artFrame.origin.x) <= 0.000001 &&
            fabs(artFrame.origin.y - plane->artFrame.origin.y) <= 0.000001 &&
            fabs(artFrame.size.width - plane->artFrame.size.width) <= 0.000001 &&
            fabs(artFrame.size.height - plane->artFrame.size.height) <= 0.000001;
    }
    eagle_aura_trace("ios27.dock.icons.verify",
        "unchanged=%d anchor=0x%llx z=%.9g expectedZ=%.9g artParentRead=%d artParentDirect=%d glowParentRead=%d glowParentDirect=%d",
        unchanged, plane->anchor, (double)z, (double)plane->zPosition,
        artParentRead, artParentDirect, glowParentRead, glowParentDirect);
    return unchanged && proc.healthy && !proc.lastCallTimedOut;
}

static bool eagle_aura_dock_position_below_icons(
    RemoteCall *proc, uint64_t dock, uint64_t view,
    const EagleAuraDockIconPlane *plane, bool artwork
) {
    uint64_t host = plane ? (artwork ? plane->artHost : plane->glowHost) : 0;
    uint64_t anchor = plane ? (artwork ? plane->artAnchor : plane->glowAnchor) : 0;
    return plane && plane->verified && plane->nativeDock == dock && host && anchor && view && view != anchor &&
        proc.healthy && !proc.lastCallTimedOut && eagle_main_send(
            proc, host, "insertSubview:belowSubview:", view, anchor, 0, 0);
}

// Explicit Dock background inspection: metadata only, never a visibility operation.
// Reuse the admitted controller/material/icon paths with loaded views and owned
// arrays. No native setter, decoration, preference or resource write is sent.
// One ledger holds every +1: Dock/material/layer, at most two ancestor views,
// three icon-path views and one effect (nine persistent rights). A temporary
// NSString result and its copy add two rights, for a conservative peak eleven;
// copied child arrays are dropped before effect/class snapshots. Identity
// aliases still own distinct rights. Healthy cleanup is scalar, not MAIN.
enum {
    EDBDock, EDBMaterial, EDBLayer, EDBAncestor0, EDBAncestor1,
    EDBIcon0, EDBIcon1, EDBIcon2, EDBEffect, EDBOwnerCount
};

static bool eagle_dock_bg_probe_struct(EagleCutoutProbe *probe, uint64_t object,
                                       const char *selector, void *out, size_t size) {
    if (!object || !eagle_cutout_probe_ready(probe)) return false;
    bool read = eagle_main_get_struct(probe->proc, object, selector, out, size);
    if (gEagleRuntimeCache.budgetExceeded) probe->budgetStop = true;
    else if (!read && probe->proc.healthy && !probe->proc.lastCallTimedOut) probe->readStop = true;
    return read && probe->proc.healthy && !probe->proc.lastCallTimedOut;
}

static bool eagle_dock_bg_probe_kind(EagleCutoutProbe *probe, uint64_t object,
                                    const char *className, bool *readOut) {
    uint64_t cls = eagle_cached_class(probe->proc, className);
    if (readOut) *readOut = false;
    return cls && eagle_cutout_probe_read(probe, object, "isKindOfClass:", cls, readOut) != 0;
}

static EagleCutoutProbeOwner eagle_dock_bg_probe_take(EagleCutoutProbeOwner *owner) {
    EagleCutoutProbeOwner result = *owner;
    owner->object = 0;
    return result;
}

static EagleCutoutProbeOwner eagle_dock_bg_probe_object(EagleCutoutProbe *probe,
    uint64_t object, const char *selector, bool array) {
    probe->lastObjectRead = false;
    if (!object || !eagle_cutout_probe_ready(probe)) return (EagleCutoutProbeOwner){probe, 0};
    EagleCutoutProbeOwner result __attribute__((cleanup(eagle_cutout_probe_drop))) =
        eagle_cutout_probe_own(probe, eagle_cutout_probe_object(probe, object, selector, array), true);
    if (!probe->lastObjectRead && !probe->budgetStop && probe->proc.healthy &&
        !probe->proc.lastCallTimedOut) probe->readStop = true;
    if (array && result.object && eagle_cutout_probe_ready(probe)) {
        bool read = false;
        bool valid = eagle_dock_bg_probe_kind(probe, result.object, "NSArray", &read);
        if (!read || !valid) {
            probe->readStop = true;
            eagle_cutout_probe_drop(&result);
        }
    }
    return eagle_dock_bg_probe_take(&result);
}

#define EDB_LOCAL_OWNER(name, expression) \
    EagleCutoutProbeOwner name __attribute__((cleanup(eagle_cutout_probe_drop))) = (expression)

static EagleCutoutProbeOwner eagle_dock_bg_probe_from_owner(EagleCutoutProbe *probe,
                                                            uint64_t owner) {
    EDB_LOCAL_OWNER(dock, ((EagleCutoutProbeOwner){probe, 0}));
    if (!owner || !eagle_cutout_probe_responds(probe, owner, "dockView")) return eagle_dock_bg_probe_take(&dock);
    dock = eagle_dock_bg_probe_object(probe, owner, "dockView", false);
    if (!dock.object || !eagle_cutout_probe_ready(probe)) return eagle_dock_bg_probe_take(&dock);
    CGRect bounds = CGRectZero;
    bool measured = eagle_dock_bg_probe_struct(probe, dock.object, "bounds", &bounds, sizeof(bounds));
    EDB_LOCAL_OWNER(window, eagle_cutout_probe_responds(probe, dock.object, "window")
        ? eagle_dock_bg_probe_object(probe, dock.object, "window", false)
        : ((EagleCutoutProbeOwner){probe, 0}));
    // Identical role/geometry admission to eagle_dock_from_owner: renamed
    // Dock subclasses do not add a new role or bypass the known owner path.
    bool classRead = false;
    bool isSBDock = eagle_dock_bg_probe_kind(probe, dock.object, "SBDockView", &classRead);
    eagle_aura_trace("dock.background.dockRole", "inspectionOnly=1 classRead=%d isSBDockView=%d", classRead, isSBDock);
    bool ready = measured && window.object && isfinite(bounds.size.width) &&
        isfinite(bounds.size.height) && bounds.size.width >= 200 && bounds.size.width <= 1000 &&
        bounds.size.height >= 30 && bounds.size.height <= 260 && eagle_cutout_probe_ready(probe);
    if (!ready) eagle_cutout_probe_drop(&dock);
    return eagle_dock_bg_probe_take(&dock);
}

static EagleCutoutProbeOwner eagle_dock_bg_probe_find(EagleCutoutProbe *probe) {
    EagleCutoutProbeOwner result = {probe, 0};
    uint64_t cls = eagle_cached_class(probe->proc, "SBIconController");
    EDB_LOCAL_OWNER(controller, eagle_dock_bg_probe_object(probe, cls, "sharedInstance", false));
    EDB_LOCAL_OWNER(manager, eagle_dock_bg_probe_object(probe, controller.object, "iconManager", false));
    EDB_LOCAL_OWNER(rootController, eagle_dock_bg_probe_object(probe, manager.object, "rootFolderController", false));
    if (!rootController.object && eagle_cutout_probe_ready(probe))
        rootController = eagle_dock_bg_probe_object(probe, controller.object, "rootFolderController", false);
    bool loadedRead = false;
    bool loaded = eagle_cutout_probe_responds(probe, rootController.object, "isViewLoaded") &&
        eagle_cutout_probe_read(probe, rootController.object, "isViewLoaded", 0, &loadedRead) != 0 && loadedRead;
    EDB_LOCAL_OWNER(rootView, loaded && eagle_cutout_probe_responds(probe, rootController.object, "viewIfLoaded")
        ? eagle_dock_bg_probe_object(probe, rootController.object, "viewIfLoaded", false)
        : ((EagleCutoutProbeOwner){probe, 0}));
    eagle_aura_trace("dock.background.host", "inspectionOnly=1 loadedRead=%d loaded=%d rootPresent=%d",
        loadedRead, loaded, rootView.object != 0);
    if (!rootView.object || !eagle_cutout_probe_ready(probe)) return result;
    result = eagle_dock_bg_probe_from_owner(probe, rootView.object);
    if (result.object || !eagle_cutout_probe_ready(probe)) return result;
    if (!eagle_cutout_probe_responds(probe, rootView.object, "subviews")) return result;
    EDB_LOCAL_OWNER(children, eagle_dock_bg_probe_object(probe, rootView.object, "subviews", true));
    bool read = false;
    uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
    if (count > 16) { count = 16; probe->limitStop = true; }
    for (uint64_t i = 0; read && i < count && eagle_cutout_probe_ready(probe); i++) {
        uint64_t child = eagle_cutout_probe_read(probe, children.object, "objectAtIndex:", i, &read);
        if (!read) break;
        result = eagle_dock_bg_probe_from_owner(probe, child);
        if (result.object) break;
    }
    return result;
}

static EagleAuraDockMaterial eagle_dock_bg_probe_material(EagleCutoutProbe *probe,
    uint64_t dock, EagleCutoutProbeOwner owners[EDBOwnerCount], size_t *depthOut) {
    EagleAuraDockMaterial result = {0};
    *depthOut = 0;
    CGRect windowBounds = CGRectZero;
    {
        EDB_LOCAL_OWNER(window, eagle_dock_bg_probe_object(probe, dock, "window", false));
        if (!window.object || !eagle_dock_bg_probe_struct(probe, window.object,
            "bounds", &windowBounds, sizeof(windowBounds))) return result;
    }
    uint64_t owner = dock, path[3] = {dock, 0, 0}, layers[3] = {0};
    CGPoint translation = CGPointZero, translations[3] = {0};
    const char *selectors[] = {"backgroundView", "_backgroundView"};
    for (size_t depth = 0; depth < 3 && owner && eagle_cutout_probe_ready(probe); depth++) {
        path[depth] = owner; translations[depth] = translation;
        for (size_t route = 0; route < 2 && eagle_cutout_probe_ready(probe); route++) {
            if (!eagle_cutout_probe_responds(probe, owner, selectors[route])) continue;
            EDB_LOCAL_OWNER(candidate, eagle_dock_bg_probe_object(probe, owner, selectors[route], false));
            if (!candidate.object || !eagle_cutout_probe_ready(probe)) continue;
            bool kindRead = false, parentRead = false;
            if (!eagle_dock_bg_probe_kind(probe, candidate.object, "UIView", &kindRead) || !kindRead) continue;
            uint64_t parent = eagle_cutout_probe_read(probe, candidate.object, "superview", 0, &parentRead);
            if (!parentRead || parent != owner) continue;
            EDB_LOCAL_OWNER(layer, eagle_dock_bg_probe_object(probe, candidate.object, "layer", false));
            if (!eagle_dock_bg_probe_kind(probe, layer.object, "CALayer", &kindRead) || !kindRead) continue;
            CGRect frame = CGRectZero; CGAffineTransform transform = CGAffineTransformIdentity;
            CGFloat radius = 0;
            bool measured = eagle_dock_bg_probe_struct(probe, candidate.object, "frame", &frame, sizeof(frame)) &&
                eagle_dock_bg_probe_struct(probe, candidate.object, "transform", &transform, sizeof(transform)) &&
                CGAffineTransformIsIdentity(transform) &&
                eagle_dock_bg_probe_struct(probe, layer.object, "cornerRadius", &radius, sizeof(radius));
            if (!measured || !eagle_dock_aura_geometry_resolve(frame, radius,
                translation, windowBounds.size, &result.geometry)) continue;
            bool visible = true;
            for (size_t a = 0; a <= depth && visible && eagle_cutout_probe_ready(probe); a++) {
                EDB_LOCAL_OWNER(ancestorLayer, eagle_dock_bg_probe_object(probe, path[a], "layer", false));
                layers[a] = ancestorLayer.object;
                CGRect bounds = CGRectZero;
                bool clipRead = false, layerClipRead = false, maskRead = false;
                uint64_t clip = eagle_cutout_probe_read(probe, path[a], "clipsToBounds", 0, &clipRead);
                uint64_t layerClip = eagle_cutout_probe_read(probe, ancestorLayer.object, "masksToBounds", 0, &layerClipRead);
                uint64_t mask = eagle_cutout_probe_read(probe, ancestorLayer.object, "mask", 0, &maskRead);
                visible = ancestorLayer.object && clipRead && layerClipRead && maskRead &&
                    eagle_dock_bg_probe_struct(probe, path[a], "bounds", &bounds, sizeof(bounds)) &&
                    eagle_dock_aura_material_visible(bounds, CGRectOffset(result.geometry.frame,
                        -translations[a].x, -translations[a].y), clip != 0, layerClip != 0, mask != 0);
            }
            if (!visible || !eagle_cutout_probe_ready(probe)) return (EagleAuraDockMaterial){0};
            if (eagle_cutout_probe_responds(probe, layer.object, "cornerCurve")) {
                EDB_LOCAL_OWNER(curve, eagle_dock_bg_probe_object(probe, layer.object, "cornerCurve", false));
                if (!eagle_cutout_probe_ready(probe)) return (EagleAuraDockMaterial){0};
            }
            result.material = candidate.object; result.layer = layer.object; result.owner = owner;
            result.ownerLayer = layers[depth]; result.dockBranch = depth ? path[depth - 1] : dock;
            result.dockBranchLayer = depth ? layers[depth - 1] : layers[0];
            result.verified = eagle_cutout_probe_ready(probe); *depthOut = depth;
            owners[EDBMaterial] = candidate; candidate.object = 0;
            owners[EDBLayer] = layer; layer.object = 0;
            return result;
        }
        if (depth == 2 || !eagle_cutout_probe_ready(probe)) break;
        CGRect frame = CGRectZero, bounds = CGRectZero; CGAffineTransform transform = CGAffineTransformIdentity;
        if (!eagle_dock_bg_probe_struct(probe, owner, "frame", &frame, sizeof(frame)) ||
            !eagle_dock_bg_probe_struct(probe, owner, "bounds", &bounds, sizeof(bounds)) ||
            !eagle_dock_bg_probe_struct(probe, owner, "transform", &transform, sizeof(transform)) ||
            !eagle_dock_aura_owner_translation(frame, bounds, transform, &translation)) break;
        owners[EDBAncestor0 + depth] = eagle_dock_bg_probe_object(probe, owner, "superview", false);
        uint64_t parent = owners[EDBAncestor0 + depth].object;
        if (!parent || parent == owner) break;
        owner = parent;
    }
    return result;
}

static bool eagle_dock_bg_probe_children(EagleCutoutProbe *probe, uint64_t dock,
    uint64_t array, EagleAuraDockChildren *children) {
    *children = (EagleAuraDockChildren){.proc = probe->proc};
    bool read = false;
    uint64_t count = array ? eagle_cutout_probe_read(probe, array, "count", 0, &read) : 0;
    if (!read || count > 16) { if (count > 16) probe->limitStop = true; return false; }
    for (uint64_t i = 0; i < count && eagle_cutout_probe_ready(probe); i++) {
        uint64_t child = eagle_cutout_probe_read(probe, array, "objectAtIndex:", i, &read);
        bool tagRead = false;
        uint64_t tag = child && read ? eagle_cutout_probe_read(probe, child, "tag", 0, &tagRead) : 0;
        if (!child || !read || !tagRead || !eagle_aura_assign_dock_child(children, (NSInteger)tag, child)) return false;
        children->directChildren[i] = child;
    }
    children->childCount = count;
    children->outlineParent = children->outline ? dock : 0;
    children->glowParent = children->glow ? dock : 0;
    children->verified = eagle_cutout_probe_ready(probe);
    return children->verified;
}

static bool eagle_dock_bg_probe_order(EagleCutoutProbe *probe, uint64_t ownerLayer,
                                      uint64_t back, uint64_t front) {
    if (!ownerLayer || !back || !front || back == front) return false;
    EDB_LOCAL_OWNER(array, eagle_dock_bg_probe_object(probe, ownerLayer, "sublayers", true));
    bool read = false, backRead = false, frontRead = false;
    uint64_t count = array.object ? eagle_cutout_probe_read(probe, array.object, "count", 0, &read) : 0;
    if (count > 64) { probe->limitStop = true; return false; }
    if (!read || count < 2) return false;
    uint64_t a = eagle_cutout_probe_read(probe, array.object, "indexOfObjectIdenticalTo:", back, &backRead);
    uint64_t b = eagle_cutout_probe_read(probe, array.object, "indexOfObjectIdenticalTo:", front, &frontRead);
    return backRead && frontRead && a < count && b < count && a < b;
}

static EagleAuraDockIconPlane eagle_dock_bg_probe_plane(EagleCutoutProbe *probe,
    uint64_t dock, EagleAuraDockMaterial material, const EagleAuraDockChildren *children,
    EagleCutoutProbeOwner owners[EDBOwnerCount]) {
    EagleAuraDockIconPlane result = {.proc = probe->proc, .nativeDock = dock,
        .zPosition = NAN, .materialZPosition = NAN, .dockBranchZPosition = NAN, .artZPosition = NAN};
    if (!material.verified || !children->verified || !eagle_cutout_probe_responds(probe, dock, "dockListView")) return result;
    owners[EDBIcon0] = eagle_dock_bg_probe_object(probe, dock, "dockListView", false);
    result.iconList = owners[EDBIcon0].object;
    bool read = false;
    if (!eagle_dock_bg_probe_kind(probe, result.iconList, "SBIconListView", &read) || !read) return result;
    for (size_t i = 0; i < 3 && owners[EDBIcon0 + i].object && eagle_cutout_probe_ready(probe); i++) {
        uint64_t node = owners[EDBIcon0 + i].object;
        result.nodes[i] = node; result.count = i + 1;
        EDB_LOCAL_OWNER(parent, eagle_dock_bg_probe_object(probe, node, "superview", false));
        result.parents[i] = parent.object;
        result.hidden[i] = eagle_cutout_probe_read(probe, node, "isHidden", 0, &read) != 0;
        if (!read || !eagle_dock_bg_probe_struct(probe, node, "alpha", &result.alphas[i], sizeof(CGFloat)) ||
            !isfinite(result.alphas[i]) || result.alphas[i] < 0 || result.alphas[i] > 1) return result;
        if (parent.object == dock) { result.anchor = node; break; }
        if (!parent.object || parent.object == node) return result;
        if (i == 2) { probe->limitStop = true; return result; }
        owners[EDBIcon0 + i + 1] = parent; parent.object = 0;
    }
    bool anchorFound = false, materialFound = material.owner != dock;
    for (uint64_t i = 0; i < children->childCount; i++) {
        anchorFound |= children->directChildren[i] == result.anchor;
        materialFound |= children->directChildren[i] == material.material;
    }
    if (!result.anchor || !anchorFound || !materialFound || result.anchor == children->outline ||
        result.anchor == children->glow || result.anchor == children->outlineStaging ||
        result.anchor == children->glowStaging || result.anchor == children->outlineRollback ||
        result.anchor == children->glowRollback) return result;
    result.anchorLayer = eagle_cutout_probe_read(probe, result.anchor, "layer", 0, &read);
    if (!read || !result.anchorLayer || !eagle_dock_bg_probe_struct(probe, result.anchorLayer,
        "zPosition", &result.zPosition, sizeof(CGFloat)) || !isfinite(result.zPosition)) return result;
    if (material.layer == result.anchorLayer) result.materialZPosition = result.zPosition;
    else if (!eagle_dock_bg_probe_struct(probe, material.layer, "zPosition", &result.materialZPosition,
        sizeof(CGFloat)) || !isfinite(result.materialZPosition)) return result;
    uint64_t front = result.anchor, frontLayer = result.anchorLayer;
    CGFloat frontZ = result.zPosition;
    if (material.owner != dock) {
        front = material.dockBranch;
        uint64_t parent = eagle_cutout_probe_read(probe, front, "superview", 0, &read);
        if (!front || !read || parent != material.owner || !material.dockBranchLayer ||
            !eagle_dock_bg_probe_struct(probe, material.dockBranchLayer, "zPosition", &frontZ, sizeof(CGFloat)) ||
            !isfinite(frontZ)) return result;
        frontLayer = material.dockBranchLayer; result.dockBranchZPosition = frontZ;
    }
    if (material.material == front || material.layer == frontLayer) {
        if (material.owner != dock || material.material != result.anchor || material.layer != result.anchorLayer ||
            result.count < 2 || result.parents[result.count - 2] != material.material) return result;
        result.artHost = material.material; result.artAnchor = result.nodes[result.count - 2];
        result.artAnchorLayer = eagle_cutout_probe_read(probe, result.artAnchor, "layer", 0, &read);
        if (!read || !result.artAnchorLayer || !eagle_dock_bg_probe_struct(probe, result.artAnchorLayer,
            "zPosition", &result.artZPosition, sizeof(CGFloat)) || !isfinite(result.artZPosition) ||
            !eagle_dock_bg_probe_struct(probe, result.artHost, "bounds", &result.artFrame, sizeof(CGRect)) ||
            !isfinite(result.artFrame.origin.x) || !isfinite(result.artFrame.origin.y) ||
            !isfinite(result.artFrame.size.width) || !isfinite(result.artFrame.size.height) ||
            result.artFrame.size.width <= 0 || result.artFrame.size.height <= 0 ||
            fabs(result.artFrame.size.width - material.geometry.frame.size.width) > 0.0001 ||
            fabs(result.artFrame.size.height - material.geometry.frame.size.height) > 0.0001) return result;
        result.splitHosts = true;
    } else if (result.materialZPosition > frontZ || (result.materialZPosition == frontZ &&
        !eagle_dock_bg_probe_order(probe, material.ownerLayer, material.layer, frontLayer))) return result;
    result.verified = eagle_cutout_probe_ready(probe);
    return result;
}

static void eagle_dock_bg_probe_class(EagleCutoutProbe *probe, uint64_t object, const char *role) {
    if (!object || !eagle_cutout_probe_ready(probe)) return;
    uint64_t cls = RemoteArbCall(probe->proc, object_getClass, object);
    EagleCutoutProbeMethod method = eagle_cutout_probe_method(probe, cls, "description");
    uint64_t raw = eagle_cutout_probe_object_getter(method)
        ? eagle_cutout_probe_object(probe, cls, "description", false) : 0;
    EagleCutoutProbeString text = eagle_cutout_probe_string_snapshot(probe, raw);
    if (text.tooLong) probe->limitStop = true;
    eagle_aura_trace("dock.background.class",
        "inspectionOnly=1 role=%s classRead=%d copyContract=%d utf16=%llu tooLong=%d invalidUnicode=%d classJSON=%s",
        role, text.read, text.copyContract, (unsigned long long)text.length,
        text.tooLong, text.invalidUnicode, text.json);
}

// Paint observations belong to the verified wrapper, never to a newly admitted
// mutation target. This phase runs before the effect owner is acquired. The
// color and child-array scopes do not overlap: the existing ledger's peak
// remains eleven rights, including a child's Class.description raw+copy.
static void eagle_dock_bg_probe_paint(EagleCutoutProbe *probe, uint64_t material,
                                      uint64_t layer, uint64_t iconBranch) {
    if (!material || !layer || !iconBranch || !eagle_cutout_probe_ready(probe)) return;
    bool colorAPI = eagle_cutout_probe_responds(probe, material, "backgroundColor");
    EagleCutoutProbeMethod colorMethod = eagle_cutout_probe_method(probe, material, "backgroundColor");
    bool colorRead = false, colorKindRead = false, isColor = false;
    bool colorPresent = false;
    {
        EDB_LOCAL_OWNER(color, ((EagleCutoutProbeOwner){probe, 0}));
        if (colorAPI && eagle_cutout_probe_object_getter(colorMethod)) {
            color = eagle_dock_bg_probe_object(probe, material, "backgroundColor", false);
            colorRead = probe->lastObjectRead; colorPresent = color.object != 0;
            if (color.object && eagle_cutout_probe_ready(probe)) {
                isColor = eagle_dock_bg_probe_kind(probe, color.object, "UIColor", &colorKindRead);
                eagle_dock_bg_probe_class(probe, color.object, "backgroundColor");
            }
        }
    }
    eagle_aura_trace("dock.background.paint.color",
        "inspectionOnly=1 api=%d getterPresent=%d nargs=%llu kind=%c bytes=%zu abiObject=%d getterRead=%d present=%d kindRead=%d isUIColor=%d components=unknown setters=0",
        colorAPI, colorMethod.present, (unsigned long long)colorMethod.nargs,
        colorMethod.returnKind, colorMethod.returnBytes, eagle_cutout_probe_object_getter(colorMethod),
        colorRead, colorPresent, colorKindRead, isColor);

    bool contentsAPI = eagle_cutout_probe_responds(probe, layer, "contents");
    EagleCutoutProbeMethod contentsMethod = eagle_cutout_probe_method(probe, layer, "contents");
    bool contentsRead = false, contentsPresent = false;
    if (contentsAPI && eagle_cutout_probe_object_getter(contentsMethod)) {
        // contents can be a CGImage or another payload. Only inspect the
        // successfully read return bits for nil. Never retain, dereference,
        // describe, decode or write that value, even across call-local pools.
        contentsPresent = eagle_cutout_probe_read(probe, layer, "contents", 0, &contentsRead) != 0;
    }
    eagle_aura_trace("dock.background.paint.contents",
        "inspectionOnly=1 api=%d getterPresent=%d nargs=%llu kind=%c bytes=%zu abiObject=%d getterRead=%d present=%d payloadRead=0 setters=0",
        contentsAPI, contentsMethod.present, (unsigned long long)contentsMethod.nargs,
        contentsMethod.returnKind, contentsMethod.returnBytes, eagle_cutout_probe_object_getter(contentsMethod),
        contentsRead, contentsPresent);

    EDB_LOCAL_OWNER(array, eagle_dock_bg_probe_object(probe, material, "subviews", true));
    bool snapshotRead = probe->lastObjectRead;
    bool countRead = false;
    uint64_t count = array.object ? eagle_cutout_probe_read(probe, array.object, "count", 0, &countRead) : 0;
    uint64_t iconSkipped = 0, eagleSkipped = 0, candidates = 0, observed = 0;
    if (!countRead && eagle_cutout_probe_ready(probe)) probe->readStop = true;
    if (countRead && count > 16) probe->limitStop = true;
    for (uint64_t i = 0; countRead && count <= 16 && i < count && eagle_cutout_probe_ready(probe); i++) {
        bool childRead = false, tagRead = false;
        uint64_t child = eagle_cutout_probe_read(probe, array.object, "objectAtIndex:", i, &childRead);
        if (!childRead || !child) { if (eagle_cutout_probe_ready(probe)) probe->readStop = true; break; }
        // The known icon branch is skipped before ANY tag/class/view getter.
        if (child == iconBranch) { iconSkipped++; continue; }
        // This is only type classification, before sending any UIView tag
        // getter. Tagged Eagle views still receive no descriptive details.
        bool viewRead = false;
        bool isView = eagle_dock_bg_probe_kind(probe, child, "UIView", &viewRead);
        if (!viewRead || !isView) { if (eagle_cutout_probe_ready(probe)) probe->readStop = true; break; }
        uint64_t tag = eagle_cutout_probe_read(probe, child, "tag", 0, &tagRead);
        if (!tagRead) break;
        if (eagle_aura_is_dock_tag((NSInteger)tag)) { eagleSkipped++; continue; }
        candidates++;
        if (candidates > 4) { probe->limitStop = true; break; }
        bool parentRead = false, windowRead = false, ownerWindowRead = false, effectKindRead = false;
        uint64_t parent = eagle_cutout_probe_read(probe, child, "superview", 0, &parentRead);
        uint64_t window = eagle_cutout_probe_read(probe, child, "window", 0, &windowRead);
        uint64_t ownerWindow = eagle_cutout_probe_read(probe, material, "window", 0, &ownerWindowRead);
        CGRect frame = CGRectZero;
        bool frameRead = eagle_dock_bg_probe_struct(probe, child, "frame", &frame, sizeof(frame));
        bool finiteFrame = frameRead && isfinite(frame.origin.x) && isfinite(frame.origin.y) &&
            isfinite(frame.size.width) && isfinite(frame.size.height);
        bool hiddenRead = false;
        bool hidden = eagle_cutout_probe_read(probe, child, "isHidden", 0, &hiddenRead) != 0;
        CGFloat alpha = NAN;
        bool alphaRead = eagle_dock_bg_probe_struct(probe, child, "alpha", &alpha, sizeof(alpha));
        bool alphaFinite = alphaRead && isfinite(alpha);
        bool isEffect = eagle_dock_bg_probe_kind(probe, child, "UIVisualEffectView", &effectKindRead);
        char role[32]; snprintf(role, sizeof(role), "paint-child-%llu", (unsigned long long)observed);
        eagle_dock_bg_probe_class(probe, child, role);
        eagle_aura_trace("dock.background.paint.child",
            "inspectionOnly=1 index=%llu classRole=%s parentRead=%d parentMatch=%d windowRead=%d ownerWindowRead=%d windowPresent=%d windowMatch=%d frameRead=%d finiteFrame=%d x=%.3f y=%.3f width=%.3f height=%.3f hiddenRead=%d hidden=%d alphaRead=%d alphaFinite=%d alpha=%.6f effectKindRead=%d isUIVisualEffectView=%d writeTarget=0 setters=0",
            (unsigned long long)i, role, parentRead, parentRead && parent == material,
            windowRead, ownerWindowRead, window != 0,
            windowRead && ownerWindowRead && window && window == ownerWindow,
            frameRead, finiteFrame, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
            hiddenRead, hidden, alphaRead, alphaFinite, alpha, effectKindRead, isEffect);
        observed++;
    }
    eagle_aura_trace("dock.background.paint.children",
        "inspectionOnly=1 snapshotRead=%d snapshotPresent=%d countRead=%d total=%llu iconSkipped=%llu eagleSkipped=%llu candidates=%llu observed=%llu graphicsLimit=4 directOnly=1 writeTargets=0",
        snapshotRead, array.object != 0, countRead, (unsigned long long)count,
        (unsigned long long)iconSkipped, (unsigned long long)eagleSkipped,
        (unsigned long long)candidates, (unsigned long long)observed);
}

// Direct CALayer observations only. UIView-backed layers are identity exclusions;
// no observed layer becomes a write target, and no payload is retained/decoded.
// This local ABI guard is intentionally limited to three public CALayer getters.
// It does not change the shared scalar/object ABI classifier.
static bool eagle_dock_bg_probe_layer_base_getter(EagleCutoutProbe *probe,
    uint64_t layer, const char *selector) {
    char expected = !strcmp(selector, "backgroundColor") ? '^' :
        ((!strcmp(selector, "frame") || !strcmp(selector, "bounds")) ? '{' : '?');
    if (expected == '?' || !layer || !eagle_cutout_probe_ready(probe)) return false;
    RemoteCall *proc = probe->proc;
    uint64_t base = eagle_cached_class(proc, "CALayer"), cls = RemoteArbCall(proc, object_getClass, layer);
    uint64_t sel = eagle_cached_sel(proc, selector);
    uint64_t publicMethod = base && eagle_cutout_probe_ready(probe)
        ? RemoteArbCall(proc, class_getInstanceMethod, base, sel) : 0;
    uint64_t actualMethod = cls && eagle_cutout_probe_ready(probe)
        ? RemoteArbCall(proc, class_getInstanceMethod, cls, sel) : 0;
    if (!publicMethod || actualMethod != publicMethod || !eagle_cutout_probe_ready(probe) ||
        RemoteArbCall(proc, method_getNumberOfArguments, actualMethod) != 2) return false;
    uint64_t encoding = 0; bool matches = false;
    @try {
        if (eagle_cutout_probe_ready(probe)) encoding = RemoteArbCall(proc, method_copyReturnType, actualMethod);
        if (encoding && eagle_cutout_probe_ready(probe)) {
            uint64_t found = RemoteArbCall(proc, memchr, encoding, expected, 1);
            matches = found == encoding && proc.healthy && !proc.lastCallTimedOut;
        }
    } @finally {
        if (encoding) {
            if (proc.healthy && !proc.lastCallTimedOut) RemoteArbCall(proc, free, encoding);
            else probe->cleanupUnverified++;
        }
    }
    return matches && eagle_cutout_probe_ready(probe);
}

static bool eagle_dock_bg_probe_layer_fields(EagleCutoutProbe *probe,
    uint64_t layer, const char *role) {
    if (!layer || !eagle_cutout_probe_ready(probe)) return false;
    if (probe->held > 9) { probe->limitStop = true; return false; }
    // Typed class snapshot adds two rights; callers hold at most one array
    // above the eight persistent rights. Drop strings before other +1s.
    eagle_dock_bg_probe_class(probe, layer, role);
    bool bgABI = eagle_dock_bg_probe_layer_base_getter(probe, layer, "backgroundColor");
    bool bgRead = false, contentsRead = false, maskRead = false, hiddenRead = false;
    bool bg = bgABI && eagle_cutout_probe_read(probe, layer, "backgroundColor", 0, &bgRead) != 0;
    EagleCutoutProbeMethod contents = eagle_cutout_probe_method(probe, layer, "contents");
    EagleCutoutProbeMethod mask = eagle_cutout_probe_method(probe, layer, "mask");
    EagleCutoutProbeMethod hidden = eagle_cutout_probe_method(probe, layer, "isHidden");
    EagleCutoutProbeMethod opacity = eagle_cutout_probe_method(probe, layer, "opacity");
    bool contentsABI = eagle_cutout_probe_object_getter(contents), maskABI = eagle_cutout_probe_object_getter(mask);
    bool hiddenABI = hidden.present && hidden.returnKnown && hidden.nargs == 2 && hidden.returnBytes == sizeof(BOOL) &&
        (hidden.returnKind == 'B' || hidden.returnKind == 'c' || hidden.returnKind == 'C');
    bool opacityABI = opacity.present && opacity.returnKnown && opacity.nargs == 2 &&
        opacity.returnKind == @encode(float)[0] && opacity.returnBytes == sizeof(float);
    bool contentsPresent = contentsABI && eagle_cutout_probe_read(probe, layer, "contents", 0, &contentsRead) != 0;
    bool maskPresent = maskABI && eagle_cutout_probe_read(probe, layer, "mask", 0, &maskRead) != 0;
    bool isHidden = hiddenABI && eagle_cutout_probe_read(probe, layer, "isHidden", 0, &hiddenRead) != 0;
    float opacityValue = NAN;
    bool opacityRead = opacityABI && eagle_dock_bg_probe_struct(probe, layer, "opacity", &opacityValue, sizeof(opacityValue));
    CGRect frame = CGRectZero, bounds = CGRectZero;
    bool frameABI = eagle_dock_bg_probe_layer_base_getter(probe, layer, "frame");
    bool boundsABI = eagle_dock_bg_probe_layer_base_getter(probe, layer, "bounds");
    bool frameRead = frameABI && eagle_dock_bg_probe_struct(probe, layer, "frame", &frame, sizeof(frame));
    bool boundsRead = boundsABI && eagle_dock_bg_probe_struct(probe, layer, "bounds", &bounds, sizeof(bounds));
    bool frameFinite = frameRead && isfinite(frame.origin.x) && isfinite(frame.origin.y) && isfinite(frame.size.width) && isfinite(frame.size.height);
    bool boundsFinite = boundsRead && isfinite(bounds.origin.x) && isfinite(bounds.origin.y) && isfinite(bounds.size.width) && isfinite(bounds.size.height);
    eagle_aura_trace("dock.background.layer.fields",
        "inspectionOnly=1 role=%s backgroundBaseGuard=%d backgroundPointerBytesCompiler=%zu backgroundRead=%d backgroundPresent=%d contentsABI=%d contentsRead=%d contentsPresent=%d maskABI=%d maskRead=%d maskPresent=%d hiddenABI=%d hiddenRead=%d hidden=%d opacityABI=%d opacityRead=%d opacityFinite=%d opacity=%.6f frameBaseGuard=%d frameBytesCompiler=%zu frameRead=%d frameFinite=%d x=%.3f y=%.3f width=%.3f height=%.3f boundsBaseGuard=%d boundsRead=%d boundsFinite=%d boundsX=%.3f boundsY=%.3f boundsWidth=%.3f boundsHeight=%.3f payloadRead=0 writeTarget=0 setters=0",
        role, bgABI, sizeof(void *), bgRead, bg, contentsABI, contentsRead, contentsPresent,
        maskABI, maskRead, maskPresent, hiddenABI, hiddenRead, isHidden, opacityABI, opacityRead,
        opacityRead && isfinite(opacityValue), (double)opacityValue, frameABI, sizeof(CGRect), frameRead, frameFinite,
        frame.origin.x, frame.origin.y, frame.size.width, frame.size.height, boundsABI, boundsRead, boundsFinite,
        bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height);
    bool complete = bgRead && contentsRead && maskRead && hiddenRead && opacityRead && frameRead && boundsRead;
    if (!complete && probe->proc.healthy && !probe->proc.lastCallTimedOut && !probe->budgetStop) probe->readStop = true;
    return complete && eagle_cutout_probe_ready(probe);
}

typedef struct {
    uint64_t known[16], observed[4];
    size_t knownCount, observedCount, skipped, roots;
    size_t knownSkipped[2], duplicateSkipped[2], directCount[2];
    bool countRead[2];
} EagleDockLayerObservation;

static bool eagle_dock_bg_probe_layer_add(EagleCutoutProbe *probe,
    EagleDockLayerObservation *scan, uint64_t layer) {
    if (!layer) { probe->readStop = true; return false; }
    for (size_t i = 0; i < scan->knownCount; i++) if (scan->known[i] == layer) return true;
    if (scan->knownCount == 16) { probe->limitStop = true; return false; }
    scan->known[scan->knownCount++] = layer; return true;
}

static bool eagle_dock_bg_probe_view_layers(EagleCutoutProbe *probe,
    EagleDockLayerObservation *scan, uint64_t view, uint64_t material,
    uint64_t materialLayer, uint64_t iconBranch, uint64_t iconLayer) {
    EDB_LOCAL_OWNER(array, eagle_dock_bg_probe_object(probe, view, "subviews", true));
    bool read = false;
    uint64_t count = array.object ? eagle_cutout_probe_read(probe, array.object, "count", 0, &read) : 0;
    if (!read) { if (!probe->budgetStop) probe->readStop = true; return false; }
    if (count > 16) { probe->limitStop = true; return false; }
    for (uint64_t i = 0; i < count && eagle_cutout_probe_ready(probe); i++) {
        uint64_t child = eagle_cutout_probe_read(probe, array.object, "objectAtIndex:", i, &read);
        if (!read || !child) { if (!probe->budgetStop) probe->readStop = true; return false; }
        // Known icon/material identities are excluded before ANY new getter.
        uint64_t layer = child == iconBranch ? iconLayer : (child == material ? materialLayer : 0);
        if (!layer) {
            bool kindRead = false;
            if (!eagle_dock_bg_probe_kind(probe, child, "UIView", &kindRead) || !kindRead) { probe->readStop = true; return false; }
            EagleCutoutProbeMethod getter = eagle_cutout_probe_method(probe, child, "layer");
            if (!eagle_cutout_probe_object_getter(getter)) { probe->readStop = true; return false; }
            // Identity mapping only, including Eagle views. No tag, class
            // description, paint or geometry is requested from those views.
            layer = eagle_cutout_probe_read(probe, child, "layer", 0, &read);
            if (!read || !layer) { if (!probe->budgetStop) probe->readStop = true; return false; }
        }
        if (!eagle_dock_bg_probe_layer_add(probe, scan, layer)) return false;
    }
    return eagle_cutout_probe_ready(probe);
}

// A bounded CA-parent observation only. It never identifies a paint source or
// promotes a layer to a write target. The icon/root IDs remain alive through
// the already-owned UIViews and their readonly,strong backing layers.
static void eagle_dock_bg_probe_layer_relation(EagleCutoutProbe *probe,
    uint64_t candidate, uint64_t root, uint64_t iconLayer, size_t rootIndex,
    bool *outAncestor) {
    EagleCutoutProbeOwner parents[4] = {0};
    for (size_t i = 0; i < 4; i++) parents[i].probe = probe;
    uint64_t nodes[4] = {0}, edges[4] = {0};
    size_t depth = 0;
    const char *classification = "unknown", *reason = "not-started";
    bool beforeRead = false, afterRead = false, beforeRoot = false, afterRoot = false, edgesStable = true;
    bool reachedCandidate = false, reachedRoot = false;
    int cleanupBefore = probe->cleanupUnverified;
    @try {
        do {
            if (!candidate || !root || !iconLayer || candidate == root || candidate == iconLayer ||
                !eagle_cutout_probe_ready(probe)) { reason = "invalid-or-stopped"; break; }
            EagleCutoutProbeMethod getter = eagle_cutout_probe_method(probe, candidate, "superlayer");
            if (!eagle_cutout_probe_object_getter(getter)) { probe->readStop = true; reason = "candidate-parent-abi"; break; }
            uint64_t candidateParent = eagle_cutout_probe_read(probe, candidate, "superlayer", 0, &beforeRead);
            beforeRoot = beforeRead && candidateParent == root;
            if (!beforeRoot) { probe->readStop = true; reason = "candidate-root-before"; break; }
            uint64_t node = iconLayer;
            for (size_t i = 0; i < 4 && eagle_cutout_probe_ready(probe); i++) {
                // Existing object helper temporarily holds an operation and its
                // retained result. Reserve both rights before requesting it.
                if (probe->held > 9) { probe->limitStop = true; reason = "owner-budget"; break; }
                getter = eagle_cutout_probe_method(probe, node, "superlayer");
                if (!eagle_cutout_probe_object_getter(getter)) { probe->readStop = true; reason = "parent-abi"; break; }
                nodes[i] = node;
                int unknownBefore = probe->cleanupUnverified;
                parents[i] = eagle_dock_bg_probe_object(probe, node, "superlayer", false);
                if (!probe->lastObjectRead) {
                    // The existing getter/retain helper cannot distinguish a
                    // lost positive retain result from an earlier failed read.
                    // Mark uncertainty, never release an unreturned identity.
                    if (!probe->budgetStop && probe->cleanupUnverified == unknownBefore)
                        probe->cleanupUnverified++;
                    reason = "parent-read"; break;
                }
                if (!parents[i].object) { probe->readStop = true; reason = "nil-before-root"; break; }
                edges[i] = parents[i].object; depth = i + 1;
                bool kindRead = false;
                if (!eagle_dock_bg_probe_kind(probe, edges[i], "CALayer", &kindRead) || !kindRead) { probe->readStop = true; reason = "parent-kind"; break; }
                bool cycle = edges[i] == iconLayer;
                for (size_t j = 0; j < i; j++) cycle |= edges[j] == edges[i];
                if (cycle) { probe->readStop = true; reason = "cycle"; break; }
                if (edges[i] == candidate) { reachedCandidate = true; reason = "candidate-reached"; break; }
                if (edges[i] == root) { reachedRoot = true; reason = "root-reached"; break; }
                node = edges[i];
                if (i == 3) { probe->limitStop = true; reason = "parent-depth"; }
            }
            if ((!reachedCandidate && !reachedRoot) || !eagle_cutout_probe_ready(probe)) break;
            // Every captured node and edge stays owned for these comparisons.
            // Revalidation is a second bounded observation, not an atomic lock.
            for (size_t i = 0; i < depth && eagle_cutout_probe_ready(probe); i++) {
                bool read = false;
                uint64_t current = eagle_cutout_probe_read(probe, nodes[i], "superlayer", 0, &read);
                if (!read || current != edges[i]) { edgesStable = false; probe->readStop = true; reason = "edge-changed"; break; }
            }
            if (!edgesStable || !eagle_cutout_probe_ready(probe)) break;
            candidateParent = eagle_cutout_probe_read(probe, candidate, "superlayer", 0, &afterRead);
            afterRoot = afterRead && candidateParent == root;
            if (!afterRoot) { probe->readStop = true; reason = "candidate-root-after"; break; }
            classification = reachedCandidate ? "ancestor" : "rootReachedWithoutCandidate";
            reason = "revalidated";
        } while (0);
    } @finally {
        for (size_t i = 4; i > 0; i--) eagle_cutout_probe_drop(&parents[i - 1]);
        if (probe->cleanupUnverified != cleanupBefore) {
            classification = "unknown"; reason = "cleanup-unverified";
        } else if (!probe->proc.healthy || probe->proc.lastCallTimedOut) {
            classification = "unknown"; reason = "process-unavailable";
        }
        if (probe->budgetStop && !strcmp(classification, "unknown")) reason = "main-budget";
        if (outAncestor) *outAncestor = !strcmp(classification, "ancestor");
        eagle_aura_trace("dock.background.layer.relation",
            "inspectionOnly=1 rootIndex=%zu candidateObserved=1 classification=%s reason=%s parentDepth=%zu parentLimit=4 candidateBeforeRead=%d candidateBeforeRoot=%d candidateAfterRead=%d candidateAfterRoot=%d edgesRevalidated=%d atomicSnapshot=0 paintIndependence=unknown writeTarget=0 setters=0",
            rootIndex, classification, reason, depth, beforeRead, beforeRoot, afterRead, afterRoot,
            afterRead && edgesStable && (reachedCandidate || reachedRoot));
    }
}

// One direct child of the confirmed icon-ancestor multilayer. Identity compare to
// the icon layer costs nothing; a non-icon child gets a minimal paint probe (does it
// carry a backgroundColor or contents?) plus its class, so a glass-painting sibling
// can be told apart from the icon host. Paint presence is read first so a late budget
// cutoff still yields the decisive signal. Returns whether a non-icon child paints.
// No geometry, no retain of the child, no write target, no setter.
static bool eagle_dock_bg_probe_multilayer_child(EagleCutoutProbe *probe,
    uint64_t child, size_t index, bool isIconLayer) {
    if (!child) return false;
    if (isIconLayer) {
        eagle_aura_trace("dock.background.multilayer.child",
            "inspectionOnly=1 index=%zu isIconLayer=1 paintProbed=0 backgroundRead=0 backgroundPresent=0 contentsRead=0 contentsPresent=0 writeTarget=0 setters=0",
            index);
        return false;
    }
    if (!eagle_cutout_probe_ready(probe) || probe->held > 9) {
        eagle_aura_trace("dock.background.multilayer.child",
            "inspectionOnly=1 index=%zu isIconLayer=0 paintProbed=0 reason=stopped-or-owner-cap backgroundRead=0 backgroundPresent=0 contentsRead=0 contentsPresent=0 writeTarget=0 setters=0",
            index);
        return false;
    }
    bool bgABI = eagle_dock_bg_probe_layer_base_getter(probe, child, "backgroundColor");
    bool bgRead = false;
    bool bg = bgABI && eagle_cutout_probe_read(probe, child, "backgroundColor", 0, &bgRead) != 0;
    EagleCutoutProbeMethod contents = eagle_cutout_probe_method(probe, child, "contents");
    bool contentsABI = eagle_cutout_probe_object_getter(contents);
    bool contentsRead = false;
    bool contentsPresent = contentsABI && eagle_cutout_probe_read(probe, child, "contents", 0, &contentsRead) != 0;
    char role[40]; snprintf(role, sizeof(role), "multilayer-child-%zu", index);
    eagle_dock_bg_probe_class(probe, child, role);
    eagle_aura_trace("dock.background.multilayer.child",
        "inspectionOnly=1 index=%zu isIconLayer=0 paintProbed=1 backgroundABI=%d backgroundRead=%d backgroundPresent=%d contentsABI=%d contentsRead=%d contentsPresent=%d writeTarget=0 setters=0",
        index, bgABI, bgRead, bg, contentsABI, contentsRead, contentsPresent);
    return (bg || contentsPresent);
}

// Descends one level into the confirmed icon-ancestor multilayer to separate the
// icon-bearing child from any sibling that actually paints. Bounded and budget-
// guarded: one borrowed sublayers array, at most eight children scanned, at most
// three non-icon paint probes, and it yields the moment the shared main-call budget
// or the owner ceiling is near. Read-only; no layer becomes a write target, no
// existing cap (main calls, owner ceiling, direct/unknown limits) is widened.
static void eagle_dock_bg_probe_descend(EagleCutoutProbe *probe,
    uint64_t candidate, uint64_t iconLayer) {
    if (!candidate || !iconLayer || !eagle_cutout_probe_ready(probe)) return;
    if (probe->held > 9 || gEagleRuntimeCache.mainCallCount + 24 > kEagleMainCallLimit) {
        eagle_aura_trace("dock.background.multilayer.end",
            "inspectionOnly=1 reason=budget-reserved total=0 scanned=0 paintProbed=0 iconChildFound=0 paintingNonIconChild=0 truncated=0 mainCalls=%u held=%d budgetStop=%d limitStop=%d readStop=%d writeTargets=0 setters=0",
            gEagleRuntimeCache.mainCallCount, probe->held, probe->budgetStop, probe->limitStop, probe->readStop);
        return;
    }
    size_t scanned = 0, paintProbed = 0;
    bool iconFound = false, paintingNonIcon = false, truncated = false;
    uint64_t total = 0;
    {
        EDB_LOCAL_OWNER(array, eagle_dock_bg_probe_object(probe, candidate, "sublayers", true));
        bool arrayRead = probe->lastObjectRead, read = false;
        total = array.object ? eagle_cutout_probe_read(probe, array.object, "count", 0, &read) : 0;
        if (arrayRead && (!array.object || read)) {
            if (total > 16) { probe->limitStop = true; truncated = true; }
            for (uint64_t i = 0; i < total && i < 8 && eagle_cutout_probe_ready(probe); i++) {
                if (gEagleRuntimeCache.mainCallCount + 8 > kEagleMainCallLimit) { truncated = true; break; }
                uint64_t child = eagle_cutout_probe_read(probe, array.object, "objectAtIndex:", i, &read);
                if (!read || !child) { if (!probe->budgetStop) probe->readStop = true; break; }
                bool isIcon = child == iconLayer;
                if (isIcon) { iconFound = true; }
                else {
                    if (paintProbed >= 3) { truncated = true; continue; }
                    paintProbed++;
                }
                bool paints = eagle_dock_bg_probe_multilayer_child(probe, child, (size_t)i, isIcon);
                if (!isIcon && paints) paintingNonIcon = true;
                scanned++;
            }
        } else if (!probe->budgetStop) {
            probe->readStop = true;
        }
    }
    eagle_aura_trace("dock.background.multilayer.end",
        "inspectionOnly=1 reason=scanned total=%llu scanned=%zu paintProbed=%zu iconChildFound=%d paintingNonIconChild=%d truncated=%d mainCalls=%u held=%d budgetStop=%d limitStop=%d readStop=%d writeTargets=0 setters=0",
        (unsigned long long)total, scanned, paintProbed, iconFound, paintingNonIcon, truncated,
        gEagleRuntimeCache.mainCallCount, probe->held, probe->budgetStop, probe->limitStop, probe->readStop);
}

static void eagle_dock_bg_probe_layers(EagleCutoutProbe *probe, uint64_t dock,
    uint64_t material, uint64_t materialLayer, uint64_t iconBranch, uint64_t iconLayer) {
    if (!eagle_cutout_probe_ready(probe)) return;
    if (!dock || !material || !materialLayer || !iconBranch || !iconLayer) { probe->readStop = true; return; }
    EagleDockLayerObservation scan = {0};
    EDB_LOCAL_OWNER(relationCandidate, ((EagleCutoutProbeOwner){probe, 0}));
    uint64_t relationRoot = 0; size_t relationRootIndex = 0; bool relationAttempted = false;
    if (probe->held > 8) {
        probe->limitStop = true;
        eagle_aura_trace("dock.background.layers.end", "inspectionOnly=1 reason=persistent-owner-cap observed=%d cap=8 writeTargets=0", probe->held);
        return;
    }
    @try {
        do {
            EagleCutoutProbeMethod getter = eagle_cutout_probe_method(probe, dock, "layer");
            bool read = false;
            uint64_t dockLayer = eagle_cutout_probe_object_getter(getter)
                ? eagle_cutout_probe_read(probe, dock, "layer", 0, &read) : 0;
            bool kindRead = false;
            if (!read || !dockLayer || !eagle_dock_bg_probe_kind(probe, dockLayer, "CALayer", &kindRead) || !kindRead) { probe->readStop = true; break; }
            // readonly,strong UIView.layer keeps this borrowed root alive.
            uint64_t layers[2] = {materialLayer, dockLayer}, views[2] = {material, dock};
            const char *names[2] = {"material", "dock"};
            if (!eagle_dock_bg_probe_layer_add(probe, &scan, materialLayer) ||
                !eagle_dock_bg_probe_layer_add(probe, &scan, iconLayer)) break;
            for (size_t i = 0; i < 2 && eagle_cutout_probe_ready(probe); i++) {
                if (i && layers[i] == layers[0]) continue;
                char role[32]; snprintf(role, sizeof(role), "%s-layer-root", names[i]);
                if (!eagle_dock_bg_probe_layer_fields(probe, layers[i], role)) break;
                scan.roots++;
            }
            if (scan.roots != (dockLayer == materialLayer ? 1 : 2) || !eagle_cutout_probe_ready(probe)) break;
            // Snapshots do not overlap; IDs are compared only after they drop.
            if (!eagle_dock_bg_probe_view_layers(probe, &scan, material, material, materialLayer, iconBranch, iconLayer) ||
                !eagle_dock_bg_probe_view_layers(probe, &scan, dock, material, materialLayer, iconBranch, iconLayer)) {
                if (!probe->budgetStop && !probe->limitStop) probe->readStop = true;
                break;
            }
            for (size_t root = 0; root < 2 && eagle_cutout_probe_ready(probe); root++) {
                if (root && layers[root] == layers[0]) continue;
                EDB_LOCAL_OWNER(array, eagle_dock_bg_probe_object(probe, layers[root], "sublayers", true));
                bool arrayRead = probe->lastObjectRead;
                uint64_t count = array.object ? eagle_cutout_probe_read(probe, array.object, "count", 0, &read) : 0;
                scan.countRead[root] = arrayRead && (!array.object || read);
                scan.directCount[root] = count;
                if (!arrayRead || (array.object && !read)) { if (!probe->budgetStop) probe->readStop = true; break; }
                if (count > 16) { probe->limitStop = true; break; }
                for (uint64_t index = 0; index < count && eagle_cutout_probe_ready(probe); index++) {
                    uint64_t layer = eagle_cutout_probe_read(probe, array.object, "objectAtIndex:", index, &read);
                    if (!read || !layer) { if (!probe->budgetStop) probe->readStop = true; break; }
                    bool known = false, duplicate = false;
                    for (size_t i = 0; i < scan.knownCount; i++) known |= scan.known[i] == layer;
                    for (size_t i = 0; i < scan.observedCount; i++) duplicate |= scan.observed[i] == layer;
                    if (known || duplicate) {
                        scan.skipped++;
                        if (known) scan.knownSkipped[root]++; else scan.duplicateSkipped[root]++;
                        continue;
                    }
                    if (scan.observedCount == 4) { probe->limitStop = true; return; }
                    bool layerRead = false;
                    if (!eagle_dock_bg_probe_kind(probe, layer, "CALayer", &layerRead) || !layerRead) { probe->readStop = true; return; }
                    scan.observed[scan.observedCount++] = layer;
                    char role[32]; snprintf(role, sizeof(role), "%s-direct-layer-%zu", names[root], scan.observedCount - 1);
                    if (!eagle_dock_bg_probe_layer_fields(probe, layer, role)) return;
                    if (!relationCandidate.object) {
                        if (probe->held >= 11) { probe->limitStop = true; return; }
                        relationCandidate = eagle_cutout_probe_own(probe, layer, false);
                        if (!relationCandidate.object) {
                            probe->cleanupUnverified++; probe->readStop = true; return;
                        }
                        relationRoot = layers[root]; relationRootIndex = root;
                    }
                }
            }
            // Array snapshots have left their lexical scopes before any chain
            // capture, keeping the existing11-right ceiling conservative.
            if (relationCandidate.object && eagle_cutout_probe_ready(probe)) {
                relationAttempted = true;
                bool relationAncestor = false;
                eagle_dock_bg_probe_layer_relation(probe, relationCandidate.object,
                    relationRoot, iconLayer, relationRootIndex, &relationAncestor);
                if (relationAncestor && eagle_cutout_probe_ready(probe))
                    eagle_dock_bg_probe_descend(probe, relationCandidate.object, iconLayer);
            }
        } while (0);
    } @finally {
        eagle_cutout_probe_drop(&relationCandidate);
        if (relationRoot && !relationAttempted)
            eagle_aura_trace("dock.background.layer.relation", "inspectionOnly=1 rootIndex=%zu candidateObserved=1 classification=unknown reason=scan-stopped parentDepth=0 parentLimit=4 atomicSnapshot=0 paintIndependence=unknown writeTarget=0 setters=0", relationRootIndex);
        eagle_aura_trace("dock.background.layers.end", "inspectionOnly=1 roots=%zu knownLayerIDs=%zu skippedKnown=%zu unknownObserved=%zu unknownLimit=4 directLimit=16 budgetStop=%d limitStop=%d readStop=%d mainCalls=%u materialCountRead=%d materialTotal=%zu materialKnownSkip=%zu materialDuplicate=%zu dockCountRead=%d dockTotal=%zu dockKnownSkip=%zu dockDuplicate=%zu relationCandidates=%d relationLimit=1 payloadRead=0 writeTargets=0 setters=0",
            scan.roots, scan.knownCount, scan.skipped, scan.observedCount, probe->budgetStop, probe->limitStop, probe->readStop, gEagleRuntimeCache.mainCallCount,
            scan.countRead[0], scan.directCount[0], scan.knownSkipped[0], scan.duplicateSkipped[0],
            scan.countRead[1], scan.directCount[1], scan.knownSkipped[1], scan.duplicateSkipped[1], relationRoot != 0);
    }
}

// Status is inspection execution only, never support or a hidden/applied flag.
int eagle_probe_dock_background(RemoteCall *proc) {
    if (!proc || !proc.creatingExtraThread) return -1;
    if (rc_runtime_ios_major_version() != 27) return -2;
    if (!proc.healthy || proc.lastCallTimedOut) return -3;
    EagleRuntimeOperationScope operationScope __attribute__((cleanup(eagle_runtime_operation_leave))) = eagle_runtime_operation_enter(proc);
    EagleIOS27DockDispatchScope dispatchScope __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) = eagle_ios27_dock_dispatch_enter(true);
    EagleCutoutProbe probe = {.proc = proc, .windowIndex = -1};
    EagleCutoutProbeOwner owners[EDBOwnerCount] = {0};
    for (size_t i = 0; i < EDBOwnerCount; i++) owners[i].probe = &probe;
    int result = 0; bool dockVerified = false, materialVerified = false, planeVerified = false;
    size_t materialDepth = 0;
    eagle_aura_trace("dock.background.begin", "inspectionOnly=1 os=27 setters=0 hiddenOperation=0");
    @try {
        do {
            owners[EDBDock] = eagle_dock_bg_probe_find(&probe);
            uint64_t dock = owners[EDBDock].object;
            dockVerified = dock && eagle_cutout_probe_ready(&probe);
            if (!dockVerified) break;
            EagleAuraDockMaterial material = eagle_dock_bg_probe_material(&probe, dock, owners, &materialDepth);
            materialVerified = material.verified;
            if (!materialVerified || !eagle_cutout_probe_ready(&probe)) break;
            EagleAuraDockIconPlane plane = {0};
            {
                EDB_LOCAL_OWNER(childrenArray, eagle_dock_bg_probe_object(&probe, dock, "subviews", true));
                EagleAuraDockChildren children;
                if (!eagle_dock_bg_probe_children(&probe, dock, childrenArray.object, &children)) break;
                plane = eagle_dock_bg_probe_plane(&probe, dock, material, &children, owners);
                planeVerified = plane.verified;
            }
            eagle_aura_trace("dock.background.target",
                "inspectionOnly=1 materialVerified=%d iconsVerified=%d ancestorDepth=%zu iconDepth=%zu materialIsAnchor=%d layerIsAnchor=%d splitHosts=%d width=%.3f height=%.3f radius=%.3f",
                materialVerified, planeVerified, materialDepth, plane.count,
                material.material == plane.anchor, material.layer == plane.anchorLayer, plane.splitHosts,
                material.geometry.frame.size.width, material.geometry.frame.size.height, material.geometry.cornerRadius);
            if (!planeVerified || !eagle_cutout_probe_ready(&probe)) break;
            eagle_dock_bg_probe_class(&probe, material.material, "material");
            eagle_dock_bg_probe_class(&probe, material.layer, "layer");
            bool hiddenRead = false, alphaRead = false, effectClassRead = false;
            bool hidden = eagle_cutout_probe_read(&probe, material.material, "isHidden", 0, &hiddenRead) != 0;
            CGFloat alpha = NAN;
            alphaRead = eagle_dock_bg_probe_struct(&probe, material.material, "alpha", &alpha, sizeof(alpha));
            bool isEffectView = eagle_dock_bg_probe_kind(&probe, material.material, "UIVisualEffectView", &effectClassRead);
            eagle_aura_trace("dock.background.view",
                "inspectionOnly=1 hiddenRead=%d hidden=%d alphaRead=%d alpha=%.6f effectViewRead=%d isUIVisualEffectView=%d",
                hiddenRead, hidden, alphaRead, alpha, effectClassRead, isEffectView);
            eagle_dock_bg_probe_paint(&probe, material.material, material.layer,
                plane.splitHosts ? plane.artAnchor : plane.anchor);
            eagle_dock_bg_probe_layers(&probe, dock, material.material, material.layer,
                plane.splitHosts ? plane.artAnchor : plane.anchor,
                plane.splitHosts ? plane.artAnchorLayer : plane.anchorLayer);
            bool renderAPI = eagle_cutout_probe_responds(&probe, material.layer, "renderMode");
            EagleCutoutProbeMethod render = eagle_cutout_probe_method(&probe, material.layer, "renderMode");
            EagleCutoutProbeString renderText = {0}; memcpy(renderText.json, "null", 5);
            bool renderRead = false;
            if (renderAPI && eagle_cutout_probe_object_getter(render)) {
                uint64_t raw = eagle_cutout_probe_object(&probe, material.layer, "renderMode", false);
                renderRead = probe.lastObjectRead;
                renderText = eagle_cutout_probe_string_snapshot(&probe, raw);
                if (renderText.tooLong) probe.limitStop = true;
            }
            eagle_aura_trace("dock.background.renderMode",
                "inspectionOnly=1 api=%d getterPresent=%d nargs=%llu kind=%c bytes=%zu abiObject=%d getterRead=%d present=%d stringRead=%d tooLong=%d valueJSON=%s",
                renderAPI, render.present, (unsigned long long)render.nargs, render.returnKind,
                render.returnBytes, eagle_cutout_probe_object_getter(render), renderRead, renderText.present,
                renderText.read, renderText.tooLong, renderText.json);
            bool effectAPI = isEffectView && eagle_cutout_probe_responds(&probe, material.material, "effect");
            bool setterAPI = isEffectView && eagle_cutout_probe_responds(&probe, material.material, "setEffect:");
            EagleCutoutProbeMethod effect = isEffectView
                ? eagle_cutout_probe_method(&probe, material.material, "effect") : (EagleCutoutProbeMethod){.returnKind = '?'};
            bool effectRead = false, valueClassRead = false, isEffect = false;
            if (effectAPI && eagle_cutout_probe_object_getter(effect)) {
                owners[EDBEffect] = eagle_dock_bg_probe_object(&probe, material.material, "effect", false);
                effectRead = probe.lastObjectRead;
                if (owners[EDBEffect].object && eagle_cutout_probe_ready(&probe)) {
                    isEffect = eagle_dock_bg_probe_kind(&probe, owners[EDBEffect].object, "UIVisualEffect", &valueClassRead);
                    eagle_dock_bg_probe_class(&probe, owners[EDBEffect].object, "effect");
                }
            }
            eagle_aura_trace("dock.background.effect",
                "inspectionOnly=1 effectViewRead=%d isUIVisualEffectView=%d getterAPI=%d getterPresent=%d nargs=%llu kind=%c bytes=%zu abiObject=%d setterPresent=%d getterRead=%d valuePresent=%d valueClassRead=%d isUIVisualEffect=%d",
                effectClassRead, isEffectView, effectAPI, effect.present, (unsigned long long)effect.nargs,
                effect.returnKind, effect.returnBytes, eagle_cutout_probe_object_getter(effect), setterAPI,
                effectRead, owners[EDBEffect].object != 0, valueClassRead, isEffect);
        } while (0);
    } @catch (NSException *exception) { (void)exception; result = -4; }
    @finally { for (size_t i = EDBOwnerCount; i > 0; i--) eagle_cutout_probe_drop(&owners[i - 1]); }
    if (!proc.healthy || proc.lastCallTimedOut) result = -3;
    else if (!result && (probe.budgetStop || probe.limitStop || probe.readStop ||
        gEagleRuntimeCache.budgetExceeded || gEagleRuntimeCache.mainCallCount >= kEagleMainCallLimit)) result = 1;
    bool cleanupVerified = probe.held == 0 && probe.cleanupUnverified == 0 && proc.healthy && !proc.lastCallTimedOut;
    eagle_aura_trace("dock.background.end",
        "inspectionOnly=1 result=%d dockVerified=%d materialVerified=%d iconsVerified=%d budgetStop=%d limitStop=%d readStop=%d mainCalls=%u criticalCalls=%u cleanupCalls=%u peakOwned=%d pendingOwned=%d cleanupUnverified=%d cleanupVerified=%d setters=0 hiddenOperation=0",
        result, dockVerified, materialVerified, planeVerified, probe.budgetStop || gEagleRuntimeCache.budgetExceeded,
        probe.limitStop, probe.readStop, gEagleRuntimeCache.mainCallCount, gEagleRuntimeCache.criticalCallCount,
        gEagleRuntimeCache.cleanupCallCount, probe.peakHeld, probe.held, probe.cleanupUnverified, cleanupVerified);
    return result;
}
#undef EDB_LOCAL_OWNER
// End explicit Dock background inspection.

// Native background color transaction: ordinary UIKit and owned ObjC metadata.
// Keys belong only to Eagle under its existing serialized operation gate.
// A persistent record never retains its host/layer/window. Null association is
// unknown, not proof of absence; successful OFF publishes a positive record.
typedef bool (*EagleNativeBackgroundRevalidator)(EagleCutoutProbe *ledger,
    uint64_t target, uint64_t layer, uint64_t window, void *context);

static bool eagle_native_background_ready(RemoteCall *proc) {
    if (!proc || !proc.healthy || proc.lastCallTimedOut) return false;
    if (gEagleRuntimeCache.cleanupDepth)
        return !gEagleRuntimeCache.cleanupBudgetExceeded && gEagleRuntimeCache.cleanupCallCount < kEagleCleanupCallLimit;
    if (gEagleRuntimeCache.criticalDepth)
        return !gEagleRuntimeCache.criticalBudgetExceeded && gEagleRuntimeCache.criticalCallCount < kEagleCriticalCallLimit;
    return !gEagleRuntimeCache.budgetExceeded && gEagleRuntimeCache.mainCallCount < kEagleMainCallLimit;
}

static uint64_t eagle_native_background_read(RemoteCall *proc, uint64_t object,
    const char *selector, uint64_t argument, bool *readOut) {
    if (readOut) *readOut = false;
    if (!object || !eagle_native_background_ready(proc)) return 0;
    bool dispatched = false;
    uint64_t value = eagle_main_read(proc, object, selector, argument, 0, 0, 0, &dispatched);
    bool read = dispatched && gEagleRuntimeCache.lastMainReturnReadSucceeded && proc.healthy && !proc.lastCallTimedOut;
    if (readOut) *readOut = read;
    return read ? value : 0;
}

static bool eagle_native_background_struct(RemoteCall *proc, uint64_t object,
    const char *selector, void *out, size_t size) {
    return object && eagle_native_background_ready(proc) &&
        eagle_main_get_struct(proc, object, selector, out, size) && proc.healthy && !proc.lastCallTimedOut;
}

#define NBG_OWNER(name, expression) \
    EagleCutoutProbeOwner name __attribute__((cleanup(eagle_cutout_probe_drop))) = (expression)

// A positive input followed by an attempted retain with no positive owner
// is unknown, not a zero allocation count. Never release that input blindly.
static EagleCutoutProbeOwner eagle_native_background_retain(EagleCutoutProbe *ledger, uint64_t object) {
    EagleCutoutProbeOwner empty = {ledger, 0};
    if (!object) return empty;
    if (!ledger->proc.healthy || ledger->proc.lastCallTimedOut) { ledger->readStop = true; return empty; }
    uint64_t retained = 0;
    @try { retained = RemoteArbCall(ledger->proc, objc_retain, object); }
    @catch (NSException *exception) { (void)exception; ledger->cleanupUnverified++; ledger->readStop = true; return empty; }
    if (!retained) { ledger->cleanupUnverified++; ledger->readStop = true; return empty; }
    EagleCutoutProbeOwner owner = eagle_cutout_probe_own(ledger, retained, true);
    if (!ledger->proc.healthy || ledger->proc.lastCallTimedOut) ledger->readStop = true;
    return owner;
}

// Same NSInvocationOperation mechanism as the read-only probe, with an optional
// object argument and scope-aware readiness. Returns an already-counted +1.
static EagleCutoutProbeOwner eagle_native_background_object(EagleCutoutProbe *ledger,
    uint64_t object, const char *selector, uint64_t argument, bool copyArray, bool *readOut) {
    RemoteCall *proc = ledger->proc;
    EagleCutoutProbeOwner empty = {ledger, 0};
    if (readOut) *readOut = false;
    if (!object || !eagle_native_background_ready(proc)) return empty;
    uint64_t cls = eagle_cached_class(proc, "NSInvocationOperation");
    uint64_t allocation = cls ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
    NBG_OWNER(operation, eagle_cutout_probe_own(ledger, allocation, true));
    if (!allocation || !proc.healthy || proc.lastCallTimedOut) return empty;
    uint64_t initialized = remote_msg(proc, allocation,
        eagle_cached_sel(proc, "initWithTarget:selector:object:"), object,
        eagle_cached_sel(proc, selector), argument, 0);
    if (!initialized) {
        // A missing initializer result cannot prove which object owns the +1.
        // Never message a possibly consumed allocation as if it were live.
        operation.object = 0; ledger->held--; ledger->cleanupUnverified++;
        return empty;
    }
    operation.object = initialized; // init transfers the allocation's ownership.
    if (!eagle_native_background_ready(proc) || !eagle_main_send(proc, initialized, "start", 0, 0, 0, 0)) return empty;
    uint64_t result = remote_msg(proc, initialized, eagle_cached_sel(proc, "result"), 0, 0, 0, 0);
    if (!proc.healthy || proc.lastCallTimedOut) return empty;
    if (!result) { if (readOut) *readOut = true; return empty; }
    if (copyArray) {
        if (!eagle_native_background_ready(proc)) return empty;
        bool read = false;
        uint64_t copied = eagle_native_background_read(proc, result, "copy", 0, &read);
        if (!read) { ledger->cleanupUnverified++; return empty; }
        if (readOut) *readOut = true;
        return eagle_cutout_probe_own(ledger, copied, true);
    }
    EagleCutoutProbeOwner owned = eagle_native_background_retain(ledger, result);
    if (readOut) *readOut = owned.object && proc.healthy && !proc.lastCallTimedOut;
    return owned;
}

static bool eagle_native_background_kind(EagleCutoutProbe *ledger, uint64_t object, const char *name) {
    uint64_t cls = eagle_cached_class(ledger->proc, name);
    bool read = false;
    bool matches = cls && eagle_native_background_read(ledger->proc, object, "isKindOfClass:", cls, &read) != 0;
    if (!read) ledger->readStop = true;
    return read && matches;
}

static bool eagle_native_background_equal_abi(EagleCutoutProbe *ledger, uint64_t expected) {
    EagleCutoutProbeMethod method = eagle_cutout_probe_method(ledger, expected, "isEqual:");
    bool booleanABI = method.returnKind == 'B' || method.returnKind == 'c' || method.returnKind == 'C';
    return method.present && method.returnKnown && booleanABI && method.returnBytes == sizeof(BOOL) &&
        method.nargs == 3 && method.arg2Known && method.arg2Kind == @encode(id)[0] && method.arg2Bytes == sizeof(id);
}

// Both operands must be owned UIColor values. Caller's preflight validated
// expected's isEqual: ABI; a failed return flag is never treated as equality.
static bool eagle_native_background_color_equal_typed(EagleCutoutProbe *ledger,
    uint64_t actual, uint64_t expected, bool *known) {
    if (known) *known = false;
    if (!actual || !expected) { if (known) *known = true; return actual == expected; }
    if (actual == expected) { if (known) *known = true; return true; }
    bool read = false;
    bool equal = eagle_native_background_read(ledger->proc, expected, "isEqual:", actual, &read) != 0;
    if (!read) ledger->readStop = true;
    if (known) *known = read;
    return read && equal;
}

static bool eagle_native_background_color_equal(EagleCutoutProbe *ledger,
    uint64_t actual, uint64_t expected, bool *known) {
    if (known) *known = false;
    if (!actual || !expected) { if (known) *known = true; return actual == expected; }
    if (!eagle_native_background_kind(ledger, actual, "UIColor")) return false;
    return eagle_native_background_color_equal_typed(ledger, actual, expected, known);
}

static bool eagle_native_background_string(EagleCutoutProbe *ledger, uint64_t object, const char *expected) {
    if (!eagle_native_background_kind(ledger, object, "NSString") || !eagle_native_background_ready(ledger->proc)) return false;
    bool read = false;
    uint64_t copy = eagle_native_background_read(ledger->proc, object, "copy", 0, &read);
    if (!read) { ledger->readStop = true; ledger->cleanupUnverified++; return false; }
    NBG_OWNER(snapshot, eagle_cutout_probe_own(ledger, copy, true));
    NBG_OWNER(value, eagle_cutout_probe_own(ledger, eagle_dock_gallery_owned_string(ledger->proc, expected), true));
    if (!snapshot.object || !value.object || !eagle_native_background_kind(ledger, snapshot.object, "NSString")) return false;
    bool matches = eagle_native_background_read(ledger->proc, snapshot.object, "isEqualToString:", value.object, &read) != 0;
    if (!read) ledger->readStop = true;
    return read && matches;
}

static EagleCutoutProbeOwner eagle_native_background_field(EagleCutoutProbe *ledger,
    uint64_t dictionary, const char *name, bool *readOut) {
    NBG_OWNER(key, eagle_cutout_probe_own(ledger, eagle_dock_gallery_owned_string(ledger->proc, name), true));
    if (!key.object) { if (readOut) *readOut = false; return (EagleCutoutProbeOwner){ledger, 0}; }
    return eagle_native_background_object(ledger, dictionary, "objectForKey:", key.object, false, readOut);
}

static bool eagle_native_background_put(EagleCutoutProbe *ledger, uint64_t dictionary,
    const char *name, uint64_t object) {
    NBG_OWNER(key, eagle_cutout_probe_own(ledger, eagle_dock_gallery_owned_string(ledger->proc, name), true));
    return object && key.object && eagle_native_background_ready(ledger->proc) &&
        eagle_main_send(ledger->proc, dictionary, "setObject:forKey:", object, key.object, 0, 0);
}

static bool eagle_native_background_put_string(EagleCutoutProbe *ledger,
    uint64_t dictionary, const char *name, const char *text) {
    NBG_OWNER(value, eagle_cutout_probe_own(ledger, eagle_dock_gallery_owned_string(ledger->proc, text), true));
    return value.object && eagle_native_background_put(ledger, dictionary, name, value.object);
}

static EagleCutoutProbeOwner eagle_native_background_record(EagleCutoutProbe *ledger,
    uint64_t original, bool hidden) {
    RemoteCall *proc = ledger->proc;
    uint64_t cls = eagle_cached_class(proc, "NSMutableDictionary");
    uint64_t allocated = cls && eagle_native_background_ready(proc)
        ? remote_msg(proc, cls, eagle_cached_sel(proc, "alloc"), 0, 0, 0, 0) : 0;
    NBG_OWNER(dictionary, eagle_cutout_probe_own(ledger, allocated, true));
    if (!allocated || !proc.healthy || proc.lastCallTimedOut) return (EagleCutoutProbeOwner){ledger, 0};
    uint64_t initialized = remote_msg(proc, allocated, eagle_cached_sel(proc, "init"), 0, 0, 0, 0);
    if (!initialized) {
        dictionary.object = 0; ledger->held--; ledger->cleanupUnverified++;
        return (EagleCutoutProbeOwner){ledger, 0};
    }
    dictionary.object = initialized;
    if (!dictionary.object || !eagle_native_background_put_string(ledger, initialized, "schema", "eagle.native.background.v1") ||
        !eagle_native_background_put_string(ledger, initialized, "state", hidden ? "hidden" : "restored") ||
        !eagle_native_background_put(ledger, initialized, "original", original)) return (EagleCutoutProbeOwner){ledger, 0};
    if (!eagle_native_background_ready(proc)) return (EagleCutoutProbeOwner){ledger, 0};
    bool read = false;
    uint64_t copy = eagle_native_background_read(proc, initialized, "copy", 0, &read);
    if (!read) ledger->cleanupUnverified++;
    return eagle_cutout_probe_own(ledger, read ? copy : 0, true);
}

static bool eagle_native_background_same_record(RemoteCall *proc, uint64_t target,
    const char *key, uint64_t expected) {
    if (!expected || !proc.healthy || proc.lastCallTimedOut) return false;
    uint64_t current = eagle_island_associated_value(proc, target, key);
    return proc.healthy && !proc.lastCallTimedOut && current == expected;
}

static bool eagle_native_background_publish(RemoteCall *proc, uint64_t target,
    const char *key, uint64_t record) {
    if (!record || !proc.healthy || proc.lastCallTimedOut) return false;
    eagle_island_associate(proc, target, key, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return eagle_native_background_same_record(proc, target, key, record);
}

static bool eagle_native_background_validate(EagleCutoutProbe *ledger, uint64_t target,
    uint64_t layer, uint64_t window, EagleNativeBackgroundRevalidator callback,
    void *context, uint16_t limit) {
    uint16_t before = gEagleRuntimeCache.cleanupDepth ? gEagleRuntimeCache.cleanupCallCount :
        (gEagleRuntimeCache.criticalDepth ? gEagleRuntimeCache.criticalCallCount : gEagleRuntimeCache.mainCallCount);
    bool valid = eagle_native_background_ready(ledger->proc) && callback(ledger, target, layer, window, context);
    uint16_t after = gEagleRuntimeCache.cleanupDepth ? gEagleRuntimeCache.cleanupCallCount :
        (gEagleRuntimeCache.criticalDepth ? gEagleRuntimeCache.criticalCallCount : gEagleRuntimeCache.mainCallCount);
    return valid && after >= before && after - before <= limit && ledger->proc.healthy && !ledger->proc.lastCallTimedOut;
}

// Caller retains target/layer/window through its context. The immutable
// previous receipt owns originalPayload for this whole borrowed lifetime.
// Utility keeps <=3 rights across commit: previous, goal and current color.
static int eagle_native_background_color_apply(EagleCutoutProbe *ledger,
    uint64_t target, uint64_t layer, uint64_t window, const char *receiptKey,
    bool hidden, EagleNativeBackgroundRevalidator revalidate, void *context,
    uint16_t validationMainLimit) {
    RemoteCall *proc = ledger ? ledger->proc : nil;
    if (!proc || !target || !layer || !window || !receiptKey || !revalidate ||
        !validationMainLimit || validationMainLimit > 30 || ledger->held > 5 || ledger->readStop) return -20;
    if (!proc.healthy || proc.lastCallTimedOut) return -3;
    bool touched = false, critical = false, published = false;
    bool originalNil = false, recordHidden = false, loadedRecord = false, preimageNil = false;
    uint64_t originalPayload = 0, originalValue = 0, preimagePointer = 0;
    int result = -20; const char *phase = "preflight";
    const char *preflightReason = "validator";
    NBG_OWNER(associated, ((EagleCutoutProbeOwner){ledger, 0}));
    NBG_OWNER(previous, ((EagleCutoutProbeOwner){ledger, 0}));
    NBG_OWNER(current, ((EagleCutoutProbeOwner){ledger, 0}));
    NBG_OWNER(goal, ((EagleCutoutProbeOwner){ledger, 0}));
    @try {
        do {
            if (!eagle_native_background_validate(ledger, target, layer, window, revalidate, context, validationMainLimit)) break;
            preflightReason = "property-abi";
            EagleCutoutProbeMethod getter = eagle_cutout_probe_method(ledger, target, "backgroundColor");
            EagleCutoutProbeMethod setter = eagle_cutout_probe_method(ledger, target, "setBackgroundColor:");
            eagle_aura_trace("native.background.color.preflight",
                "propertyOnly=1 step=property-abi getterPresent=%d getterReturnKnown=%d getterKind=%c getterReturnBytes=%zu getterNargs=%llu setterPresent=%d setterReturnKnown=%d setterKind=%c setterReturnBytes=%zu setterNargs=%llu setterArg2Known=%d setterArg2Kind=%c setterArg2Bytes=%zu",
                getter.present, getter.returnKnown, getter.returnKind ? getter.returnKind : '?', getter.returnBytes, (unsigned long long)getter.nargs,
                setter.present, setter.returnKnown, setter.returnKind ? setter.returnKind : '?', setter.returnBytes, (unsigned long long)setter.nargs,
                setter.arg2Known, setter.arg2Kind ? setter.arg2Kind : '?', setter.arg2Bytes);
            if (!eagle_cutout_probe_object_getter(getter) || !setter.present || !setter.returnKnown ||
                setter.returnKind != @encode(void)[0] || setter.returnBytes || setter.nargs != 3 ||
                !setter.arg2Known || setter.arg2Kind != @encode(id)[0] || setter.arg2Bytes != sizeof(id)) break;
            preflightReason = "receipt.read";
            uint64_t raw = eagle_island_associated_value(proc, target, receiptKey);
            if (!proc.healthy || proc.lastCallTimedOut) break;
            if (raw) {
                preflightReason = "receipt.retain-kind";
                associated = eagle_native_background_retain(ledger, raw);
                if (!associated.object || !eagle_native_background_kind(ledger, raw, "NSDictionary") || !eagle_native_background_ready(proc)) break;
                bool read = false;
                preflightReason = "receipt.copy";
                uint64_t copy = eagle_native_background_read(proc, raw, "copy", 0, &read);
                if (!read) { ledger->cleanupUnverified++; break; }
                preflightReason = "receipt.shape";
                previous = eagle_cutout_probe_own(ledger, copy, true);
                if (!previous.object || !eagle_native_background_kind(ledger, copy, "NSDictionary") ||
                    eagle_native_background_read(proc, copy, "count", 0, &read) != 3 || !read) break;
                {
                    preflightReason = "receipt.schema";
                    NBG_OWNER(schema, eagle_native_background_field(ledger, copy, "schema", &read));
                    if (!read || !schema.object || !eagle_native_background_string(ledger, schema.object, "eagle.native.background.v1")) break;
                }
                {
                    preflightReason = "receipt.state";
                    NBG_OWNER(state, eagle_native_background_field(ledger, copy, "state", &read));
                    if (!read || !state.object) break;
                    recordHidden = eagle_native_background_string(ledger, state.object, "hidden");
                    if (ledger->readStop || (!recordHidden && !eagle_native_background_string(ledger, state.object, "restored"))) break;
                }
                {
                    preflightReason = "receipt.original";
                    NBG_OWNER(original, eagle_native_background_field(ledger, copy, "original", &read));
                    if (!read || !original.object) break;
                    originalNil = eagle_native_background_kind(ledger, original.object, "NSNull");
                    if (ledger->readStop || (!originalNil && !eagle_native_background_kind(ledger, original.object, "UIColor"))) break;
                    originalPayload = original.object;
                    originalValue = originalNil ? 0 : originalPayload;
                    // previous is an owned immutable dictionary and strongly
                    // retains this exact payload after original's +1 drops.
                }
                loadedRecord = true;
                preflightReason = "receipt.identity";
                if (!eagle_native_background_same_record(proc, target, receiptKey, associated.object)) break;
            } else {
                preflightReason = "receipt.missing-for-restore";
                if (!hidden) break; // null association is unknown for OFF.
                preflightReason = "original.getter-kind";
                bool read = false;
                current = eagle_native_background_object(ledger, target, "backgroundColor", 0, false, &read);
                if (!read || !current.object || !eagle_native_background_kind(ledger, current.object, "UIColor")) break;
                originalPayload = originalValue = current.object;
                preflightReason = "original.receipt";
                previous = eagle_native_background_record(ledger, originalPayload, false);
                if (!previous.object) break;
            }
            preflightReason = "original.nil-for-hide";
            if (hidden && originalNil) break;
            preflightReason = "original.equality-abi";
            if (originalValue && !eagle_native_background_equal_abi(ledger, originalValue)) break;
            preflightReason = "current.getter";
            bool read = false;
            if (loadedRecord) current = eagle_native_background_object(ledger, target, "backgroundColor", 0, false, &read);
            else read = true; // positive owned initial getter above.
            if (!read) break;
            preflightReason = "current.conflict";
            if (current.object) {
                bool known = false;
                if (!originalValue || !eagle_native_background_color_equal(ledger, current.object, originalValue, &known) || !known) break;
            }
            preimagePointer = current.object;
            preimageNil = preimagePointer == 0;
            if (loadedRecord && recordHidden == hidden && (hidden ? preimageNil : !preimageNil || originalNil)) {
                preflightReason = "idempotent.revalidate";
                if (eagle_native_background_validate(ledger, target, layer, window, revalidate, context, validationMainLimit) &&
                    eagle_native_background_same_record(proc, target, receiptKey, associated.object) &&
                    eagle_native_background_read(proc, target, "backgroundColor", 0, &read) == preimagePointer && read && !ledger->readStop) result = 0;
                if (result == 0) preflightReason = "complete";
                break;
            }
            preflightReason = "complete";
            phase = "reserve";
            uint16_t commitCost = validationMainLimit * 2 + 4;
            uint16_t cleanupCost = validationMainLimit + 6;
            if (gEagleRuntimeCache.criticalBudgetExceeded || gEagleRuntimeCache.cleanupBudgetExceeded ||
                gEagleRuntimeCache.criticalCallCount + commitCost > kEagleCriticalCallLimit ||
                gEagleRuntimeCache.cleanupCallCount + cleanupCost > kEagleCleanupCallLimit) { result = -22; break; }
            goal = eagle_native_background_record(ledger, originalPayload, hidden);
            if (!goal.object) break;
            // OFF equality and its final property check run in normal scope.
            // Reserve both before publishing, never borrow extra counter slots.
            if (!eagle_native_background_ready(proc) || gEagleRuntimeCache.mainCallCount + 2 > kEagleMainCallLimit) { result = -22; break; }
            phase = "receipt.publish";
            if (associated.object && !eagle_native_background_same_record(proc, target, receiptKey, associated.object)) break;
            published = eagle_native_background_publish(proc, target, receiptKey, goal.object);
            if (!published) { result = -24; break; }
            eagle_cutout_probe_drop(&associated);
            eagle_critical_scope_begin(proc); critical = true;
            phase = "commit.guard";
            if (!eagle_native_background_validate(ledger, target, layer, window, revalidate, context, validationMainLimit)) break;
            uint64_t pointer = eagle_native_background_read(proc, target, "backgroundColor", 0, &read);
            if (!read || pointer != preimagePointer || !eagle_native_background_same_record(proc, target, receiptKey, goal.object)) break;
            phase = "color.setter";
            bool needsVisual = hidden ? !preimageNil : preimageNil && !originalNil;
            bool sent = true;
            if (needsVisual) {
                touched = true;
                sent = eagle_main_send(proc, target, "setBackgroundColor:", hidden ? 0 : originalValue, 0, 0, 0);
            }
            // previous keeps originalPayload alive; the current slot is now
            // reused for the getter's possible equivalent UIColor copy.
            eagle_cutout_probe_drop(&current);
            if (!sent) break;
            phase = "color.readback";
            if (!eagle_native_background_validate(ledger, target, layer, window, revalidate, context, validationMainLimit)) break;
            current = eagle_native_background_object(ledger, target, "backgroundColor", 0, false, &read);
            if (!read) break;
            if (hidden || originalNil) { if (current.object) break; }
            else if (!current.object || !eagle_native_background_kind(ledger, current.object, "UIColor")) break;
            if (!eagle_native_background_same_record(proc, target, receiptKey, goal.object)) break;
            eagle_critical_scope_end(proc); critical = false;
            phase = "color.equality";
            bool equalKnown = false;
            bool equivalent = hidden || originalNil
                ? current.object == 0
                : eagle_native_background_color_equal_typed(ledger, current.object, originalValue, &equalKnown);
            if (!hidden && !originalNil && (!equalKnown || !equivalent)) break;
            if (!equivalent || eagle_native_background_read(proc, target, "backgroundColor", 0, &read) != current.object || !read ||
                !eagle_native_background_same_record(proc, target, receiptKey, goal.object) || ledger->readStop || ledger->cleanupUnverified) break;
            result = 0;
        } while (0);
    } @catch (NSException *exception) { (void)exception; result = -24; }
    @finally {
        if (critical) { eagle_critical_scope_end(proc); critical = false; }
        if (result != 0 && touched && proc.healthy && !proc.lastCallTimedOut) {
            // Unknown/equality-failed values are never overwritten. A fresh
            // owned getter and positive semantic proof decide if still ours.
            eagle_cutout_probe_drop(&current);
            eagle_cleanup_scope_begin(proc);
            bool restored = false;
            @try {
                bool read = false;
                current = eagle_native_background_object(ledger, target, "backgroundColor", 0, false, &read);
                if (read && eagle_native_background_same_record(proc, target, receiptKey, goal.object)) {
                    bool desiredKnown = false, preKnown = false;
                    uint64_t desired = hidden ? 0 : originalValue;
                    uint64_t before = preimageNil ? 0 : originalValue;
                    bool isDesired = eagle_native_background_color_equal(ledger, current.object, desired, &desiredKnown);
                    bool isBefore = false;
                    if (!isDesired && desiredKnown) isBefore = eagle_native_background_color_equal(ledger, current.object, before, &preKnown);
                    if ((isDesired && desiredKnown) || (isBefore && preKnown)) {
                        if (!isBefore) {
                            eagle_main_send(proc, target, "setBackgroundColor:", before, 0, 0, 0);
                            eagle_cutout_probe_drop(&current);
                            current = eagle_native_background_object(ledger, target, "backgroundColor", 0, false, &read);
                        }
                        bool known = false;
                        // One side is nil; at most one UIColor equality pair
                        // is needed on the changed path, never component math.
                        bool matches = isBefore || (read && eagle_native_background_color_equal(ledger, current.object, before, &known) && known);
                        if (matches && eagle_native_background_validate(ledger, target, layer, window, revalidate, context, validationMainLimit) &&
                            eagle_native_background_read(proc, target, "backgroundColor", 0, &read) == current.object && read &&
                            eagle_native_background_publish(proc, target, receiptKey, previous.object)) restored = true;
                    }
                }
            } @catch (NSException *exception) { (void)exception; restored = false; }
            result = restored ? -21 : -24;
            eagle_cleanup_scope_end(proc);
        } else if (result != 0 && published) result = -24;
    }
    // Explicit cleanup makes its uncertainty visible to the caller before a0.
    eagle_cutout_probe_drop(&associated);
    eagle_cutout_probe_drop(&current);
    eagle_cutout_probe_drop(&goal);
    eagle_cutout_probe_drop(&previous);
    if (ledger->cleanupUnverified && result == 0) result = -24;
    if (!proc.healthy || proc.lastCallTimedOut) result = -3;
    eagle_aura_trace("native.background.color.result",
        "propertyOnly=1 result=%d requestedHidden=%d phase=%s preflightReason=%s touched=%d receiptPublished=%d originalNil=%d mainCalls=%u criticalCalls=%u cleanupCalls=%u owned=%d peakOwned=%d cleanupUnverified=%d visualEffect=unverified",
        result, hidden, phase, preflightReason, touched, published, originalNil, gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount, gEagleRuntimeCache.cleanupCallCount, ledger->held, ledger->peakHeld, ledger->cleanupUnverified);
    return result;
}
// End native background color transaction.

// Native Dock background color candidate.
// Functional Dock candidate: one native color property, no hierarchy mutation.
// Context owns Dock/target/window/owner/snapshot (five rights). UIView's readonly
// strong layer property keeps the exact CALayer alive without a duplicate +1.
typedef struct {
    uint64_t dock, target, layer, window, owner, dockParent, icon;
    CGRect frame, bounds, childFrames[2];
    CGFloat alpha, childAlphas[2];
    bool hidden, childHidden[2];
    uint64_t children[2]; NSInteger tags[2]; size_t count;
} EagleDockNativeBackgroundContext;

static bool eagle_dock_native_background_revalidate(EagleCutoutProbe *ledger,
    uint64_t target, uint64_t layer, uint64_t window, void *opaque) {
    EagleDockNativeBackgroundContext *ctx = opaque;
    RemoteCall *proc = ledger->proc;
    if (!ctx || target != ctx->target || layer != ctx->layer || window != ctx->window ||
        !eagle_native_background_ready(proc)) return false;
    uint64_t viewClass = eagle_cached_class(proc, "UIView"), layerClass = eagle_cached_class(proc, "CALayer");
    if (!viewClass || !layerClass || RemoteArbCall(proc, object_getClass, target) != viewClass ||
        RemoteArbCall(proc, object_getClass, layer) != layerClass || !proc.healthy || proc.lastCallTimedOut) return false;
    bool read = false;
    if (eagle_native_background_read(proc, target, "superview", 0, &read) != ctx->dock || !read ||
        eagle_native_background_read(proc, target, "window", 0, &read) != window || !read ||
        eagle_native_background_read(proc, target, "layer", 0, &read) != layer || !read ||
        eagle_native_background_read(proc, ctx->owner, "dockView", 0, &read) != ctx->dock || !read ||
        eagle_native_background_read(proc, ctx->owner, "window", 0, &read) != window || !read ||
        eagle_native_background_read(proc, ctx->dock, "superview", 0, &read) != ctx->dockParent || !read ||
        !eagle_native_background_read(proc, ctx->dock, "isDescendantOfView:", ctx->owner, &read) || !read ||
        eagle_native_background_read(proc, ctx->dock, "dockListView", 0, &read) != ctx->icon || !read ||
        eagle_native_background_read(proc, layer, "contents", 0, &read) != 0 || !read) return false;
    CGRect frame = CGRectZero, bounds = CGRectZero; CGFloat alpha = NAN;
    bool hidden = eagle_native_background_read(proc, target, "isHidden", 0, &read) != 0;
    if (!read || hidden != ctx->hidden ||
        !eagle_native_background_struct(proc, target, "frame", &frame, sizeof(frame)) || !CGRectEqualToRect(frame, ctx->frame) ||
        !eagle_native_background_struct(proc, target, "bounds", &bounds, sizeof(bounds)) || !CGRectEqualToRect(bounds, ctx->bounds) ||
        !eagle_native_background_struct(proc, target, "alpha", &alpha, sizeof(alpha)) || !isfinite(alpha) || alpha != ctx->alpha) return false;
    NBG_OWNER(array, eagle_native_background_object(ledger, target, "subviews", 0, true, &read));
    if (!read || !array.object || !eagle_native_background_kind(ledger, array.object, "NSArray") ||
        eagle_native_background_read(proc, array.object, "count", 0, &read) != ctx->count || !read) return false;
    for (size_t i = 0; i < ctx->count; i++) {
        uint64_t child = eagle_native_background_read(proc, array.object, "objectAtIndex:", i, &read);
        if (!read || child != ctx->children[i] ||
            eagle_native_background_read(proc, child, "superview", 0, &read) != target || !read) return false;
        if (child != ctx->icon && (eagle_native_background_read(proc, child, "tag", 0, &read) != (uint64_t)ctx->tags[i] || !read)) return false;
        hidden = eagle_native_background_read(proc, child, "isHidden", 0, &read) != 0;
        if (!read || hidden != ctx->childHidden[i] ||
            !eagle_native_background_struct(proc, child, "frame", &frame, sizeof(frame)) || !CGRectEqualToRect(frame, ctx->childFrames[i]) ||
            !eagle_native_background_struct(proc, child, "alpha", &alpha, sizeof(alpha)) || !isfinite(alpha) || alpha != ctx->childAlphas[i]) return false;
    }
    return proc.healthy && !proc.lastCallTimedOut;
}

// Preserve the exact known owner which yielded dockView. Its UIView parent
// need not be the object exposing that role. Search/order/caps are identical
// to the existing read-only finder; no additional controller or view route.
static EagleCutoutProbeOwner eagle_dock_native_background_find(EagleCutoutProbe *probe,
                                                               EagleCutoutProbeOwner *ownerOut) {
    EagleCutoutProbeOwner result = {probe, 0};
    uint64_t cls = eagle_cached_class(probe->proc, "SBIconController");
    NBG_OWNER(controller, eagle_dock_bg_probe_object(probe, cls, "sharedInstance", false));
    NBG_OWNER(manager, eagle_dock_bg_probe_object(probe, controller.object, "iconManager", false));
    NBG_OWNER(rootController, eagle_dock_bg_probe_object(probe, manager.object, "rootFolderController", false));
    if (!rootController.object && eagle_cutout_probe_ready(probe))
        rootController = eagle_dock_bg_probe_object(probe, controller.object, "rootFolderController", false);
    bool loadedRead = false;
    bool loaded = eagle_cutout_probe_responds(probe, rootController.object, "isViewLoaded") &&
        eagle_cutout_probe_read(probe, rootController.object, "isViewLoaded", 0, &loadedRead) != 0 && loadedRead;
    NBG_OWNER(rootView, loaded && eagle_cutout_probe_responds(probe, rootController.object, "viewIfLoaded")
        ? eagle_dock_bg_probe_object(probe, rootController.object, "viewIfLoaded", false)
        : ((EagleCutoutProbeOwner){probe, 0}));
    eagle_aura_trace("dock.background.host", "inspectionOnly=1 loadedRead=%d loaded=%d rootPresent=%d",
        loadedRead, loaded, rootView.object != 0);
    if (!rootView.object || !eagle_cutout_probe_ready(probe)) return result;
    result = eagle_dock_bg_probe_from_owner(probe, rootView.object);
    if (result.object) { *ownerOut = rootView; rootView.object = 0; return result; }
    if (!eagle_cutout_probe_ready(probe) || !eagle_cutout_probe_responds(probe, rootView.object, "subviews")) return result;
    NBG_OWNER(children, eagle_dock_bg_probe_object(probe, rootView.object, "subviews", true));
    bool read = false;
    uint64_t count = children.object ? eagle_cutout_probe_read(probe, children.object, "count", 0, &read) : 0;
    if (count > 16) { count = 16; probe->limitStop = true; }
    for (uint64_t i = 0; read && i < count && eagle_cutout_probe_ready(probe); i++) {
        uint64_t child = eagle_cutout_probe_read(probe, children.object, "objectAtIndex:", i, &read);
        if (!read) break;
        result = eagle_dock_bg_probe_from_owner(probe, child);
        if (result.object) {
            *ownerOut = eagle_native_background_retain(probe, child);
            if (!ownerOut->object || !eagle_cutout_probe_ready(probe)) eagle_cutout_probe_drop(&result);
            break;
        }
    }
    return result;
}

// Scopes belong to Root's unified public dispatcher. This helper only follows
// the already-admitted Dock roles and the physical alias color-only shape.
static int eagle_dock_native_background_hidden(RemoteCall *proc, bool hidden) {
    EagleCutoutProbe ledger = {.proc = proc, .windowIndex = -1};
    EagleCutoutProbeOwner owners[EDBOwnerCount] = {0};
    for (size_t i = 0; i < EDBOwnerCount; i++) owners[i].probe = &ledger;
    NBG_OWNER(window, ((EagleCutoutProbeOwner){&ledger, 0}));
    NBG_OWNER(owner, ((EagleCutoutProbeOwner){&ledger, 0}));
    NBG_OWNER(snapshot, ((EagleCutoutProbeOwner){&ledger, 0}));
    int result = -20; const char *phase = "dock.find"; size_t childIndex = 0; bool ownerCaptured = false;
    @try {
        do {
            owners[EDBDock] = eagle_dock_native_background_find(&ledger, &owner);
            uint64_t dock = owners[EDBDock].object;
            if (!dock || !owner.object || !eagle_cutout_probe_ready(&ledger)) break;
            ownerCaptured = true;
            phase = "material.resolve";
            size_t depth = 0;
            EagleAuraDockMaterial material = eagle_dock_bg_probe_material(&ledger, dock, owners, &depth);
            phase = "material.contract";
            if (!material.verified || depth || material.owner != dock ||
                RemoteArbCall(proc, object_getClass, material.material) != eagle_cached_class(proc, "UIView") ||
                RemoteArbCall(proc, object_getClass, material.layer) != eagle_cached_class(proc, "CALayer")) break;
            phase = "contents.abi";
            EagleCutoutProbeMethod contents = eagle_cutout_probe_method(&ledger, material.layer, "contents");
            if (!eagle_cutout_probe_object_getter(contents)) break;
            EagleAuraDockIconPlane plane = {0};
            {
                phase = "icons.snapshot";
                NBG_OWNER(childrenArray, eagle_dock_bg_probe_object(&ledger, dock, "subviews", true));
                EagleAuraDockChildren children;
                if (!eagle_dock_bg_probe_children(&ledger, dock, childrenArray.object, &children)) break;
                phase = "icons.plane";
                plane = eagle_dock_bg_probe_plane(&ledger, dock, material, &children, owners);
            }
            phase = "icons.contract";
            if (!plane.verified || !plane.splitHosts || plane.count != 2 || plane.anchor != material.material || plane.artAnchor != plane.iconList) break;
            // Drop duplicate material and icon rights only after the immutable
            // snapshot below has taken strong ownership of every native child.
            eagle_cutout_probe_drop(&owners[EDBIcon1]);
            bool read = false;
            phase = "window.capture";
            window = eagle_native_background_object(&ledger, dock, "window", 0, false, &read);
            if (!read || !window.object) break;
            phase = "owner.provenance";
            // Keep the current parent as an identity-only observation. Never
            // send to that borrowed pointer: the retained known owner and Dock
            // make ancestry/window rechecks on live objects before each write.
            uint64_t dockParent = eagle_native_background_read(proc, dock, "superview", 0, &read);
            if (!read || !dockParent ||
                eagle_native_background_read(proc, owner.object, "window", 0, &read) != window.object || !read ||
                !eagle_native_background_read(proc, dock, "isDescendantOfView:", owner.object, &read) || !read) break;
            phase = "children.snapshot";
            snapshot = eagle_native_background_object(&ledger, material.material, "subviews", 0, true, &read);
            if (!read || !snapshot.object || !eagle_native_background_kind(&ledger, snapshot.object, "NSArray")) break;
            EagleDockNativeBackgroundContext ctx = {.dock=dock,.target=material.material,.layer=material.layer,
                .window=window.object,.owner=owner.object,.dockParent=dockParent,.icon=plane.iconList};
            uint64_t count = eagle_native_background_read(proc, snapshot.object, "count", 0, &read);
            if (!read || !count || count > 2) break;
            ctx.count = count;
            bool iconSeen = false; size_t completed = 0;
            for (size_t i = 0; i < count; i++) {
                phase = "children.capture"; childIndex = i;
                uint64_t child = eagle_native_background_read(proc, snapshot.object, "objectAtIndex:", i, &read);
                if (!read || !child) break;
                ctx.children[i] = child;
                if (child == plane.iconList) iconSeen = true;
                else {
                    if (!eagle_native_background_kind(&ledger, child, "UIView")) break;
                    NSInteger tag = (NSInteger)eagle_native_background_read(proc, child, "tag", 0, &read);
                    if (!read || (tag != kEagleDockAuraTag && tag != kEagleDockAuraGlowTag)) break;
                    ctx.tags[i] = tag;
                }
                ctx.childHidden[i] = eagle_native_background_read(proc, child, "isHidden", 0, &read) != 0;
                if (!read || !eagle_native_background_struct(proc, child, "frame", &ctx.childFrames[i], sizeof(CGRect)) ||
                    !eagle_native_background_struct(proc, child, "alpha", &ctx.childAlphas[i], sizeof(CGFloat)) || !isfinite(ctx.childAlphas[i])) break;
                completed++;
            }
            if (!iconSeen || completed != count) break;
            phase = "target.geometry";
            ctx.hidden = eagle_native_background_read(proc, material.material, "isHidden", 0, &read) != 0;
            if (!read || !eagle_native_background_struct(proc, material.material, "frame", &ctx.frame, sizeof(CGRect)) ||
                !eagle_native_background_struct(proc, material.material, "bounds", &ctx.bounds, sizeof(CGRect)) ||
                !eagle_native_background_struct(proc, material.material, "alpha", &ctx.alpha, sizeof(CGFloat)) ||
                !isfinite(ctx.alpha) || ctx.alpha < 0 || ctx.alpha > 1) break;
            // Target owns its readonly strong CALayer; snapshot owns icon/Eagle.
            eagle_cutout_probe_drop(&owners[EDBIcon0]);
            eagle_cutout_probe_drop(&owners[EDBLayer]);
            phase = "ownership.contract";
            if (ledger.held != 5) break;
            phase = "color.transaction";
            result = eagle_native_background_color_apply(&ledger, ctx.target, ctx.layer, ctx.window,
                "eagle.native.background.dock.v1", hidden, eagle_dock_native_background_revalidate, &ctx, 28);
        } while (0);
    } @catch (NSException *exception) { (void)exception; result = -24; }
    @finally {
        for (size_t i = EDBOwnerCount; i > 0; i--) eagle_cutout_probe_drop(&owners[i-1]);
        eagle_cutout_probe_drop(&snapshot);
        eagle_cutout_probe_drop(&owner);
        eagle_cutout_probe_drop(&window);
    }
    if (ledger.held || ledger.cleanupUnverified) result = -24;
    if (!proc.healthy || proc.lastCallTimedOut) result = -3;
    eagle_aura_trace("native.background.dock.result", "propertyOnly=1 result=%d phase=%s childIndex=%zu ownerCaptured=%d mainCalls=%u criticalCalls=%u cleanupCalls=%u peakOwned=%d cleanupUnverified=%d visibleEffect=unverified",
        result, phase, childIndex, ownerCaptured, gEagleRuntimeCache.mainCallCount,
        gEagleRuntimeCache.criticalCallCount, gEagleRuntimeCache.cleanupCallCount, ledger.peakHeld, ledger.cleanupUnverified);
    return result;
}

#undef NBG_OWNER
// End native Dock background color candidate.

// Explicit own-color operations only. Surface 0 Island, 1 Dock.
// Helpers own the retained original and property verification; no preference
// edits, container hiding, renderer fallback or implicit respring occur here.
int eagle_set_native_background_hidden(RemoteCall *proc, int surface, bool hidden) {
    if (surface != 0 && surface != 1) return -101;
    if (!proc || !proc.creatingExtraThread) return -1;
    if (rc_runtime_ios_major_version() != 27) return -2;
    if (!proc.healthy || proc.lastCallTimedOut) return -3;
    int result = -24;
    eagle_aura_trace("native.background.begin", "propertyOnly=1 surface=%d requestedHidden=%d", surface, hidden);
    {
        EagleRuntimeOperationScope operationScope
            __attribute__((cleanup(eagle_runtime_operation_leave))) = eagle_runtime_operation_enter(proc);
        EagleIOS27DockDispatchScope dispatchScope
            __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) = eagle_ios27_dock_dispatch_enter(surface == 1);
        @try {
            result = surface == 0
                ? eagle_island_native_background_hidden(proc, hidden)
                : eagle_dock_native_background_hidden(proc, hidden);
        } @catch (NSException *exception) {
            (void)exception;
            result = -24;
        }
    }
    if (!proc.healthy || proc.lastCallTimedOut) result = -3;
    eagle_aura_trace("native.background.end",
        "propertyOnly=1 surface=%d requestedHidden=%d result=%d visualEffect=unverified",
        surface, hidden, result);
    return result;
}

// Alias Docks split their owned artwork and halo between the background and
// native Dock. Read both exact hosts without recursing into stock children.
// One global set of six slots also recognizes the old all-in-Dock pair.
static EagleAuraDockChildren eagle_aura_ios27_read_dock_hosts(
    RemoteCall *proc, uint64_t nativeDock, uint64_t artHost,
    const EagleAuraDockChildren *nativeSnapshot
) {
    EagleAuraDockChildren result = nativeSnapshot ? *nativeSnapshot
        : eagle_aura_ios26_read_dock_children(proc, nativeDock);
    if (!result.verified || artHost == nativeDock) return result;
    if (!artHost) { result.verified = false; return result; }
    EagleAuraDockChildren artwork = eagle_aura_ios26_read_dock_children(proc, artHost);
    if (!artwork.verified || result.childCount > 16 ||
        artwork.childCount > 16 - result.childCount) {
        result.verified = false;
        return result;
    }
    uint64_t original[] = { result.outline, result.glow, result.outlineStaging,
        result.glowStaging, result.outlineRollback, result.glowRollback };
    uint64_t additions[] = { artwork.outline, artwork.glow, artwork.outlineStaging,
        artwork.glowStaging, artwork.outlineRollback, artwork.glowRollback };
    const NSInteger tags[] = { kEagleDockAuraTag, kEagleDockAuraGlowTag,
        kEagleDockAuraStagingTag, kEagleDockAuraGlowStagingTag,
        kEagleDockAuraRollbackTag, kEagleDockAuraGlowRollbackTag };
    for (size_t index = 0; index < 6; index++) {
        if ((original[index] && additions[index]) ||
            (additions[index] && !eagle_aura_assign_dock_child(&result, tags[index], additions[index]))) {
            result.verified = false;
            return result;
        }
    }
    if (artwork.outline) result.outlineParent = artwork.outlineParent;
    if (artwork.glow) result.glowParent = artwork.glowParent;
    for (uint64_t index = 0; index < artwork.childCount; index++)
        result.directChildren[result.childCount + index] = artwork.directChildren[index];
    result.childCount += artwork.childCount;
    result.verified = proc.healthy && !proc.lastCallTimedOut &&
        !gEagleRuntimeCache.budgetExceeded && !gEagleRuntimeCache.cleanupBudgetExceeded;
    return result;
}

// Restore must accept duplicate Eagle tags left by an interrupted commit.
// Unlike Apply's unique-slot reader, collect every owned direct child in one
// bounded snapshot. Each selected child gets +1 ownership before mutation.
static EagleAuraIOS26DockSnapshot
eagle_aura_ios26_dock_snapshot(RemoteCall *proc, uint64_t dock) {
    EagleAuraIOS26DockSnapshot result = { .proc = proc };
    if (!proc || !dock || !proc.healthy ||
        proc.lastCallTimedOut) return result;
    @try {
        bool subviewsRead = false;
        uint64_t subviews = eagle_aura_ios26_dock_read(
            proc, dock, "subviews", 0, &subviewsRead);
        bool countRead = false;
        uint64_t count = subviewsRead && subviews
            ? eagle_aura_ios26_dock_read(
                proc, subviews, "count", 0, &countRead)
            : 0;
        if (!subviewsRead || !subviews || !countRead ||
            count > 16) return result;
        result.childCount = count;
        for (uint64_t index = 0;
             index < count && proc.healthy && !proc.lastCallTimedOut;
             index++) {
            bool childRead = false;
            uint64_t child = eagle_aura_ios26_dock_read(
                proc, subviews, "objectAtIndex:", index, &childRead);
            bool tagRead = false;
            uint64_t rawTag = childRead && child
                ? eagle_aura_ios26_dock_read(
                    proc, child, "tag", 0, &tagRead)
                : 0;
            if (!childRead || !child || !tagRead) {
                return result;
            }
            NSInteger tag = (NSInteger)rawTag;
            if (!eagle_aura_is_dock_tag(tag)) continue;
            uint64_t owned = eagle_main_msg(
                proc, child, "retain", 0, 0, 0, 0);
            if (!owned) return result;
            result.views[result.count] = owned;
            result.tags[result.count] = tag;
            result.count++;
            if (!eagle_aura_ios26_dock_view_matches(
                    proc, owned, dock, tag)) return result;
        }
        result.verified = proc.healthy && !proc.lastCallTimedOut &&
            !gEagleRuntimeCache.budgetExceeded &&
            !gEagleRuntimeCache.cleanupBudgetExceeded;
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception(
            "ios26-dock-snapshot", exception);
        result.verified = false;
    }
    return result;
}

// iOS 26 Dock candidate. Stage two Eagle-owned direct children in an exact
// SBDockView; never reset the stock Dock layer or delete the previous pair
// before both candidates and optional artwork read back. A rejected update
// removes only the staging views and restores the retained previous pair.
static int eagle_aura_apply_dock_ios26(RemoteCall *proc,
                                       uint64_t dock,
                                       uint64_t fullColor,
                                       uint64_t tintColor,
                                       int mode,
                                       int red,
                                       int green,
                                       int blue) {
    if (!proc || !dock || !fullColor || !tintColor ||
        !proc.healthy || proc.lastCallTimedOut) return -20;
    bool solidFill = eagle_aura_is_solid_dock_mode(mode);
    bool galleryMode = eagle_is_dock_gallery_mode(mode);
    bool ios27Dock = rc_runtime_ios_major_version() == 27;
    EagleAuraDockMaterial material = !galleryMode || ios27Dock
        ? eagle_aura_dock_material(proc, dock) : (EagleAuraDockMaterial){0};
    if ((solidFill || ios27Dock) && !material.verified) return -20;
    EagleSignatureContents signatureContents
        __attribute__((cleanup(eagle_signature_contents_leave))) = { .proc = proc };
    if (mode == EagleDockAuraSignature && !eagle_prepare_dock_signature_contents(proc, &signatureContents, material))
        return proc.healthy && !proc.lastCallTimedOut ? -21 : -24;
    uint64_t oldOutline = 0;
    uint64_t oldGlow = 0;
    uint64_t oldOutlineParent = dock;
    uint64_t oldGlowParent = dock;
    uint64_t outlineHost = dock;
    uint64_t glowHost = dock;
    uint64_t stagedOutline = 0;
    uint64_t stagedGlow = 0;
    uint64_t stagedOutlineLayer = 0;
    uint64_t stagedGlowLayer = 0;
    int result = -21;
    bool touchedOld = false;
    bool oldDetachAttempted = false;
    const char *failurePhase = "snapshot.initial";
    EagleAuraDockIconPlane iconPlane
        __attribute__((cleanup(eagle_aura_dock_icon_plane_leave))) = { .proc = proc };
    @try {
        do {
            EagleAuraDockChildren children =
                eagle_aura_ios26_read_dock_children(proc, dock);
            if (!children.verified) {
                result = -20;
                break;
            }
            if (children.outlineStaging || children.glowStaging ||
                children.outlineRollback || children.glowRollback ||
                (!ios27Dock && (!!children.outline != !!children.glow))) {
                // A prior interrupted operation needs a separate recovery
                // attempt; never overwrite an ambiguous pair.
                result = -24;
                break;
            }
            if (ios27Dock) {
                failurePhase = "icons.admission";
                iconPlane = eagle_aura_dock_icon_plane(proc, dock, material, &children);
                if (!iconPlane.verified) { result = -20; break; }
                outlineHost = iconPlane.artHost;
                glowHost = iconPlane.glowHost;
                if (iconPlane.splitHosts) {
                    failurePhase = "snapshot.hosts.initial";
                    children = eagle_aura_ios27_read_dock_hosts(proc, dock, outlineHost, &children);
                    if (!children.verified || children.childCount > 14) { result = -20; break; }
                }
                if (children.outlineStaging || children.glowStaging ||
                    children.outlineRollback || children.glowRollback ||
                    (!!children.outline != !!children.glow)) { result = -24; break; }
            }
            oldOutlineParent = children.outline ? children.outlineParent : dock;
            oldGlowParent = children.glow ? children.glowParent : dock;
            if ((children.outline && !oldOutlineParent) || (children.glow && !oldGlowParent)) {
                result = -24;
                break;
            }
            failurePhase = "retain.previous";
            oldOutline = children.outline
                ? eagle_main_msg(
                    proc, children.outline, "retain", 0, 0, 0, 0)
                : 0;
            oldGlow = children.glow && proc.healthy &&
                !proc.lastCallTimedOut
                ? eagle_main_msg(
                    proc, children.glow, "retain", 0, 0, 0, 0)
                : 0;
            if ((children.outline && !oldOutline) ||
                (children.glow && !oldGlow) ||
                !proc.healthy || proc.lastCallTimedOut) {
                result = -24;
                break;
            }

            failurePhase = "geometry";
            CGRect bounds = CGRectZero;
            bool boundsRead = eagle_main_get_struct(
                proc, dock, "bounds", &bounds, sizeof(bounds));
            if (!boundsRead || !isfinite(bounds.size.width) ||
                !isfinite(bounds.size.height) ||
                bounds.size.width <= 0 || bounds.size.height <= 0 ||
                (!solidFill && (bounds.size.width < 250.0 ||
                bounds.size.width > 600.0 ||
                bounds.size.height < 50.0 ||
                bounds.size.height > 180.0))) {
                result = -20;
                break;
            }
            int coreMode = galleryMode || mode == 4 || solidFill ? 1 : mode;
            CGRect outlineFrame = CGRectInset(
                bounds, galleryMode ? 1.0 : 4.0,
                galleryMode ? 1.0 : 3.0);
            CGRect glowFrame = CGRectInset(
                bounds, galleryMode ? 0.0 : 7.0,
                galleryMode ? 0.0 : 7.0);
            CGFloat outlineRadius = 33.0, glowRadius = 28.0;
            if ((!galleryMode || ios27Dock) && material.verified) {
                outlineFrame = material.geometry.frame;
                outlineRadius = material.geometry.cornerRadius;
                if (galleryMode && ios27Dock) {
                    glowFrame = CGRectInset(outlineFrame, -EAGLE_DOCK_GLOW_PADDING, -EAGLE_DOCK_GLOW_PADDING);
                    glowRadius = 0;
                } else {
                    glowFrame = CGRectInset(outlineFrame, 7.0, 7.0);
                    glowRadius = MAX(0, outlineRadius - 7.0);
                }
            }
            if (ios27Dock && iconPlane.splitHosts) outlineFrame = iconPlane.artFrame;
            outlineFrame = eagle_gallery_position_rect(
                outlineFrame, 0);
            glowFrame = eagle_gallery_position_rect(glowFrame, 0);
            failurePhase = "overlay.glow";
            bool glowReady = eagle_aura_install_overlay(
                proc, glowHost, kEagleDockAuraGlowStagingTag,
                glowFrame, fullColor, tintColor, coreMode,
                glowRadius, (galleryMode && ios27Dock) || mode == EagleDockAuraSignature ? 0.0 : 0.8,
                galleryMode && ios27Dock ? 0.0 : 26.0,
                ios27Dock ? iconPlane.zPosition : 0, !solidFill, "ios26-dock-glow",
                NULL, &stagedGlow, &stagedGlowLayer);
            if (!glowReady || !stagedGlow) break;
            failurePhase = "overlay.outline";
            bool outlineReady = eagle_aura_install_overlay(
                proc, outlineHost, kEagleDockAuraStagingTag,
                outlineFrame, fullColor, tintColor, coreMode,
                outlineRadius, solidFill || (galleryMode && ios27Dock) ? 0.0 : 3.4,
                galleryMode && ios27Dock ? 0.0 : 22.0,
                ios27Dock ? iconPlane.artZPosition : 0, false, "ios26-dock-outline",
                NULL, &stagedOutline, &stagedOutlineLayer);
            if (!outlineReady || !stagedOutline) break;

            failurePhase = "candidate.curve";
            if (!solidFill && !galleryMode &&
                (!eagle_aura_copy_dock_curve(proc, stagedOutline, material) ||
                 !eagle_aura_copy_dock_curve(proc, stagedGlow, material))) break;

            failurePhase = "candidate.style";
            if (solidFill && !eagle_aura_prepare_solid_dock(
                    proc, dock, stagedOutline, stagedGlow, fullColor,
                    mode, material, outlineFrame, outlineRadius, &signatureContents,
                    ios27Dock ? stagedOutlineLayer : 0,
                    ios27Dock ? stagedGlowLayer : 0)) break;

            failurePhase = "candidate.animation";
            if (coreMode == 2) {
                uint64_t outlineLayer = ios27Dock ? stagedOutlineLayer : eagle_main_msg(
                    proc, stagedOutline, "layer", 0, 0, 0, 0);
                uint64_t glowLayer = ios27Dock ? stagedGlowLayer : eagle_main_msg(
                    proc, stagedGlow, "layer", 0, 0, 0, 0);
                bool pulseReady = outlineLayer && glowLayer &&
                    eagle_verify_island_pulse(proc, outlineLayer) &&
                    eagle_verify_island_pulse(proc, glowLayer);
                if (!pulseReady) break;
            }
            failurePhase = "candidate.artwork";
            if (galleryMode) {
                uint64_t outlineLayer = ios27Dock ? stagedOutlineLayer : eagle_main_msg(
                    proc, stagedOutline, "layer", 0, 0, 0, 0);
                uint64_t glowLayer = ios27Dock ? stagedGlowLayer : eagle_main_msg(
                    proc, stagedGlow, "layer", 0, 0, 0, 0);
                UIImage *halo = eagle_dock_gallery_glow_image(
                    red, green, blue,
                    outlineFrame.size.width, outlineFrame.size.height);
                uint64_t haloImage = halo
                    ? eagle_build_remote_image(
                        proc, UIImagePNGRepresentation(halo),
                        "ios26-dock-gallery-glow")
                    : 0;
                EagleRemoteRetainScope haloOwnership
                    __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                        .proc = proc, .object = haloImage
                    };
                uint64_t haloCG = haloImage ? eagle_main_msg(
                    proc, haloImage, "CGImage", 0, 0, 0, 0) : 0;
                if (!outlineLayer || !glowLayer || !haloCG) break;
                char galleryOpacity[32] = {0};
                char galleryRadius[32] = {0};
                snprintf(galleryOpacity, sizeof(galleryOpacity), "%.3f", gEagleDockGalleryIntensity / 100.0);
                snprintf(galleryRadius, sizeof(galleryRadius), "%.6f", outlineRadius);
                bool haloStyleReady = !ios27Dock ||
                    (eagle_dock_set_decimal(proc, glowLayer, "borderWidth", "0") &&
                     eagle_dock_set_decimal(proc, glowLayer, "shadowOpacity", "0") &&
                     eagle_dock_set_decimal(proc, glowLayer, "shadowRadius", "0") &&
                     eagle_dock_set_decimal(proc, glowLayer, "cornerRadius", "0") &&
                     eagle_main_send(proc, glowLayer, "setMasksToBounds:", 0, 0, 0, 0) &&
                     eagle_main_send(proc, glowLayer, "setContentsGravity:",
                         eagle_cached_NSString(proc, "resize"), 0, 0, 0) &&
                     eagle_dock_set_decimal(proc, stagedGlow, "alpha", galleryOpacity));
                bool outlineStyleReady = !ios27Dock ||
                    (eagle_dock_set_decimal(proc, outlineLayer, "borderWidth", "0") &&
                     eagle_dock_set_decimal(proc, outlineLayer, "shadowOpacity", "0") &&
                     eagle_dock_set_decimal(proc, outlineLayer, "cornerRadius", galleryRadius) &&
                     (!material.cornerCurve || eagle_main_send(
                         proc, outlineLayer, "setCornerCurve:", material.cornerCurve, 0, 0, 0)) &&
                     eagle_main_send(proc, outlineLayer, "setMasksToBounds:", 1, 0, 0, 0));
                bool artworkReady = outlineLayer && glowLayer && haloCG && haloStyleReady && outlineStyleReady &&
                    eagle_install_dock_gallery_texture(
                        proc, outlineLayer, mode) &&
                    eagle_main_send(
                        proc, glowLayer, "setContents:", haloCG, 0, 0, 0) &&
                    (ios27Dock || (eagle_dock_set_decimal(
                        proc, outlineLayer, "borderWidth", "0") &&
                    eagle_dock_set_decimal(
                        proc, outlineLayer, "shadowOpacity", "0") &&
                    eagle_dock_set_decimal(
                        proc, outlineLayer, "cornerRadius", "40") &&
                    eagle_main_send(
                        proc, outlineLayer, "setMasksToBounds:", 1, 0, 0, 0)));
                bool outlineContentsRead = false;
                uint64_t outlineContents = artworkReady
                    ? eagle_main_read(
                        proc, outlineLayer, "contents", 0, 0, 0, 0,
                        &outlineContentsRead)
                    : 0;
                bool glowContentsRead = false;
                uint64_t glowContents = artworkReady
                    ? eagle_main_read(
                        proc, glowLayer, "contents", 0, 0, 0, 0,
                        &glowContentsRead)
                    : 0;
                if (!artworkReady || !outlineContentsRead ||
                    !outlineContents || !glowContentsRead ||
                    !glowContents) break;
            }
            // A three-node icon path needs eleven state reads. A split-host
            // alias also verifies its inner layer plane and local bounds.
            // Keep those larger checks outside the 64-call commit reserve.
            // One/two-node single-host paths fit in its eight spare calls.
            if (ios27Dock && (iconPlane.splitHosts || iconPlane.count > 2)) {
                failurePhase = "icons.revalidation";
                if (!eagle_aura_dock_icon_plane_unchanged(proc, dock, &iconPlane)) break;
            }
            // Dock27 can reach its normal-call ceiling after both candidates
            // are ready, especially when replacing an existing Rainbow pair.
            // Reserve final candidate validation together with the commit.
            // Keep every read-back: four tag/parent reads + a bounded 16-child
            // snapshot + replacement commit use at most 56 critical calls.
            // A one/two-node icon recheck adds five/eight, within the existing
            // 64-call reserve. A split-host alias rechecks outside the scope;
            // its combined 16-child snapshot costs two extra reads, leaving
            // at most 58 critical calls. Older renderers retain their split.
            EagleRuntimeCriticalScope verificationScope
                __attribute__((cleanup(eagle_critical_scope_leave))) =
                rc_runtime_ios_major_version() == 27
                    ? eagle_critical_scope_enter(proc)
                    : (EagleRuntimeCriticalScope){0};
            (void)verificationScope;
            failurePhase = "candidate.identity";
            if (!eagle_aura_ios26_dock_view_matches(
                    proc, stagedOutline, outlineHost,
                    kEagleDockAuraStagingTag) ||
                !eagle_aura_ios26_dock_view_matches(
                    proc, stagedGlow, glowHost,
                    kEagleDockAuraGlowStagingTag)) break;
            failurePhase = "snapshot.staged";
            EagleAuraDockChildren stagedState =
                ios27Dock && iconPlane.splitHosts
                    ? eagle_aura_ios27_read_dock_hosts(proc, dock, outlineHost, NULL)
                    : eagle_aura_ios26_read_dock_children(proc, dock);
            if (!stagedState.verified ||
                stagedState.outline != children.outline ||
                stagedState.glow != children.glow ||
                stagedState.outlineStaging != stagedOutline ||
                stagedState.glowStaging != stagedGlow ||
                stagedState.outlineRollback ||
                stagedState.glowRollback ||
                (children.outline && stagedState.outlineParent != oldOutlineParent) ||
                (children.glow && stagedState.glowParent != oldGlowParent)) break;
            if (ios27Dock && !iconPlane.splitHosts && iconPlane.count <= 2) {
                failurePhase = "icons.revalidation";
                if (!eagle_aura_dock_icon_plane_unchanged(proc, dock, &iconPlane)) break;
            }

            EagleRuntimeCriticalScope commitScope
                __attribute__((cleanup(eagle_critical_scope_leave))) =
                eagle_critical_scope_enter(proc);
            (void)commitScope;
            failurePhase = "commit.promote";
            touchedOld = oldOutline || oldGlow;
            bool oldRetagged =
                (!oldOutline || eagle_main_send(
                    proc, oldOutline, "setTag:",
                    (uint64_t)kEagleDockAuraRollbackTag,
                    0, 0, 0)) &&
                (!oldGlow || eagle_main_send(
                    proc, oldGlow, "setTag:",
                    (uint64_t)kEagleDockAuraGlowRollbackTag,
                    0, 0, 0));
            bool promoted = oldRetagged &&
                eagle_main_send(
                    proc, stagedGlow, "setTag:",
                    (uint64_t)kEagleDockAuraGlowTag, 0, 0, 0) &&
                eagle_main_send(
                    proc, stagedOutline, "setTag:",
                    (uint64_t)kEagleDockAuraTag, 0, 0, 0);
            bool readback = promoted &&
                eagle_aura_ios26_dock_view_matches(
                    proc, stagedOutline, outlineHost, kEagleDockAuraTag) &&
                eagle_aura_ios26_dock_view_matches(
                    proc, stagedGlow, glowHost, kEagleDockAuraGlowTag);
            if (!readback) break;
            failurePhase = "commit.stacking";
            // Match the native icon branch's actual layer plane, then insert
            // glow and artwork immediately below that unchanged branch.
            bool stacking = solidFill || ios27Dock
                ? (ios27Dock
                    ? (eagle_aura_dock_position_below_icons(proc, dock, stagedGlow, &iconPlane, false) &&
                       eagle_aura_dock_position_below_icons(proc, dock, stagedOutline, &iconPlane, true))
                    : (eagle_aura_solid_dock_position(proc, dock, stagedGlow, material) &&
                       eagle_aura_solid_dock_position(proc, dock, stagedOutline, material)))
                : (eagle_main_send(proc, dock, "sendSubviewToBack:", stagedOutline, 0, 0, 0) &&
                   eagle_main_send(proc, dock, "sendSubviewToBack:", stagedGlow, 0, 0, 0));
            if (!stacking ||
                !eagle_aura_ios26_dock_view_matches(
                    proc, stagedOutline, outlineHost, kEagleDockAuraTag) ||
                !eagle_aura_ios26_dock_view_matches(
                    proc, stagedGlow, glowHost, kEagleDockAuraGlowTag)) break;
            failurePhase = "commit.retire";
            oldDetachAttempted = oldOutline || oldGlow;
            bool oldDetached =
                (!oldOutline || eagle_main_send(
                    proc, oldOutline, "removeFromSuperview",
                    0, 0, 0, 0)) &&
                (!oldGlow || eagle_main_send(
                    proc, oldGlow, "removeFromSuperview",
                    0, 0, 0, 0)) &&
                eagle_aura_view_is_detached(proc, oldOutline) &&
                eagle_aura_view_is_detached(proc, oldGlow);
            if (!oldDetached) break;
            if (!proc.healthy || proc.lastCallTimedOut ||
                gEagleRuntimeCache.criticalBudgetExceeded) break;
            result = 1;
        } while (0);
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception(
            "ios26-dock-apply", exception);
        result = -24;
    } @finally {
        if (result != 1 && (stagedOutline || stagedGlow || touchedOld)) {
            eagle_cleanup_scope_begin(proc);
            bool outlineRemoved = !stagedOutline || (proc.healthy &&
                eagle_main_send(
                    proc, stagedOutline, "removeFromSuperview",
                    0, 0, 0, 0));
            bool glowRemoved = !stagedGlow || (proc.healthy &&
                eagle_main_send(
                    proc, stagedGlow, "removeFromSuperview",
                    0, 0, 0, 0));
            bool stagedRemoved = outlineRemoved && glowRemoved;
            bool outlineRestored =
                eagle_aura_ios26_restore_prior_dock_view(
                    proc, oldOutlineParent, oldOutline, kEagleDockAuraTag);
            bool glowRestored =
                eagle_aura_ios26_restore_prior_dock_view(
                    proc, oldGlowParent, oldGlow, kEagleDockAuraGlowTag);
            bool oldStackingRestored = true;
            bool restackSplit = oldDetachAttempted && iconPlane.splitHosts &&
                oldOutline && oldGlow && outlineRestored && glowRestored &&
                oldOutlineParent == iconPlane.artHost && oldGlowParent == iconPlane.glowHost;
            if (restackSplit) {
                // Reattaching a detached predecessor appends it above native
                // siblings. Only a known prior split pair has these exact
                // anchors; legacy artwork in Dock is left quarantined.
                bool oldGlowPositioned = eagle_aura_dock_position_below_icons(
                    proc, dock, oldGlow, &iconPlane, false);
                bool oldOutlinePositioned = eagle_aura_dock_position_below_icons(
                    proc, dock, oldOutline, &iconPlane, true);
                oldStackingRestored = oldGlowPositioned && oldOutlinePositioned;
            }
            bool rollbackVerified = stagedRemoved &&
                eagle_aura_view_is_detached(proc, stagedOutline) &&
                eagle_aura_view_is_detached(proc, stagedGlow) &&
                outlineRestored && glowRestored && oldStackingRestored &&
                proc.healthy && !proc.lastCallTimedOut &&
                !gEagleRuntimeCache.cleanupBudgetExceeded;
            eagle_aura_trace(
                "ios26.dock.rollback",
                "verified=%d staged=%d,%d old=%d,%d restackSplit=%d oldStacking=%d",
                rollbackVerified,
                stagedOutline != 0, stagedGlow != 0,
                oldOutline != 0, oldGlow != 0, restackSplit, oldStackingRestored);
            // A detached predecessor can be reattached and retagged, but
            // its original stacking relative to system children is not
            // proven. Quarantine even when the structural rollback reads
            // back, rather than claiming the previous appearance survived.
            if (!rollbackVerified || oldDetachAttempted) result = -24;
            eagle_cleanup_scope_end(proc);
        }
        if (stagedOutline && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, stagedOutline);
        }
        if (stagedGlow && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, stagedGlow);
        }
        if (oldOutline && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, oldOutline);
        }
        if (oldGlow && proc.healthy && !proc.lastCallTimedOut) {
            RemoteArbCall(proc, objc_release, oldGlow);
        }
    }
    if (result != 1) {
        eagle_aura_trace(
            "ios26.dock.reject",
            "phase=%s mode=%d mainCalls=%u criticalCalls=%u budgetExceeded=%d criticalExceeded=%d",
            failurePhase, mode, gEagleRuntimeCache.mainCallCount,
            gEagleRuntimeCache.criticalCallCount,
            gEagleRuntimeCache.budgetExceeded,
            gEagleRuntimeCache.criticalBudgetExceeded);
    }
    eagle_aura_trace(
        "ios26.dock.result",
        "value=%d nativeReadback=%d visibleEffect=unverified",
        result, result == 1);
    return result;
}

// Returns an owned current native canvas, or zero after a verified nil/absent
// getter. Restore does not depend on the icon-list admission used by Apply.
static uint64_t eagle_aura_dock_restore_canvas(
    RemoteCall *proc, uint64_t dock, bool *verifiedOut
) {
    if (verifiedOut) *verifiedOut = false;
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return 0;
    const char *selectors[] = { "backgroundView", "_backgroundView" };
    for (size_t route = 0; route < 2; route++) {
        bool respondsRead = false;
        uint64_t responds = eagle_aura_ios26_dock_read(proc, dock, "respondsToSelector:",
            eagle_cached_sel(proc, selectors[route]), &respondsRead);
        if (!respondsRead) return 0;
        if (!responds) continue;
        bool canvasRead = false;
        uint64_t canvas = eagle_aura_ios26_dock_read(proc, dock, selectors[route], 0, &canvasRead);
        if (!canvasRead) return 0;
        if (!canvas) continue;
        bool classRead = false, parentRead = false;
        uint64_t viewClass = eagle_cached_class(proc, "UIView");
        uint64_t isView = viewClass ? eagle_aura_ios26_dock_read(
            proc, canvas, "isKindOfClass:", viewClass, &classRead) : 0;
        uint64_t parent = isView ? eagle_aura_ios26_dock_read(
            proc, canvas, "superview", 0, &parentRead) : 0;
        if (!classRead || !isView || !parentRead || parent != dock || canvas == dock) return 0;
        uint64_t retained = RemoteArbCall(proc, objc_retain, canvas);
        if (!retained || !proc.healthy || proc.lastCallTimedOut) return 0;
        if (verifiedOut) *verifiedOut = true;
        return retained;
    }
    if (verifiedOut) *verifiedOut = proc.healthy && !proc.lastCallTimedOut;
    return 0;
}

// The alias layout keeps artwork inside the native canvas and glow in Dock.
// Scan both current known hosts before removal, including legacy pairs whose
// artwork still lives in Dock. Every retained object is verified against its
// own parent; native canvas/list contents are never selected by class or role.
static int eagle_aura_restore_dock_ios27(RemoteCall *proc, uint64_t dock) {
    if (!proc || !dock || !proc.healthy || proc.lastCallTimedOut) return -19;
    EagleRemoteRetainScope canvasOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = { .proc = proc };
    EagleAuraIOS26DockSnapshot outer
        __attribute__((cleanup(eagle_aura_ios26_dock_snapshot_release))) = { .proc = proc };
    EagleAuraIOS26DockSnapshot inner
        __attribute__((cleanup(eagle_aura_ios26_dock_snapshot_release))) = { .proc = proc };
    bool cleanupActive = false;
    int result = -19;
    @try {
        do {
            bool canvasProbed = false;
            canvasOwnership.object = eagle_aura_dock_restore_canvas(proc, dock, &canvasProbed);
            if (!canvasProbed) break;
            uint64_t canvas = canvasOwnership.object;
            outer = eagle_aura_ios26_dock_snapshot(proc, dock);
            if (!outer.verified) break;
            if (canvas) inner = eagle_aura_ios26_dock_snapshot(proc, canvas);
            else inner.verified = true;
            if (!inner.verified || outer.childCount + inner.childCount > 16 ||
                outer.count + inner.count > 16) break;
            EagleAuraIOS26DockSnapshot *snapshots[] = { &outer, &inner };
            uint64_t hosts[] = { dock, canvas };
            size_t hostCount = canvas ? 2 : 1;
            eagle_cleanup_scope_begin(proc);
            cleanupActive = true;
            bool allSent = true;
            for (size_t group = 0; group < hostCount; group++) {
                for (int index = 0; index < snapshots[group]->count; index++) {
                    bool stillOwned = eagle_aura_ios26_dock_view_matches(proc,
                        snapshots[group]->views[index], hosts[group], snapshots[group]->tags[index]);
                    bool sent = stillOwned && proc.healthy && !proc.lastCallTimedOut &&
                        eagle_main_send(proc, snapshots[group]->views[index],
                            "removeFromSuperview", 0, 0, 0, 0);
                    allSent = sent && allSent;
                }
            }
            EagleAuraIOS26DockSnapshot afterOuter
                __attribute__((cleanup(eagle_aura_ios26_dock_snapshot_release))) =
                eagle_aura_ios26_dock_snapshot(proc, dock);
            EagleAuraIOS26DockSnapshot afterInner
                __attribute__((cleanup(eagle_aura_ios26_dock_snapshot_release))) = { .proc = proc };
            if (canvas) afterInner = eagle_aura_ios26_dock_snapshot(proc, canvas);
            else afterInner.verified = true;
            bool verified = allSent && afterOuter.verified && afterInner.verified &&
                afterOuter.count == 0 && afterInner.count == 0 &&
                proc.healthy && !proc.lastCallTimedOut && !gEagleRuntimeCache.cleanupBudgetExceeded;
            eagle_aura_trace("ios27.dock.restore",
                "verified=%d hosts=%zu selected=%d directChildren=%llu allSent=%d visibleEffect=unverified",
                verified, hostCount, outer.count + inner.count,
                (unsigned long long)(outer.childCount + inner.childCount), allSent);
            result = verified ? 0 : -19;
        } while (0);
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception("ios27-dock-restore", exception);
        result = -19;
    } @finally {
        if (cleanupActive) eagle_cleanup_scope_end(proc);
    }
    return result;
}

static int eagle_aura_restore_dock_ios26(
    RemoteCall *proc, uint64_t dock
) {
    if (rc_runtime_ios_major_version() == 27)
        return eagle_aura_restore_dock_ios27(proc, dock);
    if (!proc || !dock || !proc.healthy ||
        proc.lastCallTimedOut) return -19;
    // A stopped Apply can leave duplicate Eagle tags. The unique-slot Apply
    // reader rightly rejects those, but Restore must collect every direct
    // child with one of Eagle's six tags and remove them all. Stock children
    // never enter the retained snapshot.
    EagleAuraIOS26DockSnapshot owned
        __attribute__((cleanup(eagle_aura_ios26_dock_snapshot_release))) =
        eagle_aura_ios26_dock_snapshot(proc, dock);
    bool cleanupActive = false;
    int result = -19;
    @try {
        do {
            if (!owned.verified) break;
            eagle_cleanup_scope_begin(proc);
            cleanupActive = true;
            bool allSent = true;
            for (int index = 0; index < owned.count; index++) {
                bool stillOwned = eagle_aura_ios26_dock_view_matches(
                    proc, owned.views[index], dock, owned.tags[index]);
                bool sent = stillOwned && proc.healthy &&
                    !proc.lastCallTimedOut &&
                    eagle_main_send(
                        proc, owned.views[index],
                        "removeFromSuperview", 0, 0, 0, 0);
                allSent = sent && allSent;
            }
            EagleAuraIOS26DockSnapshot after
                __attribute__((cleanup(
                    eagle_aura_ios26_dock_snapshot_release))) =
                eagle_aura_ios26_dock_snapshot(proc, dock);
            bool verified = allSent && after.verified &&
                after.count == 0 &&
                proc.healthy && !proc.lastCallTimedOut &&
                !gEagleRuntimeCache.cleanupBudgetExceeded;
            eagle_aura_trace(
                "ios26.dock.restore",
                "verified=%d selected=%d allSent=%d visibleEffect=unverified",
                verified, owned.count, allSent);
            result = verified ? 0 : -19;
        } while (0);
    } @catch (NSException *exception) {
        eagle_aura_trace_module_exception(
            "ios26-dock-restore", exception);
        result = -19;
    } @finally {
        if (cleanupActive) eagle_cleanup_scope_end(proc);
    }
    return result;
}

// The exact-host Dock transaction is structurally independent of the OS.
// Keep the iOS 16 ABI selection scoped to its Apply call; Restore only reads
// and removes Eagle-tagged direct children through the main-thread bridge.
static int eagle_aura_apply_dock_ios16(
    RemoteCall *proc, uint64_t dock,
    uint64_t fullColor, uint64_t tintColor,
    int mode, int red, int green, int blue
) {
    if (!rc_runtime_is_ios16() || gEagleIOS16DockRendererActive) return -24;
    gEagleIOS16DockRendererActive = true;
    @try {
        return eagle_aura_apply_dock_ios26(
            proc, dock, fullColor, tintColor, mode, red, green, blue);
    } @finally {
        gEagleIOS16DockRendererActive = false;
    }
}

int eagle_set_aura_studio(RemoteCall *proc,
                          int red,
                          int green,
                          int blue,
                          int mode,
                          uint32_t flags) {
    @autoreleasepool {
    // Dock and Island remain independent one-surface operations. Dock uses a
    // manager-owned borrowed host only for this synchronous call.
    @try {
        NSInteger iosMajor = rc_runtime_ios_major_version();
        eagle_aura_trace(
            "entry",
            "ios=%ld mode=%d flags=0x%x rgb=%d,%d,%d",
            (long)iosMajor,
            mode,
            flags,
            red,
            green,
            blue
        );
        if (!proc) return -1;
        EagleRuntimeOperationScope operationScope
            __attribute__((cleanup(eagle_runtime_operation_leave))) =
            eagle_runtime_operation_enter(proc);
        (void)operationScope;
        if (mode < 0 || (mode > EagleIslandGalleryLive && mode != EagleIslandAuraSignature &&
            !eagle_aura_is_solid_dock_mode(mode))) return -3;
        bool ios26Candidate = (iosMajor == 26 || iosMajor == 27) &&
            rc_runtime_is_ios26_effect_candidate();
        bool ios16Candidate = iosMajor == 16;
        if (!ios16Candidate && iosMajor != 17 && iosMajor != 18 &&
            !ios26Candidate) {
            return -5;
        }
        if (!proc.healthy || proc.lastCallTimedOut) return -23;
        if (!proc.creatingExtraThread) return -4;

        red = MAX(0, MIN(red, 255));
        green = MAX(0, MIN(green, 255));
        blue = MAX(0, MIN(blue, 255));
        // Stable rollout: only the two surfaces that have a verified live
        // SpringBoard host may be requested. Old saved Screen/Battery/Lock
        // bits are ignored before any private controller lookup can occur.
        const uint32_t supportedFlags =
            EagleAuraStudioIsland |
            EagleAuraStudioDock;
        uint32_t requestedFlags = flags & supportedFlags;
        // Remove is deliberately scoped. flags=0 used to probe and mutate both
        // private hosts, making a harmless cleanup request as risky and slow as
        // two Apply operations. Callers must now name the one module to remove;
        // an empty request is a no-op error with zero SpringBoard traffic.
        if (requestedFlags == 0) return -2;
        // Each native invocation owns exactly one SpringBoard subtree. Swift
        // may sequence Island and Dock with independent colors/modes and fresh
        // RemoteCall sessions, but the native boundary refuses a combined
        // mutation so a future caller cannot accidentally repaint both or
        // report partial success with one shared color payload.
        if ((requestedFlags & (requestedFlags - 1u)) != 0) {
            eagle_aura_trace(
                "validation",
                "result=failed reason=multi-module flags=0x%x noMutation=1",
                requestedFlags
            );
            return -22;
        }
        bool restoring = mode == 0;
        int effectiveMode = restoring ? 0 : mode;
        bool islandSelected =
            (requestedFlags & EagleAuraStudioIsland);
        bool dockSelected =
            (requestedFlags & EagleAuraStudioDock);
        EagleIOS27DockDispatchScope dockDispatchScope
            __attribute__((cleanup(eagle_ios27_dock_dispatch_leave))) =
            eagle_ios27_dock_dispatch_enter(iosMajor == 27 && dockSelected);
        (void)dockDispatchScope;
        if (islandSelected && (eagle_is_dock_gallery_mode(effectiveMode) ||
            eagle_aura_is_solid_dock_mode(effectiveMode))) {
            eagle_aura_trace(
                "validation",
                "result=failed reason=dock-only-mode mode=%d noMutation=1",
                effectiveMode
            );
            return -3;
        }
        if (dockSelected && effectiveMode > 4 &&
            !eagle_is_dock_gallery_mode(effectiveMode) &&
            !eagle_aura_is_solid_dock_mode(effectiveMode)) {
            eagle_aura_trace(
                "validation",
                "result=failed reason=island-only-mode mode=%d noMutation=1",
                effectiveMode
            );
            return -3;
        }
        bool islandRequested = !restoring && islandSelected;
        bool dockRequested = !restoring && dockSelected;
        // Tint is intentionally isolated to Island while its native
        // gain-map contract is verified. This prevents a successful Dock
        // overlay from masking an Island rollback result such as -16/-18.
        if (effectiveMode == 3 && islandRequested) dockRequested = false;
        // Island owns its color construction. Avoid creating the same UIColor
        // objects in this wrapper unless Dock is the active module.
        // Keep Dock color construction to the two calls used by the last
        // working renderer. An extra clearColor capability probe is itself a
        // private SpringBoard round-trip and caused immediate -6 failures on
        // this point release.
        uint64_t fullColor = 0;
        uint64_t tintColor = 0;
        if (dockRequested) {
            eagle_aura_trace("dock.color", "phase=before-full");
            fullColor = (eagle_is_dock_gallery_mode(effectiveMode) || effectiveMode == EagleDockAuraSignature)
                ? eagle_main_msg(proc, eagle_cached_class(proc, "UIColor"), "whiteColor", 0, 0, 0, 0)
                : effectiveMode == EagleDockAuraSolidRainbow
                    ? eagle_dock_palette_color(proc, 255, 59, 48)
                    : eagle_dock_palette_color(proc, red, green, blue);
            eagle_aura_trace(
                "dock.color",
                "phase=after-full value=%d healthy=%d timeout=%d",
                fullColor != 0,
                proc.healthy,
                proc.lastCallTimedOut
            );
            if (proc.healthy && !proc.lastCallTimedOut) {
                eagle_aura_trace("dock.color", "phase=before-tint");
                // Keep the same validated palette object for the diffuse
                // Dock fill; no second float-ABI color construction occurs.
                tintColor = fullColor;
                eagle_aura_trace(
                    "dock.color",
                    "phase=after-tint value=%d healthy=%d timeout=%d",
                    tintColor != 0,
                    proc.healthy,
                    proc.lastCallTimedOut
                );
            }
        }
        if (dockRequested && (!fullColor || !tintColor)) return -6;

        EagleDisplayGeometry display = eagle_display_geometry();
        eagle_aura_trace(
            "display.geometry",
            "mode=%s logical=%.1fx%.1f standard=%.1fx%.1f native=%.0fx%.0f renderScale=%.4f nativeScale=%.4f factor=%.4f,%.4f",
            display.displayZoomed ? "zoomed" : "standard",
            display.logicalBounds.size.width,
            display.logicalBounds.size.height,
            display.standardLogicalSize.width,
            display.standardLogicalSize.height,
            display.nativePixels.width,
            display.nativePixels.height,
            display.renderScale,
            display.nativeScale,
            display.xFactor,
            display.yFactor
        );
        // Screen, Battery and Lock are deliberately isolated until each gets
        // a device-tested host. Keeping these nil also prevents Restore/Apply
        // from probing unstable iOS 17/18 private controller paths.
        uint64_t globalHost = 0;
        uint64_t legacyVolumeParent = 0;
        uint64_t legacyNotificationParent = 0;
        uint64_t lockParent = 0;
        // Island-only Apply must never discover or reset Dock. The Dock lookup
        // has its own expensive controller chain and may be unavailable while
        // Eagle is foreground. Restore remains the explicit all-stable cleanup.
        uint64_t dock = 0;
        EagleRemoteRetainScope ios26DockOwnership
            __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc,
                .object = 0
            };
        if (dockSelected) {
            @try {
                dock = ios16Candidate
                    ? eagle_aura_dock_view_ios16(proc)
                    : ios26Candidate
                        ? eagle_aura_dock_view_ios26(proc)
                        : eagle_aura_dock_view(proc);
                if (ios16Candidate && dock) {
                    ios26DockOwnership.object = dock;
                }
                if (ios26Candidate && dock) {
                    dock = eagle_main_msg(
                        proc, dock, "retain", 0, 0, 0, 0);
                    ios26DockOwnership.object = dock;
                }
            } @catch (NSException *exception) {
                // Host discovery is read-only. Keep an unavailable Dock out
                // of the renderer and preserve the precise exception in the
                // diagnostic instead of collapsing the whole Aura call to -7.
                eagle_aura_trace_module_exception(
                    "dock-host", exception);
                dock = 0;
            }
        }

        // Every Apply is a full reconciliation. Cleanup is isolated so one
        // unavailable private surface cannot abort unrelated modules.
        eagle_aura_remove_overlay_safely(
            proc, globalHost, kEagleScreenAuraTag, "screen-cleanup");
        eagle_aura_remove_overlay_safely(
            proc, globalHost, kEagleBatteryHaloTag, "battery-cleanup");
        eagle_aura_remove_overlay_safely(
            proc,
            legacyVolumeParent,
            kEagleLegacyVolumeAuraTag,
            "legacy-volume-cleanup"
        );
        eagle_aura_remove_overlay_safely(
            proc,
            legacyNotificationParent,
            kEagleLegacyNotificationAuraTag,
            "legacy-notification-cleanup"
        );
        eagle_aura_remove_overlay_safely(
            proc, lockParent, kEagleLockAuraTag, "lock-cleanup");
        bool dockRestoreReady = !restoring || !dockSelected;
        int dockRestoreResult = 0;
        if (restoring && dockSelected) {
            @try {
                if (ios16Candidate || ios26Candidate) {
                    dockRestoreResult = eagle_aura_restore_dock_ios26(
                        proc, dock);
                    dockRestoreReady = dockRestoreResult == 0;
                } else {
                    dockRestoreReady = eagle_aura_install_dock(
                        proc, dock, 0, 0, 0, NULL, 0, 0, 0, &dockRestoreResult);
                }
            } @catch (NSException *exception) {
                dockRestoreReady = false;
                dockRestoreResult = ios16Candidate || ios26Candidate ? -19 : -24;
                eagle_aura_trace_module_exception("dock-cleanup", exception);
            }
        }

        int appliedFlags = 0;
        int islandResult = islandSelected ? -1 : 0;
        bool motionDegraded = false;
        if (islandSelected) {
            @try {
                islandResult = eagle_set_island_aura(
                    proc,
                    red,
                    green,
                    blue,
                    restoring ? 0 : effectiveMode
                );
                if (islandRequested && islandResult >= 0) {
                    appliedFlags |= EagleAuraStudioIsland;
                    if (eagle_island_uses_rainbow_motion(effectiveMode) &&
                        islandResult == 4) {
                        motionDegraded = true;
                    }
                }
            } @catch (NSException *exception) {
                eagle_aura_trace_module_exception("island", exception);
            }
        }
        eagle_aura_trace(
            "module.end",
            "name=island selected=%d restoring=%d applied=%d result=%d",
            islandSelected,
            restoring,
            (appliedFlags & EagleAuraStudioIsland) != 0,
            islandResult
        );

        bool screenRequested = !restoring &&
            (requestedFlags & EagleAuraStudioScreen);
        bool screenApplied = false;
        if (screenRequested && globalHost) {
            @try {
                CGRect frame = eagle_display_scale_standard_rect(
                    display,
                    CGRectMake(
                        3.0,
                        3.0,
                        display.standardLogicalSize.width - 6.0,
                        display.standardLogicalSize.height - 6.0
                    )
                );
                screenApplied = eagle_aura_install_overlay(
                    proc, globalHost, kEagleScreenAuraTag, frame,
                    fullColor, tintColor, effectiveMode,
                    52.0 * display.visualFactor,
                    3.2 * display.visualFactor,
                    22.0 * display.visualFactor,
                    0,
                    false,
                    "screen",
                    NULL,
                    NULL,
                    NULL
                );
                if (screenApplied) {
                    appliedFlags |= EagleAuraStudioScreen;
                }
            } @catch (NSException *exception) {
                eagle_aura_trace_module_exception("screen", exception);
                eagle_aura_remove_overlay_safely(
                    proc, globalHost, kEagleScreenAuraTag, "screen-rollback");
            }
        }
        eagle_aura_trace(
            "module.end",
            "name=screen requested=%d host=%d applied=%d",
            screenRequested,
            globalHost != 0,
            screenApplied
        );

        bool batteryRequested = !restoring &&
            (requestedFlags & EagleAuraStudioBatteryHalo);
        bool batteryApplied = false;
        if (batteryRequested && globalHost) {
            @try {
                CGRect frame = eagle_display_scale_standard_rect(
                    display,
                    CGRectMake(
                        display.standardLogicalSize.width - 55.0,
                        9.0,
                        46.0,
                        25.0
                    )
                );
                batteryApplied = eagle_aura_install_overlay(
                    proc, globalHost, kEagleBatteryHaloTag, frame,
                    fullColor, tintColor, effectiveMode,
                    12.5 * display.visualFactor,
                    2.6 * display.visualFactor,
                    14.0 * display.visualFactor,
                    0,
                    true,
                    "battery-halo",
                    NULL,
                    NULL,
                    NULL
                );
                if (batteryApplied) {
                    appliedFlags |= EagleAuraStudioBatteryHalo;
                }
            } @catch (NSException *exception) {
                eagle_aura_trace_module_exception("battery-halo", exception);
                eagle_aura_remove_overlay_safely(
                    proc,
                    globalHost,
                    kEagleBatteryHaloTag,
                    "battery-rollback"
                );
            }
        }
        eagle_aura_trace(
            "module.end",
            "name=battery-halo requested=%d host=%d applied=%d",
            batteryRequested,
            globalHost != 0,
            batteryApplied
        );

        bool dockApplied = false;
        bool dockRainbowReady = effectiveMode != 4;
        int dockApplyResult = 0;
        if (dockRequested && dock) {
            @try {
                if (ios16Candidate || ios26Candidate) {
                    dockApplyResult = ios16Candidate
                        ? eagle_aura_apply_dock_ios16(
                            proc, dock, fullColor, tintColor,
                            effectiveMode, red, green, blue)
                        : eagle_aura_apply_dock_ios26(
                            proc, dock, fullColor, tintColor,
                            effectiveMode, red, green, blue);
                    dockApplied = dockApplyResult == 1;
                    dockRainbowReady = effectiveMode != 4;
                } else {
                    dockApplied = eagle_aura_install_dock(
                        proc,
                        dock,
                        fullColor,
                        tintColor,
                        effectiveMode,
                        &dockRainbowReady,
                        red, green, blue, &dockApplyResult
                    );
                }
                if (dockApplied) {
                    appliedFlags |= EagleAuraStudioDock;
                    if (effectiveMode == 4 && !dockRainbowReady) {
                        motionDegraded = true;
                    }
                }
            } @catch (NSException *exception) {
                eagle_aura_trace_module_exception("dock", exception);
                dockApplyResult = ios16Candidate || ios26Candidate || eagle_aura_is_solid_dock_mode(effectiveMode)
                    ? -24 : -21;
                if (!ios16Candidate && !ios26Candidate && !eagle_aura_is_solid_dock_mode(effectiveMode) && proc.healthy &&
                    !proc.lastCallTimedOut) {
                    (void)eagle_aura_remove_dock_overlay(
                        proc, dock, kEagleDockAuraTag);
                    (void)eagle_aura_remove_dock_overlay(
                        proc, dock, kEagleDockAuraGlowTag);
                }
                eagle_aura_trace(
                    "dock.exception.rollback",
                    "attempted=%d renderer=f33bd8a-main",
                    proc.healthy && !proc.lastCallTimedOut
                );
            }
        }
        eagle_aura_trace(
            "module.end",
            "name=dock requested=%d host=%d applied=%d rainbow=%d",
            dockRequested,
            dock != 0,
            dockApplied,
            dockRainbowReady
        );

        bool lockRequested = !restoring &&
            (requestedFlags & EagleAuraStudioLock);
        bool lockApplied = false;
        if (lockRequested && lockParent) {
            @try {
                CGRect frame = eagle_display_scale_standard_rect(
                    display,
                    CGRectMake(
                        (display.standardLogicalSize.width - 46.0) / 2.0,
                        56.0,
                        46.0,
                        46.0
                    )
                );
                lockApplied = eagle_aura_install_overlay(
                    proc, lockParent, kEagleLockAuraTag, frame,
                    fullColor, tintColor, effectiveMode,
                    23.0 * display.visualFactor,
                    3.0 * display.visualFactor,
                    18.0 * display.visualFactor,
                    0,
                    true,
                    "lock",
                    NULL,
                    NULL,
                    NULL
                );
                if (lockApplied) {
                    appliedFlags |= EagleAuraStudioLock;
                }
            } @catch (NSException *exception) {
                eagle_aura_trace_module_exception("lock", exception);
                eagle_aura_remove_overlay_safely(
                    proc, lockParent, kEagleLockAuraTag, "lock-rollback");
            }
        }
        eagle_aura_trace(
            "module.end",
            "name=lock requested=%d host=%d applied=%d",
            lockRequested,
            lockParent != 0,
            lockApplied
        );

        eagle_aura_trace(
            "result",
            "raw=0x%x requested=0x%x applied=0x%x islandResult=%d restoring=%d mainCalls=%u budgetExceeded=%d",
            flags,
            requestedFlags,
            appliedFlags,
            islandResult,
            restoring,
            gEagleRuntimeCache.mainCallCount,
            gEagleRuntimeCache.budgetExceeded
        );
        if (restoring) {
            if (islandSelected && islandResult < 0) return islandResult;
            return dockRestoreReady ? 0 :
                (dockSelected &&
                 dockRestoreResult < 0
                    ? dockRestoreResult : -19);
        }
        if (appliedFlags) {
            return appliedFlags |
                (motionDegraded ? EagleAuraStudioMotionDegraded : 0);
        }
        if (islandRequested && islandResult < 0) {
            return islandResult;
        }
        if (dockRequested) return dock
            ? ((ios16Candidate || ios26Candidate || eagle_aura_is_solid_dock_mode(effectiveMode)) && dockApplyResult < 0
                ? dockApplyResult : -21)
            : -20;
        return -2;
    } @catch (NSException *exception) {
        const char *name = exception.name ? exception.name.UTF8String : "unknown";
        const char *reason = exception.reason ? exception.reason.UTF8String : "unknown";
        eagle_aura_trace("exception", "name=%s reason=%s", name, reason);
        return -7;
    }
    }
}

// MARK: - Eagle Battery Aura

static void eagle_battery_trace(const char *stage, const char *format, ...) {
    struct timespec now = {0};
    struct tm localTime = {0};
    char timestamp[32] = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    localtime_r(&now.tv_sec, &localTime);
    strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &localTime);

    fprintf(stdout,
            "[%s.%03ld] (eagle.battery.native) stage=%s",
            timestamp,
            now.tv_nsec / 1000000L,
            stage ? stage : "unknown");
    if (format && format[0]) {
        fputc(' ', stdout);
        va_list args;
        va_start(args, format);
        vfprintf(stdout, format, args);
        va_end(args);
    }
    fputc('\n', stdout);
    fflush(stdout);
}

typedef struct {
    int viewCount;
    int wrapperCount;
    int rootCount;
    uint64_t matchedClass;
    const char *matchedClassName;
} EagleBatteryDiscovery;

static bool eagle_battery_is_drawable_view(RemoteCall *proc, uint64_t candidate) {
    return candidate &&
        eagle_main_responds(proc, candidate, "_batteryFillColor") &&
        eagle_main_responds(proc, candidate, "layer");
}

// Asking UIKit for one hierarchy description is dramatically cheaper and more
// stable than issuing several remote calls for every descendant. The returned
// addresses are treated only as candidates and are validated against the live
// Objective-C class before use.
static int eagle_collect_battery_views_from_description(RemoteCall *proc,
                                                        uint64_t root,
                                                        uint64_t batteryClass,
                                                        const char *className,
                                                        uint64_t *output,
                                                        int *outputCount,
                                                        int capacity,
                                                        int *wrapperCount) {
    if (!proc || !root || !batteryClass || !className || !output ||
        !outputCount || *outputCount >= capacity) return -1;
    if (!eagle_main_responds(proc, root, "recursiveDescription")) return -1;

    uint64_t description = eagle_main_msg(
        proc, root, "recursiveDescription", 0, 0, 0, 0);
    uint64_t utf8 = description
        ? eagle_main_msg(proc, description, "UTF8String", 0, 0, 0, 0)
        : 0;
    enum { maximumDescriptionLength = 2 * 1024 * 1024 };
    // Bound the scan inside SpringBoard as well as the local copy. A partial
    // description cannot establish the complete set of battery candidates.
    uint64_t remoteLength = utf8
        ? RemoteArbCall(proc, strnlen, utf8, maximumDescriptionLength + 1)
        : 0;
    if (!utf8 || !remoteLength) return -1;
    if (remoteLength > maximumDescriptionLength) {
        eagle_battery_trace(
            "discovery.reject", "reason=description-too-large limit=%d",
            maximumDescriptionLength);
        return -8;
    }
    size_t length = (size_t)remoteLength;
    char *text = calloc(length + 1, 1);
    if (!text) return -1;
    if (![proc remoteRead:utf8 to:text size:length]) {
        free(text);
        return -1;
    }
    text[length] = '\0';
    if (wrapperCount && strstr(text, "UIStatusBarBatteryItemView")) {
        *wrapperCount = MAX(*wrapperCount, 1);
    }

    char concretePattern[160] = {0};
    snprintf(concretePattern, sizeof(concretePattern), "<%s:", className);
    static const char *dynamicPattern = "<EagleBatteryAuraV2_";
    const char *patterns[] = { concretePattern, dynamicPattern };
    int initialCount = *outputCount;
    for (size_t patternIndex = 0;
         patternIndex < sizeof(patterns) / sizeof(patterns[0]) &&
             *outputCount < capacity;
         patternIndex++) {
        const char *cursor = text;
        while ((cursor = strstr(cursor, patterns[patternIndex])) != NULL &&
               *outputCount < capacity) {
            const char *addressText = strstr(cursor, "0x");
            if (!addressText || addressText - cursor > 192) {
                cursor += strlen(patterns[patternIndex]);
                continue;
            }
            char *end = NULL;
            uint64_t candidate = strtoull(addressText, &end, 0);
            cursor = end && end > addressText ? end : addressText + 2;
            if (!candidate || (candidate & 0x7) != 0) continue;
            bool isConcreteBattery = eagle_main_msg(
                proc, candidate, "isKindOfClass:", batteryClass, 0, 0, 0) != 0;
            if (isConcreteBattery && eagle_battery_is_drawable_view(proc, candidate)) {
                eagle_append_unique_pointer(output, outputCount, capacity, candidate);
            }
        }
    }
    int matches = *outputCount - initialCount;
    eagle_battery_trace(
        "discovery.description",
        "class=%s bytes=%zu truncated=%d matches=%d",
        className,
        length,
        remoteLength > maximumDescriptionLength,
        matches
    );
    free(text);
    return matches;
}

static int eagle_collect_battery_views_from_root(RemoteCall *proc,
                                                 uint64_t root,
                                                 uint64_t batteryClass,
                                                 uint64_t wrapperClass,
                                                 uint64_t *output,
                                                 int *outputCount,
                                                 int capacity,
                                                 int *wrapperCount) {
    if (!proc || !root || !batteryClass || !output || !outputCount ||
        *outputCount >= capacity) return 0;

    // Bounded fallback for builds where recursiveDescription is unavailable.
    // All normal iOS 17/18 paths use the single-pass description route above.
    enum { queueCapacity = 256 };
    uint64_t queue[queueCapacity] = {0};
    uint8_t depths[queueCapacity] = {0};
    int head = 0;
    int tail = 0;
    int initialCount = *outputCount;
    queue[tail] = root;
    depths[tail++] = 0;

    while (head < tail && *outputCount < capacity) {
        uint64_t candidate = queue[head];
        uint8_t depth = depths[head++];
        if (!candidate) continue;

        bool isWrapper = wrapperClass && eagle_main_msg(
            proc, candidate, "isKindOfClass:", wrapperClass, 0, 0, 0) != 0;
        if (isWrapper && wrapperCount) (*wrapperCount)++;

        bool isConcreteBattery = eagle_main_msg(
            proc, candidate, "isKindOfClass:", batteryClass, 0, 0, 0) != 0;
        if (isConcreteBattery && eagle_battery_is_drawable_view(proc, candidate)) {
            eagle_append_unique_pointer(output, outputCount, capacity, candidate);
            continue;
        }

        // A UIStatusBarBatteryItemView is a container, not the drawable glyph.
        // Always descend through it. Treating it as the battery was the source
        // of the old false-positive tintColor verification.
        if (depth >= 12) continue;
        uint64_t subviews = eagle_main_msg(proc, candidate, "subviews", 0, 0, 0, 0);
        if (!subviews) continue;
        uint64_t count = eagle_main_msg(proc, subviews, "count", 0, 0, 0, 0);
        if (count > 64) count = 64;
        for (uint64_t index = 0; index < count && tail < queueCapacity; index++) {
            uint64_t child = eagle_main_msg(
                proc, subviews, "objectAtIndex:", index, 0, 0, 0);
            if (!child) continue;
            queue[tail] = child;
            depths[tail++] = depth + 1;
        }
    }
    return *outputCount - initialCount;
}

static void eagle_battery_append_array_roots(RemoteCall *proc,
                                             uint64_t array,
                                             uint64_t *roots,
                                             int *rootCount,
                                             int capacity,
                                             uint64_t maximum) {
    if (!array || !roots || !rootCount || *rootCount >= capacity ||
        !eagle_main_responds(proc, array, "count") ||
        !eagle_main_responds(proc, array, "objectAtIndex:")) return;
    uint64_t count = eagle_main_msg(proc, array, "count", 0, 0, 0, 0);
    if (count > maximum) count = maximum;
    for (uint64_t index = 0; index < count && *rootCount < capacity; index++) {
        uint64_t object = eagle_main_msg(
            proc, array, "objectAtIndex:", index, 0, 0, 0);
        if (object) eagle_append_unique_pointer(roots, rootCount, capacity, object);
    }
}

// UIApplication.windows is not the authoritative window list for SpringBoard.
// In particular, the live status-bar scene can be omitted even while
// statusBarForEmbeddedDisplay returns a small legacy proxy. If a broad list is
// consulted, retain only actual status-bar windows instead of recursively
// describing every Home Screen, app-switcher and overlay window.
static void eagle_battery_append_typed_status_bar_windows(RemoteCall *proc,
                                                          uint64_t windows,
                                                          uint64_t *roots,
                                                          int *rootCount,
                                                          int capacity) {
    if (!windows || !roots || !rootCount || *rootCount >= capacity ||
        !eagle_main_responds(proc, windows, "count") ||
        !eagle_main_responds(proc, windows, "objectAtIndex:")) return;

    static const char *windowClassNames[] = {
        "SBStatusBarWindow",
        "UIStatusBarWindow",
        "_UIStatusBarWindow",
    };
    uint64_t windowClasses[
        sizeof(windowClassNames) / sizeof(windowClassNames[0])
    ] = {0};
    for (size_t index = 0;
         index < sizeof(windowClassNames) / sizeof(windowClassNames[0]);
         index++) {
        windowClasses[index] = remote_getClass(proc, windowClassNames[index]);
    }

    uint64_t count = eagle_main_msg(proc, windows, "count", 0, 0, 0, 0);
    if (count > 64) count = 64;
    int initialCount = *rootCount;
    for (uint64_t index = 0; index < count && *rootCount < capacity; index++) {
        uint64_t window = eagle_main_msg(
            proc, windows, "objectAtIndex:", index, 0, 0, 0);
        bool isStatusBarWindow = false;
        for (size_t classIndex = 0;
             window && classIndex <
                 sizeof(windowClasses) / sizeof(windowClasses[0]);
             classIndex++) {
            if (windowClasses[classIndex] && eagle_main_msg(
                    proc,
                    window,
                    "isKindOfClass:",
                    windowClasses[classIndex],
                    0,
                    0,
                    0
                )) {
                isStatusBarWindow = true;
                break;
            }
        }
        if (isStatusBarWindow) {
            eagle_append_unique_pointer(roots, rootCount, capacity, window);
        }
    }
    eagle_battery_trace(
        "root.typed-windows",
        "examined=%llu appended=%d",
        (unsigned long long)count,
        *rootCount - initialCount
    );
}

static void eagle_battery_append_scene_layout_roots(RemoteCall *proc,
                                                    uint64_t app,
                                                    uint64_t *roots,
                                                    int *rootCount,
                                                    int capacity) {
    if (!proc || !app || !roots || !rootCount || *rootCount >= capacity) return;

    enum { controllerCapacity = 4 };
    uint64_t controllers[controllerCapacity] = {0};
    int controllerCount = 0;

    // iOS 17/18 SpringBoard exposes the main layout controller through this
    // class method on builds where it is still present. Missing selectors are
    // clean capability misses because eagle_main_msg validates signatures.
    uint64_t layoutControllerClass = remote_getClass(
        proc, "SBSceneLayoutViewController");
    uint64_t controller = layoutControllerClass
        ? eagle_main_msg(
            proc,
            layoutControllerClass,
            "mainDisplaySceneLayoutViewController",
            0,
            0,
            0,
            0
        )
        : 0;
    if (controller) {
        eagle_append_unique_pointer(
            controllers, &controllerCount, controllerCapacity, controller);
    }

    static const char *appControllerSelectors[] = {
        "mainDisplaySceneLayoutViewController",
        "sceneLayoutViewController",
    };
    for (size_t index = 0;
         index < sizeof(appControllerSelectors) /
             sizeof(appControllerSelectors[0]);
         index++) {
        controller = eagle_main_msg(
            proc, app, appControllerSelectors[index], 0, 0, 0, 0);
        if (controller) {
            eagle_append_unique_pointer(
                controllers, &controllerCount, controllerCapacity, controller);
        }
    }

    static const char *viewSelectors[] = {
        "statusBarView",
        "_statusBarView",
        "view",
    };
    int initialCount = *rootCount;
    for (int controllerIndex = 0;
         controllerIndex < controllerCount && *rootCount < capacity;
         controllerIndex++) {
        for (size_t selectorIndex = 0;
             selectorIndex < sizeof(viewSelectors) / sizeof(viewSelectors[0]) &&
                 *rootCount < capacity;
             selectorIndex++) {
            uint64_t view = eagle_main_msg(
                proc,
                controllers[controllerIndex],
                viewSelectors[selectorIndex],
                0,
                0,
                0,
                0
            );
            if (view) {
                eagle_append_unique_pointer(
                    roots, rootCount, capacity, view);
            }
        }
    }
    eagle_battery_trace(
        "root.scene-layout",
        "controllers=%d appended=%d",
        controllerCount,
        *rootCount - initialCount
    );
}

static int eagle_collect_battery_views(RemoteCall *proc,
                                       uint64_t *output,
                                       int capacity,
                                       EagleBatteryDiscovery *discovery) {
    if (!proc || !output || capacity <= 0) return 0;
    if (discovery) memset(discovery, 0, sizeof(*discovery));

    // iOS 18.6.2 on iPhone17,1 uses _UIStatusBarBatteryView. Older revisions
    // use _UIBatteryView, while _UIStatusBarStaticBatteryView covers legacy
    // layouts. Keep the old spelling last for builds that actually shipped it.
    // UIStatusBarBatteryItemView is deliberately absent: it is only a wrapper.
    static const char *batteryClassNames[] = {
        "_UIStatusBarBatteryView",
        "_UIBatteryView",
        "_UIStatusBarStaticBatteryView",
        "_UIStaticBatteryView",
    };
    uint64_t appClass = remote_getClass(proc, "UIApplication");
    uint64_t app = eagle_main_msg(proc, appClass, "sharedApplication", 0, 0, 0, 0);
    if (!app) return 0;

    enum { rootCapacity = 24 };
    uint64_t roots[rootCapacity] = {0};
    int rootCount = 0;

    // This is the missing authoritative route on iOS 17/18. The old code
    // described statusBarForEmbeddedDisplay (often a proxy) and then every
    // unrelated UIApplication window, but never requested its actual window.
    uint64_t statusBarWindow = eagle_main_msg(
        proc, app, "statusBarWindowForEmbeddedDisplay", 0, 0, 0, 0);
    uint64_t statusBarWindowContent = statusBarWindow
        ? eagle_main_msg(proc, statusBarWindow, "statusBar", 0, 0, 0, 0)
        : 0;
    uint64_t statusBarWindowController = statusBarWindow
        ? eagle_main_msg(
            proc, statusBarWindow, "rootViewController", 0, 0, 0, 0)
        : 0;
    uint64_t statusBarWindowControllerView = statusBarWindowController
        ? eagle_main_msg(
            proc, statusBarWindowController, "view", 0, 0, 0, 0)
        : 0;
    uint64_t statusBar = eagle_main_msg(
        proc, app, "statusBarForEmbeddedDisplay", 0, 0, 0, 0);
    uint64_t keyWindow = eagle_main_msg(proc, app, "keyWindow", 0, 0, 0, 0);
    if (statusBarWindowContent) {
        eagle_append_unique_pointer(
            roots, &rootCount, rootCapacity, statusBarWindowContent);
    }
    if (statusBarWindowControllerView) {
        eagle_append_unique_pointer(
            roots, &rootCount, rootCapacity, statusBarWindowControllerView);
    }
    if (statusBarWindow) {
        eagle_append_unique_pointer(
            roots, &rootCount, rootCapacity, statusBarWindow);
    }
    if (statusBar) eagle_append_unique_pointer(roots, &rootCount, rootCapacity, statusBar);

    // Some 17.x builds keep the status bar under the main scene-layout
    // controller instead of the embedded-display window.
    eagle_battery_append_scene_layout_roots(
        proc, app, roots, &rootCount, rootCapacity);

    // _mainDisplayWindowScene includes system windows which are intentionally
    // absent from UIApplication.windows. It is a narrow, bounded fallback.
    uint64_t mainDisplayScene = eagle_main_msg(
        proc, app, "_mainDisplayWindowScene", 0, 0, 0, 0);
    uint64_t mainDisplayWindows = mainDisplayScene
        ? eagle_main_msg(proc, mainDisplayScene, "windows", 0, 0, 0, 0)
        : 0;
    eagle_battery_append_array_roots(
        proc,
        mainDisplayWindows,
        roots,
        &rootCount,
        rootCapacity,
        8
    );

    // Keep only genuine status-bar windows from the broad public list.
    uint64_t windows = eagle_main_msg(proc, app, "windows", 0, 0, 0, 0);
    eagle_battery_append_typed_status_bar_windows(
        proc, windows, roots, &rootCount, rootCapacity);

    // A visible key window is the final bounded fallback, not the starting
    // point. It costs one description instead of the previous 24-window scan.
    if (keyWindow) eagle_append_unique_pointer(roots, &rootCount, rootCapacity, keyWindow);

    eagle_battery_trace(
        "root.summary",
        "total=%d statusWindow=%d windowContent=%d windowRoot=%d statusProxy=%d scene=%d key=%d",
        rootCount,
        statusBarWindow != 0,
        statusBarWindowContent != 0,
        statusBarWindowControllerView != 0,
        statusBar != 0,
        mainDisplayScene != 0,
        keyWindow != 0
    );

    uint64_t wrapperClass = remote_getClass(proc, "UIStatusBarBatteryItemView");
    int wrapperCount = 0;
    int found = 0;
    uint64_t matchedClass = 0;
    const char *matchedClassName = NULL;
    for (size_t classIndex = 0;
         classIndex < sizeof(batteryClassNames) / sizeof(batteryClassNames[0]) &&
             found == 0;
         classIndex++) {
        uint64_t batteryClass = remote_getClass(proc, batteryClassNames[classIndex]);
        eagle_battery_trace(
            "discovery.class",
            "name=%s available=%d roots=%d statusRoot=%d keyRoot=%d",
            batteryClassNames[classIndex],
            batteryClass != 0,
            rootCount,
            statusBarWindow != 0 || statusBar != 0,
            keyWindow != 0
        );
        if (!batteryClass) continue;
        for (int rootIndex = 0;
             rootIndex < rootCount && found < capacity;
             rootIndex++) {
            int described = eagle_collect_battery_views_from_description(
                proc,
                roots[rootIndex],
                batteryClass,
                batteryClassNames[classIndex],
                output,
                &found,
                capacity,
                &wrapperCount
            );
            if (described < 0) {
                eagle_collect_battery_views_from_root(
                    proc,
                    roots[rootIndex],
                    batteryClass,
                    wrapperClass,
                    output,
                    &found,
                    capacity,
                    &wrapperCount
                );
            }
        }
        if (found > 0) {
            matchedClass = batteryClass;
            matchedClassName = batteryClassNames[classIndex];
        }
    }
    if (discovery) {
        discovery->viewCount = found;
        discovery->wrapperCount = wrapperCount;
        discovery->rootCount = rootCount;
        discovery->matchedClass = matchedClass;
        discovery->matchedClassName = matchedClassName;
    }
    eagle_battery_trace(
        "discovery",
        "views=%d wrappers=%d roots=%d class=%s",
        found,
        wrapperCount,
        rootCount,
        matchedClassName ? matchedClassName : "none"
    );
    return found;
}

static uint64_t eagle_battery_association_key(RemoteCall *proc, const char *name) {
    return remote_sel(proc, name);
}

static uint64_t eagle_battery_original_value(RemoteCall *proc,
                                             uint64_t batteryView,
                                             const char *keyName) {
    uint64_t key = eagle_battery_association_key(proc, keyName);
    return key ? RemoteArbCall(proc, objc_getAssociatedObject, batteryView, key) : 0;
}

static void eagle_battery_associate(RemoteCall *proc,
                                    uint64_t batteryView,
                                    const char *keyName,
                                    uint64_t value) {
    uint64_t key = eagle_battery_association_key(proc, keyName);
    if (!key) return;
    RemoteArbCall(
        proc,
        objc_setAssociatedObject,
        batteryView,
        key,
        value,
        OBJC_ASSOCIATION_RETAIN_NONATOMIC
    );
}

static uint64_t eagle_battery_remote_symbol(RemoteCall *proc, const char *name) {
    if (!proc || !name || !name[0]) return 0;
    uint64_t remoteName = remote_alloc_str(proc, name);
    if (!remoteName) return 0;
    uint64_t symbol = RemoteArbCall(
        proc,
        dlsym,
        (uint64_t)-2, // RTLD_DEFAULT in the target process
        remoteName
    );
    if (!proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, remoteName);
    return symbol;
}

static bool eagle_battery_read_class_name(RemoteCall *proc,
                                          uint64_t cls,
                                          char *output,
                                          size_t capacity) {
    if (!proc || !cls || !output || capacity < 2) return false;
    output[0] = '\0';
    uint64_t remoteName = RemoteArbCall(proc, class_getName, cls);
    if (!remoteName) return false;
    // Reject an overlong class name instead of matching an Eagle prefix in a
    // truncated buffer while recovering a previous instance subclass.
    uint64_t length = RemoteArbCall(proc, strnlen, remoteName, capacity);
    if (!length || length >= capacity) return false;
    size_t readLength = (size_t)length;
    if (![proc remoteRead:remoteName to:output size:readLength]) return false;
    output[readLength] = '\0';
    return output[0] != '\0';
}

static uint64_t eagle_battery_original_class(RemoteCall *proc,
                                             uint64_t batteryView) {
    uint64_t saved = eagle_battery_original_value(
        proc, batteryView, "eagle.battery.original.class");
    if (saved) return saved;

    uint64_t current = RemoteArbCall(proc, object_getClass, batteryView);
    // Recover cleanly even if an older Eagle session changed the class but
    // lost its association. Only unwind subclasses carrying our exact prefix.
    for (int depth = 0; current && depth < 4; depth++) {
        char className[128] = {0};
        if (!eagle_battery_read_class_name(proc, current, className, sizeof(className)) ||
            strncmp(className, "EagleBatteryAuraV2_", 19) != 0) {
            break;
        }
        uint64_t superclass = RemoteArbCall(proc, class_getSuperclass, current);
        if (!superclass || superclass == current) break;
        current = superclass;
    }
    return current;
}

static bool eagle_battery_add_associated_getter(RemoteCall *proc,
                                                uint64_t subclass,
                                                const char *selectorName,
                                                uint64_t associatedGetterImp) {
    if (!subclass || !selectorName || !associatedGetterImp) return false;
    uint64_t selector = remote_sel(proc, selectorName);
    uint64_t types = remote_alloc_str(proc, "@@:");
    if (!selector || !types) {
        if (types && !proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, types);
        return false;
    }
    bool added = RemoteArbCall(
        proc,
        class_addMethod,
        subclass,
        selector,
        associatedGetterImp,
        types
    ) != 0;
    if (!proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, types);
    return added;
}

static bool eagle_battery_subclass_has_hook(RemoteCall *proc,
                                            uint64_t subclass,
                                            uint64_t superclass,
                                            const char *selectorName) {
    uint64_t selector = remote_sel(proc, selectorName);
    uint64_t subclassMethod = selector
        ? RemoteArbCall(proc, class_getInstanceMethod, subclass, selector)
        : 0;
    uint64_t superclassMethod = selector
        ? RemoteArbCall(proc, class_getInstanceMethod, superclass, selector)
        : 0;
    // class_addMethod can PAC-sign the stored IMP on arm64e. Comparing that
    // value with the raw dlsym pointer makes a valid, already registered class
    // fail on the second Apply. A distinct method record proves that this
    // subclass owns the override without depending on pointer-auth encoding.
    return subclassMethod && subclassMethod != superclassMethod;
}

static uint64_t eagle_battery_ensure_instance_subclass(RemoteCall *proc,
                                                       uint64_t originalClass,
                                                       bool fullStyle) {
    if (!proc || !originalClass) return 0;

    char subclassName[128] = {0};
    snprintf(
        subclassName,
        sizeof(subclassName),
        "EagleBatteryAuraV2_%s_%llx",
        fullStyle ? "Full" : "Fill",
        (unsigned long long)originalClass
    );
    uint64_t subclass = remote_getClass(proc, subclassName);
    if (subclass) {
        uint64_t superclass = RemoteArbCall(proc, class_getSuperclass, subclass);
        bool valid = superclass == originalClass &&
            eagle_battery_subclass_has_hook(
                proc, subclass, originalClass, "_batteryFillColor");
        if (fullStyle) {
            valid = valid &&
                eagle_battery_subclass_has_hook(
                    proc, subclass, originalClass, "_batteryUnfilledColor") &&
                eagle_battery_subclass_has_hook(
                    proc, subclass, originalClass, "_batteryTextColor");
        }
        eagle_battery_trace(
            "subclass.reuse",
            "name=%s subclass=0x%llx valid=%d full=%d",
            subclassName,
            (unsigned long long)subclass,
            valid,
            fullStyle
        );
        return valid ? subclass : 0;
    }

    uint64_t associatedGetterImp = eagle_battery_remote_symbol(
        proc, "objc_getAssociatedObject");
    if (!associatedGetterImp) {
        eagle_battery_trace(
            "subclass.failure", "name=%s reason=associated-getter-symbol", subclassName);
        return 0;
    }

    uint64_t remoteName = remote_alloc_str(proc, subclassName);
    if (!remoteName) return 0;
    subclass = RemoteArbCall(
        proc, objc_allocateClassPair, originalClass, remoteName, 0);
    if (!proc.trojanMemIsStackFallback) RemoteArbCall(proc, free, remoteName);
    if (!subclass) return 0;

    bool complete = eagle_battery_add_associated_getter(
        proc, subclass, "_batteryFillColor", associatedGetterImp);
    if (fullStyle) {
        complete = eagle_battery_add_associated_getter(
            proc, subclass, "_batteryUnfilledColor", associatedGetterImp) && complete;
        complete = eagle_battery_add_associated_getter(
            proc, subclass, "_batteryTextColor", associatedGetterImp) && complete;
    }
    if (!complete) {
        RemoteArbCall(proc, objc_disposeClassPair, subclass);
        eagle_battery_trace(
            "subclass.failure", "name=%s reason=method-install", subclassName);
        return 0;
    }
    RemoteArbCall(proc, objc_registerClassPair, subclass);
    uint64_t registered = remote_getClass(proc, subclassName);
    eagle_battery_trace(
        "subclass.install",
        "name=%s original=0x%llx subclass=0x%llx registered=%d full=%d",
        subclassName,
        (unsigned long long)originalClass,
        (unsigned long long)subclass,
        registered == subclass,
        fullStyle
    );
    return registered == subclass ? subclass : 0;
}

static bool eagle_battery_set_object(RemoteCall *proc,
                                     uint64_t object,
                                     const char *setter,
                                     uint64_t value) {
    if (!object || !setter || !eagle_main_responds(proc, object, setter)) return false;
    eagle_main_msg(proc, object, setter, value, 0, 0, 0);
    return true;
}

static uint64_t eagle_battery_kvc_value(RemoteCall *proc,
                                        uint64_t object,
                                        const char *keyName) {
    if (!object || !keyName ||
        !eagle_main_responds(proc, object, "valueForKey:")) return 0;
    uint64_t key = remote_NSString(proc, keyName);
    return key ? eagle_main_msg(proc, object, "valueForKey:", key, 0, 0, 0) : 0;
}

static bool eagle_battery_set_kvc_value(RemoteCall *proc,
                                        uint64_t object,
                                        const char *keyName,
                                        uint64_t value) {
    if (!object || !keyName ||
        !eagle_main_responds(proc, object, "setValue:forKey:")) return false;
    uint64_t key = remote_NSString(proc, keyName);
    if (!key) return false;
    eagle_main_msg(proc, object, "setValue:forKey:", value, key, 0, 0);
    return true;
}

static bool eagle_battery_color_matches(RemoteCall *proc,
                                        uint64_t batteryView,
                                        const char *getter,
                                        uint64_t expectedColor) {
    if (!proc || !batteryView || !getter || !expectedColor ||
        !eagle_main_responds(proc, batteryView, getter)) return false;
    uint64_t appliedColor = eagle_main_msg(proc, batteryView, getter, 0, 0, 0, 0);
    if (!appliedColor) return false;
    if (appliedColor == expectedColor) return true;
    return eagle_main_responds(proc, appliedColor, "isEqual:") &&
        eagle_main_msg(proc, appliedColor, "isEqual:", expectedColor, 0, 0, 0) != 0;
}

static void eagle_battery_refresh_view(RemoteCall *proc, uint64_t batteryView) {
    static const char *selectors[] = {
        "_updateBodyColors",
        "_updateFillColor",
        "_updateBatteryFillColor",
        "_updateBolt",
        "_updatePercentage",
        "setNeedsDisplay",
        "setNeedsLayout",
        "layoutIfNeeded",
    };
    for (size_t index = 0; index < sizeof(selectors) / sizeof(selectors[0]); index++) {
        if (eagle_main_responds(proc, batteryView, selectors[index])) {
            eagle_main_msg(proc, batteryView, selectors[index], 0, 0, 0, 0);
        }
    }
}

static void eagle_battery_save_kvc_original(RemoteCall *proc,
                                            uint64_t owner,
                                            const char *valueKey,
                                            uint64_t batteryView,
                                            const char *associationKey) {
    uint64_t value = eagle_battery_kvc_value(proc, owner, valueKey);
    eagle_battery_associate(proc, batteryView, associationKey, value);
}

static void eagle_battery_save_originals(RemoteCall *proc, uint64_t batteryView) {
    static const struct {
        const char *getter;
        const char *associationKey;
    } properties[] = {
        {"fillColor", "eagle.battery.original.fill"},
        {"bodyColor", "eagle.battery.original.body"},
        {"pinColor", "eagle.battery.original.pin"},
        {"boltColor", "eagle.battery.original.bolt"},
        {"tintColor", "eagle.battery.original.tint"},
    };
    uint64_t markerKey = eagle_battery_association_key(proc, "eagle.battery.original.marker");
    if (!markerKey || RemoteArbCall(proc, objc_getAssociatedObject, batteryView, markerKey)) return;

    for (size_t index = 0; index < sizeof(properties) / sizeof(properties[0]); index++) {
        uint64_t value = eagle_main_responds(proc, batteryView, properties[index].getter)
            ? eagle_main_msg(proc, batteryView, properties[index].getter, 0, 0, 0, 0)
            : 0;
        eagle_battery_associate(proc, batteryView, properties[index].associationKey, value);
    }
    uint64_t layer = eagle_main_msg(proc, batteryView, "layer", 0, 0, 0, 0);
    uint64_t shadowColor = layer && eagle_main_responds(proc, layer, "shadowColor")
        ? eagle_main_msg(proc, layer, "shadowColor", 0, 0, 0, 0)
        : 0;
    eagle_battery_associate(proc, batteryView, "eagle.battery.original.shadow", shadowColor);
    if (layer) {
        eagle_battery_save_kvc_original(
            proc, layer, "shadowOpacity", batteryView,
            "eagle.battery.original.shadowOpacity");
        eagle_battery_save_kvc_original(
            proc, layer, "shadowRadius", batteryView,
            "eagle.battery.original.shadowRadius");
        eagle_battery_save_kvc_original(
            proc, layer, "shadowOffset", batteryView,
            "eagle.battery.original.shadowOffset");
        eagle_battery_save_kvc_original(
            proc, layer, "masksToBounds", batteryView,
            "eagle.battery.original.masksToBounds");
    }
    eagle_battery_save_kvc_original(
        proc, batteryView, "clipsToBounds", batteryView,
        "eagle.battery.original.clipsToBounds");
    RemoteArbCall(
        proc,
        objc_setAssociatedObject,
        batteryView,
        markerKey,
        batteryView,
        OBJC_ASSOCIATION_ASSIGN
    );
}

static void eagle_battery_restore_glow(RemoteCall *proc,
                                       uint64_t batteryView,
                                       bool hadSavedState,
                                       bool clearSavedState) {
    static const struct {
        const char *valueKey;
        const char *associationKey;
    } layerValues[] = {
        {"shadowOpacity", "eagle.battery.original.shadowOpacity"},
        {"shadowRadius", "eagle.battery.original.shadowRadius"},
        {"shadowOffset", "eagle.battery.original.shadowOffset"},
        {"masksToBounds", "eagle.battery.original.masksToBounds"},
    };
    uint64_t layer = eagle_main_msg(proc, batteryView, "layer", 0, 0, 0, 0);
    if (layer && hadSavedState) {
        uint64_t originalShadow = eagle_battery_original_value(
            proc, batteryView, "eagle.battery.original.shadow");
        eagle_battery_set_object(proc, layer, "setShadowColor:", originalShadow);
        for (size_t index = 0;
             index < sizeof(layerValues) / sizeof(layerValues[0]);
             index++) {
            uint64_t value = eagle_battery_original_value(
                proc, batteryView, layerValues[index].associationKey);
            if (value) {
                eagle_battery_set_kvc_value(
                    proc, layer, layerValues[index].valueKey, value);
            }
        }
        uint64_t clips = eagle_battery_original_value(
            proc, batteryView, "eagle.battery.original.clipsToBounds");
        if (clips) {
            eagle_battery_set_kvc_value(
                proc, batteryView, "clipsToBounds", clips);
        }
    }
    if (!clearSavedState) return;
    eagle_battery_associate(proc, batteryView, "eagle.battery.original.shadow", 0);
    for (size_t index = 0;
         index < sizeof(layerValues) / sizeof(layerValues[0]);
         index++) {
        eagle_battery_associate(
            proc, batteryView, layerValues[index].associationKey, 0);
    }
    eagle_battery_associate(
        proc, batteryView, "eagle.battery.original.clipsToBounds", 0);
}

static void eagle_battery_clear_hook_values(RemoteCall *proc,
                                            uint64_t batteryView) {
    eagle_battery_associate(proc, batteryView, "_batteryFillColor", 0);
    eagle_battery_associate(proc, batteryView, "_batteryUnfilledColor", 0);
    eagle_battery_associate(proc, batteryView, "_batteryTextColor", 0);
}

static bool eagle_battery_restore_view(RemoteCall *proc, uint64_t batteryView) {
    static const struct {
        const char *setter;
        const char *associationKey;
    } properties[] = {
        {"setFillColor:", "eagle.battery.original.fill"},
        {"setBodyColor:", "eagle.battery.original.body"},
        {"setPinColor:", "eagle.battery.original.pin"},
        {"setBoltColor:", "eagle.battery.original.bolt"},
        {"setTintColor:", "eagle.battery.original.tint"},
    };
    uint64_t markerKey = eagle_battery_association_key(proc, "eagle.battery.original.marker");
    bool hadSavedState = markerKey &&
        RemoteArbCall(proc, objc_getAssociatedObject, batteryView, markerKey) != 0;

    uint64_t originalClass = eagle_battery_original_value(
        proc, batteryView, "eagle.battery.original.class");
    uint64_t currentClass = RemoteArbCall(proc, object_getClass, batteryView);
    bool classRestored = true;
    if (originalClass && currentClass != originalClass) {
        RemoteArbCall(proc, object_setClass, batteryView, originalClass);
        classRestored = RemoteArbCall(proc, object_getClass, batteryView) == originalClass;
    }
    eagle_battery_clear_hook_values(proc, batteryView);

    for (size_t index = 0; index < sizeof(properties) / sizeof(properties[0]); index++) {
        if (hadSavedState) {
            uint64_t original = eagle_battery_original_value(
                proc, batteryView, properties[index].associationKey);
            eagle_battery_set_object(proc, batteryView, properties[index].setter, original);
        }
        eagle_battery_associate(proc, batteryView, properties[index].associationKey, 0);
    }
    eagle_battery_restore_glow(proc, batteryView, hadSavedState, true);
    eagle_battery_associate(proc, batteryView, "eagle.battery.original.class", 0);
    if (markerKey) {
        RemoteArbCall(
            proc,
            objc_setAssociatedObject,
            batteryView,
            markerKey,
            0,
            OBJC_ASSOCIATION_ASSIGN
        );
    }
    eagle_battery_refresh_view(proc, batteryView);
    eagle_battery_trace(
        "restore.view",
        "saved=%d originalClass=0x%llx classRestored=%d",
        hadSavedState,
        (unsigned long long)originalClass,
        classRestored
    );
    return classRestored;
}

static bool eagle_battery_apply_glow(RemoteCall *proc,
                                     uint64_t batteryView,
                                     uint64_t color) {
    uint64_t layer = eagle_main_msg(proc, batteryView, "layer", 0, 0, 0, 0);
    uint64_t cgColor = color
        ? eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0)
        : 0;
    if (!layer || !cgColor) return false;
    eagle_perform_island_update(proc, batteryView, "setClipsToBounds:", 0);
    eagle_perform_island_update(proc, layer, "setMasksToBounds:", 0);
    bool shadowChanged = eagle_battery_set_object(
        proc, layer, "setShadowColor:", cgColor);
    bool opacityChanged = eagle_set_decimal_layer_value(
        proc, layer, "shadowOpacity", "0.98");
    bool radiusChanged = eagle_set_decimal_layer_value(
        proc, layer, "shadowRadius", "4.5");
    eagle_main_set_size(proc, layer, "setShadowOffset:", CGSizeZero);

    uint64_t opacity = eagle_battery_kvc_value(proc, layer, "shadowOpacity");
    uint64_t minimumOpacity = eagle_remote_decimal(proc, "0.90");
    uint64_t maximumOpacity = eagle_remote_decimal(proc, "1.0");
    bool opacityVerified = opacity && minimumOpacity && maximumOpacity &&
        eagle_main_responds(proc, opacity, "compare:") &&
        (int64_t)eagle_main_msg(
            proc, opacity, "compare:", minimumOpacity, 0, 0, 0) >= 0 &&
        (int64_t)eagle_main_msg(
            proc, opacity, "compare:", maximumOpacity, 0, 0, 0) <= 0;
    uint64_t radius = eagle_battery_kvc_value(proc, layer, "shadowRadius");
    uint64_t minimumRadius = eagle_remote_decimal(proc, "4.0");
    uint64_t maximumRadius = eagle_remote_decimal(proc, "5.5");
    bool radiusVerified = radius && minimumRadius && maximumRadius &&
        eagle_main_responds(proc, radius, "compare:") &&
        (int64_t)eagle_main_msg(
            proc, radius, "compare:", minimumRadius, 0, 0, 0) >= 0 &&
        (int64_t)eagle_main_msg(
            proc, radius, "compare:", maximumRadius, 0, 0, 0) <= 0;
    uint64_t appliedShadow = eagle_main_responds(proc, layer, "shadowColor")
        ? eagle_main_msg(proc, layer, "shadowColor", 0, 0, 0, 0)
        : 0;
    bool shadowMatches = appliedShadow == cgColor ||
        (appliedShadow && RemoteArbCall(proc, CFEqual, appliedShadow, cgColor) != 0);
    bool clippingVerified =
        eagle_main_responds(proc, batteryView, "clipsToBounds") &&
        eagle_main_msg(proc, batteryView, "clipsToBounds", 0, 0, 0, 0) == 0 &&
        eagle_main_responds(proc, layer, "masksToBounds") &&
        eagle_main_msg(proc, layer, "masksToBounds", 0, 0, 0, 0) == 0;
    eagle_battery_trace(
        "verify.glow",
        "shadow=%d opacitySet=%d opacity=%d radiusSet=%d radius=%d unclipped=%d",
        shadowMatches,
        opacityChanged,
        opacityVerified,
        radiusChanged,
        radiusVerified,
        clippingVerified
    );
    return shadowChanged && opacityChanged && opacityVerified &&
        radiusChanged && radiusVerified && shadowMatches && clippingVerified;
}

// Returns 1 when the drawable color path is verified, -9 when the reversible
// runtime subclass cannot be installed, -10 when UIKit's rendered getter does
// not read back the requested color, and -11 when only the Fill route exists.
static int eagle_battery_style_view(RemoteCall *proc,
                                    uint64_t batteryView,
                                    uint64_t color,
                                    uint64_t contrastColor,
                                    int style) {
    if (!batteryView || !color || !contrastColor || style < 1 || style > 3) {
        return -10;
    }
    eagle_battery_save_originals(proc, batteryView);

    uint64_t originalClass = eagle_battery_original_class(proc, batteryView);
    if (!originalClass) return -9;
    uint64_t currentClass = RemoteArbCall(proc, object_getClass, batteryView);
    if (currentClass != originalClass) {
        RemoteArbCall(proc, object_setClass, batteryView, originalClass);
        if (RemoteArbCall(proc, object_getClass, batteryView) != originalClass) {
            eagle_battery_restore_view(proc, batteryView);
            return -9;
        }
    }
    eagle_battery_clear_hook_values(proc, batteryView);

    // Never manufacture private selectors that the original UIKit class did
    // not use. A synthetic getter would read back correctly but UIKit would
    // never ask for it, recreating the old false-positive behavior on an
    // unsupported iOS 17 revision.
    bool fillCapable = eagle_main_responds(proc, batteryView, "_batteryFillColor");
    bool fullCapable = style < 2 || (
        eagle_main_responds(proc, batteryView, "_batteryUnfilledColor") &&
        eagle_main_responds(proc, batteryView, "_batteryTextColor")
    );
    if (!fillCapable || !fullCapable) {
        eagle_battery_trace(
            "style.reject",
            "reason=missing-private-getter style=%d fill=%d full=%d",
            style,
            fillCapable,
            fullCapable
        );
        eagle_battery_restore_view(proc, batteryView);
        return fillCapable && style >= 2 ? -11 : -9;
    }

    bool directSetterChanged = eagle_battery_set_object(
        proc, batteryView, "setFillColor:", color);
    if (style >= 2) {
        directSetterChanged = eagle_battery_set_object(
            proc, batteryView, "setBodyColor:", color) || directSetterChanged;
        directSetterChanged = eagle_battery_set_object(
            proc, batteryView, "setPinColor:", color) || directSetterChanged;
        directSetterChanged = eagle_battery_set_object(
            proc, batteryView, "setBoltColor:", color) || directSetterChanged;
        directSetterChanged = eagle_battery_set_object(
            proc, batteryView, "setTintColor:", color) || directSetterChanged;
    } else if (!directSetterChanged) {
        directSetterChanged = eagle_battery_set_object(
            proc, batteryView, "setTintColor:", color);
    }

    uint64_t subclass = eagle_battery_ensure_instance_subclass(
        proc, originalClass, style >= 2);
    if (!subclass) {
        eagle_battery_trace(
            "style.reject",
            "reason=subclass-unavailable directSetter=%d original=0x%llx",
            directSetterChanged,
            (unsigned long long)originalClass
        );
        eagle_battery_restore_view(proc, batteryView);
        return -9;
    }

    // objc_getAssociatedObject has the exact ABI of an Objective-C object
    // getter: self is the object and _cmd becomes the association key.
    eagle_battery_associate(proc, batteryView, "_batteryFillColor", color);
    if (style >= 2) {
        eagle_battery_associate(proc, batteryView, "_batteryUnfilledColor", color);
        eagle_battery_associate(proc, batteryView, "_batteryTextColor", contrastColor);
    }
    eagle_battery_associate(
        proc, batteryView, "eagle.battery.original.class", originalClass);
    RemoteArbCall(proc, object_setClass, batteryView, subclass);
    bool classVerified = RemoteArbCall(proc, object_getClass, batteryView) == subclass;
    if (!classVerified) {
        eagle_battery_restore_view(proc, batteryView);
        return -9;
    }

    if (style == 3) {
        // Apply after grafting so any synchronous UIKit refresh cannot erase it.
        eagle_battery_refresh_view(proc, batteryView);
    } else {
        bool hadSavedState = eagle_battery_original_value(
            proc, batteryView, "eagle.battery.original.marker") != 0;
        eagle_battery_restore_glow(proc, batteryView, hadSavedState, false);
    }
    eagle_battery_refresh_view(proc, batteryView);

    bool fillVerified = eagle_battery_color_matches(
        proc, batteryView, "_batteryFillColor", color);
    bool bodyVerified = style < 2 || eagle_battery_color_matches(
        proc, batteryView, "_batteryUnfilledColor", color);
    bool textVerified = style < 2 || eagle_battery_color_matches(
        proc, batteryView, "_batteryTextColor", contrastColor);
    bool glowVerified = style != 3 || eagle_battery_apply_glow(
        proc, batteryView, color);
    eagle_battery_trace(
        "verify.view",
        "style=%d directSetter=%d class=%d fill=%d body=%d text=%d glow=%d",
        style,
        directSetterChanged,
        classVerified,
        fillVerified,
        bodyVerified,
        textVerified,
        glowVerified
    );
    if (classVerified && fillVerified && bodyVerified && textVerified && glowVerified) {
        return 1;
    }
    eagle_battery_restore_view(proc, batteryView);
    return -10;
}

int eagle_set_battery_aura(RemoteCall *proc, int red, int green, int blue, int style) {
    @autoreleasepool {
    @try {
        NSInteger iosMajor = rc_runtime_ios_major_version();
        eagle_battery_trace(
            "entry",
            "ios=%ld style=%d rgb=%d,%d,%d",
            (long)iosMajor,
            style,
            red,
            green,
            blue
        );
        if (!proc) return -1;
        if (style < 0 || style > 3) return -3;
        if (iosMajor < 17 || iosMajor > 18) {
            eagle_battery_trace("validation", "result=unsupported-ios");
            return -5;
        }
        if (!proc.creatingExtraThread) {
            eagle_battery_trace("validation", "result=no-isolated-thread");
            return -4;
        }

        enum { batteryCapacity = 32 };
        uint64_t batteryViews[batteryCapacity] = {0};
        EagleBatteryDiscovery discovery = {0};
        int batteryCount = eagle_collect_battery_views(
            proc, batteryViews, batteryCapacity, &discovery);
        if (batteryCount <= 0) {
            int error = discovery.wrapperCount > 0 ? -8 : -2;
            eagle_battery_trace(
                "discovery.failure",
                "result=%d wrappers=%d roots=%d",
                error,
                discovery.wrapperCount,
                discovery.rootCount
            );
            return error;
        }

        if (style == 0) {
            int restored = 0;
            for (int index = 0; index < batteryCount; index++) {
                if (eagle_battery_restore_view(proc, batteryViews[index])) restored++;
            }
            uint64_t transactionClass = remote_getClass(proc, "CATransaction");
            eagle_main_msg(proc, transactionClass, "flush", 0, 0, 0, 0);
            eagle_battery_trace("restore", "views=%d", restored);
            return restored;
        }

        red = MAX(0, MIN(red, 255));
        green = MAX(0, MIN(green, 255));
        blue = MAX(0, MIN(blue, 255));
        uint64_t color = eagle_remote_rgba(proc, red, green, blue, 1.0);
        if (!color) return -6;
        // Keep the battery percentage readable when Full/Neon color the body.
        int luminance = red * 299 + green * 587 + blue * 114;
        uint64_t contrastColor = luminance >= 160000
            ? eagle_remote_rgba(proc, 0, 0, 0, 1.0)
            : eagle_remote_rgba(proc, 255, 255, 255, 1.0);
        if (!contrastColor) return -6;

        int verified = 0;
        int firstFailure = 0;
        for (int index = 0; index < batteryCount; index++) {
            int viewResult = eagle_battery_style_view(
                proc,
                batteryViews[index],
                color,
                contrastColor,
                style
            );
            eagle_battery_trace(
                "style.view",
                "index=%d style=%d result=%d class=%s",
                index,
                style,
                viewResult,
                discovery.matchedClassName ? discovery.matchedClassName : "unknown"
            );
            if (viewResult > 0) {
                verified++;
            } else if (!firstFailure) {
                firstFailure = viewResult;
            }
        }
        uint64_t transactionClass = remote_getClass(proc, "CATransaction");
        eagle_main_msg(proc, transactionClass, "flush", 0, 0, 0, 0);
        eagle_battery_trace(
            "result",
            "verified=%d discovered=%d class=%s firstFailure=%d",
            verified,
            batteryCount,
            discovery.matchedClassName ? discovery.matchedClassName : "unknown",
            firstFailure
        );
        return verified > 0 ? verified : (firstFailure ? firstFailure : -10);
    } @catch (NSException *exception) {
        const char *name = exception.name ? exception.name.UTF8String : "unknown";
        const char *reason = exception.reason ? exception.reason.UTF8String : "unknown";
        eagle_battery_trace("exception", "name=%s reason=%s", name, reason);
        return -7;
    }
    }
}

#include "EagleBatteryDirectRenderer.h"

// MARK: - Eagle Home Icon Neon

// This experiment is deliberately independent from Aura Studio's Island/Dock
// transaction. It accepts only the current root-folder icon list, never scans
// UIApplication windows, and owns only direct, tagged children of that page.
// Keeping the overlays on the page rather than on reusable SBIconView parents
// prevents a glow from following a recycled icon into another page or folder.
// No original icon layer is modified.
static const NSInteger kEagleHomeIconNeonTag = 0xEA741;
static const NSInteger kEagleHomeIconNeonStagingTag = 0xEA742;

typedef struct {
    uint64_t iconView;
    uint64_t imageView;
    CGRect frame;
} EagleHomeIconTarget;

static void eagle_home_icon_trace(const char *stage, const char *format, ...) {
    struct timespec now = {0};
    struct tm localTime = {0};
    char timestamp[32] = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    localtime_r(&now.tv_sec, &localTime);
    strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &localTime);
    fprintf(stdout, "[%s.%03ld] (eagle.home-icon-neon.native) stage=%s",
            timestamp, now.tv_nsec / 1000000L, stage ? stage : "unknown");
    if (format && format[0]) {
        fputc(' ', stdout);
        va_list args;
        va_start(args, format);
        vfprintf(stdout, format, args);
        va_end(args);
    }
    fputc('\n', stdout);
    fflush(stdout);
}

static bool eagle_home_icon_engine_ready(void) {
    // The Swift compatibility resolver decides which model/iOS combinations
    // may Prepare. Native effects require an already initialized engine and
    // still validate the live SpringBoard hierarchy before mutation.
    return ds_is_ready();
}

static bool eagle_home_icon_convert_rect(RemoteCall *proc,
                                         uint64_t sourceView,
                                         CGRect sourceRect,
                                         uint64_t destinationView,
                                         CGRect *convertedOut);

// The direct page selectors are not authoritative on iOS 18.6.2. In field
// testing, currentPageIndex returned a value unrelated to the three live icon
// lists and iconListViewAtIndex: crashed SpringBoard. Read one bounded hierarchy
// description on the main thread instead, treat every address as untrusted, and
// validate each candidate against the live SBIconListView class before use.
static int eagle_home_icon_lists_from_description(RemoteCall *proc,
                                                  uint64_t root,
                                                  uint64_t listClass,
                                                  uint64_t *output,
                                                  int *outputCount,
                                                  int capacity) {
    if (!proc || !root || !listClass || !output || !outputCount ||
        *outputCount >= capacity) return -1;
    if (!eagle_main_responds(proc, root, "recursiveDescription")) return -1;

    uint64_t description = eagle_main_msg(
        proc, root, "recursiveDescription", 0, 0, 0, 0);
    uint64_t utf8 = description
        ? eagle_main_msg(proc, description, "UTF8String", 0, 0, 0, 0)
        : 0;
    enum { maximumDescriptionLength = 2 * 1024 * 1024 };
    // strlen would scan arbitrarily far inside SpringBoard before the local
    // copy limit below could protect us. Never parse a partial hierarchy.
    uint64_t remoteLength = utf8
        ? RemoteArbCall(proc, strnlen, utf8, maximumDescriptionLength + 1)
        : 0;
    if (!utf8 || !remoteLength) return -1;
    if (remoteLength > maximumDescriptionLength) {
        eagle_home_icon_trace(
            "discovery.reject", "reason=description-too-large limit=%d",
            maximumDescriptionLength);
        return -8;
    }
    size_t length = (size_t)remoteLength;
    char *text = calloc(length + 1, 1);
    if (!text) return -1;
    if (![proc remoteRead:utf8 to:text size:length]) {
        free(text);
        return -1;
    }
    text[length] = '\0';

    int initialCount = *outputCount;
    bool overflow = false;
    const char *cursor = text;
    while ((cursor = strstr(cursor, "IconListView:")) != NULL) {
        const char *addressText = strstr(cursor, "0x");
        if (!addressText || addressText - cursor > 192) {
            cursor += strlen("IconListView:");
            continue;
        }
        char *end = NULL;
        uint64_t candidate = strtoull(addressText, &end, 0);
        cursor = end && end > addressText ? end : addressText + 2;
        if (!candidate || (candidate & 0x7) != 0) continue;
        if (*outputCount >= capacity) {
            overflow = true;
            break;
        }
        // The hierarchy text is only a source of untrusted addresses. Delay
        // class authentication until the candidate is measured so a cached
        // Home hierarchy with many pages cannot consume the main-call budget
        // validating objects that will never be used.
        eagle_append_unique_pointer(
            output, outputCount, capacity, candidate);
    }
    int matches = *outputCount - initialCount;
    eagle_home_icon_trace(
        "discovery.description",
        "root=0x%llx bytes=%zu truncated=%d matches=%d overflow=%d",
        root, length, remoteLength > maximumDescriptionLength,
        matches, overflow);
    free(text);
    return overflow ? -8 : matches;
}

static bool eagle_home_icon_candidate_metrics(RemoteCall *proc,
                                               uint64_t list,
                                               uint64_t *windowInOut,
                                               CGRect *windowBoundsInOut,
                                               CGFloat *visibleAreaOut,
                                               CGFloat *screenCoverageOut) {
    if (!proc || !list || !windowInOut || !windowBoundsInOut) return false;
    // Addresses originate from an exact IconListView token in a hierarchy
    // snapshot. Treat them as untrusted until the winning pointer is class-
    // authenticated, but avoid authenticating every cached page twice. The
    // first harmless main-thread read below is sufficient to reject a stale
    // candidate without traversing any mutable child collection.
    uint64_t window = eagle_main_msg(proc, list, "window", 0, 0, 0, 0);
    if (!window) return false;
    if (*windowInOut && window != *windowInOut) return false;

    CGRect bounds = CGRectZero;
    CGRect converted = CGRectZero;
    if (!eagle_main_get_struct(
            proc, list, "bounds", &bounds, sizeof(bounds))) return false;
    if (!*windowInOut) {
        if (!eagle_main_get_struct(
                proc, window, "bounds", windowBoundsInOut,
                sizeof(*windowBoundsInOut))) return false;
        *windowInOut = window;
    }
    if (!eagle_home_icon_convert_rect(
            proc, list, bounds, window, &converted)) return false;
    CGRect windowBounds = *windowBoundsInOut;
    if (!isfinite(windowBounds.origin.x) ||
        !isfinite(windowBounds.origin.y) ||
        !isfinite(windowBounds.size.width) ||
        !isfinite(windowBounds.size.height)) return false;
    if (!isfinite(converted.origin.x) || !isfinite(converted.origin.y) ||
        !isfinite(converted.size.width) || !isfinite(converted.size.height) ||
        converted.size.width <= 0 || converted.size.height <= 0 ||
        windowBounds.size.width <= 0 || windowBounds.size.height <= 0) {
        return false;
    }
    CGRect intersection = CGRectIntersection(converted, windowBounds);
    CGFloat visibleArea = CGRectIsNull(intersection) || CGRectIsEmpty(intersection)
        ? 0
        : intersection.size.width * intersection.size.height;
    CGFloat windowArea = windowBounds.size.width * windowBounds.size.height;
    CGFloat screenCoverage = windowArea > 1 ? visibleArea / windowArea : 0;
    if (visibleArea <= 1 || screenCoverage <= 0) return false;
    if (visibleAreaOut) *visibleAreaOut = visibleArea;
    if (screenCoverageOut) *screenCoverageOut = screenCoverage;
    return true;
}

static uint64_t eagle_home_icon_current_list(RemoteCall *proc) {
    uint64_t controllerClass = eagle_cached_class(proc, "SBIconController");
    uint64_t listClass = eagle_cached_class(proc, "SBIconListView");
    uint64_t controller = eagle_main_msg(
        proc, controllerClass, "sharedInstance", 0, 0, 0, 0);
    uint64_t manager = eagle_main_msg(
        proc, controller, "iconManager", 0, 0, 0, 0);
    uint64_t root = eagle_main_msg(
        proc, manager ?: controller, "rootFolderController", 0, 0, 0, 0);
    if (!root) {
        root = eagle_main_msg(
            proc, controller, "rootFolderController", 0, 0, 0, 0);
    }
    if (!root || !listClass) return 0;

    // iPhone17,1 / iOS 18.6.2 produced 13 valid SBIconListView objects in the
    // authoritative root hierarchy. Keep a sentinel slot and reject only an
    // unexpectedly broad hierarchy; the visible-area/app-count ranking below
    // still selects exactly one current root page before any mutation.
    enum { listCapacity = 25, maximumLists = 24 };
    uint64_t candidates[listCapacity] = {0};
    int candidateCount = 0;
    // Do not consult currentIconListView/currentRootIconListView here. Both are
    // advisory private selectors and were the nonfunctional path in build 41.
    // The visible-area selection below is the authority used by the lab.
    uint64_t rootView = eagle_main_msg(proc, root, "view", 0, 0, 0, 0);
    int described = rootView
        ? eagle_home_icon_lists_from_description(
            proc, rootView, listClass, candidates, &candidateCount,
            listCapacity)
        : -1;
    if (described == -8 || candidateCount > maximumLists) {
        eagle_home_icon_trace(
            "discovery.reject", "reason=list-capacity count=%d", candidateCount);
        return 0;
    }

    // Match the successful jailbreak laboratory fallback only when the
    // authoritative root controller did not expose any list. Broad windows are
    // diagnostic candidates, never preferred over a root-owned list.
    if (candidateCount == 0) {
        uint64_t appClass = eagle_cached_class(proc, "UIApplication");
        uint64_t app = eagle_main_msg(
            proc, appClass, "sharedApplication", 0, 0, 0, 0);
        uint64_t scenes = eagle_main_msg(
            proc, app, "connectedScenes", 0, 0, 0, 0);
        uint64_t sceneArray = eagle_main_msg(
            proc, scenes, "allObjects", 0, 0, 0, 0);
        uint64_t sceneCount = eagle_main_msg(
            proc, sceneArray, "count", 0, 0, 0, 0);
        if (sceneCount > 8) sceneCount = 8;
        for (uint64_t sceneIndex = 0;
             sceneIndex < sceneCount && candidateCount < listCapacity;
             sceneIndex++) {
            uint64_t scene = eagle_main_msg(
                proc, sceneArray, "objectAtIndex:", sceneIndex, 0, 0, 0);
            uint64_t windows = eagle_main_msg(
                proc, scene, "windows", 0, 0, 0, 0);
            uint64_t windowCount = eagle_main_msg(
                proc, windows, "count", 0, 0, 0, 0);
            if (windowCount > 8) windowCount = 8;
            for (uint64_t windowIndex = 0;
                 windowIndex < windowCount && candidateCount < listCapacity;
                 windowIndex++) {
                uint64_t window = eagle_main_msg(
                    proc, windows, "objectAtIndex:", windowIndex, 0, 0, 0);
                int result = window
                    ? eagle_home_icon_lists_from_description(
                        proc, window, listClass, candidates, &candidateCount,
                        listCapacity)
                    : -1;
                if (result == -8) return 0;
            }
        }
    }

    uint64_t best = 0;
    CGFloat bestArea = 0;
    CGFloat bestCoverage = 0;
    bool ambiguous = false;
    bool dominant = false;
    uint64_t authoritativeWindow = 0;
    CGRect authoritativeWindowBounds = CGRectZero;
    // The root hierarchy stores the currently materialized page near the end:
    // field snapshots placed it at 20/23, 21/23 and 20/24. Search newest-to-
    // oldest while preserving the same screen-coverage authority. This avoids
    // spending roughly sixty main-thread calls measuring cached offscreen pages.
    for (int index = candidateCount - 1; index >= 0; index--) {
        CGFloat area = 0;
        CGFloat coverage = 0;
        bool valid = eagle_home_icon_candidate_metrics(
            proc, candidates[index], &authoritativeWindow,
            &authoritativeWindowBounds, &area, &coverage);
        eagle_home_icon_trace(
            "discovery.candidate",
            "index=%d list=0x%llx valid=%d area=%.1f coverage=%.3f calls=%u",
            index, candidates[index], valid, area, coverage,
            gEagleRuntimeCache.mainCallCount);
        if (!valid) continue;
        // Field geometry on iPhone17,1 / 18.6.2 shows the live root page at
        // 77.4% of the SpringBoard window. Require a strong majority of the
        // window; the Dock-sized list in the same hierarchy measured 8.7%.
        if (coverage >= 0.70) {
            best = candidates[index];
            bestArea = area;
            bestCoverage = coverage;
            ambiguous = false;
            dominant = true;
            break;
        }
        if (!best || area > bestArea + 1.0) {
            best = candidates[index];
            bestArea = area;
            bestCoverage = coverage;
            ambiguous = false;
        } else if (fabs(area - bestArea) <= 1.0) {
            ambiguous = true;
        }
    }
    eagle_home_icon_trace(
        "discovery.selected",
        "list=0x%llx candidates=%d area=%.1f coverage=%.3f dominant=%d ambiguous=%d calls=%u",
        best, candidateCount, bestArea, bestCoverage, dominant, ambiguous,
        gEagleRuntimeCache.mainCallCount);
    if (!best || !dominant || ambiguous) return 0;
    // Revalidate only the winning borrowed pointer immediately before the
    // caller retains it. This preserves the stale-pointer guard without paying
    // the same class-authentication cost for all non-winning lists twice.
    bool classReady = eagle_main_msg(
        proc, best, "isKindOfClass:", listClass, 0, 0, 0) != 0;
    bool listVisible = classReady &&
        !eagle_main_msg(proc, best, "isHidden", 0, 0, 0, 0);
    bool windowVisible = listVisible && authoritativeWindow &&
        !eagle_main_msg(
            proc, authoritativeWindow, "isHidden", 0, 0, 0, 0);
    return windowVisible ? best : 0;
}

// Parse only exact SBIconView entries from the already selected page. As with
// list discovery, addresses from recursiveDescription stay untrusted until the
// target loop authenticates each one on SpringBoard's main thread. This avoids
// eagle_collect_remote_views: its off-main BFS over mutable UIKit subview arrays
// produced the deterministic PAC trap observed in build 43.
static int eagle_home_icon_views_from_description(RemoteCall *proc,
                                                  uint64_t list,
                                                  uint64_t *output,
                                                  int capacity) {
    if (!proc || !list || !output || capacity < 2) return -1;
    if (!eagle_main_responds(proc, list, "recursiveDescription")) return -1;
    uint64_t description = eagle_main_msg(
        proc, list, "recursiveDescription", 0, 0, 0, 0);
    uint64_t utf8 = description
        ? eagle_main_msg(proc, description, "UTF8String", 0, 0, 0, 0)
        : 0;
    enum { maximumDescriptionLength = 1024 * 1024 };
    // Bound the remote scan itself and reject a partial icon list before
    // constructing targets; a capped local copy alone cannot do either.
    uint64_t remoteLength = utf8
        ? RemoteArbCall(proc, strnlen, utf8, maximumDescriptionLength + 1)
        : 0;
    if (!utf8 || !remoteLength) return -1;
    if (remoteLength > maximumDescriptionLength) {
        eagle_home_icon_trace(
            "icons.reject", "reason=description-too-large limit=%d",
            maximumDescriptionLength);
        return -8;
    }
    size_t length = (size_t)remoteLength;
    char *text = calloc(length + 1, 1);
    if (!text) return -1;
    if (![proc remoteRead:utf8 to:text size:length]) {
        free(text);
        return -1;
    }
    text[length] = '\0';

    int found = 0;
    bool overflow = false;
    const char *cursor = text;
    while ((cursor = strstr(cursor, "<SBIconView:")) != NULL) {
        const char *addressText = strstr(cursor, "0x");
        if (!addressText || addressText - cursor > 96) {
            cursor += strlen("<SBIconView:");
            continue;
        }
        char *end = NULL;
        uint64_t candidate = strtoull(addressText, &end, 0);
        cursor = end && end > addressText ? end : addressText + 2;
        if (!candidate || (candidate & 0x7) != 0) continue;
        if (found >= capacity) {
            overflow = true;
            break;
        }
        eagle_append_unique_pointer(output, &found, capacity, candidate);
    }
    eagle_home_icon_trace(
        "icons.description",
        "list=0x%llx bytes=%zu truncated=%d candidates=%d overflow=%d",
        list, length, remoteLength > maximumDescriptionLength, found, overflow);
    free(text);
    return overflow ? -8 : found;
}

// CGRect conversion also uses the floating-point ABI, and this selector has a
// second object argument. Marshal both arguments through NSInvocation and run
// the conversion on SpringBoard's main thread. Nothing is cached beyond the
// PID-scoped selector/class cache used by the rest of this file.
static bool eagle_home_icon_convert_rect(RemoteCall *proc,
                                         uint64_t sourceView,
                                         CGRect sourceRect,
                                         uint64_t destinationView,
                                         CGRect *convertedOut) {
    if (!proc || !proc.creatingExtraThread || !proc.healthy || !sourceView ||
        !destinationView || !convertedOut) return false;
    if (!eagle_main_budget_take(proc, "convertRect:toView:")) return false;

    uint64_t selector = eagle_cached_sel(proc, "convertRect:toView:");
    uint64_t signature = remote_msg(
        proc, sourceView, eagle_cached_sel(proc, "methodSignatureForSelector:"),
        selector, 0, 0, 0);
    uint64_t invocationClass = signature
        ? eagle_cached_class(proc, "NSInvocation")
        : 0;
    uint64_t invocation = invocationClass
        ? remote_msg(proc, invocationClass,
                     eagle_cached_sel(proc, "invocationWithMethodSignature:"),
                     signature, 0, 0, 0)
        : 0;
    uint64_t returnLength = signature
        ? remote_msg(proc, signature,
                     eagle_cached_sel(proc, "methodReturnLength"),
                     0, 0, 0, 0)
        : 0;
    if (!invocation || returnLength < sizeof(CGRect)) return false;

    remote_msg(proc, invocation, eagle_cached_sel(proc, "retain"), 0, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setTarget:"),
               sourceView, 0, 0, 0);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "setSelector:"),
               selector, 0, 0, 0);

    uint64_t rectBuffer = RemoteArbCall(proc, malloc, sizeof(CGRect));
    uint64_t viewBuffer = RemoteArbCall(proc, malloc, sizeof(uint64_t));
    uint64_t returnBuffer = RemoteArbCall(proc, malloc, returnLength);
    bool ready = rectBuffer && viewBuffer && returnBuffer &&
        [proc remote_write:rectBuffer from:&sourceRect size:sizeof(sourceRect)] &&
        [proc remote_write:viewBuffer
                      from:&destinationView
                      size:sizeof(destinationView)];
    if (ready) {
        remote_msg(proc, invocation,
                   eagle_cached_sel(proc, "setArgument:atIndex:"),
                   rectBuffer, 2, 0, 0);
        remote_msg(proc, invocation,
                   eagle_cached_sel(proc, "setArgument:atIndex:"),
                   viewBuffer, 3, 0, 0);
        remote_msg(proc, invocation,
                   eagle_cached_sel(proc, "retainArguments"), 0, 0, 0, 0);
        remote_msg(
            proc, invocation,
            eagle_cached_sel(proc,
                "performSelectorOnMainThread:withObject:waitUntilDone:"),
            eagle_cached_sel(proc, "invoke"), 0, 1, 0);
        ready = proc.healthy && !proc.lastCallTimedOut;
    }
    if (ready) {
        remote_msg(proc, invocation,
                   eagle_cached_sel(proc, "getReturnValue:"),
                   returnBuffer, 0, 0, 0);
        ready = proc.healthy && !proc.lastCallTimedOut &&
            [proc remoteRead:returnBuffer
                           to:convertedOut
                         size:sizeof(*convertedOut)];
    }
    if (rectBuffer) RemoteArbCall(proc, free, rectBuffer);
    if (viewBuffer) RemoteArbCall(proc, free, viewBuffer);
    if (returnBuffer) RemoteArbCall(proc, free, returnBuffer);
    remote_msg(proc, invocation, eagle_cached_sel(proc, "release"), 0, 0, 0, 0);
    return ready && proc.healthy && !proc.lastCallTimedOut;
}

static int eagle_home_icon_collect_overlays(RemoteCall *proc,
                                            uint64_t list,
                                            uint64_t *overlays,
                                            int capacity) {
    if (!proc || !list || !overlays || capacity < 1) return -1;
    uint64_t subviews = eagle_safe_remote_msg(proc, list, "subviews", 0, 0, 0, 0);
    if (!subviews) return -1;
    uint64_t count = remote_msg(
        proc, subviews, remote_sel(proc, "count"), 0, 0, 0, 0);
    if (count > 64) return -1;
    int found = 0;
    for (uint64_t index = 0; index < count; index++) {
        uint64_t child = remote_msg(
            proc, subviews, remote_sel(proc, "objectAtIndex:"), index, 0, 0, 0);
        uint64_t tag = child
            ? remote_msg(proc, child, remote_sel(proc, "tag"), 0, 0, 0, 0)
            : 0;
        if (tag == (uint64_t)kEagleHomeIconNeonTag ||
            tag == (uint64_t)kEagleHomeIconNeonStagingTag) {
            if (found >= capacity) return -1;
            overlays[found++] = child;
        }
    }
    return found;
}

static uint64_t eagle_home_icon_dictionary(RemoteCall *proc) {
    uint64_t dictionaryClass = remote_getClass(proc, "NSMutableDictionary");
    return dictionaryClass
        ? remote_msg(proc, dictionaryClass, remote_sel(proc, "dictionary"), 0, 0, 0, 0)
        : 0;
}

static bool eagle_home_icon_dictionary_set(RemoteCall *proc,
                                           uint64_t dictionary,
                                           uint64_t object,
                                           const char *keyName) {
    uint64_t key = eagle_cached_NSString(proc, keyName);
    if (!dictionary || !object || !key) return false;
    remote_msg(proc, dictionary, eagle_cached_sel(proc, "setObject:forKey:"),
               object, key, 0, 0);
    return proc.healthy && !proc.lastCallTimedOut;
}

static uint64_t eagle_home_icon_palette(RemoteCall *proc, int palette) {
    static const char *selectors[] = {
        "", "systemCyanColor", "systemRedColor", "systemPinkColor",
        "systemGreenColor", "systemPurpleColor", "systemOrangeColor",
    };
    static const char *fallbacks[] = {
        "", "cyanColor", "redColor", "magentaColor",
        "greenColor", "purpleColor", "orangeColor",
    };
    if (palette < 1 || palette > 6) return 0;
    uint64_t colorClass = eagle_cached_class(proc, "UIColor");
    uint64_t color = eagle_main_msg(
        proc, colorClass, selectors[palette], 0, 0, 0, 0);
    return color ?: eagle_main_msg(
        proc, colorClass, fallbacks[palette], 0, 0, 0, 0);
}

// Custom Home-icon colors use only object arguments on SpringBoard's main
// thread. Building CIColor from a string avoids the four-CGFloat call path that
// is unsafe for the protected Dock transaction on this arm64e build.
static uint64_t eagle_home_icon_custom_color(RemoteCall *proc,
                                             int red,
                                             int green,
                                             int blue) {
    if (!proc || red < 0 || red > 255 || green < 0 || green > 255 ||
        blue < 0 || blue > 255) return 0;
    char components[96] = {0};
    snprintf(
        components,
        sizeof(components),
        "%.6f %.6f %.6f 1.000000",
        (double)red / 255.0,
        (double)green / 255.0,
        (double)blue / 255.0
    );
    uint64_t componentString = eagle_cached_NSString(proc, components);
    uint64_t ciColorClass = eagle_cached_class(proc, "CIColor");
    uint64_t ciColor = componentString && ciColorClass
        ? eagle_main_msg(
            proc, ciColorClass, "colorWithString:", componentString, 0, 0, 0)
        : 0;
    uint64_t uiColorClass = eagle_cached_class(proc, "UIColor");
    return ciColor && uiColorClass
        ? eagle_main_msg(proc, uiColorClass, "colorWithCIColor:", ciColor, 0, 0, 0)
        : 0;
}

static int eagle_home_icon_collect_targets(RemoteCall *proc,
                                           uint64_t list,
                                           EagleHomeIconTarget *targets,
                                           int capacity) {
    uint64_t iconClass = remote_getClass(proc, "SBIconView");
    uint64_t listClass = remote_getClass(proc, "SBIconListView");
    if (!list || !iconClass || !listClass ||
        !remote_msg(proc, list, remote_sel(proc, "isKindOfClass:"),
                    listClass, 0, 0, 0)) {
        eagle_home_icon_trace("discovery.reject", "reason=no-current-root-list");
        return -2;
    }

    enum { candidateCapacity = 33 };
    uint64_t candidates[candidateCapacity] = {0};
    int candidateCount = eagle_home_icon_views_from_description(
        proc, list, candidates, candidateCapacity);
    if (candidateCount == -8 || candidateCount >= candidateCapacity) {
        eagle_home_icon_trace(
            "discovery.reject", "reason=capacity candidates=%d", candidateCount);
        return -8;
    }
    if (candidateCount < 0) return -2;

    uint64_t applicationIconClass = eagle_cached_class(proc, "SBApplicationIcon");
    if (!applicationIconClass) return -2;

    int found = 0;
    for (int index = 0; index < candidateCount; index++) {
        uint64_t iconView = candidates[index];
        if (!eagle_main_msg(
                proc, iconView, "isKindOfClass:", iconClass, 0, 0, 0)) continue;
        uint64_t icon = eagle_main_msg(proc, iconView, "icon", 0, 0, 0, 0);
        if (!icon || !remote_msg(
                proc, icon, eagle_cached_sel(proc, "isKindOfClass:"),
                applicationIconClass, 0, 0, 0)) continue;
        uint64_t imageView = eagle_main_msg(
            proc, iconView, "_iconImageView", 0, 0, 0, 0);
        if (!imageView) continue;
        CGRect imageBounds = CGRectZero;
        if (!eagle_main_get_struct(
                proc, imageView, "bounds", &imageBounds, sizeof(imageBounds))) {
            continue;
        }
        CGRect pageFrame = CGRectZero;
        bool converted = eagle_home_icon_convert_rect(
            proc, imageView, imageBounds, list, &pageFrame);
        if (!converted ||
            !isfinite(pageFrame.origin.x) || !isfinite(pageFrame.origin.y) ||
            !isfinite(pageFrame.size.width) || !isfinite(pageFrame.size.height) ||
            pageFrame.size.width < 36.0 || pageFrame.size.width > 100.0 ||
            pageFrame.size.height < 36.0 || pageFrame.size.height > 100.0) {
            continue;
        }
        if (found >= capacity) return -8;
        targets[found++] = (EagleHomeIconTarget){
            .iconView = iconView,
            .imageView = imageView,
            .frame = pageFrame,
        };
    }
    eagle_home_icon_trace(
        "discovery.summary", "candidates=%d appTargets=%d list=0x%llx",
        candidateCount, found, list);
    return found > 0 ? found : -2;
}

static bool eagle_home_icon_remove_all(RemoteCall *proc,
                                       uint64_t list,
                                       int *removedOut) {
    enum { overlayCapacity = 32 };
    uint64_t overlays[overlayCapacity] = {0};
    int count = eagle_home_icon_collect_overlays(
        proc, list, overlays, overlayCapacity);
    if (count < 0) return false;
    for (int index = 0; index < count; index++) {
        if (!eagle_main_send(
                proc, overlays[index], "removeFromSuperview", 0, 0, 0, 0)) {
            return false;
        }
        if (removedOut) (*removedOut)++;
    }
    memset(overlays, 0, sizeof(overlays));
    return eagle_home_icon_collect_overlays(
        proc, list, overlays, overlayCapacity) == 0;
}

static const char *eagle_home_icon_shadow_opacity(int style, int intensity,
                                                int shadowPercent, char buffer[32]) {
    if (shadowPercent >= 0) {
        snprintf(buffer, 32, "%.6f", shadowPercent / 100.0);
        return buffer;
    }
    return style == 2
        ? (intensity == 1 ? "0.54" : (intensity == 2 ? "0.76" : "0.94"))
        : (intensity == 1 ? "0.48" : (intensity == 2 ? "0.72" : "0.92"));
}

static int eagle_home_icon_neon_apply(RemoteCall *proc, int style, int palette,
                                      int intensity, int red, int green, int blue,
                                      int shadowPercent) {
    @autoreleasepool {
    EagleRuntimeOperationScope operationScope = eagle_runtime_operation_enter(proc);
    EagleRemoteRetainScope listOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    @try {
        eagle_home_icon_trace(
            "entry", "style=%d palette=%d intensity=%d shadowPercent=%d rgb=%d,%d,%d pid=%d",
            style, palette, intensity, shadowPercent, red, green, blue, proc ? proc.pid : 0);
        if (!proc) return -1;
        if (style < 1 || style > 2 || palette < 0 || palette > 7 ||
            intensity < 0 || intensity > 3 ||
            shadowPercent < -1 || shadowPercent > 100 ||
            red < 0 || red > 255 || green < 0 || green > 255 ||
            blue < 0 || blue > 255 ||
            (intensity > 0 && palette == 0)) return -3;
        if (!proc.creatingExtraThread) return -4;
        if (!eagle_home_icon_engine_ready()) return -5;

        uint64_t borrowedList = eagle_home_icon_current_list(proc);
        uint64_t list = borrowedList
            ? eagle_main_msg(proc, borrowedList, "retain", 0, 0, 0, 0)
            : 0;
        listOwnership.object = list;
        uint64_t listClass = remote_getClass(proc, "SBIconListView");
        if (!list || !listClass ||
            !remote_msg(proc, list, remote_sel(proc, "isKindOfClass:"),
                        listClass, 0, 0, 0)) return -2;

        if (intensity == 0) {
            int removed = 0;
            eagle_cleanup_scope_begin(proc);
            bool clean = eagle_home_icon_remove_all(proc, list, &removed);
            uint64_t transactionClass = remote_getClass(proc, "CATransaction");
            clean &= eagle_main_send(
                proc, transactionClass, "flush", 0, 0, 0, 0);
            eagle_cleanup_scope_end(proc);
            eagle_home_icon_trace(
                "restore", "removed=%d clean=%d list=0x%llx",
                removed, clean, list);
            return clean ? removed : -12;
        }

        enum { targetCapacity = 24, overlayCapacity = 32 };
        EagleHomeIconTarget targets[targetCapacity] = {0};
        int targetCount = eagle_home_icon_collect_targets(
            proc, list, targets, targetCapacity);
        if (targetCount < 0) return targetCount;
        uint64_t existingOverlays[overlayCapacity] = {0};
        int existingCount = eagle_home_icon_collect_overlays(
            proc, list, existingOverlays, overlayCapacity);
        if (existingCount < 0) return -11;
        if (existingCount > 0) return -9;

        // Five normal main-thread calls per icon size, configure and attach the
        // detached overlay. Allocation and shadowOffset are dispatched through
        // the separate critical reserve (two calls per icon), preserving normal
        // budget for the proven current-page discovery. Global Island/Dock
        // limits remain unchanged.
        int colorCallBudget = (palette == 7 ? 5 : 3) + (style == 2 ? 1 : 0);
        if (targetCount > 24 ||
            gEagleRuntimeCache.mainCallCount + colorCallBudget + targetCount * 5 >
                kEagleMainCallLimit ||
            gEagleRuntimeCache.criticalCallCount + targetCount * 2 >
                kEagleCriticalCallLimit) {
            return -13;
        }

        uint64_t color = palette == 7
            ? eagle_home_icon_custom_color(proc, red, green, blue)
            : eagle_home_icon_palette(proc, palette);
        uint64_t cgColor = color
            ? eagle_main_msg(proc, color, "CGColor", 0, 0, 0, 0)
            : 0;
        if (!color || !cgColor) return -6;

        // Style 1 is the already field-verified diffuse glow and intentionally
        // preserves its exact geometry. Style 2 ports only the visual constants
        // from the jailbreak lab onto this same protected transaction: a clear,
        // slightly expanded view draws the outline behind the untouched icon.
        bool outline = style == 2;
        EagleIconOutlineGeometry outlineGeometry = outline
            ? EagleIconOutlineGeometryMake(targets[0].frame.size, intensity)
            : (EagleIconOutlineGeometry){0};
        CGFloat inset = outline
            ? -outlineGeometry.outset
            : (intensity == 1 ? 7.0 : (intensity == 2 ? 5.0 : 3.0));
        char borderWidthBuffer[32] = {0};
        if (outline) {
            snprintf(borderWidthBuffer, sizeof(borderWidthBuffer), "%.6f",
                     (double)outlineGeometry.borderWidth);
        }
        const char *borderWidth = outline
            ? borderWidthBuffer
            : "0.0";
        char shadowOpacityBuffer[32] = {0};
        const char *shadowOpacity = eagle_home_icon_shadow_opacity(
            style, intensity, shadowPercent, shadowOpacityBuffer);
        const char *shadowRadius = outline
            ? (intensity == 1 ? "6.0" : (intensity == 2 ? "9.5" : "14.0"))
            : (intensity == 1 ? "10.0" : (intensity == 2 ? "16.0" : "23.0"));
        char cornerRadius[32] = "13.5";
        if (outline) {
            CGFloat expectedWidth = targets[0].frame.size.width;
            CGFloat expectedHeight = targets[0].frame.size.height;
            for (int index = 1; index < targetCount; index++) {
                if (fabs(targets[index].frame.size.width - expectedWidth) > 0.75 ||
                    fabs(targets[index].frame.size.height - expectedHeight) > 0.75) {
                    eagle_home_icon_trace(
                        "geometry.reject",
                        "reason=mixed-icon-size index=%d expected=%.2fx%.2f actual=%.2fx%.2f",
                        index, expectedWidth, expectedHeight,
                        targets[index].frame.size.width,
                        targets[index].frame.size.height);
                    return -8;
                }
            }
            snprintf(cornerRadius, sizeof(cornerRadius), "%.6f",
                     (double)outlineGeometry.outerCornerRadius);
        }
        uint64_t backgroundColor = color;
        if (outline) {
            uint64_t colorClass = eagle_cached_class(proc, "UIColor");
            backgroundColor = eagle_main_msg(
                proc, colorClass, "clearColor", 0, 0, 0, 0);
        }
        if (!backgroundColor) return -6;

        uint64_t yesNumber = remote_msg(
            proc, remote_getClass(proc, "NSNumber"),
            remote_sel(proc, "numberWithBool:"), 1, 0, 0, 0);
        uint64_t noNumber = remote_msg(
            proc, remote_getClass(proc, "NSNumber"),
            remote_sel(proc, "numberWithBool:"), 0, 0, 0, 0);
        uint64_t committedNumber = remote_msg(
            proc, remote_getClass(proc, "NSNumber"),
            remote_sel(proc, "numberWithInteger:"),
            (uint64_t)kEagleHomeIconNeonTag, 0, 0, 0);
        uint64_t viewConfig = eagle_home_icon_dictionary(proc);
        uint64_t layerConfig = eagle_home_icon_dictionary(proc);
        EagleRemoteRetainScope outlineCurveOwnership
            __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc,
                .object = outline ? eagle_dock_gallery_owned_string(proc, "continuous") : 0,
            };
        EagleRemoteRetainScope outlineCurveKeyOwnership
            __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
                .proc = proc,
                .object = outline ? eagle_dock_gallery_owned_string(proc, "cornerCurve") : 0,
            };
        bool dictionariesReady =
            eagle_home_icon_dictionary_set(proc, viewConfig, committedNumber, "tag") &&
            eagle_home_icon_dictionary_set(proc, viewConfig, noNumber, "userInteractionEnabled") &&
            eagle_home_icon_dictionary_set(proc, viewConfig, yesNumber, "accessibilityElementsHidden") &&
            eagle_home_icon_dictionary_set(proc, viewConfig, backgroundColor, "backgroundColor") &&
            eagle_home_icon_dictionary_set(proc, layerConfig, noNumber, "masksToBounds") &&
            eagle_home_icon_dictionary_set(proc, layerConfig, cgColor, "shadowColor") &&
            eagle_home_icon_dictionary_set(
                proc, layerConfig, eagle_remote_decimal(proc, borderWidth), "borderWidth") &&
            eagle_home_icon_dictionary_set(
                proc, layerConfig, eagle_remote_decimal(proc, shadowOpacity), "shadowOpacity") &&
            eagle_home_icon_dictionary_set(
                proc, layerConfig, eagle_remote_decimal(proc, shadowRadius), "shadowRadius") &&
            eagle_home_icon_dictionary_set(
                proc, layerConfig, eagle_remote_decimal(proc, cornerRadius), "cornerRadius");
        if (outline) {
            dictionariesReady = dictionariesReady &&
                eagle_home_icon_dictionary_set(
                    proc, layerConfig, cgColor, "borderColor");
            if (dictionariesReady && outlineCurveOwnership.object && outlineCurveKeyOwnership.object) {
                remote_msg(proc, layerConfig, eagle_cached_sel(proc, "setObject:forKey:"),
                           outlineCurveOwnership.object, outlineCurveKeyOwnership.object, 0, 0);
                dictionariesReady = proc.healthy && !proc.lastCallTimedOut;
            } else {
                dictionariesReady = false;
            }
        }
        if (!dictionariesReady) return -6;

        uint64_t overlays[targetCapacity] = {0};
        bool localOwned[targetCapacity] = {0};
        int attached = 0;
        uint64_t viewClass = eagle_cached_class(proc, "UIView");
        for (int index = 0; index < targetCount; index++) {
            CGRect frame = CGRectInset(targets[index].frame, inset, inset);
            EagleRuntimeCriticalScope allocationScope =
                eagle_critical_scope_enter(proc);
            uint64_t overlay = eagle_main_msg(
                proc, viewClass, "new", 0, 0, 0, 0);
            eagle_critical_scope_leave(&allocationScope);
            overlays[index] = overlay;
            localOwned[index] = overlay != 0;
            bool configured = overlay &&
                eagle_main_set_rect(proc, overlay, "setFrame:", frame) &&
                eagle_main_send(proc, overlay, "setValuesForKeysWithDictionary:",
                                viewConfig, 0, 0, 0);
            uint64_t layer = configured
                ? eagle_main_msg(proc, overlay, "layer", 0, 0, 0, 0)
                : 0;
            configured = configured && layer &&
                eagle_main_send(proc, layer, "setValuesForKeysWithDictionary:",
                                layerConfig, 0, 0, 0);
            if (configured) {
                EagleRuntimeCriticalScope shadowScope =
                    eagle_critical_scope_enter(proc);
                configured = eagle_main_set_size(
                    proc, layer, "setShadowOffset:", CGSizeZero);
                eagle_critical_scope_leave(&shadowScope);
            }
            configured = configured &&
                eagle_main_send(proc, list,
                                "insertSubview:atIndex:", overlay,
                                0, 0, 0);
            uint64_t verifiedParent = configured
                ? eagle_safe_remote_msg(proc, overlay, "superview", 0, 0, 0, 0)
                : 0;
            if (!configured || verifiedParent != list) {
                eagle_home_icon_trace(
                    "candidate.reject", "index=%d configured=%d parent=0x%llx",
                    index, configured, verifiedParent);
                eagle_cleanup_scope_begin(proc);
                for (int cleanup = 0; cleanup <= index; cleanup++) {
                    if (!overlays[cleanup]) continue;
                    uint64_t owner = eagle_safe_remote_msg(
                        proc, overlays[cleanup], "superview", 0, 0, 0, 0);
                    if (owner) {
                        eagle_main_send(proc, overlays[cleanup],
                                        "removeFromSuperview", 0, 0, 0, 0);
                    }
                    if (localOwned[cleanup]) {
                        eagle_main_send(proc, overlays[cleanup],
                                        "release", 0, 0, 0, 0);
                        localOwned[cleanup] = false;
                    }
                }
                eagle_cleanup_scope_end(proc);
                return proc.healthy && !proc.lastCallTimedOut ? -10 : -12;
            }
            // The parent now owns the view, so balancing the local +1 cannot
            // deallocate UIKit off-main.
            RemoteArbCall(proc, objc_release, overlay);
            localOwned[index] = false;
            attached++;
        }

        uint64_t transactionClass = remote_getClass(proc, "CATransaction");
        bool committed = eagle_main_send(
            proc, transactionClass, "flush", 0, 0, 0, 0);
        for (int index = 0; index < attached && committed; index++) {
            uint64_t parent = eagle_safe_remote_msg(
                proc, overlays[index], "superview", 0, 0, 0, 0);
            uint64_t tag = remote_msg(
                proc, overlays[index], remote_sel(proc, "tag"), 0, 0, 0, 0);
            committed &= parent == list &&
                tag == (uint64_t)kEagleHomeIconNeonTag;
        }
        if (!committed || gEagleRuntimeCache.budgetExceeded) {
            bool clean = true;
            eagle_cleanup_scope_begin(proc);
            for (int index = 0; index < attached; index++) {
                clean &= eagle_main_send(
                    proc, overlays[index], "removeFromSuperview", 0, 0, 0, 0);
            }
            clean &= eagle_main_send(
                proc, transactionClass, "flush", 0, 0, 0, 0);
            eagle_cleanup_scope_end(proc);
            return clean && proc.healthy ? -10 : -12;
        }

        eagle_home_icon_trace(
            "result", "applied=%d style=%d palette=%d intensity=%d mainCalls=%u",
            attached, style, palette, intensity,
            gEagleRuntimeCache.mainCallCount);
        return attached;
    } @catch (NSException *exception) {
        eagle_home_icon_trace(
            "exception", "name=%s reason=%s",
            exception.name ? exception.name.UTF8String : "unknown",
            exception.reason ? exception.reason.UTF8String : "unknown");
        return -7;
    } @finally {
        eagle_runtime_operation_leave(&operationScope);
    }
    }
}

int eagle_set_home_icon_neon(RemoteCall *proc, int style, int palette, int intensity,
                             int red, int green, int blue) {
    return eagle_home_icon_neon_apply(
        proc, style, palette, intensity, red, green, blue, -1);
}

int eagle_set_home_icon_neon_with_shadow(RemoteCall *proc, int style, int palette,
                                         int shadowPercent, int red, int green, int blue) {
    if (shadowPercent < 0 || shadowPercent > 100) return -3;
    return eagle_home_icon_neon_apply(
        proc, style, palette, 2, red, green, blue, shadowPercent);
}

// MARK: - Eagle Home label color
//
// This is intentionally separate from Aura Studio and the global label-hiding
// swizzle. It reuses the field-verified current root-page discovery above and
// accepts only SBApplicationIcon-backed views. The vPhone SpringBoard lab
// proved that labels are rendered images and that labelView can legitimately
// be nil while Eagle is foreground. Build a colored label image through
// SBIconView's own renderer, but keep the tagged UIImageView on the owning page
// rather than on SBIconView: SpringBoard recycles icon views between pages.
// Page ownership keeps a copied name in its original slot instead of allowing
// it to follow a recycled icon. The system label and icon are never mutated.

static const NSInteger kEagleHomeLabelColorTag = 0xEA752;

static void eagle_home_label_trace(const char *stage, const char *format, ...) {
    struct timespec now = {0};
    struct tm localTime = {0};
    char timestamp[32] = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    localtime_r(&now.tv_sec, &localTime);
    strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &localTime);
    fprintf(stdout, "[%s.%03ld] (eagle.home-label-color.native) stage=%s",
            timestamp, now.tv_nsec / 1000000L, stage ? stage : "unknown");
    if (format && format[0]) {
        fputc(' ', stdout);
        va_list args;
        va_start(args, format);
        vfprintf(stdout, format, args);
        va_end(args);
    }
    fputc('\n', stdout);
    fflush(stdout);
}

static uint64_t eagle_home_label_array(RemoteCall *proc, int capacity) {
    uint64_t arrayClass = eagle_cached_class(proc, "NSMutableArray");
    return arrayClass
        ? eagle_main_msg(proc, arrayClass, "arrayWithCapacity:",
                         (uint64_t)MAX(capacity, 1), 0, 0, 0)
        : 0;
}

static bool eagle_home_label_array_add(RemoteCall *proc,
                                       uint64_t array,
                                       uint64_t object) {
    return array && object &&
        eagle_main_send(proc, array, "addObject:", object, 0, 0, 0);
}

// Build 55 attached colored copies to SBIconView. Keep this bounded legacy
// collector only so Restore can remove those already-installed copies safely.
static int eagle_home_label_collect_legacy_overlays(RemoteCall *proc,
                                                    uint64_t iconViews,
                                                    int expectedCount,
                                                    uint64_t *output,
                                                    int capacity) {
    if (!proc || !iconViews || expectedCount <= 0 || !output || capacity < 1) {
        return -1;
    }
    uint64_t subviewsKey = eagle_cached_NSString(proc, "subviews");
    uint64_t groups = subviewsKey
        ? eagle_main_msg(proc, iconViews, "valueForKey:",
                         subviewsKey, 0, 0, 0)
        : 0;
    uint64_t groupCount = groups
        ? remote_msg(proc, groups, eagle_cached_sel(proc, "count"), 0, 0, 0, 0)
        : 0;
    if (!groups || groupCount != (uint64_t)expectedCount) return -1;

    int found = 0;
    for (uint64_t groupIndex = 0; groupIndex < groupCount; groupIndex++) {
        uint64_t children = remote_msg(
            proc, groups, eagle_cached_sel(proc, "objectAtIndex:"),
            groupIndex, 0, 0, 0);
        uint64_t childCount = children
            ? remote_msg(proc, children, eagle_cached_sel(proc, "count"),
                         0, 0, 0, 0)
            : 0;
        if (!children || childCount > 32) return -1;
        for (uint64_t childIndex = 0; childIndex < childCount; childIndex++) {
            uint64_t child = remote_msg(
                proc, children, eagle_cached_sel(proc, "objectAtIndex:"),
                childIndex, 0, 0, 0);
            uint64_t tag = child
                ? remote_msg(proc, child, eagle_cached_sel(proc, "tag"),
                             0, 0, 0, 0)
                : 0;
            if (tag != (uint64_t)kEagleHomeLabelColorTag) continue;
            if (found >= capacity) return -1;
            output[found++] = child;
        }
    }
    return found;
}

static int eagle_home_label_collect_page_overlays(RemoteCall *proc,
                                                  uint64_t list,
                                                  uint64_t *output,
                                                  int capacity) {
    if (!proc || !list || !output || capacity < 1) return -1;
    uint64_t children = eagle_safe_remote_msg(
        proc, list, "subviews", 0, 0, 0, 0);
    uint64_t childCount = children
        ? remote_msg(proc, children, eagle_cached_sel(proc, "count"),
                     0, 0, 0, 0)
        : 0;
    if (!children || childCount > 64) return -1;

    int found = 0;
    for (uint64_t index = 0; index < childCount; index++) {
        uint64_t child = remote_msg(
            proc, children, eagle_cached_sel(proc, "objectAtIndex:"),
            index, 0, 0, 0);
        uint64_t tag = child
            ? remote_msg(proc, child, eagle_cached_sel(proc, "tag"),
                         0, 0, 0, 0)
            : 0;
        if (tag != (uint64_t)kEagleHomeLabelColorTag) continue;
        if (found >= capacity) return -1;
        output[found++] = child;
    }
    return found;
}

static bool eagle_home_label_remove_overlays(RemoteCall *proc,
                                             uint64_t list,
                                             uint64_t iconViews,
                                             int iconCount,
                                             int *removedOut) {
    enum { overlayCapacity = 48 };
    uint64_t overlays[overlayCapacity] = {0};
    int pageCount = eagle_home_label_collect_page_overlays(
        proc, list, overlays, overlayCapacity);
    if (pageCount < 0) return false;
    int legacyCount = eagle_home_label_collect_legacy_overlays(
        proc, iconViews, iconCount, overlays + pageCount,
        overlayCapacity - pageCount);
    if (legacyCount < 0) return false;
    int count = pageCount + legacyCount;
    for (int index = 0; index < count; index++) {
        if (!eagle_main_send(
                proc, overlays[index], "removeFromSuperview", 0, 0, 0, 0)) {
            return false;
        }
        if (removedOut) (*removedOut)++;
    }
    uint64_t updateLabel = eagle_cached_sel(proc, "_updateLabel");
    bool rebuilt = updateLabel && eagle_main_send(
        proc, iconViews, "makeObjectsPerformSelector:",
        updateLabel, 0, 0, 0);
    uint64_t transactionClass = eagle_cached_class(proc, "CATransaction");
    bool flushed = rebuilt && transactionClass && eagle_main_send(
        proc, transactionClass, "flush", 0, 0, 0, 0);
    memset(overlays, 0, sizeof(overlays));
    int remainingPage = flushed
        ? eagle_home_label_collect_page_overlays(
            proc, list, overlays, overlayCapacity)
        : -1;
    int remainingLegacy = remainingPage >= 0
        ? eagle_home_label_collect_legacy_overlays(
            proc, iconViews, iconCount, overlays + remainingPage,
            overlayCapacity - remainingPage)
        : -1;
    return flushed && remainingPage == 0 && remainingLegacy == 0;
}

static bool eagle_home_label_discard_prepared(RemoteCall *proc,
                                              uint64_t *overlays,
                                              int count,
                                              bool removeFirst) {
    if (!proc || !overlays || count < 0) return false;
    bool clean = true;
    eagle_cleanup_scope_begin(proc);
    for (int index = 0; index < count; index++) {
        if (!overlays[index]) continue;
        if (removeFirst) {
            clean &= eagle_main_send(
                proc, overlays[index], "removeFromSuperview", 0, 0, 0, 0);
        }
        clean &= eagle_main_send(
            proc, overlays[index], "release", 0, 0, 0, 0);
    }
    if (removeFirst) {
        uint64_t transactionClass = eagle_cached_class(proc, "CATransaction");
        clean &= transactionClass && eagle_main_send(
            proc, transactionClass, "flush", 0, 0, 0, 0);
    }
    eagle_cleanup_scope_end(proc);
    return clean && proc.healthy && !proc.lastCallTimedOut;
}

int eagle_set_home_label_color(RemoteCall *proc,
                               int red,
                               int green,
                               int blue,
                               int enabled) {
    @autoreleasepool {
    EagleRuntimeOperationScope operationScope = eagle_runtime_operation_enter(proc);
    EagleRemoteRetainScope listOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    EagleRemoteRetainScope colorOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    EagleRemoteRetainScope parameterCopiesOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    EagleRemoteRetainScope systemParametersOwnership
        __attribute__((cleanup(eagle_remote_retain_scope_leave))) = {
            .proc = proc,
            .object = 0,
        };
    @try {
        eagle_home_label_trace(
            "entry", "enabled=%d rgb=%d,%d,%d pid=%d",
            enabled, red, green, blue, proc ? proc.pid : 0);
        if (!proc) return -1;
        if ((enabled != 0 && enabled != 1) || red < 0 || red > 255 ||
            green < 0 || green > 255 || blue < 0 || blue > 255) return -3;
        if (!proc.creatingExtraThread) return -4;
        if (!eagle_home_icon_engine_ready()) return -5;

        uint64_t borrowedList = eagle_home_icon_current_list(proc);
        uint64_t list = borrowedList
            ? eagle_main_msg(proc, borrowedList, "retain", 0, 0, 0, 0)
            : 0;
        listOwnership.object = list;
        uint64_t listClass = eagle_cached_class(proc, "SBIconListView");
        if (!list || !listClass || !eagle_main_msg(
                proc, list, "isKindOfClass:", listClass, 0, 0, 0)) return -2;

        enum { targetCapacity = 24 };
        EagleHomeIconTarget targets[targetCapacity] = {0};
        int targetCount = eagle_home_icon_collect_targets(
            proc, list, targets, targetCapacity);
        if (targetCount < 0) return targetCount;

        uint64_t iconViews = eagle_home_label_array(proc, targetCount);
        if (!iconViews) return -6;
        for (int index = 0; index < targetCount; index++) {
            if (!eagle_home_label_array_add(
                    proc, iconViews, targets[index].iconView)) {
                return -6;
            }
        }

        if (!enabled) {
            int removed = 0;
            eagle_cleanup_scope_begin(proc);
            bool restored = eagle_home_label_remove_overlays(
                proc, list, iconViews, targetCount, &removed);
            eagle_cleanup_scope_end(proc);
            eagle_home_label_trace(
                "restore", "targets=%d removed=%d verified=%d calls=%u",
                targetCount, removed, restored,
                gEagleRuntimeCache.mainCallCount);
            return restored ? removed : -12;
        }

        enum { overlayCapacity = 24 };
        uint64_t existing[overlayCapacity] = {0};
        int existingPageCount = eagle_home_label_collect_page_overlays(
            proc, list, existing, overlayCapacity);
        uint64_t legacyExisting[overlayCapacity] = {0};
        int existingLegacyCount = eagle_home_label_collect_legacy_overlays(
            proc, iconViews, targetCount, legacyExisting, overlayCapacity);
        if (existingPageCount < 0 || existingLegacyCount < 0) return -8;
        if (existingPageCount > 0 || existingLegacyCount > 0) return -9;

        // Keep the exact per-icon renderer proven in the jailbreak lab, but
        // convert each label rectangle into the stable page coordinate space.
        // Frame assignment uses the critical reserve when it fits; this leaves
        // enough normal budget for a real 14-icon iOS 18 page without raising
        // any global limit.
        int criticalFrameCount = MIN(
            targetCount,
            MAX(0, kEagleCriticalCallLimit - 2 - targetCount * 2));
        // The iOS 18 label parameter setter must execute on SpringBoard's main
        // thread. Reserve nine calls for the copy array, retaining the color,
        // batching set/readback, and the two native layout batches.
        int remainingEstimate =
            targetCount * 4 + (targetCount - criticalFrameCount) + 26;
        int criticalEstimate = targetCount * 2 + criticalFrameCount + 2;
        if (gEagleRuntimeCache.mainCallCount + remainingEstimate >
                kEagleMainCallLimit ||
            gEagleRuntimeCache.criticalCallCount + criticalEstimate >
                kEagleCriticalCallLimit) {
            eagle_home_label_trace(
                "budget.reject",
                "calls=%u critical=%u targets=%d normalEstimate=%d criticalEstimate=%d",
                gEagleRuntimeCache.mainCallCount,
                gEagleRuntimeCache.criticalCallCount,
                targetCount, remainingEstimate, criticalEstimate);
            return -13;
        }

        uint64_t borrowedColor = eagle_home_icon_custom_color(
            proc, red, green, blue);
        uint64_t color = borrowedColor
            ? eagle_main_msg(proc, borrowedColor, "retain", 0, 0, 0, 0)
            : 0;
        colorOwnership.object = color;
        uint64_t firstIcon = targets[0].iconView;
        bool hasPrivateParameters = eagle_main_responds(
            proc, firstIcon, "_labelImageParameters");
        bool hasLegacyParameters = !hasPrivateParameters && eagle_main_responds(
            proc, firstIcon, "labelImageParameters");
        bool rendererReady = color &&
            eagle_main_responds(proc, firstIcon, "_updateLabel") &&
            (hasPrivateParameters || hasLegacyParameters) &&
            eagle_main_responds(proc, firstIcon, "labelImageWithParameters:") &&
            eagle_main_responds(proc, firstIcon, "_frameForLabel");
        eagle_home_label_trace(
            "renderer",
            "privateParameters=%d legacyParameters=%d ready=%d",
            hasPrivateParameters, hasLegacyParameters, rendererReady);
        if (!rendererReady) return -6;

        uint64_t updateLabel = eagle_cached_sel(proc, "_updateLabel");
        if (!updateLabel || !eagle_main_send(
                proc, iconViews, "makeObjectsPerformSelector:",
                updateLabel, 0, 0, 0)) return -6;
        uint64_t invalidateLayout = eagle_cached_sel(proc, "setNeedsLayout");
        uint64_t layoutIfNeeded = eagle_cached_sel(proc, "layoutIfNeeded");
        if (!invalidateLayout || !layoutIfNeeded ||
            !eagle_main_send(proc, iconViews, "makeObjectsPerformSelector:", invalidateLayout, 0, 0, 0) ||
            !eagle_main_send(proc, iconViews, "makeObjectsPerformSelector:", layoutIfNeeded, 0, 0, 0)) return -6;

        uint64_t parametersKey = eagle_cached_NSString(
            proc, hasPrivateParameters
                ? "_labelImageParameters"
                : "labelImageParameters");
        uint64_t textColorKey = eagle_cached_NSString(proc, "textColor");
        uint64_t borrowedSystemParameters = parametersKey
            ? eagle_main_msg(proc, iconViews, "valueForKey:",
                             parametersKey, 0, 0, 0)
            : 0;
        uint64_t systemParameters = borrowedSystemParameters
            ? remote_msg(proc, borrowedSystemParameters,
                         eagle_cached_sel(proc, "retain"), 0, 0, 0, 0)
            : 0;
        systemParametersOwnership.object = systemParameters;
        uint64_t parameterCount = systemParameters
            ? remote_msg(proc, systemParameters,
                         eagle_cached_sel(proc, "count"), 0, 0, 0, 0)
            : 0;
        bool parametersReady = systemParameters && textColorKey &&
            parameterCount == (uint64_t)targetCount;
        eagle_home_label_trace(
            "parameters",
            "array=0x%llx count=%llu expected=%d ready=%d",
            systemParameters, parameterCount, targetCount, parametersReady);
        if (!parametersReady) return -6;

        // SBMutableIconLabelImageParameters exposes a strong textColor property
        // on 22G100, but invoking its KVC setter from the RemoteCall worker left
        // the value unchanged. NSArray's KVC fan-out performs the same setter on
        // every copied parameter object in one authenticated main-thread call.
        // Read all colors back and reduce them to an NSSet. setTextColor: is a
        // strong property on the verified 22G100 class, so the same pointer read
        // from every copy proves the batch before rendering begins. Avoid a
        // remote BOOL-returning isEqual: here: field evidence showed identical
        // pointers while that ABI-sensitive verification returned false.
        uint64_t mutableArrayClass = eagle_cached_class(proc, "NSMutableArray");
        uint64_t parameterCopies = mutableArrayClass
            ? eagle_main_msg(proc, mutableArrayClass, "new", 0, 0, 0, 0)
            : 0;
        parameterCopiesOwnership.object = parameterCopies;
        bool copiesReady = parameterCopies != 0;
        for (int index = 0; index < targetCount && copiesReady; index++) {
            uint64_t systemParameter = remote_msg(
                proc, systemParameters, eagle_cached_sel(proc, "objectAtIndex:"),
                (uint64_t)index, 0, 0, 0);
            uint64_t parameters = systemParameter
                ? remote_msg(proc, systemParameter,
                             eagle_cached_sel(proc, "mutableCopy"),
                             0, 0, 0, 0)
                : 0;
            if (!parameters && systemParameter) {
                parameters = remote_msg(
                    proc, systemParameter, eagle_cached_sel(proc, "copy"),
                    0, 0, 0, 0);
            }
            bool distinct = parameters && parameters != systemParameter;
            if (distinct) {
                remote_msg(proc, parameterCopies,
                           eagle_cached_sel(proc, "addObject:"),
                           parameters, 0, 0, 0);
            }
            copiesReady = distinct && proc.healthy && !proc.lastCallTimedOut;
            if (parameters && proc.healthy && !proc.lastCallTimedOut) {
                RemoteArbCall(proc, objc_release, parameters);
            }
        }
        uint64_t copiedCount = copiesReady
            ? remote_msg(proc, parameterCopies,
                         eagle_cached_sel(proc, "count"), 0, 0, 0, 0)
            : 0;
        copiesReady = copiesReady && copiedCount == (uint64_t)targetCount;
        bool colorSet = copiesReady && eagle_main_send(
            proc, parameterCopies, "setValue:forKey:",
            color, textColorKey, 0, 0);
        uint64_t actualColors = colorSet
            ? eagle_main_msg(proc, parameterCopies, "valueForKey:",
                             textColorKey, 0, 0, 0)
            : 0;
        uint64_t colorSetClass = eagle_cached_class(proc, "NSSet");
        uint64_t uniqueColors = actualColors && colorSetClass
            ? eagle_main_msg(proc, colorSetClass, "setWithArray:",
                             actualColors, 0, 0, 0)
            : 0;
        uint64_t uniqueColorCount = uniqueColors
            ? eagle_main_msg(proc, uniqueColors, "count", 0, 0, 0, 0)
            : 0;
        uint64_t actualColor = uniqueColorCount == 1
            ? eagle_main_msg(proc, uniqueColors, "anyObject", 0, 0, 0, 0)
            : 0;
        bool colorBatchVerified = actualColor && actualColor == color;
        eagle_home_label_trace(
            "color.batch",
            "copies=0x%llx count=%llu ready=%d set=%d values=0x%llx unique=%llu requested=0x%llx actual=0x%llx verified=%d calls=%u",
            parameterCopies, copiedCount, copiesReady, colorSet, actualColors,
            uniqueColorCount, color, actualColor, colorBatchVerified,
            gEagleRuntimeCache.mainCallCount);
        if (!colorBatchVerified) return -14;

        uint64_t noNumber = remote_msg(
            proc, eagle_cached_class(proc, "NSNumber"),
            eagle_cached_sel(proc, "numberWithBool:"), 0, 0, 0, 0);
        uint64_t yesNumber = remote_msg(
            proc, eagle_cached_class(proc, "NSNumber"),
            eagle_cached_sel(proc, "numberWithBool:"), 1, 0, 0, 0);
        uint64_t tagNumber = remote_msg(
            proc, eagle_cached_class(proc, "NSNumber"),
            eagle_cached_sel(proc, "numberWithInteger:"),
            (uint64_t)kEagleHomeLabelColorTag, 0, 0, 0);
        uint64_t contentModeNumber = remote_msg(
            proc, eagle_cached_class(proc, "NSNumber"),
            eagle_cached_sel(proc, "numberWithInteger:"),
            (uint64_t)UIViewContentModeScaleToFill, 0, 0, 0);
        uint64_t viewConfig = eagle_home_icon_dictionary(proc);
        uint64_t zPosition = eagle_remote_decimal(proc, "1000.0");
        uint64_t layerKey = eagle_cached_NSString(proc, "layer");
        uint64_t zPositionKey = eagle_cached_NSString(proc, "zPosition");
        bool configReady = viewConfig && zPosition &&
            eagle_home_icon_dictionary_set(
                proc, viewConfig, tagNumber, "tag") &&
            eagle_home_icon_dictionary_set(
                proc, viewConfig, noNumber, "userInteractionEnabled") &&
            eagle_home_icon_dictionary_set(
                proc, viewConfig, yesNumber, "accessibilityElementsHidden") &&
            eagle_home_icon_dictionary_set(
                proc, viewConfig, contentModeNumber, "contentMode");
        configReady = configReady && layerKey && zPositionKey;
        if (!configReady) return -6;

        uint64_t overlays[overlayCapacity] = {0};
        uint64_t expectedImages[overlayCapacity] = {0};
        CGRect expectedFrames[overlayCapacity] = {0};
        int prepared = 0;
        uint64_t imageViewClass = eagle_cached_class(proc, "UIImageView");
        CGRect listBounds = CGRectZero;
        bool listBoundsReady = eagle_main_get_struct(
            proc, list, "bounds", &listBounds, sizeof(listBounds)) &&
            isfinite(listBounds.origin.x) && isfinite(listBounds.origin.y) &&
            isfinite(listBounds.size.width) && isfinite(listBounds.size.height) &&
            listBounds.size.width > 0.0 && listBounds.size.height > 0.0;
        if (!listBoundsReady) return -8;
        for (int index = 0; index < targetCount; index++) {
            uint64_t iconView = targets[index].iconView;
            uint64_t parameters = remote_msg(
                proc, parameterCopies, eagle_cached_sel(proc, "objectAtIndex:"),
                (uint64_t)index, 0, 0, 0);
            uint64_t image = parameters
                ? eagle_main_msg(proc, iconView, "labelImageWithParameters:",
                                 parameters, 0, 0, 0)
                : 0;
            CGRect labelFrame = CGRectZero;
            bool frameRead = image && eagle_main_get_struct(
                proc, iconView, "_frameForLabel",
                &labelFrame, sizeof(labelFrame));
            CGRect pageFrame = CGRectZero;
            bool converted = frameRead && eagle_home_icon_convert_rect(
                proc, iconView, labelFrame, list, &pageFrame);
            CGPoint pageCenter = CGPointMake(
                CGRectGetMidX(pageFrame), CGRectGetMidY(pageFrame));
            bool geometryReady = converted &&
                isfinite(pageFrame.origin.x) && isfinite(pageFrame.origin.y) &&
                isfinite(pageFrame.size.width) && isfinite(pageFrame.size.height) &&
                pageFrame.size.width >= 10.0 && pageFrame.size.width <= 180.0 &&
                pageFrame.size.height >= 8.0 && pageFrame.size.height <= 48.0 &&
                pageCenter.x >= CGRectGetMinX(listBounds) - 40.0 &&
                pageCenter.x <= CGRectGetMaxX(listBounds) + 40.0 &&
                pageCenter.y >= CGRectGetMinY(listBounds) - 40.0 &&
                pageCenter.y <= CGRectGetMaxY(listBounds) + 40.0;

            eagle_home_label_trace(
                "render",
                "index=%d icon=0x%llx copy=0x%llx colorBatch=%d image=0x%llx frame=%d converted=%d page=%.2f,%.2f %.2fx%.2f geometry=%d",
                index, iconView, parameters, colorBatchVerified,
                image, frameRead, converted,
                pageFrame.origin.x, pageFrame.origin.y,
                pageFrame.size.width, pageFrame.size.height, geometryReady);

            EagleRuntimeCriticalScope allocationScope =
                eagle_critical_scope_enter(proc);
            uint64_t allocation = geometryReady
                ? eagle_main_msg(proc, imageViewClass, "alloc", 0, 0, 0, 0)
                : 0;
            uint64_t overlay = allocation;
            if (allocation) {
                overlay = eagle_main_msg(
                    proc, allocation, "initWithImage:", image, 0, 0, 0);
                if (!overlay) {
                    eagle_main_send(
                        proc, allocation, "release", 0, 0, 0, 0);
                }
            }
            eagle_critical_scope_leave(&allocationScope);
            bool framed = false;
            if (overlay && index < criticalFrameCount) {
                EagleRuntimeCriticalScope frameScope =
                    eagle_critical_scope_enter(proc);
                framed = eagle_main_set_rect(
                    proc, overlay, "setFrame:", pageFrame);
                eagle_critical_scope_leave(&frameScope);
            } else if (overlay) {
                framed = eagle_main_set_rect(
                    proc, overlay, "setFrame:", pageFrame);
            }
            if (!geometryReady || !overlay || !framed) {
                if (overlay) overlays[prepared++] = overlay;
                bool clean = eagle_home_label_discard_prepared(
                    proc, overlays, prepared, false);
                return clean ? -6 : -12;
            }
            overlays[prepared] = overlay;
            expectedImages[prepared] = image;
            expectedFrames[prepared] = pageFrame;
            prepared++;
        }

        uint64_t overlayViews = eagle_home_label_array(proc, prepared);
        bool batchReady = overlayViews != 0;
        for (int index = 0; index < prepared && batchReady; index++) {
            remote_msg(proc, overlayViews, eagle_cached_sel(proc, "addObject:"),
                       overlays[index], 0, 0, 0);
            batchReady = proc.healthy && !proc.lastCallTimedOut;
        }
        batchReady = batchReady && eagle_main_send(
            proc, overlayViews, "setValuesForKeysWithDictionary:",
            viewConfig, 0, 0, 0);
        uint64_t overlayLayers = batchReady
            ? eagle_main_msg(proc, overlayViews, "valueForKey:",
                             layerKey, 0, 0, 0)
            : 0;
        batchReady = batchReady && overlayLayers && eagle_main_send(
            proc, overlayLayers, "setValue:forKey:",
            zPosition, zPositionKey, 0, 0);
        if (!batchReady) {
            bool clean = eagle_home_label_discard_prepared(
                proc, overlays, prepared, false);
            return clean ? -6 : -12;
        }

        int attached = 0;
        for (int index = 0; index < prepared; index++) {
            uint64_t overlay = overlays[index];
            bool added = eagle_main_send(
                proc, list, "addSubview:", overlay, 0, 0, 0);
            uint64_t parent = added
                ? eagle_safe_remote_msg(proc, overlay, "superview", 0, 0, 0, 0)
                : 0;
            uint64_t observedTag = added
                ? remote_msg(proc, overlay, eagle_cached_sel(proc, "tag"),
                             0, 0, 0, 0)
                : 0;
            uint64_t observedImage = added
                ? remote_msg(proc, overlay, eagle_cached_sel(proc, "image"),
                             0, 0, 0, 0)
                : 0;
            bool verified = added && parent == list &&
                observedTag == (uint64_t)kEagleHomeLabelColorTag &&
                observedImage == expectedImages[index];
            eagle_home_label_trace(
                "candidate",
                "index=%d page=0x%llx overlay=0x%llx frame=%.2f,%.2f %.2fx%.2f verified=%d",
                index, list, overlay,
                expectedFrames[index].origin.x,
                expectedFrames[index].origin.y,
                expectedFrames[index].size.width,
                expectedFrames[index].size.height,
                verified);
            if (!verified) {
                bool clean = eagle_home_label_discard_prepared(
                    proc, overlays, prepared, true);
                return clean ? -10 : -12;
            }
            attached++;
        }
        for (int index = 0; index < prepared; index++) {
            RemoteArbCall(proc, objc_release, overlays[index]);
        }

        uint64_t transactionClass = eagle_cached_class(proc, "CATransaction");
        bool committed = transactionClass && eagle_main_send(
            proc, transactionClass, "flush", 0, 0, 0, 0);
        int verifyIndices[2] = {0, MAX(attached - 1, 0)};
        for (int sample = 0; sample < 2 && committed; sample++) {
            int index = verifyIndices[sample];
            if (sample == 1 && index == verifyIndices[0]) continue;
            CGRect actualFrame = CGRectZero;
            EagleRuntimeCriticalScope verifyScope =
                eagle_critical_scope_enter(proc);
            bool frameVerified = eagle_main_get_struct(
                proc, overlays[index], "frame",
                &actualFrame, sizeof(actualFrame));
            eagle_critical_scope_leave(&verifyScope);
            committed = frameVerified &&
                fabs(actualFrame.origin.x - expectedFrames[index].origin.x) <= 0.5 &&
                fabs(actualFrame.origin.y - expectedFrames[index].origin.y) <= 0.5 &&
                fabs(actualFrame.size.width - expectedFrames[index].size.width) <= 0.5 &&
                fabs(actualFrame.size.height - expectedFrames[index].size.height) <= 0.5;
        }
        if (!committed || gEagleRuntimeCache.budgetExceeded ||
            gEagleRuntimeCache.criticalBudgetExceeded) {
            eagle_cleanup_scope_begin(proc);
            bool clean = true;
            for (int index = 0; index < attached; index++) {
                clean &= eagle_main_send(
                    proc, overlays[index], "removeFromSuperview", 0, 0, 0, 0);
            }
            clean &= eagle_main_send(
                proc, transactionClass, "flush", 0, 0, 0, 0);
            eagle_cleanup_scope_end(proc);
            return clean && proc.healthy && !proc.lastCallTimedOut ? -10 : -12;
        }

        eagle_home_label_trace(
            "result", "labels=%d rgb=%d,%d,%d calls=%u critical=%u",
            attached, red, green, blue,
            gEagleRuntimeCache.mainCallCount,
            gEagleRuntimeCache.criticalCallCount);
        return attached;
    } @catch (NSException *exception) {
        eagle_home_label_trace(
            "exception", "name=%s reason=%s",
            exception.name ? exception.name.UTF8String : "unknown",
            exception.reason ? exception.reason.UTF8String : "unknown");
        return -7;
    } @finally {
        eagle_runtime_operation_leave(&operationScope);
    }
    }
}

int get_performance_hud(RemoteCall *proc) {
    if (!proc) return -1;
    uint64_t flags = RemoteArbCall(proc, CARenderServerGetDebugFlags, 0);
    if (flags & CA_DEBUG_FLAG_PERFORMANCE_HUD) {
        return (int)RemoteArbCall(proc, CARenderServerGetDebugValue, 0, 1);
    }
    return -1;
}

int set_performance_hud(RemoteCall *proc, int selection) {
    if (!proc) return -1;
    BOOL enabled = selection >= 0;
    uint64_t flags = RemoteArbCall(proc, CARenderServerGetDebugFlags, 0);
    if (enabled) {
        flags |= CA_DEBUG_FLAG_PERFORMANCE_HUD;
        RemoteArbCall(proc, CARenderServerSetDebugValue, 0, 1, selection);
    } else {
        flags &= ~CA_DEBUG_FLAG_PERFORMANCE_HUD;
    }
    RemoteArbCall(proc, CARenderServerSetDebugFlags, 0, CA_DEBUG_FLAG_PERFORMANCE_HUD, flags);
    return 0;
}

void wake_up_daemon(RemoteCall *sb, NSString *daemon, NSString *frameworkContainingXPCSerice) {
    uint64_t memRemote = sb.trojanMem;
    
    // special case for certain daemons
    if ([daemon isEqualToString:@"appstorecomponentsd"]) {
        // [[ASCServicesConnection sharedConnection] testConnection]
        uint64_t cls = remote_getClass(sb, "ASCServicesConnection");
        uint64_t selShared = remote_sel(sb, "sharedConnection");
        uint64_t selTest = remote_sel(sb, "testConnection");
        uint64_t connection = remote_msg(sb, cls, selShared, 0,0,0,0);
        if (connection) {
            remote_msg(sb, connection, selTest, 0,0,0,0);
        }
        return;
    }

    uint64_t block = memRemote;
    uint64_t descriptor = block + 0x20; // right next to block
    uint64_t signedInvoke = remotepac(sb.callThreadAddr, (uint64_t)getpid,
                                      ptrauth_blend_discriminator((void *)(block+0x10), 0));
    if (!signedInvoke || signedInvoke == UINT64_MAX) return;
    
    if (frameworkContainingXPCSerice) {
        sb[memRemote].string = frameworkContainingXPCSerice;
        //@"/System/Library/PrivateFrameworks/DVTInstrumentsFoundation.framework/DVTInstrumentsFoundation";
        RemoteArbCall(sb, dlopen, memRemote, 0);
    }
    
    sb[memRemote].string = daemon;
    uint64_t conn;
    if (frameworkContainingXPCSerice) {
        // for XPC services embedded in a certain framework, eg. com.apple.dt.instruments.dtsecurity.xpc
        conn = RemoteArbCall(sb, xpc_connection_create, memRemote, 0);
    } else {
        // for Mach/XPC services registered in launchd.plist
        void *xpc_connection_create_mach_service = dlsym(RTLD_DEFAULT, "xpc_connection_create_mach_service");
        conn = RemoteArbCall(sb, xpc_connection_create_mach_service, memRemote, 0);
    }
    // ^(xpc_object_t event) {}
    // Construct a block
    RemoteArbCall(sb, bzero, memRemote, PAGE_SIZE);
    sb[block].value64 = remote_getClass(sb, "__NSGlobalBlock__"); // isa
    sb[block+0x8].value32 = (1<<30) | (1<<28); //flags: BLOCK_HAS_SIGNATURE | BLOCK_IS_GLOBAL;
    sb[block+0x10].value64 = signedInvoke;
    sb[block+0x18].value64 = descriptor;
    sb[descriptor].value64 = 0; // reserved
    sb[descriptor+0x8].value64 = 0x20; // size
    RemoteArbCall(sb, xpc_connection_set_event_handler, conn, block);
    
    RemoteArbCall(sb, xpc_connection_resume, conn, 0);
    uint64_t msg = RemoteArbCall(sb, xpc_dictionary_create, 0, 0, 0);
    RemoteArbCall(sb, xpc_connection_send_message, conn, msg, 0);
    RemoteArbCall(sb, xpc_release, msg, 0);
    RemoteArbCall(sb, xpc_release, conn, 0);
//    xpc_connection_t conn = xpc_connection_create("com.apple.dt.instruments.dtsecurity.xpc", 0);
//    xpc_connection_set_event_handler(conn, ^(id event) {});
//    xpc_connection_resume(conn);
//    xpc_connection_send_message(conn, xpc_dictionary_create(NULL, NULL, 0));
}

int euenabler_overwrite_eligibility(RemoteCall *proc) {
    void *os_eligibility_force_domain_answer = dlsym(RTLD_DEFAULT, "os_eligibility_force_domain_answer");
    // probably old iOS, skip this
    if (!os_eligibility_force_domain_answer) return -1;
    int result = (int)RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeHydrogen, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeHelium, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeLithium, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeBoron, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeCarbon, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeArgon, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypePotassium, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeTitanium, EligibilityAnswerEligible, 0);
    RemoteArbCall(proc, os_eligibility_force_domain_answer, EligibilityDomainTypeIron, EligibilityAnswerEligible, 0);
    // return first one
    return result;
}

// Extremely hack here: this need to swizzle countryCodeOverride methods to return one of EU countries, since we can't just hook or inject code
// It does this by finding a certain `return @"<country code>";` gadget, and swizzling in both managedappdistributiond and appstorecomponentsd
// We find that /System/Library/PrivateFrameworks/MediaAnalysis.framework/MediaAnalysis has -[PHPhotoLibrary vcp_description] which could return PL aka Poland country code.
// However, said method calls 2 other methods, so we add these fake methods to make them return 0, its implementation is as follows:
#if 0
@implementation PHPhotoLibrary(MediaAnalysis)
- (NSString *)vcp_description {
    if ([self isSystemPhotoLibrary]) {
        return @"SPL";
    }
    if ([self wellKnownPhotoLibraryIdentifier] == 3) {
        return @"SyndPL";
    }
    return @"PL";
}
@end
#endif

void euenabler_override_country_code(RemoteCall *proc, rc_euenabler_callback_t callback) {
    callback(0.2);
    uint64_t mem = proc.trojanMem;
    proc[mem].string = @"/System/Library/PrivateFrameworks/MediaAnalysis.framework/MediaAnalysis";
    RemoteArbCall(proc, dlopen, mem, RTLD_GLOBAL);
    
    uint64_t cls1 = remote_getClass(proc, "ASCLockupBatchRequest");
    uint64_t cls2 = remote_getClass(proc, "ASCLockupRequest");
    uint64_t clsReturnPL = remote_getClass(proc, "PHPhotoLibrary");
    
    uint64_t selCountryCodeOverride = remote_sel(proc, "countryCodeOverride");
    uint64_t selFakeMethod1 = remote_sel(proc, "isSystemPhotoLibrary");
    uint64_t selFakeMethod2 = remote_sel(proc, "wellKnownPhotoLibraryIdentifier");
    uint64_t selReturnNil = remote_sel(proc, "platformOverride");
    uint64_t selReturnPL = remote_sel(proc, "vcp_description");
    callback(0.4);
    
    // Add fake isSystemPhotoLibrary and wellKnownPhotoLibraryIdentifier methods that return 0, so that vcp_description will return "PL"
    uint64_t methodReturnNil = RemoteArbCall(proc, class_getInstanceMethod, cls1, selReturnNil);
    uint64_t returnNilImp = RemoteArbCall(proc, method_getImplementation, methodReturnNil);
    uint64_t fakeMethodEncoding = RemoteArbCall(proc, method_getTypeEncoding, methodReturnNil);
    RemoteArbCall(proc, class_addMethod, cls1, selFakeMethod1, (uint64_t)returnNilImp, fakeMethodEncoding);
    RemoteArbCall(proc, class_addMethod, cls1, selFakeMethod2, (uint64_t)returnNilImp, fakeMethodEncoding);
    RemoteArbCall(proc, class_addMethod, cls2, selFakeMethod1, (uint64_t)returnNilImp, fakeMethodEncoding);
    RemoteArbCall(proc, class_addMethod, cls2, selFakeMethod2, (uint64_t)returnNilImp, fakeMethodEncoding);
    callback(0.6);
    
    // Swizzle countryCodeOverride -> vcp_description
    uint64_t methodReturnPL = RemoteArbCall(proc, class_getInstanceMethod, clsReturnPL, selReturnPL);
    uint64_t method1 = RemoteArbCall(proc, class_getInstanceMethod, cls1, selCountryCodeOverride);
    uint64_t method2 = RemoteArbCall(proc, class_getInstanceMethod, cls2, selCountryCodeOverride);
    uint64_t returnPLImp = RemoteArbCall(proc, method_getImplementation, methodReturnPL);
    RemoteArbCall(proc, method_setImplementation, method1, (uint64_t)returnPLImp);
    RemoteArbCall(proc, method_setImplementation, method2, (uint64_t)returnPLImp);
    callback(0.8);
    
    // Swizzle some methods in LSBundleRecord to bypass "Not bypassing eligibility for com.apple.mobilesafari:personal (isProfileValidated: false isUPPValidated:false isBeta:false"
    uint64_t clsLSBundleRecord = remote_getClass(proc, "LSBundleRecord");
    if (clsLSBundleRecord) {
        uint64_t selIsProfileValidated = remote_sel(proc, "isProfileValidated");
        uint64_t selReturn1 = remote_sel(proc, "supportsSecureCoding");
        // uint64_t selIsUPPValidated = remote_sel(proc, "isUPPValidated");
        // uint64_t selIsBeta = remote_sel(proc, "isBeta");
        uint64_t methodProfile = RemoteArbCall(proc, class_getInstanceMethod, clsLSBundleRecord, selIsProfileValidated);
        uint64_t methodReturn1 = RemoteArbCall(proc, class_getClassMethod, clsLSBundleRecord, selReturn1);
        //uint64_t return0Imp = (uint64_t)RemoteArbCall(proc, method_getImplementation, methodProfile);
        uint64_t return1Imp = (uint64_t)RemoteArbCall(proc, method_getImplementation, methodReturn1);
        RemoteArbCall(proc, method_setImplementation, methodProfile, return1Imp);
    }
    callback(1.0);
}

bool patch_homescreen_grid(RemoteCall *proc, int cols, int rows) {
    if (!proc) return false;
    
    uint64_t selShared      = remote_sel(proc, "sharedInstance");
    uint64_t selIconMgr     = remote_sel(proc, "iconManager");
    uint64_t selProvider    = remote_sel(proc, "listLayoutProvider");
    uint64_t selLayout      = remote_sel(proc, "layoutForIconLocation:");
    uint64_t selLayoutCfg   = remote_sel(proc, "layoutConfiguration");
    uint64_t selSetCols     = remote_sel(proc, "setNumberOfPortraitColumns:");
    uint64_t selSetRows     = remote_sel(proc, "setNumberOfPortraitRows:");
    uint64_t selSetLandCols = remote_sel(proc, "setNumberOfLandscapeColumns:");
    uint64_t selSetLandRows = remote_sel(proc, "setNumberOfLandscapeRows:");
    uint64_t selRootFolder  = remote_sel(proc, "rootFolderController");
    uint64_t selViewCount   = remote_sel(proc, "iconListViewCount");
    uint64_t selViewAtIndex = remote_sel(proc, "iconListViewAtIndex:");
    uint64_t selDockLV      = remote_sel(proc, "dockListView");
    uint64_t selSetAutoFit  = remote_sel(proc, "setAutomaticallyAdjustsLayoutMetricsToFit:");
    uint64_t selGridGet     = remote_sel(proc, "gridSize");
    uint64_t selGridSet     = remote_sel(proc, "setGridSize:");
    uint64_t selModel       = remote_sel(proc, "model");
    uint64_t selModel2      = remote_sel(proc, "iconListModel");
    
    uint64_t cls = remote_getClass(proc, "SBIconController");
    if (!cls) return false;
    uint64_t ctrl = remote_msg(proc, cls, selShared, 0, 0, 0, 0);
    if (!ctrl) return false;
    uint64_t mgr = remote_msg(proc, ctrl, selIconMgr, 0, 0, 0, 0);
    if (!mgr) return false;
    
    uint64_t provider = remote_msg(proc, mgr, selProvider, 0, 0, 0, 0);
    if (provider) {
        uint64_t locStr = remote_NSString(proc, "SBIconLocationRoot");
        if (locStr) {
            uint64_t layout = remote_msg(proc, provider, selLayout, locStr, 0, 0, 0);
            if (layout) {
                uint64_t cfg = remote_msg(proc, layout, selLayoutCfg, 0, 0, 0, 0);
                if (cfg) {
                    remote_msg(proc, cfg, selSetCols,     (uint64_t)cols, 0, 0, 0);
                    remote_msg(proc, cfg, selSetRows,     (uint64_t)rows, 0, 0, 0);
                    remote_msg(proc, cfg, selSetLandCols, (uint64_t)rows, 0, 0, 0);
                    remote_msg(proc, cfg, selSetLandRows, (uint64_t)cols, 0, 0, 0);
                    printf("(rc) layout config patched\n");
                }
            }
        }
    }
    
    uint64_t rootFolder = remote_msg(proc, mgr, selRootFolder, 0, 0, 0, 0);
    if (!rootFolder) return false;
    
    uint64_t newGrid = (((uint64_t)rows & 0xFFFF) << 16) | ((uint64_t)cols & 0xFFFF);
    
    uint64_t viewCount = remote_msg(proc, rootFolder, selViewCount, 0, 0, 0, 0);
    if (viewCount > 64) viewCount = 64;
    
    for (uint64_t i = 0; i < viewCount; i++) {
        uint64_t lv = remote_msg(proc, rootFolder, selViewAtIndex, i, 0, 0, 0);
        if (!lv) continue;
        
        remote_msg(proc, lv, selSetAutoFit, 0, 0, 0, 0);
        
        uint64_t pageModel = remote_msg(proc, lv, selModel, 0, 0, 0, 0);
        if (!pageModel) pageModel = remote_msg(proc, lv, selModel2, 0, 0, 0, 0);
        if (pageModel) {
            uint64_t oldGrid = remote_msg(proc, pageModel, selGridGet, 0, 0, 0, 0) & 0xFFFFFFFF;
            remote_msg(proc, pageModel, selGridSet, newGrid, 0, 0, 0);
            printf("(rc) page %llu model gridSize 0x%llx -> 0x%llx\n", i, oldGrid, newGrid);
        }
    }
    
    uint64_t dockLV = remote_msg(proc, mgr, selDockLV, 0, 0, 0, 0);
    if (dockLV) {
        remote_msg(proc, dockLV, selSetAutoFit, 0, 0, 0, 0);
        uint64_t dockModel = remote_msg(proc, dockLV, selModel, 0, 0, 0, 0);
        if (!dockModel) dockModel = remote_msg(proc, dockLV, selModel2, 0, 0, 0, 0);
        if (dockModel) {
            uint64_t oldGrid = remote_msg(proc, dockModel, selGridGet, 0, 0, 0, 0) & 0xFFFFFFFF;
            remote_msg(proc, dockModel, selGridSet, newGrid, 0, 0, 0);
            printf("(rc) dock model gridSize 0x%llx -> 0x%llx\n", oldGrid, newGrid);
        }
    }
    
    printf("(rc) patch_homescreen_grid done\n");
    return true;
}

void youtube_tweak(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) youtube_tweak skipped: no remote session\n");
        return;
    }
    printf("starting YouTube tweaks...\n");
    
    uint64_t nsCls = remote_getClass(proc, "NSObject");
    uint64_t selAllows = remote_sel(proc, "allowsWeakReference");
    uint64_t nsMethod = RemoteArbCall(proc, class_getInstanceMethod, nsCls, selAllows, 0, 0, 0, 0);
    uint64_t retYesImp = RemoteArbCall(proc, method_getImplementation, nsMethod, 0, 0, 0, 0);
    printf("return-YES IMP = 0x%llx\n", retYesImp);
    
    if (!retYesImp) {
        printf("failed to obtain return-YES IMP\n");
        return;
    }
    
    uint64_t adCls = remote_getClass(proc, "YTAdsInnerTubeContextDecorator");
    if (adCls) {
        uint64_t selDecorate = remote_sel(proc, "decorateContext:");
        uint64_t adMethod = RemoteArbCall(proc, class_getInstanceMethod, adCls, selDecorate, 0, 0, 0, 0);
        if (adMethod) {
            RemoteArbCall(proc, method_setImplementation, adMethod, retYesImp, 0, 0, 0, 0);
            printf("hooked YTAdsInnerTubeContextDecorator.decorateContext: -> no-op\n");
        } else {
            printf("decorateContext: method not found\n");
        }
    } else {
        printf("YTAdsInnerTubeContextDecorator class not found\n");
    }
    
    uint64_t selBG = remote_sel(proc, "isPlayableInBackground");
    const char *bgClasses[] = {
        "YTIPlayerResponse",
        "YTSingleVideo",
        "YTPlaybackData",
        "YTIPlayabilityStatus",
    };
    
    for (int i = 0; i < 4; i++) {
        uint64_t cls = remote_getClass(proc, bgClasses[i]);
        if (!cls) {
            printf("%s class not found\n", bgClasses[i]);
            continue;
        }
        uint64_t method = RemoteArbCall(proc, class_getInstanceMethod, cls, selBG, 0, 0, 0, 0);
        if (method) {
            RemoteArbCall(proc, method_setImplementation, method, retYesImp, 0, 0, 0, 0);
            printf("hooked %s.isPlayableInBackground -> YES\n", bgClasses[i]);
        } else {
            printf("%s: isPlayableInBackground not found\n", bgClasses[i]);
        }
    }
    
    printf("Done\n");
}
