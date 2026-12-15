# Guardian checkpoint memory bounds

## Problem

Opening Guardian previously decoded every `.guardian` archive and retained every complete snapshot, including image and wallpaper bytes, in the timeline model. A legitimate snapshot can contain 192 MiB of encoded data. A collection of twelve large points could therefore retain more than 2 GiB before the user selected a point. The reader also accepted an unbounded archive file.

## Current behavior

- The timeline retains references and display metadata, never snapshot payloads. At most 64 file entries are examined and at most 12 points are displayed per refresh. Additional files remain on disk and the UI reports their count.
- The encoded archive limit is 196 MiB. New snapshots still use the existing 192 MiB payload limit. Files outside the archive limit, non-regular files, hard links, and archives without the UUID filename written by Eagle are not decoded or deleted during refresh.
- Archives up to 8 MiB are eligible for checks while building the list, within a 16 MiB and 16-file eager budget. Other archives show generic metadata and are verified when Restore is selected. Old archives remain in their original format. The Restore path reopens the file without following symlinks, copies at most 196 MiB from the file descriptor, verifies the snapshot and manifest, and checks that the listed file identity, size, modification time, and UUID filename still match. The descriptor itself is checked before and after reading, so swapping the pathname temporarily cannot redirect the bytes being decoded.
- Automatic pruning runs only after a successful new archive. It handles at most eight excess points per archive and only when all examined points were verified, none were left unscanned, and their decoded creation dates can be compared. Refresh itself never removes an archive. Deletion also requires the listed file to match before unlinking.
- The first timeline change left Pending decoding in the view render path. [The asynchronous followup](eagle-guardian-async-io-2026-12-15.md) removes that render-time decoding and details the remaining memory peak when a large Pending record is explicitly recovered. Archive readback can still use substantial temporary memory.

## Compatibility and limits

Legacy points larger than 8 MiB remain restorable but their original title, components, and date are not shown until selected. The list uses the file modification date for them. The archive format and restore payload are unchanged. Refresh enumerates and sorts all directory entries by file modification date before scanning at most 64; a very large number of files can still cost time, and an old file with a newer internal creation date can be left out of the visible 12. More than 64 `.guardian` files may require removing visible points or reviewing files in the app container to reach an older point. Automatic pruning can leave extra large points on disk to avoid deleting a legitimate backup based on incomparable timestamps. [The asynchronous Guardian followup](eagle-guardian-async-io-2026-12-15.md) moves selection and pre-write verification off the main thread and records its remaining memory and disk limits. These are deliberate conservative limits, not evidence that any device restore succeeded.

## Checks

`scripts/verify_guardian_memory_bounds.py` compiles extracted production Guardian methods and exercises twelve 9 MiB points with two distinct files below the 8 MiB per-file Passcode read limit, 64 small archives under the eager budget, a sparse 197 MiB file, a UUID filename that disagrees with its payload ID, lazy verified Restore selection, inode replacement, in-place modification before deletion, safe pruning with a large unverified point, revealing a previously hidden point after deletion, and pruning the oldest of thirteen verified small points. `scripts/verify_eagle_vietnamese.py` checks the updated text in Vietnamese, Chinese, and Russian. The recovery read and model fixtures also pass with the new honest Guardian status wording. The unsigned iPhoneOS Release build passed; physical Restore is a separate gate.
