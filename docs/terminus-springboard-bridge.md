# Terminus SpringBoard bridge for Eagle 1.0.8 (build 112)

Source reviewed: Terminus `0d8a8480d589a60210fd8b4d599d2b688916bd49`.
This note describes the current code boundary. It does not claim that an Eagle
effect works on iOS 27.

`EagleSources/TerminusRemote/EagleTerminusSpringBoardPreflight.{h,m}` now
provides the exact upstream demo route, a read-only live SpringBoard PID
observation, and the currently reported Terminus mapped-KRW bits. It neither
starts RemoteCall nor admits an Eagle effect. Its native host test is
`scripts/verify_terminus_springboard_preflight.sh`. KRW fields are read only
while an Eagle native operation lease is held. `nativeLeaseAcquired == false`
means the fields are unknown because native state was busy.

## Capability boundary

Terminus (`0d8a848` + PR #15 `ae75bf8d`) has nine exact device/build kernel profiles in
`sources/krw/target_profile.m`. Its SpringBoard RemoteCall demo admits only:

| Device | Build | Demo implementation |
| --- | --- | --- |
| `iPhone12,8` | `24B156` | `demo/app/remotecall.m` |
| `iPhone19,4` | `24A94425` | `demo/app/remotecall/duo_milestone.m` |
| `iPhone19,2` | `24A446` | `demo/app/remotecall/duo_milestone.m` |
| `iPhone16,2` | `24A446` | `demo/app/remotecall/duo_milestone.m` (PR #15 H18/39-bit; retains target handler) |

The decision is in `demo/app/demo_target.m:26-41`. No SpringBoard demo route is
present for the other five kernel profiles. This is an upstream capability
difference, not a reason to block their kernel access or unrelated Eagle
features. Retain the exact device/build identity and report each capability
separately.

## Why the demo cannot currently run Dock, Island or Aura

The exported demo API is `rc_run(progress)` in `demo/app/remotecall.h` for
`24B156` and `krw_duo_remote_call(progress, logger, error)` in
`demo/app/remotecall/duo_milestone.h` for the two x1 targets. Both create a
SpringBoard overlay, close the active call session, then return. Neither
returns a live session or accepts Eagle operations.

The useful legacy pieces are private to `remotecall.m`: `rc_session` and
`rc_session_start/call/call_data/stop` around lines 1430-1635, plus `rc_msg`
around line 1999. The Duo equivalents, including
`RCDuoTranslateSharedCacheAddress`, `RCDuoRemoteDispatch` and
`RCDuoRemoteMessage` around lines 8667-8825, are also private. Their live
state is local to `RCRunDuoRemoteCall` around line 9280 and is restored in its
cleanup path. A wrapper that only calls either exported demo function would
test the overlay, not apply an Eagle effect.

The demo can pass integer arguments and write short blocks into target memory
for its own overlay. It does not export a general target-memory read/write
pair. The Duo task-port probe checks `mach_vm_read_overwrite` and
`mach_vm_write` (`duo_milestone.m:7093-7128`); its header states remote VM
operations are denied to this app under the observed AMFI policy. A full
SpringBoard memory transfer path has to be implemented and verified before an
adapter can promise these operations. Treat a zero remote return as data,
not proof that a read succeeded.

Eagle's feature code requires more than a scalar call. `eagle_set_aura_studio`
and `eagle_set_island_aura` take `RemoteCall *` in `EagleSources/kexploit/pe/rc.m`.
That class supplies arbitrary remote calls, read/write buffers, remote object
and selector helpers, structured return values, a main-thread bridge, health,
timeouts, PID identity and teardown. The renderer reads bounds, view trees,
tags and attributes before mutation and during readback. These contracts are
used throughout `rc.m`, including `eagle_main_get_struct` around line 2375.
Substituting a fake `RemoteCall` object would produce unsafe success reports.

## Extractable native interface

The narrow extraction point is a *scoped* session callback in each demo
implementation, invoked after its SpringBoard `getpid` preflight and before
the existing cleanup. A shared adapter would expose:

1. Exact target and current SpringBoard PID, with a preflight error stage.
2. Call and Objective-C message operations with separate transport status and
   returned value; the Duo path must translate shared-cache addresses.
3. Target-memory allocation, bounded write, bounded read and verified free.
   These are **not supplied yet** by the demo. Do not mark this capability
   ready until it has an actual data path and readback on each target route.
4. A main-thread operation for UIKit work, if the selected target thread is
   proven suitable; the demo overlay alone does not establish this contract
   for every Eagle host operation.
5. Explicit teardown outcome. Quarantine an uncertain session and preserve
   the upstream worker/exception lifetime rules; do not start a second
   operation behind failed cleanup.

The public API should return a structured stage and error, including
`unsupported-target`, `kernel-not-ready`, `springboard-not-found`,
`session-failed`, `call-failed`, `host-not-found`, `readback-failed` and
`cleanup-uncertain`. None of those states is an effect receipt.

## Eagle integration points once that interface works

- Keep DarkSword selection and its old version behavior in
  `EagleAccessComposition` and the current Prepare path. Select the Terminus
  provider by exact device/build profile, without applying DarkSword's iOS 26
  limit to the Terminus kernel route.
- Do not invoke `offsets_init()` for iOS 27. It calls `exit(EXIT_FAILURE)`
  outside iOS 16.0-26.0.x in `EagleSources/kexploit/offsets.m:682-686`.
  `EagleAccessManager.run` currently invokes it via `onAdmitted`.
- `EagleSpringBoardEffectIdentity.supportsRenderer` and both gallery executors
  currently reject iOS 27 before a session attempt. Change admission when a
  real Terminus effect provider exists; do not equate kernel KRW or the demo
  overlay with a successful Dock/Island/Aura renderer.
- The native `rc.m` entry points also return unsupported for iOS 27
  (`eagle_set_island_aura` around line 7540; `eagle_set_aura_studio` around
  line 10554). Give iOS 27 its own tested host path. Its existing iOS 26 Dock
  route requires an exact live `SBDockView` with plausible bounds, and its
  Island route requires a visible System Aperture window. Their presence on
  iOS 27 has not been established by the Terminus demo.
- Route each executor's Apply, Restore and readback through the same provider
  session. Publish a receipt only after the exact host and mutation are
  verified, and keep any failed tuple/stage available for tester reports.

## Proof needed before an Eagle effect claim

For each of the three RemoteCall tuples, compile the extracted native code,
then verify on that physical device: SpringBoard PID preflight; a scalar call;
target buffer write and independent readback; main-thread structured-return
readback; clean session teardown; one Dock or Island host discovery without
mutation; Apply and Restore with their normal Eagle receipts. The remaining
Terminus kernel tuples still retain their kernel/VFS capability checks and
should report `remote-call-unavailable` only for SpringBoard-dependent work.

No public, callable session with the required memory and lifecycle contract
can be produced by linking the upstream demo entry points as they stand.
The first code change should extract that contract in copies of the two demo
implementations; its test must distinguish session failure from a legitimate
zero return and prove cleanup after failure.
