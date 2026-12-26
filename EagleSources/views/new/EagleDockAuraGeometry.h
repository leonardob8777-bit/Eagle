#ifndef EAGLE_DOCK_AURA_GEOMETRY_H
#define EAGLE_DOCK_AURA_GEOMETRY_H

#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>

// Pure geometry only. Measurements come from the live Dock material, not the
// screen width or a device-name calibration.
typedef struct {
    CGRect frame;
    CGFloat cornerRadius;
} EagleDockAuraGeometry;

static inline bool eagle_dock_aura_geometry_resolve(
    CGRect materialFrame, CGFloat radius, CGPoint ownerOriginInDock,
    CGSize windowSize, EagleDockAuraGeometry *geometry
) {
    CGFloat longSide = fmax(windowSize.width, windowSize.height);
    CGFloat shortSide = fmin(windowSize.width, windowSize.height);
    if (!geometry || !isfinite(materialFrame.origin.x) ||
        !isfinite(materialFrame.origin.y) || !isfinite(materialFrame.size.width) ||
        !isfinite(materialFrame.size.height) || !isfinite(radius) ||
        !isfinite(ownerOriginInDock.x) || !isfinite(ownerOriginInDock.y) ||
        !isfinite(windowSize.width) || !isfinite(windowSize.height) ||
        shortSide < 200 || longSide > 10000 ||
        materialFrame.size.width < 160 || materialFrame.size.width > longSide * 1.05 ||
        materialFrame.size.height < 24 || materialFrame.size.height > shortSide * 0.6 ||
        radius <= 0 || radius > fmin(materialFrame.size.width, materialFrame.size.height) / 2.0) {
        return false;
    }
    CGRect frame = CGRectOffset(materialFrame, ownerOriginInDock.x, ownerOriginInDock.y);
    if (fabs(frame.origin.x) > longSide || fabs(frame.origin.y) > longSide) return false;
    *geometry = (EagleDockAuraGeometry){ .frame = frame, .cornerRadius = radius };
    return true;
}

static inline bool eagle_dock_aura_owner_translation(
    CGRect frame, CGRect bounds, CGAffineTransform transform, CGPoint *translation
) {
    if (!translation || !CGAffineTransformIsIdentity(transform) ||
        !isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
        !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y)) return false;
    translation->x += bounds.origin.x - frame.origin.x;
    translation->y += bounds.origin.y - frame.origin.y;
    return isfinite(translation->x) && isfinite(translation->y);
}

static inline bool eagle_dock_aura_material_visible(
    CGRect bounds, CGRect frameInOwner, bool clipsToBounds,
    bool masksToBounds, bool hasMask
) {
    if (hasMask || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width <= 0 || bounds.size.height <= 0) return false;
    // Two shadow radii leave the same practical halo room as Gallery's
    // established 56-point raster padding, without changing any stock clip.
    CGRect drawing = CGRectInset(frameInOwner, -52.0, -52.0);
    return (!clipsToBounds && !masksToBounds) || CGRectContainsRect(bounds, drawing);
}

#endif
