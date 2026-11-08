// The class-7 App Group lease and fsgetpath discovery are adapted from
// KAMUI by KAMUI contributors (MIT), commit 4023876e9578e9241363782c30ec665c1839f01d.
// See licenses/NOTICE_Kamui.md. No MobileGestalt, class-2, traversal or reset code.
#import "EagleKamuiBridge.h"
#import <dlfcn.h>
#import <sys/fsgetpath.h>
#import <sys/mount.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

static NSString * const EagleKamuiErrorDomain = @"EagleKamui";
static NSString * const PBRoot = @"/var/mobile/Containers/Data/Application";
static NSString * const PBStore = @"Library/Application Support/PRBPosterExtensionDataStore/61/Extensions";
static NSString * const ReceiptKey = @"eagle.kamui.wallpaperReceipts";

static NSError *EKError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:EagleKamuiErrorDomain code:code
                          userInfo:@{NSLocalizedDescriptionKey: message}];
}

typedef void *(*EKCreate)(void);
typedef void (*EKSetNumber)(void *, uint64_t);
typedef void (*EKSetObject)(void *, void *);
typedef void *(*EKGetOne)(void *);
typedef char *(*EKCopyToken)(void *);
typedef void (*EKFreeQuery)(void *);
typedef int64_t (*EKConsume)(const char *);
typedef int64_t (*EKRelease)(int64_t);
typedef void *(*EKXPCString)(const char *);
typedef void (*EKXPCRelease)(void *);

static NSRecursiveLock *EKLock(void) {
    static NSRecursiveLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSRecursiveLock new]; });
    return lock;
}

static NSString *EKGroupID(void) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (!security) return nil;
    CFTypeRef (*create)(CFAllocatorRef) = dlsym(security, "SecTaskCreateFromSelf");
    CFTypeRef (*copy)(CFTypeRef, CFStringRef, CFErrorRef *) = dlsym(security, "SecTaskCopyValueForEntitlement");
    if (!create || !copy) return nil;
    CFTypeRef task = create(kCFAllocatorDefault);
    if (!task) return nil;
    CFTypeRef groups = copy(task, CFSTR("com.apple.security.application-groups"), NULL);
    CFRelease(task);
    if (!groups) return nil;
    NSString *found = nil;
    if (CFGetTypeID(groups) == CFArrayGetTypeID()) {
        for (NSString *group in (__bridge NSArray *)groups) {
            if (![group isKindOfClass:NSString.class]) continue;
            if ([[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:group]) {
                found = group;
                break;
            }
        }
    }
    CFRelease(groups);
    return found;
}

static BOOL EKRestoreCaches(NSString *caches, NSString *backup, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    struct stat st;
    BOOL isLink = lstat(caches.fileSystemRepresentation, &st) == 0 && S_ISLNK(st.st_mode);
    if ([fm fileExistsAtPath:backup]) {
        if ([fm fileExistsAtPath:caches] && !isLink) {
            if (error) *error = EKError(2, @"App Group cache backup conflicts with a live directory");
            return NO;
        }
        if (isLink && unlink(caches.fileSystemRepresentation) != 0) {
            if (error) *error = EKError(3, @"Could not remove temporary App Group link");
            return NO;
        }
        if (![fm moveItemAtPath:backup toPath:caches error:error]) return NO;
    } else if (isLink) {
        // Never leave a link into PosterBoard after a crash.
        if (unlink(caches.fileSystemRepresentation) != 0) {
            if (error) *error = EKError(4, @"Could not remove stale App Group link");
            return NO;
        }
    }
    return YES;
}

