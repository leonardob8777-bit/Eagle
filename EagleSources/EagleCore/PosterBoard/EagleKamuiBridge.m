// The class-7 App Group lease and fsgetpath discovery are adapted from
// KAMUI by KAMUI contributors (MIT), commit 4023876e9578e9241363782c30ec665c1839f01d.
// A second explicit flag variant follows worse_query by Taj C (GPL-3.0-or-later),
// commit d1540e20cd82b974d891e0551ced6d6aeb570ac2. See licenses/ notices.
// No MobileGestalt, class-2, traversal or reset code.
#import "EagleKamuiBridge.h"
#import "EagleKamuiLeaseRecovery.h"
#import <dlfcn.h>
#import <sys/fsgetpath.h>
#import <sys/mount.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <dirent.h>
#import <CommonCrypto/CommonDigest.h>

static NSString * const EagleKamuiErrorDomain = @"EagleKamui";
static NSString * const PBRoot = @"/var/mobile/Containers/Data/Application";
static NSString * const PBStore = @"Library/Application Support/PRBPosterExtensionDataStore/61/Extensions";
static NSString * const ReceiptKey = @"eagle.kamui.wallpaperReceipts";
static NSString * const KamuiStrategy = @"kamui";
static NSString * const WorseQueryStrategy = @"worse_query";
static const char * const EKJournalName = "pending.plist";
static const off_t EKMaximumJournalBytes = 2 * 1024 * 1024;
static const NSUInteger EKMaximumManifestEntries = 4096;
static const NSUInteger EKMaximumOrphanTemps = 8;

// The host fixture substitutes these calls. Production uses the real POSIX
// operations; renameatx_np is available from iOS 10 in the device SDK.
#ifndef EKJournalFsync
#define EKJournalFsync fsync
#endif
#ifndef EKJournalRename
#define EKJournalRename renameatx_np
#endif
#ifndef EKReceiptSynchronize
#define EKReceiptSynchronize() [NSUserDefaults.standardUserDefaults synchronize]
#endif
#ifndef EKJournalAnchorFstat
#define EKJournalAnchorFstat fstat
#endif

static NSError *EKError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:EagleKamuiErrorDomain code:code
                          userInfo:@{NSLocalizedDescriptionKey: message}];
}

// The manifest-to-delete race can remove a different PosterBoard descriptor.
// Keep access diagnosis available, but do not start a new installation or
// automatically remove a recorded item until selective Restore can prove
// ownership atomically. This guard is shared by Kamui and worse_query.
static BOOL EKExperimentalDescriptorMutationEnabled(void) {
    return NO;
}

static NSError *EKMutationPausedError(void) {
    return EKError(33, @"Experimental wallpaper installation and automatic Restore are paused while selective deletion is under review. Eagle kept the recovery receipt for manual review.");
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

static NSArray<NSString *> *EKEntitledGroups(void) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (!security) return @[];
    CFTypeRef (*create)(CFAllocatorRef) = dlsym(security, "SecTaskCreateFromSelf");
    CFTypeRef (*copy)(CFTypeRef, CFStringRef, CFErrorRef *) = dlsym(security, "SecTaskCopyValueForEntitlement");
    if (!create || !copy) return @[];
    CFTypeRef task = create(kCFAllocatorDefault);
    if (!task) return @[];
    CFTypeRef groups = copy(task, CFSTR("com.apple.security.application-groups"), NULL);
    CFRelease(task);
    if (!groups) return @[];
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    if (CFGetTypeID(groups) == CFArrayGetTypeID()) {
        for (NSString *group in (__bridge NSArray *)groups) {
            if ([group isKindOfClass:NSString.class] && group.length) [found addObject:group];
        }
    }
    CFRelease(groups);
    return found;
}

