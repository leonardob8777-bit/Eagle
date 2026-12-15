# Eagle independence progress — 2026-11-09

## Estado del motor — 2026-12-15

**Eagle funciona sin instalar Lara, pero aún usa piezas nativas derivadas de
Lara.** El objetivo es conservar DarkSword y mantener su integración desde
Eagle, aprovechando implementaciones independientes con procedencia y licencia
comprobadas. La app ya posee rutas, servicios, adaptadores y pruebas propios,
pero el registro de Prepare solo instala `EagleDarkSwordPrepareEngine`;
`RemoteCall`, VFS y otros consumidores aún usan primitivas `ds_*` heredadas.
El inventario actual cuenta 381
referencias en 15 archivos fuera del adaptador de Prepare, incluidas 378 en
13 consumidores genéricos. Su [puerta de regresión](../../scripts/verify_eagle_engine_native_boundary.py)
se fijó a esta referencia para impedir que vuelvan llamadas ya retiradas.
Eso protege el avance; no sustituye el backend.

La [auditoría de sesión nativa](eagle-native-backend-session-boundary-2026-12-14.md)
define la identidad, capacidades y cierre que necesita una migración real.
La [comparación de alternativas](../architecture/eagle-engine-alternatives-2026-12-15.md)
evalúa proveedores de otras capacidades; no exige abandonar DarkSword ni
resuelve por sí sola la separación de Lara. Una sustitución del código nativo
de Lara exige comparar el DarkSword independiente y los servicios que Eagle
necesita, además de conservar atribución y datos de usuarios. No se cambió el
motor ni la compatibilidad de iOS 26 en esta revisión.

## Estado de arquitectura revisado — 2026-12-13

Eagle ya tiene Core, servicios, adaptadores, preferencias y diagnósticos
propios para gran parte de la app. La ruta de Prepare todavía selecciona solo
`EagleLegacyDarkSwordRoute`, que llama a `EagleDarkSwordPrepareEngine` y al
`ds_run` nativo. Los efectos remotos siguen usando `RemoteCall` y `rc.m`.
Esta es una dependencia funcional real; la separación no está terminada y
no se debe reescribir el motor sin probar cada capacidad y su restauración.

`CompletePasscodeStyleEngine` ahora reutiliza `EaglePasscodeFileAccess` para
Apply y rollback y relee cada dígito recuperado. Esto elimina otro uso directo
del gestor heredado en esa transacción y evita informar una restauración no
verificada. Los nombres `lara.*`, las rutas de backup heredadas, el bundle ID,
los logs históricos y los créditos se conservan donde protegen datos,
actualizaciones y atribución. Su presencia nominal no equivale a una llamada
activa al motor Lara. La ampliación de iOS 26 tiene puertas separadas de
Prepare y renderer; véase
[`compatibility-expansion-2026-12-13.md`](../compatibility-expansion-2026-12-13.md).

Esta revisión se apoya en código, fixtures y una compilación sin firma. No
acredita Prepare, efectos ni restauración física en iOS 26.

## Real app boundary and Styles cache refresh — 2026-12-01

The active `Eagle` scheme is the production app and its wallpaper gallery calls
the production installer. `preview/EagleInterfacePreview` is a separate visual
fixture. The uncommitted Dock/Island local media preview was saved as a
reversible Git stash named `WIP SurfacePreview visual-only 2026-12-01` and is
absent from the active source tree. It never installed a system effect.

Styles downloads now keep the prior verified cache entry until a replacement
has been written. New entries store payload and SHA-256 together in one atomic
file, preventing a failed second write from deleting or mismatching the
previous entry. Existing Eagle and Lara cache pairs remain readable through
the established one-time migration rules. An invalid new entry does not fall
back to older bytes, and explicit removal clears both formats. The focused
cache fixture passed 23 scratch cases plus cross-process migration and removal.
After removing the local preview from the active tree, clean unsigned iOS
arm64e app builds passed in Debug and Release. Both have the same file inventory,
`Info.plist` and directly bundled localization files as the `c5f1d1d` build
products. Generated `Assets.car` and App Intents NLU bytes differ across builds;
this comparison does not claim byte-identical bundles.

This change does not expand iOS admission or validate Kamui or worse_query on
a device. Installation, visible effects and selective restoration remain
separate physical tests. A read-only device inventory found one available
physical iPhone 16 Pro on iOS 18.6.2 (22G100), and no available iOS 27 device.
No app installation was attempted. The current build logs are under
`build/eagle-real-app-20261201/`.

## Feature availability in the Compatibility Center — 2026-11-20

The Compatibility Center lists wallpaper preview and sharing, and photo and
video import in Eagle Composer, as activities available before Prepare. Its
system action rows display the existing prerequisites for wallpapers, Dock,
Island, Aura, Passcode and Wallet. The model's statuses describe prerequisites.
Each feature retains its existing apply and restore checks.

Kamui and worse_query are listed as wallpaper experiments awaiting physical
testing in Eagle. The gallery and the Compatibility Center share the existing
presentation rule for experimental wallpaper installation. The center displays
its pending test status before consulting any wallpaper admission state.

The 10 model cases, 50 Prepare matrix cases, gallery access, channel policy,
localization and isolated Core builds passed. The current iOS admission policy
and native access implementation match `8fa7d8e`.

Clean unsigned arm64e Debug and Release builds preserve the reference bundle
identity, file inventory and App Shortcuts. The production SwiftUI view was
reviewed in a separate Simulator fixture with mocked Spanish statuses and
large accessibility text. Logs and captures are in
`build/eagle-compatibility-center/`. Physical feature verification is pending.

## Distribution, support and attribution — 2026-11-20

The stable and nightly catalogs now refer to a shared copy of the Eagle app
icon under `design-assets/branding/`. The catalog verifier checks the artwork
and all six references. Both catalogs retain their bundle identifier, versions
and download links from `45a7b07`. The revised catalogs and artwork are ready
to be published together.

Laboratory help uses Eagle's shared Telegram link, and Credits identifies
roooot's role on Lara. Both strings are available in all five interface
languages. The earlier handoffs now point here for the current status, and
local links to the Kamui and worse_query notices resolve in the current tree.

The catalog, Laboratory navigation and localization checks passed. Clean
unsigned arm64e Debug and Release builds preserve the reference bundle
identity, resource inventory and App Shortcuts. Build logs are under
`build/eagle-independence-polish/`. Signed device validation is pending.

## Active customization screen boundaries — 2026-11-20

Dock Gallery and Island Gallery now keep their existing effect executors in
`EagleAdapters/Access`. Aura Studio, Battery Aura, Home Icon Neon and Home
Label Color use feature adapters that keep the native session object out of
their views. The Dock capacity actions in Customize and Scenes forward through
the existing SpringBoard effects adapter. Their session ownership and result
handling remain with the existing callers.

The reference for this cut is `755cd93`. Source comparisons preserve the
existing effect arguments and order, session checks, messages and restore
paths. The native implementation, app identity and signing settings match that
reference. The JIT view remains in the legacy Tweaks menu outside the current
app shell.

The focused Gallery, Aura, Dock capacity, session lifetime and stored-value
checks passed. The project membership check covers 283 sources. Clean unsigned
arm64e Debug and Release builds passed with matching bundle file lists,
Info.plist, resource hashes and App Shortcut contents. The incremental build
omitted the generated Shortcut YAML, so the bundle comparison uses clean
builds. Results are in `build/eagle-screen-access-verification/`.

## Final four-block validation — 2026-11-19

The four targeted active namespaces/defaults have been replaced: engine
preferences, utility preferences, resource defaults and native probe names.
Saved custom repository choices, legacy import/read paths, the installed
bundle ID and required attribution are intentionally retained. This is a
specific dependency/naming milestone, not a statement that every inherited
algorithm was rewritten or that the source has ceased to be derivative.

Twenty-three focused verifiers passed. `verification-results.json` under
`build/eagle-four-blocks-verification/` records their logs and SHA256 values.
Coverage includes engine migration/concurrency/restart, identity and T1 scalar
helpers, the two UI preference migrations, icon workflows, logger file
writers, native-name parity, bundled overlay ownership, the authorized font
catalog/cache/preparation guards, compatibility matrices, recovery, batching,
localization and project membership. The strict independent module compiled
Debug and Release with 130 Core sources and 66 benign adapters. Access engines
were not executed by those isolated fixtures.

The three pinned official font downloads were fetched for review into the
ignored build folder and matched all manifest digests. Bundled Fira/Go license
texts match their pinned source revisions after newline/blank-line formatting
normalization. `official-fonts/` records that review; no downloaded font binary
was added to the app or Git.

Final unsigned arm64e Debug and Release clean app builds passed after the last
policy fix. Both retain the complete reference Info.plist and Shortcut content
(normalizing locale order), with no removed bundle files. Exactly four files
were added: the catalog, guide and two licenses; their bytes match the source.
`bundle-results.json` records these comparisons against `8c5b54a`'s products.
An independent source review identified policy/cache edge cases, which were
fixed and covered by the final tests, including structurally incomplete JSON.

No iPhone installation, Prepare, visible effect or physical recovery was
performed. The new official fonts still require iOS preparation before system
application; existing custom/cached selections retain their previous behavior.
The reproducible physical procedure is
`docs/experiments/eagle-final-four-blocks-test.md`. No main merge or public
release was made.

## Eagle-owned resource defaults and bundled overlay — 2026-11-19

The user chose an authorized Eagle font catalog while retaining saved
repositories. The implicit default is now the local `eagle-fonts://bundled`
catalog, not the Lara endpoint. Existing `fontrepos` selections, order and
custom repositories remain unchanged, including any old endpoint the user
explicitly saved. Removing all repositories selects the Eagle default.

The manifest provides Fira Sans Regular (SIL OFL 1.1), Go Regular and Go Mono
(Bigelow & Holmes font license), with official URLs pinned to source revisions
and SHA256 digests. License texts and a complete local repository guide ship
with the app. No font binary was copied from Lara or redistributed in this
cut. The previous patching script starts from an SFUI template, so the
license of an upstream family does not establish rights to all existing
patched binaries. The new files are upstream candidates: download/preview is
available, while applying them as system replacements is blocked pending
iOS preparation and physical validation. This cut does not claim equivalent
system-font coverage or supply a font converter.

The guard applies in both font/emoji repository actions and to known official
URLs even if a custom catalog omits or clears the preparation flag. An invalid
or missing bundled policy fails closed. Custom assets without that flag keep
their earlier behavior. The separate manually imported-font library is not
reclassified as compatible; its existing file validation remains unchanged.
CoreText decoding alone never proves system-font compatibility.

Existing downloaded fonts/emoji in the legacy repository cache remain local
compatibility entries, without automatically contacting the old repository.
Their private `eagle-font-cache` identifiers resolve only to regular files in
the checked cache roots and produce temporary copies. Original files remain
untouched. Saved entries use distinct cache filenames, preventing an official
candidate with the same basename from being applied as an old prepared copy.
HTTP download and cache reuse both validate official digests; the store and
row actions use the transport's same validation policy.

The dormant overlay now reads the existing EagleBrandMark bundle asset and
uses the unchanged image-transfer helper. The previously commented UI stays
commented; this neither enables a new effect nor changes its geometry, tag,
animation/removal or engine capabilities. Retained image ownership is balanced
on allocation failure and after UIImageView initialization. The earlier
inventory overstated its active UI use: the backend URL was compiled, but the
button was already disabled in source.

`verify_eagle_font_catalog.py` passed ten groups with the actual transport,
store and both extracted button actions. Only cache directories and defaults
are redirected to scratch, and access writes are recorded by a stub. It covers
local catalog fetch, pinned/licensed metadata, exact saved-copy bytes, invalid
URIs/symlinks, filename coexistence, official SHA validation on reuse, invalid
policy, preparation guards and saved repository preservation. The guide's JSON
example decodes through the actual model. Existing font settings, store,
transport and feature-safety verifiers also passed their frozen boundaries.
`verify_eagle_bundled_overlay.py` passed ten simulated acquisition/ownership
cases and decoded both existing PNG variants; no remote process or engine was
executed. Combined build results and device-test limits are recorded below.

## Native probe names owned by Eagle — 2026-11-19

Sandbox's private seed directory, temporary access-test filename and marker
now use Eagle names. RemoteCall's synthetic iOS 16 bootstrap probe and one
diagnostic label also use Eagle names. No partner service is registered under
the old probe name in this codebase. The historical provenance comment stays.
Only six counted string replacements are admitted across the two complete
native files; primitives, flow, target/round checks and port cleanup are
unchanged.

`verify_eagle_native_names.py` passed using only extracted file helpers and
the routing helper with simulated bootstrap IPC. Checks cover the seed path
and home fallback, create/write/0600/unlink behavior, failures of directory
access, open, short write and unlink, preserved legacy evidence, target
routing and port cleanup. No token, sandbox escape, real bootstrap IPC,
RemoteCall engine or physical device was exercised. Full builds are recorded
with the combined cleanup; physical probe behavior remains pending.

## Eagle engine preference namespace — 2026-11-19

`EagleEnginePreferences` now owns the persisted offset and kernelcache family
inside the single `eagle.engine.preferences.v1` dictionary. Bootstrap runs in
App initialization before normal Prepare. Legacy fixed keys and dynamic
offset keys are captured from one `dictionaryRepresentation` snapshot and
published together. All active readers/writers in offsets, utils and the two
Laboratory cleanup fields use this interface. Native values, numeric
conversions, runtime device/build identity checks, T1 alias precedence, reset
ordering and access primitives are preserved by whole-source projections.

An existing dictionary, including empty, or malformed namespace is
authoritative. Writes/removals retain the namespace and leave all legacy keys
unchanged. Clear keeps the original caller's set of removals: unknown offsets
and kernelcache_size are not silently added to that caller's deletion set.
A private process-wide recursive lock protects dictionary read/modify/write
even across two UserDefaults instances of the same suite. It is not a lock
shared with other processes or a power-loss durability guarantee.

The Foundation-only fixture passed single-snapshot/publication checks, plist
types and UInt64 persistence, invalid/empty authority, identity and T1 scalar
helpers, eight concurrent producers, two same-suite instances and separate
processes for seed/write/clear/reopen. No kernel, patchfinder, kernelcache
deletion or application-global defaults were executed. Existing logging and
strict module checks passed with the updated source boundaries. Combined app
builds and device limits are recorded separately; physical Prepare/cache
migration validation remains pending.

## Utility preferences in Eagle storage — 2026-11-19

Reference for the remaining four-block cleanup is `8c5b54a`.
`EagleUtilityPreferences` migrates the Tools token and pending icon repair flag
to Eagle keys without granting access or changing native behavior. Tools
constructs its AppStorage only after migration. The icon manager imports the
flag before its usual initialization. Existing Eagle values, including invalid,
empty and false values, remain authoritative. The old keys remain unchanged;
explicit empty/false current values prevent resurrection after clearing.

The new fixture passed 35 cases and three fresh-process phases, including the
actual AppStorage initializer. Tools access, icon metadata bindings, icon-cache
workflow (12 scenarios/291 events) and icon preferences (198 cases plus restart
phases) passed. The new Foundation adapter also passed strict module checks.
Full app validation for the combined cleanup is recorded in a later entry;
physical migration validation remains pending.

## Eagle log files and shared append descriptors — 2026-11-19

Reference before this cut is `a76dde3`. `EagleLogFiles` owns the active
`Documents/eagle.log`, `eagle.previous.log` and `eagle.previous.2.log` paths.
The Swift logger, ShareLink and Prepare report use this adapter. Both native
file writers use the same current filename through `EagleNativeLogNames.h`;
their only source changes are that header include and filename substitution.
DarkSword primitives, offsets, execution, callbacks, write sizes and fsync
behavior are unchanged. The startup separator now says `Eagle started:`.

The old log files remain untouched as read-only history. There is no copy,
rename, migration or legacy fallback for any active writer. A requested
Prepare report selects the newest two existing archive candidates: Eagle's
previous/older sessions first, then the legacy current/previous/older sessions.
This retains access to recent evidence on first upgrade while newer Eagle
sessions gradually take priority. A selected entry with a metadata/read error
is not silently replaced with an older session. The report still contains
three bounded 256 KiB tails, redacts addresses/UUIDs and retains its 1 MiB cap.

The logger now opens its Swift descriptor with `O_APPEND`, matching the native
writers. This prevents a stale Swift offset from overwriting an intervening
native append. Clear truncates the existing file instead of atomically
replacing its pathname; startup rotation likewise truncates only after
preserving the previous tail. Native descriptors opened earlier remain
attached to the visible file. Capture, filtering, UI grouping, delivery queues,
background synchronization, reopen behavior and the single global logger are
otherwise unchanged. Initialization still happens before normal Prepare use;
startup rotation does not add synchronization with arbitrary external writers.

`python3 scripts/verify_eagle_log_files.py` passed eight path/history cases,
the real file-only C helpers with both descriptors opened before Swift, an
interleaved three-writer test, clear/capture/stop/reopen checks, and two fresh
processes with an invalid current directory or unwritable current file.
The visible inode remains shared and no writer falls back to the legacy file.
The actual report writer, with only its documents directory redirected and
metadata supplied, passed legacy/one-Eagle/two-Eagle history transitions,
redaction and selected-read-error checks. Whole native source files match the
reference after only the counted include and filename changes. Only the log
helpers were compiled/executed in these fixtures, never an access engine.

Seven existing verifiers passed: diagnostic logger parity, memory history,
Prepare batching, recovery storage, project membership, the isolated module
and Vietnamese coverage. The logger fixture retains public-source comparison
boundaries for presentation, filtering, grouping, queues and lifecycle while
allowing only the declared file-I/O changes. It also compiled the isolated
service in iOS Debug and Release. The strict independent module passed with
130 Core sources and 64 benign adapters, excluding native engines.

Unsigned arm64e Debug and Release clean app builds passed. Info.plist,
complete bundle inventories and generated Shortcut content match the reference
after locale-order normalization. Logs and result manifests are under
`build/eagle-log-files-verification/`. An independent read-only review found
no concrete blocking issues. Device logging, the share sheet and Prepare on
the physical iPhone remain unverified; no installation was changed.

## Styles recovery directory owned by Eagle — 2026-11-19

Reference before this cut is `397c8c9`. `EagleStyleRecoveryStorage` now resolves
the Undo, Pending and original-passcode files for both stores. Initializers no
longer create the legacy directory. The adapter prepares
`Application Support/EagleCompleteStyles` lazily, separately from the resource
cache with the same folder name under Caches.

Before publication it reads and decodes the three known legacy records, keeps
their exact bytes, writes them with a version marker in a private UUID staging
directory, verifies the staged bytes, and rereads the legacy set to reject a
changed source. XML/binary plists, optional and unknown fields, absent records
and the existing empty original-passcode-list behavior remain supported. It
imports no other files. The legacy directory and its neighbors remain intact.

Darwin `renamex_np` with `RENAME_EXCL` publishes the entire directory together
and cannot replace a competing destination. Prepublication failure removes
only the staging directory created by that attempt. Staging left by an
interrupted process is ignored. Once published, the adapter never removes the
current directory as rollback.

An existing Eagle directory always takes precedence. A missing, malformed or
nonregular version marker blocks access rather than consulting legacy data.
The marker remains after normal clear/discard operations, so cleared records
cannot be reimported on restart. Existing corrupt current records propagate
the reader's errors. All resolution/publication errors are tagged as
`EagleStyleRecoveryReadError`, preserving Restore's stop-before-effects path.

Availability checks use file metadata and the bounded, small version marker;
they neither decode recovery payloads nor trigger migration. The first actual
load, including Guardian's pending-state read, can copy and decode the full
set. This one-time cost has not been measured on a physical device. This
directory publication is not a claim about power-loss durability or external
writers changing files after the source recheck.

Outside URL resolution and availability, the two stores, their serialization,
recovery guards, native operations and Guardian UI are unchanged from the
reference. DarkSword, bundle identity and signing configuration are unchanged.

`python3 scripts/verify_style_recovery_storage.py` passed 48 adapter cases, two
flows through the actual stores with only their shared adapter redirected to
scratch storage, and three fresh-process phases for import/clear/reopen. It
checks exact XML/binary import, independent partial records, malformed files,
permissions, symbolic links, bounded marker validation, current authority,
failed staging/readback/publication, source changes during staging, exclusive
destination conflicts (including an empty directory), interrupted staging,
postpublication failure, first-original retention and cleanup without legacy
resurrection. No app storage or native engine was invoked by these fixtures.

Ten existing verifiers passed, including the 21 recovery-read cases, six
original-passcode cases and 40 model compatibility cases. Their frozen-source
checks admit only the storage wiring changes in this cut and retain the
previous read/error boundaries. The isolated module compiled Debug and Release
with 130 Core sources and 63 benign adapters, excluding native engines.

Final unsigned arm64e Debug and Release clean app builds passed. Both retain
the reference Info.plist, file inventory and generated Shortcut content after
locale-order normalization. All final results and logs are recorded under
`build/style-recovery-storage-verification/`. An independent read-only review
found no concrete blocking issues. Installation, first upgrade with existing
device backups, visible Guardian state and physical Undo/Restore remain
unverified; the working iPhone installation has not been changed.

## Recovery read errors distinguished from absence — 2026-11-19

Reference before this cut is `4b4b810`. The Foundation-only
`EagleStyleRecoveryFileReader` returns no record only for a genuinely absent
file. Existing malformed plists, empty files, directories, symbolic links,
unreadable entries and files removed after their metadata was observed produce
an explicit `EagleStyleRecoveryReadError`. Parent directory checks also reject
blocked or dangling directory entries. `hasSnapshot` uses metadata only,
keeping Undo available for an existing or unreadable entry without decoding
large snapshots during ordinary availability checks.

Undo and original-passcode loads now throw on read/decode failure. Readiness
checks run before overwriting recovery records or removing them; clear and
discard preserve all files if those checks fail. Original-passcode saving
reads the previous bytes once for decoding and rollback. Its original
first-original retention, variant merging and atomic-write behavior remain.

Undo catches read errors before any effects and reports them instead of
claiming there is nothing to undo. Restore Originals checks the recovery set
before starting its task. A tagged read failure inside the task stops before
Wallet, wallpaper removal and state cleanup. The passcode engine propagates
primary-backup read errors before consulting the alternate backup path; real
absence and the previously supported empty-list fallback remain unchanged.

Guardian returns a pending checkpoint or an error without changing published
state from a getter. Its view captures this result once per render and shows
the read error. Hero labels, badges and colors consistently request attention
when the pending state is unavailable or invalid. Existing translations are
reused. Physical rendering remains unverified.

No backup directories, names, encoded fields or native operations were moved
or replaced in this cut. Full validation does add reads during recovery/write
operations; no claim is made about physical performance. This establishes
explicit error behavior before a later directory migration.

