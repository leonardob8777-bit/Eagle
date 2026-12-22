#!/usr/bin/env python3
"""Exercise Aura's decorative frame and layer values without system access."""
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
RELATIVE = "EagleSources/kexploit/pe/rc.m"
SOURCE = (ROOT / RELATIVE).read_text()
BASE = subprocess.check_output(["git", "show", f"073d9871:{RELATIVE}"], cwd=ROOT, text=True)


def block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, cursor = 1, opening + 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


surface_marker = "static bool eagle_style_island_surface("
fallback_marker = "static bool eagle_install_island_fallback("
surface, old_surface = (block(value, surface_marker) for value in (SOURCE, BASE))
fallback, old_fallback = (block(value, fallback_marker) for value in (SOURCE, BASE))

# The native adaptive view keeps its frame and call sequence. Only two
# decorative layer values and their explanatory comment change.
expected_surface = old_surface.replace(
    "    // expand it. A 5.6 pt luminous core plus a broad shadow is intentionally\n"
    "    // stronger than the former 3.4 pt hairline without enlarging the Island's\n"
    "    // actual layout or covering its live content.\n",
    "    // expand it. An 8 pt luminous core and broader halo strengthen Aura\n"
    "    // without resizing Apple's content or changing its adaptive layout.\n",
).replace('proc, layer, "borderWidth", 5.6);', 'proc, layer, "borderWidth", 8.0);').replace(
    'proc, layer, "shadowRadius", 32.0);', 'proc, layer, "shadowRadius", 38.0);'
)
assert surface == expected_surface, "Adaptive host logic changed beyond decorative values"
assert "setFrame:" not in surface and "setBounds:" not in surface

declaration = "    bool expandedStudioAura = mode >= 1 && mode <= 4;\n"
expansion = (
    "    } else if (expandedStudioAura) {\n"
    "        // Enlarge only Eagle's decorative capsule, preserving its center.\n"
    "        // Photo and Gallery canvases keep their calibrated transparent margins.\n"
    "        auraFrame = CGRectInset(auraFrame, -3.0, -1.5);\n"
)
projected = fallback.replace(declaration, "", 1).replace(expansion, "", 1).replace(
    "        expandedStudioAura ? 8.0 : 5.8,\n        expandedStudioAura ? 38.0 : 34.0,",
    "        5.8,\n        34.0,", 1,
)
assert projected == old_fallback, "Fallback transaction or Gallery geometry changed"
assert fallback.index("CGRectInset(auraFrame, -3.0, -1.5)") < fallback.index(
    "auraFrame = eagle_issue10_aura_frame("
) < fallback.index("auraFrame = eagle_gallery_position_rect(")
for marker in (
    "static CGRect eagle_island_fallback_frame(",
    "static CGRect eagle_issue10_aura_frame(",
    "static bool eagle_island_uses_photo_texture(",
    "static bool eagle_style_island_fallback_view(",
):
    assert block(SOURCE, marker) == block(BASE, marker), marker
for marker in (
    "static void eagle_add_island_pulse(",
    "static bool eagle_add_aura_rainbow(",
    "static bool eagle_add_aura_palette(",
):
    animation = block(SOURCE, marker)
    assert animation == block(BASE, marker), marker
    assert '"borderWidth"' not in animation and '"shadowRadius"' not in animation, \
        "Motion must not overwrite the expanded decorative style"
pulse = block(SOURCE, "static void eagle_add_island_pulse(")
palette = block(SOURCE, "static bool eagle_add_aura_palette(")
assert '"shadowOpacity"' in pulse
assert 'const char *paths[] = {"borderColor", "shadowColor", "backgroundColor"};' in palette


def frame_function(implementation, name):
    start = implementation.index("    CGRect auraFrame =")
    end = implementation.index("    if (eagle_island_main_invocation()) {", start)
    geometry = implementation[start:end].replace(
        "CGRect auraFrame = eagle_island_fallback_frame(proc, parent);",
        "CGRect auraFrame = base;", 1,
    )
    return f"static CGRect {name}(CGRect base, int mode) {{\n{geometry}return auraFrame;\n}}\n"


