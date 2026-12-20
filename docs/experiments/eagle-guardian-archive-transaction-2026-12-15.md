# Guardian archive transaction, 15 December 2026

## Why this changed

`CompleteStyleUndoStore.commit` used to encode, write and decode an archive of
up to 196 MiB through `EagleGuardianStore.archive` on the main actor. A large
checkpoint could stall the Styles or Scenes screen. Repeated progress commits
used the same transaction UUID as the archive filename, so a failed replacement
could also remove the previous Guardian point.

## Current order

1. Styles saves Pending before its first device change. Each completed part
   saves LastChange. The commit awaits the serial `EagleGuardianIO` actor before
   continuing to the next part. Guardian archive failure is still logged; the
   LastChange record remains available for Undo. A live-only Scene waits for
   `protectLiveChange` before any live effect begins and holds `isApplying`
   during that wait.
2. The worker validates the snapshot and manifest, encodes within 196 MiB,
   writes a private `0600` stage, synchronizes the stage and checks its SHA-256
   through a bounded read. It then publishes with `renameatx_np(RENAME_EXCL)`,
   synchronizes the directory and rechecks the published inode and SHA-256.
   The worker does not suspend between those file steps.
3. Every archive publication uses a fresh UUID filename. The embedded Undo
   `transactionID` stays unchanged. The actor retains the latest verified
   file stamp for up to 32 recent transactions. After a successor is verified,
   it may retire the previous file if its device, inode, size, mtime and ctime
   still match. A changed or uncertain previous file is preserved. A crash can
   leave two valid points. Failed directory sync or readback retains the
   uncertain new file for review. The timeline orders points by publication
   time. Pruning protects the just-published point and all points tied for the
   newest publication time.
4. On startup, the same actor removes at most 64 old, regularly named stage
   files while scanning at most 256 names. They must have been idle for at
   least one minute. It leaves recent files,
   symlinks, other names and completed `.guardian` points alone.
5. Before a new stage is written, an FD-based scan refuses new Guardian
   archives when the private directory would exceed 2 GiB, has at least 128
   owned archive/stage names, or needs more than 512 entries to scan. It never
   deletes old data to make room. Undo LastChange remains available and Eagle
   shows a Guardian warning when archive publication fails.

Scene reserves the shared Styles recovery transaction synchronously before its
task starts. A mixed Scene passes its token only to its own Styles call; direct
Styles, Undo and Restore wait until the Scene finishes. This prevents an async
live-only archive or queued mixed Scene from sharing Pending/LastChange with a
separate Styles action. Scene also keeps a token-bound result receipt because
the Styles screen can consume its notification while Scene awaits completion.
The receipt is consumed once when Scene builds its component report.
Guardian restore checks that reservation before marking Styles busy. A mixed
Scene applies Dock or icon changes only when its own Style has changed a part
and the final Undo commit succeeded with the prior live configuration in the
snapshot. If a referenced Style pack is missing or Undo fails, Eagle reports
those live parts as blocked and leaves them unchanged. The Scene clears an
unconsumed live-change marker before releasing its reservation, so a later
Styles operation cannot inherit it. A live-only Scene still creates its
recovery point before changing Dock or icons.

## Verification

`verify_guardian_async_io.py` compiles the production actor and codec in an
isolated Swift fixture with strict concurrency checks. It tests a large archive,
exact Undo transaction and filename IDs, cancellation before and after rename,
failed directory sync, modified published bytes, symlink collision, outside
destination, three concurrent archives, quota and stage cleanup. The companion
`verify_guardian_memory_bounds.py` exercises listing, late verification and
pruning, including equal publication times. `verify_style_recovery_storage.py` and
`verify_style_recovery_reads.py` exercise the actual Undo store's await path and
legacy authority. Host fixtures sampled a 9 MiB archive at 0.07–0.13 seconds on
this Mac; that is not an iPhone latency or battery measurement. These are host
fixtures, not an iPhone effect test.

## Remaining limits

- Encoding LastChange and Pending, and some legacy migration work, still occur
  on the main actor. This change moves the Guardian archive path only.
- Creating the checkpoint can temporarily retain both snapshot data and an
  encoded payload. The intermediate payload is released before file I/O, and
  the two disk checks use 64 KiB buffers; peak encoding memory still needs a
  physical-device measurement with large legitimate snapshots. A near-limit
  point can cause hundreds of MiB of transient memory and read/write traffic.
- Archive restore now copies points above 8 MiB to an unlinked private scratch
  file before mapping. This avoids mapping a pathname another process can
  truncate, but needs temporary free space and adds disk I/O. Guardian pruning
  still runs on the main actor with a bounded eager read, so a brief UI pause
  remains possible.
- `fsync` success on the host does not prove power-loss behavior on every iOS
  device or filesystem. An archive error leaves Undo and any uncertain bytes
  available for a later review. The existing Guardian restore still validates
  the complete manifest before writing to a system destination.
- Guardian refresh still enumerates all directory names; its eager content
  scan is bounded separately. Very many valid large archives may be retained
  until the user reviews them because conservative pruning does not delete an
  unverified archive. The 2 GiB quota stops new Guardian archives in that
  case; the user can delete reviewed checkpoints in Guardian.