static BOOL EKWithLease(NSString *target, BOOL (^operation)(NSString *, NSError **), NSError **error) {
    [EKLock() lock];
    @try {
        NSString *group = EKGroupID();
        NSURL *root = group ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group] : nil;
        if (!root) {
            if (error) *error = EKError(5, @"A signed App Group is required for Kamui access");
            return NO;
        }
        NSString *caches = [root.path stringByAppendingPathComponent:@"Library/Caches"];
        NSString *backup = [root.path stringByAppendingPathComponent:@"Library/Caches.eagle-kamui-original"];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (!EKRestoreCaches(caches, backup, error)) return NO;
        if (![fm fileExistsAtPath:caches]) {
            if (![fm createDirectoryAtPath:caches withIntermediateDirectories:YES attributes:nil error:error]) return NO;
        }
        if (![fm moveItemAtPath:caches toPath:backup error:error]) return NO;
        if (symlink(target.fileSystemRepresentation, caches.fileSystemRepresentation) != 0) {
            EKRestoreCaches(caches, backup, NULL);
            if (error) *error = EKError(6, @"Could not create temporary App Group link");
            return NO;
        }

        BOOL result = NO;
        int64_t handle = -1;
        void *library = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
        void *symbols = library ?: RTLD_DEFAULT;
        EKCreate create = dlsym(symbols, "container_query_create");
        EKSetNumber setClass = dlsym(symbols, "container_query_set_class");
        EKSetObject setGroups = dlsym(symbols, "container_query_set_group_identifiers");
        EKSetNumber setPart = dlsym(symbols, "container_query_operation_set_part");
        EKSetNumber setFlags = dlsym(symbols, "container_query_operation_set_flags");
        EKGetOne getOne = dlsym(symbols, "container_query_get_single_result");
        EKCopyToken copyToken = dlsym(symbols, "container_copy_sandbox_token");
        EKFreeQuery freeQuery = dlsym(symbols, "container_query_free");
        EKConsume consume = dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
        EKRelease release = dlsym(RTLD_DEFAULT, "sandbox_extension_release");
        EKXPCString xpcString = dlsym(RTLD_DEFAULT, "xpc_string_create");
        EKXPCRelease xpcRelease = dlsym(RTLD_DEFAULT, "xpc_release");
        if (create && setClass && setGroups && setPart && setFlags && getOne && copyToken && freeQuery && consume && release && xpcString && xpcRelease) {
            void *query = create();
            if (query) {
                void *identifier = xpcString(group.UTF8String);
                setClass(query, 7);
                setGroups(query, identifier);
                setPart(query, 3);
                setFlags(query, 0x8100000000ULL);
                xpcRelease(identifier);
                void *container = getOne(query);
                char *token = container ? copyToken(container) : NULL;
                if (token) {
                    handle = consume(token);
                    free(token);
                }
                freeQuery(query);
            }
        }
        NSError *restoreError = nil;
        @try {
            if (handle >= 0) {
                result = operation(caches, error);
            } else if (error) {
                *error = EKError(7, @"Kamui class-7 query returned no usable sandbox token");
            }
        } @catch (NSException *exception) {
            result = NO;
            if (error) *error = EKError(18, [NSString stringWithFormat:@"Kamui operation stopped: %@", exception.reason ?: exception.name]);
        } @finally {
            if (handle >= 0) release(handle);
            EKRestoreCaches(caches, backup, &restoreError);
        }
        if (restoreError) {
            if (error) *error = restoreError;
            return NO;
        }
        return result;
    } @finally { [EKLock() unlock]; }
}

static NSArray<NSString *> *EKCandidateContainers(void) {
    struct statfs volume;
    if (statfs(PBRoot.fileSystemRepresentation, &volume) != 0) return @[];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    char buffer[1200];
    const char *prefix = PBRoot.UTF8String;
    size_t prefixLength = strlen(prefix);
    for (uint64_t inode = 1; inode <= 400000; inode++) {
        if (fsgetpath(buffer, sizeof(buffer), &volume.f_fsid, inode) <= 0) continue;
        const char *path = buffer;
        if (strncmp(path, "/private/var/", 13) == 0) path += 8;
        if (strncmp(path, prefix, prefixLength) != 0 || path[prefixLength] != '/') continue;
        const char *leaf = path + prefixLength + 1;
        if (strchr(leaf, '/')) continue;
        NSString *identifier = [NSString stringWithUTF8String:leaf];
        if ([[NSUUID alloc] initWithUUIDString:identifier]) {
            [paths addObject:[NSString stringWithUTF8String:path]];
        }
    }
    return paths;
}

