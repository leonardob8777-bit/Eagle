# Prepare actor isolation audit (14 December 2026)

Base: `935fb37e`. This audit changes no production code or device admission.

## Finding

`EagleDarkSwordKernelCacheCapture.captureKernelCache` is explicitly
`nonisolated`. Its 33 local actor-isolation warnings are 16 direct calls to
`globallogger.log` (one warning for the main-actor global and one for the
main-actor method at each site) plus one call to `syskcpath()`. The latter calls
`getbmhash()`, which also logs through the main-actor global at four sites.

The cache capture is reached on `DispatchQueue.global(qos: .userInitiated)`
from `ContentView`, `LaboratoryToolsView`, and `EagleAccessView`. The broader
`fetchkcache` wrapper and `syskcpath`/`getbmhash` are also implicitly main-actor
isolated under the project setting, despite being called from this worker.
Their actor boundaries need review as part of a complete correction.

`EagleDiagnosticLogger.log` schedules visible `@Published` changes on the main
queue. Its file append and console emission run synchronously on the caller;
the file/capture/output descriptors have locks. The implementation therefore
does not show an immediate unprotected `@Published` write on the worker. It
does, however, cross a declared main-actor boundary and fails when Swift
checks that boundary at runtime. The status of a physical Eagle crash is
**unknown**.

## Reproduction and scope

`python3 scripts/lab_prepare_actor_isolation.py` extracts the actual
`EagleDiagnosticLogger.log` method into a small Swift fixture. It compiles with
Swift 5 and the project's `MainActor` default, then invokes the same
`globallogger.log` call shape from a nonisolated global worker:

| Fixture mode | Result on this Mac |
| --- | --- |
| No actor data-race checks | Worker appended/emitted and exited 0 |
| Actor data-race checks enabled | Main control exited 0; worker ended with `SIGTRAP` |

This demonstrates the warning is a real checked-runtime boundary violation.
It does not prove Eagle's current Release build crashes. `xcodebuild
-showBuildSettings -project Eagle.xcodeproj -scheme Eagle -configuration
Release` reports Swift 5, `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`, whole-module
compilation, and no explicit strict-concurrency or actor-data-race-check flag.
The fixture does not execute DarkSword, kernelcache capture, iOS, or a device.

## Safe correction path

1. Extract the synchronous diagnostic file/console writer into a separately
   owned nonisolated service with its existing descriptor locks and stable
   ordering. Keep only the visible `@Published` log state on the main actor.
   Route native capture diagnostics through the synchronous writer, then
   enqueue UI presentation on main. Preserve current log filtering, bounded
   lines, file identity, and flush behavior.
2. Make boot-manifest lookup and the cache path resolver nonisolated, with a
   nonisolated diagnostic dependency; explicitly audit `fetchkcache` and its
   validation callback at the worker boundary. Keep reservation, publication,
   vnode redirect/unredirect, offset validation, and retry ordering unchanged.
3. Run the extracted-method fixture with actor checks, a worker capture fake,
   diagnostic order/persistence tests, kernelcache publication/recovery tests,
   and an iOS arm64e Release build. A physical test should then verify Prepare,
   failure/retry, cache recovery, and logs on supported device/build pairs.

Changing these calls to asynchronous main-actor tasks alone would change when
the native capture writes diagnostics. Those messages identify redirect,
publication, and recovery failures, so a timing-preserving writer boundary
must be proven before changing the production path.

## Candidate correction (same day)

The branch `experiment/eagle-prepare-actor-product-2026-12-14` applies the
worker-side correction on top of the file-first `clearWithResult()` change.
`EaglePrepareDiagnosticBridge` is installed when the app initializes its one
global logger. It calls the logger's synchronous `nonisolated log` method,
which uses the existing append descriptor and console writer. A missing
installation emits an explicit bounded stderr message instead of silently
dropping the diagnostic or creating a second file sink. `EagleApp.init`
accesses `globallogger.capture()` before any UI-triggered Prepare can run.

The mutable fields used by the nonisolated write path remain protected by
`fileLock` and `outputWriteLock`; visible `@Published` state is still queued
on MainActor. `log` and `appendraw` now enqueue the UI line and append under
the same `fileLock` that guards `clearWithResult`. Thus whichever operation
acquires the lock first determines both file and visible order. Console output
remains after unlocking because its destination may block. The return of
`log` proves an append attempt completed; it does not guarantee durability
against a full disk or sudden power loss.

The worker selects the boot manifest through `syskcpath(record:)` and
`eagleBootManifestHash(in:record:)`, which receive the synchronous recorder.
The old no-argument APIs remain for MainActor callers. `fetchkcache` is
explicitly nonisolated because its reservation, engine capability, validation
callback and preference invalidation all run on the existing worker. No
admission, exploit, vnode, offset or iOS version logic changed.

`verify_prepare_actor_boundary.py` compiles the historical full logger with
actor checks and observes SIGTRAP on the worker. It then compiles the current
full logger with actor checks and warnings as errors, confirms that the file
append finishes before the worker returns while MainActor is blocked, checks
one visible delivery, checks both clear/log orders and races them 150 times.
`verify_eagle_diagnostic_logger.py`, `verify_diagnostic_reopen_identity.py`
and `verify_boot_manifest_hash.py` also pass. The iOS arm64e Release build
passes without the former 33 actor warnings. These are host/compiler and
unsigned build results; device Prepare, cache capture, retry and recovery
remain to be validated physically on admitted device/build pairs.