Validation: `verify_style_recovery_reads.py` passed 21 grouped cases using
temporary files and the actual reader/store methods, including metadata-only
availability, malformed/empty/symlink/directory/permission cases, a file
disappearing after metadata, preservation of all three records, pending-only
state, valid cleanup and the alternate-backup boundary. Guardian's actual
pending-result and status-title methods were exercised for absent, invalid,
valid and checkpoint-construction-error states; source checks cover the error
card and badges. The existing original-passcode fixture passed six cases and
the recovery-model fixture passed 40 binary/XML compatibility cases. Seven
other existing integration verifiers passed; their results are recorded in
`build/style-recovery-read-verification/consumers/results.json`.
The strict independent module was recompiled in Debug and Release with 130 Core
sources and 62 benign adapters, including the reader, without native engines.

Final unsigned arm64e Debug and Release clean app builds passed. Both products
retain the reference Info.plist, complete file inventory and generated Shortcut
content (after normalizing locale order), including the existing bundle
identifier, version and signing configuration. Details and logs are under
`build/style-recovery-read-verification/`. An independent read-only diff review
found no concrete regressions. No device was installed, launched or modified;
physical recovery behavior and the new error presentation remain pending.

## Recovery snapshot models in Core — 2026-11-18

Reference before this cut is `72efd79`. `CompleteStyleFileSnapshot` and
`CompleteStyleUndoSnapshot` now live in
`EagleCore/Styles/EagleStyleRecoverySnapshot.swift`, importing only Foundation.
Their fields, declaration order, optional defaults, Codable and Sendable
conformances are preserved. The structs explicitly use `nonisolated`, making
their Codable conformances usable outside MainActor for a future independent
storage adapter; this is an intentional isolation change, not just a filename
change.

`python3 scripts/verify_style_recovery_models.py` passed 40 binary/XML
compatibility cases against the frozen definitions. It checks optional fields,
empty values, UUID/Date/Data, Unicode, list order, unknown-key behavior and
required-field errors. A nonisolated helper constructs, encodes and decodes
the current models and verifies Sendable under strict concurrency checking.
No recovery store is initialized by this fixture.

The view matches the reference after removing only the two model declarations
and their separating blank lines. Undo/Pending stores, OriginalPasscode
storage, Guardian calls, native restoration, formats, keys and paths are
unchanged. An independent review confirmed this boundary. Existing backup
files have not been moved.

Seven existing integration verifiers passed. The strict independent module
compiled Debug and Release with 130 Core sources and 61 benign adapters.
Unsigned arm64e Debug and Release app builds passed from fresh directories.
Bundle identity, file inventories and generated Shortcut content match the
reference after locale-order normalization. Physical validation is pending.

The recovery migration needs a separate error-handling step before changing
directories. Current optional loads conflate missing and unreadable records:
OriginalPasscode restoration can fall back to another backup source, Undo
can report no snapshot and Guardian can hide a pending transaction. Migration
failures must not enter those absence paths. Clear/discard methods used in
error handlers must also preserve evidence when preparation fails.

The intended later migration publishes all three validated files together
from private staging to `Application Support/EagleCompleteStyles` without
replacing an existing directory. Directory existence must remain authoritative
after individual clears/discards, so legacy transactions cannot return.
The original directory is retained. This cut prepares those validations;
it does not implement or claim that directory migration.

## Styles disk cache separation and migration — 2026-11-18

Reference before this cut is `c13546b`. `EagleStyleResourceCache` owns the disk
cache at `Caches/EagleCompleteStyles`. The private Styles downloader delegates
disk reads, writes, removal and clearing to this adapter. The full screen is
unchanged outside that cache class. The downloader retains HTTP 200 checks,
two attempts, its 120-second timeout, 350 ms retry delay, size limits, error
messages and cache-hit result semantics. No requests were made during testing.

Migration is lazy per URL, avoiding a scan of all downloads during Apply. A
legacy `Caches/LaraCompleteStyles` resource is eligible only before that URL
has been handled or the cache cleared. Valid regular files must have a matching
64-byte SHA256 sidecar, nonempty data and fit the caller's size limit. Verified
bytes are staged in a private UUID directory, checked and published using
exclusive links without replacing a competing destination. Only a verified
final pair counts as a cache hit. Failed or partial imports produce a miss
and leave the legacy pair unchanged.

Any existing current entry takes priority; corrupt, incomplete, unreadable or
nonregular entries never fall back to an older copy. Per-URL preference markers
and the clear marker are set before side effects. An in-memory record also
prevents reimport within the same instance if a preference write is discarded.
Persisted markers prevent import after normal restart or cache eviction.
UserDefaults cannot guarantee durability if storage discards the marker or
preferences are externally reset; the tests do not claim otherwise.

`remove` retires only its own URL. `clear` retires all legacy imports and clears
only the Eagle cache. Later downloads can still be stored normally. The old
cache remains a compatibility snapshot. Application Support's Undo, Pending
and OriginalPasscode stores remain byte for byte unchanged and are never used
as cache paths. Native operations and recovery flows are unchanged. An
independent source review confirmed these boundaries.

`python3 scripts/verify_style_resource_cache.py` passed 20 scratch-file cases
and three separate-process phases. Checks cover frozen cache helper parity,
exact import bytes, SHA/size validation, current authority, malformed markers,
regular-file checks, per-URL retirement, clear/eviction, conflicts, partial
publication, permission errors, discarded preference writes within an instance,
preservation of neighbors/recovery files and staging cleanup.

Eight existing integration verifiers passed. Project membership explicitly
includes the adapter; the isolated module passed Debug and Release with 129
Core sources and 61 benign adapters, retaining native-dependency exclusions.
Unsigned arm64e Debug and Release app builds passed from fresh directories.
Bundle identity, complete file inventories and generated Shortcut content
match the reference after locale-order normalization.

For a later tester build, retain a previously downloaded Style, update in
place and check its first use, then its cached reuse. After clearing downloaded
Styles, verify that the next use downloads again. Keep native apply/restore
validation separate from cache reuse. Physical behavior and performance remain
pending; this cut does not claim faster application or new engine support.

## Styles wallpaper path storage — 2026-11-18

Reference before this cut is `37e9bb7`. `EagleStyleWallpaperPathStorage` now
owns the saved list of wallpaper additions at
`eagle.completeStyles.wallpaperPaths`. Loading imports the legacy array only
when the Eagle value is absent. The old preference remains untouched. An
existing Eagle value, including an empty or malformed value, is authoritative.
Remember/forget updates copy and change the selected array in one write;
empty arguments remain complete no-ops. Initialization does not read or write
preferences.

The adapter preserves path spelling, order and existing duplicates.
`remember` adds only previously absent values, and `forget` removes all
matching values, exactly like the frozen helpers. `clear` stores an explicit
empty Eagle array instead of deleting a key, preventing old paths from being
imported again after restoration or restart. Older builds still see the
retained legacy snapshot rather than later changes.

`CompleteStyleManager` delegates its four remember calls, two forget calls and
Restore Originals list/clear operations through this adapter. The full view
matches the reference after five counted storage/composition substitutions.
Native descriptor removal, its safe-root guard, sessions and restore order
are unchanged. Existing behavior still forgets/clears records even if an
individual removal fails; changing that recovery behavior is outside this cut.
An independent review confirmed the exact diff.

`python3 scripts/verify_style_wallpaper_paths.py` passed 147 isolated preference
suites and four process phases: import, remember/forget, clear and empty
reload. The fixture compiles the real adapter and parameterized frozen helpers
from Git, without native operations or app preferences. It verifies migration,
raw path/order parity, one-write updates, no-op arguments, current priority,
retry, isolation and preservation of legacy and neighboring keys.

Seven existing integration verifiers passed. The adapter is explicitly
registered in project membership; the strict isolated module now compiles
129 Core sources and 60 benign adapters in both configurations, retaining
its native-dependency exclusions. Unsigned arm64e Debug and Release app builds
passed from fresh directories. Bundle identity, complete file inventories
and generated Shortcut content match the reference after locale-order
normalization. Physical validation remains pending.

For a later in-place tester build, compare the existing Styles state before
and after updating without deleting app data. Native install/removal remains
a separate physical check requiring the normal access flow. After a successful
Styles restoration, fully quit and reopen Eagle and verify old additions are
not recorded again. No physical validation was performed in this cut.

Remaining log filenames require a coordinated migration across Swift readers,
rotation and the two cached native file descriptors. The two Application
Support recovery stores and the Caches store named `LaraCompleteStyles` must
also be handled separately; their contents have different recovery lifetimes.

## Interface language preference migration — 2026-11-18

Reference before this cut is `6ccbc96`. The interface language now uses
`eagle.interfaceLanguage`. An explicit bootstrap imports the old string only
when the Eagle value is absent and preserves `lara.interfaceLanguage`.
Existing Eagle values, including invalid ones, remain authoritative and keep
the existing English fallback. Later language changes use only the Eagle key;
older builds continue to see their retained legacy preference.

The storage key itself remains a pure constant. A nonmutating resolver reads
the legacy preference before bootstrap, covering early manager initialization.
`EagleApp.init` migrates first, then constructs its own `AppStorage` with the
resolved language before the existing global preference migration. The other
five language-observing views are constructed afterward. The support snapshot
uses the same resolver with its injected defaults. The global access/log
preference migration is unchanged.

The five languages, metadata, translation callbacks, resource lookup and
Gallery's late language reads are preserved. The isolated Island preview
writes through `EagleLanguage.storageKey`. Frozen-source checks permit only
the counted storage/bootstrap changes while compiling real current sources.

`python3 scripts/verify_language_preference_migration.py` passed 28 isolated
preference suites and three process phases covering import, later selection
and persisted readback. The harness extracts the actual app bootstrap and
uses real SwiftUI `AppStorage`, with only defaults injection and an explicit
suite store added for isolation. It verifies first reads for all five
languages, invalid/missing values, current priority, idempotence, retry after
a discarded write, live changes and suite independence. Fixture domains are
removed afterward and app preferences are not modified.

Eight existing verifiers passed, including localization, full Vietnamese
coverage, diagnostic lifecycle, project membership, passcode navigation,
status bar, source-only Gallery services and isolated Core module builds.
The localization fixture retains its 26 resource/fallback cases. Unsigned
arm64e Debug and Release app builds passed from fresh directories. Bundle
identity, file inventories and generated Shortcut content match the reference
after locale-order normalization. First-frame rendering on a physical iPhone
remains pending; the host AppStorage checks are not visual device evidence.

For the next in-place tester build:

1. Record the current language and install over the same app without deleting
   its data. Check the opening/welcome, main tabs and Settings immediately.
2. Change the language through Settings and verify the tabs, update text,
   galleries and support snapshot agree.
3. Fully quit and reopen Eagle and verify that the new selection remains.
   Prepare is not required for these language checks.

## Saved composition directory migration — 2026-11-18

Reference before this cut is `bc9c754`. `EagleCompositionStore` now stores
saved records at `Application Support/EagleMatches/Matches.plist`. The old
`LaraMatches/Matches.plist` is an import source and remains untouched. When
the Eagle file exists, its contents take precedence, including an empty
list; a corrupt or unreadable file blocks writes rather than reviving legacy
records or replacing evidence.

When the Eagle file is genuinely absent, valid legacy data is decoded and
copied byte for byte into a private UUID staging directory on the same volume.
The copy is verified, then published with an exclusive hard link to the staged
copy, never to the legacy original. This makes the complete file visible
without overwriting a concurrent destination. Published bytes are read back.
Only the owned staging directory is cleaned up. Original plist format and
unknown fields are preserved during import.

A competing Eagle file is loaded on publication conflict. If migration fails
without an Eagle destination, decoded legacy records remain available in
memory while save/delete throw the stored error. A successful publication with
failed readback also blocks writes. Recreating the store after fully quitting
and reopening the app retries once the underlying problem is resolved. The
existing screen already presents thrown save/delete errors.

Only the storage adapter changed in production. The record model, screen,
newest-first saves, limit of eight on save, UUID deletion, binary encoding and
atomic normal persistence are preserved. The store publishes changed records
only after a successful write. Normal writes retain their previous concurrency
behavior; the exclusive publication applies specifically to migration.

`python3 scripts/verify_composition_store.py` passed 19 scratch-file scenarios
and four separate-process phases: migration, later save, deletion and reload
of the empty list. Cases cover binary/XML import with unknown fields and exact
bytes, comparison against the frozen store, valid/empty/corrupt destinations,
zero-byte files, directories, dangling links, concurrent publication winners,
failed migration and retry, failed readback, permissions and failed atomic
normal writes. Original and neighboring files and failed-write memory state
were verified; temporary staging and fixture roots were cleaned up.
Four existing integration verifiers, including both preference migrations,
also passed.

Unsigned arm64e Debug and Release builds passed from fresh directories.
Bundle identity, complete file inventories and generated Shortcut content
match the reference after locale-order normalization. Physical validation
remains pending.

For the next in-place tester build:

1. Record the names, thumbnails and order under My Compositions.
2. Install over the same app without deleting its data. Open My Compositions
   and verify the same records; Prepare is not required.
3. Fully quit and reopen Eagle, then verify the records again.
4. Save a disposable composition, reopen and verify it remains. Delete that
   record and reopen again to verify it does not return.

The original file remains a compatibility snapshot for older builds; later
Eagle saves and deletions are not mirrored back to the legacy directory.

## Icon preference migration — 2026-11-18

Reference before this cut is `66758c4`. Selected theme names and per-app icon
overrides now use `eagle.iconThemes.selectedThemes` and
`eagle.iconThemes.iconOverrides`. Each getter imports its own legacy value
only while the corresponding Eagle preference is absent. Legacy preferences
remain intact, and subsequent saves write only the Eagle keys. Older builds
see the retained legacy snapshot rather than later selections.

Each new value is authoritative, including an empty or malformed value.
Clearing stores an empty array or dictionary, so old choices cannot return
on another launch. Migration retains the original array order and duplicates
and the original strict dictionary conversion. A failed migration write still
returns the inherited value and allows a later retry. Initialization has no
side effects and reading or setting one property does not migrate the other.

The existing shape preference, recovery marker `lara.iconThemes.pendingFixup`,
manager/reset flow, native operations and restore paths are unchanged. An
independent review found no competing consumers of the two legacy keys.

`python3 scripts/verify_icon_theme_preferences.py` passed 198 isolated
preference suites, including 72 legacy differential combinations against the
frozen reference and 56 canonical/reference pairs. Checks cover independent
migration, strict malformed-value handling, live current-key reads, empty
values, retry after a discarded write, shape behavior, recovery-marker
preservation and suite isolation. Three additional process phases verified
migration, persisted readback and clearing without reviving old selections.
Fixture domains are removed afterward. Six existing integration verifiers,
including the preceding active-style migration, also passed.

Unsigned arm64e Debug and Release builds passed from fresh directories.
Bundle identity, complete file inventories and generated Shortcut content
match the reference after locale-order normalization. Physical validation
remains pending.

For the next in-place tester build:

1. Record the selected theme order, per-app overrides and icon shape.
2. Install over the same app without deleting its data, then verify those
   selections. Preparing or applying icons is not required for this check.
3. Close and reopen Eagle twice and verify the selections again.
4. Clear a selection through the existing UI, reopen Eagle and verify that
   the old selection does not return. Native apply/restore remains a separate
   physical check.

## Active style selection migration — 2026-11-18

Reference before this cut is `82c4040`. `EagleActiveStyleStorage` now stores
the active selection as one dictionary at `eagle.completeStyles.selection`,
with optional `name`, `packID` and `visualPackID` string fields. When that
preference is absent, the first load imports the three legacy values using
their original getters. The legacy preferences are preserved. New saves
write only the Eagle selection. Older builds see the retained legacy snapshot;
later Eagle selection changes are not mirrored back to that old format.

An existing Eagle value takes precedence, including an empty or malformed
value. Clearing stores an empty dictionary, so later launches cannot revive
an old selection. Migration copies raw fields before deriving display names,
preserving language changes, known-pack inference, custom IDs and empty
strings. Initialization does not write preferences. A discarded migration
write still returns the legacy selection and permits another load to retry.

Only the storage adapter changed in production. All five apply/undo/recovery
call paths still use the existing `setActiveStyle` method. The global access
preference migration, native engines, recovery files and signing settings are
unchanged. An independent review found no competing legacy-key consumers.

The new reproducible host check is `python3 scripts/verify_active_style_storage.py`.
It passed 99 isolated preference cases, including 81 differential combinations
against the frozen reference and the real six-pack catalog. Three additional
process phases verified migration, persisted readback and clearing without
legacy resurrection. Suites use unique fixture domains and are cleaned up;
localization is injected in memory, without modifying app preferences.
Five existing integration verifiers also passed.

Unsigned arm64e Debug and Release builds passed from fresh directories.
Bundle identity, complete file inventories and generated Shortcut content
match the reference after locale-order normalization. Physical validation
remains pending. For the next in-place tester build:

1. Record the active style name and selection, or that no style is active.
2. Install over the same app without removing its data; open Eagle and verify
   that the selection is unchanged. This check requires no Prepare operation.
3. Close and reopen Eagle twice and verify the selection again.
4. After a successful removal through the existing style flow, reopen Eagle
   and verify that no previous selection returns. Native apply/restore success
   is a separate physical check.

The three Lara key literals now serve only as import compatibility aliases.
Other legacy preferences and recovery paths require their own migrations.

## Source project labels and runtime declaration — 2026-11-18

Reference before this cut is `d267376`. Seventy leading project labels now
say `Eagle`: 38 Swift files, 17 headers and 15 Objective-C files. The 56 headers
with author, copyright or date metadata preserve that metadata byte for byte.
Two current descriptive comments also use Eagle. The declaration-only
`NSUserDefaults` category is now `EagleLiveContainerRuntime`; the real
`isLiveProcess` and `lcGuestAppId` selectors are unchanged.

All 72 production files match the reference byte for byte after only those
label/category/comment substitutions. An independent review confirmed that
execution bodies, stored paths, keys, licenses and legal notices are unchanged.

The verification helper projects only the leading project label for frozen
source comparisons. It preserves the three files that already had Eagle
labels, author metadata and later comments or strings. Compiled fixtures
continue to use the real current sources. Eleven verifier scripts changed
only their comparison boundaries; historical Git sources and hashes remain
unchanged.

All 68 selected host, source and isolated compilation verifiers passed.
Gallery services used source-only mode. Six Simulator, asset and IPA checks
were outside this comment/declaration cut. Prepare
matrices passed all 50 cases and C pointer guards passed. Unsigned arm64e
Debug and Release builds passed from fresh directories. Bundle identity,
complete file inventories and generated Shortcut content match the reference
after locale-order normalization. Physical device validation is pending.

Remaining Lara references include persisted compatibility names, external
content sources and provenance. Removing project labels does not replace
those contracts or the inherited native implementations.

## Icon cache and wallpaper bridge names — 2026-11-18

Reference before this cut is `79c92f6`. The internal C entry point is now
`EagleClearIconCache`, with matching Swift and bridging-header references.
The private PosterBoard import method is `importThroughEagleBridge`; its
two diagnostic messages and one project-name comment also use Eagle.
All four production files match the reference after exactly three C symbol
substitutions, four private method substitutions and those three text edits.

The XPC implementation, request selectors, synchronization and reply logging
are unchanged. PosterBoard paths, saved-UUID handling, `.Trash`, descriptor
staging, fingerprint verification and recovery are unchanged. Pocket Poster
attribution is preserved. Historical verification sources retain their old
names, with narrowly counted projections for current code comparisons.
Compiled fixtures use current, unprojected production sources. An independent
review found no additional changes.

All 16 selected existing verifier scripts passed. The UIKit wallpaper builder
and image-sharing checks ran in temporary Simulators. Their initial parallel
60-second cold-boot waits timed out before running the checks. Sequential
retries passed with only the boot wait increased to 180 seconds; the original
assertions were unchanged. Both initial and retry Simulators were removed.
The icon-cache fixture simulates C/XPC and verifies request forwarding, not a
real IconServices reply.

Unsigned arm64e Debug and Release builds passed from fresh directories. Bundle
identity, complete file inventories and generated Shortcut content match the
reference after locale-order normalization. Both compiled C objects contain
the new entry point; Debug also exposes it in the linked binary. Retired names
are absent from both binaries. Physical device validation is pending.

## File writer API name — 2026-11-18

Reference before this cut is `a5802bf`. Both manager writer overloads now
use `overwriteFile`. Their 15 production uses follow the new name. All nine
production files match the reference after exactly 17 identifier substitutions.
The sandbox-first selection, VFS fallback defaults, messages, write order and
stored paths are unchanged. The separate engine protocol's existing
`prepareEngine.overwriteFile` call is preserved.

Compiled fixtures use the new writer name. Historical source matching and the
PNG backup reference retain the old spelling. Whole-manager snapshot checks
project only the two renamed declarations and their self-call, without
rewriting the engine protocol. The Dock safety check rejects both writer names.
An independent review found no runtime selector or serialized-name dependency.

All 30 selected existing verifiers passed, as did the 50 Prepare matrix cases
and C pointer guards. Unsigned arm64e Debug and Release builds passed from
fresh directories. Both retain the previous bundle identity, complete file
inventory and generated Shortcut content after locale-order normalization.
The retired writer symbol is absent from both binaries. Physical device
validation is pending.

Remaining internal naming candidates include the icon-cache C entry point and
the private PosterBoard import bridge. Persisted names and external content
feeds require separate handling; licenses and attribution remain preserved.
Complete Styles still performs seven writes through the access manager, so
this API rename does not remove that architectural dependency.

## Eagle access manager type — 2026-11-18

Reference before this cut is `e60e651`. The application now uses the Swift
type `EagleAccessManager` throughout its composition, views and access
services. The kernel-cache path helper is named `eagleKernelCachePath`.
All 53 changed production files match the reference after exactly 96 manager
identifier substitutions and two cache-helper substitutions. The cache
filename, method bodies, persisted keys and application identity are preserved.
An independent source review found no runtime class-name or serialized-name
dependencies on the retired manager type.

Compiled access fixtures use the current manager name. Frozen source
comparisons project that name back only at their comparison boundary.
The historical PNG backup reference retains its historical fixture spelling,
so its original methods compile unchanged. Component and binary boundary
checks reject both manager names. The isolated Island Gallery preview now
includes the current visual components and actual heart/HOT controls, with
an offline public-likes store. Its Simulator compilation passed without
installation or native operations.

All 123 selected existing verifier scripts passed, covering the changed
fixtures and indirect consumers. Dock UIKit and store pipeline checks used
compile-only mode. Gallery services and Island package checks used their
source checks, without claiming Simulator runtime coverage. Prepare matrices
passed all 50 cases and the C pointer guard passed. Unsigned arm64e Debug
and Release builds passed from fresh build directories. Bundle identity and
complete file inventories match the source-root reference. Generated Shortcut
YAML content also matches after normalizing locale order. Both binaries
contain the new manager symbol and omit the retired symbol. Physical device
validation is pending.

