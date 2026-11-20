#import "EagleEnginePreferences.h"
#import <dispatch/dispatch.h>

static NSString *const EagleEngineStoreKey = @"eagle.engine.preferences.v1";

static NSObject *EagleEngineLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

// One dictionary publishes the entire legacy family together. An existing
// dictionary (including empty) or malformed value is authoritative: a clear
// or partial repair must never resurrect old offsets from another namespace.
static NSDictionary *EagleEngineState(NSUserDefaults *defaults) {
    id current = [defaults objectForKey:EagleEngineStoreKey];
    if (current != nil) {
        return [current isKindOfClass:NSDictionary.class] ? current : @{};
    }

    NSArray<NSString *> *names = @[
        @"kernprocoff", @"allprocoff", @"rootvnodeoff", @"kernelcache_path",
        @"kernelcache_size", @"kernproc_size", @"mac_proc_enforce_off",
        @"kernelcache.runtime_identity", @"offset.runtime_identity", @"t1sz_boot",
    ];
    NSDictionary *all = defaults.dictionaryRepresentation;
    NSMutableDictionary *imported = [NSMutableDictionary dictionary];
    for (NSString *name in names) {
        id value = all[[@"lara." stringByAppendingString:name]];
        if (value != nil) imported[name] = value;
    }
    for (NSString *name in all) {
        if ([name hasPrefix:@"lara.offset."]) {
            imported[[name substringFromIndex:5]] = all[name];
        }
    }
    [defaults setObject:imported forKey:EagleEngineStoreKey];
    return imported;
}

void EagleMigrateEnginePreferences(NSUserDefaults *defaults) {
    @synchronized (EagleEngineLock()) {
        (void)EagleEngineState(defaults);
    }
}

id EagleEnginePreferenceValue(NSUserDefaults *defaults, NSString *key) {
    @synchronized (EagleEngineLock()) {
        return EagleEngineState(defaults)[key];
    }
}

NSString *EagleEnginePreferenceString(NSUserDefaults *defaults, NSString *key) {
    id value = EagleEnginePreferenceValue(defaults, key);
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

void EagleSetEnginePreference(NSUserDefaults *defaults, NSString *key, id value) {
    @synchronized (EagleEngineLock()) {
        NSMutableDictionary *state = [EagleEngineState(defaults) mutableCopy];
        state[key] = value;
        [defaults setObject:state forKey:EagleEngineStoreKey];
    }
}

void EagleRemoveEnginePreference(NSUserDefaults *defaults, NSString *key) {
    @synchronized (EagleEngineLock()) {
        NSMutableDictionary *state = [EagleEngineState(defaults) mutableCopy];
        [state removeObjectForKey:key];
        [defaults setObject:state forKey:EagleEngineStoreKey];
    }
}
