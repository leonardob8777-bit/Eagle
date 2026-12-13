# General stability review — 2026-12-13

Branch: `integration/eagle-general-visual`.

## Changes

- Island and Dock Gallery now reject a prepared Custom Media application if a newer Apply or Restore action started while its frames were being built. The executor order is serialized; restoring cannot be undone by a stale preparation.
- Animated wallpaper imports use a bounded, owned cache draft. Rejected and replaced videos release their copy; an active installer retains the selected video until generation finishes. The importer removes only Eagle's previous-session draft names and the old UUID draft names in Documents.
- App Decrypt consumes a launch attempt once on the UI thread, whether the app foreground notification or the timer arrives first. A failed scan cannot publish stale installed apps after sandbox access is lost.
- App Decrypt requires a complete, regular-file bundle copy before decrypting. It rejects symbolic links and special files, reports main/framework failures, writes the archive to a unique staging path, and moves it to a new IPA name only after ZIP creation succeeds. Existing IPA files are not overwritten.
- Font and catalog parsing now reads only regular files through an opened descriptor, with 64 MB and 2 MB limits respectively. Remote catalogs are downloaded to a temporary file and checked before JSON parsing; the official font hash path uses the same bound.

## Verification and limits

The focused fixtures cover delayed Custom Media Apply followed by Restore, wallpaper draft rejection/replacement/lease cleanup, Decrypt resume gating and bundle copy including external symbolic links, and oversized/symlink font inputs. An unsigned Release iOS build checks project integration. These checks do not prove a visible SpringBoard effect, a completed App Decrypt export on a device, or compatibility on every iOS version and model. Physical tests must check apply, restore, export contents and the resulting system state separately.

The archive writer's former whole-bundle memory use was addressed in the follow-up below. No test IPA was generated in this review.

The general suite ran 285 verifiers (`build/release-95-checks/results.json`): 283 passed initially. The utility-preferences verifier still pinned the pre-backup Icon manager; its reviewed reference was advanced to `e2d3fece` without changing Icon manager. The Vietnamese verifier found five new English messages without translations; Chinese, Russian and Vietnamese entries were added. Both passed on the focused retry (`build/release-95-rechecks/results.json`), giving 285/285 after fixes. The runner lists eight manual or artifact-specific exclusions.

## Follow-up: archive, selection, and temporary storage

- The shared ZIP writer now streams stored file content in 64 KiB blocks, verifies CRC and size on a second pass, checks ZIP32 limits before output, and publishes through a temporary file and atomic rename. It rejects symbolic links, special files, incomplete enumeration, and unsupported compression methods. The public ZIP reader was left unchanged.
- A 128 MiB stored archive peaked at about 4.3 MiB resident memory in the host fixture; Python `zipfile` read the complete payload and a UTF-8 filename. Archive-boundary, failed-read, Dock inventory, Passcode import, theme extraction, icon import and ZIP stability fixtures passed.
- Wallpaper selection results now carry a generation. A late picker result cannot replace a newer selection or start preview playback after the screen exits. Playback requires the Create mode, current tab and active scene. Draft pruning preserves the selected source even when it sits in a draft directory.
- App Decrypt export, Custom Media frames and Custom Media picker copies use process-session names. Each workflow removes only its exact old temporary names on the next use, retaining current-session work and unrelated files. Completed IPA files are excluded.

The writer remains ZIP32-only and reads each input twice. App Decrypt's native binary decryption has separate memory behavior. Physical apply, restore, export contents and iOS 26.0 compatibility still require device evidence; no new IPA was generated.

After these follow-up commits, the full unsigned Release iOS build passed and produced an arm64e `Eagle.app/Eagle` executable. The focused tests above were repeated against the integrated branch; the 285-verifier result belongs to the preceding baseline and was not rerun in full after this follow-up.

## Follow-up: concurrent operations and Passcode downloads

- PosterBoard descriptor imports now have one process-wide entry gate. A second import fails before either caller can reuse the shared `.Trash` bridge; a failed import releases the gate. The fixture blocks one import, rejects an overlapping attempt, then admits a later attempt.
- Custom Media index operations now serialize across store instances. Concurrent saves previously could both report success while only one ID remained in the index. A fixture using two store instances and two 40 MiB videos now verifies both indexed IDs and files remain.
- Passcode catalog refreshes have a generation check. A late result cannot replace a newer catalog or publish stale New Items observations. The out-of-order fixture passes.
- App Decrypt forwards its verified staged main executable to the decrypt function, so the main binary is not reopened from the original installed bundle after staging. The staged-input fixture passes. The native decryption routine can still hold its own large buffers.
- Live Passcode catalog, animated preview and package downloads now reach a temporary file before a bounded regular-file read. They reject symlinks, directories and oversized results before building in-memory `Data`. The catalog/preview cap is 1 MiB and the package cap is 50 MiB, matching the existing payload rules. URLSession may still consume temporary disk space while a remote response downloads.

