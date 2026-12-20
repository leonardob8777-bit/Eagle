// Compile the production bridge with only its receipt path and two POSIX calls
// substituted. No PosterBoard token, App Group, or device file is accessed.
#import <Foundation/Foundation.h>
#import <errno.h>
#import <sys/stat.h>
#import <unistd.h>

static int failFsyncAt = 0;
static int fsyncCalls = 0;
static BOOL failRename = NO;
static BOOL failSync = NO;
static BOOL spoofAnchorOwner = NO;
static BOOL failAnchorFstat = NO;

static int TestJournalFsync(int fd) {
    fsyncCalls++;
    if (fsyncCalls == failFsyncAt) { errno = EIO; return -1; }
    return fsync(fd);
}

static int TestJournalRename(int sourceDirectory, const char *source,
                             int destinationDirectory, const char *destination, unsigned int flags) {
    if (failRename) { errno = EIO; return -1; }
    return renameatx_np(sourceDirectory, source, destinationDirectory, destination, flags);
}

static BOOL TestReceiptSync(void) {
    return !failSync && [NSUserDefaults.standardUserDefaults synchronize];
}

static int TestAnchorFstat(int fd, struct stat *st) {
    if (failAnchorFstat) { errno = EIO; return -1; }
    int result = fstat(fd, st);
    if (result == 0 && spoofAnchorOwner) {
        st->st_uid = getuid() + 1;
        errno = ENOENT; // A stale value must not turn this rejection into absence.
    }
    return result;
}

#define EAGLE_KAMUI_JOURNAL_TESTING 1
#define EKJournalFsync TestJournalFsync
#define EKJournalRename TestJournalRename
#define EKReceiptSynchronize() TestReceiptSync()
#define EKJournalAnchorFstat TestAnchorFstat
#import "../EagleSources/EagleCore/PosterBoard/EagleKamuiBridge.m"

static void Require(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "%s\n", message.UTF8String); exit(1); }
}

static NSDictionary *Receipt(void) {
    NSString *uuid = @"3A7A42A4-5A08-48CF-A333-2DB023B056D0";
    NSString *digest = [@"sha256:" stringByAppendingString:[@"a" stringByPaddingToLength:64 withString:@"a" startingAtIndex:0]];
    return @{ @"path": [NSString stringWithFormat:@"/var/mobile/Containers/Data/Application/%@/Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.MercuryPoster/descriptors/%@", uuid, uuid],
              @"engine": @"kamui",
              @"manifest": @{ @"a": digest, @"b": digest, @"c": digest, @"d": digest } };
}

static NSString *JournalPath(void) {
    return [EKJournalDirectory() stringByAppendingPathComponent:@"pending.plist"];
}