The legacy writer API `lara_overwritefile`, stored compatibility names,
external repository URLs and required provenance remain to be assessed
separately. This naming cut does not establish complete architectural
independence or new engine compatibility.

## Eagle configuration and manager filenames

Reference before this cut is `6004034`. The packaging entitlements, retained
source entitlement file, Swift bridging header and access manager file now
have Eagle filenames. Both entitlement files and the manager match the prior
bytes. The header edit changes only its filename/project banner.

Two stale root header search paths now point to `EagleSources/`. The Xcode
exception labels use the current project and source directory names. The
packaging wrapper and verifiers follow the new entitlement filename.

Unsigned arm64e Debug and Release builds passed. Their Info.plist identities
and complete bundle inventories match the reference. The build settings
differ only by the header/source-root paths. Twelve manager consumers,
project membership and status-bar checks passed. A temporary copy of the
Release app was ad-hoc signed and verified, with its effective entitlements
equal to the original packaging plist. Temporary signing artifacts were
removed. Physical device validation is pending.

## Preview tooling restored

Reference before this repair is `325d3bb`.

The release visuals tool reads the current Eagle home and shared card
components. It extracts the current note cards, preserves their dark
appearance within a light window and shows the version from the Xcode
project. The normal CLI builds, signs and installs its separate Simulator
app. Its compile-only mode uses temporary storage.

The standalone preview now has its own list of 16 Core sources, five data
adapters, four UI files, two preview files and one generated file. The
generated file extracts the current activity indicator and progress bar.
Its build manifest uses schema 2. The artifact checker validates the exact
source list and retains support for historical schema 1 archives.

Device and Simulator builds, package/source audits and an independent
rebuild from Sources.zip passed. The temporary Simulator completed all 33
local checks, including the catalog, package/cache paths, all 17 distinct
animated frames, language changes and latest notification presentation.
Home and release-note captures were visually inspected. Physical device
and gesture validation remain pending.

## Application source folder renamed to EagleSources

The actual synchronized application folder is now `EagleSources/`. All
577 tracked source and resource files match their pre-move bytes. Xcode,
current verification paths, shell/C fixture includes, README links and
current release-note documentation use the new directory. Historical Git
selectors retain their original paths. Installation feeds still reference
the currently published remote assets.

Full unsigned arm64e Debug and Release builds succeeded. All build settings
match the prior settings after translating the source prefix. The bundle
identifier, version, executable name and signing settings are preserved.
Debug bundle identity and inventory match; 58 resource/library files match
byte for byte, and asset rendition metadata/hashes match after excluding
only the catalog generation timestamp.

Project membership, Core module builds, localization, full Vietnamese
coverage, Prepare matrices, C fixtures and focused post-move file, log,
Passcode, icon, wallpaper, Dock, Island and Aura suites passed. A stale
historical selector in the logger fixture was corrected and retested.

Physical device validation is pending. The legacy release visuals preview
still refers to the retired home screen and requires a separate update
for its extracted components. The standalone interface preview's earlier
registry-size limitation also remains.

## Current paths for local files and content fixtures

Forty-six Python scripts now resolve current sources through the shared app
path function. Historical file paths and stored backup directory names retain
their original meaning. The local file, Wallet, icon catalog, Passcode catalog,
font, wallpaper, media and archive fixtures passed their relevant offline
checks. Wallpaper builder and sharing passed isolated compilation checks.
Renamed-root checks covered six file suites, thirteen catalog/artwork suites
and six media/content suites.

The Gallery restore fixture now declares the localization stub used by the
current screen. Its 56 response cases passed. The missing Vietnamese
FontPicker phrase has been added. Full Vietnamese coverage passed with 1,274
phrases and 83 templates. The unsigned arm64e Debug app compiled.
Physical device validation remains pending.

## Source paths in gallery, Aura and preview tooling

Thirty-five Dock, eight Island and forty Aura verifiers now resolve current
sources through the shared application path function. The shared Dock
fixtures, Core build check, gallery composition check and seven preview
tools use the same path. Historical Git comparisons keep the original
repository paths and commit references.

Checks with a temporary `EagleSources/` root verified the source
comparisons for Dock, Island and Aura against the original Git history. The
isolated Core modules compiled for iOS in Debug and Release. All 38 Dock
verifiers passed, with two compile-only runs. All 42 offline Aura verifiers
passed. Eight Island suites passed and the package verifier passed its
source and mutation checks. Existing
preview artifact checks remain tied to their original archives. The legacy
release visuals script still references the removed `LaraHomeView.swift`.
The actual source folder remains `lara/`.

## Current source paths and historical checks

The Xcode membership registry and the updated gallery, localization,
diagnostics and Aura fixtures resolve current files through
`scripts/eagle_project_paths.py`. Paths used to read old revisions retain
their original names. The current source directory is still `lara/`.

The registry has the same 270 paths in the same order. Its membership and
588 rejection checks passed with the actual root and with a temporary
`EagleSources` root. Source comparisons for gallery positioning,
localization and Aura feedback also passed with renamed fixture files and
Git history at the original paths. The affected scripts passed their
regular fixtures and the standalone source archive contains the path module.

## Historical artwork and app headers

Both historical upstream icon variants are archived byte for byte in
`docs/history/`. The bundled variant has moved out of the synchronized app
sources. The icon catalog for Eagle remains the app icon source.

Four app view headers dropped the old project label while retaining author
credits. The README and issue template point to Compatibility and Open live
logs for recent diagnostic entries. The log file remains available through
the Share action.

A clean unsigned arm64e Release build succeeded. The bundle inventory
differs only by the retired PNG. The generated iPhone and iPad icons and
bundle identity match the previous build. Project membership and logger
checks passed. Physical device validation is pending.

## Eagle project and diagnostic wording

The Xcode project, application target and generated scheme are named
`Eagle`. The build instructions, IPA wrapper and project membership checks
use the new name. The app product, target reference, bundle identifier,
signing settings and synchronized source folder are retained.

Battery Aura and Island Aura point users to Compatibility and Open live logs
to copy recent entries. The instructions use the matching labels in all five
interface languages. The existing log file and Share action are preserved.

Unsigned arm64e Debug and Release builds succeeded. Both products retain the
existing bundle identity, version and executable name. Project membership,
localization, log search, rotation and file persistence checks passed.
Physical device validation is pending.

## Retirement of the legacy localization alias

Aura Studio, dynamic notifications and the loading view now call
`EagleLocalization` directly. The final 42 call-site substitutions preserve
the existing strings and behavior. The compatibility alias is gone from
app Swift sources. Preview callers and historical comparison fixtures
have been updated. Eagle still reads the existing language preference key.

The unsigned arm64e Debug app compiled. Localization checks passed for
preference changes, current-language callbacks, bundle lookup and fallback.
All 42 Aura Studio verifiers and the combined Dock, Island and Aura
presentation fixture passed. Dynamic notification lifecycle and geometry
checks passed on a temporary iOS simulator.
The separate offline interface preview still stops at its pre-existing
source registry size check. Device validation is pending.

## Direct localization in galleries and feature screens

Sixteen Swift files now call `EagleLocalization` directly. The 441
substitutions preserve the calls' arguments, translation strings and
preference keys. Tests that compare historical gallery sources project
only the localization identifier back to its earlier spelling.

The unsigned arm64e Debug app compiled. Gallery, Wallet, icon, font,
settings, passcode and localization checks passed. The remaining
`LaraL10n` callers are Aura Studio, dynamic notifications and the
rainbow loading view.

## Eagle localization names in app screens

The app uses `EagleLanguage` directly. Sixteen Swift files now call
`EagleLocalization` directly, including the system screen, icon views and
settings. The remaining `LaraL10n` alias lives in
`EagleLocalizationCompatibility.swift` while other callers migrate.

The 573 call-site substitutions preserve the strings and language preference
key. The localization fixture passed the historical comparison and 13 cases
with each resource configuration. The unsigned arm64e Debug app compiled.
The Vietnamese coverage check still reports the existing missing FontPicker
phrase `The selected file is not a readable font.`.

## Eagle names for icon and access types

Six Swift types now use the Eagle prefix. The four icon models keep their
stored fields and the access view keeps its presentation and behavior.
The view file and preview references use the same name as the Swift type.
The rename preserves the existing preference keys and bundle identifier.
Attribution stays in the project notices.

The production sources match the previous revision after 48 identifier
substitutions. Wallet, Dock, Island and icon fixtures passed. The unsigned
arm64e Debug app compiled. Device validation is pending.

## Icon theme preferences

`EagleIconThemePreferences` reads and writes selected themes, per-app
overrides and the icon shape using their existing `UserDefaults` keys.
The manager persists selection through `saveSelection()` and interprets
the stored shape when it starts.

Tests with temporary preference suites verified historical values, writes
and reads across instances, and isolation between suites. The catalog,
archive import and PNG/cache checks passed. The unsigned arm64e Debug app
and the isolated Debug and Release modules compiled. Device validation is
pending.

## Local icon theme catalog

`EagleIconThemeCatalog` reads theme folders, counts direct PNG entries and
filters saved selections to available themes. The manager publishes the
catalog and saves the filtered selection using the existing preference key.
Selection retains its order and duplicate names.

Temporary directory tests cover missing and empty catalogs, hidden entries,
PNG extension matching, localized sorting and selection retention. Archive
import and PNG backup regressions passed. The app compiled for iOS in unsigned
arm64e Debug, and the isolated modules compiled in Debug and Release. Device
validation is pending.

## Session metadata and cache request boundaries — 2026-11-17

The live-icon interface now provides individual PID, extra-thread, health,
timeout and error reads. The current adapter returns the same underlying
properties, preserving their order, conditional reads and repeated reads in
the failure description. No snapshot, atomicity, normalization or caching is
introduced. The feature no longer reads those transport properties directly.

`EagleIconCacheAccess`, `EagleSystemIconCacheAccess` and `EagleIconCacheServices`
isolate the existing IconServices request from PNG application. The request
remains inline on the applying queue at the same point after the loop and
before the pending-fixup preference. It returns no result and does not wait
for or claim a successful XPC reply. The native XPC implementation is unchanged;
this cache boundary also compiles with `DISABLE_REMOTECALL`.

Thirty-four metadata cases passed identity, raw values, optional error bytes,
dynamic/individual/repeated reads and background use. The existing 126 native
forwarding cases passed. Twenty-seven live workflows and 693 events matched
the earlier handler, including a changing extra-thread value between its
guard and error text. Twelve PNG/cache workflows and 291 events matched
`1b52ae5`. Cache tests verified three main-thread and four same-queue background
requests per build option, without executing XPC. Runtime, quarantine, late
completion, history, backup, permission, archive and preview regressions passed.

Project membership verified 268 sources and rejected 582 invalid cases.
The unsigned arm64e Debug app and isolated Core/adapter iOS libraries in Debug
and Release built. Concrete `RemoteCall` session types still connect the
feature to its runtime during this phase. Physical application, cache reply
and recovery validation remain pending.

## Live-icon native operation interface — 2026-11-17

`EagleLiveIconAccess<Session>` defines current SpringBoard PID lookup and
shape/theme application independently of the concrete session type.
`EagleDarkSwordLiveIconAccess` binds these operations to the existing native
calls, and `EagleLiveIconServices` selects the current adapter. The provider
is stateless and Sendable; the interface does not require or declare the
session itself Sendable. Admission and exclusive execution remain with the
caller and runtime manager.

The feature's only changes are a provider field and six native-call
substitutions. Shape zero still runs shape then theme; other values run theme
then shape. Both operations run even if the first result is zero or negative.
The subsequent health, timeout, error and PID reads retain their order, with
no new atomicity claim. Error precedence, queues, progress and completion
remain unchanged. Native functions and transport implementation are untouched.

Simulated forwarding tests passed five PID, 60 shape and 61 theme cases,
including signed bounds, exact session identity, Unicode mappings, another
session type and provider execution on GCD. The complete handler matched
`b8fff85` across 26 workflows and 676 events using controlled queues and UUIDs.
Runtime isolation, quarantine handoff, 100 late-completion ownership
sequences, history, backup, permission, archive and preview regressions passed.
Project membership verified 265 sources and rejected 576 invalid cases.
The unsigned arm64e Debug app and isolated Core/adapter iOS libraries in Debug
and Release built. Concrete session metadata and cache invalidation still
remain in the feature. Physical native application and recovery are pending.

## Icon runtime manager boundary — 2026-11-17

`EagleIconRuntimeAccess` and `EagleIconRuntimeServices` provide dynamic
readiness, diagnostics and session requests through injected operations.
`IconThemeManager` no longer references `laramgr` directly. Session identity,
admission, exclusive labels, timeout 20, default bypass setting, native apply
order, result codes and completion queues are preserved. The underlying
manager still owns session state and safety decisions.

Diagnostics retain the caller's single main-queue hop, ownership until
delivery, raw history append before the logger and the existing lack of
trimming for direct icon/archive messages. The history fixture executes the
current writers and facade and preserves all nine scenarios and 334 events.

The facade keeps UI operations on MainActor. Quarantine accepts background
requests, forwards inline on main, and otherwise performs one main-queue
handoff before entering its actor-isolated callback. The manager then sees
main and does not enqueue again. This resolved the two isolation warnings
introduced by initially marking the whole facade MainActor without a
background entry point. A queue-marker regression rejects double handoffs;
both the Xcode and complete-concurrency profiles pass with warnings as errors.
A negative compile confirms that background recording remains rejected.
These simulated checks do not validate native execution on a device.

Runtime forwarding, supplied-manager isolation, synchronous/deferred results,
100 late-completion ownership sequences, PNG backups, permissions, archive,
file-viewer and directory regressions passed. Project membership verified 262
sources and rejected 570 invalid cases. The unsigned arm64e Debug app and
isolated Core/adapter iOS libraries in Debug and Release built. `RemoteCall`
and native live-icon application calls still remain in the feature during
this phase. Physical application, quarantine and recovery remain pending.

## PNG icon writer and backup storage — 2026-11-16

`EagleIconFileAccess` receives the icon writer's full success/message result.
`EagleIconFileServices` captures the supplied current manager and retains its
existing SBX write with VFS fallback. `EagleIconBackupFiles` owns backup names,
selection, copying, legacy-name migration and restoration using explicit
directories and an injected writer. The app supplies the existing backup root.

The current backup still takes priority over the legacy name, existing copies
remain untouched, and missing sources do not trigger migration. Restoration
skips absent backups and stops at the first read or write error with the same
behavior and error text. It retains code 2 and adds no ownership or readback;
the separate apply handler retains code 6 and its existing permission and
byte-verification sequence. Rendering, live sessions and persistent keys are
unchanged.

Twelve differential scratch cases matched the four methods from `0f1d203`,
including complete directory snapshots, neighboring bytes, migration, Unicode,
missing files, failed copies, read/write errors, ordering, empty bytes and
duplicates. Writer tests verified exact arguments/results, default VFS
fallback, supplied-manager isolation and lazy composition. The five apply
pipeline cases and file, archive, diagnostic and directory regressions passed.
The full caller and moved-method comparisons passed. Project membership
verified 260 sources and rejected 564 invalid cases. The unsigned arm64e
Debug app and isolated Core/adapter iOS libraries in Debug and Release built.
Physical icon application and restoration remain pending.

## File permissions and icon ownership boundary — 2026-11-16

`EagleFilePermissionsAccess` defines the existing mode and owner operations.
`EagleDarkSwordFilePermissions` supplies mode changes through the same APFS
call and delegates owner changes to `EagleDarkSwordAPFSOwnership`.
`EagleFilePermissionsServices` provides the app composition. Directory actions
retain their attribute preparation and messages; the icon handler retains
owner 501:501, overwrite, owner 33:33 and byte verification in that order.
`SantanderChown` and the unused `FileSystemHelpers.swift` have been removed.

The fixture passed nine mode and 15 ownership forwarding cases, including
Unicode paths, integer bounds and success/failure return codes. Five icon
pipeline cases exercised the production handler with simulated native calls
and scratch writes: success and failure at preparation, overwrite, finalization
and readback. They checked exact errors, early stopping and neighboring bytes.
This preserves existing failure behavior; it adds no rollback on finalization
or verification failure.

Full caller comparisons against `a9ff4d0` admit only the four permission-call
changes and helper removal. Read, preview, editor, export ownership, directory,
archive and diagnostic regressions passed. Project membership verified 257
sources and rejected 555 invalid cases. The unsigned arm64e Debug app and
isolated Core/adapter iOS libraries in Debug and Release built. Native
permission changes and themed-icon behavior on the iPhone remain unverified.

## File-content access and app composition — 2026-11-16

`EagleFileContentAccess` owns file-viewer read, preview, save and temporary-copy
composition through four injected operations. `EagleFileContentServices`
binds those operations to the current app access implementation. The viewer
uses this composition and `santanderfs` has been removed. `SantanderChown`
and its icon consumers remain in place.

Read routing, byte limits, metadata, atomic local saves and temporary-copy
ownership are preserved. VFS writes retain priority when local reads are
also available; a failed VFS write never falls back to a local overwrite.
The native calls and their arguments are unchanged.

Scratch tests passed local and simulated VFS routing, exact write bytes,
failure paths, complete and incomplete previews, copy bounds and partial-copy
cleanup. The existing 80 save cases, 24 read cases, nine original-path checks,
eight copy scenarios, 24 preview cases and 68 type classifications passed,
as did editor safety, export ownership, directory state and access forwarding.
The binding gate checks the complete viewer/helper migration and compiles
the production app composition with simulated access. Project membership
verified 254 sources and rejected 549 invalid cases.

The unsigned arm64e Debug app built. Isolated Core and adapter libraries
built for iOS in Debug and Release with strict concurrency and warnings as
errors. The app's two file-viewer warnings concern its background access to
the MainActor composition. A typecheck of the complete `c337fa9` helper with
simulated access confirmed the two corresponding actor-boundary warnings
at the previous background calls. This extraction preserves that boundary;
physical access, concurrency and file-viewer validation remain pending.

## Local immutable attributes and removal — 2026-11-16

`EagleLocalFileAttributes` owns the existing Foundation preparation that
clears only the immutable attribute on iOS 16. Preparation errors remain
ignored so the subsequent operation reports its own error.
`EagleLocalFileChanges` now owns local removal, with the same preparation
before deletion. The directory view no longer calls `santanderfs`;
its access restrictions, confirmations, messages and reloads are preserved.
The local-write helper uses the same Eagle attribute preparation.

The scratch fixture passed simulated version and attribute-error cases,
file and folder deletion, operation ordering and exact removal errors.
It verified that neighboring content survives and only selected scratch
targets are removed. Reader, preview, export ownership, editor safety,
directory-store, copy and creation regressions passed. Project membership
verified 252 sources and rejected 543 invalid cases. The unsigned arm64e
Debug app and the optimized standalone iOS local-file library built.
Physical iPhone validation remains pending.

## Local creation and rename service — 2026-11-16

`EagleLocalFileChanges` owns creation of folders and text files and renaming
local items. It uses Eagle path validation and reports whether rename moved
the item so the view can reload only after a change. A new text file is
written in a private sibling directory before Foundation moves it to the
chosen name. Ordinary move semantics reject a destination that already
exists. Creation and clipboard replacement share staging directory creation.

The scratch fixture passed nine creation and rename cases, including a
destination that appears during publication; existing bytes and unrelated
staging were preserved. Copy, path and directory-store checks passed, and
project membership verified 251 sources and rejected 540 invalid cases.
The unsigned arm64e Debug app and the optimized standalone iOS file library
built. Physical iPhone validation remains pending.

## Local copy and replacement recovery — 2026-11-16

`EagleLocalFileCopy` owns local paste, replacement and upload copies. A
replacement stages the new item next to the destination before moving the
existing item. It rechecks the destination's identity after staging, restores
the original if publication fails, and reports the saved path if restoration
is blocked. An ordinary copy or upload lets Foundation reject an occupied
name.

The scratch fixture passed nine cases, including successful file and folder
replacement, occupied names, missing or partial sources, a destination that
changes during staging, publication failure and restoration blocked by a
new item. The directory-store gate verifies the view's copy bindings and
the project membership gate covers 249 sources. The unsigned arm64e Debug
app and the optimized standalone iOS copy adapter built. Physical iPhone
validation remains pending.

## Paste and replacement path planning — 2026-11-16

The direct-read file browser asks `EagleFilePaths` to plan paste and replacement
before the view removes a destination. Planning checks that the original
exists and rejects self-replacement, a folder copied into itself, and a
replacement that would remove a folder containing the original. It compares
file identifiers, resolved paths and a symlink's own location to account for
aliases. A normal paste can create a numbered copy next to the original.

The scratch-path fixture passed four valid plans and ten rejections,
including symlinks, missing originals and ancestor destinations. It checked
messages, directory entries and file bytes. The directory store gate covers
the view's path checks before local mutation and its separate VFS routing.
The unsigned arm64e Debug app and an optimized standalone iOS path library
built. Physical iPhone validation remains pending.

## File and folder name validation — 2026-11-16

`EagleFilePaths` now owns name and destination validation for creating files,
creating folders and renaming items. The directory view retains operation
availability, file mutations and reloads, and uses the planner's existing
error text. Submitting the same trimmed name skips the move.

The scratch path fixture checked Unicode and hidden names, whitespace, path
separators, existing file and directory names, and unchanged rename. It
compared the exact error messages and verified that the planner leaves
existing files intact. Directory listing, request ordering and edit safety
regressions passed. The full unsigned arm64e Debug app and the optimized
standalone iOS path library built. Physical iPhone validation remains pending.

## File preview metadata diagnostics — 2026-11-16

The file viewer uses `EagleFileMetadata` for unreadable-file diagnostics and
`EagleFileReader` for local size checks. The inherited helper no longer
duplicates diagnostics or forwards unused detail, classification and
rendering calls.

`verify_file_metadata_diagnostics.py` matched five scratch-file cases against
`1057b15`, including file type, size, permissions, links, and missing paths.
It verified that source bytes, permissions and links were preserved. Preview
selection, limited reads, edit safety, temporary-copy cleanup and directory
state checks passed. Unsigned arm64e Debug and Release app builds passed.
Physical iPhone validation remains pending.

## Directory listing source — 2026-11-16

`EagleDirectoryListingSource` owns directory read selection, existing readiness
checks and conversion of entries into Eagle file items. `EagleDirectoryStore`
receives a read operation explicitly from the directory view. The store can
be exercised independently of the access implementation and the former
Santander listing helper. The production source uses the existing display
preference and file-manager access.

