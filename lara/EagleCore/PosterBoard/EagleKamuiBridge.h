#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Experimental, iOS 27 only. Every operation restores the App Group directory.
@interface EagleKamuiBridge : NSObject
+ (BOOL)hasUsableAppGroup;
+ (nullable NSDictionary<NSString *, id> *)accessWithError:(NSError **)error;
+ (nullable NSString *)installDescriptor:(NSURL *)descriptor
                                 provider:(NSString *)provider
                                    error:(NSError **)error;
+ (BOOL)restoreDescriptorAtPath:(NSString *)path error:(NSError **)error;
+ (nullable NSString *)latestInstalledDescriptorPath;
@end

NS_ASSUME_NONNULL_END