static NSString *EKPosterBoardContainer(NSError **error) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"eagle.kamui.posterBoardContainer"];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (saved.length) {
        [candidates addObject:saved];
    } else {
        [candidates addObjectsFromArray:EKCandidateContainers()];
    }
    for (NSString *candidate in candidates) {
        __block BOOL found = NO;
        EKWithLease(candidate, ^BOOL(NSString *link, NSError **localError) {
            NSString *store = [link stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
            NSString *metadata = [link stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
            NSDictionary *values = [NSDictionary dictionaryWithContentsOfFile:metadata];
            NSString *identifier = values[@"MCMMetadataIdentifier"];
            found = [NSFileManager.defaultManager fileExistsAtPath:store] &&
                (!identifier || [identifier isEqualToString:@"com.apple.PosterBoard"]);
            return found;
        }, NULL);
        if (found) {
            [NSUserDefaults.standardUserDefaults setObject:candidate forKey:@"eagle.kamui.posterBoardContainer"];
            return candidate;
        }
    }
    if (saved.length) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"eagle.kamui.posterBoardContainer"];
        return EKPosterBoardContainer(error);
    }
    if (error) *error = EKError(8, @"PosterBoard container was not found through Kamui");
    return nil;
}

static NSArray<NSString *> *EKProviders(void) {
    return @[@"com.apple.WallpaperKit.CollectionsPoster", @"com.apple.MercuryPoster",
             @"com.apple.PhotosUIPrivate.PhotosPosterProvider"];
}

