# Visual handoff through test build 117

## Source identity and preservation

This handoff records the local work following `e3189ae0` on
`feature/eagle-native-neon-20261222`. It preserves the supplied implementation;
it does not introduce another visual redesign or declare a public release.

The incoming work contains 212 paths: 126 modified, 81 new and five deleted.
All 207 existing files match the supplied December 25 build-117 source archive
byte for byte. Before staging, a separate recoverable backup was created and
verified: working-tree archive with SHA-256 manifest, tracked binary patch,
staged patch, Git index and a verified Git history bundle. Deletions are recorded
in the manifest rather than silently omitted from the backup.

The existing test artifact `Eagle-1.0.8-117-test.ipa` identifies itself as
`app.eagle.personalization`, version 1.0.8, build 117, minimum iOS 16.0. Its
SHA-256 is `e048ad58df2113aa060357614a53849e5a60740a2d5e702096c1a09fda723c2f`.
This verifies its identity, not that its compiled executable is identical to a
new build. The source project still declares build 112; the handoff notes say
113–117 used build-time overrides. This integration preserves that setting.
The next test artifact needs a new, explicit build number above 117.

## Changes included

- Custom Eagle iconography, arrows, switches, crack backdrops, navigation and
  transitions; updated Home, Settings, welcome and compatibility screens.
- Eight application-icon variants across Crack, Classic, Leaves and Galaxy,
  with a Settings selector. Fifteen new asset catalogs parse and their declared
  image files exist.
- Reworked Dock, Island, Passcode, Wallpaper and Card galleries, animated-art
  loading, persistent catalog caches and gallery warm-up. Likes hold ordering
  while a gallery remains visible.
- CardSkin browsing, image download handling and a local downloaded-card
  library. Card themes now come from the Eagle-Gallery catalog; old theme IDs
  remain resolvable for historical state.
- Revised Eagle System and applied-style recovery in Settings, retaining
  Guardian. Chinese, Russian and Vietnamese strings were updated.
- Aura preview and controls were restyled. The native monochrome renderer
  introduced in build 112 is unchanged by this handoff.

These are also functional changes, not exclusively graphics: Scenes,
Capsules and Siri/AppIntents execution were removed following the decisions
recorded in the supplied handoff notes. Complete Styles is no longer exposed
from Home; historical recovery remains available. Existing user scene files
are not deleted by this integration. The five deleted source/check files are:

- `EagleSources/classes/EagleSceneAuraExecutor.swift`
- `EagleSources/config/EagleFeaturePolicy.swift`
- `EagleSources/views/system/EagleSceneIntents.swift`
- `scripts/verify_eagle_scene_aura_pending_gate.py`
- `scripts/verify_scene_record_storage.py`

The original Card designs are hidden from the new gallery. Card's active theme
is exposed to VoiceOver but no longer has a distinct visual marker, as also
recorded in the supplied visual-design notes. Preserve these product choices
explicitly rather than describing every previous entry point as unchanged.

## Scope and verification

No incoming change touches `EagleSources/kexploit`, `Config`, the Xcode project
or `EagleAuraNativeVector.h`. No native engine, PAC or EXC cleanup work was
included. Xcode discovers new and deleted Swift files through its synchronized
source group. Core membership preflight identifies 312 registered sources:
141 Core, 106 adapters and 65 services.

An unsigned, fresh Release build for generic iOS succeeded using separate
DerivedData. The resulting app is arm64e, declares minimum iOS 16.0 and contains
seven alternate icons plus the primary icon. This is compilation evidence, not
an installed or signed distribution artifact.

Three Swift actor-isolation warnings remain in the handed-off source:

- `EagleWalletThemeCatalog.swift:97`, calling `init(remote:)` from a synchronous
  nonisolated context.
- `EagleGalleryLight.swift:113`, calling a main-actor initializer from a
  synchronous nonisolated context.
- `EagleCardSkinView.swift:480`, accessing the main-actor `file` property from
  outside the actor. Xcode notes this becomes an error in Swift 6 language mode.

There is also an expected AppIntents metadata warning after the removal of that
dependency. The project currently uses Swift 5 language mode. These warnings
were recorded without silently changing the implementation.

All 17 focused checks passed:

- `verify_eagle_surface_theme.py`
- `verify_eagle_aura_signature_styles.py`
- `verify_eagle_aura_mode_policy.py`
- `verify_wallet_theme_gallery.py`
- `verify_passcode_screen_access.py`
- `verify_eagle_identity_projects.py`
- `verify_passcode_gallery_transport.py`
- `verify_eagle_custom_media_crossflow.py`
- `verify_eagle_custom_media_apply_order.py`
- `verify_wallet_card_safety.py`
- `verify_wallet_card_crossflow_gate.py`
- `verify_style_recovery_reads.py`
- `verify_animated_wallpaper_installer.py`
- `verify_eagle_vietnamese.py`
- `verify_island_gallery_selection.py`
- `verify_eagle_island_load_flow.py`
- `verify_gallery_session_lifetime.py`

The complete release suite was not run. These checks cover selected visual,
catalog, lifecycle, identity and recovery contracts rather than every feature
or the native engine. `git diff --check` also passed.

No IPA is generated, no device is installed or operated, and no GitHub push or
publication is performed by this integration. The user's earlier physical test
report is separate evidence; this review does not add new physical validation
or certify readiness for a general release.

## Review items for subsequent corrections

- Card image validation pins catalog bytes, SHA-256 and 1200×757 dimensions,
  but does not require the decoded ImageIO type to be PNG. A focused local
  fixture using the production rules accepted JPEG bytes with a matching
  catalog hash/length under a `.png` URL. This is a format-contract gap, not
  evidence of arbitrary file access or a demonstrated device crash.
- Card catalog loading processes every accepted theme and uses detached image
  tasks without propagating caller cancellation. The schema allows 200 images
  of up to 4 MiB each, so its allowed persistent image payload can reach
  800 MiB. That is a bound inferred from source, not measured RAM, battery or
  current production-catalog usage.
- Saved-appearance recovery in Settings appears for an active style, Undo,
  an operation or a present Passcode original. An uncertain-original result
  alone does not expose this section. Guardian remains a separate route.
- The focused Card catalog check typechecks models and store, not the entire
  Card screen. A full application compile is required to cover that screen.

These items are documented without changing the handed-off implementation;
the user will provide the next reported errors before targeted corrections.
