#ifndef EAGLE_ICON_OUTLINE_GEOMETRY_H
#define EAGLE_ICON_OUTLINE_GEOMETRY_H

#include <CoreGraphics/CoreGraphics.h>
#include <math.h>

// Presentation geometry, shared by the preview and its detached outline.
// 0.235 is Eagle's existing app-icon preview approximation; it is not a
// measurement or export of SpringBoard's native icon mask.
static inline CGFloat EagleIconOutlineBaseRadius(CGSize iconSize) {
    if (!isfinite(iconSize.width) || !isfinite(iconSize.height) ||
        iconSize.width <= 0 || iconSize.height <= 0) return 0;
    return fmin(iconSize.width, iconSize.height) * 0.235;
}

typedef struct {
    CGFloat scale;
    CGFloat outset;
    CGFloat borderWidth;
    CGFloat baseCornerRadius;
    CGFloat outerCornerRadius;
} EagleIconOutlineGeometry;

static inline EagleIconOutlineGeometry EagleIconOutlineGeometryMake(CGSize iconSize, int intensity) {
    EagleIconOutlineGeometry result = {0};
    result.baseCornerRadius = EagleIconOutlineBaseRadius(iconSize);
    if (result.baseCornerRadius <= 0) return result;
    const CGFloat outsets[3] = {1.5, 2.0, 2.5};
    const CGFloat widths[3] = {1.25, 1.85, 2.45};
    const int index = intensity >= 1 && intensity <= 3 ? intensity - 1 : 1;
    result.scale = fmin(iconSize.width, iconSize.height) / 60.0;
    result.outset = outsets[index] * result.scale;
    result.borderWidth = widths[index] * result.scale;
    // Both implementations draw the stroke inside the expanded shape.
    // Increasing the base radius by the outset keeps the corner offset
    // consistent with the straight edge instead of refitting the larger box.
    result.outerCornerRadius = result.baseCornerRadius + result.outset;
    return result;
}

#endif
