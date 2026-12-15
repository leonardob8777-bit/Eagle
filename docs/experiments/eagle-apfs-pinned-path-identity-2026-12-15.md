# APFS permission target identity, 2026-12-15

## Finding

The native `apfs_own` and `apfs_mod` paths called `getvnodefor`, which opened a
pathname with `O_RDONLY`, derived its vnode and closed the descriptor before
the kernel mutation. Opening a FIFO without a writer blocked the caller. After
the descriptor closed, a pathname or symlink replacement could make the final
`stat(path)` inspect another object. If that replacement had the requested
owner or mode, the function could report success for a different object.

The File Manager permission sheets call these functions synchronously through
the DarkSword Swift adapters. Icon themes use ownership changes before and
after writing an icon. The Three App Limit uses the manager's ownership route.
OTA and Screen Time call the C functions directly under their own native
reservations. The exported `getvnodefor` itself has no other current source
callers and retains its previous opening behavior.

## Change

`apfs_own` and `apfs_mod` now open once with `O_RDONLY | O_NONBLOCK | O_CLOEXEC`
and keep that descriptor until readback finishes. `fstat` admits only a regular
file or directory before any kernel write. A final symlink still resolves to
its target, as it did before. The vnode is obtained from the pinned descriptor;
zero vnode or fs-node pointers fail before a write. After the existing sync
calls, `fstat(fd)` checks the requested owner or full mode, and `stat(path)`
must resolve to the same device and inode as the descriptor originally opened.
Every exit closes the descriptor. The native lease, compatibility selection,
offsets and kernel read/write algorithm are unchanged.

## Verification and limits

`verify_apfs_path_identity.py` compiles the real `apfs.m` for the host with
simulated kernel reads and writes. Its baseline from `0a75ff8a` blocked for a
one-second timeout when given a real FIFO. It also returned false success
after a regular path or a symlink was substituted during the simulated write.
The new code rejects each case. Stable regular files, directories and a
symlink to a regular file still pass; zero kernel pointers reach no write.
These are host results with simulated kernel effects, not iPhone proof.

A replacement can still happen before `open`, so the caller may select a
different object than an earlier UI row. A replacement after `open` can leave
a mutation on the original pinned inode even though the function detects the
new path and returns failure; this cut cannot roll that native mutation back.
`getvnodefor` remains an exported helper with its original `O_RDONLY` open,
although current permission mutations no longer use that open. Physical APFS
metadata persistence, UI responsiveness on devices, and iOS-version behavior
remain unverified.
