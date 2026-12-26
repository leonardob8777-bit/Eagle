#import "EagleAuraSignatureFrames.h"
#include <math.h>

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
                CGFloat inset = EAGLE_AURA_SIGNATURE_THREAD_WIDTH / 2;
                CGRect edge = CGRectInset(bounds, inset, inset);
                CGFloat perimeter = 2 * (edge.size.width - edge.size.height) + (CGFloat)M_PI * edge.size.height;
                CGFloat dash[] = {perimeter * EAGLE_AURA_SIGNATURE_THREAD_FRACTION,
                                  perimeter * (1 - EAGLE_AURA_SIGNATURE_THREAD_FRACTION)};
                CGFloat phase = -perimeter * (CGFloat)index / (CGFloat)EagleAuraSignatureFrameCount;
                UIBezierPath *thread = [UIBezierPath bezierPathWithRoundedRect:edge cornerRadius:edge.size.height / 2];
                CGContextAddPath(cg, thread.CGPath);
                CGContextSetGrayStrokeColor(cg, 0, 1);
                CGContextSetLineWidth(cg, EAGLE_AURA_SIGNATURE_THREAD_WIDTH);
                CGContextSetLineCap(cg, kCGLineCapRound);
                CGContextSetLineDash(cg, phase, dash, 2);
                CGContextStrokePath(cg);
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
