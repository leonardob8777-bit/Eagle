#import <Foundation/Foundation.h>
#include <assert.h>
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <stdio.h>

/* SCALAR_HELPERS */

static NSString *const StoreKey = @"eagle.engine.preferences.v1";

// This observable receiver deliberately implements just the defaults methods
// the real adapter needs. Separate processes below also use real suite defaults.
@interface ObservedDefaults : NSObject
@property(nonatomic) NSMutableDictionary *values;
@property(nonatomic) NSMutableArray<NSString *> *writtenKeys;
@property(nonatomic) NSMutableArray<NSDictionary *> *publications;
@property(nonatomic) NSUInteger dictionaryReads;
@property(nonatomic) NSUInteger legacyReads;
@property(nonatomic) NSDictionary *mutationAfterSnapshot;
@end
@implementation ObservedDefaults
- (instancetype)init {
    self = [super init];
    if (self) { _values = [NSMutableDictionary dictionary]; _writtenKeys = [NSMutableArray array]; _publications = [NSMutableArray array]; }
    return self;
}
- (id)objectForKey:(NSString *)key {
    if ([key hasPrefix:@"lara."]) self.legacyReads++;
    return self.values[key];
}
- (NSDictionary *)dictionaryRepresentation {
    self.dictionaryReads++;
    NSDictionary *snapshot = [self.values copy];
    if (self.mutationAfterSnapshot != nil) {
        [self.values addEntriesFromDictionary:self.mutationAfterSnapshot];
        self.mutationAfterSnapshot = nil;
    }
    return snapshot;
}
- (void)setObject:(id)value forKey:(NSString *)key {
    assert(value != nil);
    self.values[key] = [value copy];
    [self.writtenKeys addObject:key];
    [self.publications addObject:[self.values copy]];
}
@end

