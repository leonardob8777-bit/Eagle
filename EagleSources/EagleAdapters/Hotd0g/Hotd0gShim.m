/*
 * Derived from hotd0g by Simon Münch (lostfnm), commit
 * 74196365492f8c1132587869b60984aa7f8ab978.
 * Copyright (C) 2026 Simon Münch.
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 * See EagleSources/licenses/LICENSE_hotd0g_GPL3.txt.
 * Eagle adaptation: explicit user-selected carrier, targeted LocalStorage inode
 * grants, bounded resolution and no path/token logging.
 */
#import "Hotd0gShim.h"
#import <dlfcn.h>
#import <fcntl.h>
#import <libkern/OSByteOrder.h>
#import <objc/message.h>
#import <sys/fsgetpath.h>
#import <sys/mount.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

extern int64_t sandbox_extension_consume(const char *token);
extern int sandbox_extension_release(int64_t handle);

@class FPSandboxingURLWrapper;
@protocol HDVoiceShortcuts <NSObject>
- (void)resolveBookmarkData:(NSData *)data
                 completion:(void (^)(FPSandboxingURLWrapper *wrapper, NSData *bookmark, NSError *error))completion;
@end

static NSData *gCarrier = nil;
static NSMutableDictionary<NSString *, NSNumber *> *gGrants = nil;
static NSMutableDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *gInodeCache = nil;
void hd_set_carrier(NSData *bookmark) {
    if ([gCarrier isEqualToData:bookmark] || (!gCarrier && !bookmark)) return;
    for (NSNumber *handle in gGrants.allValues)
        sandbox_extension_release(handle.longLongValue);
    [gGrants removeAllObjects];
    [gInodeCache removeAllObjects];
    gCarrier = [bookmark copy];
}

static uint32_t BMRead32(NSData *d, NSUInteger off, BOOL *ok) {
    if (off + 4 > d.length) { *ok = NO; return 0; }
    uint32_t v = 0;
    [d getBytes:&v range:NSMakeRange(off, 4)];
    return OSSwapLittleToHostInt32(v);
}

#pragma mark - bookmark record lookup

/// Record offset for a TOC key, or UINT32_MAX. Walks the whole TOC chain.
static uint32_t BMKeyOffset(NSData *bm, NSUInteger hdr, uint32_t key) {
    BOOL ok = YES;
    uint32_t tocOff = BMRead32(bm, hdr, &ok);
    int guard = 0;
    while (tocOff && ok && guard++ < 8) {
        NSUInteger t = hdr + tocOff;
        uint32_t next  = BMRead32(bm, t + 12, &ok);
        uint32_t count = BMRead32(bm, t + 16, &ok);
        if (!ok || count > 256) break;
        for (uint32_t i = 0; i < count; i++) {
            NSUInteger e = t + 20 + i * 12;
            uint32_t k = BMRead32(bm, e, &ok);
            uint32_t o = BMRead32(bm, e + 4, &ok);
            if (!ok) break;
            if (k == key) return o;
        }
        tocOff = next;
    }
    return UINT32_MAX;
}

#pragma mark - bookmark serializer

/// Re-serializes a bookmark, preserving its header and TOC chain. Array records (0x0601)
/// hold child offsets, so children are emitted first and the offsets rewritten.
static uint32_t BMEmit(NSData *src, NSUInteger hdr, uint32_t oldOff,
                       NSMutableData *body, NSMutableDictionary *memo,
                       uint32_t leafOldOff, NSData *leafReplacement,
                       uint32_t leafType, NSUInteger depth,
                       NSMutableSet<NSNumber *> *visiting, BOOL *bad);

/// Appends one record and returns its new offset (relative to hdr).
static uint32_t BMAppend(NSMutableData *body, uint32_t type, const void *data, uint32_t len) {
    if (len > 256 * 1024 - 16 || body.length > 256 * 1024 - len - 16)
        return UINT32_MAX;
    while (body.length % 4) { uint8_t z = 0; [body appendBytes:&z length:1]; }
    uint32_t off = (uint32_t)body.length;
    uint32_t l = OSSwapHostToLittleInt32(len), t = OSSwapHostToLittleInt32(type);
    [body appendBytes:&l length:4];
    [body appendBytes:&t length:4];
    if (len) [body appendBytes:data length:len];
    while (body.length % 4) { uint8_t z = 0; [body appendBytes:&z length:1]; }
    return off;
}

