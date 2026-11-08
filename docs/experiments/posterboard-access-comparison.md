# PosterBoard access experiment: Kamui and worse_query

Reference commit before this change: `59238aa418d314513cdee585dce77abbff01649a`
on `experiment/kamui-tendies`. This work does not change the DarkSword Prepare
matrix or publish iOS 27 support.

## Source and provenance

| Item | Integrated Kamui route | worse_query candidate |
| --- | --- | --- |
| Reviewed source | [Kamui `4023876`](https://github.com/murk-sus/kamui-escape/commit/4023876e9578e9241363782c30ec665c1839f01d), KAMUI 2.3.1 | [worse_query `d1540e2`](https://github.com/forcequitOS/worse_query/commit/d1540e20cd82b974d891e0551ced6d6aeb570ac2) |
| License | MIT; notice and full license are in `lara/licenses/` | Source header says GPL-3.0-or-later; repository `LICENSE` contains GPLv3. Eagle is AGPL-3.0; the licenses can be combined under their section-13 terms, with notices and corresponding source preserved. No worse_query code was copied here. |
| Declared OS | iOS 27.0.1 through 27.2; published example is 27.2 build `24B115` | iOS 26.0 through 26.7.2 and 27.2; repository does not provide a PosterBoard-specific device result |
| Entry | Class-7 query through a signed App Group; the Eagle adapter uses only this route | Class-7 query through an App Group; its demo hardcodes `group.cc.forcequit.worse-query`, though the native function takes a group parameter |
| Reach | One MCM container at a time, subject to ordinary file permissions; no kernel or root access | Lists several MCM container families; no kernel or root access |
| PosterBoard | Eagle's adapter discovers the container, probes descriptor read/write, copies one descriptor with readback, and records a selective restore receipt | General path/token proof of concept. It has no `.tendies` installer, descriptor readback, or selective restore |
| Recovery of App Group cache | Eagle's Kamui bridge moves `Library/Caches` to a backup and restores it, including after an interrupted prior operation | `clean_symlink` removes `Library/Caches` and recreates an empty directory; the original cache is not backed up, and cleanup errors are ignored |

The two native implementations use the same class-7 part-directory symlink idea
for iOS 27. Kamui's broader upstream app also contains MobileGestalt and reset
features, but Eagle did not import or invoke them. The current upstream Kamui
HEAD is newer than the integrated source commit; this experiment does not
silently replace the pinned implementation.

The GPL/AGPL compatibility statement follows [GNU's license FAQ](https://www.gnu.org/licenses/gpl-faq.en.html#v3Notwithstanding).
It does not remove the need to preserve worse_query's copyright and GPL source
obligations if its code is later incorporated.

**Decision:** postpone choosing a base or adding a worse_query adapter. It does
not currently provide a safer PosterBoard operation or a demonstrated advantage
on the same device/build. Its cache cleanup must be redesigned and independently
verified before it is allowed to modify Eagle's App Group. Kamui remains the
sole experimental iOS 27 PosterBoard candidate, not a public compatibility
claim.

## Eagle boundary and safeguards

`EaglePosterBoardAccess` is Eagle-owned. The shared `.tendies` installer expands
and validates a package once, then calls the selected adapter for diagnosis,
access verification, descriptor installation, and exact-path restoration.
Kamui lives in `EagleAdapters/PosterBoard`; its native bridge is limited to
PosterBoard. DarkSword continues through its existing `PosterBoardWriter` path.

The read-only diagnostic records the device model, OS version/build, upstream
adapter commit, tester-selected installation method, App Group entitlements, and
unverified path candidates. It does not consume a sandbox token or write a
PosterBoard file. The separate access verification consumes a token, reads the
three provider directories, and creates/removes one temporary probe. Only that
second step can report verified access. Missing entitlement, token, metadata,
directory, or write permission stops the install with an error.

Kamui installation is limited to one descriptor. The receipt is written before
copy and contains the exact destination plus a SHA-256 manifest of every file
and directory. After copy, Eagle compares a readback manifest. Restore accepts
only a recorded path whose current content matches that manifest (or a subset
if a copy was interrupted), then checks that sibling entries remain. Old
path-only receipts fail closed and require manual review. No general reset,
foreign-descriptor deletion, MobileGestalt edit, or automatic respring is used.
Eagle blocks another Kamui wallpaper attempt while a test receipt is pending.

## Reproducible physical test

1. Record device model, exact iOS version/build, Eagle commit, signer/profile,
   effective `com.apple.security.application-groups`, and installation method.
   Verify the app's signed entitlement and embedded profile refer to the same
   experimental App ID and App Group. The example entitlement plist alone is
   not evidence of this.
2. Keep an independent backup and screenshot of the original Wallpaper picker.
   In the gallery, tap the information button, enter the installation method,
   and save the read-only diagnostic. A candidate path is **not** access proof.
3. Tap the shield button. Save the result and provider counts. If the token,
   read, or temporary write/remove probe fails, stop without installing.
4. Apply one known `.tendies` with exactly one descriptor. Save the copy/readback
   log and destination UUID. Confirm the item appears and can be selected in the
   system picker; a successful copy is not visual proof.
5. Use Eagle's restore control. Save the exact UUID, post-removal counts, and
   picker screenshot. Confirm the original items remain and the test item is
   gone. If verification fails, preserve the app, receipt, logs, and backup.
6. For any future second adapter, use the same device, OS build, signing profile,
   App Group and package. Restore and verify the baseline before switching.
   Never run the next adapter over a partly modified state.

## Evidence boundary on this Mac

The connected iPhone is an iPhone 16 Pro (`iPhone17,1`) on iOS 18.6.2
(`22G100`). There is no paired iOS 27 device in this session. The iOS device
target can be compiled unsigned; App Group signing, installation, token access,
picker visibility, and selective restoration remain untested on iOS 27.
