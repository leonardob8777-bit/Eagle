# Eagle-owned access routing groundwork — 2026-11-08

This historical note records the initial selector and migration plan. See
[Eagle independence progress](eagle-independence-progress.md) for the current
source layout and integration status.

The shared selector lives in `lara/EagleCore/Access/EagleAccessRoute.swift`. It takes
an explicit iOS version, device machine and system build, then asks registered
candidates in order. A candidate either returns a route for that exact context or
declines it. A route is permission to *attempt* access, not evidence of success.

`lara/EagleAdapters/Access/EagleLegacyDarkSwordRoute.swift` is the sole registered
candidate today. It wraps the existing DarkSword compatibility decision. The
private A18 kernel-stage laboratory route is marked `kernelStageOnly` and cannot
be used by the full `laramgr.run` path. iOS 27 has no full Prepare candidate.

This is a migration boundary, not a second engine. DarkSword execution, offsets,
VFS, sandbox escape and RemoteCall still run through `laramgr` and native Lara
code. The wallpaper-only Kamui adapter is separate and does not satisfy full
Prepare. No Dock, Island, Aura or other feature is enabled by this routing change.

For a future full-access motor:

1. Add an Eagle-owned compatibility predicate for exact device, OS and build
   combinations, plus an adapter that returns a route only for supported tuples.
2. Replace the DarkSword-only execution guard in `laramgr.run` with an Eagle-owned
   Prepare coordinator and motor-specific native bridge. Migrate kernel readiness,
   offsets, sandbox, VFS and RemoteCall state behind that boundary before any
   new route is allowed to run.
3. Verify each feature's apply, target-side readback and restore on a physical
   device before marking that tuple supported in the product matrix.

The routing matrix is checked by `scripts/verify_prepare_matrices.sh`; device
execution remains a separate gate.
