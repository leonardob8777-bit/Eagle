# Small native DarkSword coupling review

Date: 15 December 2026. Base `95ff25a5`; isolated branch
`experiment/eagle-native-small-coupling-20261215`. This is a source audit,
not a change to Prepare, RemoteCall, PAC, EXC_GUARD or any effect.

`python3 scripts/verify_eagle_engine_native_boundary.py` passes with 376 direct
`ds_*` calls in 14 files outside the designated Prepare adapter. The 14 files
include two other DarkSword adapters (three calls total); the rest are native
`kexploit` implementation files. The largest concentrations are
`TaskRop/RemoteCall.m` (154), `utils.m` (56), `pe/sbx.m` (53), `pe/vfs.m` (40),
`pe/vnode.m` (22) and `TaskRop/thread.m` (16). The inventory counts source
references, not runtime calls or equivalent replacement capabilities.

The smallest candidates were checked individually:

| File | Direct call | Why an isolated wrapper would not decouple a capability |
| --- | --- | --- |
| `kexploit/ota.m` | `ds_is_ready()` before APFS ownership and mode changes | The write path still uses the same native APFS service and engine state. Changing the predicate alone could change when ownership is attempted. |
| `kexploit/screentime.m` | Two `ds_is_ready()` checks before APFS changes | Same dependency and ordering; the second also controls validation of a staged preferences file. |
| `kexploit/pe/rc.m` | `ds_is_ready()` before a SpringBoard effect | The effect still uses RemoteCall and its DarkSword transport. A renamed readiness check gives no alternative provider. |
| `kexploit/persistence.m` | Three `ds_kread*` calls during recovered kernel primitive validation | This is part of the Prepare transfer/recovery path. Replacing only the reads without a provider for its sockets, RemoteCall and process recovery does not make the path independent. |

The Swift `EagleKernelPrimitiveAccess` protocol and DarkSword implementation
already place direct reads and writes in a provider. Moving a few native calls
to a thin function that still invokes `ds_*` would reduce the textual count
without changing ownership, ABI, error behavior or the available engine. A
real native capability adapter needs an injected provider with equivalent
read/write, readiness, APFS/VFS/sandbox and RemoteCall semantics, plus a
defined lifetime and failure contract. No small group above has such a
provider or effect-level parity tests today.

The strict production gates also remain red on this base:
`characterize_pac_threadsetstate_failures.py --production-gate` exits 2,
`lab_guard_cleanup_observation.py --require-clean` exits 1, and
`characterize_pac_helper_lifetime.py --production-gate` exits 2. They
reproduce unsafe recovery paths; wrapping calls does not resolve them.

Decision: retain the current native implementation and its compatibility
admission. Do not count a renamed `ds_*` call as independence. No IPA or
device validation was performed in this audit.
