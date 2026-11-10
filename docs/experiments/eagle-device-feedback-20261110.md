# Eagle experimental device feedback — 2026-11-10

Reference before this investigation: `08a5d315e9171629c5e1b35576897116c0175ddb`,
also retained as `reference/independence-before-device-fixes-20261110`.
Work remains on `independence/integration`; no installation or main merge.

## Report and device evidence

The user reports that Prepare completes quickly. Changing Island themes and
the first Aura Studio → Island neon attempt after Prepare sometimes freeze the
phone until it restarts. Downloads/applying also feel slower; a failed theme
can apply after leaving and returning. Other features are provisionally reported
as working, not exhaustively verified. The user confirmed the incidents and
screenshots were from November 9, not November 10.

Read-only device queries confirm iPhone 16 Pro (`iPhone17,1`), iOS 18.6.2
(`22G100`), installed Eagle 1.0.7 build 102. Version/build alone do not identify
the installed source commit. Three existing app logs were copied without
modifying device files. They remain locally in ignored `build/device-review-20261110`.
The accessible system crash-log inventory did not contain an Eagle,
SpringBoard, panic or watchdog report for these incidents. No effect was run
to reproduce the freeze on the user's only phone.

## Confirmed restore defect

The November 9 log shows Violet Lightning applied at 02:44:40–02:44:43 local
time. Fresh-session setup took 2.000 seconds; the native effect took about
0.5 seconds. Package preparation precedes that interval and was not timed in
the old log. This is not a measurement of a regression against the old IPA.

At 02:44:54–02:44:56, restoration completed with `result=0`, a stable PID,
healthy transport, no timeout, and native `restore.verify` success. The Island
Gallery then incorrectly required the Apply surface flag and safety-locked the
session. Dock Gallery had the same incorrect result interpretation.

The fix accepts exactly zero for restoration and retains the surface-bit
requirement for Apply. PID, health, timeout and error checks still run first.
Only successful restoration clears persisted verification with the current PID.
No native engine, session transport, compatibility, entitlements, preference
keys or restore implementation is changed. The incorrect gate and fresh-session
policy both already existed in public source reference `823ab22c`.

## Download findings

Both catalogs returned HTTP 200 from the Mac. The actual packages named in the
screenshots—Dock Fortune Storm (`more-static-148`) and Island Violet Lightning—
also returned HTTP 200 with matching catalog sizes and SHA-256, valid ZIP CRCs,
expected frame counts/dimensions, and matching per-frame Island hashes.
Their measured download times in this check were about 0.8 and 1.1 seconds.
Other sampled Island packages took 17–18 seconds, demonstrating variable
network time from the Mac, not reproducing the iPhone's failure.

The existing generic error conflates transport, integrity, decoding and local
file errors. The failed iPhone download was not captured with a precise cause.
Dock's synchronous package decode/write path still runs on MainActor; this is
a performance concern, not a demonstrated cause of the device restart. It has
not been changed speculatively in this fix.

## Verification and remaining work

`verify_gallery_restore_result.py` reproduced the zero-result restore failure
before the fix and passes 56 response cases after it, using the production
response gates with simulated transport/state. It checks Apply flags, exact
restore result, stale PID, unhealthy transport, timeout and native error.
The Island duplicate-operation gate passes 40 concurrent rejection attempts.
The existing Dock Apply and mixed Apply/Restore flow tests pass.
The arm64e iOS Release application build passes. The isolated Core/benign-adapter
module passes Debug and Release. Aura session/result admission gates pass with
36,678 and 76,051 simulated scenarios respectively; these do not exercise the
native operation or prove that the reported freeze is resolved.

Historical extraction tests normalize only the exact, separately tested restore
gate when comparing unrelated source with the old baseline. Two broader gates
already fail on untouched `08a5d31`: Island action-flow's visual normalization
expects three swatch styles instead of one; Dock model's favorites normalization
rejects the current favorite callback wiring. These are recorded as existing
test-maintenance gaps, not reported as passing or altered to conceal failures.

Pending: identify the Aura Studio Island freeze with a matching final operation
log or system report; capture stage-specific download errors/timings; measure
and improve package-processing responsiveness; physically validate the corrected
restore behavior. No claim is made that the freeze, network failures or slower
applying are fixed by the restore-gate correction.
