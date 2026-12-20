# Eagle 1.0.7: first Kamui wallpaper experiment

Nota de evolución: esta página describe la primera prueba limitada a iOS 27.
La [matriz del 13 de diciembre de 2026](eagle-alternative-access-routes-2026-12-13.md#ruta-de-prueba-posterboard-añadida-el-13-de-diciembre-de-2026)
registra la selección experimental posterior para iOS 26.1+ de la serie 26.
Sus pruebas físicas siguen pendientes.

**Estado posterior, 20 de diciembre:** la importación y Restore automáticos de
Kamui y worse_query están [pausados](eagle-posterboard-mutation-pause-2026-12-20.md).
Una prueba de carrera reprodujo el borrado de otro descriptor; el flujo de
instalación/restauración descrito abajo es histórico y no está habilitado en
la rama de integración actual. El diagnóstico y los recibos se conservan.

Branch: `experiment/kamui-tendies`, created from tag `v1.0.7` (`a49db9b`).
This is a single-function experiment, not an iOS 27 support declaration.
The current access comparison and tester procedure are in
[`posterboard-access-comparison.md`](posterboard-access-comparison.md).

## What was reusable before implementation

- Eagle's existing `TendiesInstaller` limits ZIP sizes, expands `.tendies`, finds
  descriptor folders, maps each to one of three PosterBoard providers, and
  randomizes identifiers. The existing `PosterBoardWriter` remains the
  DarkSword/Pocket Poster route.
- Eagle's complete-styles flow already stores paths for selective undo. The
  experimental Kamui route records its own exact destination path for restore.
- Kamui Escape's MIT source supplies the class-7 App Group part-directory
  symlink query, sandbox-extension token handling, and `fsgetpath` container
  discovery. The adapted source is attributed in the
  [Kamui notice](../../EagleSources/licenses/NOTICE_Kamui.md).

## Limits observed in Kamui's source

- The class-7 route on iOS 27.2 requires an **effective, signed**
  `com.apple.security.application-groups` entitlement. Kamui reads the running
  app's group at runtime. A plist in the repository alone grants nothing.
- The escape grants access to an MCM container, subject to ordinary file
  permissions. It does not grant root, kernel access, or arbitrary filesystem
  access. Kamui's own published physical evidence names iOS 27.2 build 24B115;
  that evidence is for Kamui, not Eagle.
- Kamui's `BQResetPosterBoard` removes every entry in all three provider
  descriptor folders, including stock entries. Eagle does not call or include
  that operation. Kamui's built-in apply can write multiple descriptors and
  does not provide Eagle's selective restore receipt.
- App Groups must be enabled on the experimental App ID and provisioned for
  the chosen signer. A sideloading method that drops the entitlement cannot
  run the class-7 route. A developer profile with the right group is still
  only a signing prerequisite; the running entitlement and actual token must
  be checked on the test device.

## Eagle interface and actual capabilities

`EaglePosterBoardAccess` has diagnosis, verified access, descriptor install and
selective restore operations. `EagleDarkSwordPosterBoardAccess` delegates installation to the
existing `PosterBoardWriter`; readable prepared access is needed for restore.
The saved-UUID route remains write-only. `EagleKamuiPosterBoardAccess` uses a
class-7 App Group lease only on iOS 27. It reports read/write access only after
finding PosterBoard, reading its provider folders, and completing a temporary
write/remove probe. It accepts one descriptor
per `.tendies` package, copies it, reads every copied file back, and records
its exact destination. Restore removes only a recorded destination and checks
that it is absent. The gallery offers an access check and a restore button on
iOS 27. No Kamui access is claimed for Dock, Dynamic Island, Aura, themes,
MobileGestalt, or any iOS version other than the unverified iOS 27 experiment.

The original Dock, Dynamic Island, Aura, and theme source files are unchanged.
No allowed-version list was changed. Existing style callers keep the
DarkSword adapter by default.

## Signing the experimental build

1. Register an App Group in the Apple Developer account for the *experimental*
   Eagle App ID, and enable the same group in the provisioning profile.
2. Copy `Config/KamuiExperimental.entitlements.example` to a local plist and
   replace `group.REPLACE_WITH_REGISTERED_APP_GROUP` with the exact registered
   group. Keep that local plist out of a release build until the profile exists.
3. Build for a physical iOS device with `CODE_SIGN_ENTITLEMENTS` pointing to
   that plist, `CODE_SIGNING_ALLOWED=YES`, the intended team/profile and
   `ARCHS=arm64e`. Check the finished app with
   `codesign -d --entitlements :- Eagle.app` and check its embedded profile's
   App Group and `application-identifier`. They must correspond to the same
   App ID and group. Confirm the app actually installs and launches.
4. In Eagle's wallpaper gallery on the iOS 27 device, run the shield access
   check. A signed group alone is insufficient: this check must return the
   three PosterBoard provider counts through a consumed token.

Do not use Eagle's existing private entitlement plist as proof of App Group
provisioning: the current project has no active `CODE_SIGN_ENTITLEMENTS` build
setting and neither existing plist declares an App Group. The provided example
is deliberately separate from Eagle 1.0.7's release signing path.

## One-wallpaper physical test and restoration

Use a volunteer's authorized iOS 27 device and one known `.tendies` package
with exactly one descriptor. Before installing, record device model/identifier,
iOS version and build, Eagle commit, signing method, effective entitlement,
the three original descriptor counts, and a screenshot of the wallpaper picker.
Keep an independent backup of the original PosterBoard state.

1. Use the gallery information button to record the installation method and
   read-only diagnosis. Then run the shield check. Record the provider counts and access error or
   success. If it fails, stop before installation.
2. Install only the one test wallpaper. Record the new descriptor UUID, copied
   file readback result, updated count, and whether the new wallpaper appears
   in the system picker. A successful file copy alone is not appearance proof.
3. Use the gallery's restore button. Record the exact UUID removed, restored
   provider counts, and a second picker screenshot. Verify that the original
   entries remain and the test item is gone. If counts differ or a source
   wallpaper is missing, stop and preserve device logs and backups.

The restore action never calls Kamui's general descriptor reset. Eagle writes
the exact path and file manifest to a private, synced Application Support
receipt before the copy; it also mirrors that receipt in app preferences. A
failed or interrupted attempt can therefore be targeted for cleanup after a
restart. The older preferences-only receipts remain readable. Do not uninstall
Eagle before restoration because both receipts are app-local. Corrupt or
conflicting receipts stop automatic removal; preserve the app and diagnostic.
See [the receipt and recovery details](posterboard-access-comparison.md).

## Results as of 2026-11-08

| Gate | Evidence | Result |
| --- | --- | --- |
| Stable reference | `v1.0.7` tag, build 102 | Confirmed locally |
| Source integration | Eagle iOS device target, arm64e, unsigned Debug and Release builds | Compiled |
| Optional worse_query comparison | Manual iOS 27.2 class-7 flag variant; shared PosterBoard install and recovery; see `posterboard-access-comparison.md` | Source-reviewed and compiled; physical comparison pending |
| Existing feature scope | PosterBoard interface/adapter, wallpaper gallery, localized diagnostic text, and nonisolated device facts changed; Prepare matrix and Dock/Island/Aura implementation stayed unchanged | Checked in branch diff and verifier results |
| Paired physical device | iPhone 16 Pro (`iPhone17,1`), iOS 18.6.2 (`22G100`) | Identified; not an iOS 27 test device |
| Signature | `CODE_SIGNING_ALLOWED=NO`; no App Group profile used | No signed test build |
| Local provisioning inventory | The one available profile authorizes a different bundle ID, not Eagle's | Cannot sign this experiment with that profile |
| Kamui and worse_query access, test install, picker appearance, restore | No iOS 27 device or effective signed App Group available in this session | **Not tested** |

The build and source review do not establish iOS 27 support. Fill this table
with exact device-side evidence after the volunteer test; keep each gate
separate.