`verify_directory_listing_source.py` checks eight routing cases with
simulated access and verifies UUID and Bundle ID display with scratch files
and process-only preferences. The sandbox listing comparison covers 30 cases;
the state and request ordering checks exercise the injected source on the
same background queue. The project check verified 248 registered sources and
the unsigned arm64e app built in Debug and Release.
A Swift 5 typecheck of the previous store with simulated access confirmed
the existing MainActor warning at the background listing call. The new
app composition retains that warning at its compatibility connection.
Physical iPhone directory validation remains pending.

## Recursive file search and copy names — 2026-11-16

`EagleFilePaths` owns recursive search through Foundation and the choice of an
available destination name for paste and upload. `EagleDirectoryStore` now
calls the Eagle collection rules directly and requests recursive search only
when enabled and direct reads are available. The existing replace decision,
file writes and listing access remain in their current callers.

`verify_file_paths.py` matched seven searches and six destination names
against `bb0ecc3` using scratch files. It checked hidden items and Unicode,
verified that search did not traverse a directory symlink, and compared
original file contents after naming collisions. The directory-store test
verified the recursive read gate and that stale loads cannot replace current
results. Editor, preview cleanup, read bounds and file access checks passed.
The project membership check passed for 247 sources. The independent iOS
module and the unsigned arm64e app built in Debug and Release.
Physical iPhone search, paste and upload validation remain pending.

## Audit corrections before further extraction — 2026-11-16

The audit reference is `586a55d`, retained at `audit/reference-586a55d`.
Review covered app composition and preferences, file management, galleries,
Aura, Composer, Prepare and session ownership, wallpaper imports, and tool
services. The baseline host run passed 162 of 194 checks. The failing fixtures
included old app and view names, constructor snapshots, and test programs
that omitted dependencies introduced by later extractions.

- File editing requires a complete read within the 2 MiB preview limit.
  Empty files keep an empty edit buffer.
- Dock validates cache identifiers and confines staging and replacement
  to direct children of its cache directory.
- Background quarantine completes a waiting preparation once with failure
  after publishing the safety lock. Later results remain quarantined.
- PosterBoard stops on unreadable or invalid existing preferences and cleans
  only the staging paths created by the current import.
- Wallet checks complete original reads and verifies new backups before
  accepting them. A backup recorded as incomplete also blocks restore.
- Font downloads require successful HTTP responses and readable font data.
  Composer cancels superseded imports and ignores their results.

The corrected code passed 67 focused host checks, including reruns of all
32 baseline failures. The unsigned iOS arm64e app and the independent iOS
Core module built in Debug and Release.
The Dock package pipeline passed 23 package and nine catalog scenarios in a
disposable iOS 26.5 simulator using fixture responses and cached files.
The gallery services fixture also passed shared store identity, localization
and diagnostic delivery checks on a disposable simulator.
Native source, entitlements, Xcode configuration and the legacy manager
match the audit reference.

The package preparation work that can stall the Dock UI remains pending.
Existing Wallet backups without a size or verification record cannot be
retrospectively checked against the original bytes. The historical device
freeze and restart remain pending validation on the physical iPhone.

## Sandbox directory listing and application names — 2026-11-16

EagleSandboxDirectoryListing owns sandbox directory presentation and receives
the display mode and application metadata through explicit callbacks.
EagleApplicationNames owns the bundle/container metadata scan and existing name
fallbacks. The compatibility helper still supplies the saved display preference;
the adapter requests it after successfully reading the directory, preserving
the previous timing. UUID, Bundle ID and App Name behavior, both bundle roots,
item order, app flags and messages are preserved. Native access, recursive
search and file mutations are unchanged.

Run `python3 scripts/verify_sandbox_directory_listing.py` for 30 differential
listing cases against da1fa69, plus simulated Foundation permission/read errors.
Run `python3 scripts/verify_application_names.py` for 19 bundle-name cases,
eight metadata cases and cache fallback/order comparison with the same commit.
The fixtures use scratch directories and XML/binary plists; they do not scan
applications or protected containers on an iPhone. Read/copy, preview cleanup,
editor, access and directory-store regression checks passed. Project membership
passed for 246 sources and rejected 525 invalid cases. The unsigned arm64e app
and independent module built in Debug and Release. The isolated module initially
exceeded its 55-second compile timeout, including a serial retry; allowing 180
seconds for that compile step resolved the timeout without changing compiler
flags, membership or symbol checks. Physical iPhone directory presentation and
application-name validation remain pending.

## Bounded file reads and temporary-copy access — 2026-11-16

EagleFileReader owns sandbox file reads, size checks and creation of temporary
copies. Outside-sandbox reads and sizes arrive through explicit callbacks;
the compatibility helper wires them to the existing native and manager calls.
The engine itself is unchanged. Directly readable files retain their original
URL. Copied files preserve the existing temporary naming and 1 MiB chunk size.
Empty or oversized chunks are rejected, and a throwing FileHandle write removes
the incomplete copy instead of returning it or using the old nonthrowing write.

Run `python3 scripts/verify_file_reader.py` to compare 24 reads, nine original
path cases and eight copy scenarios with reference af7f23e. It checks exact
read calls, short reads, size limits, invalid chunks and failed-copy cleanup.
Native reads are simulated; sandbox reads and temporary output use actual
scratch files. A separate child process with its own file-size limit verifies
a real FileHandle write failure and cleanup without changing host/app limits.
Preview ownership/selection, all 80 editor save cases, directory-store and
file-manager access checks passed. Project membership passed for 244 sources
and rejected 519 invalid cases. The independent module and unsigned iOS arm64e
app built in Debug and Release. Physical iPhone file reads, playback and export
remain pending.

## File editor state and save preparation — 2026-11-16

EagleFileEditor in Core owns the editor text, original text, editing state and
save preparation. It validates and converts lowercase `.plist` paths to binary
plists and passes other text as UTF-8 to an injected write operation. Only a
successful write commits the original text and ends editing. FileView binds to
this state and retains its existing messages, access flags and export refresh.
The actual file-access routines and native engine are unchanged.

Run `python3 scripts/verify_file_editor.py` to compare 80 save cases with
reference commit 36973e8 using the actual before/after view handlers and
simulated writes/exports. Coverage includes invalid plists with no write,
binary plist content, UTF-8, case-sensitive suffix handling, both access flags,
successful and failed writes, failed-write retry, read-only editing, export
tracking and reloading. Source comparison preserves the rest of the viewer.
Preview selection, temporary-copy cleanup, directory-store and file-manager
access checks passed. Project membership passed for 243 sources and rejected
516 invalid cases. The independent module and unsigned iOS arm64e app built in
Debug and Release.
Physical iPhone editing, saving and export validation remain pending.

## File preview selection and read boundary — 2026-11-16

EagleFilePreviewLoader owns the preview state/result types, media classification
and selection of image, media, text or an error. It receives explicit callbacks
for reading data, preparing a media URL and describing an unreadable file.
FileView uses Eagle's preview model. The existing helper forwards those
callbacks to the same access and temporary-copy routines, preserving the
8 MiB image, 2 MiB content and 128 MiB media limits and fallback order.
Native access and file writes remain unchanged behind the compatibility helper.

Run `python3 scripts/verify_file_preview_loader.py` to compare 24 preview cases,
68 type classifications, exact read sequences/limits and the actual integration
wrapper with reference commit 9d28946. The host fixture simulates reads and image
decoding; it does not validate UIKit decoding or media playback on an iPhone.
Source comparison also preserves editing, saving, exporting and copy ownership.
The preview-copy cleanup, directory-store and file-manager access checks passed.
Project membership passed for 242 sources and rejected 516 invalid cases. The
independent module and unsigned iOS arm64e app built in Debug and Release.
Physical iPhone preview, playback and export validation remain pending.

## File preview lifetime and temporary copies — 2026-11-16

EagleFilePreviewResources tracks the files created for the preview and
export. Closing invalidates pending loads and removes tracked copies.
A stale completion cleans its created files without replacing the active
preview. Directly readable source files are never registered for cleanup.
The existing copy helper removes partial output when a read fails.

Run python3 scripts/verify_file_preview_resources.py to verify source
preservation inside a temporary directory, owned media/export cleanup,
stale and closed requests, repeated closing, partial-read cleanup and
destination creation failure. The fixture uses simulated VFS reads and
temporary files. The regression, project-membership, file-manager access and
directory-store checks passed. The independent module and unsigned arm64e
app builds passed in Debug and Release. Physical iPhone preview/export
validation remains pending.

## File metadata model and reader — 2026-11-16

EagleFileInformation in Core owns the information shown in the file details
sheet. EagleFileMetadata reads that information through Foundation APIs.
The sheet uses the adapter directly and the original helper remains a
compatibility entry point.

A temporary-file comparison against 32da2bf matched nine cases covering
files, directories, empty contents, Unicode paths, symlinks, missing paths
and permissions. Source comparison preserved the sheet's fields and body.
Directory loading and file access checks passed. The independent module
and unsigned iOS arm64e app built in Debug and Release. Physical iPhone
file details validation remains pending.

## File content presentation and export document — 2026-11-16

EagleFileContent in Core formats file data for the viewer. It preserves
the encoding attempts, read-only plist display and bounded binary dump.
EagleFileDocument owns the SwiftUI export representation.

An isolated comparison against b036df1 matched 23 content samples,
including old encodings, empty files and binary and XML plists. Source
comparison preserved the file read, editing and export callbacks.
The directory loading and file access adapter checks passed. The
independent module and unsigned iOS arm64e app built in Debug and Release.
Physical iPhone viewing and export validation remain pending.

## File browser navigation and clipboard state — 2026-11-16

EagleFileNavigation owns each browser's root and stack, and EagleFileClipboard
owns the shared internal selection. EagleCore supplies the clipboard item,
directory listing and message data. Existing consumers can use compatibility
aliases while the file screens use the Eagle state types directly.

An isolated fixture checked independent navigation instances, root/stack
publication order, shared and isolated clipboards, aliases and message IDs.
Source comparison against 012e76b preserved filesystem call sites. The
directory-store concurrency gate and file access checks passed. The
independent module and unsigned iOS arm64e app built in Debug and Release.
Interactive iPhone browsing and clipboard validation remain pending.

## Directory loading state — 2026-11-16

EagleDirectoryStore owns the file-manager directory state and asynchronous
loading. Only the current request can publish its directory, visible
items, empty message and loading state. The service retains the existing
reader and filtering bindings.

Run python3 scripts/verify_directory_store.py to reproduce controlled
out-of-order reads with simulated data. It checks stale-result rejection,
loading-state ownership, failure messages, settings captured at request
time and main-thread publication. Source comparison covers the existing
directory view and load calls. Project membership and file access adapter
checks passed. The independent module and unsigned iOS arm64e app built
in Debug and Release. Physical iPhone directory validation remains pending.

## File manager representation and collection — 2026-11-16

EagleCore owns file item identity, display information, file icons, sort
order, collection filtering and empty-list messages. The existing file
helpers supply the optional recursive search callback. File Manager reads
the Eagle preference types directly, with aliases for existing item callers.

An isolated comparison against d01e32d matched 448 filtering scenarios,
all empty-message alternatives and recursive callback use. It checked
hidden files, repeated display names and file representation. Project
membership and the file access adapter checks passed. The independent
module and unsigned iOS arm64e app built in Debug and Release.
Physical iPhone directory browsing remains pending.

## Settings and Laboratory separation — 2026-11-16

General Settings and LaboratoryToolsView now have separate sources and
share the same visual components. EagleCore owns the three preference
types. Compatibility aliases retain existing consumers and stored raw
values. Laboratory retains its existing manager and native operation calls.

Source comparison against d26c242 preserved the screen bodies, bindings
and action ordering after the type substitutions and visibility changes.
All nine preference values and aliases passed isolated checks. Project
membership, Passcode navigation, Laboratory routes and Vietnamese coverage
passed. The independent module and unsigned iOS arm64e app built in
Debug and Release. Physical iPhone Settings validation remains pending.

## Shared preference migration — 2026-11-15

EagleCore defines the existing access-method and log-display preference
keys. The Preferences adapter owns migration and the compatible writes
used by Settings. Startup continues to call the same migration API.

An isolated comparison against 33da8d2 matched 1,764 combinations of old
and current preferences, corrupt method values and migration versions.
Repeated runs preserved migrated data. Diagnostic capture and rotation,
project membership and Passcode navigation checks also passed.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Physical iPhone preference readback remains pending.

## Customize card presentation — 2026-11-15

EagleHomeCards contains the feature card, Aura hero, tool row and count
badge. Home supplies their display values and retains the destinations,
channel state and read-state updates.

A complete source comparison against 9522c65 preserved the four visual
bodies and Home call sites after the type-name substitutions. Project
membership, Laboratory routes, Passcode navigation and Vietnamese
coverage passed. Unsigned iOS arm64e app builds passed in Debug and
Release. Visual and interactive iPhone validation remain pending.

## Gallery item news — 2026-11-15

EagleCore owns the rules for known items, new entries, seen entries and
expiry. The Gallery adapter publishes updates and persists the existing
per-gallery JSON records under their original preference keys. Expiry
is checked when the adapter loads saved records.

An isolated preference suite verified legacy decoding and readback,
initial and repeated catalogs, the seven-day boundary, seen-state and
separate wallpaper and passcode lists. Gallery access and catalog
transport checks passed. The independent module and unsigned iOS arm64e
app built in Debug and Release. Interactive iPhone validation remains
pending.

## Home release news — 2026-11-15

EagleReleaseNews lives beside the Home adapters and consumes typed
EagleHomeToolRoute values from both entry paths. The Home view uses one
badge rule for cards and search results. The versioned preference still
holds raw route IDs so it can read previously opened sections.

An isolated preference suite verified all route IDs, version separation,
readback, preservation of other stored IDs and publication only when a
new section is marked seen. The independent module and unsigned iOS
arm64e app built in Debug and Release. Interactive iPhone validation
remains pending.

## Log viewer search — 2026-11-15

The log viewer uses EagleDiagnosticLogger and EagleLocalization directly.
EagleCore filters the entries once for display and copying. The existing
log export path and writer are preserved.

The diagnostic verifier tracks the current EagleApp lifecycle. Its
fixtures passed search, rendering data, rotation, and stdout/stderr
capture checks. The independent module and unsigned iOS arm64e app built
in Debug and Release. Interactive iPhone search and sharing remain pending.

## Release channel policy — 2026-11-15

EagleCore owns release-channel identifiers, feature availability and the
ordered list of features lost when switching channels. Customize uses
that list in its existing downgrade message. The Scene Aura policy
remains in the app as an extension, with its existing rules.

The updated Laboratory route check covers all nine channel pairs.
The Aura parity check compared normalization and eligibility in both
Debug and optimized builds. The independent module and unsigned iOS
arm64e app built in Debug and Release. Physical iPhone validation
remains pending.

## Home tool search — 2026-11-15

EagleCore owns Customize search routes, localized search text, keyword
matching and ordering. The view supplies the active feature policy and
reuses one result list for rendering and animation.

A comparison against 37c3eb0 matched route IDs and order for 57 searches
across the three release channels. Laboratory visibility, Passcode
navigation, project membership and Vietnamese coverage checks passed.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Interactive iPhone search validation remains pending.

## Eagle app navigation and welcome localization — 2026-11-15

The app entry, tab shell, home, welcome and compatibility center now use
EagleLanguage and EagleLocalization directly. The existing preference key,
language refresh, localized strings and routes are preserved. The two
release-note preview scripts use the same localization type name.

A source comparison against cd8b678 confirmed that only localization
identifiers changed. Localization preference and translation checks,
Passcode navigation and Laboratory route checks passed. Unsigned iOS
arm64e app builds passed in Debug and Release. On-device language
switching remains unverified for this change.

## Eagle Composer render coordination — 2026-11-13

EagleComposerRenderCoordinator owns background rendering and publishes
only the latest request's result. The view retains the selected intensity,
artwork dimensions, and error presentation.

An isolated iOS 26.5 Simulator fixture verified worker execution, main
thread delivery of the current error, and rejection of stale errors and
successes. Strict concurrency typechecking, project membership and
Passcode navigation checks passed. The independent module and unsigned
iOS arm64e app built in Debug and Release. Interactive iPhone validation
remains pending.

## Eagle Composer media selection — 2026-11-13

EagleComposerMediaImport owns PhotosPicker transfer, media type routing,
source analysis and cleanup of transferred movie files. The view
continues to own selection state, progress and render scheduling.

An isolated iOS 26.5 Simulator check injected photo and movie transfers.
It verified image precedence, rejection of absent, corrupt or unsupported
media, video analysis, and temporary file cleanup on success and failure.
The adapter passed strict concurrency typechecking. Project membership
and Passcode navigation checks passed. The independent module and
unsigned iOS arm64e app built in Debug and Release. The real Photos
picker and iPhone validation remain pending.

## Eagle Composer phone preview — 2026-11-13

EagleComposerPhonePreview renders the Lock Screen and Passcode previews
from supplied artwork. It owns the temporary centered-crop gesture state.
The sheet supplies the selected page and retains the navigation and apply
actions.

An isolated iOS 26.5 Simulator ImageRenderer comparison against 21b2b44
produced identical PNGs for both pages. The source comparison verified
the centered-crop gesture wiring. Project membership, Passcode navigation
and Vietnamese coverage passed. Unsigned iOS arm64e app builds passed
in Debug and Release. Interactive iPhone validation remains pending.

## Eagle Composer source analysis and saved preview recovery — 2026-11-13

The EagleComposerAnalysis adapter owns the analysis of normalized source
images, creation of saved records with JPEG thumbnails, and recovery from
those records. EagleCore resolves the saved intensity while Composer
continues to own screen state and request persistence through its store.

An isolated iOS 26.5 Simulator comparison against f29ffdc matched photo
and rotated-frame analysis and six saved-image round trips. It also
verified the legacy intensity fallback, the three-tone limit on recovery
and rejection of invalid records. Project membership, Passcode navigation
and Vietnamese coverage passed. The independent module and unsigned iOS
arm64e app built in Debug and Release. Physical iPhone validation
remains pending.

## Eagle Composer video import — 2026-11-13

EagleComposerVideo owns the movie transfer representation and selection
of the best of seven sampled frames. An unfair lock owns the callback
state while scoring stays outside the lock. The screen keeps its existing
picker routing and temporary file cleanup.

An isolated iOS 26.5 Simulator check matched the selected PNG against
8720eff for two synthetic clips, including a rotated track. Corrupt and
missing files failed as expected. Project membership, strict concurrency
typechecking for the adapter and Passcode navigation checks passed. The
independent module and unsigned iOS arm64e app built in Debug and Release.
Physical iPhone and Photos picker validation remain pending.

## Eagle Composer artwork rendering — 2026-11-13

The EagleCompositionRenderer adapter generates both wallpaper crops, the
card and the ten digit images. Composer captures the wallpaper size on
the main actor before scheduling rendering on its existing worker queue.
The render token still discards stale results.

An isolated iOS 26.5 Simulator comparison against c0a0ae3 matched image
output for all 18 style and intensity combinations with a synthetic
source and a fixed wallpaper size. Project membership, Passcode screen
and Vietnamese coverage checks passed. The independent module and
unsigned iOS arm64e app built in Debug and Release. Physical iPhone
validation remains pending.

## Eagle Composer depth rendering — 2026-11-13

EagleComposerDepthRenderer owns Vision segmentation, mask preparation and
the background, subject and composite layers. EagleCore owns the three
intensity values and their original stored identifiers. Composer keeps
the localized labels.

A temporary iOS 26.5 Simulator fixture compared the renderers against
109118f using the same simulated mask. All three intensities produced
identical layer images and coverage, and the production renderer
rejected two empty-image inputs. Project membership, Vietnamese coverage
and Passcode screen checks passed. The independent module and unsigned
iOS arm64e app built in Debug and Release. Real-photo segmentation and
physical iPhone validation remain pending.

## Eagle Composer Smart Focus — 2026-11-13

The EagleComposerFocusAnalyzer adapter owns Vision-based focus analysis,
image orientation normalization and video frame scoring. Composer keeps
the localized focus summary and the existing photo and video entry points.

An isolated comparison against c33f19e on the iOS 26.5 Simulator matched
focus points, regions, confidence, quality and frame scores across five
inputs including rotated and mirrored images and the empty-image fallback.
Project membership and Passcode navigation checks passed. The independent
module and unsigned iOS arm64e app built in Debug and Release. Physical
iPhone validation remains pending.

## Eagle Composer palette analysis — 2026-11-13

EagleComposerPaletteExtractor samples the normalized image, builds the
three-tone palette and selects the closest style. The view coordinates
photo and video imports, orientation normalization and Smart Focus.

An isolated UIKit comparison against 2a4718f matched tones, pack IDs and
empty-palette handling across 12 images on the iOS 26.5 Simulator. Project
membership and Passcode navigation checks passed. The independent module
and unsigned iOS arm64e app built in Debug and Release. Physical iPhone
validation remains pending.

## Eagle Composer local persistence — 2026-11-13

EagleCompositionStore now reads and writes the existing binary plist from
an Eagle adapter. The screen handles thumbnails and reconstruction of
saved previews. The eight-record limit and newest-first order remain.
The store publishes changes only after an atomic write succeeds.

A temporary directory fixture verified legacy readback, nine saves, reload,
deletion and failed-write consistency. Project membership and Passcode
navigation checks passed. The independent module and unsigned arm64e app
built in Debug and Release. Physical iPhone validation remains pending.

## Eagle Composer identity and saved records — 2026-11-13

Reference before this change is `46c3bcc`. The Styles home route now
opens EagleComposerView, which uses EagleLocalization directly. The
saved composition model lives in EagleCore. Composer keeps the existing
Application Support/LaraMatches/Matches.plist path and its encoded fields.

Photo and video records encoded by the previous models decoded with the
new models and re-encoded to the same plist content. Project membership,
Vietnamese coverage and Passcode navigation checks passed. Composer
still uses the existing access and apply flow. The independent module
and unsigned iOS arm64e app built in Debug and Release. Physical iPhone
validation remains pending.

## Styles home presentation — 2026-11-13

Reference before this change is `0a861e5`. The Styles landing screen
passes display data and the existing Undo action to Eagle-owned SwiftUI
components. The current-style card, creative tool tiles, creation rows
and press feedback are independent of the Styles and access managers.

Source comparison preserved layout, navigation bindings, copy, and Undo
visibility and enablement. Project membership, Passcode screen checks and
Vietnamese coverage passed. Unsigned iOS arm64e app builds passed in
Debug and Release. Visual validation on iPhone remains pending.

## Complete Styles live preview — 2026-11-13

Reference before this change is `45487dd`. EagleCore supplies the live
preview page order, pack per component and display status. The app maps
that status to the existing copy, symbols and colors.