enum_start = SOURCE.index("enum {\n    EagleIslandAuraGlacier")
enum_end = SOURCE.index("};", enum_start) + 2
photo = block(SOURCE, "static bool eagle_island_uses_photo_texture(")
style_call = fallback[fallback.index("    bool styled = eagle_style_island_fallback_view("):]
style_values = re.search(r"auraFrame,\s*([^,\n]+),\s*([^,\n]+),\s*shadowOpacity,", style_call)
assert style_values
style_begin = surface.index("    eagle_set_cgfloat_layer_value(\n        proc, layer, \"borderWidth\"")
style_end = surface.index("    eagle_set_decimal_layer_value(proc, layer, \"shadowOpacity\"", style_begin)
layer_values = surface[style_begin:style_end]

fixture = r'''
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
static bool eagle_set_cgfloat_layer_value(void *proc, uint64_t object,
                                         const char *key, CGFloat value) {
    (void)proc;
    CALayer *layer = (__bridge CALayer *)(void *)(uintptr_t)object;
    [layer setValue:@(value) forKey:[NSString stringWithUTF8String:key]];
    return true;
}
'''
fixture += SOURCE[enum_start:enum_end] + "\n" + photo + "\n"
fixture += frame_function(old_fallback, "previousFrame") + frame_function(fallback, "currentFrame")
fixture += "static CGFloat selectedBorder(int mode) {\n" + declaration + "return " + style_values[1] + ";\n}\n"
fixture += "static CGFloat selectedHalo(int mode) {\n" + declaration + "return " + style_values[2] + ";\n}\n"
fixture += "static void styleNative(CALayer *value) { void *proc = NULL; uint64_t layer = (uint64_t)(__bridge void *)value;\n" + layer_values + "}\n"
fixture += r'''
int main(void) { @autoreleasepool {
    int cases = 0;
    NSCAssert(eagle_island_uses_photo_texture(9) && eagle_island_uses_photo_texture(EagleIslandGalleryLive), @"Gallery fixtures included");
    for (CGFloat screen = 320; screen <= 600; screen += 8) {
        for (int origin = 4; origin <= 14; origin++) {
            for (int mode = 0; mode <= 37; mode++) {
                CGRect base = CGRectMake((screen - 134) / 2, origin, 134, 39);
                CGRect previous = previousFrame(base, mode);
                CGRect current = currentFrame(base, mode);
                if (mode >= 1 && mode <= 4) {
                    NSCAssert(fabs(current.size.width - 140) < 0.0001 &&
                              fabs(current.size.height - 42) < 0.0001, @"Expanded dimensions");
                    NSCAssert(fabs(CGRectGetMidX(current) - CGRectGetMidX(previous)) < 0.0001 &&
                              fabs(CGRectGetMidY(current) - CGRectGetMidY(previous)) < 0.0001, @"Stable center");
                    NSCAssert(selectedBorder(mode) == 8 && selectedHalo(mode) == 38, @"Studio style");
                } else {
                    NSCAssert(CGRectEqualToRect(current, previous), @"Gallery and other modes preserved");
                    NSCAssert(selectedBorder(mode) == 5.8 && selectedHalo(mode) == 34, @"Other style preserved");
                }
                cases++;
            }
        }
    }
    CALayer *layer = [CALayer layer];
    layer.frame = CGRectMake(129.5, 13, 134, 39);
    CGRect frame = layer.frame, bounds = layer.bounds;
    CGPoint position = layer.position;
    styleNative(layer);
    NSCAssert(layer.borderWidth == 8 && layer.shadowRadius == 38, @"Real layer values");
    NSCAssert(CGRectEqualToRect(layer.frame, frame) && CGRectEqualToRect(layer.bounds, bounds) &&
              CGPointEqualToPoint(layer.position, position), @"Adaptive native geometry preserved");
    NSCAssert(CGRectEqualToRect(currentFrame(frame, 0), frame), @"Restore never expands a decorative frame");
    printf("PASS: %d decorative-frame cases; 140x42 centered Aura, Gallery/modes preserved, real CALayer 8pt border/38pt halo without host resize\n", cases);
    return 0;
} }
'''
with tempfile.TemporaryDirectory(prefix="eagle-aura-island-render-geometry-") as directory:
    source = Path(directory) / "Fixture.m"
    binary = Path(directory) / "check"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-fmodules", str(source),
        "-framework", "Foundation", "-framework", "QuartzCore", "-framework", "CoreGraphics",
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=15)
print("PASS: visual-only source delta; native call order, Photo/Gallery drawing, Restore and model offsets preserved; Pulse/Rainbow cannot overwrite border width or halo radius")
