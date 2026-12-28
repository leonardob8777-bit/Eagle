import Foundation

/// A verified preference readback does not prove a visible SpringBoard effect.
/// Keep the established 17/18 wording and describe the pending 26 test exactly.
nonisolated enum EagleSystemIslandSuppressionNotice {
    static func text(
        enabled: Bool,
        version: OperatingSystemVersion
    ) -> (en: String, es: String) {
        if version.majorVersion >= 27 {
            return enabled
                ? (
                    "The system Island preference was saved and read back. Its visible effect on this iOS release has not been verified. Your Aura profile is unchanged.",
                    "La preferencia de la Island del sistema se guardó y se leyó de nuevo. Su efecto visible en esta versión de iOS no se ha verificado. Tu perfil Aura no cambió."
                )
                : (
                    "The system Island preference is off according to readback. Its visible restoration on this iOS release has not been verified. Your Aura profile is unchanged.",
                    "La preferencia de la Island del sistema está desactivada según la lectura posterior. Su restauración visible en esta versión de iOS no se ha verificado. Tu perfil Aura no cambió."
                )
        }
        if version.majorVersion == 26 {
            return enabled
                ? (
                    "The system Island suppression preference was saved and read back. Its visible effect on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
                    "La preferencia para ocultar la Island del sistema se guardó y se leyó de nuevo. Su efecto visible en iOS 26 no se ha comprobado. Haz un respring y luego reinicia manualmente el iPhone para comprobarlo. Tu perfil Aura no cambió."
                )
                : (
                    "The system Island suppression setting is off according to Eagle's readback. Whether the Island reappears on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
                    "El ajuste para ocultar la Island del sistema está desactivado según la lectura de Eagle. No se ha comprobado si la Island vuelve a mostrarse en iOS 26. Haz un respring y luego reinicia manualmente el iPhone para comprobarlo. Tu perfil Aura no cambió."
                )
        }
        return enabled
            ? (
                "The system Island will be hidden after a respring. To complete the change, manually restart your iPhone once more after the respring. Your Aura profile is unchanged.",
                "La Island del sistema se ocultará después de un respring. Para completar el cambio, reinicia manualmente tu iPhone una vez más después del respring. Tu perfil Aura no cambió."
            )
            : (
                "The system Island will return after a respring. To complete the change, manually restart your iPhone once more after the respring. Your Aura profile is unchanged.",
                "La Island del sistema volverá después de un respring. Para completar el cambio, reinicia manualmente tu iPhone una vez más después del respring. Tu perfil Aura no cambió."
            )
    }
}
