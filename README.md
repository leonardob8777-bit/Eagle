<div align="center">
  <img src="docs/brand/hero.png" alt="Eagle: personalize your iPhone" width="900">

  <br><br>

  <!-- eagle-stats:start -->
  <a href="https://github.com/leonardob8777-bit/Eagle/releases">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/badges/stats-dark.svg">
      <img src="docs/badges/stats-light.svg" alt="Eagle v2.0: 5,246 IPA downloads, 98 GitHub stars, AGPL-3.0 license" width="720">
    </picture>
  </a>

  <br><br>

  <a href="https://github.com/leonardob8777-bit/Eagle/releases/download/v2.0/Eagle-2.0-200.ipa">
    <img src="docs/badges/download.svg" alt="Download Eagle 2.0 IPA" width="340">
  </a>

  <br><br>

  [Release notes](https://github.com/leonardob8777-bit/Eagle/releases/tag/v2.0)
  · [Star Eagle](https://github.com/leonardob8777-bit/Eagle/stargazers)
  · [Report a bug](https://github.com/leonardob8777-bit/Eagle/issues/new?template=bug_report.md)
  · [Request a feature](https://github.com/leonardob8777-bit/Eagle/issues/new?template=feature_request.md)
  <!-- eagle-stats:end -->

  <sub>Sign the IPA with your usual personal installation method.</sub>
</div>

## Eagle 2.0

- **iOS 27, experimental.** Dock, Island and other system effects on many models with iOS 27.0 to 27.2.1.
- **Your own media.** Put your photo or video on the Dock or the Island.
- **A new look.** Black and white throughout, with Eagle's own icons and a choice of app icon.
- **Clear compatibility.** The first window and Updates show which iOS versions work and which do not.
- **Better cards.** Card opens without waiting for Wallet, with a larger card.

Read the [2.0 release notes](https://github.com/leonardob8777-bit/Eagle/releases/tag/v2.0) or browse [all releases](https://github.com/leonardob8777-bit/Eagle/releases).

## Compatibility

| iOS | Status |
| --- | --- |
| 17.0 – 18.7.1 | Compatible |
| 26.0 – 26.0.1 | Compatible, except the iPhone 17 family, iPhone Air and iPad Pro (M5) |
| 16 (all versions) | Experimental |
| 27.0 – 27.0.1 | Experimental. On 27.0.1, not yet on iPhone SE (2nd generation), iPhone 15 Pro Max or iPhone 18 Pro |
| 27.1 | Experimental. iPhone Duo only, depending on the exact build |
| 27.2 – 27.2.1 | Experimental. On 27.2.1, not yet on iPhone 11, iPhone 11 Pro, iPhone SE (2nd generation) or iPad mini (A17 Pro) |
| 15 and earlier | Not compatible |
| 18.7.2 and later iOS 18 | Not compatible |
| 26.0.2 and later iOS 26 | Not compatible |
| 27.3 and later | Not ready for most models yet |

Experimental means it can fail or restart the device. Restarts have been reported on iPhone 18 Pro Max, and their cause is not confirmed: avoid applying Dock or Island themes on that model for now.
On iOS 27, Eagle needs internet the first time to check your exact model. Individual effects on iPad remain unverified.

> [!WARNING]
> Eagle uses kernel-level and private SpringBoard access. An incompatible operation can respring or
> restart the device. Back up important data and apply one feature at a time.

## What you can customize

| | |
| --- | --- |
| **Aura Studio** | Colored light around the Dynamic Island and the Dock |
| **Island Gallery** | Still and live artwork for the Dynamic Island, or your own photo or video |
| **Dock Gallery** | Still and live artwork behind the Dock, or your own photo or video |
| **Hide Island and Dock background** | Hides the Island or the Dock background |
| **Wallpapers** | Online gallery, compatible packages and wallpapers from your videos |
| **Passcode** | Unlock key styles |
| **Cards** | Artwork for supported Wallet cards |
| **Dock** | 4 to 6 icons, with an experimental 7 to 50 range |
| **App Name Color** | A solid color for app names on the current Home Screen page |
| **Eagle System** | What is on now, with recovery points to go back |

Eagle speaks English, Español, 简体中文, Русский and Tiếng Việt. The newest texts may still appear in English.

## Install

1. Download the IPA with the button at the top of this page.
2. Sign it with your usual personal installation method and install it.
3. Open Eagle and check the compatibility list on the first window.
4. Tap **Prepare**, then apply one feature at a time.

Coming from 1.0.7 or earlier? Eagle 2.0 has a new app identity, so it can install next to the old app and your data does not move by itself. Keep the old app if you still need its saved media or recovery copies.

## Report a problem

Open a [bug report](https://github.com/leonardob8777-bit/Eagle/issues/new?template=bug_report.md) with your exact model,
iOS version and build, Eagle version, the feature you used and the message you saw. Add a screenshot if the problem is visual.
Do not publish tokens, certificates, provisioning profiles or personal files.

## Privacy

Likes use a random identifier stored on the device, sent with the selected item. While Eagle is open, the online counter
sends a signal once per minute.

## Build from source

The source of this release is under the [`v2.0`](https://github.com/leonardob8777-bit/Eagle/tree/v2.0) tag. You need macOS with Xcode.

```sh
git clone --branch v2.0 https://github.com/leonardob8777-bit/Eagle.git
cd Eagle
./scripts/build_ipa.sh
```

The result is written to `build/Eagle.ipa`.

## License and acknowledgements

Eagle is a modified version of [Lara](https://github.com/rooootdev/lara). The
Eagle interface and feature set began diverging from Lara in August 2026.

Eagle is licensed as a whole under [GNU AGPL-3.0](LICENSE), preserving Lara's
license and notices. Source distributions and modified builds must continue to
comply with that license.

Core acknowledgements include the Lara contributors, rooootdev, opa334, ChOma,
XPF, AlfieCG/libgrabkernel2, DarkSword contributors, AppInstaller iOS and the
upstream projects whose notices remain in [`lara/licenses`](https://github.com/leonardob8777-bit/Eagle/tree/v2.0/EagleSources/licenses).
Portions of Eagle's OTA implementation are adapted from
[Cyanide](https://github.com/0xjohnnydev/cyanide) by
[0xjohnny](https://github.com/0xjohnnydev) (formerly zeroxjf), first published
in May 2026 under AGPL-3.0 and inherited by Eagle through Lara. See the
[Cyanide OTA notice](https://github.com/leonardob8777-bit/Eagle/tree/v2.0/EagleSources/licenses/NOTICE_Cyanide_OTA.md) for provenance links.
Eagle's on-device PosterBoard descriptor import bridge is adapted from
[Pocket Poster](https://github.com/leminlimez/Pocket-Poster) by leminlimez,
published under GPL-3.0. See the
[Pocket Poster notice](https://github.com/leonardob8777-bit/Eagle/tree/v2.0/EagleSources/licenses/NOTICE_Pocket_Poster.md) for the exact
upstream files and license links.
See Lara's [contributor history](https://github.com/rooootdev/lara/graphs/contributors)
for the complete upstream record.

iOS 27 access builds on Terminus and other open source projects. Their notices are in
[`EagleSources/licenses`](https://github.com/leonardob8777-bit/Eagle/tree/v2.0/EagleSources/licenses).