static NSString *EKGroupID(void) {
    for (NSString *group in EKEntitledGroups()) {
        if ([[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:group]) {
            return group;
        }
    }
    return nil;
}

static BOOL EKRestoreCaches(NSString *caches, NSString *backup, NSError **error) {
    EKLeaseRecoveryOutcome outcome = EKLeaseRecoverCaches(
        caches.fileSystemRepresentation, backup.fileSystemRepresentation);
    if (outcome == EKLeaseRecoveryClean || outcome == EKLeaseRecoveryRestored) return YES;
    if (error) {
        *error = outcome == EKLeaseRecoveryBlocked
            ? EKError(2, @"App Group cache lease has an unknown link or conflicting directory; no files were removed")
            : EKError(3, [NSString stringWithFormat:@"Could not restore the App Group cache directory (%d)", errno]);
    }
    return NO;
}

static BOOL EKWithLease(NSString *target, NSString *strategy,
                        BOOL (^operation)(NSString *, NSError **), NSError **error) {
    [EKLock() lock];
    @try {
        // Recovery only removes links to an exact app-container UUID. Reject a
        // different target before moving the App Group's original Caches away.
        if (!EKLeaseIsPosterBoardContainer(target.fileSystemRepresentation)) {
            if (error) *error = EKError(27, @"PosterBoard lease target is not an app-container UUID");
            return NO;
        }
        NSString *group = EKGroupID();
        NSURL *root = group ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group] : nil;
        if (!root) {
            if (error) *error = EKError(5, @"A signed App Group is required for this PosterBoard access test");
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
            NSError *restoreError = nil;
            BOOL restored = EKRestoreCaches(caches, backup, &restoreError);
            if (error) *error = restored
                ? EKError(6, @"Could not create temporary App Group link")
                : (restoreError ?: EKError(26, @"Could not restore App Group caches after link creation failed"));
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
                // worse_query uses 0x8000000000 on iOS 27. Its alternate
                // 0x800000000 flag is documented for iOS 26 App Group targets,
                // which this PosterBoard-only experiment does not request.
                setFlags(query, [strategy isEqualToString:WorseQueryStrategy]
                          ? 0x8000000000ULL : 0x8100000000ULL);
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
                *error = EKError(7, [NSString stringWithFormat:@"%@ class-7 query returned no usable sandbox token", strategy]);
            }
        } @catch (NSException *exception) {
            result = NO;
            if (error) *error = EKError(18, [NSString stringWithFormat:@"%@ operation stopped: %@", strategy, exception.reason ?: exception.name]);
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

static NSString *EKPosterBoardContainer(NSString *strategy, NSError **error) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"eagle.kamui.posterBoardContainer"];
    if (saved.length && !EKLeaseIsPosterBoardContainer(saved.fileSystemRepresentation)) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"eagle.kamui.posterBoardContainer"];
        saved = nil;
    }
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (saved.length) {
        [candidates addObject:saved];
    } else {
        [candidates addObjectsFromArray:EKCandidateContainers()];
    }
    NSError *lastLeaseError = nil;
    for (NSString *candidate in candidates) {
        __block BOOL found = NO;
        NSError *leaseError = nil;
        BOOL leaseOK = EKWithLease(candidate, strategy, ^BOOL(NSString *link, NSError **localError) {
            (void)localError;
            NSString *store = [link stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
            NSString *metadata = [link stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
            NSDictionary *values = [NSDictionary dictionaryWithContentsOfFile:metadata];
            NSString *identifier = values[@"MCMMetadataIdentifier"];
            found = [NSFileManager.defaultManager fileExistsAtPath:store] &&
                [identifier isEqualToString:@"com.apple.PosterBoard"];
            return found;
        }, &leaseError);
        if (leaseError) lastLeaseError = leaseError;
        // Seeing the metadata is insufficient if the lease failed to release
        // its App Group link afterward. Never cache that candidate as usable.
        if (found && leaseOK) {
            [NSUserDefaults.standardUserDefaults setObject:candidate forKey:@"eagle.kamui.posterBoardContainer"];
            return candidate;
        }
    }
    if (saved.length) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"eagle.kamui.posterBoardContainer"];
        return EKPosterBoardContainer(strategy, error);
    }
    if (error) {
        *error = lastLeaseError
            ? EKError(8, [NSString stringWithFormat:@"PosterBoard path candidates found, but %@ did not verify access: %@", strategy, lastLeaseError.localizedDescription])
            : EKError(8, @"No accessible container with PosterBoard metadata and descriptor storage was found");
    }
    return nil;
}

static NSArray<NSString *> *EKProviders(void) {
    return @[@"com.apple.WallpaperKit.CollectionsPoster", @"com.apple.MercuryPoster",
             @"com.apple.PhotosUIPrivate.PhotosPosterProvider"];
}

static NSString *EKFileHash(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return nil;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        return nil;
    }
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    unsigned char buffer[65536];
    ssize_t count;
    do {
        count = read(fd, buffer, sizeof(buffer));
        if (count > 0) CC_SHA256_Update(&context, buffer, (CC_LONG)count);
    } while (count > 0 || (count < 0 && errno == EINTR));
    close(fd);
    if (count < 0) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSDictionary<NSString *, NSString *> *EKManifest(NSString *root) {
    struct stat rootStat;
    if (lstat(root.fileSystemRepresentation, &rootStat) != 0 || !S_ISDIR(rootStat.st_mode)) return nil;
    NSDirectoryEnumerator *entries = [NSFileManager.defaultManager enumeratorAtPath:root];
    if (!entries) return nil;
    NSMutableDictionary<NSString *, NSString *> *manifest = [NSMutableDictionary dictionary];
    for (NSString *child in entries) {
        if (manifest.count >= EKMaximumManifestEntries) return nil;
        NSString *path = [root stringByAppendingPathComponent:child];
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0) return nil;
        if (S_ISDIR(st.st_mode)) {
            manifest[child] = @"directory";
        } else if (S_ISREG(st.st_mode)) {
            NSString *hash = EKFileHash(path);
            if (!hash) return nil;
            manifest[child] = [@"sha256:" stringByAppendingString:hash];
        } else {
            return nil; // No links or special files in a removable test descriptor.
        }
    }
    return manifest;
}

