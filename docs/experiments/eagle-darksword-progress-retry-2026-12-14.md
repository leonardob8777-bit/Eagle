# DarkSword progress on retry, 2026-12-14

`ds_progress()` retained its maximum in a function-static variable across
Prepare attempts. After an attempt reached 0.99, `ds_run()` called
`ds_progresssafe(0.0)` for the next attempt, but the monotonic filter discarded
that reset and almost every later progress callback.

The maximum now has file scope and `ds_run()` resets it immediately before
emitting its initial zero. The monotonic check inside `ds_progress()` is
unchanged. The change does not alter DarkSword's exploit path, result,
admission, sockets, kernel primitives or compatibility policy.

`verify_darksword_progress_retry.py` compiles and executes the actual
`ds_set_progress_callback`, `ds_progress`, `ds_progresssafe` and `ds_run`
bodies extracted from the product source. Two native `ds_run()` calls must
each emit zero, increasing intermediate values and 0.99; decreasing values
within an attempt remain suppressed. The baseline at `ce30a1e2` failed with
`second ds_run start did not emit progress reset`; the changed source passed.
The fixture also typechecked for iOS arm64e. The existing validation-reset,
identity-failure, allocation-failure and process-cache fixtures passed.

An unsigned Release iOS arm64e build succeeded and produced an arm64e Eagle
executable. Its 33 warnings matched the existing Prepare actor-isolation
warnings. This host fixture and build do not establish a physical Prepare
result or an iOS 26 SpringBoard effect.

A follow-up fixed the scan phase's own state: `find_and_corrupt_socket()` kept
its last 0.51–0.59 progress bucket in a function-static variable. It is now
local to each scan invocation. The attempt-wide `ds_progress()` filter still
prevents a later scan from moving the displayed progress backward. The new
`verify_darksword_scan_progress_retry.py` compiles and executes the exact scan
progress block and native callback twice. The source at `7bb21919` failed
with `retry scan inherited its previous invocation's bucket`; the changed
source passed, including iOS arm64e syntax. The incremental unsigned Release
arm64e build passed after this follow-up.