An isolated comparison passed 343 selections and 24 status cases.
Project membership, localization, Vietnamese coverage and Passcode screen
checks passed. The independent module and unsigned iOS arm64e app built
in Debug and Release. Visual validation on iPhone remains pending.

## Complete Styles results — 2026-11-13

Reference before this change is `9f6bda9`. EagleCore owns the result
types and the predicates shared by the notification and result sheet.
The SwiftUI symbols and colors stay with presentation.

An isolated check passed 128 cases covering applied, skipped, failed,
missing and reordered components. Project membership, localization and
Passcode screen checks passed. The independent module and unsigned iOS
arm64e app built in Debug and Release. Visual validation on iPhone
remains pending.

## Active style preferences — 2026-11-13

Reference before this change is `41e80f8`. EagleActiveStyleStorage owns
the three existing preferences for the active style. Loading recovers
the localized display name and visual pack for legacy pack IDs in
memory. Saving and clearing use the original keys.

A temporary preference suite passed 12 cases covering the six legacy
IDs, empty and unknown values, custom mixes, replacement and cleanup.
Project membership and localization passed. The independent module and
unsigned iOS arm64e app passed Debug and Release. Preference readback
on a physical iPhone remains pending.

## Complete Styles catalog and selection — 2026-11-13

Reference before this change is `822b679`. EagleCore now owns the six
complete-style packs, resource URLs and mixer selection rules. SwiftUI
and UIKit presentation stay in the app and the Complete Styles screens
use EagleLocalization directly.

A temporary comparison against the reference passed all six catalog
entries and 343 combinations of wallpaper, passcode and card selections.
Localization, Vietnamese coverage, screen access and project membership
checks passed. The independent Core module passed Debug and Release with
110 Core sources. Unsigned iOS arm64e app builds passed in Debug and
Release. Visual validation on iPhone remains pending.

## Wallpaper screen localization — 2026-11-13

The wallpaper gallery and animated wallpaper screen use EagleLocalization
directly. Gallery loading and retry messages follow the app language, with
Chinese, Russian and Vietnamese entries for the new English keys.

The language coverage check exposed two untranslated Wallet backup
messages. Both now have Chinese, Russian and Vietnamese entries. The
localization, wallpaper collection, access and fingerprint checks passed.
Unsigned iOS arm64e builds passed in Debug and Release. Visual validation
on iPhone remains pending.

## Wallpaper gallery render inputs — 2026-11-13

The gallery computes the filtered collection once when drawing its content
and passes the visible items, favorite IDs and HOT badge winner to the grids.
The HOT winner is chosen across all visible wallpapers, including when the
gallery is split into the personal and Eagle sections.

The collection and access fixtures passed. The source change also removes
repeated sorting and favorite decoding between the sections. Unsigned iOS
arm64e builds passed in Debug and Release. Visual validation is pending.

## Wallpaper favorite updates — 2026-11-13

The wallpaper grid and detail screen now use the same EagleCore function
to add or remove a favorite. The function returns the serialized IDs and
the new state used by the likes service. The existing storage key and
sorted JSON format support favorites saved by earlier builds.

The collection fixture covers adding and removing favorites, duplicate
IDs and recovery from malformed storage. Unsigned arm64e builds passed in
Debug and Release.

## Wallpaper gallery collection rules — 2026-11-13

Reference before this change is `8732bfe`. EagleCore now filters compatible
wallpapers, companion entries, favorites and search results. The screen
supplies its existing likes sorting function.

The fixture compares the Core function with the previous screen body over
480 scenarios. It checks sort inputs and ordering, searches across all
existing fields, malformed favorites and the hidden companion entry route.
The source check confirms the screen's argument bindings.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Visual gallery validation on iPhone remains pending.

## Wallpaper image sharing service — 2026-11-13

Reference before this change is `6d0bd08`. EagleServices now prepares the
PNG exported by the wallpaper detail screen. The service receives the
request transport and output directory. The view controls busy state,
notifications and presentation of the share sheet.

The source comparison confirms background origin checks, PNG validation,
foreground byte count and SHA-256 verification, composition and atomic
output after the I/O substitutions.
The iOS 26.5 Simulator fixture passed composition, plain export, invalid
HTTP/PNG/hash/dimension rejection and preservation of the previous export
on failure. The independent module and unsigned iOS arm64e app built in
Debug and Release. Sharing through the iPhone share sheet remains pending.

## Wallpaper video transfer component — 2026-11-13

Reference before this change is `741e5c0`. `EagleWallpaperMovie` in
EagleServices owns the movie transfer representation used by the wallpaper
picker. It copies the received video into Documents/Wallpaper Drafts with
the existing unique .mov filename.

The source comparison confirms the transfer callbacks and picker call.
The component passes isolated type checking with complete concurrency
checking and warnings treated as errors.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Import through the device photo picker remains unverified.

## PosterBoard writer service and path comparison — 2026-11-13

Reference before this change is `e6e1442`. EagleServices now contains the
PosterBoard writer and its descriptor fingerprints, import recovery and
refresh helpers. The existing import bridge and provenance remain in that
service.

The temporary-file fixture reproduced unequal fingerprints for identical
copies when enumeration returned a different /var versus /private/var path
spelling. Fingerprinting now normalizes the descriptor root and each regular
file before deriving its relative path. The fixture passes identical copies,
canonical aliases, hidden metadata, same-size corruption, missing required
files and missing-container denial. Selective installer rollback tests pass.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Physical import and readback remain unverified.

## Wallpaper descriptor builder — 2026-11-13

Reference before this change is `0d0aa49`. EagleServices now contains the
shared image and video descriptor builder used by the animated wallpaper
screen and style features. Its localized errors live in EagleCore.
The source comparison confirms the extracted builder and error bodies.

The installer fixture passed preparation, cancellation, retry and saved UUID
checks after the extraction.
The production builder also passed an iOS 26.5 Simulator fixture covering
still and foreground images, synthetic video conversion, the reverse flag
and cancellation cleanup. The independent module and unsigned iOS arm64e
app built in Debug and Release. Physical wallpaper behavior remains pending.

## Animated wallpaper installer service — 2026-11-13

Reference before this change is `3530fcc`. EagleServices now owns the
animated installer's progress, cancellation and result state. The screen
creates `EagleAnimatedWallpaperInstaller` with the existing gallery access.
The installer uses Eagle localization and explicit MainActor isolation.

The recording fixture runs the production installer with a controlled
builder and writer. It covers preparation admission, the busy guard,
cancellation, retry, the saved UUID route and temporary file cleanup.
Video conversion and device writes are represented by fixture implementations.
The fixture passed complete concurrency checking. The independent module
and unsigned iOS arm64e app built in Debug and Release. Physical video
import and wallpaper behavior remain pending.

## Animated wallpaper preparation access — 2026-11-13

Reference before this change is `f79ad55`. The animated wallpaper screen
observes `EagleWallpaperGalleryAccess` and supplies it to its installer.
Preparation checks, collection refresh, picker launch and related logs now
use that interface.

The source comparison covers saved-UUID admission, video conversion,
cancellation and installation sequencing after the access substitutions.
The existing access fixture passed its preparation observation, refresh,
picker and diagnostic checks.
Unsigned iOS arm64e app builds passed in Debug and Release.
Video import and visible wallpaper behavior on iPhone remain pending.

## Wallpaper screen access observation — 2026-11-13

Reference before this change is `ec76ab5`. The wallpaper grid and detail
screen observe `EagleWallpaperGalleryAccess`. The access object forwards
the manager's change publisher and queries installation readiness from the
selected PosterBoard adapter. Both screens now receive preparation updates
through the Eagle interface.

The fixture checks publisher identity, delivery of a preparation change,
live installation readiness, picker results and diagnostic messages.
The source comparison confirmed the three screen substitutions.
Diagnostic and selective rollback fixtures also passed.
Unsigned iOS arm64e app builds passed in Debug and Release.
Visual readiness updates on iPhone remain pending.

## PosterBoard concurrency contract — 2026-11-13

Reference before this change is `ae1b0f5`. The PosterBoard access protocol
and its result values now conform to Sendable. The three production
adapters satisfy the contract using their immutable stored fields.
The protocol is included in the independent EagleCore source registry.

The diagnostic fixture passes complete concurrency checking with warnings
treated as errors in Swift 5 and Swift 6. Installer recovery checks also
pass. Its recording adapter protects its mutable event history with a lock
and uses immutable configuration.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Physical access and recovery validation remain pending.

## PosterBoard gallery diagnostic service — 2026-11-13

Reference before this change is `374eb0b`. The gallery sends its selected
adapter and installation method to an Eagle service for diagnosis, access
verification and selective recovery. The view captures the adapter and
receipt destination before starting each requested operation.

The recording fixture checks diagnosis, verification, recovery ordering
and error propagation, including failure during the final access check.
It compiles with Swift 5 minimal concurrency checking. Complete concurrency
checking reports sending warnings for the inherited non-Sendable access
protocol captured by the detached workers.
The independent module and unsigned iOS arm64e app built in Debug and
Release. Physical access and selective recovery remain unverified.

## Tendies installer service — 2026-11-13

Reference before this change is `d0d5107`. The Tendies installer and result
type now live in EagleServices. The gallery and complete styles share that
implementation. Its log callback uses an explicit closure for Sendable
checking.

The fixture compiles the real package parser and installer with a recording
PosterBoard adapter. It checks access denial, descriptor limits, new and
existing counts, selective rollback after partial failure, preservation of
the original failure when rollback also fails, and temporary file cleanup.
The access fixture and unsigned iOS arm64e app builds passed in Debug and
Release. Physical installation and restoration remain pending.

## Wallpaper gallery access boundary — 2026-11-13

Reference before this change is `5c08036`. The gallery store receives
`EagleWallpaperGalleryAccess` for preparation state, collection refresh,
picker launch and diagnostic delivery. Its live implementation delegates to
the existing manager and PosterBoard helpers. The store still selects the
configured PosterBoard adapter and uses the existing installer.

The recording fixture checks live preparation state, refresh results, the
exact picker identifier, diagnostics and the store's picker failure and
clear-result state. A source comparison confirms the access substitutions
and installation order.
The transport fixture, independent module and unsigned iOS arm64e app builds
passed in Debug and Release. Device installation remains unverified.

## Wallpaper gallery state service — 2026-11-13

Reference before this change is `282ad26`. `EagleWallpaperGalleryStore`
in EagleServices now owns catalog loading state, installation progress,
result messages and the request to open Wallpapers. The gallery grid,
detail screen and Home load task use its shared instance.

The source comparison confirmed the moved method bodies, observation and
caller bindings. The service uses Eagle localization directly. Its access
implementation still depends on the inherited manager, PosterBoard adapters
and installer.
Transport fixtures and unsigned iOS arm64e app builds passed in Debug and
Release. Runtime installation on iPhone remains unverified.

## Wallpaper gallery transport — 2026-11-13

Reference before this change is `d114d4a`. The wallpaper gallery now calls
an Eagle adapter for bundled and remote catalogs and package downloads.
EagleCore validates catalog entries and provides the package size limit.
The adapter handles duplicate IDs across catalogs, bundled fallback and
package integrity. Installation remains in the gallery manager.

The transport fixture uses temporary resources and simulated HTTP responses
to cover timeouts and cache policy, catalog merging, fallback, download
errors and package size and SHA-256 validation.
The independent module and unsigned iOS arm64e app built in Debug and Release.
Gallery behavior on iPhone remains unverified.

## Wallpaper catalog validation — 2026-11-13

Reference before this change is `38bc5fa`. EagleCore now decodes bundled and
remote wallpaper manifests and supplies the gallery's localized errors.
The gallery service reads the bundled file, checks the remote HTTP response,
and combines the two catalogs with bundled entries taking precedence.

The offline fixture accepted valid bundled and remote entries and rejected
duplicate IDs, unsupported schema versions, oversized manifests, missing
resources, disallowed preview origins and invalid digest metadata. The
independent Core module and unsigned arm64e app compiled in Debug and
Release. Gallery behavior on iPhone remains unverified.

## Wallpaper catalog model and favorites — 2026-11-13

Reference before this change is `c5a95f6`. EagleCore now owns the wallpaper
catalog entry, catalog URL and favorite ID serialization. The entry uses
Eagle localization directly. The gallery still owns loading and installation.

The source comparison and offline fixture passed for catalog defaults, URL
resolution, duplicate favorite IDs and the existing favorite storage format.
The independent module and unsigned iOS arm64e app built in Debug and Release.
Gallery behavior on iPhone remains unverified.

## Settings and Laboratory presentation — 2026-11-13

Reference before this change is `74a486b`. Settings now renders its own
preferences screen with Eagle localization. Laboratory renders a separate
screen and owns the manager observation and file importer. Both screens use
the same list styling and Close action.

Source comparisons passed for the preference rows, Laboratory sections and
stored keys and defaults. Both screens observe the existing release channel
key. Laboratory routing and unsigned iOS arm64e builds passed in Debug and
Release. Visual and navigation checks on iPhone remain pending.

## Customize screen dependencies — 2026-11-13

Reference before this change is `e5acd2d`. Eagle creates one passcode screen
access service in the app and passes it through the tab shell to Customize.
Both passcode routes use that service. Settings and Laboratory read the
manager from the app's existing SwiftUI environment. Customize now has no
direct manager reference.

Passcode navigation, catalog loading and Laboratory channel routing passed
their verification scripts. The tab shell preview installed and launched on
an iOS 26.5 Simulator with stub page content.
Unsigned iOS arm64e builds passed in Debug and Release.

## Shared header device status — 2026-11-13

Reference before this change is `b2e3b0e`. The app supplies the device
identification state to the shared header through the SwiftUI environment.
The header uses Eagle's language and localization types. Customize and
Access now rely solely on the shared header for device status. The Access
settings sheet receives its manager from the app environment.

The header source comparison and SwiftUI environment fixture passed. They
cover the existing text, accessibility, animation and state input.
Unsigned iOS arm64e builds passed in Debug and Release. Visual behavior on
iPhone remains unverified.

## Island, passcode and log history verification — 2026-11-13

Reference before this change is `c88b7da`. Island's source checks account
for the exact likes and localization changes introduced in Eagle 1.0.7.
Apply and Restore still compare their event sequence against the original
methods. Catalog verification recognizes the reviewed Restore result check.
The passcode verifier checks all four navigation bindings and keeps its
screen and readiness checks. The history verifier checks both direct
writers and the forwarding to the shared archive extractor.

These changes are limited to the verification scripts. The macOS fixtures
passed for Island action and load, catalog decoding and loading, passcode
readiness, log history and shared archive extraction.
The Island package fixture passed 70 scenarios in the iOS 26.5 Simulator.

## Gallery media preview composition — 2026-11-13

Reference before this change is `0b0a72a`. All ten media preview call sites
now use `EagleGalleryMediaPreview`, which composes Eagle's preview renderer,
spinner, motion and localization. Both app tabs now set
`eagleMediaPreviewsEnabled` directly. This removes the Lara preview
composition and its forwarding environment property from the app.

The preview checks cover renderer parity, active tab wiring and environment
value behavior. The loader check now compares against Eagle 1.0.7
(`f28c7a3`), which includes local preview loading and updated cache limits.
The Dock callback checks cover theme changes and delayed deliveries.
Unsigned arm64e app builds passed in Debug and Release. Visual behavior on
iPhone remains unverified. The Island action, passcode host and log history
source comparisons also fail on the reference commit.

## Extra Tools manager boundary — 2026-11-13

Reference before this cut: `08684ff`. `ToolsView` now receives
`EagleToolsAccess` from Tweaks navigation instead of reading the shared
`laramgr` directly. The service exposes live engine/sandbox readiness and
forwards the existing respring, Pocket Poster helper and sandbox-token
requests. The view retains its native ASLR, process-address, process-crash,
UID/PID diagnostics and the existing `lara.sbx.issuedToken` storage key.
Those native and persisted dependencies still need separate review; this
cut does not change the engine or token behavior.

The isolated fixture verifies exact view/host substitutions and checks
readiness, observation, Pocket Poster result, token class/path/result and
respring without device operations. Project membership validates 189 sources
(102 Core, 48 adapters, 39 services) and rejects 426 invalid cases. The
independent Core/adapter module and unsigned arm64e app builds pass in Debug
and Release. Physical behavior remains unverified.

## Three-app-limit access boundary — 2026-11-13

Reference before this cut: `90cc723`. `AppsView` now receives
`EagleThreeAppAccess` from Tweaks navigation. The service supplies live
sandbox readiness, forwards the existing diagnostic messages and requests
ownership changes through the same `laramgr.apfsown` method with the same
path and `501:501` identity. The view retains its bundle scan, mobile
provision check, extended-attribute removal and readback, counters and button
flow. The name `engine` leaves the Darwin `access` calls unshadowed. This
boundary does not change the lower-level APFS ownership adapter or grant new
device access.

The isolated fixture verifies exact source substitutions and forwarding of
readiness, logs, path, owner IDs and results without changing file ownership.
Project membership validates 188 sources (102 Core, 48 adapters, 38 services)
and rejects 423 invalid cases. The independent Core/adapter module and unsigned
arm64e app builds pass in Debug and Release. Physical bypass and verification
remain untested on a device.

## dirtyZero access boundary — 2026-11-13

Reference before this cut: `baf12ed`. The dirtyZero screen now receives
`EagleDirtyZeroAccess` from Tweaks navigation. The service exposes the same
live VFS readiness, forwards each selected path to the inherited full-file
zero operation with the same `dumb: true` argument, and forwards both
user-requested respring actions. Selection, stored tweak lists, version
filters, success/error counts and alerts remain in the view. The underlying
zero-file implementation and its device effects are unchanged; this is an
access boundary, not a new recovery mechanism.

The isolated fixture verifies exact view/host substitutions and checks
readiness, path and full-file argument forwarding, results and respring without
touching device files. The existing Prepare cleanup fixture passes, including
its VFS zero-file checks. Project membership validates 187 sources (102 Core,
48 adapters, 37 services) and rejects 420 invalid cases. The independent
Core/adapter module and unsigned arm64e app builds pass in Debug and Release.
Physical dirtyZero effects remain unverified.

## App Decrypt access boundary — 2026-11-13

Reference before this cut: `bf08554`. `DecryptView` now receives
`EagleAppDecryptAccess` from Tweaks navigation. The view observes the same
preparation state and routes logging, encryption checks, process lookup,
launch and binary decryption through that Eagle service. The live adapter
forwards to the same `laramgr` and native functions. Bundle enumeration,
background resume, copy, archive, errors and timing remain in the view. This
does not change the DarkSword engine or grant new access; the native decrypt
implementation and `laramgr` are still inherited dependencies behind the
adapter.

The isolated fixture checks live readiness, observation, method arguments,
return values and logging without device operations. Project membership
validates 186 sources (102 Core, 48 adapters, 36 services) and rejects 417
invalid cases. The independent Core/adapter module and unsigned arm64e app
builds pass in Debug and Release. Physical decryption and IPA export remain
unverified on a device.

## SpringBoard Customizer access boundary — 2026-11-13

Reference before this cut: `9b28166`. The two replacement-file writes in
`SBCustomizerHandler`, the option write in `SpringBoardView` and its
user-requested respring now enter through `EagleSpringBoardCustomizerAccess`.
The Tweaks navigation supplies the same shared manager to the view; static
replacement operations use the same manager through the live adapter. The
writer still calls the original `lara_overwritefile` with unchanged target
paths, data and fallback policy. Existing error propagation, option handling,
recipe files and restart timing are unchanged. The option branch continues to
handle its write result as before; this cut does not change that policy.

The isolated fixture checks exact target/data forwarding, success and failure
result propagation and one requested respring without device writes. Dock
recipe safety fixtures pass, including rollback and missing-original cases.
Project membership validates 185 sources (102 Core, 48 adapters, 35 services)
and rejects 414 invalid cases. Unsigned arm64e app builds pass in Debug and
Release. Physical-device effects and restoration remain pending; the adapter
still delegates to the inherited native writer.

## File manager access boundary — 2026-11-13

Reference before this cut: `0769fb1`. `SantanderView`, `DirectoryView` and
`FileSystemHelpers` now use `EagleFileManagerAccess` for live sandbox/VFS
readiness and the four file-manager VFS operations: list, read, write bytes,
and overwrite from a local file. The adapter forwards to the same shared
`laramgr` and exposes its observation publisher, preserving the existing
readiness updates. Local sandbox file operations, path selection, failure
messages and user-triggered replace flow are unchanged. This is a boundary
around the current engine; it does not grant any new filesystem access.

An isolated recording-manager fixture verifies live readiness changes,
observation identity, exact paths, sizes and operation forwarding without
touching device files. Project membership validates 184 sources (102 Core,
48 adapters, 34 services) and rejects 411 invalid cases. The unsigned arm64e
app builds pass in Debug and Release. Physical-device VFS behavior remains
pending, and `laramgr` still supplies the live implementation behind this
adapter.

## Passcode gallery payload validation in EagleCore — 2026-11-11

Reference before this cut: `445c7c6`. The gallery's preview and package byte
checks moved into `EaglePasscodeGalleryPayload` in EagleCore. The store still
builds requests, checks the package HTTP status, maintains downloading state
and writes the verified package to Documents. The Core helper preserves the
preview's exact-200 status, 512 KiB cap, byte count, SHA-256 and UTF-8 rule,
and the package's 50 MiB cap, byte count and SHA-256 rule. It returns the same
corrupt-file error on invalid bytes; package HTTP failures still return the
same server-response error before validation.

The isolated fixture checks valid payloads, uppercase expected digests,
incorrect status, wrong sizes, bad hashes and invalid UTF-8. The existing
transport fixture runs the production store with injected network responses,
while source comparisons pin the moved checks and call sites. Catalog
validation remains covered by its own fixture. Project membership validates
183 sources (102 Core, 48 adapters, 33 services) and rejects 408 invalid
cases. The independent Core/adapter module and unsigned arm64e app builds pass
in Debug and Release. Physical-device validation remains pending.

## Passcode catalog validation in EagleCore — 2026-11-11

Reference before this cut: `6e8b227`. The JSON decode and admission rules for a
passcode gallery catalog moved from `EaglePasscodeGalleryStore` into
`EaglePasscodeGalleryCatalog` in EagleCore, beside the catalog models. The
store retains its request, HTTP status and 1 MiB response limit, then asks the
Core decoder for the repository data. Schema, duplicate ID, HTTPS, SHA-256
metadata, size, animated preview and wallpaper ID rules remain unchanged.
This is relocation of the existing validation logic, with its original
provenance retained in the catalog model source.