static uint32_t BMEmit(NSData *src, NSUInteger hdr, uint32_t oldOff,
                       NSMutableData *body, NSMutableDictionary *memo,
                       uint32_t leafOldOff, NSData *leafReplacement,
                       uint32_t leafType, NSUInteger depth,
                       NSMutableSet<NSNumber *> *visiting, BOOL *bad) {
    if (*bad || depth > 32 || [visiting containsObject:@(oldOff)]) {
        *bad = YES;
        return 0;
    }
    // The leaf is emitted fresh, at its new length, and must not be memoised
    // against the old offset in case the same string record is shared.
    if (oldOff == leafOldOff && leafReplacement) {
        uint32_t emitted = BMAppend(body, leafType, leafReplacement.bytes,
                                    (uint32_t)leafReplacement.length);
        if (emitted == UINT32_MAX) *bad = YES;
        return emitted;
    }
    NSNumber *seen = memo[@(oldOff)];
    if (seen) return seen.unsignedIntValue;

    BOOL ok = YES;
    NSUInteger base = hdr + oldOff;
    uint32_t len  = BMRead32(src, base, &ok);
    uint32_t type = BMRead32(src, base + 4, &ok);
    if (!ok || base + 8 + len > src.length) { *bad = YES; return 0; }
    [visiting addObject:@(oldOff)];

    uint32_t newOff;
    if (type == 0x0601) {
        NSMutableArray *children = [NSMutableArray array];
        for (uint32_t i = 0; i + 4 <= len; i += 4) {
            uint32_t c = BMRead32(src, base + 8 + i, &ok);
            if (!ok) { *bad = YES; return 0; }
            [children addObject:@(BMEmit(src, hdr, c, body, memo, leafOldOff, leafReplacement,
                                        leafType, depth + 1, visiting, bad))];
            if (*bad) return 0;
        }
        NSMutableData *offs = [NSMutableData data];
        for (NSNumber *n in children) {
            uint32_t v = OSSwapHostToLittleInt32(n.unsignedIntValue);
            [offs appendBytes:&v length:4];
        }
        newOff = BMAppend(body, 0x0601, offs.bytes, (uint32_t)offs.length);
    } else {
        newOff = BMAppend(body, type, (const uint8_t *)src.bytes + base + 8, len);
    }
    if (newOff == UINT32_MAX) { *bad = YES; return 0; }
    memo[@(oldOff)] = @(newOff);
    [visiting removeObject:@(oldOff)];
    return newOff;
}

#pragma mark - the FileProvider item identifier (bookmark key 0x2070)

/// Raw bytes of the record a TOC key points at, with its type. Nil when the key is absent.
static NSData *BMRecordFor(NSData *bm, uint32_t key, uint32_t *outType) {
    BOOL ok = YES;
    uint32_t hdr = BMRead32(bm, 12, &ok);
    if (!ok) return nil;
    uint32_t off = BMKeyOffset(bm, hdr, key);
    if (off == UINT32_MAX) return nil;
    NSUInteger base = hdr + off;
    uint32_t len  = BMRead32(bm, base, &ok);
    uint32_t type = BMRead32(bm, base + 4, &ok);
    if (!ok || base + 8 + len > bm.length) return nil;
    if (outType) *outType = type;
    return [bm subdataWithRange:NSMakeRange(base + 8, len)];
}

/// Full rebuild replacing ONE TOC key's record wholesale (any length/type), or dropping it.