Focused PosterBoard, Custom Media, App Decrypt, Passcode refresh, payload and transport fixtures pass. These are local behavior checks; device-side apply, restoration, decryption export and iOS 26.0 results remain unverified in this follow-up. No IPA was generated.

The integrated unsigned Release iOS build passed and produced an arm64e executable. The earlier 285-verifier result was not rerun in full after these changes.

## Follow-up: shared download bounds and wallpaper image size

- The bounded temporary-file reader is now shared by Passcode, Wallpaper Gallery and wallpaper sharing. Remote wallpaper catalogs are capped at 1 MiB, downloadable `.tendies` packages at 120 MiB, and shared PNG previews at 20 MiB before an in-memory `Data` is made. Existing catalog, hash and HTTP validation still runs afterward. URLSession can consume temporary disk space while a response downloads.
- Wallpaper sharing reads PNG IHDR dimensions before UIKit decoding and composition. It rejects zero dimensions, either side over 8192 pixels, or over 12 million pixels total. This guards the image renderer against a small compressed file declaring an excessive canvas; it applies to gallery sharing, not user Custom Media imports.

The Passcode, wallpaper transport, project membership and wallpaper sharing simulator fixtures pass. The integrated unsigned Release iOS build passed after this shared-reader refactor and produced an arm64e executable. No device effect or IPA is claimed here.

## Follow-up: original backups, failed publication, and recovery

- MobileGestalt's original snapshot is now read and validated once, written to a private staging name, verified, then linked to `SavedGestalt.plist` without replacing an existing backup. A failed publish leaves no partial named backup. The fixture covers publish failure and another complete backup winning the race.
- Dock Gallery keeps its previous cached frames until replacement succeeds. If publishing the new directory fails, it moves the previous cache back; if recovery also fails, it retains the backup and reports its path. Focused cache commit, path scope and Core module fixtures pass.
- Icon restoration retains its pending receipt if scanning installed apps fails, no eligible backups are found, or any restore fails. Partial apply errors also keep the receipt. The Icon screen now presents the fixup sheet, shows failure and Retry, and prevents dismissal while restoration runs. Focused retry, workflow and backup fixtures pass.
- New Icon recovery messages have Chinese, Russian and Vietnamese entries. The Vietnamese localization verifier passes with 1,448 phrases and 83 runtime templates.
- Island Gallery uses the shared bounded download reader for its 2 MiB catalog and 32 KiB legacy manifest. A saved manifest fallback uses its existing bounded regular-file reader. Catalog parity and 72 package scenarios pass.
- Complete Styles uses the shared bounded download reader and does not retry an oversized response. Icon Gallery limits metadata responses in memory, cleans the temporary archive on HTTP and move failures, and checks its existing 64 MiB archive limit before import.

These checks establish local rollback and resource behavior, not a successful system apply or restore on every device. Icon restore verifies each icon with an available backup, but without a per-icon change receipt it cannot prove restoration of icons whose backup is missing. URLSession may still use temporary disk space until a remote download finishes. iOS 26.0 and physical icon, Dock, Island and MobileGestalt results remain to be verified on devices. No IPA was generated in this follow-up.

The final integrated unsigned Release iOS build passed after localization and produced an arm64e executable. The full 285-verifier baseline from earlier in the day was not rerun after this follow-up; only the affected gates above were repeated.

## Follow-up: Dock download bounds and truthful Style recovery

