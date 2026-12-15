# Dock ZIP entry-count bound, 2026-12-15

`EagleDockGalleryPackageArchive` previously constructed `ZipArchive` without
an entry-count limit. A package under the 30 MiB download cap could still
advertise many central-directory records and make MainActor parse and retain
them before Dock filtered for its 1 or 17 frame names.

The Dock wrapper now passes `maximumEntries: 4096` to the existing ZIP parser.
The parser checks that count before scanning records. Frame names, extraction
order, content checks and cancellation remain as before. This bound is broad
enough for the tested 1/17-frame package formats and allows extra directories;
it can reject a package with more than 4096 entries even if its frame files
are valid. The full remote catalog was not audited for entry counts.

A generated real ZIP with 4097 entries reached inventory before this change;
the new fixture failed on that baseline. After the change, a 4096-entry ZIP
with one frame opens and a 4097-entry ZIP fails before inventory with the
parser's existing `ZipError.corruptArchive`. The 18 real small-ZIP parity
scenarios still pass, including duplicate frame names. This is a bounded-work
guard, not a measured latency improvement or evidence of physical Apply.

The integrated iOS 26.5 Simulator Store fixture passed 23 package and nine
catalog scenarios, including cancellation. The unsigned iOS Release app built
successfully as an `arm64e` Mach-O. No IPA or physical device test was made.

The related [expanded-frame bound](eagle-dock-package-expansion-limit-2026-12-15.md)
rejects large declared frame sizes before extraction. A complete background
preparation worker remains separate work because cache reads, hash, image
decoding, writes and reversible commit currently run synchronously on
MainActor.
