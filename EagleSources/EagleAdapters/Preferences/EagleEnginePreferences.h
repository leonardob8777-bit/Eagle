#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT id _Nullable EagleEnginePreferenceValue(NSUserDefaults *defaults, NSString *key);
FOUNDATION_EXPORT void EagleMigrateEnginePreferences(NSUserDefaults *defaults);
FOUNDATION_EXPORT NSString * _Nullable EagleEnginePreferenceString(NSUserDefaults *defaults, NSString *key);
FOUNDATION_EXPORT void EagleSetEnginePreference(NSUserDefaults *defaults, NSString *key, id value);
FOUNDATION_EXPORT void EagleRemoveEnginePreference(NSUserDefaults *defaults, NSString *key);

NS_ASSUME_NONNULL_END
