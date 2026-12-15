import Foundation

/// A verified preference readback does not prove a visible SpringBoard effect.
/// Keep the established 17/18 wording and describe the pending 26 test exactly.
nonisolated enum EagleSystemIslandSuppressionNotice {
    static func text(
        enabled: Bool,
        version: OperatingSystemVersion
    ) -> (en: String, es: String) {
        if version.majorVersion == 26 {
            return enabled
                ? (
                    "The system Island suppression preference was saved and read back. Its visible effect on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
                    "La preferencia para ocultar la Island del sistema se guardó y se leyó de nuevo. Su efecto visible en iOS 26 no se ha comprobado. Haz un respring y luego reinicia manualmente el iPhone para comprobarlo. Tu perfil Aura no cambió."
                )
                : (
                    "The system Island suppression preference was removed and its absence was read back. Whether the Island reappears on iOS 26 is unverified. Respring, then manually restart your iPhone to check. Your Aura profile is unchanged.",
                    "Se eliminó la preferencia para ocultar la Island del sistema y se comprobó su ausencia. No se ha comprobado si la Island vuelve a mostrarse en iOS 26. Haz un respring y luego reinicia manualmente el iPhone para comprobarlo. Tu perfil Aura no cambió."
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