static NSUserDefaults *defaults(ObservedDefaults *observed) { return (id)observed; }
static NSDictionary *legacyValues(void) {
    return @{
        @"lara.kernprocoff": @0, @"lara.allprocoff": @(0xfffffff007004000ULL),
        @"lara.rootvnodeoff": @3, @"lara.kernelcache_path": @"/scratch/kernelcache",
        @"lara.kernelcache_size": @42, @"lara.kernproc_size": @6,
        @"lara.mac_proc_enforce_off": @NO,
        @"lara.kernelcache.runtime_identity": @"TestDevice/TestBuild",
        @"lara.offset.runtime_identity": @"TestDevice/TestBuild", @"lara.t1sz_boot": @17,
        @"lara.offset.t1sz_boot": @19, @"lara.offset.unknown_future_offset": @(UINT64_MAX),
        @"lara.offset.string": @"retain", @"lara.offset.data": [@"bytes" dataUsingEncoding:NSUTF8StringEncoding],
        @"lara.offset.date": [NSDate dateWithTimeIntervalSince1970:1700000000],
        @"lara.offset.array": @[@0, @NO, @"item"], @"lara.offset.dictionary": @{@"nested": @YES},
        @"lara.other.unrelated": @"keep outside", @"ordinary.preference": @"keep outside",
    };
}
static void requireLegacyUntouched(ObservedDefaults *observed, NSDictionary *before) {
    for (NSString *key in before) assert([observed.values[key] isEqual:before[key]]);
}
static void testImportAndPublication(void) {
    ObservedDefaults *observed = [ObservedDefaults new];
    NSDictionary *legacy = legacyValues(); [observed.values addEntriesFromDictionary:legacy];
    EagleMigrateEnginePreferences(defaults(observed));
    NSDictionary *state = observed.values[StoreKey];
    assert(state.count == legacy.count - 2);
    for (NSString *key in legacy) {
        if ([key hasPrefix:@"lara."] && ![key isEqualToString:@"lara.other.unrelated"]) {
            assert([state[[key substringFromIndex:5]] isEqual:legacy[key]]);
        }
    }
    assert([observed.writtenKeys isEqual:@[StoreKey]]);
    assert(observed.dictionaryReads == 1 && observed.legacyReads == 0);
    assert([observed.publications.firstObject[StoreKey] isEqual:state]);
    requireLegacyUntouched(observed, legacy);
    EagleMigrateEnginePreferences(defaults(observed));
    (void)EagleEnginePreferenceValue(defaults(observed), @"kernprocoff");
    assert(observed.writtenKeys.count == 1);
    observed.values[@"lara.offset.new_after_migration"] = @999;
    assert(EagleEnginePreferenceValue(defaults(observed), @"offset.new_after_migration") == nil);
    puts("PASS: complete allowlist and unknown offset import, property-list types, false/zero, unchanged legacy and one complete publication");
}
static void testCoherentSnapshot(void) {
    ObservedDefaults *observed = [ObservedDefaults new];
    observed.values[@"lara.kernprocoff"] = @1;
    observed.values[@"lara.offset.local32"] = @2;
    observed.mutationAfterSnapshot = @{@"lara.kernprocoff": @10, @"lara.offset.local32": @20};
    EagleMigrateEnginePreferences(defaults(observed));
    NSDictionary *state = observed.values[StoreKey];
    assert([state[@"kernprocoff"] isEqual:@1] && [state[@"offset.local32"] isEqual:@2]);
    assert([observed.values[@"lara.kernprocoff"] isEqual:@10]);
    assert([observed.values[@"lara.offset.local32"] isEqual:@20]);
    assert(observed.dictionaryReads == 1 && observed.legacyReads == 0 && observed.writtenKeys.count == 1);
    puts("PASS: fixed and dynamic legacy keys come from the same captured defaults snapshot");
}
static void testCurrentAuthority(void) {
    NSArray *roots = @[@{}, @{@"kernprocoff": @7}, @"malformed", @NO, @0, @[], [NSData data]];
    for (id root in roots) {
        ObservedDefaults *observed = [ObservedDefaults new];
        observed.values[@"lara.kernprocoff"] = @42; observed.values[StoreKey] = root;
        EagleMigrateEnginePreferences(defaults(observed));
        id value = EagleEnginePreferenceValue(defaults(observed), @"kernprocoff");
        id expected = [root isKindOfClass:NSDictionary.class] ? root[@"kernprocoff"] : nil;
        assert(value == expected || [value isEqual:expected]);
        assert(observed.writtenKeys.count == 0 && [observed.values[StoreKey] isEqual:root]);
        EagleSetEnginePreference(defaults(observed), @"custom", @0);
        assert([EagleEnginePreferenceValue(defaults(observed), @"custom") isEqual:@0]);
        assert([observed.values[@"lara.kernprocoff"] isEqual:@42]);
        EagleRemoveEnginePreference(defaults(observed), @"custom");
        if (![root isKindOfClass:NSDictionary.class] || [(NSDictionary *)root count] == 0) {
            assert([observed.values[StoreKey] isEqual:@{}]);
            assert(EagleEnginePreferenceValue(defaults(observed), @"kernprocoff") == nil);
        }
    }
    ObservedDefaults *empty = [ObservedDefaults new];
    EagleRemoveEnginePreference(defaults(empty), @"not present");
    assert([empty.values[StoreKey] isEqual:@{}]);
    empty.values[@"lara.kernprocoff"] = @55;
    assert(EagleEnginePreferenceValue(defaults(empty), @"kernprocoff") == nil);
    puts("PASS: current dictionary, empty and malformed roots remain authoritative; set/remove preserve legacy and empty authority");
}
static void testStringsAndScalars(void) {
    ObservedDefaults *observed = [ObservedDefaults new];
    [observed.values addEntriesFromDictionary:legacyValues()];
    fixtureDefaults = defaults(observed); fixtureIdentity = @"TestDevice/TestBuild";
    assert(identitymatches(fixtureDefaults, @"offset.runtime_identity"));
    fixtureIdentity = @"OtherDevice/OtherBuild";
    assert(!identitymatches(fixtureDefaults, @"offset.runtime_identity"));
    fixtureIdentity = @"";
    assert(!identitymatches(fixtureDefaults, @"offset.runtime_identity"));
    fixtureIdentity = nil;
    assert(!identitymatches(fixtureDefaults, @"offset.runtime_identity"));
    assert(loadkernproc() == 0 && loadallproc() == 0xfffffff007004000ULL);

    t1sz_boot = 0; assert(loadt1szboot(fixtureDefaults) && t1sz_boot == 17);
    assert(!loadt1szboot(fixtureDefaults) && t1sz_boot == 17);
    EagleRemoveEnginePreference(fixtureDefaults, @"t1sz_boot");
    assert(loadt1szboot(fixtureDefaults) && t1sz_boot == 19);
    EagleSetEnginePreference(fixtureDefaults, @"t1sz_boot", @0);
    assert(loadt1szboot(fixtureDefaults) && t1sz_boot == 0);
    EagleRemoveEnginePreference(fixtureDefaults, @"t1sz_boot");
    EagleRemoveEnginePreference(fixtureDefaults, @"offset.t1sz_boot");
    t1sz_boot = 7; assert(!loadt1szboot(fixtureDefaults) && t1sz_boot == 7);

    uint32_t small = 5; off32entry entry32 = {"local32", &small};
    EagleSetEnginePreference(fixtureDefaults, @"offset.local32", @0);
    assert(loadoff32(fixtureDefaults, &entry32) && small == 0);
    assert(!loadoff32(fixtureDefaults, &entry32));
    small = 123; saveoff32(fixtureDefaults, &entry32);
    assert([EagleEnginePreferenceValue(fixtureDefaults, @"offset.local32") isEqual:@123]);
    uint64_t wide = 1; off64entry entry64 = {"local64", &wide};
    EagleSetEnginePreference(fixtureDefaults, @"offset.local64", @(UINT64_MAX));
    assert(loadoff64(fixtureDefaults, &entry64) && wide == UINT64_MAX);
    wide = 321; saveoff64(fixtureDefaults, &entry64);
    assert([EagleEnginePreferenceValue(fixtureDefaults, @"offset.local64") isEqual:@321]);
    NSArray *values = @[@"string", @YES, @NO, @0, @42, @1.5, [NSData data], @[], @{}, [NSDate date]];
    for (id value in values) {
        EagleSetEnginePreference(fixtureDefaults, @"string-test", value);
        NSString *actual = EagleEnginePreferenceString(fixtureDefaults, @"string-test");
        NSString *expected = [value isKindOfClass:NSString.class] ? value :
            ([value isKindOfClass:NSNumber.class] ? [value stringValue] : nil);
        assert(actual == expected || [actual isEqualToString:expected]);
    }
    puts("PASS: actual identity and scalar persistence helpers preserve identity rejection, T1 precedence, zero values and number/string coercion");
}
static void testConcurrentMutations(void) {
    ObservedDefaults *observed = [ObservedDefaults new];
    observed.values[@"lara.kernprocoff"] = @55;
    EagleMigrateEnginePreferences(defaults(observed));
    dispatch_apply(8, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t producer) {
        for (NSUInteger index = 0; index < 16; index++) {
            NSString *key = [NSString stringWithFormat:@"concurrent.%zu.%lu", producer, (unsigned long)index];
            EagleSetEnginePreference(defaults(observed), key, @(index));
        }
    });
    assert([(NSDictionary *)observed.values[StoreKey] count] == 129);
    dispatch_apply(8, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t producer) {
        for (NSUInteger index = 0; index < 16; index += 2) {
            NSString *key = [NSString stringWithFormat:@"concurrent.%zu.%lu", producer, (unsigned long)index];
            EagleRemoveEnginePreference(defaults(observed), key);
        }
    });
    NSDictionary *state = observed.values[StoreKey];
    assert(state.count == 65 && [state[@"kernprocoff"] isEqual:@55]);
    for (NSUInteger producer = 0; producer < 8; producer++) for (NSUInteger index = 0; index < 16; index++) {
        NSString *key = [NSString stringWithFormat:@"concurrent.%lu.%lu", (unsigned long)producer, (unsigned long)index];
        assert(index % 2 == 0 ? state[key] == nil : [state[key] isEqual:@(index)]);
    }
    for (NSString *key in observed.writtenKeys) assert([key isEqualToString:StoreKey]);
    assert([observed.values[@"lara.kernprocoff"] isEqual:@55]);
    puts("PASS: eight concurrent producers retain all 128 writes and 64 removals without touching legacy keys");
}
static void suitePhase(NSString *phase, NSString *suite) {
    NSUserDefaults *store = [[NSUserDefaults alloc] initWithSuiteName:suite];
    assert(store != nil);
    if ([phase isEqualToString:@"cleanup"]) {
        [store removePersistentDomainForName:suite]; assert([store synchronize]); return;
    }
    if ([phase isEqualToString:@"seed"]) {
        [store removePersistentDomainForName:suite];
        for (NSString *key in legacyValues()) [store setObject:legacyValues()[key] forKey:key];
        EagleMigrateEnginePreferences(store);
        assert([EagleEnginePreferenceValue(store, @"offset.unknown_future_offset") unsignedLongLongValue] == UINT64_MAX);
        assert([store synchronize]);
        puts("PASS: isolated real suite publishes complete imported state");
    } else if ([phase isEqualToString:@"two-instances"]) {
        NSUserDefaults *other = [[NSUserDefaults alloc] initWithSuiteName:suite];
        assert(other != store);
        NSUInteger baseline = [store dictionaryForKey:StoreKey].count;
        dispatch_apply(8, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t producer) {
            NSUserDefaults *receiver = producer % 2 == 0 ? store : other;
            for (NSUInteger index = 0; index < 16; index++) {
                NSString *key = [NSString stringWithFormat:@"shared-suite.%zu.%lu", producer, (unsigned long)index];
                EagleSetEnginePreference(receiver, key, @(index));
            }
        });
        assert([store dictionaryForKey:StoreKey].count == baseline + 128);
        assert([[store dictionaryForKey:StoreKey] isEqual:[other dictionaryForKey:StoreKey]]);
        dispatch_apply(8, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t producer) {
            NSUserDefaults *receiver = producer % 2 == 0 ? other : store;
            for (NSUInteger index = 0; index < 16; index++) {
                NSString *key = [NSString stringWithFormat:@"shared-suite.%zu.%lu", producer, (unsigned long)index];
                EagleRemoveEnginePreference(receiver, key);
            }
        });
        assert([store dictionaryForKey:StoreKey].count == baseline);
        assert([[store dictionaryForKey:StoreKey] isEqual:[other dictionaryForKey:StoreKey]]);
        assert([store synchronize]);
        puts("PASS: two actual defaults instances sharing a suite retain 128 concurrent writes and removals");
    } else if ([phase isEqualToString:@"clear"]) {
        assert([EagleEnginePreferenceValue(store, @"allprocoff") unsignedLongLongValue] == 0xfffffff007004000ULL);
        assert([EagleEnginePreferenceValue(store, @"offset.unknown_future_offset") unsignedLongLongValue] == UINT64_MAX);
        NSDictionary *state = [store dictionaryForKey:StoreKey];
        assert(state.count == legacyValues().count - 2);
        for (NSString *key in state) EagleRemoveEnginePreference(store, key);
        assert([[store dictionaryForKey:StoreKey] isEqual:@{}]);
        assert([store synchronize]);
        puts("PASS: second process reads persisted values and preserves an empty dictionary after clear");
    } else {
        assert([phase isEqualToString:@"reopen"]);
        assert([[store dictionaryForKey:StoreKey] isEqual:@{}]);
        assert(EagleEnginePreferenceValue(store, @"kernprocoff") == nil);
        assert(EagleEnginePreferenceValue(store, @"offset.unknown_future_offset") == nil);
        for (NSString *key in legacyValues()) assert([[store objectForKey:key] isEqual:legacyValues()[key]]);
        puts("PASS: third process never resurrects retained legacy preferences after clear");
    }
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc >= 2);
        NSString *phase = [NSString stringWithUTF8String:argv[1]];
        if ([phase isEqualToString:@"observed"]) {
            testImportAndPublication(); testCoherentSnapshot(); testCurrentAuthority(); testStringsAndScalars(); testConcurrentMutations();
        } else {
            assert(argc == 3); suitePhase(phase, [NSString stringWithUTF8String:argv[2]]);
        }
    }
    return 0;
}
