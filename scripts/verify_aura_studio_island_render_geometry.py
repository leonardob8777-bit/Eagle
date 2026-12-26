#!/usr/bin/env python3
"""Exercise Aura's applied decorative geometry without system access.

The fixture compiles the production CGRect helper and checks existing Gallery,
native-content and animation contracts. It does not run Eagle on a device.
"""
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
RELATIVE = "EagleSources/kexploit/pe/rc.m"
SOURCE = (ROOT / RELATIVE).read_text()
BASE = subprocess.check_output(["git", "show", f"073d9871:{RELATIVE}"], cwd=ROOT, text=True)
BASE108 = subprocess.check_output(["git", "show", f"f5764a72:{RELATIVE}"], cwd=ROOT, text=True)


def block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, cursor = 1, opening + 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def c_tokens(source):
    """Compare code while allowing harmless comment/formatting changes."""
    tokens = re.findall(
        r'''//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_]\w*|\d+(?:\.\d*)?|[^\s]''',
        source,
    )
    return [token for token in tokens if not token.startswith(("//", "/*"))]


surface_marker = "static bool eagle_style_island_surface("
fallback_marker = "static bool eagle_install_island_fallback("
decoration = block(SOURCE, "static bool eagle_install_island_decoration(")
adaptive = block(SOURCE, "static bool eagle_install_adaptive_aura_decoration(")
surface = block(SOURCE, surface_marker)
fallback = block(SOURCE, fallback_marker)
old_fallback = block(BASE, fallback_marker)
capsule = block(SOURCE, "static CGRect eagle_aura_gallery_capsule_frame(")
eligibility = block(SOURCE, "static bool eagle_island_uses_gallery_sized_aura(")
signature_capsule = block(SOURCE, "static CGRect eagle_signature_compact_frame(")

# Legacy native styling, including Tint, stays at its build-108 values. The
# applied size comes from a separate decoration, not altered Apple geometry.
surface_projection = surface.replace(
    "eagle_island_background_color(\n        mode, fullColor, tintFillColor, blackColor)",
    "mode == 3 ? tintFillColor : blackColor", 1,
)
assert surface_projection == block(BASE108, surface_marker), "Native styling changed beyond the reviewed solid-Glow fill"
background = block(SOURCE, "static uint64_t eagle_island_background_color(")
assert "mode == 1 ? fullColor : (mode == 3 ? tintColor : defaultColor)" in background
assert re.search(
    r"return\s+eagle_install_island_decoration\(\s*proc,\s*parent,\s*fullColor,"
    r"\s*tintColor,\s*mode,\s*false\s*\);", fallback,
), "The existing fallback entry point must retain its non-adaptive route"

declaration = "    bool expandedStudioAura = (mode >= 1 && mode <= 4) || mode == EagleIslandAuraSignature;\n"
assert declaration in decoration
assert decoration.index("auraFrame = eagle_aura_gallery_capsule_frame(auraFrame);") < decoration.index(
    "auraFrame = eagle_issue10_aura_frame("
) < decoration.index("auraFrame = eagle_gallery_position_rect(")
assert block(decoration, "if (eagle_island_uses_photo_texture(mode))") == block(
    old_fallback, "if (eagle_island_uses_photo_texture(mode))"
), "Photo/Gallery's calibrated PNG canvas changed"

