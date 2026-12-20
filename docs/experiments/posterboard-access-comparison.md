# PosterBoard access experiment: Kamui and worse_query

Original reference commit: `59238aa418d314513cdee585dce77abbff01649a`.
Reference before the optional worse_query variant: `b8485ea` on
`experiment/kamui-tendies`. This work does not change the DarkSword Prepare
matrix or publish iOS 27 support.

## Source and provenance

| Item | Integrated Kamui route | Optional worse_query flag variant |
| --- | --- | --- |
| Reviewed source | [Kamui `4023876`](https://github.com/murk-sus/kamui-escape/commit/4023876e9578e9241363782c30ec665c1839f01d), KAMUI 2.3.1 | [worse_query `d1540e2`](https://github.com/forcequitOS/worse_query/commit/d1540e20cd82b974d891e0551ced6d6aeb570ac2) |
| License | MIT; see the [Kamui notice](../../EagleSources/licenses/NOTICE_Kamui.md) and [license](../../EagleSources/licenses/LICENSE_Kamui.txt). | Source header says GPL-3.0-or-later; repository `LICENSE` contains GPLv3. Eagle is AGPL-3.0; the licenses can be combined under their section-13 terms. Eagle's variant retains its [notice](../../EagleSources/licenses/NOTICE_worse_query.md) and [license](../../EagleSources/licenses/LICENSE_worse_query_GPL3.txt). |
| Declared OS | iOS 27.0.1 through 27.2; published example is 27.2 build `24B115` | iOS 26.0 through 26.7.2 and 27.2; repository does not provide a PosterBoard-specific device result |
| Entry | Class-7 query through a signed App Group; the Eagle adapter uses only this route | Class-7 query through an App Group; its demo hardcodes `group.cc.forcequit.worse-query`, though the native function takes a group parameter |
| Reach | One MCM container at a time, subject to ordinary file permissions; no kernel or root access | Lists several MCM container families; no kernel or root access |
| PosterBoard | Eagle discovers the container, probes descriptor read/write, copies one descriptor with readback, and records a selective restore receipt | Upstream is a generic path/token PoC. Eagle applies its alternate query flags to the **same** discovery, probe, installer, and selective restore code. No physical result yet. |
| Recovery of App Group cache | Eagle moves `Library/Caches` to a backup and restores it, including after an interrupted prior operation | Upstream `clean_symlink` deletes the original cache. Eagle's variant uses the same backup and restoration as Kamui instead. |

The two source projects use the same class-7 part-directory symlink idea
for iOS 27. Eagle varies the query flags (`0x8100000000` for Kamui,
`0x8000000000` for worse_query) while keeping the rest of the PosterBoard
pipeline identical. This is a comparison of two configurations of one access
primitive, **not two independent escape mechanisms**. Kamui's broader upstream
app also contains MobileGestalt and reset
features, but Eagle did not import or invoke them. The current upstream Kamui
HEAD is newer than the integrated source commit; this experiment does not
silently replace the pinned implementation.

The GPL/AGPL compatibility statement follows [GNU's license FAQ](https://www.gnu.org/licenses/gpl-faq.en.html#v3Notwithstanding).
The variant's [attribution](../../EagleSources/licenses/NOTICE_worse_query.md)
and [GPL text](../../EagleSources/licenses/LICENSE_worse_query_GPL3.txt)
are included with Eagle.

**Decision:** allow the worse_query flag variant as a manual iOS 27.2
comparison. It is never an automatic fallback. Kamui remains the default;
neither is a proven winner in Eagle until a signed, same-device physical
comparison establishes PosterBoard access, picker visibility, and recovery.
No public compatibility claim follows from compiling either variant.

## Other candidates reviewed

- [AirCard-iOS / AirLift](https://github.com/Mak5er/AirCard-iOS/blob/main/README.md)
  uses pairing, a local VPN, and AirTraffic. Its stated wallpaper range is
  iOS 27.0–27.0.1 and 27.2 beta 1–2; it says 27.2 beta 3 and later are patched.
  This is a genuinely different transport but not a 27.2 stable fallback.
- [bad_query](https://github.com/forcequitOS/bad_query/blob/main/README.md)
  declares iOS 26.0–26.6.1 and iOS 27.0 beta 1–4. Apps such as
  [Placard](https://github.com/frs0n/placard) add a wallpaper workflow on top;
  they do not establish a newer independent access primitive for 27.2.
- [3105](https://github.com/YangJiiii/3105) lists specific early iOS 27 beta
  builds and a PosterBoard lab, but its documented enterprise signing and
  required `com.apple.mobile.MobileHouseArrest` bundle identity prevent a
  drop-in Eagle adapter. It does not list 27.2 as verified.

## Eagle boundary and safeguards

`EaglePosterBoardAccess` is Eagle-owned. The shared `.tendies` installer expands
and validates a package once, then calls the selected adapter for diagnosis,
access verification, descriptor installation, and exact-path restoration.
**Current status:** the experimental adapters and their shared native bridge
reject descriptor installation and Restore before touching a descriptor or
receipt. A deterministic race could otherwise delete another wallpaper;
see the [mutation pause](eagle-posterboard-mutation-pause-2026-12-20.md).
The two class-7 adapters live in `EagleAdapters/PosterBoard`; their native
bridge is limited to PosterBoard. DarkSword continues through its existing
`PosterBoardWriter` path. The picker selects the variant manually on iOS 27.2.
While a receipt is pending, Eagle pins the recorded adapter and disables
switching. Existing receipts remain available for diagnosis and manual review.

The read-only diagnostic records the device model, OS version/build, upstream
adapter commit, tester-selected installation method, App Group entitlements, and
unverified path candidates. It does not consume a sandbox token or write a
PosterBoard file. The separate access verification consumes a token, reads the
three provider directories, and creates/removes one temporary probe. Only that
second step can report verified access. Missing entitlement, token, metadata,
directory, or write permission stops the install with an error.

The paused implementation limits each experimental installation to one descriptor. Before copying, Eagle
publishes a versioned receipt in its private Application Support directory. The
receipt contains the exact destination, the adapter identifier, and a SHA-256
manifest of every file and directory. Eagle synchronizes the file and its parent
directories before copying; a failed sync or atomic rename blocks the copy.
If the last directory sync fails after rename, the file can still be visible.
That is a pending cleanup record, not proof of durable publication; no
descriptor copy was started. Once adapter access is verified, Restore of its
absent UUID target clears that record without removing a sibling.
The older UserDefaults receipt remains a mirror and existing UserDefaults-only
receipts remain readable. A corrupt or conflicting file blocks installation and
restore, with `receiptStatus` and `receiptError` in the read-only diagnostic.
After copy, Eagle compares a readback manifest. Restore accepts
only a recorded path whose current content matches that manifest (or a subset
of complete files if a copy stopped between files), then checks that sibling
entries remain. A file interrupted mid-copy has a different hash: Restore
refuses to remove it and requires manual review. Old
path-only receipts fail closed and require manual review. No general reset,
foreign-descriptor deletion, MobileGestalt edit, or automatic respring is used.
Eagle blocks another wallpaper attempt while a test receipt is pending.
After removal, Eagle synchronizes the UserDefaults mirror before deleting the
file receipt. If synchronization fails, the recorded path remains available for
an idempotent retry; a missing recorded target never authorizes deleting a
sibling. An interrupted temporary receipt file cannot authorize restoration.
The receipt is bounded to 2 MiB and 4,096 manifest entries. Repeated crashes
before the atomic rename can leave temporary files; eight such files stop a
new installation until they are reviewed. These host checks do not establish iOS device durability or visual
wallpaper behavior.

The disabled Restore path checks the manifest before removing the descriptor directory.
PosterBoard could change that directory between the check and the removal;
the sibling-name check would not catch new content inside it. The host
laboratory reproduced deletion of a different descriptor, so the route is
blocked until a recoverable ownership step closes that race and a signed-device
test confirms removal and Restore. The temporary
write-access probe can also remain after a process crash and needs its own
recovery rule before a stable release.

## Future physical test after a safe Restore is implemented

The current build supports steps 1–3 for diagnosis only. **Do not perform
steps 4–6 with the paused bridge**; they describe the validation required
after the race is resolved and the native mutation gate is deliberately
reopened.

1. Record device model, exact iOS version/build, Eagle commit, signer/profile,
   effective `com.apple.security.application-groups`, and installation method.
   Verify the app's signed entitlement and embedded profile refer to the same
   experimental App ID and App Group. The example entitlement plist alone is
   not evidence of this.
2. Keep an independent backup and screenshot of the original Wallpaper picker.
   In the gallery, tap the information button, select **Kamui**, enter the
   installation method, and save the read-only diagnostic. A candidate path is
   **not** access proof.
3. Tap the shield button. Save the result and provider counts. If the token,
   read, or temporary write/remove probe fails, stop without installing.
4. Apply one known `.tendies` with exactly one descriptor. Save the copy/readback
   log and destination UUID. Confirm the item appears and can be selected in the
   system picker; a successful copy is not visual proof.
5. Use Eagle's restore control. Save the exact UUID, post-removal counts, and
   picker screenshot. Confirm the original items remain and the test item is
   gone. If verification fails, preserve the app, receipt, logs, and backup.
6. On an iOS 27.2 test build only, restore and verify the baseline, then select
   **worse_query** in the same information sheet. Repeat steps 2–5 with the same
   device, OS build, signing profile, App Group, and package. Save both logs
   with the exact adapter commit and outcome. Never switch over a partly
   modified state; Eagle blocks selection while a receipt is pending.

Choose a base only after repeating a successful full cycle. A token without
read/write proof, a copy absent from the system picker, or a failed selective
restore is a failed wallpaper result. If both variants pass equally, there is
no demonstrated reason to replace Kamui. If only worse_query passes, limit any
decision to that exact model/build/signature and repeat it before widening the
gate. If neither passes, keep the feature disabled for that build.

## Evidence boundary on this Mac

The connected iPhone is an iPhone 16 Pro (`iPhone17,1`) on iOS 18.6.2
(`22G100`). There is no paired iOS 27 device in this session. The iOS device
target can be compiled unsigned; App Group signing, installation, token access,
picker visibility, and selective restoration remain untested on iOS 27.