The isolated Core fixture accepts a valid catalog and rejects invalid schema,
duplicate IDs, malformed IDs, insecure URLs, bad digests, oversized packages
and invalid animated-preview origins. The gallery transport fixture compiles
the production store with the Core decoder and checks request, preview and
package-error flows; source comparison confirms the moved rule body and the
single store call. Project membership validates 182 sources (101 Core, 48
adapters, 33 services) and rejects 408 invalid cases. The independent
Core/adapter module and unsigned arm64e app builds pass in Debug and Release.
Physical-device validation remains pending.

## Passcode gallery models in EagleCore — 2026-11-11

Reference before this cut: `79d511f`. The catalog theme, repository data and
repository state models moved out of the gallery store into
`EagleCore/Passcode/EaglePasscodeGalleryModels.swift`. The moved model now uses
`EagleLocalization` directly for display names; the passcode repository view
also uses that Eagle API directly. Catalog decoding keys, localized-name
fallback, built-in names, URL and SHA metadata are unchanged. The original
model author is credited in the new file. `EagleLanguage.storageKey` remains
the existing `lara.interfaceLanguage` key so saved language preferences keep
working.

The gallery fixture compiles the real Core models and store, verifies Spanish
and English names, catalog and preview behavior, corrupt-preview rejection,
and failed package download cleanup. Source comparison checks the moved model
and the repository view against the reference. The full Eagle localization
suite passes preference and fallback checks. Project membership validates 181
sources (100 Core, 48 adapters, 33 services) and rejects 408 invalid cases.
The independent Core/adapter module and unsigned arm64e app builds pass in
Debug and Release. Physical-device validation remains pending.

## Passcode gallery store in EagleServices — 2026-11-11

Reference before this cut: `5c7a6f1`. The gallery manager and its catalog
models moved together from `classes/tweaks/passcode` into
`EagleServices/Passcode/EaglePasscodeGalleryStore.swift`. The renamed
`EaglePasscodeGalleryStore` is used by the passcode screen, explore/style sheet,
repository view and home preload. Original attribution is retained. The
catalog URL, model names, parsing, localization behavior, request transport,
verification rules and state updates are unchanged. This is an architectural
move of existing code, not a clean-room rewrite; the catalog model still uses
the `LaraL10n` compatibility alias.

The gallery fixture compiles and runs the relocated service, checking catalog
refresh, verified and corrupt previews, failed package download and cleanup
of the downloading state. Source comparisons verify the service and all four
consuming files differ only in the permitted transport/extraction and naming
changes. Existing passcode screen-access and package-import checks pass.
Project membership validates 180 sources (99 Core, 48 adapters, 33 services)
and rejects 408 invalid cases. The independent Core/adapter module and
unsigned arm64e app builds pass in Debug and Release. Physical-device
validation remains pending.

## Passcode gallery transport boundary — 2026-11-11

Reference before this cut: `446b9b7`. `PasscodeGalleryManager` now accepts
`EaglePasscodeGalleryTransport`, an Eagle adapter for its two request-based
catalog/preview calls and URL-based package call. The live transport forwards
to the same URLSession methods. Catalog parsing, limits, SHA-256 checks,
request cache policy, preview timeout, download state and file writes remain
in the existing manager. This removes direct network construction from that
manager without claiming the whole gallery has been independently implemented.

An injected transport fixture runs the actual manager without network access.
It checks a forced catalog refresh, verified preview HTML, rejection of a
corrupt preview, a 503 package response and download-state cleanup. Source
comparison against the reference confirms only transport construction and the
three network call sites changed. Project membership validates 179 sources
(99 Core, 48 adapters, 32 services) and rejects 405 invalid cases. The
independent Core/adapter module and unsigned arm64e app builds pass in Debug
and Release. Physical-device validation and live-server behavior remain
pending for this cut.

## Passcode package import service — 2026-11-11

Reference before this cut: `5548d0d`. `EaglePasscodePackageImporter` in
EagleServices now owns the security-scoped `.passthm` read, temporary ZIP
copy, shared archive extraction, digit image discovery and temporary cleanup.
`PasscodeView` keeps its existing background queue, display name, progress
status, error presentation and merge into selected digits. The previous
sequence and ZIP diagnostics remain unchanged. This separates package I/O
from the screen; no system file is written by the importer.

The isolated fixture imports stored and deflated packages, checks two digit
payloads, rejects invalid ZIP input and confirms temporary cleanup on both
success and failure. A source comparison confirms the screen changed only at
the package-service call. Previous target discovery, cache discovery, digit
import, write safety and recovery checks pass. Project membership validates
178 sources (99 Core, 47 adapters, 32 services) and rejects 402 invalid cases.
The independent Core module and unsigned arm64e app builds pass in Debug and
Release. Physical-device validation remains pending.

## Passcode digit target discovery in EagleCore — 2026-11-11

Reference before this cut: `c790e48`. `PasscodeView` now obtains the map of
existing digit file paths from `EaglePasscodeTargets` in EagleCore. The helper
keeps the original `FileManager.enumerator(atPath:)` traversal, PNG filter,
Telephony digit parser and path construction. If enumeration fails, the screen
still shows the same error and stops before applying. The helper returns an
empty map for an empty directory, preserving the existing per-digit missing
target handling. This does not prove read or write access to the returned
paths on a physical device.

The isolated fixture checks a missing and empty cache, nested PNG paths,
Telephony filename parsing and ignored extensions. A source comparison
confirms the screen changed only at the discovery call. Existing import,
cache discovery, write safety and recovery tests pass. Project membership
validates 177 sources (99 Core, 47 adapters, 31 services), rejecting 399
invalid cases. The independent Core module and unsigned arm64e app builds
pass in Debug and Release. Physical-device validation remains pending.

## Passcode TelephonyUI cache discovery in EagleCore — 2026-11-11

Reference before this cut: `c24e634`. `PasscodeView` now asks
`EaglePasscodeTelephonyCache` for the first existing TelephonyUI cache
directory. The Core helper preserves the version order (15 through 8),
directory-only check, path and diagnostic message. Apply and restore keep their
existing missing-directory error and subsequent file operations. A directory
path is only a discovery result; this cut does not prove readable files or
physical access on a device.

The fixture checks version priority, early exit, every missing candidate and
exact logging, then compares the screen with its reference outside the moved
code. Passcode import, screen access, write safety and recovery checks pass.
Project membership validates 176 sources (98 Core, 47 adapters, 31 services)
and rejects 399 invalid cases. The independent Core module and unsigned arm64e
app builds pass in Debug and Release. Physical-device validation remains
pending.

## Passcode imported image discovery in EagleCore — 2026-11-11

Reference before this cut: `f042650`. The image discovery loop for imported
`.passthm` packages moved from `PasscodeView` into
`EaglePasscodeImportedImages` in EagleCore. The screen still reads the
security-scoped file, extracts to its temporary directory and merges the
returned digits into its selection. The unused local ZIP header reader and
Compression-based decompressor were removed; they had no callers and the
active importer uses `EagleThemeArchiveExtractor`.

Source parity checks confirm the screen differs only by this move, the Core
scanner keeps the old loop, and the archive extractor remains equivalent to
its pre-extraction implementation. An isolated fixture checks four digits,
Telephony naming, mixed image extensions and hidden-file skipping. Passcode
access, write safety and recovery checks pass, including rollback and legacy
backup cases. Project membership validates 175 sources (97 Core, 47 adapters,
31 services) and rejects 399 invalid cases. The independent Core module and
unsigned arm64e app builds pass in Debug and Release. Physical-device
import and application remain pending.

## Shared theme archive extraction — 2026-11-11

Reference before this cut: `be93cff`. Passcode import no longer creates or
observes `IconThemeManager` just to unpack `.passthm`. The existing extraction
loop now lives in `EagleThemeArchiveExtractor` in EagleCore; the icon manager
also delegates to it. Passcode extraction diagnostics use EagleAppDiagnostics
with the existing `(zip)` prefix, while icons keep their existing log callback.
The ZIP reader, metadata filtering, path checks, per-entry best-effort error
handling, digit discovery and temporary-directory cleanup remain unchanged.
This is dependency separation, not a new archive format or a stricter import
policy: a failed individual entry is still logged and skipped as before.

`verify_theme_archive_extractor.py` executes both the reference implementation
and the new Core implementation on stored/deflated archives, metadata and
traversal entries, a CRC failure, a filesystem collision and malformed input.
It compares output bytes, thrown failures and diagnostics, and checks exact
source parity outside the two callers' extraction wiring. The fixture uses
relative directory enumeration to avoid macOS `/var` versus `/private/var`
aliases and reuses a cleaned destination so filesystem error messages are
comparable. The production ZIP stability suite passes 89 cases; passcode
screen access, write safety and ten-digit recovery checks also pass.
Project membership validates 174 sources (96 Core, 47 adapters, 31 services)
and rejects 399 invalid cases. The independent Core module and unsigned
arm64e app builds pass in Debug and Release. Physical-device import and application remain pending; this cut does
not change DarkSword or the native application path.

## Passcode direct Eagle localization — 2026-11-11

Reference before this cut: `bc70071`. The theme manager, passcode screen and
explore/style sheet now call `EagleLocalization` directly at all 63 text sites.
Inspection confirmed `LaraL10n` is already a typealias of `EagleLocalization`:
the dependency mentioned in the previous entry was a compatibility name, not
a separate Lara translation implementation. This cut removes those alias
references while keeping the exact text arguments and existing language
preference behavior.

Source comparison against the reference confirms only that identifier changed
in the three production files. The localization verifier passes its preference,
language-change, alias and resource-fallback checks. Passcode screen access,
write-safety and recovery fixtures also pass, including all ten digits and
legacy backup restoration. Unsigned arm64e iOS builds pass in Debug and
Release. Physical-device validation remains pending.

## Passcode theme service extraction — 2026-11-11

Reference before this cut: `7696d37`. The backup, apply, readback, rollback
and restore implementation moved out of `PasscodeView` into
`EaglePasscodeThemeManager` in EagleServices. The digit filename parser moved
into `EaglePasscodeDigitFilename` in EagleCore. The passcode screen and complete
styles now use the same renamed singleton. The service retains the existing
file-access adapter, backup locations, observable progress and localized
messages through `LaraL10n`; this is architectural separation, with that
localization dependency still present.

The extracted bodies and remaining screen were compared with the reference:
only names, imports and file placement changed. Existing passcode file-access,
backup-location, screen-access, write-safety and recovery checks pass, including
ten digits, partial/no-op writes, rollback failure, retained originals and
legacy backup restore. Project membership validates 173 sources (95 Core,
47 adapters, 31 services) and rejects 399 invalid cases. The independent Core
module and unsigned arm64e iOS app builds pass in Debug and Release.
Physical-device validation remains pending.

## Passcode backup locations in EagleCore — 2026-11-11

Reference before this cut: `d6e0a67`. `EaglePasscodeBackupLocations` now owns
the current `Application Support/EaglePasscode/Originals` directory, the legacy
`/var/mobile/.DO-NOT-DELETE-lara/PasscodeThemes/Originals` directory and the
per-target backup filename mapping. `PasscodeThemeManager` uses those locations
and accepts temporary roots for isolated tests. The legacy directory remains
readable so existing backups can still be restored; this cut does not migrate
or delete them. File access, backup order, readback and rollback remain as
before.

`verify_passcode_backup_locations.py` checks the exact roots and filename
mapping without touching device files. The write-safety and recovery fixtures
use disposable roots, check all ten digits and now verify a restore from the
legacy location. Existing passcode screen and file-access tests pass.
Membership validates 171 sources (94 Core, 47 adapters, 30 services) and
rejects 396 invalid cases. The independent Core module and unsigned arm64e
iOS app builds pass in Debug and Release; physical behavior remains pending.

## Passcode screen readiness and logging boundary — 2026-11-11

Reference before this cut: `3dfbaf2`. `PasscodeView`, its gallery and style
sheet now observe `EaglePasscodeScreenAccess` instead of `laramgr`. The legacy
adapter forwards live sandbox readiness, the manager's observation publisher
and existing diagnostic messages. All four screen-entry sites supply that
adapter. The established `EaglePasscodeFileAccess` still performs digit reads
and writes; backup, readback, rollback, restore confirmation and button gates
are unchanged. This screen access does not grant new filesystem or kernel
capabilities.

`verify_passcode_screen_access.py` compares the screens and four host calls
against the reference outside exact access substitutions and tests a recording
manager for readiness, observation and logging. Existing passcode access,
write-safety and recovery tests pass, including all ten digits and failure
recovery fixtures. Membership validates 170 sources (93 Core, 47 adapters,
30 services) and rejects 396 invalid cases. The independent Core module and
unsigned arm64e iOS app builds pass in Debug and Release. No physical device
was used.

## Font repository transport boundary — 2026-11-11

Reference before this cut: `6ff7296`. `EagleFontRepositoryTransport` now owns
the three existing `URLSession.shared` calls: catalog data, font download and
emoji download. `EagleFontRepositoryStore` accepts the transport and still uses
the live implementation by default. Catalog decoding, download order, local
cache paths, status messages and application calls are unchanged. This is a
replaceable network boundary, not a download reliability fix; the inherited
behavior still does not add HTTP response checks or retries.

`verify_font_repository_transport.py` compiles the real store and adapter with
a recording transport. It checks exact catalog/font/emoji URLs and empty
catalog state without network or disk writes. The repository store test checks
the three explicit transport substitutions against the reference. Settings,
font access, target and imported-library checks pass. Project membership
validates 169 sources (93 Core, 47 adapters, 29 services) and rejects 393
invalid cases. The independent Core module and unsigned arm64e iOS app builds
pass in Debug and Release. No physical-device download or apply was performed.

## Font repository settings boundary — 2026-11-11

Reference before this cut: `b229eae`. `EagleFontRepositorySettings` in EagleCore
now owns the repository preference key, default URL, ordered JSON load/save
and default-repository comparison. `EagleFontRepositoryStore` accepts settings
and a `UserDefaults` instance, while the app still uses the same `fontrepos`
key and inherited `rooootdev/larafonts` URL. `FontRepoView` reads the default
and deletion rule from its store instance. The catalog template link and
download transport have not changed.

`verify_font_repository_settings.py` compiles the Core settings with isolated
preferences and checks the current key/URL, saved order, empty/invalid data
fallback and an alternate injected catalog. The repository store test checks
the unchanged cache paths, JSON variants and download implementation boundary.
Font access, target and imported-library checks pass. Project membership
validates 168 sources (93 Core, 46 adapters, 29 services) and rejects 390
invalid cases. The independent Core module and unsigned arm64e iOS app builds
pass in Debug and Release. No network request or physical-device apply was
performed.

## Font repository store extraction — 2026-11-11

Reference before this cut: `e0a867d`. Repository models, the `fontrepos`
preference codec, catalog fetch, download state and `FontRepos`/`EmojiRepos`
cache paths now live in `EagleFontRepositoryStore` under EagleServices.
`FontPicker` keeps the same repository and apply screens, file availability
checks, download buttons and notifications. The store preserves the inherited
default `rooootdev/larafonts` URL and template link; replacing that catalog
requires a separate content and ownership decision. This extraction does not
change download retry or verification behavior.

`verify_font_repository_store.py` compares both extracted files with the
reference outside the explicit relocation and naming changes. It compiles the
real store and checks the legacy/default catalog contract, the `emoji` and
`emojis` JSON fields and exact local cache locations without network access.
Font access, target and imported-library checks pass. Project membership
validates 167 sources (92 Core, 46 adapters, 29 services) and rejects 390
invalid cases. The independent Core module and unsigned arm64e iOS app builds
pass in Debug and Release. No repository download or physical-device apply was
performed.

## Font overwrite access boundary — 2026-11-11

Reference before this cut: `affcaf8`. `FontPicker` and its repository rows now
observe `EagleFontAccess` instead of `laramgr`. The adapter forwards the existing
VFS overwrite-from-local-path operation, log messages, live readiness, manager
publisher and explicit respring request. `TweaksView` supplies the legacy
manager adapter; its existing VFS readiness gate remains. No new font engine,
kernel access or automatic respring was added.

`verify_font_access.py` checks exact screen/host parity outside those access
substitutions, then uses a recording manager to verify live readiness,
observation, target/source order, native result, logging and explicit respring.
Font destination and imported-library checks pass. Membership validates 166
sources (92 Core, 46 adapters, 28 services) and rejects 387 invalid cases.
The independent Core module compiles in Debug and Release; unsigned arm64e
iOS app builds also pass in both configurations. No device files were touched
by these checks; signing and physical effect validation remain pending.

## Imported font library in EagleCore — 2026-11-11

Reference before this cut: `d281128`. `EagleImportedFontLibrary` now owns the
existing imported-font record, `customfonts` preference format, `Documents/Custom`
storage, stale-entry filtering, file import and selective removal. `FontPicker`
retains selection, confirmation, localized errors, notifications and the
existing manager's overwrite/log/respring calls. The service rejects removal
outside `Custom`, directories and symbolic links, preserving the previous
guards. The repository catalog and its inherited default URL remain separate
from this cut.

`verify_imported_font_library.py` compiles the real service and exercises it
in disposable directories with isolated preferences: import, the prior JSON
record format, duplicate handling, stored load, stale cleanup, selective
removal, outside paths and symbolic links.
Font destination and membership checks pass (165 sources: 92 Core, 46 adapters,
27 services; 384 rejected invalid cases). The independent Core module compiles
for Debug and Release. Unsigned arm64e iOS app builds pass in Debug and Release.
No device files were changed during these tests; signing and physical behavior
remain pending.

## Font destinations in EagleCore — 2026-11-11

Reference before this cut: `546c23c`. `EagleFontTargets` now owns the exact
standard, italic, mono and emoji font destinations formerly held by
`laramgr` or `FontPicker`. The picker resolves those four paths through EagleCore.
Only the three font path constants were removed from `laramgr`; its access,
write, logging and respring operations remain as before. The screen's selection,
download, apply and removal flows are unchanged.

`verify_font_targets.py` compares the manager and picker against the reference
outside those exact substitutions, then compiles and checks all four path
values independently. Project membership validates 164 sources (91 Core, 46
adapters, 27 services) and rejects 384 invalid cases. The independent Core
module compiles in Debug and Release; the unsigned arm64e iOS app builds pass
in Debug and Release. No system font was modified by these checks; signing
and physical device behavior remain pending.

## Whitelist three-target patch orchestration — 2026-11-11

Reference before this cut: `9aaae00`. `EagleWhitelistPatch` now builds the
existing empty XML plist once and sends its bytes to the three supplied targets
in order through the existing Eagle writer. It preserves the `ok` prefix
success check, per-file failure messages, continued writes after failures and
the no-write return when plist creation fails. The screen retains sandbox
readiness, working state, user messages and post-attempt reload. VFS remains
behind the existing compatibility access adapter.

`verify_whitelist_patch.py` uses a recording writer to check exact target
order, identical empty XML bytes for all targets, mixed success/failure results,
continued attempts, the prior `ok` prefix policy and no writes on a build
failure. Writer, document and access checks pass. No MobileIdentityData file
was touched in these fixtures. Unsigned arm64e iOS Debug and Release builds
pass. DarkSword, native sources, signing and project settings are unchanged;
physical behavior remains pending.

## Whitelist direct writer and VFS fallback service — 2026-11-11

Reference before this cut: `ebd9325`. `EagleWhitelistWriter` now performs the
existing POSIX open/truncate/write sequence and asks the injected Eagle access
adapter for VFS fallback on direct failure. `WhitelistView` still creates the
empty XML plist, gates the action on sandbox readiness, iterates the same three
targets, reports each failure and reloads after the attempt. The writer's
native VFS implementation remains inherited behind `EagleWhitelistAccess`.

`verify_whitelist_writer.py` uses disposable files and a recording VFS adapter
to check truncation, zero-byte writes, open errors with VFS unavailable,
fallback failure/success, exact fallback bytes and preservation of unrelated
temporary content. The screen/access parity test verifies action messages and
readback against the prior commit. Document tests pass. Membership validates
163 sources (90 Core, 46 adapters, 27 services) and rejects 384 invalid cases.
Unsigned arm64e iOS Debug and Release builds pass. DarkSword, native sources,
signing and project settings are unchanged. No MobileIdentityData file or
physical device was written; effect validation remains pending.

## Whitelist target and read-only document service — 2026-11-11

Reference before this cut: `e4c3c91`. `EagleWhitelistDocument` now owns the
ordered three MobileIdentityData targets, capped file reads and conversion of
plist/text/binary data for display. `WhitelistView` keeps its buttons, sandbox
gate, empty-plist generation, direct write, VFS fallback, status messages and
refresh timing. Target UUIDs remain created for each view instance.

`verify_whitelist_document.py` uses temporary files to verify target order,
missing reads, exact bytes and size caps, binary-plist XML, UTF-8 text, hex
fallback and the 4096-byte display limit. The access test verifies the screen
and host against the reference outside the document extraction. Membership
validates 162 sources (90 Core, 46 adapters, 26 services) and rejects 381
invalid cases. Unsigned arm64e iOS Debug and Release builds pass. DarkSword,
native sources, signing and project settings are unchanged. No MobileIdentityData
file was read or written in these tests; physical behavior remains pending.

## Whitelist access boundary — 2026-11-11

Reference before this cut: `0c10d91`. The `WhitelistView` screen now observes
`EagleWhitelistAccess` instead of `laramgr.shared`. The access component
forwards live sandbox and VFS readiness, the existing observation publisher,
and VFS fallback overwrites through the injected manager. The screen retains
its three MobileIdentityData paths in order, direct read/write behavior,
empty-plist generation, fallback messages and status rendering. The inherited
writer remains behind the temporary compatibility adapter.

`verify_whitelist_access.py` checks exact screen and host parity outside the
access substitutions and exercises the production adapter with a recording
manager. It verifies live readiness changes, observation, exact bytes/paths,
both native results and no implicit writes. Related host parity checks pass.
Membership validates 161 sources (90 Core, 46 adapters, 25 services) and
rejects 378 invalid cases. No blacklist file or physical device was read or
written during these checks. Unsigned arm64e iOS Debug and Release builds
pass. DarkSword, native sources, signing and project settings are unchanged;
the physical result remains unverified.

## VarClean rule and path bridge replacement — 2026-11-10

Reference before this cut: `9b4604a`. `EagleVarCleanRuleSource` now loads the
bundled `VarCleanRules.json` and probes path type in Swift. It preserves the
previous missing/invalid JSON result, mutable JSON parsing, `lstat` first,
FileManager fallback, final `access(F_OK)` check, and directory/symlink flags.
`EagleVarCleanDiscovery` still owns literal/regexp matching, deduplication and
sorting; it accepts injected rules and probes for isolated checks. With no
remaining production references, `VarCleanBridge.m` and its bridging-header
declaration were removed. This removes one inherited native component from
Eagle without changing DarkSword.