static NSData *RebuildWithKey(NSData *src, uint32_t key, NSData *newRec,
                              uint32_t newType, BOOL drop, NSString **err) {
    BOOL ok = YES;
    uint32_t hdr = BMRead32(src, 12, &ok);
    if (!ok || hdr < 16 || hdr > src.length) { if (err) *err = @"bad header"; return nil; }
    uint32_t targetOff = BMKeyOffset(src, hdr, key);
    if (targetOff == UINT32_MAX) {
        if (err) *err = [NSString stringWithFormat:@"key 0x%04x absent", key];
        return nil;
    }

    NSMutableArray *tocIDs = [NSMutableArray array], *tocEntries = [NSMutableArray array];
    uint32_t tocOff = BMRead32(src, hdr, &ok);
    int guard = 0;
    while (tocOff && ok && guard++ < 8) {
        NSUInteger t = hdr + tocOff;
        uint32_t tid = BMRead32(src, t + 8, &ok), next = BMRead32(src, t + 12, &ok);
        uint32_t count = BMRead32(src, t + 16, &ok);
        if (!ok || count > 256) { if (err) *err = @"bad TOC"; return nil; }
        NSMutableArray *ents = [NSMutableArray array];
        for (uint32_t i = 0; i < count; i++) {
            NSUInteger e = t + 20 + i * 12;
            uint32_t k = BMRead32(src, e, &ok), o = BMRead32(src, e + 4, &ok);
            if (!ok) { if (err) *err = @"bad TOC entry"; return nil; }
            if (drop && k == key) continue;
            [ents addObject:@[@(k), @(o)]];
        }
        [tocIDs addObject:@(tid)];
        [tocEntries addObject:ents];
        tocOff = next;
    }
    if (!tocIDs.count) { if (err) *err = @"no TOC"; return nil; }
    if (tocOff || !ok) { if (err) *err = @"TOC chain limit"; return nil; }

    NSMutableData *body = [NSMutableData data];
    uint32_t zero = 0;
    [body appendBytes:&zero length:4];
    NSMutableDictionary *memo = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *visiting = [NSMutableSet set];
    BOOL bad = NO;
    NSMutableArray *newEntries = [NSMutableArray array];
    for (NSArray *ents in tocEntries) {
        NSMutableArray *ne = [NSMutableArray array];
        for (NSArray *kv in ents) {
            uint32_t k = [kv[0] unsignedIntValue], o = [kv[1] unsignedIntValue];
            uint32_t n = BMEmit(src, hdr, o, body, memo,
                                newRec ? targetOff : UINT32_MAX, newRec, newType,
                                0, visiting, &bad);
            if (bad) { if (err) *err = @"record walk failed"; return nil; }
            [ne addObject:@[@(k), @(n)]];
        }
        [newEntries addObject:ne];
    }

    NSMutableArray *tocOffsets = [NSMutableArray array];
    for (NSUInteger i = 0; i < newEntries.count; i++) {
        while (body.length % 4) { uint8_t z = 0; [body appendBytes:&z length:1]; }
        [tocOffsets addObject:@(body.length)];
        NSArray *ne = newEntries[i];
        uint32_t count = (uint32_t)ne.count, size = 20 + count * 12 - 8;
        uint32_t magic = 0xfffffffe, tid = [tocIDs[i] unsignedIntValue], next = 0, v;
        v = OSSwapHostToLittleInt32(size);  [body appendBytes:&v length:4];
        v = OSSwapHostToLittleInt32(magic); [body appendBytes:&v length:4];
        v = OSSwapHostToLittleInt32(tid);   [body appendBytes:&v length:4];
        v = OSSwapHostToLittleInt32(next);  [body appendBytes:&v length:4];
        v = OSSwapHostToLittleInt32(count); [body appendBytes:&v length:4];
        for (NSArray *kv in ne) {
            v = OSSwapHostToLittleInt32([kv[0] unsignedIntValue]); [body appendBytes:&v length:4];
            v = OSSwapHostToLittleInt32([kv[1] unsignedIntValue]); [body appendBytes:&v length:4];
            v = 0; [body appendBytes:&v length:4];
        }
    }
    for (NSUInteger i = 0; i + 1 < tocOffsets.count; i++) {
        uint32_t nextOff = OSSwapHostToLittleInt32([tocOffsets[i + 1] unsignedIntValue]);
        [body replaceBytesInRange:NSMakeRange([tocOffsets[i] unsignedIntValue] + 12, 4)
                        withBytes:&nextOff length:4];
    }
    uint32_t firstTOC = OSSwapHostToLittleInt32([tocOffsets[0] unsignedIntValue]);
    [body replaceBytesInRange:NSMakeRange(0, 4) withBytes:&firstTOC length:4];

    NSMutableData *outBM = [NSMutableData dataWithBytes:src.bytes length:hdr];
    [outBM appendData:body];
    uint32_t total = OSSwapHostToLittleInt32((uint32_t)outBM.length);
    [outBM replaceBytesInRange:NSMakeRange(4, 4) withBytes:&total length:4];
    return outBM;
}

