# Scoped Terminus Duo transaction for Eagle

The pinned Terminus source (`0d8a8480d589a60210fd8b4d599d2b688916bd49`) plus PR #15 (`ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`) defines three exact Duo SpringBoard routes: `iPhone19,4 / 24A94425`, `iPhone19,2 / 24A446`, and `iPhone16,2 / 24A446` (39-bit VA H18 Phone16, which additionally documents `target_handler_retained=1` / `reboot_required=1`). This document describes the integration contract; Eagle does not yet expose a Duo effect session.

## Lifetime

`demo/app/remotecall/duo_milestone.m` parks a SpringBoard thread on a Mach exception, validates `getpid`, invokes the overlay while the return exception is pending (`9770–9797`), then restores the original state, guard word and exception protocol (`9798–9850`, `9888+`). Eagle must run one bounded Apply or Restore transaction in that window. A long-lived idle SpringBoard session would keep the thread parked and violate the upstream cleanup design.

The kernel session can remain live separately. Before a Duo transaction, `EagleTerminusKernelSession` must hold its own lock and reserve the native gate against all other KRW work. The current lease supports a scoped pattern: `eagle_rc_lease_try_prepare(identity)` while the Terminus session is the only registered session, then `eagle_rc_lease_abort_prepare(token)` after verified cleanup, without calling `old_closed` or `bind_worker`. The reservation blocks `begin_operation` and other Prepare attempts while leaving KRW initialized. An uncertain cleanup must poison the gate with `eagle_rc_lease_finish_session(identity, false)` and keep its journal unfinished. `scripts/verify_terminus_kernel_session_lease.py` tests both outcomes. A dedicated begin/end API with a checked cleanup result is preferable before wiring a real Duo client; the Swift session should not expose a callback that cannot report teardown integrity.

## Worker topology

The Duo demo starts `RCDuoWorkerIOServer()` on a background thread, connects with a random local token, attaches WorkerIO, performs RemoteCall, then quiesces and closes it (`demo/app/demo_run.m:46–64`). The source is `demo/app/remotecall/duo_worker_io.{h,m}`. It uses authenticated loopback socket frames and checks kernel base/slide. The demo Xcode target declares no custom code-signing entitlements; Eagle's actual loopback admission still needs a device check.

The worker server calls `krw_init(nil)` when it starts (`duo_worker_io.m:1132`). Eagle's persistent KRW session must not run that initialization again: `sources/krw/krw_api.m:189–250` continues into carrier setup even when the global context is ready. The copied worker should instead require `krw_is_ready()` and compare its `KRWInfo` with the controller session. Its final quiesce and close must return a checked result. A failed socket exchange or pending TRO script is an uncertain cleanup, not a normal operation error.

## Call, read and write

`RCDuoRemoteDispatch` (`duo_milestone.m:8703–8783`) translates a local shared-cache function, dispatches up to eight integer arguments, and returns the target's `x0` separately from its transport success. It can support `objc_msgSend` and scalar C calls, but the exception message omits floating-point registers, so a CGRect cannot be returned directly.

Eagle's existing structured getters use `NSInvocation` to place a return value in a target buffer (`EagleSources/kexploit/pe/rc.m:2375–2452`). `EagleTerminusAtomicRead` can read that buffer: remote `memcpy` copies target bytes into aligned writable scratch, then `OSAtomicAdd64(0, scratch + offset)` returns each qword through `x0`. The iPhoneOS SDK exports the symbol, and the host proof checks const data, zero words and output-on-failure behavior. The physical transaction must additionally prove shared-cache translation, a known canary, an all-zero word, and cleanup after an injected failure. A false remote dispatch may mean the expected return exception was never reached; the transaction owner must quarantine, not keep dispatching.

The demo writes up to 80 controlled bytes through `setjmp` spill (`duo_milestone.m:8992–9014`). To write an exact shorter target range, stage bytes in an allocated scratch buffer, use remote `memcpy(target, scratch, length)`, and read back through the atomic path. Never spill directly into an arbitrary target address because `setjmp` writes its full context beyond the requested length.

`EagleTerminusDuoTransfer.{h,c}` implements that bounded staging sequence for
1–320 bytes through an injected dispatcher and independent read callback. It
checks a budget before each call, keeps a legitimate zero scalar result
separate from call success, verifies the exact destination bytes, and
quarantines after a failed dispatch/read/free or an expired budget with live
remote scratch. `scripts/verify_terminus_duo_transfer.sh` verifies the
80-byte boundaries, zero bytes, destination canaries, readback mismatch, and
failure cleanup on the host plus an iOS arm64e syntax check. The dispatcher
is **not yet connected** to a live Duo exception transaction.
The helper requires a non-null budget callback, but its dispatcher must also
bound each Mach wait; a budget check cannot interrupt a blocked `mach_msg`.
It does not restore destination after `memcpy`. An effect owner must snapshot
and roll back target bytes separately before it can claim Apply/Restore.

## Current blocker to an executable Duo bridge

The pinned demo only exports `krw_duo_remotecall_getpid` and
`krw_duo_remote_call`. The latter runs ForceQuit's overlay; neither accepts
Eagle operations. `RCDuoRemoteDispatch`, the pending exception and PAC signer
are private to `duo_milestone.m:8703–8783,9280–10041`. A link-time wrapper
cannot use them after the exported call returns because that call restores
SpringBoard state and closes its worker transaction. The first executable
artifact must be a scoped callback inside a copied, attributed Duo module,
replacing the overlay call at `9774` while preserving the cleanup path. It
must expose dispatch, read, cleanup status and a single transaction deadline.

Importing the upstream module unchanged is unsafe for testers:
`RCDuoRemoteDispatch` waits with `MACH_MSG_TIMEOUT_NONE` at `8763`, and the
initial `getpid` return does the same at `9754`. The worker server calls
`krw_init(nil)` at `duo_worker_io.m:1132`, which would reinitialize Eagle's
persistent KRW carrier. Its 600-second accept wait (`1162`) and multiple
180-second quiesce allowances also lack the bounded lifecycle Eagle needs.
The copied module must use finite waits under one monotonic deadline, require
the already verified KRW session, and report uncertain restoration to the
native quarantine gate. Until that source adaptation and a physical second
transaction succeed, no Duo Apply or full Prepare can be reported.

Eagle's `RemoteCall` renderer also requires `creatingExtraThread`, live
read/write, main-thread structured return and teardown semantics. Duo's demo
uses the head SpringBoard thread and does not prove an Eagle main-thread
transaction. `eagle_main_get_struct` in `kexploit/pe/rc.m:2375–2452` uses
`NSInvocation` and a remote return buffer. A future adapter must run that
path and host discovery on iOS 27 before routing Dock, Island or Aura.

## Required proof before Eagle enables effects

For each of the two exact tuples, verify on a physical device: selected profile and SpringBoard PID; worker token and kernel base/slide match; scalar `getpid`; remote scratch allocation, exact write and independent readback of nonzero and zero bytes; `NSInvocation` structured return; successful thread/guard restoration; a second clean transaction; and failure-injected cleanup quarantine. Then run Dock or Island host discovery without mutation, followed by Apply and Restore with Eagle's normal readback receipts. Until those checks pass, a Duo kernel profile is a diagnostic candidate rather than a full Prepare provider.
