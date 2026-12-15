# Island frame identity at Apply, 2026-12-14

The Island package preparer checks the ZIP and all 17 PNG hashes. Previously,
`rc.m` later reopened `frameNN.png` by pathname and checked only its size and
1200 × 500 dimensions. A second valid PNG substituted after preparation could
reach the native texture transfer. The same window existed for rendered custom
Island media.

Apply now carries the 17 hashes from the validated in-memory gallery manifest
or from the bytes produced by the custom media renderer. The Objective-C
configuration accepts exactly 17 lowercase SHA-256 digests and clears itself
after the transaction. The native installer opens the frame directory without
following a symlink, reads regular single-link files through `openat`, enforces
the 2 MiB frame limit, and hashes the same `NSData` later decoded by `UIImage`.
It repeats this check for both the detached poster and the attached Live
animation. An incomplete receipt fails before any native Apply call. No files
are opened in SpringBoard; only the existing bounded image transfer remains.

The native reader fixture first failed on the unmodified tree because no
read-time identity check existed. After the change it accepted the original
PNG and rejected another valid 1200 × 500 PNG, a symlink, a hardlink, and an
oversized file. It also exercised the production configuration function with
valid, short, uppercase, missing and overlong receipts/paths. The existing
package gate passed 70 public/owned scenarios and now exercises the owned
`prepareVerified` path, checking that a successful receipt matches the
validated manifest. Custom media frame tests passed with a generated 17-hash
receipt. The production Island installer passed its simulator animation check:
detached poster, moving 17-frame loop, geometry, Reduce Motion and failure
path. The unsigned Release `arm64e` build passed and its `rc.o` dependency
record includes `EagleIslandFrameReader.h`.

Hashing adds at most 17 bounded frame digests per installation stage, over
bytes already read for decoding. It does not prove performance or SpringBoard
effects on a physical device. Backup auto-recovery remains disabled; this
change only closes the read-time identity gap needed before evaluating it.

Review found a separate lifetime risk for imported media: the temporary frame
package removes its directory in `deinit`, while Island and Dock waited for
their remote call after extracting a URL. Both native dispatch closures now
retain the package until the call finishes and its response is delivered. A
fixture using the real package and optimized Swift paused both remote
preparation and the native boundary. The frame remained during both waits and
was removed after the native response.