NSDictionary<NSString *, id> *hd_carrier_status_for_bookmark(NSData *bookmark) {
    NSData *record = bookmark.length ? BMRecordFor(bookmark, 0x2070, NULL) : nil;
    NSString *fpid = record ? [[NSString alloc] initWithData:record encoding:NSUTF8StringEncoding] : nil;
    return @{ @"set": @(bookmark.length > 0),
              @"hasFpid": @(fpid.length > 0),
              @"fpid": fpid ?: @"" };
}
NSDictionary<NSString *, id> *hd_signing_info(void) {
    // Read the running signature, rather than the build-time project settings.
    static void *security = NULL;
    static dispatch_once_t securityOnce;
    dispatch_once(&securityOnce, ^{
        security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    });
    CFTypeRef (*createTask)(CFAllocatorRef) =
        security ? (CFTypeRef (*)(CFAllocatorRef))dlsym(security, "SecTaskCreateFromSelf") : NULL;
    CFTypeRef (*entitlement)(CFTypeRef, CFStringRef, CFTypeRef *) =
        security ? (CFTypeRef (*)(CFTypeRef, CFStringRef, CFTypeRef *))
            dlsym(security, "SecTaskCopyValueForEntitlement") : NULL;
    NSString *appID = @"";
    NSString *siri = @"unknown";
    if (createTask && entitlement) {
        CFTypeRef task = createTask(kCFAllocatorDefault);
        if (task) {
            CFTypeRef value = entitlement(task, CFSTR("application-identifier"), NULL);
            if (value) {
                if ([(__bridge id)value isKindOfClass:NSString.class])
                    appID = [(__bridge NSString *)value copy];
                CFRelease(value);
            }
            CFTypeRef siriValue = entitlement(task, CFSTR("com.apple.developer.siri"), NULL);
            if (siriValue) {
                siri = [(__bridge id)siriValue respondsToSelector:@selector(boolValue)] &&
                    [(__bridge id)siriValue boolValue] ? @"present" : @"absent";
                CFRelease(siriValue);
            } else {
                siri = @"absent";
            }
            CFRelease(task);
        }
    }
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: @"";
    BOOL mismatch = appID.length && bundle.length &&
        ![appID hasSuffix:[@"." stringByAppendingString:bundle]];
    NSString *profile = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"];
    struct stat info;
    BOOL profilePresent = stat(profile.fileSystemRepresentation, &info) == 0 && S_ISREG(info.st_mode);
    return @{ @"applicationIdentifier": appID,
              @"siriEntitlement": siri,
              @"bundleMismatch": @(mismatch),
              @"profilePresent": @(profilePresent) };
}

