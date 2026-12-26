#import "EagleAuraSignatureFrames.h"
#include <math.h>

// Travel by arc length around the inset capsule: top, right semicircle,
// bottom, left semicircle. Circles keep every mark a dot at all phases.
static CGPoint EagleAuraSignaturePointOnCapsule(CGRect edge, CGFloat distance) {
    CGFloat radius = edge.size.height / 2;
    CGFloat straight = edge.size.width - edge.size.height;
    CGFloat semicircle = (CGFloat)M_PI * radius;
    CGFloat perimeter = 2 * (straight + semicircle);
    distance = fmod(distance, perimeter);
    CGFloat left = CGRectGetMinX(edge) + radius;
    CGFloat right = CGRectGetMaxX(edge) - radius;
    CGFloat centerY = CGRectGetMidY(edge);
    if (distance < straight) {
        return CGPointMake(left + distance, CGRectGetMinY(edge));
    }
    distance -= straight;
    if (distance < semicircle) {
        CGFloat angle = -(CGFloat)M_PI_2 + distance / radius;
        return CGPointMake(right + radius * cos(angle), centerY + radius * sin(angle));
    }
    distance -= semicircle;
    if (distance < straight) {
        return CGPointMake(right - distance, CGRectGetMaxY(edge));
    }
    distance -= straight;
    CGFloat angle = (CGFloat)M_PI_2 + distance / radius;
    return CGPointMake(left + radius * cos(angle), centerY + radius * sin(angle));
}

NSArray<UIImage *> *EagleAuraSignatureFrames(void) {
    static NSArray<UIImage *> *frames;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<UIImage *> *values = [NSMutableArray arrayWithCapacity:EagleAuraSignatureFrameCount];
        CGSize size = CGSizeMake(EAGLE_AURA_SIGNATURE_WIDTH, EAGLE_AURA_SIGNATURE_HEIGHT);
        const size_t width = (size_t)(size.width * EAGLE_AURA_SIGNATURE_SCALE);
        const size_t height = (size_t)(size.height * EAGLE_AURA_SIGNATURE_SCALE);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        for (NSUInteger index = 0; index < EagleAuraSignatureFrameCount; index++) {
            @autoreleasepool {
                CGContextRef cg = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
                    kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
                if (!cg) continue;
                CGContextScaleCTM(cg, EAGLE_AURA_SIGNATURE_SCALE, EAGLE_AURA_SIGNATURE_SCALE);
                CGRect bounds = (CGRect){CGPointZero, size};
                UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:size.height / 2];
                CGContextAddPath(cg, body.CGPath);
                CGContextSetGrayFillColor(cg, 1, 1);
                CGContextFillPath(cg);
                CGFloat diameter = EAGLE_AURA_SIGNATURE_DOT_DIAMETER;
                CGFloat inset = diameter / 2;
                CGRect edge = CGRectInset(bounds, inset, inset);
                CGFloat perimeter = 2 * (edge.size.width - edge.size.height) + (CGFloat)M_PI * edge.size.height;
                CGFloat spacing = perimeter / (CGFloat)EagleAuraSignatureDotCount;
                // One spacing, rather than one perimeter, avoids aliasing a
                // uniform dot pattern back onto itself in every frame.
                CGFloat phase = spacing * (CGFloat)index / (CGFloat)EagleAuraSignatureFrameCount;
                CGContextSetGrayFillColor(cg, 0, 1);
                for (NSUInteger dot = 0; dot < EagleAuraSignatureDotCount; dot++) {
                    CGPoint center = EagleAuraSignaturePointOnCapsule(edge, spacing * (CGFloat)dot + phase);
                    CGContextFillEllipseInRect(cg, CGRectMake(center.x - inset, center.y - inset, diameter, diameter));
                }
                CGImageRef result = CGBitmapContextCreateImage(cg);
                if (result) {
                    UIImage *image = [UIImage imageWithCGImage:result scale:EAGLE_AURA_SIGNATURE_SCALE orientation:UIImageOrientationUp];
                    if (image) [values addObject:image];
                    CGImageRelease(result);
                }
                CGContextRelease(cg);
            }
        }
        CGColorSpaceRelease(space);
        frames = [values copy];
    });
    return frames;
}

UIImage *EagleAuraSignatureFrameAtIndex(NSUInteger index) {
    NSArray<UIImage *> *frames = EagleAuraSignatureFrames();
    if (frames.count == 0) return [UIImage new];
    return frames[index % frames.count];
}

UIImage *EagleAuraSignatureFrameAtPhase(double phase) {
    if (!isfinite(phase)) phase = 0;
    phase = fmod(phase, 1);
    if (phase < 0) phase += 1;
    NSUInteger index = MIN((NSUInteger)floor(phase * (double)EagleAuraSignatureFrameCount), EagleAuraSignatureFrameCount - 1);
    return EagleAuraSignatureFrameAtIndex(index);
}