static BOOL EKFilesEqual(NSString *source, NSString *copy) {
    int a = open(source.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    int b = open(copy.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (a < 0 || b < 0) {
        if (a >= 0) close(a);
        if (b >= 0) close(b);
        return NO;
    }
    struct stat sa, sb;
    BOOL same = fstat(a, &sa) == 0 && fstat(b, &sb) == 0 &&
        S_ISREG(sa.st_mode) && S_ISREG(sb.st_mode) && sa.st_size == sb.st_size;
    char original[65536], installed[65536];
    for (off_t offset = 0; same && offset < sa.st_size; ) {
        size_t amount = (size_t)MIN((off_t)sizeof(original), sa.st_size - offset);
        ssize_t readA = pread(a, original, amount, offset);
        ssize_t readB = pread(b, installed, amount, offset);
        same = readA > 0 && readA == readB && memcmp(original, installed, (size_t)readA) == 0;
        if (same) offset += readA;
    }
    close(a);
    close(b);
    return same;
}

@implementation EagleKamuiBridge

+ (BOOL)hasUsableAppGroup {
    return [NSProcessInfo.processInfo operatingSystemVersion].majorVersion == 27 && EKGroupID() != nil;
}

+ (NSDictionary<NSString *,id> *)accessWithError:(NSError **)error {
    if (![self hasUsableAppGroup]) {
        if (error) *error = EKError(9, @"Kamui experiment requires iOS 27 and a signed App Group");
        return nil;
    }
    NSString *container = EKPosterBoardContainer(error);
    if (!container) return nil;
    __block NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    BOOL ok = EKWithLease(container, ^BOOL(NSString *link, NSError **localError) {
        for (NSString *provider in EKProviders()) {
            NSString *path = [[link stringByAppendingPathComponent:PBStore]
                              stringByAppendingPathComponent:[provider stringByAppendingPathComponent:@"descriptors"]];
            NSArray *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:localError];
            if (!children) return NO;
            counts[provider] = @(children.count);
        }
        NSString *probe = [[[[link stringByAppendingPathComponent:PBStore]
                             stringByAppendingPathComponent:EKProviders().firstObject]
                            stringByAppendingPathComponent:@"descriptors"]
                           stringByAppendingPathComponent:[@".eagle-kamui-probe-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        int fd = open(probe.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
        if (fd < 0) {
            if (localError) *localError = EKError(16, [NSString stringWithFormat:@"PosterBoard write probe failed (%d)", errno]);
            return NO;
        }
        BOOL wrote = write(fd, "ok", 2) == 2;
        close(fd);
        BOOL removed = unlink(probe.fileSystemRepresentation) == 0;
        if (!wrote || !removed) {
            if (localError) *localError = EKError(17, @"PosterBoard write probe could not be completed and removed");
            return NO;
        }
        return YES;
    }, error);
    return ok ? @{ @"container": container, @"descriptorCounts": counts } : nil;
}

+ (NSString *)installDescriptor:(NSURL *)descriptor provider:(NSString *)provider error:(NSError **)error {
    if (![EKProviders() containsObject:provider]) {
        if (error) *error = EKError(10, @"Unknown PosterBoard provider");
        return nil;
    }
    if (![self accessWithError:error]) return nil;
    NSString *container = EKPosterBoardContainer(error);
    if (!container) return nil;
    NSString *name = NSUUID.UUID.UUIDString;
    NSString *relative = [[PBStore stringByAppendingPathComponent:provider]
                          stringByAppendingPathComponent:[@"descriptors" stringByAppendingPathComponent:name]];
    NSString *destination = [container stringByAppendingPathComponent:relative];
    // Journal before the write, so an interrupted copy can still be removed by exact path.
    NSMutableArray *receipts = [[NSUserDefaults.standardUserDefaults arrayForKey:ReceiptKey] mutableCopy] ?: [NSMutableArray array];
    [receipts addObject:destination];
    [NSUserDefaults.standardUserDefaults setObject:receipts forKey:ReceiptKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    __block BOOL created = NO;
    BOOL ok = EKWithLease(container, ^BOOL(NSString *link, NSError **localError) {
        NSString *parent = [[link stringByAppendingPathComponent:relative] stringByDeletingLastPathComponent];
        if (![NSFileManager.defaultManager fileExistsAtPath:parent]) {
            if (localError) *localError = EKError(11, @"PosterBoard descriptor folder is absent");
            return NO;
        }
        NSString *target = [parent stringByAppendingPathComponent:name];
        if (![NSFileManager.defaultManager copyItemAtPath:descriptor.path toPath:target error:localError]) return NO;
        created = YES;
        NSDirectoryEnumerator *source = [NSFileManager.defaultManager enumeratorAtPath:descriptor.path];
        NSUInteger files = 0;
        for (NSString *child in source) {
            NSString *from = [descriptor.path stringByAppendingPathComponent:child];
            NSString *to = [target stringByAppendingPathComponent:child];
            BOOL directory = NO;
            if ([NSFileManager.defaultManager fileExistsAtPath:from isDirectory:&directory] && !directory) {
                if (!EKFilesEqual(from, to)) {
                    if (localError) *localError = EKError(12, @"PosterBoard readback differed from source");
                    [NSFileManager.defaultManager removeItemAtPath:target error:nil];
                    created = NO;
                    return NO;
                }
                files++;
            }
        }
        if (files < 4) {
            if (localError) *localError = EKError(13, @"Descriptor has too few files");
            [NSFileManager.defaultManager removeItemAtPath:target error:nil];
            created = NO;
            return NO;
        }
        return YES;
    }, error);
    if (!ok || !created) return nil;
    return destination;
}

+ (NSString *)latestInstalledDescriptorPath {
    return [NSUserDefaults.standardUserDefaults arrayForKey:ReceiptKey].lastObject;
}

+ (BOOL)restoreDescriptorAtPath:(NSString *)path error:(NSError **)error {
    NSMutableArray *receipts = [[NSUserDefaults.standardUserDefaults arrayForKey:ReceiptKey] mutableCopy] ?: [NSMutableArray array];
    if (![receipts containsObject:path]) {
        if (error) *error = EKError(14, @"Only a recorded Kamui installation can be restored");
        return NO;
    }
    NSString *container = EKPosterBoardContainer(error);
    if (!container) return NO;
    BOOL valid = NO;
    for (NSString *allowed in EKProviders()) {
        NSString *prefix = [container stringByAppendingPathComponent:[[PBStore stringByAppendingPathComponent:allowed]
                                                                   stringByAppendingPathComponent:@"descriptors"]];
        if ([path hasPrefix:[prefix stringByAppendingString:@"/"]] &&
            [[NSUUID alloc] initWithUUIDString:path.lastPathComponent]) valid = YES;
    }
    if (!valid) {
        if (error) *error = EKError(15, @"Recorded path is outside PosterBoard descriptors");
        return NO;
    }
    BOOL ok = EKWithLease(container, ^BOOL(NSString *link, NSError **localError) {
        NSString *target = [link stringByAppendingString:[path substringFromIndex:container.length]];
        if (![NSFileManager.defaultManager fileExistsAtPath:target]) return YES;
        if (![NSFileManager.defaultManager removeItemAtPath:target error:localError]) return NO;
        return ![NSFileManager.defaultManager fileExistsAtPath:target];
    }, error);
    if (ok) {
        [receipts removeObject:path];
        [NSUserDefaults.standardUserDefaults setObject:receipts forKey:ReceiptKey];
    }
    return ok;
}
@end
