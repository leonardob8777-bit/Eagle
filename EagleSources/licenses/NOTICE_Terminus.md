# Terminus source notice

Eagle includes the Terminus kernel read/write source and HWX templates from
[Revealer-team/Terminus](https://github.com/Revealer-team/Terminus), commit
`0d8a8480d589a60210fd8b4d599d2b688916bd49`, plus the exact `iPhone16,2 / 24A446`
KRW target profile and H18/A17 carrier adaptations from upstream PR #15, commit
`ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`.

Terminus is licensed under GNU GPL version 3. Its upstream README states an
exception for Dopamine and open-source MIT-licensed forks derived from
Dopamine. Eagle does not claim that exception. The upstream GPL text is in
`LICENSE_Terminus_GPL3.txt`; Eagle's own AGPLv3 text is in
`LICENSE_Eagle_AGPL3.txt`. Distribution of a build containing Terminus must
retain these notices and provide corresponding source under the applicable
licenses.

Terminus credits 0xjohnny (ANE exploit), @ecc521 (KASLR resolver), forcequit
(RemoteCall), htrowii (ANE research), and weezerOSINT (coordination and Zword).
Its vendored `libgrabkernel2` by Alfie CG and `partial` by dhinakg carry MIT
licenses in `LICENSE_Terminus_libgrabkernel2_MIT.txt` and
`LICENSE_Terminus_partial_MIT.txt` respectively. Those files preserve the
original license texts under distinct bundle names. Dependency provenance
remains in `EagleSources/Terminus/third_party/README.md`.

The adapted `EagleSources/TerminusRemote/EagleTerminusLegacyRCCompat.{h,m}`
and `EagleTerminusLegacyRemoteSession.{h,m}` derive from Terminus
`demo/app/rc_compat.{h,m}` and `demo/app/remotecall.m` at the same commit.
They remain covered by Terminus's GPL-3.0 notice. Eagle's
`EagleTerminusAtomicRead.{h,c}` and SpringBoard preflight are separate
integration helpers and do not declare an Eagle effect ready.
`EagleTerminusDuoTransfer.{h,c}` adapts the fixed 80-byte `setjmp` spill
sequence in `demo/app/remotecall/duo_milestone.m:8992-9014` into a bounded,
read-back-checked transfer helper. It has no live Duo transaction owner and
also does not declare an Eagle effect ready.

The import under `EagleSources/Terminus` keeps upstream native code and resources at the pinned commit,
except three local `utils.h` include paths in libgrabkernel2 that explicitly
select its own header instead of Eagle's same-named header, and a documented
opaque-buffer SDK compatibility change in `krw.m` (see
`EagleSources/Terminus/SDK_COMPAT.md`). The two vendored `LICENSE` filenames
are represented by the uniquely named copies above to avoid a duplicate
bundle output.
Eagle routing and feature support are governed separately by Eagle's adapters.