The disposable discovery fixture verifies JSON loading, absent/invalid rules,
literal and regexp matches, ordering, missing files, folders, normal and
dangling symlinks, deduplication and no deletion. VarClean access/deletion
checks pass, as does project membership (160 sources, 375 rejected invalid
cases). Unsigned arm64e iOS Debug and Release builds pass. DarkSword,
signing and project settings are unchanged. No real device path was read or
modified by these checks; physical behavior remains pending.

## VarClean discovery service — 2026-11-10

Reference before this cut: `1ee1434`. VarClean's match/group models and rule
discovery moved from `VarCleanView` into `EagleVarCleanDiscovery`. The existing
rule loading and path-probe bridge, literal and regexp matching, deduplication,
directory enumeration cache and case-insensitive sorting are preserved. The
screen still owns selection, the destructive confirmation, status and refresh
timing; the separate Eagle deletion service continues to handle selected paths.
This extraction still uses inherited `VarCleanBridge` for rules and probes.

`verify_varclean_discovery.py` checks the extracted algorithm against the
reference and compiles it with a recording bridge and temporary files. It
verifies literal/regexp rules, deduplication, group/item order, missing paths,
directory and symlink flags, and no deletion. Access and deletion fixtures pass.
Project membership validates 160 sources (90 Core, 46 adapters, 24 services)
and rejects 375 invalid cases. Unsigned arm64e iOS Debug and Release builds
pass. DarkSword, native sources, signing and project settings are unchanged.
No device path was read or modified by the fixtures; physical behavior remains
pending.

## VarClean selected-path deletion service — 2026-11-10

Reference before this cut: `2caaa25`. `EagleVarCleanDeletion` now receives only
the explicitly selected paths after VarClean's existing destructive confirmation.
It preserves descending path-length order, counts already-missing paths as
completed, continues after individual removal failures, and returns the same
failure details for the screen's unchanged status text. The screen still checks
access readiness and refreshes detection after the attempt. Rule loading,
matching and selection remain in their previous implementation.

`verify_varclean_deletion.py` uses disposable nested files and recording
callbacks to verify order, missing-path counting, continued failure, exact
paths, empty selection and preservation of an unrelated file. No real device
path was removed. `verify_varclean_access.py` checks screen and host parity
outside the deletion seam. Membership validates 159 sources (90 Core, 46
adapters, 23 services) and rejects 372 invalid cases. Physical behavior and
installation remain pending. Unsigned arm64e iOS Debug and Release builds pass.
DarkSword, native sources, signing and project settings are unchanged.

## VarClean readiness boundary — 2026-11-10

Reference before this cut: `a0e191e`. `VarCleanView` now observes the injected
`EagleVarCleanAccess` instead of `laramgr.shared`. The adapter forwards the
same live sandbox readiness and observation publisher from the host's manager.
Detection, selection, destructive confirmation, deletion order, messages and
refresh remain unchanged. The screen still performs deletion with FileManager;
this is an access-state extraction only.

`verify_varclean_access.py` compares the entire screen and host to the
reference outside the two readiness substitutions and constructor change. Its
recording fixture checks readiness transitions, publisher identity, supplied
manager isolation and construction without side effects. Existing host parity
tests pass. Membership validates 158 sources (90 Core, 46 adapters, 22 services)
and rejects 369 invalid cases. No deletion or device operation was executed
by the tests. Unsigned arm64e iOS Debug and Release builds pass. DarkSword,
native sources, signing and project settings are unchanged; physical behavior
remains pending.

## Custom Overwrite access and logging boundary — 2026-11-10

Reference before this cut: `204f084`. `CustomView` now observes
`EagleCustomOverwriteAccess` rather than `laramgr`. The adapter forwards live
VFS readiness, the same observation publisher, existing log messages and the
source-path VFS overwrite operation to the injected manager. Source import,
target validation, button readiness, asynchronous execution, messages and
navigation gate retain their previous behavior. The inherited VFS writer is
still used through the compatibility adapter.

`verify_custom_overwrite_access.py` checks screen and host parity outside
the access substitutions and exercises the production adapter with a recording
manager. It verifies no implicit write, live readiness changes, observation,
logging, exact source/target paths and both native results. The local-file
fixture and related host regressions pass. Project membership validates 157
sources (90 Core, 46 adapters, 21 services) and rejects 366 invalid cases.
Unsigned arm64e iOS Debug and Release builds pass. Native/DarkSword sources,
signing and project settings are unchanged. No VFS or device operation was
executed by these fixtures. Physical behavior and installation remain pending.

## Custom Overwrite local file preparation — 2026-11-10

Reference before this cut: `56ce24b`. `EagleCustomOverwriteFiles` now owns
target-path normalization/validation, source existence checks and importing a
selected item into a uniquely named temporary copy. The view assigns its source
path/name only after a successful copy and retains the existing log messages,
VFS readiness gate, background operation and native writer. The existing path
policy and support for directory items are preserved; this is not a policy or
engine change. The view still depends on the inherited manager for readiness,
logging and target writes.

`verify_custom_overwrite_files.py` compares the view against the reference
outside these extraction points. Its temporary fixtures check original bytes,
independent repeated copies, names, copy preservation after source changes,
missing source/destination failures, directory contents, and target validation
against the previous implementation. Strict concurrency with warnings as errors
passes. Membership validates 156 sources (90 Core, 46 adapters, 20 services)
and rejects 363 invalid cases; the isolated module inventory is updated to match.
Unsigned arm64e iOS Debug and Release app builds pass. DarkSword, native sources,
signing and project settings are unchanged. No native writer or system path was
exercised, and no device installation or merge to main occurred.

## SystemColor in-memory patch preparation — 2026-11-10

Reference before this cut: `265a54f`. `EagleSystemColorPatch` now prepares the
modified CAR bytes in EagleCore. It receives the original bytes, parsed entries
and UI-selected channels, preserves count and offset checks, and returns a copy
with the existing BGRA order. Draft entries retain their previous update order
even on an invalid-offset failure; a count mismatch leaves them untouched.
The original snapshot is not modified. The screen retains readiness checks,
temporary-file creation/removal and the existing writer. Both error messages
are preserved through typed errors.

`verify_system_color_patch.py` checks every valid four-byte position in a sample,
unmodified surrounding bytes, original channels, mismatched counts, negative
and extreme offsets, short data, later-entry failure and overlapping-entry order.
Parser and access/editor parity tests pass. Membership validates 155 sources
(90 Core, 46 adapters, 19 services) and rejects 360 invalid cases. The isolated
module builds in Debug and Release with 90 Core sources and 24 benign adapters
without native-engine dependencies. The unsigned arm64e iOS app also builds
in Debug and Release. DarkSword/native sources and project/signing settings
remain unchanged. No system file or physical device operation was performed,
and no IPA was installed or branch merged to main.

## SystemColor archive parsing in EagleCore — 2026-11-10

Reference before this cut: `e44079b`. The inherited CAR parser and color record
are extracted from `SystemColor.swift` into Foundation-only
`EagleSystemColorArchive` and `EagleSystemColorEntry` in EagleCore. They have no
UI, manager or native-engine dependency. The algorithm, error codes, channel
order and name sorting are preserved; this extraction retains inherited code
and does not claim a new CAR format implementation. Editing, apply validation,
temporary-file lifecycle and native writing remain at their previous boundaries.

`verify_system_color_archive.py` checks the extracted source against the
reference and executes it against a synthetic BOMStore fixture. It verifies
name/offset/BGRA values, original-value preservation, all 150 truncated prefixes,
and all eight parser error codes. The access/editor parity test also passes.
Project membership validates 154 sources (89 Core, 46 adapters, 19 services)
and rejects 360 invalid cases. The isolated module gate's stale inventory was
updated; both Debug and Release build 89 Core sources and 24 benign adapters
without native-engine dependencies. The unsigned arm64e iOS app also builds
in Debug and Release. Native sources, signing and project settings are unchanged.
No system resource or physical device was read or modified during these checks;
no IPA installation or merge to main occurred.

## SystemColor access boundary — 2026-11-10

Reference before this cut: `3476a10`. `SystemColor` now observes
`EagleSystemColorAccess` rather than `laramgr`. The component forwards live
sandbox/VFS readiness, the same observation publisher and source-file writes
through a temporary `legacy(manager:)` adapter. The editor's CAR parsing,
offset validation, channel order, temporary-file handling and status messages
remain unchanged, as does the stricter navigation gate in Tweaks. The inherited
writer and its default VFS fallback remain in use.

`verify_system_color_access.py` checks exact editor/host parity outside the
three access substitutions and constructor change. Its fixture uses temporary
bytes and a recording manager to verify both readiness routes, publisher
identity, exact source/target paths, fallback policy, failures, successes and
no implicit writes or cleanup. Strict concurrency with warnings as errors
passes. OTA, Screen Time, Hidden Icons, Liquid Glass and MobileGestalt checks
pass; their historical host checks account for the new SystemColor constructor.
Membership validates 153 sources and rejects 360 invalid cases. Unsigned arm64e
iOS Debug and Release builds pass. DarkSword,
native sources, signing and project settings are unchanged. No physical device
operation or installation occurred; effect behavior remains unvalidated.

## Screen Time configuration access boundary — 2026-11-10

Reference before this cut: `e55684a`. `ScreenTimeView` receives Sendable
`EagleScreenTimeSettingsAccess` from the existing Tweaks host. The component
owns the two primary launchd labels and backup-existence path, and wraps the
existing disable/enable functions. The screen retains its four selections,
background execution, generation checks, cached preferences and readback after
success or failure. Constructing the component performs no action. Native
implementations remain inherited; this is an access boundary extraction.

`verify_screen_time_settings_access.py` compares the screen and host against
the reference outside the documented substitutions. Its production-access
fixture uses recording stubs to check the exact labels and backup path, all 16
selection combinations in the existing argument order, unavailable/partial
configuration, every backup state, both operation results and no implicit
writes. Strict concurrency checking with warnings as errors passes. OTA,
Hidden Icons, Liquid Glass and MobileGestalt checks pass after their historical
host comparisons account for the Screen Time constructor. Membership validates
152 sources and rejects 357 invalid cases. Unsigned arm64e iOS Debug and Release
builds pass. DarkSword/native sources, signing and project settings are unchanged.
No device action, installation, physical validation or merge to main occurred.

## OTA configuration access boundary — 2026-11-10

Reference before this cut: `e5aa4ac`. `OTAView` now receives the Sendable
`EagleOTASettingsAccess` from its Tweaks host. The access component owns the
four existing daemon labels and wraps the existing configuration reader and
native apply function. Construction performs no operation. Background queue,
generation checks, cached state, UI messages and readback after either success
or failure remain in the existing view flow. The inherited native function is
still used; this extraction does not replace that implementation.

`verify_ota_settings_access.py` checks screen/host parity against the reference
and compiles the production access with recording stubs. It verifies no implicit
action, exact read labels, unavailable and partial results, true/false action
forwarding, failure propagation and independent injection. Strict concurrency
checking with warnings as errors passes. Historical MobileGestalt, Liquid Glass
and Hidden Icons host checks now account for the independently verified OTA and
Screen Time constructor changes and pass. Project membership includes 151
sources and rejects 354 invalid cases. Unsigned arm64e iOS Debug and Release
builds pass. DarkSword/native sources are unchanged. No device action, IPA
installation, physical behavior validation or merge to main occurred.

## OTA and Screen Time unused manager injection — 2026-11-10

Reference before this cut: `ab06092`. `OTAView` and `ScreenTimeView` no longer
receive or observe `laramgr`; neither screen used that parameter. Their Tweaks
navigation still keeps the inherited DarkSword readiness gate. Exact source
comparison against the reference confirms only the two unused properties and
their constructor arguments changed. Debug and Release unsigned arm64e iOS
builds pass. The existing launchd reader and native apply calls are unchanged;
no device action, installation or effect validation occurred.

## Hidden Icons targets and operation boundary — 2026-11-10

Reference before this cut: `441e208`. `EagleHiddenIconsAccess` now owns the
GlobalPreferences path, `SBIconVisibility` key, and the existing ordered
FrontBoard database paths. The screen asks for the visibility preference or an
explicit database rebuild without importing the MobileGestalt screen's
`fileloc` enum or enumerating native file paths. The destructive confirmation,
readiness gate, status text, force-write and VFS fallback policies remain the
same. The compatibility adapter still forwards native writes to the injected
`laramgr`; this is a feature boundary, not a new access engine.

`scripts/verify_hidden_icons_access.py` checks screen and host parity outside
the target substitutions. Its temporary-file fixture verifies the live target
constants, preference preservation, no automatic database write, the three
explicit writes in their original order, and failure forwarding. The plist
service, MobileGestalt and Liquid Glass boundary tests pass; project membership
remains 150 sources and rejects 351 invalid cases. Unsigned arm64e iOS Debug
and Release builds pass. No physical device, database rebuild, installation or
effect validation was performed in this cut.

Device follow-up on 2026-11-10: the user tested the experimental IPA and reported
fast Prepare, intermittent package errors/slower applying and freezes with
Island themes/Aura Studio Island. The confirmed false restore-failure gate is
corrected in both galleries; native freezing and download causes remain open.
See [device feedback and verification](eagle-device-feedback-20261110.md).

## MobileGestalt access boundary — 2026-11-10

Reference before this cut: `e81f1b3`. The user requested continuing independence
and leaving the separately recorded device issues for later investigation.

`GestaltView` now receives `EagleMobileGestaltAccess` instead of `laramgr`.
The service owns cache-write policy and ancillary preference access. Preference
parsing/editing uses the existing Eagle property-list service directly. The
temporary `legacy(manager:)` composition bridge retains the supplied manager
only for native writing and explicit respring; it does not substitute a global
manager or trigger any operation during construction.

The MobileGestalt write still disables VFS fallback; ancillary preference writes
retain it. The navigation readiness gate, warnings, preference keys, backups,
draft restoration, validation, native helpers and user-confirmed respring remain
unchanged. No GestaltX code, new access engine or on-device operation is added.
This is partial independence: document/file/export logic and native cache-field
helpers still need extraction, and the bridge still uses the inherited writer.

`scripts/verify_mobilegestalt_access.py` checks exact screen/host parity outside
the counted substitutions and compiles the production service with the real
Eagle plist service, temporary files and a recording manager. It verifies path/
data forwarding, both fallback policies, preference preservation/removal/force,
failure results and explicit-only respring with complete concurrency checking
and warnings treated as errors. Project membership now contains 141 sources
(88 Core, 46 adapters, 7 services) and rejects 324 invalid cases.

Unsigned arm64e iOS Debug and Release application builds pass, as do the
independent Core/benign-adapter builds in both configurations. Property-list
preservation, localization and the 56 Gallery restore-result regressions pass.
Known native transport concurrency warnings remain. No device validation,
installation, replacement IPA or claim that the reported freezes are fixed is
part of this cut.

## MobileGestalt document and original snapshot — 2026-11-10

Reference before this cut: `2562e30`. `EagleMobileGestaltDocumentStore` now
owns the mutable plist reader, first `SavedGestalt.plist` snapshot and read-only
restoration draft. The screen still chooses the existing path, validates the
draft before displaying it, and requires the same user action before any write
or respring. The compatibility `loadMutablePlistDictionary` entry point delegates
to the store so Liquid Glass continues using the same mutable read semantics.
An existing original snapshot is never overwritten, even when corrupt.

`scripts/verify_mobilegestalt_document_store.py` uses temporary binary plists
to verify first-copy exact bytes, mutable nested values, preservation across
later source changes, no write on draft restore, and missing/corrupt snapshot
handling. The access-boundary test continues comparing all unchanged view and
host logic with the previous commit while allowing only the documented document
read/snapshot seams. Project membership is 142 sources (88 Core, 46 adapters,
8 app services); 327 invalid membership/filesystem cases are rejected.
Unsigned arm64e iOS Debug and Release app builds pass. The independent Core and
benign-adapter module passes in both configurations, as do plist preservation
and Gallery restore-result checks.

This cut does not change the inherited native writer, cache-field editing,
`verifyPlist` warnings, `GestaltFileView` export, signing or DarkSword. Direct
device effect validation and the earlier Island/Dock crash investigation remain
separate pending work.

## MobileGestalt artwork draft — 2026-11-10

Reference before this cut: `b4584b2`. The document store now owns the existing
mutable `CacheExtra` draft changes for product type, artwork subtype and
optional device name, including the same nonempty `CacheExtra` guard. The screen
still calls `verifyPlist` and the existing Eagle access service to perform a
write; its notifications, respring confirmation and restore handling are
unchanged. The original behavior does not create a missing artwork dictionary;
that case is preserved and covered in the test rather than changed during the
architecture extraction.

The document-store test covers field combinations, unrelated top-level and
nested values, empty product type, missing/empty `CacheExtra` and absence of
device writes during draft preparation. The access test checks the unchanged
screen, write and notification flow against the pre-extraction reference.
This is still not a new MobileGestalt engine or evidence of physical effects.
Unsigned arm64e iOS Debug and Release app builds pass; plist and Gallery
restore-result checks pass. No installation or physical MobileGestalt mutation
was performed for this cut.

## MobileGestalt file export — 2026-11-10

Reference before this cut: `fbfd90f`. The existing Gestalt file screen now
receives its parent's `EagleMobileGestaltDocumentStore`. The store owns current
plist loading, the URL for sharing the saved original, a byte-for-byte export
of the filesystem plist, and binary serialization of the in-memory draft.
The view retains the same buttons, temporary filename, share sheet and error
messages. Export methods never call the native writer or respring.

The document-store test checks stale temporary-file replacement, exact source
bytes for filesystem export, edited draft values and binary format for current
export, unchanged source and saved files, and failed export from a missing
source. The access parity test still verifies the apply/restore flow against
the original screen. Project membership, plist-preservation and Gallery
restore-result checks pass; unsigned arm64e iOS Debug and Release app builds
pass. Physical share-sheet behavior remains untested, and no device write or
installation was performed for this cut.

## Liquid Glass access boundary — 2026-11-10

Reference before this cut: `4021d0b`. `LiquidGlassView` now receives
`EagleLiquidGlassAccess` from its existing Tweaks host. The temporary legacy
adapter observes the supplied manager's sandbox/VFS readiness and forwards
Global Preferences writes with the same VFS fallback policy. Construction has
no native operation. The screen retains its saved backup, plist validation,
preference toggles, alerts and restore confirmation exactly as before.

`scripts/verify_liquid_glass_access.py` compares the full screen and host to
the reference outside the counted access substitutions. Its recording-manager
test checks live readiness, supplied-manager isolation, byte/path forwarding,
failure propagation and VFS fallback. The inherited native writer is still
used by this adapter; no new Liquid Glass engine or physical-effect claim is
made. Document and backup logic remain in the view for a later cut.
Unsigned arm64e iOS Debug and Release app builds pass. Project membership
(143 sources), property-list, MobileGestalt and Gallery restore-result checks
also pass. No device installation or physical Liquid Glass operation was made.

## Liquid Glass document snapshot — 2026-11-10

Reference before this cut: `b8df521`. `EagleLiquidGlassDocumentStore` now owns
the initial `SavedGlobalPrefs.plist` copy, its existing 0644 permission update,
mutable current-plist read and restoration draft read. The view still checks
access before apply/restore, validates the plist, forwards the write through
`EagleLiquidGlassAccess` and changes its displayed draft only after a successful
restore. Its messages and preference bindings are unchanged.

The temporary-file test checks exact first-copy bytes, preserved original on
later loads, saved permissions, draft independence, and corrupt/missing saved
file behavior. The access test checks unchanged readiness, apply and restore
flow outside the documented document seams. This is a source extraction, not a
new access method or physical Liquid Glass validation.
Unsigned arm64e iOS Debug and Release app builds pass, as do the access,
document, plist-preservation and 144-source membership checks. No device
installation or preference write was performed for this cut.

## Liquid Glass Boolean draft edits — 2026-11-10

Reference before this cut: `4bd3e48`. `EagleLiquidGlassDocumentStore` now owns
the existing Boolean read and draft-edit rule for every Liquid Glass toggle.
Enabling writes the configured value; disabling removes that key. The
`SolariumAllowHDR` inverted default and value are preserved. The view still
invalidates its SwiftUI binding on each change and uses the same validation,
write, backup and restore flow.

The document-store test covers ordinary and inverted values, missing-key
defaults, removal and preservation of unrelated values. The access parity
test confirms the rest of the view and host are unchanged outside documented
seams. No preference write occurs during draft editing.
Unsigned arm64e iOS Debug and Release app builds pass, as do the 144-source
membership and property-list preservation checks. No installation or physical
Liquid Glass effect was tested for this cut.

## Shared plist pre-write validation — 2026-11-10

Reference before this cut: `d690dc2`. The pre-write plist checks used by
MobileGestalt and Liquid Glass now live in `EaglePropertyListService`. They
reject a zero-byte target before serialization, validate a binary-compatible
source, serialize to binary, reject empty output and parse the result again.
The service prepares bytes only. The existing `verifyPlist` entry point in the
MobileGestalt source remains as a presentation wrapper: it shows the same
alert title/body and throws the same message for each of its four named
rejections. Other Foundation errors still pass through unchanged.

The property-list service test checks successful binary output without file
writes, a missing destination, zero-byte precedence over an invalid source,
invalid input, all four alert/error texts and unchanged target bytes on
rejection. MobileGestalt screen parity and both feature document/access tests
pass. This extraction does not change the native writer or prove device
effects.
Unsigned arm64e iOS Debug and Release app builds pass, as do the 144-source
membership and 56-case Gallery restore-result checks. No device installation
or physical preference write was performed for this cut.

## Wallet card discovery — 2026-11-10

Reference before this cut: `1158fe5`. The read-only directory traversal for
Wallet card backgrounds now lives in `EagleWalletCardDiscovery`, with
`EagleWalletCard` as its result model. `CardView` still performs the same
background refresh and retains its readiness gates, preview, editing, backup,
restore and user-confirmed respring. The scanner preserves root priority,
direct/nested bundle handling, supported background filename priority,
`/var` aliases and the fallback search under Passes.

`scripts/verify_wallet_card_discovery.py` compares the Card view against the
reference outside this extraction and exercises the production scanner with
temporary empty, direct, nested and fallback folders. It checks result paths,
filename priority, aliases and unchanged file bytes. The service has no write
operation. Native card access and on-device discovery remain unvalidated for
this cut.
Unsigned arm64e iOS Debug and Release app builds pass. Project membership
includes 145 approved sources and rejects 336 invalid cases. No Wallet data
was modified or device installation performed.

## Wallet card file access — 2026-11-10

Reference before this cut: `024d517`. Card preview VFS reads and the local-first
card/pass.json read and write paths now use `EagleWalletCardFileAccess`. The
temporary legacy adapter captures the supplied manager for VFS readiness,
read and write operations. The service retains local mapped reads and their
size limit, atomic local writes, the existing log line and VFS fallback only
after a local failure. It performs no operation during construction.

