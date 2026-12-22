#!/usr/bin/env python3
"""Exercise Aura's own background capsule in a headless UIKit Simulator fixture.

This runs no Eagle app, remote calls or device mutation. It extracts the pure
production CGRect helper and visual rollback control flow. Only the latter's
transport primitives are replaced by local UIView adapters. It checks drawing,
ordering, autoresizing, rollback and removal, not remote transport or physical
Apply/Restore. A booted Simulator UUID is required through --simulator or
EAGLE_TEST_SIMULATOR.
"""
from pathlib import Path
import argparse
import os
import platform
import subprocess
import tempfile
import uuid


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "EagleSources/kexploit/pe/rc.m"


def declaration(source, marker):
    assert source.count(marker) == 1, f"Expected one pure geometry helper: {marker}"
    start = source.index(marker)
    opening = source.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


FIXTURE = r'''
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

__GEOMETRY__

__TAGS__

// The production rollback body runs unchanged. This local-only context maps
// its small selector set to real UIKit, without linking Eagle or its access
// implementation. It cannot establish remote transport/budget behavior.
@interface RemoteCall : NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end

static struct { bool cleanupBudgetExceeded; } gEagleRuntimeCache;
static int cleanupDepth;

static uint64_t objectID(id object) { return (uint64_t)(__bridge void *)object; }
static id localObject(uint64_t object) { return (__bridge id)(void *)(uintptr_t)object; }

static void eagle_cleanup_scope_begin(RemoteCall *proc) { (void)proc; cleanupDepth++; }
static void eagle_cleanup_scope_end(RemoteCall *proc) { (void)proc; cleanupDepth--; }
static void eagle_island_trace(const char *stage, const char *format, ...) { (void)stage; (void)format; }

static bool eagle_main_send(RemoteCall *proc, uint64_t object, const char *selector,
                           uint64_t first, uint64_t second, uint64_t third, uint64_t fourth) {
    (void)second; (void)third; (void)fourth;
    if (!object || !proc.healthy || proc.lastCallTimedOut) return false;
    UIView *view = localObject(object);
    if (!strcmp(selector, "removeFromSuperview")) [view removeFromSuperview];
    else if (!strcmp(selector, "addSubview:")) [view addSubview:localObject(first)];
    else if (!strcmp(selector, "setTag:")) view.tag = (NSInteger)first;
    else if (!strcmp(selector, "sendSubviewToBack:")) [view sendSubviewToBack:localObject(first)];
    else if (!strcmp(selector, "bringSubviewToFront:")) [view bringSubviewToFront:localObject(first)];
    else { NSCAssert(NO, @"Unexpected local send adapter: %s", selector); return false; }
    return true;
}

static uint64_t eagle_main_read(RemoteCall *proc, uint64_t object, const char *selector,
                               uint64_t first, uint64_t second, uint64_t third, uint64_t fourth,
                               bool *read) {
    (void)second; (void)third; (void)fourth;
    *read = false;
    if (!object || !proc.healthy || proc.lastCallTimedOut) return 0;
    UIView *view = localObject(object);
    uint64_t value = 0;
    if (!strcmp(selector, "superview")) value = objectID(view.superview);
    else if (!strcmp(selector, "viewWithTag:")) value = objectID([view viewWithTag:(NSInteger)first]);
    else if (!strcmp(selector, "isDescendantOfView:")) value = [view isDescendantOfView:localObject(first)];
    else { NSCAssert(NO, @"Unexpected local read adapter: %s", selector); return 0; }
    *read = true;
    return value;
}

static bool eagle_island_tag_is_absent(RemoteCall *proc, uint64_t parent, NSInteger tag) {
    bool read = false;
    uint64_t found = eagle_main_read(proc, parent, "viewWithTag:", (uint64_t)tag, 0, 0, 0, &read);
    return read && !found;
}

__ROLLBACK__

static void closeValue(CGFloat actual, CGFloat expected, NSString *message) {
    NSCAssert(isfinite(actual) && fabs(actual - expected) <= 0.0001, @"%@ (%g != %g)", message, actual, expected);
}

static void sameRect(CGRect actual, CGRect expected, NSString *message) {
    closeValue(actual.origin.x, expected.origin.x, message);
    closeValue(actual.origin.y, expected.origin.y, message);
    closeValue(actual.size.width, expected.size.width, message);
    closeValue(actual.size.height, expected.size.height, message);
}

static void resizedRect(CGRect actual, CGRect expected, NSString *message) {
    // UIView rounds autoresizing to the display's pixel grid. Match the
    // production half-point read-back tolerance, not bit-exact CGRect values.
    NSCAssert(fabs(actual.origin.x - expected.origin.x) <= 0.5 &&
        fabs(actual.origin.y - expected.origin.y) <= 0.5 &&
        fabs(actual.size.width - expected.size.width) <= 0.5 &&
        fabs(actual.size.height - expected.size.height) <= 0.5, @"%@", message);
}

// RGBA bytes from an actual CALayer rendering. Fixtures use an integer scale
// and sample far from anti-aliased curved edges and half-point boundaries.
static void pixel(UIView *root, int x, int y, int red, int green, int blue, NSString *message) {
    size_t width = (size_t)root.bounds.size.width, height = (size_t)root.bounds.size.height;
    unsigned char *bytes = calloc(width * height, 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(bytes, width, height, 8, width * 4,
        space, kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    NSCAssert(context != NULL, @"Bitmap allocation");
    [root.layer renderInContext:context];
    size_t offset = ((size_t)y * width + (size_t)x) * 4;
    NSCAssert(abs((int)bytes[offset] - red) <= 2 &&
              abs((int)bytes[offset + 1] - green) <= 2 &&
              abs((int)bytes[offset + 2] - blue) <= 2 && bytes[offset + 3] == 255,
        @"%@; sampled RGBA %u,%u,%u,%u", message,
        bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    free(bytes);
}

int main(void) { @autoreleasepool {
    NSCAssert([NSThread isMainThread], @"UIKit fixture on the main thread");
    const CGFloat height = 44.0;
    int cases = 0;
    for (CGFloat width = 100; width <= 420; width += 8) {
        for (CGFloat oldHeight = 30; oldHeight <= 180; oldHeight += 5) {
            for (int origin = -2; origin <= 2; origin++) {
                CGRect bounds = CGRectMake(origin * 3, origin * 2, width, oldHeight);
                CGRect actual = eagle_aura_gallery_capsule_frame(bounds);
                closeValue(actual.size.width, MAX(134, width), @"Owned capsule width");
                closeValue(actual.size.height, MAX(height, oldHeight + height - 39), @"Owned capsule height");
                closeValue(CGRectGetMidX(actual), CGRectGetMidX(bounds), @"Horizontal center");
                closeValue(CGRectGetMidY(actual), CGRectGetMidY(bounds), @"Vertical center");
                cases++;
            }
        }
    }

    UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 400, 240)];
    root.backgroundColor = UIColor.whiteColor;
    UIView *native = [[UIView alloc] initWithFrame:CGRectMake(133, 100.5, 134, 39)];
    native.backgroundColor = UIColor.blackColor;
    native.layer.cornerRadius = 19.5;
    native.layer.masksToBounds = NO;
    native.layer.borderColor = UIColor.magentaColor.CGColor;
    native.layer.borderWidth = 8;
    native.layer.shadowColor = UIColor.magentaColor.CGColor;
    native.layer.shadowOpacity = 1;
    native.layer.shadowRadius = 38;
    [root addSubview:native];

    UIView *foreground = [[UIView alloc] initWithFrame:CGRectMake(57, 14.5, 20, 10)];
    foreground.backgroundColor = UIColor.blueColor;
    foreground.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
        UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin |
        UIViewAutoresizingFlexibleBottomMargin;
    [native addSubview:foreground];
    CGRect nativeFrame = native.frame, nativeBounds = native.bounds, contentFrame = foreground.frame;
    CGAffineTransform nativeTransform = native.transform;

    UIView *aura = [[UIView alloc] initWithFrame:eagle_aura_gallery_capsule_frame(native.bounds)];
    aura.tag = 0x4541474c;
    aura.backgroundColor = UIColor.blackColor;
    aura.userInteractionEnabled = NO;
    aura.accessibilityElementsHidden = YES;
    aura.clipsToBounds = NO;
    aura.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    aura.layer.borderColor = UIColor.greenColor.CGColor;
    aura.layer.borderWidth = 8;
    aura.layer.cornerRadius = CGRectGetHeight(aura.bounds) / 2;
    aura.layer.zPosition = -1;
    [native addSubview:aura];
    [native sendSubviewToBack:aura];
    [root layoutIfNeeded];

    sameRect(native.frame, nativeFrame, @"Native frame unchanged on install");
    sameRect(native.bounds, nativeBounds, @"Native bounds unchanged on install");
    NSCAssert(CGAffineTransformEqualToTransform(native.transform, nativeTransform), @"Native transform unchanged");
    sameRect(foreground.frame, contentFrame, @"Content frame unchanged on install");
    NSCAssert(native.subviews.firstObject == aura && native.subviews.lastObject == foreground,
        @"Owned decoration behind content");
    NSCAssert(aura.layer.zPosition == -1 && foreground.layer.zPosition == 0 &&
        !aura.userInteractionEnabled && aura.accessibilityElementsHidden && !aura.clipsToBounds,
        @"Background decoration has no touch or accessibility surface");
    NSCAssert(aura.autoresizingMask == 18, @"UIView flexible width and height use mask 18");
    NSCAssert([root hitTest:CGPointMake(200, 120) withEvent:nil] == foreground &&
        [aura hitTest:CGPointMake(20, 20) withEvent:nil] == nil,
        @"Activity content receives touches and the decoration never intercepts them");
    closeValue(aura.frame.size.width, 134, @"Applied compact capsule width");
    closeValue(aura.frame.size.height, height, @"Applied compact capsule height");
    closeValue(aura.frame.size.width * 3.0, 402, @"Gallery-sized screenshot width at 3x");
    closeValue(aura.frame.size.height * 3.0, 132, @"Gallery-sized screenshot height at 3x");
    NSCAssert(fabs(aura.frame.size.width * 3.0 - 401.0) <= 1.0 &&
        fabs(aura.frame.size.height * 3.0 - 132.0) < 0.0001,
        @"Applied Gallery screenshot body is 401x132 pixels; width tolerance is one pixel");

    pixel(root, 200, 99, 0, 255, 0, @"Owned top border is visible above the native bounds");
    pixel(root, 200, 120, 0, 0, 255, @"Foreground remains above negative-z decoration");
    // Core Animation renders a parent's border above its sublayers, even when
    // the child is opaque. Negative z alone cannot hide the former inner pill.
    pixel(root, 137, 120, 255, 0, 255, @"Native border would produce a second capsule");
    native.layer.borderWidth = 0;
    native.layer.borderColor = NULL;
    native.layer.shadowOpacity = 0;
    native.layer.shadowRadius = 0;
    native.layer.shadowColor = NULL;
    pixel(root, 137, 120, 0, 255, 0, @"Neutral native style leaves only the owned border");
    pixel(root, 145, 120, 0, 0, 0, @"Capsule interior remains black after native neutralization");
    pixel(root, 200, 99, 0, 255, 0, @"Owned outer capsule remains after native style neutralization");
    pixel(root, 200, 120, 0, 0, 255, @"Neutralization preserves activity content");

    native.frame = CGRectMake(35, 70, 330, 100);
    [root layoutIfNeeded];
    resizedRect(aura.frame, eagle_aura_gallery_capsule_frame(native.bounds), @"Decoration follows native expansion");
    pixel(root, 200, 120, 0, 0, 255, @"Expanded activity content remains visible");
    native.frame = nativeFrame;
    [root layoutIfNeeded];
    resizedRect(aura.frame, eagle_aura_gallery_capsule_frame(native.bounds), @"Decoration contracts back to compact size");
    resizedRect(foreground.frame, contentFrame, @"Content returns with native contraction");
    [aura removeFromSuperview];
    NSCAssert(aura.superview == nil && native.subviews.count == 1 && native.subviews.firstObject == foreground,
        @"Removing owned decoration preserves the native content hierarchy");
    sameRect(native.frame, nativeFrame, @"Native frame unchanged on removal");
    sameRect(native.bounds, nativeBounds, @"Native bounds unchanged on removal");
    pixel(root, 200, 99, 255, 255, 255, @"Owned top border is removed completely");
    pixel(root, 137, 120, 0, 0, 0, @"Restored native capsule is black");
    pixel(root, 200, 120, 0, 0, 255, @"Restore preserves activity content");

    RemoteCall *proc = [RemoteCall new];
    proc.healthy = YES;
    // Failed Gallery candidate under the window while the previous Aura is
    // still nested in the native background. Real recursive viewWithTag:
    // must resolve the committed child after production rollback resets tags.
    aura.tag = kEagleIslandAuraRollbackTag;
    [native addSubview:aura];
    [native sendSubviewToBack:aura];
    UIView *candidate = [[UIView alloc] initWithFrame:CGRectZero];
    candidate.tag = kEagleIslandAuraStagingTag;
    [root addSubview:candidate];
    NSCAssert(eagle_rollback_island_fallback_candidate(proc, objectID(root), objectID(candidate),
        objectID(aura), objectID(native), true), @"Nested intact predecessor rolls back");
    NSCAssert(candidate.superview == nil && aura.superview == native &&
        native.subviews.firstObject == aura && native.subviews.lastObject == foreground &&
        aura.layer.zPosition == -1 && [root viewWithTag:kEagleIslandAuraTag] == aura,
        @"Rollback preserves the original nested parent and negative-z ordering");
    sameRect(native.frame, nativeFrame, @"Nested rollback does not resize native content");
    pixel(root, 200, 99, 0, 255, 0, @"Nested Aura remains visible after candidate failure");
    pixel(root, 200, 120, 0, 0, 255, @"Nested rollback preserves visible activity content");

    // Same failure after the predecessor has already been detached: it must
    // return to the retained original parent, never to the candidate's window.
    [aura removeFromSuperview];
    aura.tag = kEagleIslandAuraRollbackTag;
    candidate.tag = kEagleIslandAuraStagingTag;
    [root addSubview:candidate];
    NSCAssert(eagle_rollback_island_fallback_candidate(proc, objectID(root), objectID(candidate),
        objectID(aura), objectID(native), true), @"Detached nested predecessor rolls back");
    NSCAssert(aura.superview == native && aura.superview != root && candidate.superview == nil &&
        native.subviews.firstObject == aura && native.subviews.lastObject == foreground &&
        aura.layer.zPosition == -1 && [root viewWithTag:kEagleIslandAuraTag] == aura,
        @"Detached predecessor returns behind content in its original surface");
    pixel(root, 200, 120, 0, 0, 255, @"Reattached background cannot cover activity content");
    NSCAssert([root hitTest:CGPointMake(200, 120) withEvent:nil] == foreground,
        @"Reattached decoration preserves activity touch routing");

    // This next removal is explicitly a UIKit semantic check, not extraction
    // or execution of the production Restore/transport implementation.
    UIView *recursiveMatch = [root viewWithTag:kEagleIslandAuraTag];
    NSCAssert(recursiveMatch == aura, @"Root lookup discovers the nested owned decoration");
    [recursiveMatch removeFromSuperview];
    NSCAssert([root viewWithTag:kEagleIslandAuraTag] == nil && native.superview == root &&
        native.subviews.count == 1 && native.subviews.firstObject == foreground,
        @"Recursive tag removal removes only the owned child");

    // The historical direct Gallery overlay keeps foreground ordering.
    UIView *direct = [[UIView alloc] initWithFrame:CGRectZero];
    direct.tag = kEagleIslandAuraRollbackTag;
    direct.layer.zPosition = 2000;
    [root addSubview:direct];
    [root sendSubviewToBack:direct];
    candidate.tag = kEagleIslandAuraStagingTag;
    [root addSubview:candidate];
    NSCAssert(eagle_rollback_island_fallback_candidate(proc, objectID(root), objectID(candidate),
        objectID(direct), objectID(root), false), @"Direct foreground predecessor rolls back");
    NSCAssert(direct.superview == root && root.subviews.lastObject == direct &&
        direct.layer.zPosition == 2000 && candidate.superview == nil &&
        [root viewWithTag:kEagleIslandAuraTag] == direct,
        @"Historical direct Gallery remains in front");
    [direct removeFromSuperview];

    // A stale original parent outside this root must not be treated as owned
    // or silently substituted with the window. Candidate removal is separate
    // from success: the real helper must return false for this situation.
    UIView *outside = [[UIView alloc] initWithFrame:CGRectZero];
    aura.tag = kEagleIslandAuraRollbackTag;
    [outside addSubview:aura];
    candidate.tag = kEagleIslandAuraStagingTag;
    [root addSubview:candidate];
    NSCAssert(!eagle_rollback_island_fallback_candidate(proc, objectID(root), objectID(candidate),
        objectID(aura), objectID(outside), true), @"External original parent is rejected");
    NSCAssert(candidate.superview == nil && aura.superview == outside &&
        aura.tag == kEagleIslandAuraRollbackTag && [root viewWithTag:kEagleIslandAuraTag] == nil &&
        native.subviews.count == 1 && native.subviews.firstObject == foreground,
        @"Rejected external parent does not relocate the predecessor or activity content");
    [aura removeFromSuperview];

    candidate.tag = kEagleIslandAuraStagingTag;
    [root addSubview:candidate];
    NSCAssert(eagle_rollback_island_fallback_candidate(proc, objectID(root), objectID(candidate),
        0, 0, false), @"Candidate with no predecessor rolls back to an empty owned slot");
    NSCAssert(candidate.superview == nil && cleanupDepth == 0 &&
        [root viewWithTag:kEagleIslandAuraStagingTag] == nil &&
        [root viewWithTag:kEagleIslandAuraRollbackTag] == nil,
        @"Every local rollback leaves the visual lifecycle balanced");
    pixel(root, 200, 120, 0, 0, 255, @"All rollback cases preserve activity content");
    printf("PASS: %d exact production geometry cases; real UIKit/CALayer pixels, 134x%.4f compact capsule, negative-z activity ordering, native-border neutralization, flexible expansion and owned-view removal\n", cases, height);
    printf("PASS: exact production visual rollback with local UIKit adapters; nested attached/detached, direct foreground, external-parent rejection, no predecessor; recursive owned-tag removal semantics\n");
    return 0;
} }
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", default=os.environ.get("EAGLE_TEST_SIMULATOR"),
                        help="Already booted iPhone Simulator UUID (no lifecycle changes)")
    args = parser.parse_args()
    if not args.simulator:
        parser.error("Pass --simulator UUID or set EAGLE_TEST_SIMULATOR to an already booted iPhone Simulator")
    simulator = str(uuid.UUID(args.simulator)).upper()
    source_text = SOURCE.read_text()
    geometry = declaration(source_text, "static CGRect eagle_aura_gallery_capsule_frame(")
    rollback = declaration(source_text, "static bool eagle_rollback_island_fallback_candidate(")
    tag_names = ("kEagleIslandAuraTag", "kEagleIslandAuraStagingTag", "kEagleIslandAuraRollbackTag")
    tags = "\n".join(line for line in source_text.splitlines()
                     if any(line.startswith(f"static const NSInteger {name} =") for name in tag_names))
    assert len(tags.splitlines()) == len(tag_names), "Expected one declaration of each visual lifecycle tag"
    fixture = FIXTURE.replace("__GEOMETRY__", geometry).replace("__ROLLBACK__", rollback).replace("__TAGS__", tags)
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"],
                                  text=True, timeout=15).strip()
    with tempfile.TemporaryDirectory(prefix="eagle-aura-background-layer-") as directory:
        source = Path(directory) / "Fixture.m"
        binary = Path(directory) / "verify"
        source.write_text(fixture)
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-fmodules", "-Werror", "-Wall", "-Wextra",
            "-target", f"{platform.machine()}-apple-ios16.0-simulator", "-isysroot", sdk,
            str(source), "-framework", "UIKit", "-framework", "Foundation",
            "-framework", "QuartzCore", "-framework", "CoreGraphics", "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run(["xcrun", "simctl", "spawn", simulator, str(binary)], check=True, timeout=55)
    print("PASS: isolated Simulator fixture only; no Eagle app or physical device access")


if __name__ == "__main__":
    main()
