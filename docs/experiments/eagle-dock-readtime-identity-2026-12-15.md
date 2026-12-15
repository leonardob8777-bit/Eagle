# Dock frame identity at Apply, 2026-12-15

## Scope

Remote Dock themes and rendered custom media previously passed a directory to
`rc.m`, which later opened `frameNN.png` by pathname. Replacing a frame with
another valid 1146 × 318 PNG between preparation and native installation could
change the artwork applied. The built-in Dock styles still load their bundled
assets with `imageNamed`; their selection, animation and Restore paths are
unchanged.

At each Apply, Eagle now opens the directory without following a symlink and
reads each of the 1 or 17 frames from a single `openat` descriptor. It rejects
links, nonregular files and FIFOs, checks the PNG signature and 1146 × 318 IHDR
before image decoding, decodes that bounded byte buffer, and records SHA-256
digests. Imported media also compares those digests with the hashes produced by
its renderer. The native Dock installer receives exactly those digests and
reopens each frame with `O_NOFOLLOW | O_NONBLOCK`, checking size, identity,
header and SHA-256 on the bytes passed to `UIImage`. The directory descriptor
stays open through the install. Invalid configuration clears the native state;
the Swift call clears it after the transaction. If installation fails while
the protected call remains healthy, the existing Dock renderer attempts to
remove its staged overlays.

The earlier UIKit frame validator reads expected dimensions from the theme,
preserving its direct 1 × 1 test contract while requiring no more than
4,194,304 pixels, 4096 pixels on either axis, and 16 MiB of encoded data
before `UIImage` decoding. The catalog's separate supported-package rule and
the Apply receipt still require exactly 1146 × 318 for Dock artwork.

The per-frame limit is 16 MiB and the Apply receipt has a 64 MiB total limit.
These bounds cover the 5,660 local 1146 × 318 Dock frames found in 636 build
directories under `Eagle-Gallery-Builds`: the largest frame was 932,863 bytes
and the largest directory total was 15,474,032 bytes. This local sample does
not guarantee that every future remote package fits. A theme exceeding either
limit fails cleanly instead of being decoded or installed. The native loop
drains autoreleased frame objects per iteration. A cancelled receipt stops
before it reaches the protected call.

## Verification

The dynamic receipt and native-reader fixture exercises a valid PNG swap,
1/17 frames, symlinks, hardlinks, FIFO rejection with a timeout, oversized
files, huge IHDR dimensions and cancellation. A Simulator fixture runs the
historical Dock installer from `e6c83d1e` and the new installer on the same
swapped PNG: the old path accepts the replacement and the new path rejects it.
It also checks one static frame, a visible 17-frame loop, Reduce Motion and a
missing receipt. Its PASS log was emitted before the test process was stopped
during simulator cleanup to free the device for another test. The prior run of
the same animation fixture without the historical comparison exited 0.
Island's shared reader keeps its 1200 × 500 / 2 MiB contract;
a separate timeout fixture demonstrates that its previous FIFO open blocked
and the new `O_NONBLOCK` read rejects the FIFO. Directed Dock, Island,
localization and source-membership checks pass. The unsigned Release arm64e
device build passes. These are app/simulator and build results, not physical
SpringBoard validation.

## Remaining limits

The remote receipt proves identity between the current cache bytes checked at
Apply and the native reader. It does **not** prove that an older cached package
still matches the original downloaded ZIP checksum or publisher source. The
cache-hit check before Apply still uses synchronous `Data(contentsOf: .mappedIfSafe)`
on the main actor; its size and pathname behavior need separate hardening.
The current Dock native feature gate remains iOS 17 and iOS 18. This work does
not establish iOS 26 compatibility, nor an applied or restored Dock effect on
a physical iPhone.
