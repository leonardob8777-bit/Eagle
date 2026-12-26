#import "EagleDockSignatureFrames.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

static BOOL EagleDockSignatureInside(const uint8_t *pixels, size_t width, size_t height, long x, long y, int inset) {
    for (int dy = -inset; dy <= inset; dy++) {
        for (int dx = -inset; dx <= inset; dx++) {
            if (dx * dx + dy * dy > inset * inset) continue;
            long px = x + dx, py = y + dy;
            if (px < 0 || py < 0 || px >= (long)width || py >= (long)height ||
                pixels[((size_t)py * width + (size_t)px) * 4 + 3] < 128) return NO;
        }
    }
    return YES;
}

static NSDictionary *EagleDockSignaturePackage(CGSize size, CGFloat radius, BOOL continuous) {
    if (!isfinite(size.width) || !isfinite(size.height) || !isfinite(radius) ||
        size.width <= 0 || size.height <= 0 || radius <= 0 || radius > MIN(size.width, size.height) / 2) return nil;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 1; cache.totalCostLimit = EAGLE_DOCK_SIGNATURE_DECODED_LIMIT; });
    NSString *key = [NSString stringWithFormat:@"%.6f,%.6f,%.6f,%d", size.width, size.height, radius, continuous];
    @synchronized (cache) {
        NSDictionary *existing = [cache objectForKey:key];
        if (existing) return existing;
        // Include the preview's white body mask in the same decoded ceiling.
        double scale = MIN(2.0, sqrt((double)EAGLE_DOCK_SIGNATURE_DECODED_LIMIT /
            (((double)EagleDockSignatureFrameCount + 1.0) * size.width * size.height * 4.0)));
        size_t width = (size_t)floor(size.width * scale), height = (size_t)floor(size.height * scale);
        if (width < 2 || height < 2 || width > SIZE_MAX / height / 4) return nil;
        CGFloat sx = (CGFloat)width / size.width, sy = (CGFloat)height / size.height;
        size_t decodedCost = width * height * 4 * (EagleDockSignatureFrameCount + 1);
        if (decodedCost > EAGLE_DOCK_SIGNATURE_DECODED_LIMIT) return nil;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!space) return nil;
        CGContextRef mask = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
            kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        if (!mask) { CGColorSpaceRelease(space); return nil; }
        CGContextScaleCTM(mask, sx, sy);
        CALayer *body = [CALayer layer];
        body.bounds = (CGRect){CGPointZero, size};
        body.position = CGPointMake(size.width / 2, size.height / 2);
        body.backgroundColor = UIColor.whiteColor.CGColor;
        body.cornerRadius = radius;
        body.cornerCurve = continuous ? kCACornerCurveContinuous : kCACornerCurveCircular;
        body.contentsScale = MAX(sx, sy);
        [body renderInContext:mask];
        CGImageRef bodyCG = CGBitmapContextCreateImage(mask);
        UIImage *bodyImage = bodyCG ? [UIImage imageWithCGImage:bodyCG scale:MAX(sx, sy) orientation:UIImageOrientationUp] : nil;
        if (bodyCG) CGImageRelease(bodyCG);
        const uint8_t *pixels = CGBitmapContextGetData(mask);
        NSMutableArray<NSValue *> *top = [NSMutableArray array], *bottom = [NSMutableArray array];
        int inset = MAX(1, (int)ceil(EAGLE_DOCK_SIGNATURE_DOT_DIAMETER / 2 * MAX(sx, sy)));
        for (size_t x = 0; x < width; x++) {
            long first = -1, last = -1;
            for (size_t y = 0; y < height; y++) {
                if (EagleDockSignatureInside(pixels, width, height, (long)x, (long)y, inset)) { first = (long)y; break; }
            }
            if (first < 0) continue;
            for (long y = (long)height - 1; y >= first; y--) {
                if (EagleDockSignatureInside(pixels, width, height, (long)x, y, inset)) { last = y; break; }
            }
            [top addObject:[NSValue valueWithCGPoint:CGPointMake(((CGFloat)x + .5) / sx, ((CGFloat)first + .5) / sy)]];
            [bottom addObject:[NSValue valueWithCGPoint:CGPointMake(((CGFloat)x + .5) / sx, ((CGFloat)last + .5) / sy)]];
        }
        CGContextRelease(mask);
        if (!bodyImage || top.count < 2) { CGColorSpaceRelease(space); return nil; }
        NSMutableArray<NSValue *> *points = [top mutableCopy];
        [points addObjectsFromArray:bottom.reverseObjectEnumerator.allObjects];
        NSUInteger count = points.count;
        CGFloat *distances = calloc(count + 1, sizeof(CGFloat));
        if (!distances) { CGColorSpaceRelease(space); return nil; }
        for (NSUInteger index = 0; index < count; index++) {
            CGPoint a = points[index].CGPointValue, b = points[(index + 1) % count].CGPointValue;
            distances[index + 1] = distances[index] + hypot(b.x - a.x, b.y - a.y);
        }
        CGFloat perimeter = distances[count];
        CGFloat islandSpacing = (2 * (134.0 - 44.0) + M_PI * 44.0) / 48.0;
        NSUInteger dotCount = MAX(1, (NSUInteger)llround(perimeter / islandSpacing));
        CGFloat spacing = perimeter / (CGFloat)dotCount;
        NSMutableArray<UIImage *> *frames = [NSMutableArray arrayWithCapacity:EagleDockSignatureFrameCount];
        for (NSUInteger index = 0; index < EagleDockSignatureFrameCount; index++) {
            @autoreleasepool {
                CGContextRef cg = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
                    kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
                if (!cg) break;
                CGContextScaleCTM(cg, sx, sy);
                CGContextSetGrayFillColor(cg, 0, 1);
                CGFloat phase = spacing * (CGFloat)index / (CGFloat)EagleDockSignatureFrameCount;
                NSUInteger segment = 0;
                for (NSUInteger dot = 0; dot < dotCount; dot++) {
                    CGFloat distance = spacing * (CGFloat)dot + phase;
                    while (segment + 1 < count && distances[segment + 1] < distance) segment++;
                    CGPoint a = points[segment].CGPointValue, b = points[(segment + 1) % count].CGPointValue;
                    CGFloat length = distances[segment + 1] - distances[segment];
                    CGFloat fraction = length > 0 ? (distance - distances[segment]) / length : 0;
                    CGPoint center = CGPointMake(a.x + (b.x - a.x) * fraction, a.y + (b.y - a.y) * fraction);
                    CGFloat diameter = EAGLE_DOCK_SIGNATURE_DOT_DIAMETER;
                    CGContextFillEllipseInRect(cg, CGRectMake(center.x - diameter / 2, center.y - diameter / 2, diameter, diameter));
                }
                CGImageRef image = CGBitmapContextCreateImage(cg);
                if (image) {
                    [frames addObject:[UIImage imageWithCGImage:image scale:MAX(sx, sy) orientation:UIImageOrientationUp]];
                    CGImageRelease(image);
                }
                CGContextRelease(cg);
            }
        }
        free(distances); CGColorSpaceRelease(space);
        if (frames.count != EagleDockSignatureFrameCount) return nil;
        NSDictionary *package = @{ @"frames": [frames copy], @"body": bodyImage };
        [cache setObject:package forKey:key cost:decodedCost];
        return package;
    }
}

NSArray<UIImage *> *EagleDockSignatureFrames(CGSize size, CGFloat cornerRadius, BOOL continuous) {
    return EagleDockSignaturePackage(size, cornerRadius, continuous)[@"frames"] ?: @[];
}
UIImage *EagleDockSignatureBodyImage(CGSize size, CGFloat cornerRadius, BOOL continuous) {
    return EagleDockSignaturePackage(size, cornerRadius, continuous)[@"body"];
}
UIImage *EagleDockSignatureFrameAtPhase(CGSize size, CGFloat cornerRadius, BOOL continuous, double phase) {
    NSArray<UIImage *> *frames = EagleDockSignatureFrames(size, cornerRadius, continuous);
    if (frames.count != EagleDockSignatureFrameCount) return nil;
    if (!isfinite(phase)) phase = 0;
    phase = fmod(phase, 1); if (phase < 0) phase += 1;
    return frames[MIN((NSUInteger)floor(phase * (double)EagleDockSignatureFrameCount), EagleDockSignatureFrameCount - 1)];
}
