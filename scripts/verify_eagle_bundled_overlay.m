#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

@interface RemoteCall : NSObject
@end
@implementation RemoteCall
@end

static BOOL missingAsset, missingClass, missingWindow, pngFailure, helperFailure, allocationFailure, initializationFailure;
static BOOL existingView;
static NSUInteger imageReleases, helperCalls, removedViews, addedViews;
static NSData *fixturePNG;
static CGRect installedFrame;
static uint64_t tag, contentMode, clipping, interaction, hidden;
static NSString *requestedAsset;
static const NSInteger kFreakyDogTag = 0xD06;

@interface UIImage : NSObject
+ (instancetype)imageNamed:(NSString *)name;
@end
@implementation UIImage
+ (instancetype)imageNamed:(NSString *)name {
    requestedAsset = name;
    return missingAsset ? nil : [[self alloc] init];
}
@end

static NSData *UIImagePNGRepresentation(UIImage *image) { return image && !pngFailure ? fixturePNG : nil; }
static uint64_t remote_getClass(RemoteCall *proc, const char *name) {
    (void)proc;
    return missingClass ? 0 : strcmp(name, "UIImageView") == 0 ? 12 : 11;
}
static uint64_t remote_sel(RemoteCall *proc, const char *selector) { (void)proc; return (uint64_t)(uintptr_t)selector; }
static uint64_t remote_msg(RemoteCall *proc, uint64_t object, uint64_t selector, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    (void)proc; (void)b; (void)c; (void)d;
    const char *name = (const char *)(uintptr_t)selector;
    if (strcmp(name, "viewWithTag:") == 0) return existingView ? 41 : 0;
    if (strcmp(name, "initWithImage:") == 0) return initializationFailure ? 0 : object;
    if (strcmp(name, "release") == 0) { NSCAssert(object == 30, @"Wrong image released"); imageReleases++; }
    if (strcmp(name, "setTag:") == 0) tag = a;
    if (strcmp(name, "setContentMode:") == 0) contentMode = a;
    if (strcmp(name, "setClipsToBounds:") == 0) clipping = a;
    if (strcmp(name, "setUserInteractionEnabled:") == 0) interaction = a;
    if (strcmp(name, "setHidden:") == 0) hidden = a;
    return 0;
}
static uint64_t fixtureAlloc(RemoteCall *proc, uint64_t klass) { (void)proc; (void)klass; return allocationFailure ? 0 : 40; }
#define RemoteArbCall(proc, function, klass) fixtureAlloc(proc, klass)
static uint64_t freakywindow(RemoteCall *proc) { (void)proc; return missingWindow ? 0 : 20; }
static void freakyperform(RemoteCall *proc, uint64_t target, uint64_t selector, uint64_t argument) {
    (void)proc; (void)target; (void)argument;
    const char *name = (const char *)(uintptr_t)selector;
    if (strcmp(name, "removeFromSuperview") == 0) removedViews++;
    if (strcmp(name, "addSubview:") == 0) addedViews++;
}
static void remote_setCGRect(RemoteCall *proc, uint64_t object, uint64_t selector, CGRect frame) {
    (void)proc; (void)object; (void)selector; installedFrame = frame;
}
static uint64_t eagle_build_remote_image(RemoteCall *proc, NSData *bytes, const char *label) {
    (void)proc;
    helperCalls++;
    NSCAssert(strcmp(label, "eagle-overlay") == 0, @"Wrong image helper label");
    if (!bytes.length || helperFailure) return 0;
    NSCAssert([bytes isEqualToData:fixturePNG], @"Bundled image bytes changed");
    return 30;
}

/* ACTUAL_OVERLAY_FUNCTION */

static void reset(void) {
    missingAsset = missingClass = missingWindow = pngFailure = helperFailure = allocationFailure = initializationFailure = NO;
    existingView = NO;
    imageReleases = helperCalls = removedViews = addedViews = 0;
    requestedAsset = nil;
    installedFrame = CGRectZero;
    tag = contentMode = clipping = interaction = hidden = UINT64_MAX;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSCAssert(argc == 3, @"Expected both existing Eagle PNG variants");
        for (int i = 1; i < argc; i++) {
            fixturePNG = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[i]]];
            CGImageSourceRef image = CGImageSourceCreateWithData((__bridge CFDataRef)fixturePNG, NULL);
            NSCAssert(image && CGImageSourceGetCount(image) == 1, @"Invalid bundled image");
            CGImageRef decoded = CGImageSourceCreateImageAtIndex(image, 0, NULL);
            NSCAssert(decoded && CGImageGetWidth(decoded) > 0 && CGImageGetHeight(decoded) > 0, @"Bundled PNG did not decode");
            CGImageRelease(decoded); CFRelease(image);
        }
        RemoteCall *proc = [RemoteCall new];
        reset(); NSCAssert(enable_freaky_dog_overlay(nil) == 0 && helperCalls == 0, @"Nil process proceeded");
        reset(); missingClass = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && helperCalls == 0, @"Missing class proceeded");
        reset(); missingWindow = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && helperCalls == 0, @"Missing window proceeded");
        reset(); missingAsset = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && imageReleases == 0 && addedViews == 0, @"Missing image modified overlay");
        reset(); pngFailure = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && imageReleases == 0 && addedViews == 0, @"PNG failure modified overlay");
        reset(); helperFailure = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && imageReleases == 0 && addedViews == 0, @"Transfer failure modified overlay");
        reset(); allocationFailure = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && imageReleases == 1, @"Allocation failure leaked retained image");
        reset(); initializationFailure = YES; NSCAssert(enable_freaky_dog_overlay(proc) == 0 && imageReleases == 1, @"Initialization failure leaked retained image");
        for (int old = 0; old <= 1; old++) {
            reset(); existingView = old;
            NSCAssert(enable_freaky_dog_overlay(proc) == 40, @"Valid overlay failed");
            NSCAssert([requestedAsset isEqualToString:@"EagleBrandMark"] && helperCalls == 1 && imageReleases == 1, @"Wrong bundled acquisition or image ownership");
            NSCAssert(removedViews == (NSUInteger)old && addedViews == 1, @"Selective replacement changed");
            NSCAssert(CGRectEqualToRect(installedFrame, CGRectMake(24, 140, 180, 180)), @"Overlay geometry changed");
            NSCAssert(tag == kFreakyDogTag && contentMode == 1 && clipping == 1 && interaction == 0 && hidden == 0, @"Overlay view behavior changed");
        }
        puts("PASS: 10 simulated overlay acquisition/ownership/view cases; both existing PNG variants decode");
    }
    return 0;
}
