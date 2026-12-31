import Foundation

/// A temporary reservation failure is not evidence of a SpringBoard restart.
nonisolated enum EagleSpringBoardProcessIdentity {
    static let busyPID: Int32 = -2
}

/// A prepared engine that can paint an Aura onto a live SpringBoard surface
/// through its OWN kernel transport, without a DarkSword `RemoteCall`.
///
/// lara conforms via its sealed renderer (`lk_eagle_set_aura_studio`, driven by
/// a `lk_RemoteCall` session that `lk_sb_*` opens into SpringBoard). DarkSword
/// does NOT conform: it keeps using the verified `RemoteCall` path.
///
/// The return value matches `eagle_set_aura_studio` exactly: on success it is
/// the BITMASK of the surfaces that were painted (nonzero; Island == `1u << 0`),
/// never 0; a negative value is a real error. Aura Studio's existing result
/// consumption already interprets that bitmask, so both backends feed it the
/// same contract.
nonisolated protocol EagleSpringBoardAuraAccess {
    func applySpringBoardAura(
        surface: Int32,
        x: Double,
        y: Double,
        shadowPercent: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32

    /// Dock Gallery through the prepared engine: configures position + dock glow
    /// intensity + (optional) custom frame directory, then paints — the same
    /// sealed renderer the DarkSword Dock executor drives. `framePath`/`frameHashes`
    /// nil means a solid style (no frames). Same return contract as
    /// `applySpringBoardAura` (bitmask on success; -29 if the frame identity was
    /// rejected; -100 if the engine has no open SpringBoard session).
    func applyDockGallery(
        x: Double,
        y: Double,
        dockIntensityPercent: Int32,
        framePath: String?,
        frameCount: Int32,
        frameDuration: Double,
        frameHashes: String?,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32

    /// Island Gallery through the prepared engine: position + (optional) Live
    /// frame directory + shadow intensity, then paints. Same return contract.
    func applyIslandGallery(
        x: Double,
        y: Double,
        shadowPercent: Int32,
        framePath: String?,
        frameHashes: String?,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32

    /// Battery color through the prepared engine: shadow intensity on surface 2 +
    /// the sealed battery renderer, matching the DarkSword BatteryAuraView apply.
    /// Same return contract as `applySpringBoardAura`.
    func applyBattery(
        shadowPercent: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        style: Int32
    ) -> Int32

    /// Home-screen icon neon through the prepared engine. `shadowPercent` nil
    /// means no shadow (the DarkSword HomeIconNeonView contract). Same return.
    func applyIconNeon(
        style: Int32,
        palette: Int32,
        intensity: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        shadowPercent: Int32?
    ) -> Int32

    /// Icon label (text) color through the prepared engine. Same return contract.
    func applyLabelColor(
        red: Int32,
        green: Int32,
        blue: Int32,
        enabled: Bool
    ) -> Int32

    /// Standard Dock capacity only. Zero confirms the renderer's readback;
    /// -100 means unavailable and -101 rejects counts outside 4...6.
    func applyDockCapacity(_ count: Int32) -> Int32

    /// Explicit read-only Island layout diagnostic. Nonnegative values report
    /// inspection status, never support for changing the native cutouts.
    func inspectIslandCutouts() -> Int32

    /// Explicit read-only Dock background diagnostic. Inspection status does
    /// not admit or apply a Dock modification.
    func inspectDockBackground() -> Int32

    /// Changes only the owned native background property. Zero confirms the
    /// property operation; this is not an Aura surface bitmask. -100 is unavailable.
    func setDockBackgroundHidden(_ hidden: Bool) -> Int32
    func setIslandBackgroundHidden(_ hidden: Bool) -> Int32
}

/// Carries a prepared engine across a background dispatch. The existential is
/// not Sendable (the protocol is plain `nonisolated`), exactly like the
/// DarkSword `RemoteCall` the gallery executors box the same way.
final class EagleSpringBoardAuraAccessBox: @unchecked Sendable {
    let value: any EagleSpringBoardAuraAccess
    init(_ value: any EagleSpringBoardAuraAccess) { self.value = value }
}

extension EagleSpringBoardAuraAccess {
    // Engines that do not carry a sealed gallery renderer report "no session"
    // rather than silently no-op, so a caller never mistakes them for success.
    func applyDockGallery(
        x: Double, y: Double, dockIntensityPercent: Int32,
        framePath: String?, frameCount: Int32, frameDuration: Double, frameHashes: String?,
        red: Int32, green: Int32, blue: Int32, mode: Int32, flags: UInt32
    ) -> Int32 { -100 }

    func applyIslandGallery(
        x: Double, y: Double, shadowPercent: Int32,
        framePath: String?, frameHashes: String?,
        red: Int32, green: Int32, blue: Int32, mode: Int32, flags: UInt32
    ) -> Int32 { -100 }

    func applyBattery(
        shadowPercent: Int32, red: Int32, green: Int32, blue: Int32, style: Int32
    ) -> Int32 { -100 }

    func applyIconNeon(
        style: Int32, palette: Int32, intensity: Int32,
        red: Int32, green: Int32, blue: Int32, shadowPercent: Int32?
    ) -> Int32 { -100 }

    func applyLabelColor(
        red: Int32, green: Int32, blue: Int32, enabled: Bool
    ) -> Int32 { -100 }

    func applyDockCapacity(_ count: Int32) -> Int32 { -100 }
    func inspectIslandCutouts() -> Int32 { -100 }
    func inspectDockBackground() -> Int32 { -100 }
    func setDockBackgroundHidden(_ hidden: Bool) -> Int32 { -100 }
    func setIslandBackgroundHidden(_ hidden: Bool) -> Int32 { -100 }
}