# The owned view sits behind live content, accepts no touches and follows
# expansion. Neutralize the native border only after installation verifies.
assert 'adaptiveBackground ? "-1" : "2000"' in decoration
assert 'adaptiveBackground ? "sendSubviewToBack:" : "bringSubviewToFront:"' in decoration
assert 'proc, aura, "setAutoresizingMask:", resizeMask' in decoration
assert "NSUInteger resizeMask = mode == EagleIslandAuraSignature" in decoration
assert "UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin" in decoration
assert "UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin" in decoration
assert "UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight" in decoration
assert "autoresizing == resizeMask" in decoration
preparation = block(SOURCE, "static bool eagle_prepare_island_fallback_view(")
assert re.search(r'proc,\s*view,\s*"setUserInteractionEnabled:",\s*0', preparation)
assert adaptive.index("eagle_install_island_decoration(") < adaptive.index("eagle_style_island_surface(")
assert re.search(r"eagle_style_island_surface\(proc,\s*surface,\s*0,\s*0,\s*black,\s*0\)", adaptive)
assert "eagle_verify_island_restore(proc, surface, black)" in adaptive
assert "eagle_remove_island_fallback(proc, surface, true, &removed)" in adaptive
for helper in (surface, decoration, adaptive):
    assert not re.search(
        r'proc,\s*(?:parent|surface),\s*"set(?:Frame|Bounds|Transform|Center|Position):"', helper,
    ), "Apple's content geometry must not be mutated"
    assert not any(f'"{selector}"' in helper for selector in (
        "setFrame:", "setBounds:", "setTransform:", "setAffineTransform:",
        "setCenter:", "setPosition:",
    )), "Geometry setters belong only to the owned-view preparation helper"

# A recursive tag lookup can find an earlier decoration on a child host.
# Preserve its parent and stacking order during a rejected replacement. The
# shared promotion/rollback tail otherwise retains its previous decisions.
rollback = block(SOURCE, "static bool eagle_rollback_island_fallback_candidate(")
assert 'proc, oldAura, "superview"' in decoration
assert 'proc, oldAura, "isDescendantOfView:", parent' in decoration
assert "oldAuraBehindContent = oldZ < 0;" in decoration
assert "!oldZRead || !isfinite(oldZ)" in decoration
assert "oldAuraParentOwnership.object = oldAuraParent;" in decoration
assert re.search(r'proc,\s*previousParent,\s*"addSubview:",\s*previous', rollback)
assert 'previousBehindContent ? "sendSubviewToBack:" : "bringSubviewToFront:"' in rollback
assert "previousSuperview == previousParent" in rollback
assert "restoredSuperview == previousParent" in rollback
tail_marker = "    if (!geometryVerified)"
tail = decoration[decoration.index(tail_marker):]
signature_motion = block(tail, "    if (mode == EagleIslandAuraSignature)")
assert "eagle_install_signature_aura_vector(proc, verifiedLayer, vectorBounds, true, &signaturePalette)" in signature_motion
assert "eagle_verify_signature_aura_vector(proc, verifiedLayer, &signaturePalette)" in signature_motion
assert "proc, parent, aura, oldAura, oldAuraParent, oldAuraBehindContent" in signature_motion
assert "return false;" in signature_motion
tail = tail.replace(signature_motion, "", 1)
old_tail = old_fallback[old_fallback.index(tail_marker):]
manual_restore = block(old_tail, "        if (!predecessorRemoved)")
old_tail = old_tail.replace(manual_restore, "", 1)
rollback_calls = re.findall(r"eagle_rollback_island_fallback_candidate\((.*?)\);", tail, re.S)
assert len(rollback_calls) == 5
assert all(re.sub(r"\s+", "", call) ==
           "proc,parent,aura,oldAura,oldAuraParent,oldAuraBehindContent" for call in rollback_calls), \
    "Every rejection must restore the predecessor's original parent and order"
projected_tail = re.sub(
    r"(eagle_rollback_island_fallback_candidate\(\s*proc,\s*parent,\s*aura,\s*oldAura)"
    r"\s*,\s*oldAuraParent,\s*oldAuraBehindContent", r"\1", tail,
)
assert c_tokens(projected_tail) == c_tokens(old_tail), \
    "Promotion/rollback changed beyond preserving the predecessor's original host"

for marker in (
    "static CGRect eagle_island_fallback_frame(",
    "static CGRect eagle_issue10_aura_frame(",
    "static CGRect eagle_gallery_position_rect(",
    "static bool eagle_island_uses_photo_texture(",
    "static bool eagle_verify_island_restore(",
):
    assert block(SOURCE, marker) == block(BASE, marker), marker
