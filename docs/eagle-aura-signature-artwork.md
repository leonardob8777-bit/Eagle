# Eagle Signature: original monochrome Aura animation

`EagleAuraSignature` is original procedural artwork created in this repository
for Aura Studio. It keeps the existing capsule, soft neon and halo language.
There is no logo, eagle silhouette, wing, feather, text or imported image.
The Swift generator calculates an achromatic filled graphite surface and two
unequal white/silver highlights with diffuse trails travelling around its
perimeter. The interior remains visibly filled gray, including the center;
it is not a bright border around an empty or software-black hole.

## Resource contract

- **48 distinct frames**, **30 fps**, **1.6 seconds** per loop.
- Every PNG is **402 × 132 pixels at 3×**, or **134 × 44 pt**.
- The capsule radius is 66 pixels (22 pt); there is no canvas padding.
- All interior pixels are opaque. Only the exterior and its antialiased edge
  have transparency. All color channels are equal, so the artwork is grayscale.
- Frame zero uses asset **`EagleAuraSignature`**. Frames 1–47 use
  **`EagleAuraSignature01`** through **`EagleAuraSignature47`**.
- Every catalog entry uses universal 3× pixels and `original` rendering intent.
- The 48 decoded RGBA frames require **10,188,288 bytes** (about 9.72 MiB).
  The generator enforces a combined PNG size below 2,000,000 bytes and each
  PNG below 64 KiB.

The brighter leading point and softer opposing point have unequal trail
lengths, so a half-turn is not a duplicate frame. Constant arc-length motion
follows the capsule's straight sections and rounded ends. At this size each
frame advances roughly 6.4 points along the inset track. A broad, low-contrast
moving bloom softens the transition between adjacent frames.

The same generated files serve the preview and the existing native image
transport. Frame zero provides the static Reduce Motion result. This resource
introduces no timer, display link, video decoder or new remote drawing class.

## Reproduction and verification

Generate or regenerate all 48 checked-in imagesets on macOS:

```sh
swift scripts/generate_eagle_aura_signature.swift
```

Verify all existing resources without changing them:

```sh
swift scripts/generate_eagle_aura_signature.swift --verify-only
```

Generate one frame to an explicit temporary path for visual review:

```sh
swift scripts/generate_eagle_aura_signature.swift --frame 12 --output /tmp/eagle-neon-12.png
```

The generator uses only Foundation, CoreGraphics, ImageIO and system PNG
encoding. Its mathematical pixel field has no external images, fonts,
third-party symbols, raster inputs or network dependencies.

Verification decodes every PNG through ImageIO/CoreGraphics and checks exact
dimensions, grayscale, complete interior opacity, transparent exterior,
visible gray center, white neon coverage, byte bounds and 48 distinct frames.
It also compares the last-to-first pixel change against the other steps and
requires the mathematical frame 48 to reproduce frame zero exactly. These
checks validate the resources, not a physical Apply/Restore result.
