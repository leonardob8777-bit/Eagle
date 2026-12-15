# APFS permission native lease, 2026-12-15

## Finding

`EagleDarkSwordFilePermissions.changeMode` and
`EagleDarkSwordAPFSOwnership.changeOwner` called `apfs_mod`/`apfs_own` without
reserving the native RemoteCall/Prepare operation gate. Both C functions
resolve a vnode and use the global DarkSword kernel read/write transport.
Prepare could replace that transport during a call. A call before the first
successful Prepare could also enter because generation zero is admitted by the
operation gate. The mode route is used by File Manager; the owner route is
shared by File Manager, icon themes, the three-app screen and
`EagleAccessManager.apfsown`. OTA and Screen Time have separate outer native
reservations already and do not call through these Swift adapters.

## Change

Each Swift adapter now acquires `eagle_rc_lease_begin_operation` before vnode
resolution and balances a successful acquisition with `defer`. Under that
reservation it also checks `ds_is_ready` before calling APFS. A busy Prepare,
poisoned transport or unprepared DarkSword fails with `false` without a kernel
write. `ds_is_ready` reads the readiness set by `ds_run`; the native lease
prevents another admitted Prepare from changing it during the call. The
existing path, UID/GID, mode and success criteria are unchanged. Ownership is
reserved in the shared adapter, so callers do not add a duplicate lease.

## Verification and limits

The existing permission fixture was first extended to require a lease while
the fake `apfs_mod` ran. It failed on the prior adapter with `Mode mutation ran
without a native lease`. With the change, `verify_file_permissions.py` passes
9 mode and 15 ownership forwarding cases plus five icon pipeline cases;
`verify_apfs_ownership_adapter.py` passes exact owner arguments, native
success/failure, busy and unprepared rejection and balanced lease release.
`verify_file_permissions_bindings.py` retains the selected adapter and icon
caller boundary. All native effects in these host fixtures are simulated.
The direct DarkSword call inventory now records the reviewed readiness checks:
one in the ownership adapter and two in the file-permissions adapter. Both
files remain tracked, so another direct call will still fail that gate.

This cut protects each APFS operation. An icon theme can still reach Prepare
between its two distinct ownership changes, and a File Manager permission
sheet opened before Prepare can retain an old row. The sheet requires a
generation-bound UI guard in a separate cut. `getvnodefor` opens the path and
later APFS verifies it with `stat`; both follow symbolic links. A native
session lease does not pin the path or protect against another process
replacing its target. The `DISABLE_REMOTECALL` laboratory Prepare route also
does not reserve the native gate. No device Apply/Restore or cross-version
APFS behavior was verified here.