fallback_style = block(SOURCE, "static bool eagle_style_island_fallback_view(")
signature_border = block(fallback_style, "    if (mode == EagleIslandAuraSignature)")
assert "eagle_signature_palette_ready(proc, signaturePalette)" in signature_border
assert "signaturePalette->colors[EagleSignatureBlack]" in signature_border
assert '"blackColor"' not in signature_border and '"CGColor"' not in signature_border
projected_style = fallback_style.replace(signature_border, "", 1).replace(
    "    uint64_t borderColor = cgColor;\n", "", 1,
).replace('proc, layer, "setBorderColor:", borderColor', 'proc, layer, "setBorderColor:", cgColor', 1)
projected_style = re.sub(r"uint64_t \*layerOut,\s*const EagleSignatureVectorPalette \*signaturePalette\)",
                         "uint64_t *layerOut)", projected_style, count=1)
# Theme-only checkpoints and the fail-fast Eagle condition must not alter
# the historical geometry/setter sequence used by other modes.
assert "if ((gEagleIOS16IslandRendererActive || signature) &&" in fallback_style
assert '"signature.base"' in fallback_style and '"signature.base.setter"' in fallback_style
projected_style = projected_style.replace("    bool signature = mode == EagleIslandAuraSignature;\n", "", 1)
projected_style = re.sub(r'\s*if \(signature\) eagle_island_trace\(.*?\);', '', projected_style, flags=re.S)
projected_style = re.sub(r'    bool settersReady =.*?;', '', projected_style, count=1, flags=re.S)
projected_style = re.sub(r'\s*if \(signature && !eagle_signature_base_setter_ready\(.*?\)\) return false;', '', projected_style, flags=re.S)
projected_style = projected_style.replace("(gEagleIOS16IslandRendererActive || signature)", "gEagleIOS16IslandRendererActive", 1)
projected_style = re.sub(r'if \(!layer \|\| !cgColor\) \{\s*return false;\s*\}',
                         'if (!layer || !cgColor) return false;', projected_style, count=1)
assert c_tokens(projected_style) == c_tokens(block(BASE, "static bool eagle_style_island_fallback_view(")), \
    "Only Eagle's black vector border may differ from legacy styling"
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
    geometry = re.sub(r"CGRect auraFrame =.*?;", "CGRect auraFrame = base;",
        implementation[start:end], count=1, flags=re.S)
    if name == "currentFrame":
        geometry += block(decoration, "    if (mode == EagleIslandAuraSignature)") + "\n"
    return f"static CGRect {name}(CGRect base, int mode) {{\n{geometry}return auraFrame;\n}}\n"