static void Clean(NSString *root) {
    [NSFileManager.defaultManager removeItemAtPath:root error:nil];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:ReceiptKey];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        Require(argc == 3, @"usage: verify_kamui_receipt_journal MODE ROOT");
        NSString *mode = @(argv[1]);
        NSString *root = @(argv[2]);
        Require(setenv("EAGLE_KAMUI_JOURNAL_TEST_ROOT", root.UTF8String, 1) == 0,
                @"could not set test root");
        NSString *parent = root.stringByDeletingLastPathComponent;
        Require([NSFileManager.defaultManager createDirectoryAtPath:parent withIntermediateDirectories:YES
                                                          attributes:nil error:nil], @"could not create test parent");
        NSDictionary *receipt = Receipt();
        NSError *error = nil;

        if ([mode isEqualToString:@"publish"]) {
            Clean(root);
            Require(EKPublishJournal(receipt, &error), error.localizedDescription ?: @"publish failed");
            Require([NSFileManager.defaultManager fileExistsAtPath:JournalPath()], @"journal absent after publish");
            puts("PASS: durable journal published before any descriptor copy");
            return 0;
        }
        if ([mode isEqualToString:@"verify-after-restart"]) {
            // The preceding process exited without setting UserDefaults. The
            // file alone must recover the exact receipt after a fresh launch.
            BOOL present = NO;
            NSArray *read = EKCurrentReceipts(&present, &error);
            Require(present && [read isEqualToArray:@[receipt]], error.localizedDescription ?: @"relaunch lost journal");
            Require([[EagleKamuiBridge latestInstalledDescriptorPath] isEqual:receipt[@"path"]],
                    @"gallery cannot locate journal-only descriptor");
            Require(EKRemoveJournal(&error), error.localizedDescription ?: @"journal removal failed");
            puts("PASS: journal-only receipt recovered after process restart");
            return 0;
        }
        Clean(root);
        if ([mode isEqualToString:@"native-mutations-paused"]) {
            NSString *target = [parent stringByAppendingPathComponent:
                @"3A7A42A4-5A08-48CF-A333-2DB023B056D0"];
            Require([NSFileManager.defaultManager createDirectoryAtPath:target
                   withIntermediateDirectories:NO attributes:nil error:nil], @"descriptor create failed");
            for (NSString *name in @[@"a", @"b", @"c", @"d"]) {
                Require([name writeToFile:[target stringByAppendingPathComponent:name]
                               atomically:NO encoding:NSUTF8StringEncoding error:nil],
                        @"descriptor file create failed");
            }
            NSDictionary *manifest = EKManifest(target);
            Require(manifest.count == 4, @"descriptor manifest missing");
            NSString *provider = @"com.apple.MercuryPoster";
            for (NSString *strategy in @[@"kamui", @"worse_query"]) {
                NSDictionary *saved = @{ @"path": target, @"engine": strategy,
                                          @"manifest": manifest };
                error = nil;
                Require(EKPublishJournal(saved, &error),
                        error.localizedDescription ?: @"receipt publish failed");
                [NSUserDefaults.standardUserDefaults setObject:@[saved] forKey:ReceiptKey];
                Require([NSUserDefaults.standardUserDefaults synchronize], @"receipt mirror sync failed");
                NSDictionary *diagnostic = [EagleKamuiBridge diagnosticSnapshot];
                Require([diagnostic[@"receiptAdapter"] isEqualToString:strategy],
                        @"diagnosis lost the adapter recorded by the receipt");

                error = nil;
                NSString *installed = [strategy isEqualToString:@"kamui"]
                    ? [EagleKamuiBridge installDescriptor:[NSURL fileURLWithPath:target]
                                                 provider:provider error:&error]
                    : [EagleKamuiBridge installWorseQueryDescriptor:[NSURL fileURLWithPath:target]
                                                            provider:provider error:&error];
                Require(installed == nil && [error.domain isEqualToString:EagleKamuiErrorDomain] &&
                        error.code == 33, @"native install bypassed the mutation pause");

                error = nil;
                BOOL restored = [strategy isEqualToString:@"kamui"]
                    ? [EagleKamuiBridge restoreDescriptorAtPath:target error:&error]
                    : [EagleKamuiBridge restoreWorseQueryDescriptorAtPath:target error:&error];
                Require(!restored && [error.domain isEqualToString:EagleKamuiErrorDomain] &&
                        error.code == 33, @"native Restore bypassed the mutation pause");
                BOOL journalPresent = NO;
                error = nil;
                Require([EKCurrentReceipts(&journalPresent, &error) isEqualToArray:@[saved]] &&
                        journalPresent && error == nil, @"mutation pause changed a receipt");
                Require([EKManifest(target) isEqualToDictionary:manifest],
                        @"mutation pause changed the descriptor");
                Require(EKRemoveJournal(&error), error.localizedDescription ?: @"receipt cleanup failed");
                [NSUserDefaults.standardUserDefaults removeObjectForKey:ReceiptKey];
                Require([NSUserDefaults.standardUserDefaults synchronize], @"receipt mirror cleanup failed");
            }
            puts("PASS: native Kamui and worse_query install/Restore refuse before descriptor or receipt mutation");
            return 0;
        }
        if ([mode isEqualToString:@"missing-location"]) {
            [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
            Require(unsetenv("EAGLE_KAMUI_JOURNAL_TEST_ROOT") == 0,
                    @"test root could not be cleared");
            errno = ENOENT;
            Require(EKCurrentReceipts(NULL, NULL) == nil && errno == EIO,
                    @"unknown journal location fell back to legacy preferences");
            Require([EagleKamuiBridge latestInstalledDescriptorPath] == nil,
                    @"unknown journal location reached the Swift getter");
            Require([[[EagleKamuiBridge diagnosticSnapshot] objectForKey:@"receiptStatus"]
                     isEqualToString:@"error"], @"unknown location missing from diagnosis");
            puts("PASS: unknown journal location fails closed");
            return 0;
        }
        if ([mode isEqualToString:@"fail-parent-fsync"]) {
            failFsyncAt = 2;
            Require(!EKPublishJournal(receipt, &error), @"parent fsync failure was accepted");
            Require(![NSFileManager.defaultManager fileExistsAtPath:JournalPath()],
                    @"failed parent sync published a receipt");
            puts("PASS: parent directory sync failure prevents publication");
            return 0;
        }
        if ([mode isEqualToString:@"fail-file-fsync"]) {
            failFsyncAt = 3;
            Require(!EKPublishJournal(receipt, &error), @"file fsync failure was accepted");
            Require(![NSFileManager.defaultManager fileExistsAtPath:JournalPath()], @"failed file sync published receipt");
            puts("PASS: file fsync failure prevents publication");
            return 0;
        }
        if ([mode isEqualToString:@"fail-rename"]) {
            failRename = YES;
            Require(!EKPublishJournal(receipt, &error), @"rename failure was accepted");
            Require(![NSFileManager.defaultManager fileExistsAtPath:JournalPath()], @"failed rename published receipt");
            puts("PASS: rename failure prevents publication");
            return 0;
        }
        if ([mode isEqualToString:@"fail-directory-fsync"]) {
            failFsyncAt = 4;
            Require(!EKPublishJournal(receipt, &error), @"directory fsync failure was accepted");
            BOOL present = NO;
            Require([EKCurrentReceipts(&present, &error) isEqualToArray:@[receipt]] && present,
                    @"unconfirmed publish did not preserve a recoverable pending receipt");
            failFsyncAt = 0;
            Require(EKRemoveJournal(&error), @"pending receipt could not be removed");
            puts("PASS: failed directory sync blocks copy and retains recoverable journal");
            return 0;
        }
        if ([mode isEqualToString:@"partial-file"]) {
            Require(mkdir(root.fileSystemRepresentation, 0700) == 0, @"root create failed");
            Require([@"partial" writeToFile:JournalPath() atomically:NO encoding:NSUTF8StringEncoding error:nil],
                    @"partial file create failed");
            BOOL present = NO;
            Require(EKCurrentReceipts(&present, &error) == nil && present && error != nil,
                    @"partial receipt was treated as absent or valid");
            NSDictionary *snapshot = [EagleKamuiBridge diagnosticSnapshot];
            Require([snapshot[@"receiptStatus"] isEqualToString:@"error"] &&
                    [snapshot[@"receiptError"] length] > 0,
                    @"corrupt receipt was hidden from the diagnostic");
            puts("PASS: partial journal fails closed");
            return 0;
        }
        if ([mode isEqualToString:@"symlink-root"]) {
            NSString *outside = [parent stringByAppendingPathComponent:@"outside-root"];
            Require(mkdir(outside.fileSystemRepresentation, 0700) == 0, @"outside root create failed");
            Require(symlink(outside.fileSystemRepresentation, root.fileSystemRepresentation) == 0,
                    @"root symlink create failed");
            Require(!EKPublishJournal(receipt, &error), @"redirected journal directory was accepted");
            Require(![NSFileManager.defaultManager fileExistsAtPath:[outside stringByAppendingPathComponent:@"pending.plist"]],
                    @"redirected root received a receipt");
            puts("PASS: redirected journal directory refused");
            return 0;
        }
        if ([mode isEqualToString:@"symlink-file"]) {
            Require(mkdir(root.fileSystemRepresentation, 0700) == 0, @"root create failed");
            NSString *outside = [parent stringByAppendingPathComponent:@"outside-file"];
            Require([@"foreign" writeToFile:outside atomically:YES encoding:NSUTF8StringEncoding error:nil],
                    @"outside file create failed");
            Require(symlink(outside.fileSystemRepresentation, JournalPath().fileSystemRepresentation) == 0,
                    @"journal symlink create failed");
            BOOL present = NO;
            Require(EKCurrentReceipts(&present, &error) == nil && error != nil,
                    @"journal symlink was accepted");
            Require(!EKPublishJournal(receipt, &error), @"journal symlink was overwritten");
            Require([[NSString stringWithContentsOfFile:outside encoding:NSUTF8StringEncoding error:nil]
                     isEqualToString:@"foreign"], @"outside file changed");
            puts("PASS: symlink receipt refused and external file preserved");
            return 0;
        }
        if ([mode isEqualToString:@"public-file"]) {
            Require(EKPublishJournal(receipt, &error), @"journal publish failed");
            Require(chmod(JournalPath().fileSystemRepresentation, 0644) == 0, @"chmod failed");
            error = nil;
            Require(EKCurrentReceipts(NULL, &error) == nil && error != nil,
                    @"nonprivate receipt was accepted");
            puts("PASS: nonprivate receipt file refused");
            return 0;
        }
        if ([mode isEqualToString:@"public-root"]) {
            Require(EKPublishJournal(receipt, &error), @"journal publish failed");
            Require(chmod(root.fileSystemRepresentation, 0755) == 0, @"chmod failed");
            error = nil;
            Require(EKCurrentReceipts(NULL, &error) == nil && error != nil,
                    @"nonprivate receipt directory was accepted");
            puts("PASS: nonprivate receipt directory refused");
            return 0;
        }
        if ([mode isEqualToString:@"conflicting-mirror"]) {
            Require(EKPublishJournal(receipt, &error), @"journal publish failed");
            NSMutableDictionary *other = [receipt mutableCopy];
            other[@"engine"] = @"worse_query";
            [NSUserDefaults.standardUserDefaults setObject:@[other] forKey:ReceiptKey];
            error = nil;
            Require(EKCurrentReceipts(NULL, &error) == nil && error != nil,
                    @"conflicting UserDefaults mirror replaced the file");
            Require([[[EagleKamuiBridge diagnosticSnapshot] objectForKey:@"receiptStatus"]
                     isEqualToString:@"error"], @"conflict missing from diagnosis");
            puts("PASS: conflicting receipt sources fail closed with diagnosis");
            return 0;
        }
        if ([mode isEqualToString:@"malformed-legacy"]) {
            NSMutableDictionary *badPath = [receipt mutableCopy];
            badPath[@"path"] = @42;
            [NSUserDefaults.standardUserDefaults setObject:@[badPath] forKey:ReceiptKey];
            NSError *readError = nil;
            Require(EKCurrentReceipts(NULL, &readError) == nil && readError != nil,
                    @"legacy numeric path was accepted");
            Require([EagleKamuiBridge latestInstalledDescriptorPath] == nil,
                    @"legacy numeric path reached the Swift getter");
            NSMutableDictionary *badEngine = [receipt mutableCopy];
            badEngine[@"engine"] = @42;
            [NSUserDefaults.standardUserDefaults setObject:@[badEngine] forKey:ReceiptKey];
            readError = nil;
            Require(EKCurrentReceipts(NULL, &readError) == nil && readError != nil,
                    @"legacy numeric engine was accepted");
            Require([EagleKamuiBridge latestInstalledAdapterIdentifier] == nil,
                    @"legacy numeric engine reached the adapter getter");
            Require([[[EagleKamuiBridge diagnosticSnapshot] objectForKey:@"receiptStatus"]
                     isEqualToString:@"error"], @"malformed legacy receipt missing from diagnosis");
            puts("PASS: malformed legacy fields fail closed before getters");
            return 0;
        }
        if ([mode isEqualToString:@"anchor-errors"]) {
            [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
            spoofAnchorOwner = YES;
            errno = ENOENT;
            Require(EKCurrentReceipts(NULL, NULL) == nil && errno == EACCES,
                    @"foreign anchor fell back to legacy receipt");
            spoofAnchorOwner = NO;
            failAnchorFstat = YES;
            errno = ENOENT;
            Require(EKCurrentReceipts(NULL, NULL) == nil && errno == EIO,
                    @"anchor fstat failure lost its errno");
            puts("PASS: anchor rejection never masquerades as missing journal");
            return 0;
        }
        if ([mode isEqualToString:@"direct-descriptor-path"]) {
            NSString *container = [PBRoot stringByAppendingPathComponent:
                @"3A7A42A4-5A08-48CF-A333-2DB023B056D0"];
            NSString *direct = receipt[@"path"];
            NSString *nested = [direct.stringByDeletingLastPathComponent
                stringByAppendingPathComponent:[@"foreign-descriptor" stringByAppendingPathComponent:direct.lastPathComponent]];
            Require(EKRecordedPathIsDirectDescriptor(direct, container),
                    @"direct UUID path was rejected");
            Require(!EKRecordedPathIsDirectDescriptor(nested, container),
                    @"nested UUID path could select a foreign descriptor child");
            Require(!EKRecordedPathIsDirectDescriptor([direct stringByAppendingString:@"/"], container),
                    @"trailing slash path was accepted");
            puts("PASS: restore accepts only a direct descriptor UUID child");
            return 0;
        }
        if ([mode isEqualToString:@"legacy"]) {
            [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
            BOOL present = YES;
            Require([EKCurrentReceipts(&present, &error) isEqualToArray:@[receipt]] && !present,
                    @"older UserDefaults receipt was lost");
            NSString *manual = receipt[@"path"];
            [NSUserDefaults.standardUserDefaults setObject:@[manual] forKey:ReceiptKey];
            Require([EKCurrentReceipts(&present, &error) isEqualToArray:@[manual]] && !present,
                    @"path-only manual receipt was lost");
            puts("PASS: older UserDefaults receipt retained");
            return 0;
        }
        if ([mode isEqualToString:@"retry-after-mirror-failure"]) {
            Require(EKPublishJournal(receipt, &error), @"journal publish failed");
            [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
            Require([NSUserDefaults.standardUserDefaults synchronize], @"receipt mirror setup failed");
            NSString *descriptors = [parent stringByAppendingPathComponent:@"descriptors"];
            Require([NSFileManager.defaultManager createDirectoryAtPath:descriptors withIntermediateDirectories:YES
                                                              attributes:nil error:nil], @"descriptors create failed");
            NSString *target = [descriptors stringByAppendingPathComponent:@"target"];
            NSString *other = [descriptors stringByAppendingPathComponent:@"other"];
            Require([NSFileManager.defaultManager createDirectoryAtPath:target withIntermediateDirectories:NO
                                                              attributes:nil error:nil], @"target create failed");
            Require([NSFileManager.defaultManager createDirectoryAtPath:other withIntermediateDirectories:NO
                                                              attributes:nil error:nil], @"sibling create failed");
            for (NSString *name in @[@"a", @"b", @"c", @"d"]) {
                Require([name writeToFile:[target stringByAppendingPathComponent:name] atomically:YES
                              encoding:NSUTF8StringEncoding error:nil], @"target file create failed");
            }
            NSString *siblingFile = [other stringByAppendingPathComponent:@"untouched"];
            Require([@"foreign" writeToFile:siblingFile atomically:YES
                                encoding:NSUTF8StringEncoding error:nil], @"sibling file create failed");
            NSDictionary *manifest = EKManifest(target);
            Require(EKRestoreRecordedTarget(target, manifest, &error), @"first exact target removal failed");
            Require(![NSFileManager.defaultManager fileExistsAtPath:target] &&
                    [NSFileManager.defaultManager fileExistsAtPath:siblingFile],
                    @"first removal touched a sibling");
            failSync = YES;
            Require(!EKFinishRecordedRestore([@[receipt] mutableCopy], 0, YES, &error),
                    @"mirror failure was accepted");
            Require([NSFileManager.defaultManager fileExistsAtPath:JournalPath()],
                    @"failed mirror sync removed the journal");
            BOOL present = NO;
            error = nil;
            Require([EKCurrentReceipts(&present, &error) isEqualToArray:@[receipt]] && present,
                    @"mirror failure lost the confirmed journal");
            failSync = NO;
            Require(EKRestoreRecordedTarget(target, manifest, &error),
                    @"missing target could not complete exact retry");
            Require(EKFinishRecordedRestore([@[receipt] mutableCopy], 0, YES, &error),
                    error.localizedDescription ?: @"retry receipt cleanup failed");
            Require(![NSFileManager.defaultManager fileExistsAtPath:JournalPath()] &&
                    [EKCurrentReceipts(NULL, &error) count] == 0 &&
                    [[NSString stringWithContentsOfFile:siblingFile encoding:NSUTF8StringEncoding error:nil]
                     isEqualToString:@"foreign"], @"retry failed or altered sibling");
            puts("PASS: mirror failure retries an absent target and preserves siblings");
            return 0;
        }
        if ([mode isEqualToString:@"stale-identical-mirror"]) {
            Require(EKPublishJournal(receipt, &error), @"journal publish failed");
            [NSUserDefaults.standardUserDefaults setObject:@[receipt] forKey:ReceiptKey];
            Require([NSUserDefaults.standardUserDefaults synchronize], @"receipt mirror setup failed");
            NSString *missing = [parent stringByAppendingPathComponent:@"never-created"];
            Require(EKRestoreRecordedTarget(missing, receipt[@"manifest"], &error),
                    @"absent target retry failed");
            Require(EKFinishRecordedRestore([@[receipt] mutableCopy], 0, YES, &error),
                    error.localizedDescription ?: @"stale mirror cleanup failed");
            Require([EKCurrentReceipts(NULL, &error) count] == 0,
                    @"stale mirror blocked recovery");
            puts("PASS: identical stale mirror and absent target recover");
            return 0;
        }
        if ([mode isEqualToString:@"truncated-target"]) {
            NSString *descriptors = [parent stringByAppendingPathComponent:@"descriptors"];
            NSString *target = [descriptors stringByAppendingPathComponent:@"recorded"];
            NSString *sibling = [descriptors stringByAppendingPathComponent:@"foreign"];
            Require([NSFileManager.defaultManager createDirectoryAtPath:target withIntermediateDirectories:YES
                                                              attributes:nil error:nil], @"target create failed");
            Require([NSFileManager.defaultManager createDirectoryAtPath:sibling withIntermediateDirectories:NO
                                                              attributes:nil error:nil], @"sibling create failed");
            for (NSString *name in @[@"a", @"b", @"c", @"d"]) {
                Require([@"complete payload" writeToFile:[target stringByAppendingPathComponent:name]
                                        atomically:YES encoding:NSUTF8StringEncoding error:nil],
                        @"target file create failed");
            }
            NSString *siblingFile = [sibling stringByAppendingPathComponent:@"untouched"];
            Require([@"foreign" writeToFile:siblingFile atomically:YES
                                encoding:NSUTF8StringEncoding error:nil], @"sibling file create failed");
            NSDictionary *manifest = EKManifest(target);
            Require(manifest.count == 4, @"complete target manifest failed");
            NSString *partial = [target stringByAppendingPathComponent:@"a"];
            Require(truncate(partial.fileSystemRepresentation, 1) == 0, @"target truncate failed");
            Require(!EKRestoreRecordedTarget(target, manifest, &error) && error != nil,
                    @"truncated target was removed");
            Require([NSFileManager.defaultManager fileExistsAtPath:partial] &&
                    [[NSString stringWithContentsOfFile:siblingFile encoding:NSUTF8StringEncoding error:nil]
                     isEqualToString:@"foreign"], @"rejected restore changed target or sibling");
            puts("PASS: truncated descriptor file requires review and preserves sibling");
            return 0;
        }
        if ([mode isEqualToString:@"orphan-budget"]) {
            Require(mkdir(root.fileSystemRepresentation, 0700) == 0, @"root create failed");
            for (NSUInteger index = 0; index < EKMaximumOrphanTemps; index++) {
                NSString *name = [NSString stringWithFormat:@".pending-%lu", (unsigned long)index];
                Require([@"partial" writeToFile:[root stringByAppendingPathComponent:name]
                                     atomically:NO encoding:NSUTF8StringEncoding error:nil],
                        @"temporary file create failed");
            }
            Require(!EKPublishJournal(receipt, &error), @"unbounded orphan files were accepted");
            Require(![NSFileManager.defaultManager fileExistsAtPath:JournalPath()],
                    @"orphan cap published a receipt");
            puts("PASS: interrupted temporary files have a storage cap");
            return 0;
        }
        if ([mode isEqualToString:@"manifest-budget"]) {
            NSString *descriptor = [parent stringByAppendingPathComponent:@"oversized-descriptor"];
            Require(mkdir(descriptor.fileSystemRepresentation, 0700) == 0,
                    @"descriptor create failed");
            for (NSUInteger index = 0; index <= EKMaximumManifestEntries; index++) {
                NSString *file = [descriptor stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"%04lu", (unsigned long)index]];
                int fd = open(file.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0600);
                Require(fd >= 0 && close(fd) == 0, @"manifest file create failed");
            }
            Require(EKManifest(descriptor) == nil,
                    @"oversized descriptor manifest was fully accepted");
            puts("PASS: oversized descriptor manifest stops at entry cap");
            return 0;
        }
        Require(NO, @"unknown mode");
    }
}
