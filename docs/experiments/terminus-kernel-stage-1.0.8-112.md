# Terminus kernel stage in Eagle 1.0.8 (112)

This experiment starts from Eagle commit `6d52a8b9` and Terminus commit
`0d8a8480d589a60210fd8b4d599d2b688916bd49`. The Terminus route is an
isolated kernel read/write check. It does not mark Eagle's full Prepare,
SpringBoard, VFS, sandbox, Dock, Island, Aura, Card, Passcode or wallpapers as
ready. DarkSword's existing Prepare route remains the full-feature route.

| Machine | Build | Upstream mapped read/write | Upstream SpringBoard demo route |
| --- | --- | --- | --- |
| `iPad16,1` | `24B156` | Yes | No |
| `iPhone12,1` | `24B156` | Yes | No |
| `iPhone12,3` | `24B156` | Yes | No |
| `iPhone12,8` | `24B156` | Yes | Yes |
| `iPhone12,8` | `24A446` | Yes | No |
| `iPhone19,2` | `24A446` | Yes | Yes |
| `iPhone19,4` | `24A94425` | Yes | Yes |
| `iPhone19,4` | `24C65` | No | No |

The first column of capabilities follows Terminus's active
`sources/krw/target_profile.m` entries. The demo column follows
`demo/app/demo_target.m`; the README describes fewer demo targets. Neither
column is a physical Eagle feature validation. In particular, the `24C65`
profile only publishes a persistent lifecycle capability and cannot run the
mapped read/write check.

On an exact iOS 27 machine/build, the Access screen offers the isolated check.
It reserves Eagle's exclusive native Prepare gate, initializes Terminus, requires both
mapped read and write capability flags, runs Terminus's read/write/restore
probe, and closes the native session. A failed close blocks another probe in
this process and poisons the native gate until process restart. A passed probe establishes only that the
kernel operation and cleanup returned success on that device at that time.

The native source, HWX templates, license text and attribution are vendored in
`EagleSources/Terminus` and `EagleSources/licenses`. Terminus can fetch the
exact kernelcache from Apple's CDN during a cold KASLR run; an offline device
needs the matching bundled kernelcache. Local matrix tests and an unsigned
build cannot establish device behavior. Device reports should record machine,
exact build, probe result, whether cleanup succeeded, and any reboot or
SpringBoard restart. Full-feature admission needs separate implementation and
apply/readback/restore evidence for each feature and build.
