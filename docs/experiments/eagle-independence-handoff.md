# Eagle independence handoff — 2026-11-08

This historical handoff records the original worktree assignment and baseline.
See [Eagle independence progress](eagle-independence-progress.md) for the
current integration status.

## Starting point and meaning of independence

Use commit `f7b5ef5` as the shared code baseline. The earlier
`Eagle-Core-Baseline` worktree has 149 modified/untracked entries and must be
left intact. Its 76 `EagleCore` source paths are already present in this newer
baseline (75 byte-identical); its unique untracked media and Dock Special work
needs a separate review, not a bulk copy.

The GitHub repository reports `fork: false`. Eagle is still a derivative at
the source and architecture level: its Xcode target, entry point, manager,
native backend, some executors, paths and compatibility keys remain inherited.
Keep the AGPL license, contributor history and third-party notices. Renaming a
target or deleting attribution does not replace inherited behavior. Preserve
the installed bundle ID and storage keys until an explicit migration is tested.

## Current boundaries

- `lara/EagleCore` and `lara/EagleAdapters` contain 108 source files in this
  baseline. Dock, Island and Aura have substantial Eagle-owned models, state,
  catalogs and operation coordination. Their native apply/restore executors
  still call the inherited backend.
- `EagleAccessRoute` selects the currently supported full Prepare route.
  `EagleLegacyDarkSwordRoute` is its only full Prepare candidate. Selection is
  permission to attempt, not proof of a prepared device.
- `EaglePosterBoardAccess` isolates wallpaper container operations. Kamui and
  the explicit worse_query flag variant are wallpaper-only experiments; they
  do not prepare Dock, Island or other effects. Their iOS 27 access and picker
  behavior remain untested on a signed physical device.
- `lara/classes/laramgr.swift` still owns Prepare state, native engine calls,
  offsets, VFS, sandbox and RemoteCall orchestration. Native operations also
  live in `lara/kexploit/**` and are called from feature screens. This is the
  main architecture gap, separate from how the UI is named.
- The app still builds target/scheme `lara`, enters through `LaraCustomApp`,
  and uses paths such as `Documents/lara.log` and the persisted
  `lara.interfaceLanguage` key. These need deliberate compatibility handling.

## Worktree ownership

### App worktree — Codex

The delegated Claude Code session was blocked before producing changes. Codex
continues this worktree directly; its branch remains separate from engine work.

Work only in `Eagle-Independence-App` on branch `independence/app`. Own product
models, UI composition, galleries, localization, diagnostics, non-native
services, packaging documentation and inventories. Do not edit:

- `lara/classes/laramgr.swift`
- `lara/kexploit/**`, `lara/lib/**`, `lara/lara-Bridging-Header.h`
- `lara/funcs/isunsupported.swift`
- `lara/EagleCore/Access/**`, `lara/EagleAdapters/Access/**`
- `lara/EagleCore/PosterBoard/EagleKamuiBridge.*`,
  `lara/EagleAdapters/PosterBoard/EaglePosterBoardAdapters.swift`
- `lara.xcodeproj/project.pbxproj` or signing/entitlement files

Start with a self-contained slice: move `.tendies` package parsing,
validation, descriptor discovery and ID randomization out of
`WallpaperGalleryView.swift` into Eagle-owned PosterBoard code. Keep the
existing `EaglePosterBoardAccess` protocol, one-descriptor experiment limit,
receipt, visual messages and current DarkSword wallpaper behavior. This is
file/package logic, not an access-engine change. Then inventory remaining
non-native direct calls from Dock, Island, Aura, passcode, Wallet, file manager
and legacy screens; migrate one feature's non-native state at a time.

First slice completed locally: `EagleTendiesPackage` now owns archive limits,
extraction, descriptor discovery, provider identifiers and ID randomization.
`TendiesInstaller` still performs access verification, adapter installation and
selective rollback. The unsigned arm64e Debug build and source gates pass;
installation, visible selection and restore on a signed device remain pending.

Do not replace working flows with empty facades. For every slice, name the
inherited dependency actually removed, preserve stored user data and public
behavior, run focused checks and a generic iOS arm64e build, and record what
still requires physical verification. Do not use the old dirty worktree as a
merge source or rename the bundle ID/storage keys during this phase.

### Engine worktree — Codex

Work in `Eagle-Independence-Engine` on branch `independence/engine`. Own the
Prepare lifecycle, capability reporting, DarkSword native adapter,
compatibility gates, offsets, VFS, sandbox, RemoteCall, native effect executors
and bridge/project integration. First extract the verified Prepare sequence
from `laramgr` behind an Eagle-owned engine contract while keeping `laramgr`
as a compatibility facade for existing callers. Move real state and validity
decisions, not only forwarding method names. Keep the exact compatibility
matrix, attempt journal, one-run guards, teardown order and failure behavior.
Capability flags must reflect separately verified stages; successful engine
selection alone never enables an effect.

Then connect one effect executor at a time through an Eagle-owned operation
port with apply, target-side readback and selective restore results. Do not
infer Dock/Island support from kernel readiness or PosterBoard access. Keep
Kamui/worse_query isolated to wallpapers until physical tests say otherwise.

## Integration protocol

1. Both branches start from the same baseline and commit reviewable slices.
   Do not push, merge to main, or publish compatibility from source/build alone.
2. Exchange an interface proposal before either branch changes shared
   executor call sites. The app side supplies requests and UI state; the engine
   side owns access, native execution, proof and recovery. Avoid concurrent
   edits to the same file.
3. Integrate commits into a separate branch after clean diffs. Run Prepare
   matrices, kernel pointer guards, project membership, localization and
   unsigned Debug/Release arm64e builds. These are source/build gates.
4. Test signed installation, launch, each exact capability, target-side
   readback and restore on a compatible physical device before calling a
   feature supported. Preserve the existing app identity and user data.