- Dock Gallery now uses the shared Core response reader for its 512 KiB catalog and 30 MiB package. The reader moved from Adapters to Core so Passcode, Island, Wallpaper, Icon, Styles and Dock use one implementation. A local HTTP fixture verifies exact-size success and rejection of oversized responses with and without an announced length. `URLSession` still downloads to temporary disk before the file-size check; the attempted per-task progress callback did not fire in the local async fixture, so early cancellation was not retained.
- The Dock Store simulator fixture now recognizes the cache rollback introduced earlier: a failed replacement retains the old frames. It still checks the public and owned Store flows for unrelated differences. Catalog, package, membership and integrated Store fixtures pass.
- Animated wallpaper builder drafts now carry a process-session identifier. A later session prunes only Eagle's old build directories, preserving current-session builds, the selected video, unrelated names and symbolic links. The builder simulator fixture passes.
- Complete Styles now keeps failed wallpaper descriptor paths in its receipt and reports an incomplete restore when removal is denied. Undo and Guardian also use structured Dock/icon results; a failed, pending or skipped live result keeps the snapshot available for retry. Descriptor-removal, wallpaper-path, recovery storage/read and localization fixtures pass.

These checks do not prove physical application or restoration on iOS 26.0 or other devices. No IPA was generated for this follow-up.

The integrated unsigned Release iOS build passed after these changes and produced an arm64e executable. The earlier full 285-verifier baseline was not rerun; this follow-up ran the affected gates listed above.

## Follow-up: complete imports, verified Card writes, and ordered gallery actions

- Wallpaper Gallery holds its installation gate until the settling interval ends and the system picker launches. A second tap cannot start another installation during that gap.
- The shared theme archive extractor stops on CRC, decompression and destination-write failures. It no longer reports a partially extracted theme as a complete import; metadata and traversal entries are still skipped.
- Card Styles Apply, Undo and Restore read back the target after each write. An uncertain write triggers a rollback attempt and retains the original backup. The first-copy backup service also recognizes a backup visible only through VFS, so it cannot overwrite that original merely because `FileManager` cannot see it.
- Imported icon themes are built and checked in a separate directory before replacing an existing theme. Publication restores the old directory on failure, or retains its path for recovery if rollback itself fails. Names `.` and `..` and reserved internal prefixes normalize to `Imported Theme`; the publisher rejects those names in destination paths. Temporary and retained-backup directories stay out of the theme catalog. The native icon engine was not changed.
- Public gallery likes now send changes for the same item in order. A late response or count refresh cannot overwrite a newer local tap; independent items remain concurrent. Historical-favorite backfill uses the same per-item order.

Focused archive, Card backup, icon import/catalog, wallpaper overlap, like ordering, membership, localization and Card iOS 16 typecheck fixtures passed. The integrated unsigned Release iOS build passed with an arm64e executable. These checks do not establish an applied system effect or successful restoration on iOS 26.0 or another untested device. No IPA was generated in this follow-up.

The general suite ran 295 verifiers (`build/release-95-checks/results.json`): 294 passed on the first run. The only failure was a utility-preferences source pin comparing the entire Icon manager with an older reviewed commit. That test now checks the migration initializer and preference key directly, while the import and recovery workflows retain their separate fixtures. Its retry passed (`build/release-95-rechecks/results.json`), yielding 295/295 across the initial run and focused retry. The suite began before the final icon-name guard; all affected Icon and membership verifiers were repeated afterward and passed. A second full unsigned Release build after that guard passed and produced an arm64e executable.

The icon publisher now writes and verifies a small atomic recovery manifest before moving the previous directory. On the next theme refresh, it restores an interrupted move only when the manifest and backup are valid and the destination is absent. A failed recovery retains the saved selection for retry. An already present destination is never overwritten; corrupt, symbolic-link or unrelated metadata is left untouched for diagnosis. The interrupted-publication fixture passes, including Unicode names and a failed recovery retry. Icon import, catalog, preference and fixup fixtures also passed after this final change. The final unsigned Release iOS build passed and produced an arm64e executable. The 295-verifier result above predates the recovery addition; its affected gates were repeated. Physical apply and restore remain separate checks for testers, especially on iOS 26.0.

## Follow-up: Prepare, inherited Passcode backups, and JIT discovery

- Prepare now rejects a new attempt while an earlier VFS or Sandbox worker is still running. The rejection occurs before session reset or a new attempt journal, preventing the old callback from being confused with a new attempt. The focused host fixture covers suspended workers and 30 admission/cleanup scenarios; the public and laboratory Prepare matrices pass 50/50 cases.
- Passcode Restore includes both Eagle and inherited Lara backup directories in its missing-destination preflight. If a legacy original exists without a matching digit in the current layout, it stops before writing any other digit. The focused recovery, write-safety, originals and legacy-path fixtures pass. Existing backups and storage names remain in place.
- JIT app enumeration, Info.plist metadata and sorting now belong to `EagleJITAppDiscovery`. The screen still rejects late scan results, and its `enablejit` method, RemoteCall session and native effect path remain unchanged. The discovery fixture covers names, icon candidates, order, false `.app` folders and stale generations; the source-membership gate passes 303 approved files.

