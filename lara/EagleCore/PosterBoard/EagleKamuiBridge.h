#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Experimental, iOS 27 only. Every operation restores the App Group directory.
@interface EagleKamuiBridge : NSObject
+ (BOOL)hasUsableAppGroup;
+ (BOOL)hasSignedAppGroupEntitlement;
/// Read-only: records entitlement names and unverified container path candidates.
+ (NSDictionary<NSString *, id> *)diagnosticSnapshot;
/// Consumes a sandbox token, reads PosterBoard, and writes/removes one probe file.
+ (nullable NSDictionary<NSString *, id> *)verifyAccessWithError:(NSError **)error;
+ (nullable NSString *)installDescriptor:(NSURL *)descriptor
                                 provider:(NSString *)provider
                                    error:(NSError **)error;
+ (BOOL)restoreDescriptorAtPath:(NSString *)path error:(NSError **)error;
+ (nullable NSString *)latestInstalledDescriptorPath;
@end

NS_ASSUME_NONNULL_END
