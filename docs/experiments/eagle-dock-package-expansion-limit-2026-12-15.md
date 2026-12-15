# Dock package expansion bound, 2026-12-15

## Finding

Dock downloads at most 30 MiB of ZIP data, but the package inventory formerly
checked only frame filenames. `ZipArchive.extract` permits up to 256 MiB for
one expanded entry. A package with valid ZIP metadata could therefore allocate
far more frame data during synchronous preparation on MainActor before the
cached-frame and Apply readers applied their existing 16 MiB/frame and
64 MiB/package limits. This is a memory-pressure and responsiveness risk;
it is not evidence that a current catalog package caused a device restart.

## Change

`EagleDockGalleryPackageInventory.frameFiles` now rejects a declared expanded
frame larger than 16 MiB, or selected frame entries totaling more than 64 MiB,
before any extraction. It subtracts each accepted `UInt64` size from a fixed
remaining budget, so ZIP64 values cannot overflow an aggregate sum. Every
selected entry counts, including repeated names. The public filename rule and
the original order of accepted entries remain intact. For packages with one
entry per frame name, existing cache-hit and Apply limits already reject these
oversized packages later; this moves the failure ahead of decompression and
transient allocation. With repeated frame names, the earlier writer could
overwrite a frame and leave a final package below 64 MiB even after expanding
more data along the way. The aggregate bound intentionally rejects that case.

The historical filename rule accepts duplicate `frameNN.png` entries. This
change does not reject them: their expanded sizes consume the same budget, and
the writer still processes them in archive order. Duplicate semantics remain
ambiguous and need a separate catalog-wide compatibility review before any
policy change.

## Verification

The new inventory fixture failed on the prior code when it admitted a
16 MiB + 1 frame. After the change it checks the exact per-frame and total
boundaries, a `UInt64.max` ZIP64 size, and aggregate accounting with repeated
names. The existing 1,060 public filename parity cases and 18 real ZIP
archive parity cases pass. The integrated iOS 26.5 Simulator Store fixture
passed 23 package and nine catalog scenarios, including cancellation and
retained old cache. The UIKit frame contract compiled, and the isolated Core
module built in Debug and Release. These tests exercise package metadata and
real small archives. The unsigned iOS Release app built as an `arm64e` Mach-O.
They do not measure MainActor latency or physical Apply.
An independent scan of `Eagle-Gallery-Builds/**/packages/*.zip` opened 498
distinct name/size pairs across 595 local paths: at most 17 entries per ZIP,
932,863 bytes in one frame, 15,474,032 bytes total, no duplicate names and no
crossing of the new limits. This does not audit a future remote catalog.

The complete Dock preparation path still hashes the download, extracts,
decodes and writes frames synchronously on MainActor after the network await;
cache-hit validation also reads and decodes there. An off-actor worker should
be designed and tested as one coordinated change, preserving cancellation,
staging rollback, identity checks, and the Store's download-state callbacks.