enum_start = SOURCE.index("enum {\n    EagleIslandAuraGlacier")
enum_end = SOURCE.index("};", enum_start) + 2
photo = block(SOURCE, "static bool eagle_island_uses_photo_texture(")
style_call = decoration[decoration.index("    bool styled = eagle_style_island_fallback_view("):]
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
fixture += SOURCE[enum_start:enum_end] + "\n" + photo + "\n" + capsule + "\n" + signature_capsule + "\n" + eligibility + "\n"
fixture += frame_function(old_fallback, "previousFrame") + frame_function(decoration, "currentFrame")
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
                if ((mode >= 1 && mode <= 4) || mode == EagleIslandAuraSignature) {
                    NSCAssert(fabs(current.size.width - 134) < 0.0001 &&
                              fabs(current.size.height - 44.0) < 0.0001,
                              @"Applied silhouette matches the visible Gallery reference, not its padded canvas");
                    NSCAssert(fabs(CGRectGetMidX(current) - CGRectGetMidX(previous)) < 0.0001 &&
                              fabs(CGRectGetMidY(current) - CGRectGetMidY(previous)) < 0.0001, @"Stable center");
                    NSCAssert(selectedBorder(mode) == (mode == EagleIslandAuraSignature ? 3 : 8) && selectedHalo(mode) == 38, @"Studio style");
                } else {
                    NSCAssert(CGRectEqualToRect(current, previous), @"Gallery and other modes preserved");
                    NSCAssert(selectedBorder(mode) == 5.8 && selectedHalo(mode) == 34, @"Other style preserved");
                }
                NSCAssert(eagle_island_uses_gallery_sized_aura(mode) ==
                          (mode == 1 || mode == 2 || mode == 4 || mode == EagleIslandAuraSignature), @"New Eagle uses the approved Aura size; legacy Tint preserved");
                cases++;
            }
        }
    }
    // User-supplied applied Gallery reference (IMG_5885.jpg), independent
    // of the PNG's transparent canvas. At 3x, 134x44 points is 402x132 pixels.
    CGRect compact = eagle_aura_gallery_capsule_frame(CGRectMake(0, 0, 134, 39));
    NSCAssert(fabs(compact.size.width * 3.0 - 402.0) < 0.0001 &&
              fabs(compact.size.height * 3.0 - 132.0) < 0.0001,
              @"Phone-scale silhouette golden");
    // Measured solid body: x403...803/y30...161 inclusive = 401x132 pixels.
    // JPEG edge threshold can shift the side by one pixel; do not compare halo.
    NSCAssert(fabs(compact.size.width * 3.0 - 401.0) <= 1.0 &&
              fabs(compact.size.height * 3.0 - 132.0) < 0.0001,
              @"Within one pixel of the applied Gallery screenshot body");
    CALayer *layer = [CALayer layer];
    layer.frame = CGRectMake(129.5, 13, 134, 39);
    CGRect frame = layer.frame, bounds = layer.bounds;
    CGPoint position = layer.position;
    CATransform3D transform = layer.transform;
    styleNative(layer);
    NSCAssert(layer.borderWidth == 8 && layer.shadowRadius == 38, @"Real layer values");
    NSCAssert(CGRectEqualToRect(layer.frame, frame) && CGRectEqualToRect(layer.bounds, bounds) &&
              CGPointEqualToPoint(layer.position, position) &&
              CATransform3DEqualToTransform(layer.transform, transform), @"Adaptive native geometry preserved");
    CGRect expanded = CGRectMake(7, 11, 300, 120);
    CGRect decoration = eagle_aura_gallery_capsule_frame(expanded);
    NSCAssert(fabs(decoration.size.width - 300) < 0.0001 &&
              fabs(decoration.size.height - 125.0) < 0.0001,
              @"Decoration tracks expanded backgrounds with constant margins");
    NSCAssert(fabs(CGRectGetMidX(decoration) - CGRectGetMidX(expanded)) < 0.0001 &&
              fabs(CGRectGetMidY(decoration) - CGRectGetMidY(expanded)) < 0.0001,
              @"Expanded local-coordinate center is preserved");
    for (CGFloat hostWidth = 80; hostWidth <= 500; hostWidth += 7) {
        for (CGFloat hostHeight = 20; hostHeight <= 400; hostHeight += 11) {
            CGRect host = CGRectMake(5, -4, hostWidth, hostHeight);
            CGRect vector = eagle_signature_compact_frame(host);
            NSCAssert(vector.size.width == 134 && vector.size.height == 44 &&
                CGRectGetMidX(vector) == CGRectGetMidX(host) &&
                CGRectGetMidY(vector) == CGRectGetMidY(host), @"Vector never grows with its activity host");
        }
    }
    NSCAssert(CGRectEqualToRect(currentFrame(frame, 0), frame), @"Restore never expands a decorative frame");
    NSCAssert(cases == 15048, @"Full screen/origin/mode matrix");
    printf("PASS: %d decorative-frame cases; 134x44 centered Aura; Gallery/modes and native CALayer geometry preserved\n", cases);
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
print("PASS: owned decoration precedes native-border neutralization; Gallery, native styling, Restore, offsets and animations preserved; rollback retains its original host and stacking order")
