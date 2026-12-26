# Terminus VFS boundary for Eagle 1.0.8 (112)

The Terminus profiles provide a checked kernel read/write transport for seven
exact device/build pairs. They do not publish Eagle's VFS or sandbox object
layouts. The `iPhone19,4` / `24C65` profile publishes no arbitrary mapped
kernel read/write capability. A successful Terminus KRW probe therefore is not
evidence that Prepare, file operations, or any Eagle effect is ready.

`EagleTerminusVFSBoundary.swift` is an isolated file-access contract. It accepts
an exact profile and a live, probed KRW session; a future backend must then
prove its exact layouts and reversible file access on that same generation.
Each operation requires a native session lease. The boundary currently has no
production backend, so initialization returns `backendUnavailable`, all file
operations fail, and no VFS readiness flag is set. The Swift test uses a
synthetic backend solely to exercise admission, stale-session rejection,
reentrant invalidation, and return values.

## Why the current VFS cannot be swapped onto Terminus

- `kexploit/pe/vfs.m` calls `ds_kread*`/`ds_kwrite*`, obtains DarkSword's
  process/task, and traverses vnode, namecache, and task VM map fields using
  its existing offset table. `vfs_init()` sets `g_ready` when proc/task looks
  plausible; it can return zero even when root vnode discovery fails. File
  overwrite changes VM map entry protections before copying mapped bytes.
- `vfs_read()` is an ordinary `open()`/`pread()` path, and `vfs_write()` is
  unimplemented. Neither is a Terminus kernel file transport.
- `kexploit/pe/sbx.m` depends on DarkSword primitives and fixed proc_ro,
  ucred, label, and sandbox-extension offsets. Its existing-access probe is
  useful when the app already has access, but it does not validate an iOS 27
  sandbox mutation or replace a file transport.
- `kexploit/offsets.m:682` exits the process for any OS outside 16.0 through
  26.0.x. `offsets_init()` must not run on iOS 27. `resolvekernoffsets()` may
  resolve kernproc, rootvnode, proc size, and translation data from a matching
  kernelcache, but it does not establish the full VFS/VM-map/sandbox layout
  or verify the resulting file operations. Its later structure tables are
  hardcoded for older systems.

## Evidence needed to implement the native backend

1. Obtain the exact iOS 27 kernelcache for each device/build under test and
   derive a separate, versioned layout record. No matching `.im4p` or IPSW
   fixture was present in this workspace during this audit. A cached image
   can be exported through Eagle's Terminus kernelcache export path when a
   tester has staged it.
2. Validate live self proc/task and root vnode pointers, pointer decoding,
   proc_ro/task/map links, vnode and namecache fields, and VM map entry and
   protection fields. Reject an unknown or mismatched layout. Terminus
   `target_profile.m` does not contain these fields.
3. Build native file list/read/overwrite/zero operations under the Terminus
   session lease. Verify a reversible scratch-file write, exact readback, and
   restoration on the physical target. Surface each native error and refuse
   VFS readiness after a failed restore. Do not treat ordinary `pread()` or a
   successful KRW probe as file access proof.
4. Validate sandbox/file-access behavior independently. Prepare can report
   sandbox ready only after a positive access probe or a separately verified
   iOS 27 sandbox implementation. Preserve the existing readback and restore
   gates used by Eagle features.

The boundary is intentionally unregistered for full Prepare until those
pieces exist. `python3 scripts/verify_terminus_vfs_boundary.py` compiles and
runs its isolated Swift fixture; it does not establish physical-device
compatibility.
