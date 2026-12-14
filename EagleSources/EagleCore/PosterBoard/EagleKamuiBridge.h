#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Experimental class-7 PosterBoard lease. Every operation restores the App Group directory.
@interface EagleKamuiBridge : NSObject
/// Idempotent, App Group-local repair of an interrupted temporary Caches link.
/// No class-7 query or PosterBoard access occurs during this call.
+ (BOOL)recoverInterruptedLeaseWithError:(NSError **)error;
+ (BOOL)hasUsableAppGroup;
+ (BOOL)hasSignedAppGroupEntitlement;
/// Read-only: records entitlement names and unverified container path candidates.
+ (NSDictionary<NSString *, id> *)diagnosticSnapshot;
/// Consumes a sandbox token, reads PosterBoard, and writes/removes one probe file.
+ (nullable NSDictionary<NSString *, id> *)verifyAccessWithError:(NSError **)error;
+ (nullable NSDictionary<NSString *, id> *)verifyWorseQueryAccessWithError:(NSError **)error;
+ (nullable NSString *)installDescriptor:(NSURL *)descriptor
                                 provider:(NSString *)provider
                                    error:(NSError **)error;
+ (nullable NSString *)installWorseQueryDescriptor:(NSURL *)descriptor
                                           provider:(NSString *)provider
                                              error:(NSError **)error;
+ (BOOL)restoreDescriptorAtPath:(NSString *)path error:(NSError **)error;
+ (BOOL)restoreWorseQueryDescriptorAtPath:(NSString *)path error:(NSError **)error;
+ (nullable NSString *)latestInstalledDescriptorPath;
+ (nullable NSString *)latestInstalledAdapterIdentifier;
@end

NS_ASSUME_NONNULL_END
