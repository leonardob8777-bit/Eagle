# Terminus tester matrix for Eagle 1.0.8 (112)

This matrix follows Terminus commit `0d8a8480d589a60210fd8b4d599d2b688916bd49` plus PR #15 (`ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`). Match **both** the machine identifier and the iOS build. An iOS marketing version alone is insufficient. Eagle also offers a diagnostic attempt on any other physical iOS 27 device so testers can report Terminus's native result. An unlisted device has no exact upstream profile and cannot be treated as having mapped kernel access from that attempt.

| Machine | Build | Upstream mapped kernel read/write | Upstream SpringBoard demo route |
| --- | --- | --- | --- |
| `iPad16,1` | `24B156` | Yes | No |
| `iPhone16,2` | `24A446` | Yes | Yes (PR #15 Duo H18/39-bit; KRW only in Eagle) |
| `iPhone12,1` | `24B156` | Yes | No |
| `iPhone12,3` | `24B156` | Yes | No |
| `iPhone12,8` | `24A446` | Yes | No |
| `iPhone12,8` | `24B156` | Yes | Yes |
| `iPhone19,2` | `24A446` | Yes | Yes |
| `iPhone19,4` | `24A94425` | Yes | Yes |
| `iPhone19,4` | `24C65` | No; profile publishes `PersistentLifecycle` only | No |

The eight mapped read/write entries are the kernel test candidates. The ninth entry is useful for reporting the upstream capability result; it cannot verify mapped read/write. The SpringBoard column records routes present in Terminus's demo, not working Eagle Dock, Island or Aura effects.

An `iPhone17,1` (iPhone 16 Pro) on iOS 27, or any other unlisted iOS 27 machine/build, can use the diagnostic and share its report. In the pinned Terminus code, the profile lookup returns `unsupported exact target` before kernel transport starts. A new tester report may guide a future profile, but removing Eagle's filter alone cannot create one.

`iPhone19,2` and `iPhone19,4` have Dynamic Island hardware according to Apple's [iPhone 18 Pro](https://support.apple.com/en-euro/148590) and [iPhone Duo](https://support.apple.com/en-us/148588) specifications; the corresponding identifiers are listed by [DeviceKit](https://github.com/devicekit/DeviceKit/blob/master/Source/Device.swift.gyb). Eagle still requires a working iOS 27 renderer and live host verification before Island or Aura can apply.

Eagle recognizes Dynamic Island hardware on these identifiers: `iPhone15,2`, `iPhone15,3`, `iPhone15,4`, `iPhone15,5`, `iPhone16,1`, `iPhone16,2`, `iPhone17,1`, `iPhone17,2`, `iPhone17,3`, `iPhone17,4`, `iPhone18,1`, `iPhone18,2`, `iPhone18,3`, `iPhone18,4`, `iPhone19,2`, `iPhone19,3`, `iPhone19,4` and `iPhone19,7`. `iPhone19,3`, `iPhone19,7` and other Island models without an exact Terminus profile take the general iOS 27 diagnostic route. Hardware classification does not establish Terminus kernel compatibility or Eagle Island Apply.

For each tester, record the machine and build shown by Eagle's Compatibility screen. Run the Terminus check once while Eagle remains open, then share the Prepare and Apply diagnostic report from Compatibility. Include whether the device restarted and any visible result. The report records the selected access route and the broad native attempt checkpoints. A successful kernel check closes its session and does not unlock Eagle's file or SpringBoard features.

If Terminus has already saved the exact-build kernelcache, the Terminus card offers a separate **Prepare cached kernelcache to share** action. This copies the existing file when requested; it does not download one. Sending that image with the report can help derive and review missing iOS 27 file-layout data, but it does not prove Prepare or effects.

For `iPhone12,8 / 24B156`, the card additionally offers an optional SpringBoard transport test. It checks a remote call, a legitimate zero return, bounded memory readback and cleanup. This does not apply a visible effect. No such Eagle test is currently connected for the two Duo demo routes.

Card and Passcode have separate Hotd0g file-provider routes. A tester with an access folder can choose it in Compatibility, then use Card's exact artwork probe or Passcode's **Check alternative Passcode access** action. Apply is a candidate only when that feature reports its own verified file readiness; choosing a folder alone proves nothing. Wallpaper preview and sharing remain available. PosterBoard Import and Restore on iOS 27 stay paused because their selective restoration path has a reproduced deletion failure.

Sources: `EagleSources/Terminus/sources/krw/target_profile.m` and Terminus `demo/app/demo_target.m` at the pinned commit.