static BOOL hdValidTarget(NSString *path) {
    NSString *root = @"/private/var/mobile/Library";
    if (![path hasPrefix:[root stringByAppendingString:@"/"]]) return NO;
    if (path.length > 1024 || [path containsString:@"//"]) return NO;
    for (NSString *part in [path componentsSeparatedByString:@"/"])
        if ([part isEqualToString:@"."] || [part isEqualToString:@".."] || part.length > 255) return NO;
    NSString *caches = [root stringByAppendingString:@"/Caches"];
    if ([path isEqualToString:caches]) return YES;
    NSString *telephonyPrefix = [caches stringByAppendingString:@"/TelephonyUI-"];
    if ([path hasPrefix:telephonyPrefix]) {
        NSArray<NSString *> *parts = [[path substringFromIndex:telephonyPrefix.length]
            componentsSeparatedByString:@"/"];
        NSString *version = parts.firstObject;
        if (parts.count > 7 || !version.length || version.length > 52 ||
            [version hasPrefix:@"0"]) return NO;
        NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
        if ([version rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound) return NO;
        if (version.length == 1 && [version characterAtIndex:0] < '8') return NO;
        for (NSString *part in parts) if (!part.length || part.length > 64) return NO;
        return YES;
    }
    NSArray<NSString *> *cardRoots = @[
        [root stringByAppendingString:@"/Passes/Cards"],
        [root stringByAppendingString:@"/Passes/Passes/Cards"]
    ];
    for (NSString *cards in cardRoots)
        if ([path isEqualToString:cards] ||
            [path hasPrefix:[cards stringByAppendingString:@"/"]]) return YES;
    return NO;
}

static NSDictionary<NSString *, id> *hdError(NSString *stage, int code) {
    return @{ @"ok": @NO, @"stage": stage, @"errnoValue": @(code) };
}

#if !EAGLE_HOTD0G_NATIVE_TEST
typedef long (*HDInodePathResolver)(char *, size_t, fsid_t, uint64_t);
#endif

static long hdFsGetPath(char *buffer, size_t length, fsid_t volume, uint64_t inode) {
    return fsgetpath(buffer, length, &volume, inode);
}

static double hdMonotonicSeconds(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return -1;
    return (double)now.tv_sec + (double)now.tv_nsec / 1000000000.0;
}

/// Inspect one path at a time and retain only the matching inode. The loop
/// never stores or logs names encountered on the volume.
static uint64_t hdScanExactInode(const char *target, fsid_t volume,
                                HDInodePathResolver resolver,
                                uint64_t maximumInodes, double maximumSeconds) {
    if (!target || !resolver || maximumInodes == 0 || maximumSeconds <= 0) return 0;
    double start = hdMonotonicSeconds();
    if (start < 0) return 0;
    const char *varAlias = strncmp(target, "/private/var/", 13) == 0 ? target + 8 : NULL;
    char buffer[PATH_MAX];
    for (uint64_t inode = 1; inode <= maximumInodes; inode++) {
        if ((inode & 1023) == 1) {
            double now = hdMonotonicSeconds();
            if (now < 0 || now - start >= maximumSeconds) break;
        }
        buffer[0] = '\0';
        long length = resolver(buffer, sizeof(buffer), volume, inode);
        if (length <= 0 || length >= (long)sizeof(buffer)) continue;
        buffer[length] = '\0';
        if (strcmp(buffer, target) == 0 ||
            (varAlias && strcmp(buffer, varAlias) == 0)) return inode;
    }
    return 0;
}

#if EAGLE_HOTD0G_NATIVE_TEST
uint64_t hd_test_scan_inode(const char *target, HDInodePathResolver resolver,
                            uint64_t maximumInodes) {
    fsid_t volume = {0};
    return hdScanExactInode(target, volume, resolver, maximumInodes, 10);
}
#endif

/// Only the two feature-entry directories may trigger a bounded inode search.
/// A failed search is cached for 30 seconds, so an explicit user retry can
/// eventually run again without repeatedly burning battery on every view load.
static uint64_t hdTargetInode(NSString *path) {
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) == 0) {
        if (!S_ISDIR(info.st_mode) || info.st_ino == 0) return 0;
        if (!gInodeCache) gInodeCache = [NSMutableDictionary dictionary];
        gInodeCache[path] = @{ @"inode": @((unsigned long long)info.st_ino), @"retry": @0 };
        return info.st_ino;
    }
    BOOL mayScan = [path isEqualToString:@"/private/var/mobile/Library/Caches"] ||
        [path isEqualToString:@"/private/var/mobile/Library/Passes/Cards"];
    if (!mayScan) return 0;
    double now = hdMonotonicSeconds();
    if (now < 0) return 0;
    NSDictionary<NSString *, NSNumber *> *cached = gInodeCache[path];
    uint64_t cachedInode = cached[@"inode"].unsignedLongLongValue;
    if (cachedInode) return cachedInode;
    if (cached && now < cached[@"retry"].doubleValue) return 0;
    struct statfs volume;
    uint64_t found = 0;
    if (statfs("/private/var/mobile", &volume) == 0) {
        found = hdScanExactInode(path.fileSystemRepresentation, volume.f_fsid,
                                 hdFsGetPath, 1200000, 10);
    }
    if (!gInodeCache) gInodeCache = [NSMutableDictionary dictionary];
    gInodeCache[path] = @{ @"inode": @(found),
                           @"retry": @(found ? 0 : hdMonotonicSeconds() + 30) };
    return found;
}

