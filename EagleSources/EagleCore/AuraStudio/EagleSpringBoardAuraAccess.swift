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
}
