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

The archive writer still holds bundle contents in memory while constructing an IPA; large App Decrypt exports need a separate streaming-archive improvement. No test IPA was generated in this review.

The general suite ran 285 verifiers (`build/release-95-checks/results.json`): 283 passed initially. The utility-preferences verifier still pinned the pre-backup Icon manager; its reviewed reference was advanced to `e2d3fece` without changing Icon manager. The Vietnamese verifier found five new English messages without translations; Chinese, Russian and Vietnamese entries were added. Both passed on the focused retry (`build/release-95-rechecks/results.json`), giving 285/285 after fixes. The runner lists eight manual or artifact-specific exclusions.