The integrated unsigned Release iOS build passed and produced an arm64e executable. The exact iOS 26 expansion gates are recorded in `docs/compatibility-expansion-2026-12-13.md`. Current source admits Prepare on eligible iOS 26.0/26.0.1 hardware, but the Dock/Island executors and renderer still reject that release. This review did not run Prepare or effects on the paired iPhone. It does not assert physical compatibility, visible effects or restoration on iOS 26. No IPA was generated.

## Follow-up: bounded JIT metadata and Dock preparation cancellation

- JIT app discovery now reads each `Info.plist` with Eagle's shared bounded regular-file reader before parsing it. The 4 MiB limit and `O_NOFOLLOW` check reject oversized or symbolic-link metadata; unreadable metadata falls back to the app-directory name while leaving the entry visible. The focused fixture covers XML and binary plists, oversize input, an external symlink, icon candidates, ordering and stale scan results. The JIT native operation is unchanged.
- Dock package preparation checks an already canceled task before ZIP parsing, before each frame and before cache validation/publication. The Simulator fixture cancels after one frame, verifies the staging directory is removed and the old cache remains. It also passes 23 Store and 9 catalog scenarios. Active preparation remains synchronous on MainActor; the view's unstructured Apply task is not canceled merely by leaving the screen, so this change does not resolve that separate lifecycle gap.

The integrated unsigned Release iOS build passed after these changes and produced an arm64e executable. The native Dock Restore path has a separate readback gap described in `docs/compatibility-expansion-2026-12-13.md`. It has not been changed in this integration branch. The iOS 26 renderer gates also remain unchanged. No IPA or physical effect test was performed.

A separate `experiment/dock-restore-readback` worktree (`f7a3a4d3`) now has a red/green UIKit fixture and a minimal native readback candidate for that Restore gap. Its unsigned Release build passes. It remains unmerged pending physical measurement of the two extra remote reads and verification of a visible restored Dock. Neither this experiment nor the integration build establishes iOS 26 effect compatibility.

## Follow-up: visual previews, native scan bounds and truthful recovery

- Card previews now downsample existing image files through ImageIO before
  creating a `UIImage`. The local preview accepts valid artwork above Card's
  16 MiB write limit up to the existing 128 MiB photo-input limit, with a
  640-pixel thumbnail and 100-million-source-pixel guard. The VFS fallback
  also uses the bounded decoder. PDF previews retain their previous path.
- Live Icons prepares each replacement image before clearing the previous
  override. Missing theme entries still request the existing restore behavior;
  missing or invalid replacement files preserve the prior icon. Shape/theme
  loops stop after an unhealthy or timed-out remote session. Setter success is
  still not a per-icon visual readback, and a remote image can remain retained
  until SpringBoard exits if the channel fails during cleanup.
- Home Icon Neon, App Name Color and Battery Aura now bound remote
  `recursiveDescription` length checks inside SpringBoard with `strnlen` and
  reject oversized descriptions before copying or parsing a partial tree.
  Battery also rejects a truncated remote class name before deciding whether
  it belongs to Eagle. The existing RemoteCall transport supports this ABI;
  no Prepare or renderer admission gate changed.
- Complete Styles Passcode Apply now uses Eagle's existing Passcode file access
  port for write/readback and verifies every rollback destination. A failed or
  no-op recovery reports an unverified state instead of saying the earlier
  digits were restored. Original backups and inherited Lara paths remain.
  New recovery and Island renderer messages were translated for Chinese,
  Russian and Vietnamese.

Focused Card, Live Icons, Home, Battery, Passcode, recovery and localization
fixtures pass. The native fixtures use local simulated transport; they do not
demonstrate visible results on iOS 26 or any other physical device. The
combined unsigned Release iOS build passed and produced an arm64e executable.
The full suite ran 299 verifiers: 298 passed initially. The only failure was
`verify_eagle_bundled_overlay.py`, which pinned all of `rc.m` to an older
commit although other native effects have separate reviewed fixtures. The
verifier now checks its overlay function and image helper exactly without
freezing unrelated code; its functional fixture and the failed-only retry
passed. Thus all 299 ran successfully across the initial run and retry, with
eight declared manual/artifact exclusions. Results are in
`build/release-95-checks/results.json` and
`build/release-95-rechecks/results.json`. No IPA was generated.