static BOOL EKManifestIsSubset(NSDictionary<NSString *, NSString *> *observed,
                               NSDictionary<NSString *, NSString *> *expected) {
    for (NSString *path in observed) {
        if (![observed[path] isEqualToString:expected[path]]) return NO;
    }
    return YES;
}

static NSString *EKJournalDirectory(void) {
#ifdef EAGLE_KAMUI_JOURNAL_TESTING
    const char *testing = getenv("EAGLE_KAMUI_JOURNAL_TEST_ROOT");
    return testing && testing[0] == '/' ? [NSString stringWithUTF8String:testing] : nil;
#else
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    return support ? [support.path stringByAppendingPathComponent:@"EaglePosterBoardReceipts"] : nil;
#endif
}

/// Never follow a redirected journal directory. A missing directory means
/// there is no new-format receipt; a malformed one is an error, not absence.
static int EKOpenJournalDirectory(BOOL create, NSError **error) {
    NSString *root = EKJournalDirectory();
    if (!root) {
        if (error) *error = EKError(27, @"PosterBoard receipt location is unavailable");
        errno = EIO; // Unknown location is not proof that no journal exists.
        return -1;
    }
    NSString *parent = root.stringByDeletingLastPathComponent;
    NSString *anchor = parent.stringByDeletingLastPathComponent;
    int anchorFD = open(anchor.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    struct stat st;
    if (anchorFD < 0) {
        if (error) *error = EKError(27, @"PosterBoard receipt parent directory is unavailable");
        return -1;
    }
    if (EKJournalAnchorFstat(anchorFD, &st) != 0) {
        int failure = errno;
        close(anchorFD);
        errno = failure;
        if (error) *error = EKError(27, @"PosterBoard receipt parent directory could not be checked");
        return -1;
    }
    if (!S_ISDIR(st.st_mode) || st.st_uid != getuid()) {
        close(anchorFD);
        errno = EACCES;
        if (error) *error = EKError(28, @"PosterBoard receipt parent directory is redirected");
        return -1;
    }
    const char *parentName = parent.lastPathComponent.UTF8String;
    int parentFD = openat(anchorFD, parentName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (parentFD < 0 && errno == ENOENT && create &&
        mkdirat(anchorFD, parentName, 0700) == 0) {
        parentFD = openat(anchorFD, parentName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    int savedErrno = errno;
    if (parentFD < 0) {
        close(anchorFD);
        errno = savedErrno;
        if (error && errno != ENOENT) *error = EKError(27, @"PosterBoard receipt parent directory could not be opened");
        return -1;
    }
    if (fstat(parentFD, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != getuid()) {
        close(parentFD);
        close(anchorFD);
        errno = EACCES;
        if (error) *error = EKError(28, @"PosterBoard receipt parent directory is redirected");
        return -1;
    }
    const char *rootName = root.lastPathComponent.UTF8String;
    int rootFD = openat(parentFD, rootName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (rootFD < 0 && errno == ENOENT && create &&
        mkdirat(parentFD, rootName, 0700) == 0) {
        rootFD = openat(parentFD, rootName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    savedErrno = errno;
    if (rootFD >= 0 && (fstat(rootFD, &st) != 0 || !S_ISDIR(st.st_mode) ||
                        st.st_uid != getuid() || (st.st_mode & 077) != 0)) {
        close(rootFD);
        rootFD = -1;
        savedErrno = EACCES;
    }
    // Re-sync both parent entries on every publish. A prior failed sync may
    // have left the directories visible without making them crash-durable.
    if (rootFD >= 0 && create &&
        (EKJournalFsync(anchorFD) != 0 || EKJournalFsync(parentFD) != 0)) {
        close(rootFD);
        rootFD = -1;
        savedErrno = EIO;
    }
    close(parentFD);
    close(anchorFD);
    if (rootFD < 0) {
        errno = savedErrno;
        if (error && errno != ENOENT) *error = EKError(27, @"PosterBoard receipt directory is redirected, not private, or not durable");
    }
    return rootFD;
}

static BOOL EKValidJournalReceipt(id value) {
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    NSString *path = value[@"path"];
    NSString *engine = value[@"engine"];
    NSDictionary *manifest = value[@"manifest"];
    if (![path isKindOfClass:NSString.class] || path.length < 1 || path.length > 2048 ||
        ![[NSUUID alloc] initWithUUIDString:path.lastPathComponent] ||
        ![engine isKindOfClass:NSString.class] ||
        !([engine isEqualToString:KamuiStrategy] || [engine isEqualToString:WorseQueryStrategy]) ||
        ![manifest isKindOfClass:NSDictionary.class] ||
        manifest.count > EKMaximumManifestEntries) return NO;
    NSUInteger files = 0;
    for (id key in manifest) {
        id mark = manifest[key];
        if (![key isKindOfClass:NSString.class] || [key length] == 0 || [key length] > 1024 ||
            [key hasPrefix:@"/"] || [[key pathComponents] containsObject:@".."] ||
            ![mark isKindOfClass:NSString.class]) return NO;
        if ([mark isEqualToString:@"directory"]) continue;
        if (![mark hasPrefix:@"sha256:"] || [mark length] != 71) return NO;
        NSString *hex = [mark substringFromIndex:7];
        NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
        if ([hex rangeOfCharacterFromSet:invalid].location != NSNotFound) return NO;
        files++;
    }
    return files >= 4;
}

/// Keep old path-only receipts visible for manual review. Validate the type of
/// every field before a legacy value reaches Swift or the restore selector.
static BOOL EKValidLegacyReceipt(id value) {
    if ([value isKindOfClass:NSString.class]) {
        return [value length] > 0 && [value length] <= 2048;
    }
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    NSString *path = value[@"path"];
    id engine = value[@"engine"];
    id manifest = value[@"manifest"];
    if (![path isKindOfClass:NSString.class] || path.length == 0 || path.length > 2048 ||
        (engine && (![engine isKindOfClass:NSString.class] ||
                    !([engine isEqualToString:KamuiStrategy] ||
                      [engine isEqualToString:WorseQueryStrategy])))) return NO;
    if (!manifest) return YES; // Existing path-only dictionary: no automatic removal.
    if (![manifest isKindOfClass:NSDictionary.class]) return NO;
    NSMutableDictionary *normalized = [value mutableCopy];
    if (!engine) normalized[@"engine"] = KamuiStrategy;
    return EKValidJournalReceipt(normalized);
}

/// A confirmed file is the authority after a crash. Legacy UserDefaults-only
/// receipts remain readable, but never override a corrupt or conflicting file.
static NSArray *EKCurrentReceipts(BOOL *journalPresent, NSError **error) {
    if (journalPresent) *journalPresent = NO;
    int dir = EKOpenJournalDirectory(NO, error);
    if (dir < 0) {
        if (error && *error) return nil;
        if (errno != ENOENT) {
            if (error) *error = EKError(27, @"PosterBoard receipt directory is unreadable");
            return nil;
        }
    }
    id fromFile = nil;
    if (dir >= 0) {
        int fd = openat(dir, EKJournalName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0 && errno != ENOENT) {
            if (error) *error = EKError(29, @"PosterBoard receipt file is unreadable");
            close(dir);
            return nil;
        }
        if (fd >= 0) {
            if (journalPresent) *journalPresent = YES;
            struct stat before, after;
            BOOL valid = fstat(fd, &before) == 0 && S_ISREG(before.st_mode) &&
                before.st_uid == getuid() && before.st_nlink == 1 &&
                (before.st_mode & 077) == 0 && before.st_size > 0 &&
                before.st_size <= EKMaximumJournalBytes;
            NSMutableData *data = valid ? [NSMutableData dataWithLength:(NSUInteger)before.st_size] : nil;
            size_t position = 0;
            while (valid && position < data.length) {
                ssize_t count = read(fd, (char *)data.mutableBytes + position, data.length - position);
                if (count > 0) position += (size_t)count;
                else if (count < 0 && errno == EINTR) continue;
                else valid = NO;
            }
            valid = valid && fstat(fd, &after) == 0 &&
                before.st_dev == after.st_dev && before.st_ino == after.st_ino &&
                before.st_size == after.st_size;
            close(fd);
            if (valid) {
                id record = [NSPropertyListSerialization propertyListWithData:data
                    options:NSPropertyListImmutable format:NULL error:nil];
                if ([record isKindOfClass:NSDictionary.class] &&
                    [record[@"version"] isEqual:@1] && EKValidJournalReceipt(record[@"receipt"])) {
                    fromFile = record[@"receipt"];
                }
            }
            if (!fromFile) {
                if (error) *error = EKError(29, @"PosterBoard receipt is incomplete or changed; keep the app and request manual recovery");
                close(dir);
                return nil;
            }
        }
        close(dir);
    }
    id legacy = [NSUserDefaults.standardUserDefaults objectForKey:ReceiptKey];
    if (legacy && ![legacy isKindOfClass:NSArray.class]) {
        if (error) *error = EKError(29, @"Older PosterBoard receipt is malformed");
        return nil;
    }
    NSArray *preferences = legacy ?: @[];
    for (id receipt in preferences) {
        if (!EKValidLegacyReceipt(receipt)) {
            if (error) *error = EKError(29, @"Older PosterBoard receipt is malformed; no descriptor was removed");
            return nil;
        }
    }
    if (fromFile) {
        if (preferences.count && ![preferences isEqualToArray:@[fromFile]]) {
            if (error) *error = EKError(29, @"PosterBoard receipt sources disagree; no descriptor was removed");
            return nil;
        }
        return @[fromFile];
    }
    return preferences;
}

/// A crash before rename may leave a partial temporary file. It is never a
/// receipt; cap accumulation instead of deleting files from a later process.
static BOOL EKTemporaryBudgetAvailable(int dir, NSError **error) {
    int listing = dup(dir);
    DIR *stream = listing >= 0 ? fdopendir(listing) : NULL;
    if (!stream) {
        if (listing >= 0) close(listing);
        if (error) *error = EKError(30, @"PosterBoard receipt directory could not be counted");
        return NO;
    }
    NSUInteger count = 0;
    struct dirent *entry;
    errno = 0;
    while ((entry = readdir(stream))) {
        if (strncmp(entry->d_name, ".pending-", 9) == 0) count++;
        if (count >= EKMaximumOrphanTemps) break;
        errno = 0;
    }
    BOOL complete = count >= EKMaximumOrphanTemps || errno == 0;
    closedir(stream);
    if (!complete || count >= EKMaximumOrphanTemps) {
        if (error) *error = EKError(30, count >= EKMaximumOrphanTemps
            ? @"PosterBoard receipt has too many interrupted temporary files; preserve the app for review"
            : @"PosterBoard receipt directory could not be counted");
        return NO;
    }
    return YES;
}

/// Publish exactly one receipt before touching PosterBoard. fsync of the file
/// and containing directory makes a crash before the copy recoverable.
static BOOL EKPublishJournal(NSDictionary *receipt, NSError **error) {
    if (!EKValidJournalReceipt(receipt)) {
        if (error) *error = EKError(29, @"PosterBoard receipt cannot be serialized safely");
        return NO;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{ @"version": @1, @"receipt": receipt }
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data || data.length > (NSUInteger)EKMaximumJournalBytes) return NO;
    int dir = EKOpenJournalDirectory(YES, error);
    if (dir < 0) return NO;
    if (!EKTemporaryBudgetAvailable(dir, error)) {
        close(dir);
        return NO;
    }
    NSString *temporary = [@".pending-" stringByAppendingString:NSUUID.UUID.UUIDString];
    int fd = openat(dir, temporary.UTF8String, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        if (error) *error = EKError(30, @"PosterBoard receipt temporary file could not be created");
        close(dir);
        return NO;
    }
    BOOL written = YES;
    size_t position = 0;
    while (position < data.length) {
        ssize_t count = write(fd, (const char *)data.bytes + position, data.length - position);
        if (count > 0) position += (size_t)count;
        else if (count < 0 && errno == EINTR) continue;
        else { written = NO; break; }
    }
    written = written && EKJournalFsync(fd) == 0;
    if (close(fd) != 0) written = NO;
    if (written) written = EKJournalRename(dir, temporary.UTF8String,
                                           dir, EKJournalName, RENAME_EXCL) == 0;
    if (written) written = EKJournalFsync(dir) == 0;
    if (!written) {
        // A failed directory sync can leave a valid pending file. Never copy
        // the descriptor in that state; a later restore can clear the receipt.
        unlinkat(dir, temporary.UTF8String, 0);
        if (error) *error = EKError(30, @"PosterBoard receipt could not be durably published; no wallpaper was copied");
    }
    close(dir);
    return written;
}

static BOOL EKRemoveJournal(NSError **error) {
    int dir = EKOpenJournalDirectory(NO, error);
    if (dir < 0) return errno == ENOENT && (!error || !*error);
    if (unlinkat(dir, EKJournalName, 0) != 0) {
        if (error) *error = EKError(31, @"PosterBoard receipt could not be removed");
        close(dir);
        return NO;
    }
    BOOL synced = EKJournalFsync(dir) == 0;
    close(dir);
    if (!synced && error) *error = EKError(31, @"PosterBoard receipt removal could not be confirmed");
    return synced;
}

/// The lease caller supplies an already verified PosterBoard path. A missing
/// target is a successful retry after an interrupted removal, not permission
/// to delete any sibling descriptor.
static BOOL EKRestoreRecordedTarget(NSString *target, NSDictionary *expectedManifest, NSError **error) {
    struct stat targetStat;
    if (lstat(target.fileSystemRepresentation, &targetStat) != 0) {
        if (errno == ENOENT) return YES;
        if (error) *error = EKError(22, @"Could not inspect the recorded test descriptor");
        return NO;
    }
    NSDictionary *observed = EKManifest(target);
    if (!observed || !EKManifestIsSubset(observed, expectedManifest)) {
        if (error) *error = EKError(20, @"Test descriptor changed after installation; refusing to remove it");
        return NO;
    }
    NSString *parent = [target stringByDeletingLastPathComponent];
    NSArray *before = [NSFileManager.defaultManager contentsOfDirectoryAtPath:parent error:error];
    if (!before) return NO;
    if (![NSFileManager.defaultManager removeItemAtPath:target error:error]) return NO;
    NSArray *after = [NSFileManager.defaultManager contentsOfDirectoryAtPath:parent error:error];
    NSMutableSet *expected = [NSMutableSet setWithArray:before];
    [expected removeObject:target.lastPathComponent];
    BOOL preserved = after && [expected isEqualToSet:[NSSet setWithArray:after]];
    if (!preserved && error) *error = EKError(21, @"Test item was removed, but other PosterBoard entries changed; preserve logs and backup");
    return preserved;
}

/// A receipt may name exactly one UUID directly below a known provider's
/// descriptors directory. A nested path must not target another descriptor.
static BOOL EKRecordedPathIsDirectDescriptor(NSString *path, NSString *container) {
    NSString *leaf = path.lastPathComponent;
    if (![[NSUUID alloc] initWithUUIDString:leaf]) return NO;
    for (NSString *allowed in EKProviders()) {
        NSString *prefix = [container stringByAppendingPathComponent:
            [[PBStore stringByAppendingPathComponent:allowed] stringByAppendingPathComponent:@"descriptors"]];
        if ([path isEqualToString:[prefix stringByAppendingPathComponent:leaf]]) return YES;
    }
    return NO;
}

/// Keep the confirmed file until the older preferences mirror has also been
/// saved. A failed mirror sync leaves the exact-path file for a safe retry.
static BOOL EKFinishRecordedRestore(NSMutableArray *receipts, NSUInteger receiptIndex,
                                    BOOL journalPresent, NSError **error) {
    [receipts removeObjectAtIndex:receiptIndex];
    [NSUserDefaults.standardUserDefaults setObject:receipts forKey:ReceiptKey];
    if (!EKReceiptSynchronize()) {
        if (error) *error = EKError(31, @"PosterBoard receipt mirror removal could not be confirmed");
        return NO;
    }
    if (journalPresent && !EKRemoveJournal(error)) return NO;
    return YES;
}

@implementation EagleKamuiBridge

+ (BOOL)recoverInterruptedLeaseWithError:(NSError **)error {
    [EKLock() lock];
    @try {
        NSString *group = EKGroupID();
        if (!group) {
            BOOL hasDeclaredGroup = EKEntitledGroups().count > 0;
            if (hasDeclaredGroup && error)
                *error = EKError(25, @"A signed App Group exists but its container could not be opened for cache recovery");
            return !hasDeclaredGroup;
        }
        NSURL *root = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
        if (!root) {
            if (error) *error = EKError(25, @"The App Group container could not be opened for cache recovery");
            return NO;
        }
        NSString *caches = [root.path stringByAppendingPathComponent:@"Library/Caches"];
        NSString *backup = [root.path stringByAppendingPathComponent:@"Library/Caches.eagle-kamui-original"];
        return EKRestoreCaches(caches, backup, error);
    } @finally { [EKLock() unlock]; }
}

+ (NSDictionary<NSString *,id> *)diagnosticSnapshot {
    // No token query, App Group path lookup, PosterBoard read, or file write.
    NSArray<NSString *> *candidates = EKCandidateContainers();
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"eagle.kamui.posterBoardContainer"];
    if (saved.length && ![candidates containsObject:saved]) {
        candidates = [@[saved] arrayByAddingObjectsFromArray:candidates];
    }
    BOOL journalPresent = NO;
    NSError *receiptError = nil;
    NSArray *receipts = EKCurrentReceipts(&journalPresent, &receiptError);
    NSString *receiptStatus = !receipts ? @"error" :
        (journalPresent ? @"journal" : (receipts.count ? @"legacy" : @"none"));
    NSString *receiptAdapter = !receipts ? @"unavailable" : @"none";
    if (receipts.count) {
        id last = receipts.lastObject;
        NSString *recorded = [last isKindOfClass:NSDictionary.class] ? last[@"engine"] : nil;
        receiptAdapter = [recorded isEqualToString:WorseQueryStrategy] ? WorseQueryStrategy :
            ([recorded isEqualToString:KamuiStrategy] ? KamuiStrategy : @"unknown");
    }
    return @{ @"appGroups": EKEntitledGroups(), @"candidatePaths": candidates,
              @"receiptStatus": receiptStatus,
              @"receiptAdapter": receiptAdapter,
              @"receiptError": receiptError.localizedDescription ?: @"" };
}

+ (BOOL)hasUsableAppGroup {
    return [self hasSignedAppGroupEntitlement] && EKGroupID() != nil;
}

+ (BOOL)hasSignedAppGroupEntitlement {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    // The PosterBoard target is an app-data container, so the existing
    // 0x8100000000 class-7 flag also matches KAMUI's iOS 26 target choice.
    // Preserve Eagle's DarkSword wallpaper route on iOS 26.0.
    BOOL declaredRange = (version.majorVersion == 26 && version.minorVersion >= 1) ||
        (version.majorVersion == 27 &&
         ((version.minorVersion == 0 && version.patchVersion >= 1) ||
          version.minorVersion == 1 || version.minorVersion == 2));
    return declaredRange && EKEntitledGroups().count > 0;
}

+ (NSDictionary<NSString *,id> *)verifyAccessWithError:(NSError **)error {
    return [self verifyAccessForStrategy:KamuiStrategy error:error];
}

+ (NSDictionary<NSString *,id> *)verifyWorseQueryAccessWithError:(NSError **)error {
    return [self verifyAccessForStrategy:WorseQueryStrategy error:error];
}

+ (NSDictionary<NSString *,id> *)verifyAccessForStrategy:(NSString *)strategy error:(NSError **)error {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    BOOL allowed = [strategy isEqualToString:KamuiStrategy]
        ? [self hasSignedAppGroupEntitlement]
        : ([strategy isEqualToString:WorseQueryStrategy] &&
           version.majorVersion == 27 && version.minorVersion == 2 && EKEntitledGroups().count > 0);
    if (!allowed || EKGroupID() == nil) {
        if (error) *error = EKError(9, [NSString stringWithFormat:@"%@ test requires its declared iOS range and a signed, usable App Group", strategy]);
        return nil;
    }
    NSString *container = EKPosterBoardContainer(strategy, error);
    if (!container) return nil;
    __block NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    BOOL ok = EKWithLease(container, strategy, ^BOOL(NSString *link, NSError **localError) {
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
                           stringByAppendingPathComponent:[@".eagle-pb-probe-" stringByAppendingString:NSUUID.UUID.UUIDString]];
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
    return [self installDescriptor:descriptor provider:provider strategy:KamuiStrategy error:error];
}

+ (NSString *)installWorseQueryDescriptor:(NSURL *)descriptor provider:(NSString *)provider error:(NSError **)error {
    return [self installDescriptor:descriptor provider:provider strategy:WorseQueryStrategy error:error];
}

+ (NSString *)installDescriptor:(NSURL *)descriptor provider:(NSString *)provider
                       strategy:(NSString *)strategy error:(NSError **)error {
    // Refuse before a journal, copy, or failed-readback cleanup can touch a
    // descriptor. The UI is not the security boundary for this native method.
    if (!EKExperimentalDescriptorMutationEnabled()) {
        if (error) *error = EKMutationPausedError();
        return nil;
    }
    [EKLock() lock];
    @try {
    NSArray *existing = EKCurrentReceipts(NULL, error);
    if (!existing) return nil;
    if (existing.count > 0) {
        if (error) *error = EKError(23, @"Restore the recorded wallpaper test item before starting another adapter test");
        return nil;
    }
    if (![EKProviders() containsObject:provider]) {
        if (error) *error = EKError(10, @"Unknown PosterBoard provider");
        return nil;
    }
    if (![self verifyAccessForStrategy:strategy error:error]) return nil;
    NSString *container = EKPosterBoardContainer(strategy, error);
    if (!container) return nil;
    NSString *name = NSUUID.UUID.UUIDString;
    NSString *relative = [[PBStore stringByAppendingPathComponent:provider]
                          stringByAppendingPathComponent:[@"descriptors" stringByAppendingPathComponent:name]];
    NSString *destination = [container stringByAppendingPathComponent:relative];
    NSDictionary<NSString *, NSString *> *manifest = EKManifest(descriptor.path);
    NSUInteger fileCount = 0;
    for (NSString *entry in manifest) if ([manifest[entry] hasPrefix:@"sha256:"]) fileCount++;
    if (!manifest || fileCount < 4) {
        if (error) *error = EKError(13, @"Test descriptor is incomplete or contains unsafe file types");
        return nil;
    }
    // Journal before the write, so an interrupted copy can still be removed by exact path.
    NSDictionary *receipt = @{ @"path": destination, @"manifest": manifest, @"engine": strategy };
    if (!EKPublishJournal(receipt, error)) return nil;
    [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
    if (!EKReceiptSynchronize()) {
        if (error) *error = EKError(30, @"PosterBoard receipt mirror could not be saved; no wallpaper was copied");
        return nil;
    }
    __block BOOL created = NO;
    BOOL ok = EKWithLease(container, strategy, ^BOOL(NSString *link, NSError **localError) {
        NSString *parent = [[link stringByAppendingPathComponent:relative] stringByDeletingLastPathComponent];
        if (![NSFileManager.defaultManager fileExistsAtPath:parent]) {
            if (localError) *localError = EKError(11, @"PosterBoard descriptor folder is absent");
            return NO;
        }
        NSString *target = [parent stringByAppendingPathComponent:name];
        if (![NSFileManager.defaultManager copyItemAtPath:descriptor.path toPath:target error:localError]) return NO;
        created = YES;
        NSDictionary *copiedManifest = EKManifest(target);
        if (![copiedManifest isEqualToDictionary:manifest]) {
            if (localError) *localError = EKError(12, @"PosterBoard readback differed from source");
            [NSFileManager.defaultManager removeItemAtPath:target error:nil];
            created = NO;
            return NO;
        }
        return YES;
    }, error);
    if (!ok || !created) return nil;
    return destination;
    } @finally { [EKLock() unlock]; }
}

+ (NSString *)latestInstalledDescriptorPath {
    id last = EKCurrentReceipts(NULL, NULL).lastObject;
    return [last isKindOfClass:NSDictionary.class] ? last[@"path"] :
        ([last isKindOfClass:NSString.class] ? last : nil);
}

+ (NSString *)latestInstalledAdapterIdentifier {
    id last = EKCurrentReceipts(NULL, NULL).lastObject;
    if (!last) return nil;
    NSString *engine = [last isKindOfClass:NSDictionary.class] ? last[@"engine"] : nil;
    return [engine isEqualToString:WorseQueryStrategy] ? WorseQueryStrategy : KamuiStrategy;
}

+ (BOOL)restoreDescriptorAtPath:(NSString *)path error:(NSError **)error {
    return [self restoreDescriptorAtPath:path strategy:KamuiStrategy error:error];
}

+ (BOOL)restoreWorseQueryDescriptorAtPath:(NSString *)path error:(NSError **)error {
    return [self restoreDescriptorAtPath:path strategy:WorseQueryStrategy error:error];
}

+ (BOOL)restoreDescriptorAtPath:(NSString *)path strategy:(NSString *)strategy error:(NSError **)error {
    // Preserve every existing receipt and descriptor; even a matching manifest
    // is not proof that a later path-based recursive delete selects that inode.
    if (!EKExperimentalDescriptorMutationEnabled()) {
        if (error) *error = EKMutationPausedError();
        return NO;
    }
    [EKLock() lock];
    @try {
    BOOL journalPresent = NO;
    NSArray *existing = EKCurrentReceipts(&journalPresent, error);
    if (!existing) return NO;
    NSMutableArray *receipts = [existing mutableCopy];
    NSUInteger receiptIndex = [receipts indexOfObjectPassingTest:^BOOL(id entry, NSUInteger idx, BOOL *stop) {
        (void)idx;
        (void)stop;
        NSString *storedPath = [entry isKindOfClass:NSDictionary.class] ? entry[@"path"] : entry;
        return [storedPath isKindOfClass:NSString.class] && [storedPath isEqualToString:path];
    }];
    if (receiptIndex == NSNotFound) {
        if (error) *error = EKError(14, @"Only a recorded experimental installation can be restored");
        return NO;
    }
    id receipt = receipts[receiptIndex];
    NSString *receiptStrategy = [receipt isKindOfClass:NSDictionary.class] ? receipt[@"engine"] : nil;
    if (!receiptStrategy) receiptStrategy = KamuiStrategy;
    if (![receiptStrategy isEqualToString:strategy]) {
        if (error) *error = EKError(24, @"Recorded test item belongs to a different access adapter");
        return NO;
    }
    NSDictionary *expectedManifest = [receipt isKindOfClass:NSDictionary.class] ? receipt[@"manifest"] : nil;
    if (![expectedManifest isKindOfClass:NSDictionary.class]) {
        if (error) *error = EKError(19, @"Legacy receipt has no file fingerprint; manual review is required before removal");
        return NO;
    }
    NSString *container = EKPosterBoardContainer(strategy, error);
    if (!container) return NO;
    if (!EKRecordedPathIsDirectDescriptor(path, container)) {
        if (error) *error = EKError(15, @"Recorded path is outside PosterBoard descriptors");
        return NO;
    }
    BOOL ok = EKWithLease(container, strategy, ^BOOL(NSString *link, NSError **localError) {
        NSString *target = [link stringByAppendingString:[path substringFromIndex:container.length]];
        return EKRestoreRecordedTarget(target, expectedManifest, localError);
    }, error);
    return ok && EKFinishRecordedRestore(receipts, receiptIndex, journalPresent, error);
    } @finally { [EKLock() unlock]; }
}
@end