`CardView` still owns image conversion, original backups, cache invalidation,
restore decisions, readiness observation and explicit respring confirmation.
Its source is compared against the reference outside the counted file-access
substitutions. The focused test checks local and VFS paths, size forwarding,
result propagation, no fallback on local success and manager isolation using
temporary files and a recording fake. This is a partial access boundary; the
view still observes `laramgr` for readiness and user-triggered respring.
Unsigned arm64e iOS Debug and Release app builds pass. The discovery and file
access tests pass; project membership includes 146 approved sources and
rejects 339 invalid cases. No device installation or Wallet mutation was
performed for this cut.

## Wallet observation and restart boundary — 2026-11-10

Reference before this cut: `006930a`. `CardView` now observes
`EagleWalletCardAccess` instead of `laramgr`. The Eagle object exposes the same
live sandbox-readiness value, forwards the manager's existing change publisher,
owns the Wallet file adapter and provides an explicit respring action. Its
legacy composition uses the same shared manager instance as the old view and
does no read, write or restart during construction. The view's disabled states,
refresh trigger, backup/restore logic and respring confirmation are unchanged.

`scripts/verify_wallet_card_observation.py` compares the full view to the
previous commit outside the counted substitutions. A recording manager checks
publisher identity, live readiness changes, supplied-manager file access and
explicit-only respring. Wallet's discovery and file-access tests continue to
pass. This removes `laramgr` from the Wallet view, while the temporary Eagle
adapter still uses the inherited native operations.
Unsigned arm64e iOS Debug and Release app builds pass. The three Wallet tests
pass; project membership includes 147 approved sources and rejects 342 invalid
cases. No device installation or Wallet mutation was performed for this cut.

## Wallet pass.json draft — 2026-11-10

Reference before this cut: `0e54808`. `EagleWalletPassDocument` now owns the
pure `pass.json` dictionary decode, suffix read and edited JSON preparation.
It trims the same surrounding whitespace, removes only an empty suffix and
serializes with the existing pretty-print and sorted-key options. The view
still reads through its Eagle file adapter, attempts the original backup
before preparing an edit, writes only after preparation and keeps the same
alerts, cache invalidation and restore logic.

`scripts/verify_wallet_pass_document.py` checks valid and invalid JSON,
string suffix rules, unrelated nested fields, format, empty-key removal and
the view's backup/write ordering. The earlier Wallet discovery, file-access
and observation tests also pass with the documented source seam. This is an
in-memory edit extraction; no Wallet file is modified by the new service.
Unsigned arm64e iOS Debug and Release app builds pass. Project membership
includes 148 approved sources and rejects 345 invalid cases. No device
installation or physical Wallet edit was performed for this cut.

## Wallet first-copy backup service — 2026-11-10

Reference before this cut: `ccc70c4`. Artwork and `pass.json` backups now use
`EagleWalletCardBackupService` for the existing first-copy rule. The view still
chooses each source, backup path and size limit (16 MiB for artwork, 512 KiB
for JSON), and attempts the backup at the same point before editing. The
service checks for an existing backup, reads through Eagle's local-first file
adapter and attempts one write without replacing a prior copy.

`scripts/verify_wallet_card_backup_service.py` checks byte preservation,
non-overwrite, missing source, VFS fallback, both view call sites and unchanged
apply/restore flow. Earlier Wallet tests still pass. The historical behavior
ignores a failed backup write and may proceed with an edit; this extraction
preserves that behavior for review as a separate safety fix. No device Wallet
operation was performed.
Unsigned arm64e iOS Debug and Release app builds pass. The five Wallet tests
pass; project membership includes 149 approved sources and rejects 348 invalid
cases. No installation or physical Wallet backup was performed.

## Wallet backup safety gate — 2026-11-10

Reference before this cut: `e4b535e`. The backup service now reports
`existing`, `created` or `failed`. A missing/unreadable original or a failed
local and VFS backup write reports failure. Artwork and `pass.json` edits now
stop before writing their targets when this happens, show a localized error,
and do not offer respring. An existing backup and a successful backup retain
their earlier path. Restore actions and cache invalidation are unchanged.

`scripts/verify_wallet_card_backup_service.py` exercises all three outcomes,
including VFS success and failure, and checks that the view's failure guards
return before edit preparation and target writes. The older Wallet source
parity checks allow only this documented safety gate. The service still
accepts an existing backup based on file existence and does not verify VFS
readback; those limits remain for physical-device validation. No device Wallet
operation was performed.
Unsigned arm64e iOS Debug and Release app builds pass, as do the five Wallet
tests and the 149-source membership check. No installation or physical card
edit was performed for this cut.

## Hidden Icons access boundary — 2026-11-10

Reference before this cut: `3ce1850`. `ShowHiddenIconsView` now observes
`EagleHiddenIconsAccess` instead of `laramgr`. The adapter forwards the
supplied manager's change publisher and live sandbox/VFS readiness. Preference
reads and edits use the existing Eagle plist service with the same forced
creation and VFS fallback policy. Each Application State DB empty write also
crosses the adapter. The view keeps its three exact paths, explicit destructive
confirmation, per-file failure reporting and reboot guidance. No database
write occurs during adapter construction or preference refresh.

`scripts/verify_hidden_icons_access.py` checks full screen/host parity outside
the counted substitutions and runs the production adapter with a fake writer
and temporary plist. It verifies readiness, preference preservation/removal,
zero-byte DB payloads, fallback, failure forwarding and explicit-only DB
calls. The test never clears a real SpringBoard database. This is a temporary
access boundary over the inherited writer, not physical effect validation.
Unsigned arm64e iOS Debug and Release app builds pass. Hidden Icons, plist,
MobileGestalt, Liquid Glass and 150-source membership checks pass. No device
installation or SpringBoard database operation was performed.

## Review point

The reference before this work is `bda9558` (shared source baseline
`f7b5ef5`). The app and engine worktrees remain separate. This integration
branch combines their reviewed commits and has not been merged into main.
The ordinary-session setup cut starts from engine reference `d19ebaa` and
integration reference `545c5f6`; both remain in history.
The fresh-session cut starts from engine reference `2d1d90e` and integration
reference `7a37970`, also retained in history.
The subsequent exclusive-operation cut starts from engine `9c77619` and
integration `56d9f1f` after verification of the fresh-session cut.
The safety-lock cut starts from engine `81262d4` and integration `f4e5241`.
The background-lifecycle cut starts from engine `3ef58b6` and integration
`999f012`, after the safety-lock verification checkpoint.
The admitted-Prepare execution cut starts from engine `4a6aacc` and integration
`b8527d4`, preserving the background-lifecycle checkpoint.
The VFS/sandbox stage cut starts from engine `bb266de` and integration
`34ea78a`, after verifying admitted Prepare execution.
The Prepare start cut starts from engine `6da35ec` and integration `bef0447`.
The diagnostic batching cut starts from engine `939ba96` and integration
`e7e32b6`, after the admission/setup verification checkpoint.

## Completed source boundaries

- `.tendies` archive validation, descriptor discovery, provider identifiers
  and identity preparation now live in `EagleCore/Wallpapers`. The gallery
  coordinator still checks PosterBoard access and installs through
  `EaglePosterBoardAccess`, preserving its selective rollback.
- The bundled and remote wallpaper catalogs now accept a declared iOS 27
  minimum. `EagleFeatureProfile` owns the app feature names and availability
  paths without changing the capability requirements or stored keys. The app
  entry and customize home view are named `EagleApp` and `EagleHomeView`.
- DarkSword native entry, primitive verification and stage callbacks live in
  `EagleDarkSwordPrepareEngine`. `EaglePrepareEngineRegistry` resolves the
  selected full-Prepare route, rejects unknown engines and rejects
  kernel-stage-only routes. Eagle coordinators now own admission, attempt
  creation, displayed-state reset, execution and its preceding RemoteCall
  teardown; the legacy manager publishes the state used by existing screens.
- VFS initialization, sandbox opening, directory and file reads, VFS writes,
  sandbox file writes, token calls and kernel primitive calls now cross Eagle
  access ports. `laramgr` retains the existing stage gates and user-facing
  method names as compatibility facades.
- The crash-resilient Prepare journal was moved without format changes into
  `EagleCore/Access`.
- Plist preparation and the optional Pocket Poster hash helper now live in
  Eagle services; their existing writer and device-container behavior remain.
- Passcode backup, verification and rollback now use an Eagle file-access
  service. The feature no longer reads or writes through `laramgr` directly.
- RemoteCall process/PID validation, native session creation, daemon wake and
  destruction and symbol invocation live in Eagle adapters. Admission
  decisions live in `EagleCore`; an Eagle session store owns the live object,
  generations, exclusive-call state and daemon queue. `RemoteView` now uses
  the adapter for custom target resolution, session creation, invocation and
  teardown instead of handling dlsym, raw pointers or RemoteCall argument
  buffers itself. Its basic
  SpringBoard controls also use `EagleRemoteSpringBoardEffects` instead of
  calling nine C bridge functions from the view. Marketplace daemon operations
  use their own adapter and preserve the existing progress callbacks. The
  YouTube operation and the disabled experimental overlay no longer call their
  native bridges from `RemoteView`.
- `EagleRemoteCallDaemonCoordinator` handles admission, FIFO startup and
  completion of daemon sessions. The worker calls each request's completion
  before the coordinator starts the next request. `laramgr` keeps the published
  app state and the facade used by Marketplace.
- `EagleRemoteCallTeardownCoordinator` detaches the managed SpringBoard session
  and tears it down on a worker. A current failure retains the session and
  invokes the app's safety lock. A stale result completes the callback while
  leaving the newer generation's state intact. Background cleanup still
  enters through `laramgr.rcdestroy`.
- `EagleRemoteCallSetupCoordinator` owns ordinary admission, valid-session
  reuse, stale/incomplete-session cleanup and initialization. `laramgr.rcinit`
  supplies the app-active check and remains the existing caller facade.
  Cleanup must finish before initialization; admission is checked again after
  cleanup. A failed cleanup retains the original session and safety-locks
  retries. Late results preserve the newer generation's state. If the host
  disappears during initialization, the candidate is cleaned up and the
  completion reports failure.
- `EagleRemoteCallFreshSessionCoordinator` now owns Aura's fresh-session
  admission, preparation token, serialized teardown/creation, deadline and
  candidate validation. `laramgr.prepareFreshRemoteCall` retains its caller
  signature and main-thread dispatch. The existing minimum four-second
  deadline, twelve-second default and late-candidate cleanup remain. Cleanup
  failure and timeout now publish the safety lock before invoking completion,
  so a callback cannot synchronously start another attempt. A regression test
  reproduced the prior unlocked callback before this ordering was fixed.
- `EagleRemoteCallExclusiveCoordinator` owns the reservation of a verified
  session for an operation and release by its matching completion label.
  Session identity is checked before native health/PID reads, preserving
  protection against a resumed caller using a replaced object. Background,
  safety-lock, readiness and competing-operation gates remain; late or
  duplicate completion cannot unlock another operation. The existing manager
  methods remain caller-compatible facades.
- `EagleRemoteCallSafetyState` owns the lock and its reason with no reset
  operation. `EagleRemoteCallSafetyCoordinator` invalidates preparation and
  publishes the lock before marking work idle, retaining the session and any
  in-flight exclusive-call reservation. The manager exposes the same read-only
  safety properties from one published snapshot; no call sites use their old
  projected publishers. The lifecycle test verifies that Combine observers
  still receive changes, repeated failures remain locked and an empty reason
  cannot unlock the session.
- `EagleRemoteCallBackgroundCoordinator` owns foreground/background state,
  deferred cleanup and the current OS time reservation. UIKit registration
  and release live in `EagleRemoteBackgroundTasks`. The manager forwards scene
  events and its existing work-state notifications. Expiration locks active
  work without destroying it; foreground return cancels pending cleanup.
  Each reservation has its own generation, so a callback from an ended
  reservation cannot lock or end its successor. The simulated regression
  reproduced that stale-callback failure before adding the generation guard.
- `EaglePrepareRunCoordinator` owns the worker for an already-admitted attempt:
  old-session cleanup, engine entry, primitive verification and result/journal
  publication. The start coordinator selects the engine, creates the attempt,
  resets displayed state and wires diagnostic callbacks. Cleanup failure
  retains the old session and locks retry before returning failure. Every
  journal event uses the captured attempt ID, including completion, so a later
  manager value cannot redirect the result to another attempt.
- `EaglePrepareSubsystemCoordinator` owns VFS/sandbox stage admission,
  diagnostic callbacks, worker dispatch, readiness verification and completion.
  The manager retains the existing `vfsinit`/`sbxescape` facades. The existing
  engine methods and stage gates are unchanged. Sandbox completion uses the
  attempt ID captured when the stage began, rather than a later manager value.
- `EaglePrepareStartCoordinator` owns existing busy/safety admission, device
  context normalization, route/registry selection, subsystem reset, session
  detachment, journal policy and initial attempt state. Rejected requests
  preserve prior state, session ownership and the existing attempt. The private
  lab does not replace its journal with the public latest-attempt record, and
  an unavailable public journal preserves the previous execution behavior.
- `EaglePrepareDiagnosticBuffer` owns the locked pending-message/progress
  state, one scheduled delivery and the existing 50 ms interval, 400-line cap
  and 8,192-character line limit. The manager's native callback receivers are
  explicitly nonisolated and enqueue only into this buffer; history, logger
  and displayed progress are updated by its MainActor delivery. Mutable buffer
  state is protected by its lock and delivery occurs outside the lock. Its
  Sendable conformance does not cover native objects or engine state.

## Proof boundary

The unsigned arm64e iOS Debug builds and focused source tests verify project
membership, compatibility gates, cleanup ordering, callbacks, VFS stage
outcomes, file writing, token string ownership, plist preservation, Pocket
Poster hashes, RemoteCall validation, native call arguments and localization.
The combined unsigned Debug and Release arm64e builds passed at source commit
`e86b999`; unsigned Debug and Release arm64e builds and the focused RemoteCall
adapter test passed again for the `RemoteView` transport cut at `1a34d9e`.
Debug and Release also passed for the SpringBoard effect adapter cut at
`5df63a5`, together with its argument/result-forwarding test. Both builds and
the callback-forwarding test passed for the Marketplace cut at `1d6830e`. The
opaque target-resolution cut at `ea57212` passed its focused test plus Debug
and Release builds. The final `RemoteView` native-effect cut at `9f0e7d6`
passed its application, SpringBoard, Marketplace and transport tests plus
Debug and Release builds. The daemon coordinator at `cc844c2` passed
unsigned Debug and Release arm64e builds. Its fake-transport test exercises
daemon admission, worker callbacks, FIFO ordering and continued processing
after a failed initialization. The teardown coordinator at `f6113d5` passed
unsigned Debug and Release arm64e builds. The background lifecycle test uses
simulated transport to verify a failed teardown and a stale completion.
The ordinary-session coordinator at `b309998` also passed unsigned Debug and
Release arm64e builds. Its production facade, session getter, validator and
coordinator are exercised by `scripts/verify_remote_call_setup_coordinator.py`
against a simulated transport. The checks cover admission, valid reuse,
incomplete/unhealthy/wrong-target repair, failed-cleanup retry locking,
foreground rechecks, invalid and failed initialization, and late/ownerless
completion. Background lifecycle and Prepare cleanup checks also passed.
The existing native `RemoteCall` non-Sendable capture warnings remain in the
extracted worker closures; this cut does not claim Swift 6 concurrency safety.
The separate engine-free module gate passed Debug and Release with 86 Core
sources and 24 benign adapters. That cut's project-membership test rejected
297 invalid cases. Prepare matrices, kernel pointer guards and localization
were rerun successfully after this cut.
The fresh-session cut at `81aa337` passed unsigned Debug and Release arm64e
builds. Native `RemoteCall` capture warnings remain in its worker closures.
The fresh-session tests run the production facade, admission, validator,
quarantine method and coordinator with a simulated transport. They cover
admission rejection, replacement with/without an existing session, cleanup
failure, invalid candidates, native error/fallback text, external generation
changes and both real four-second minimum-deadline paths. A callback retries
synchronously after cleanup failure, invalid-candidate failure and timeout;
the safety lock rejects every retry. Completed preparations ignore their later
deadline. Run `python3 scripts/verify_remote_call_fresh_session.py` to reproduce
these checks without device access.
The Aura step-flow gate also passed its 108 entry cases, 265 clock/result
journeys and 12 mutation rejections. Background lifecycle, Prepare cleanup,
Prepare matrices (50/50), kernel pointer guards and localization passed again.
The updated membership test rejects 300 invalid cases; the engine-free module
still builds in Debug and Release with 86 Core sources and 24 benign adapters.
The exclusive-operation cut at `ba5e079` passed unsigned Debug and Release
arm64e builds. For this cut, `scripts/verify_remote_operation_ownership.py`
now compiles the production facades, admission model, session store, validator
and coordinator together. Its old harness still referred to pre-store manager
fields; it now checks the actual shared state. It verifies rejection before
reading a replaced/destroyed object, 100 late-completion sequences, admission
gates, missing sessions, active reservations and unhealthy/timed-out sessions.
Fresh-session and background lifecycle regressions passed again, along with
ordinary/daemon setup, Prepare matrices, pointer guards and localization.
Project membership now rejects 303 invalid cases, and the engine-free module
gate still passes Debug and Release.
The safety-lock cut at `428d6a1` passed unsigned Debug and Release arm64e
builds, lifecycle/Combine notification checks, real fresh-session deadline
checks and Prepare cleanup tests. The module without the native engine passed
Debug and Release with 87 Core sources and 24 benign adapters. Membership
rejected 306 invalid cases. Prepare matrices, pointer guards and localization
also passed. Native transport concurrency warnings remain outside this cut.
The final background-lifecycle source at `e0383f7` passed unsigned Debug and
Release arm64e builds. The extracted UIKit callback adds no sendability warning
after matching the SDK contract; existing native transport warnings remain.
The background lifecycle test compiles the real coordinator and UIKit wrapper
against a simulated OS API (only the UIKit import is replaced). It covers
failed registration, repeated/old expiration, every active-work expiration
gate, foreground return, deferred cleanup, failed teardown and late preparation.
Its fake callback uses UIKit's MainActor/Sendable contract, and the harness
compiles with warnings treated as errors. The UIKit wrapper also passed a
separate arm64e iOS SDK typecheck with warnings treated as errors. Run
`python3 scripts/verify_background_lifecycle.py` to reproduce the lifecycle
and safety-notification checks without touching a device.
The module without the native engine still passes Debug and Release with 87
Core sources and 24 benign adapters; project membership rejects 312 invalid
cases. Fresh/exclusive-session, Prepare cleanup, ordinary/daemon setup,
compatibility matrices, pointer guards and localization checks passed.
The Prepare execution cut at `0d0387c` passed unsigned Debug and Release
arm64e builds. The existing native-session Sendable capture warning remains.
The Prepare execution harness compiles the production manager facade,
coordinator, registry and engine adapter against simulated native functions.
It checks cleanup before entry, concurrent-attempt rejection, native return
and readiness verification, worker/main-thread boundaries, one completion and
attempt-ID ownership. Unknown and kernel-stage-only routes remain rejected.
Membership rejects 315 invalid cases; the engine-free module still passes
Debug and Release with 87 Core sources and 24 benign adapters. Prepare
matrices, pointer guards, localization and background lifecycle checks pass.
The VFS/sandbox cut at `cd28eab` passed unsigned Debug and Release arm64e
builds. The expanded Prepare harness passes 15 scenarios. VFS and sandbox work are
suspended independently to verify duplicate-stage rejection; missing primitive
readiness or compatibility data rejects both stages before native calls or
journal changes. Callbacks complete once on the main thread, progress reaches
the existing final value, and sandbox completion retains its captured attempt
ID. Run `python3 scripts/verify_prepare_cleanup.py` to reproduce these checks
with simulated native functions. The background, fresh-session and exclusive
ownership checks also pass. Project membership rejects 318 invalid cases;
the engine-free module passes Debug and Release with the same 87 Core sources
and 24 benign adapters. Compatibility, pointer-guard and localization gates
were rerun successfully after the stage extraction.
The Prepare start cut at `3c50280` passed unsigned Debug and Release arm64e
builds. The expanded Prepare harness passes 28 scenarios, including six busy/safety
admission cases, unavailable routes, reset of existing state, build trimming
and nil/empty build fallback, private-lab journal ownership and unavailable
journal handling. The lab-journal case isolates that policy with simulated
route selection; it is not evidence of native lab compatibility. Membership
rejects 321 invalid cases, and the engine-free module passes Debug and Release
with 87 Core sources and 24 benign adapters.
The final diagnostic batching source at `2cb99f6` passed unsigned Debug and
Release arm64e builds. The engine-free module passes both configurations with
88 Core sources and 24 benign adapters. Membership rejects 321 invalid cases;
Prepare's 28 scenarios, background lifecycle, compatibility matrices, pointer
guards and localization also pass. Native transport warnings remain.
The diagnostic-buffer harness passes with strict concurrency and warnings as
errors, covering Unicode truncation, latest progress, eight concurrent
producers, reentrant delivery, owner release and the actual manager callbacks.
The history gate now checks exact history bindings and consumption rather than
freezing unrelated manager code to its old public commit. On the integration
branch it passes the nine public-reference scenarios and 334 ordered events,
plus shared/private histories, observer order, queue timing, limits and direct
icon/ZIP writes. Its full Gallery check requires the app-side changes present
in integration; the engine-only checkout lacks those unrelated visual changes.
Run `python3 scripts/verify_prepare_diagnostic_buffer.py` and
`python3 scripts/verify_eagle_log_history.py` from integration to reproduce.
The project-membership gate covers 140
approved sources. Prepare matrices (50/50),
kernel pointer guards, RemoteCall session-store tests and Passcode
apply/rollback/restore tests also passed.
These checks do not prove signed installation or behavior on a physical device.

The previously inspected paired iPhone 16 Pro on iOS 18.6.2 (22G100) had Eagle
1.0.7 build 96 installed under `com.leonardobaptiste.laracustom`. Installing this
experimental branch under that identity would replace the installed app, so
device validation needs a protected handoff with app data accounted for. No
second test iPhone is currently available, and this branch was not installed.

## Remaining independence work

1. Verify installation, launch, effects, readback and selective restore on a
   physical device. The reported Dock Live crash still needs a separate
   reproduction and diagnosis.
2. Prepare, Scenes and legacy tools retain some native session coordination.
   The current Apple bundle identifier and legacy storage aliases retain
   upgrade and saved-data compatibility. The target and scheme use Eagle.
3. Kamui and worse_query remain separate wallpaper experiments pending
   physical validation.

Eagle remains a derivative of Lara in source provenance. Preserve AGPL,
contributor history and third-party notices throughout this work.
