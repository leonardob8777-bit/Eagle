# Scene record storage gate (15 December 2026)

## Scope

`EagleSceneManager` persists only Scene metadata in `Scenes.plist`, `LastSceneRun.plist`, and `PendingScene.plist` under Eagle's Application Support directory. This change does not alter the Scene executor, access preparation, Guardian protection, Aura, Style, or Capsule format.

## Contract

- Each startup read opens the Application Support directory and named file without following symlinks. The file must be a single-link regular file with nonzero size at most **16 MiB**. The reader consumes exactly the inspected size, rejects trailing bytes or a changed inode/size/timestamps, and checks the named path again before decoding.
- Legacy XML and binary property lists remain accepted. The reader does not migrate or rewrite a valid legacy file on load.
- Empty, corrupt, changed, or oversized originals are **kept**. A failed Scene library read blocks saves/deletes of that library; a failed Pending read blocks new Scene execution so a previous continuation is not silently replaced. A failed history read blocks history writes. The Scenes screen shows a storage warning and Retry. A stale in-memory Pending value does not show Prepare while its file is blocked. After inspecting or repairing the file, Retry reads it again. The app does not automatically delete or truncate these files.
- New Scene records use the same 16 MiB ceiling, atomic write, and exact readback before the manager reports a save. A record's inode, size, and timestamps must still match the last read before replacement/removal. A stale writer cannot knowingly replace a changed file.
- Scene save/delete updates the visible library and active selection only after the library write is verified. Pending is reported as saved only after its record is verified. Capsule import reports “verified and added” only after Scene persistence succeeds. History write failure is surfaced through the storage warning.

This is a generous metadata ceiling; an older Scene file above 16 MiB is preserved but blocked for manual review. It is not silently discarded. Imported media and artwork have separate storage paths and limits.

## Evidence

`python3 scripts/verify_scene_record_storage.py` compiles the production reader/writer and Pending visibility property. It exercises valid legacy XML, absent, corrupt, and empty startup files, a sparse 16 MiB + 1 byte original, symlink and FIFO rejection, atomic path replacement, in-place mutation, a stale writer rejected after a separate process replaces the file, stale Pending visibility, and safe removal. Source assertions pin the manager's startup reads and persistence-before-success ordering.

`python3 scripts/verify_eagle_scene_aura_pending_gate.py` covers the existing iOS 17/18 Prepare and iOS 26 Aura Scene admission routes. `python3 scripts/verify_eagle_vietnamese.py` checks coverage of all new literal UI messages in Vietnamese, Chinese, and Russian.

An isolated unsigned Release build for generic iPhoneOS with `ARCHS=arm64e` finished `BUILD SUCCEEDED`. `file` identified `Eagle.app/Eagle` as a Mach-O arm64e executable. This establishes compilation, not installation or effects on a device.

## Remaining limit

The Scene executor already clears a previous Pending record immediately before starting a new sequence, including when resuming that same Scene. If the app exits during that sequence, it cannot reconstruct every unfinished component from the cleared record. Simply retaining Pending would restart components already applied and needs an idempotence analysis. Fixing this requires a Scene transaction protocol and a device-backed recovery test; this storage gate does not claim to provide that. Filesystem operations in the app-private directory are checked before write/remove and after readback, but a cooperating external writer can still race a pathname replacement between checks. The exact last-seen stamp and a visible blocked state limit unintended overwrite; they are not a cross-process transaction.

No physical-device behavior is established by this fixture or by an unsigned build. Do not package or publish based only on these checks.