NSDictionary<NSString *, id> *hd_grant_path(NSString *path) {
    // Swift restricts this further to the Card and Passcode directories.
    if (!hdValidTarget(path)) return hdError(@"path", EINVAL);
    NSData *carrier = gCarrier;
    if (!carrier.length || carrier.length > 128 * 1024) return hdError(@"carrier", EINVAL);
    NSNumber *existing = gGrants[path];
    if (existing) {
        int cachedFD = open(path.fileSystemRepresentation,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (cachedFD >= 0) { close(cachedFD); return @{ @"ok": @YES, @"stage": @"cached" }; }
        sandbox_extension_release(existing.longLongValue);
        [gGrants removeObjectForKey:path];
    }
    if (gGrants.count >= 1024) return hdError(@"grant-limit", ENOSPC);
    uint64_t inode = hdTargetInode(path);
    if (!inode) return hdError(@"no-inode", ENOENT);
    NSData *record = BMRecordFor(carrier, 0x2070, NULL);
    NSString *identifier = record ? [[NSString alloc] initWithData:record encoding:NSUTF8StringEncoding] : nil;
    NSArray<NSString *> *pieces = [identifier componentsSeparatedByString:@"/"];
    if (pieces.count < 4 || ![pieces[0] isEqualToString:@"fp:"] || ![pieces[2] isEqualToString:@"com.apple.FileProvider.LocalStorage"] || ![pieces[1] length])
        return hdError(@"carrier-fpid", EINVAL);

    // hotd0g's LocalStorage fid route reaches Library through the target's
    // inode. Entry-point fallback searches only for the exact allowed root;
    // no all-path inode map or Library-ancestor grant is performed.
    NSString *item = [NSString stringWithFormat:@"fid=%llu",
        (unsigned long long)inode];
    NSString *fpid = [NSString stringWithFormat:
        @"fp:/%@/com.apple.FileProvider.LocalStorage//%@", pieces[1], item];
    NSString *rebuildError = nil;
    NSData *forged = RebuildWithKey(carrier, 0x2070,
        [fpid dataUsingEncoding:NSUTF8StringEncoding], 0x0101, NO, &rebuildError);
    if (!forged || forged.length > 256 * 1024) return hdError(@"bookmark", EINVAL);

    // One short-lived connection per grant avoids retaining a stale proxy after
    // interruption and does not initialize any service before explicit setup.
    static dispatch_once_t voiceShortcutsOnce;
    dispatch_once(&voiceShortcutsOnce, ^{
        dlopen("/System/Library/PrivateFrameworks/VoiceShortcuts.framework/VoiceShortcuts", RTLD_NOW);
    });
    Protocol *real = NSProtocolFromString(@"VCVoiceShortcutManagerXPCInterface");
    SEL initializer = NSSelectorFromString(@"initWithMachServiceName:options:");
    if (![NSXPCConnection instancesRespondToSelector:initializer])
        return hdError(@"connection-api", ENOTSUP);
    NSXPCConnection *(*openService)(id, SEL, NSString *, NSUInteger) =
        (NSXPCConnection *(*)(id, SEL, NSString *, NSUInteger))objc_msgSend;
    NSXPCConnection *connection = openService([NSXPCConnection alloc], initializer,
        @"com.apple.siri.VoiceShortcuts.xpc", 0);
    if (!connection) return hdError(@"connection", ENOTCONN);
    NSXPCInterface *iface = [NSXPCInterface interfaceWithProtocol:real ?: @protocol(HDVoiceShortcuts)];
    connection.remoteObjectInterface = iface;
    [connection resume];
    id<HDVoiceShortcuts> proxy = [connection remoteObjectProxyWithErrorHandler:^(NSError *error) {
        (void)error; // Never log private paths, identifiers or tokens.
    }];
    __block NSData *scope = nil;
    __block NSString *resolved = nil;
    dispatch_semaphore_t replied = dispatch_semaphore_create(0);
    [proxy resolveBookmarkData:forged completion:^(FPSandboxingURLWrapper *wrapper, NSData *returned, NSError *error) {
        (void)returned; (void)error;
        if (wrapper) {
            @try {
                id candidateScope = [(id)wrapper valueForKey:@"scope"];
                id candidateURL = [(id)wrapper valueForKey:@"url"];
                if ([candidateScope isKindOfClass:NSData.class]) scope = candidateScope;
                if ([candidateURL isKindOfClass:NSURL.class]) resolved = [candidateURL path];
            } @catch (NSException *ignored) { (void)ignored; }
        }
        dispatch_semaphore_signal(replied);
    }];
    BOOL timedOut = dispatch_semaphore_wait(replied, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC)) != 0;
    [connection invalidate];
    if (timedOut) return hdError(@"timeout", ETIMEDOUT);
    if (!scope.length || scope.length > 64 * 1024) return hdError(@"scope", EACCES);
    NSString *normalized = [resolved hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:resolved] : resolved;
    if (![[normalized stringByStandardizingPath] isEqualToString:path]) {
        [gInodeCache removeObjectForKey:path];
        return hdError(@"resolved-path", EACCES);
    }
    NSMutableData *nulTerminated = [scope mutableCopy];
    uint8_t zero = 0;
    [nulTerminated appendBytes:&zero length:1];
    int64_t handle = sandbox_extension_consume((const char *)nulTerminated.bytes);
    if (handle < 0) return hdError(@"consume", EACCES);
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        int code = errno;
        sandbox_extension_release(handle);
        return hdError(@"open", code);
    }
    close(fd);
    if (!gGrants) gGrants = [NSMutableDictionary dictionary];
    gGrants[path] = @(handle);
    return @{ @"ok": @YES, @"stage": @"done" };
}
