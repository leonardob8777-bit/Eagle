import Foundation

nonisolated enum EagleWallpaperError: LocalizedError {
    case invalidResponse
    case invalidPackage
    case packageTooLarge
    case packageIntegrity
    case noDescriptors
    case tooManyDescriptors
    case tooManyArchiveEntries
    case prepareRequiredForMultipleWallpapers
    case restoreUnverified
    case experimentalRestorePaused
    case requiresIOS(Int)
    case unsupportedExtension

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return EagleLocalization.text(
                en: "The catalog is unavailable right now. Check your connection and try again.",
                es: "No se pudo obtener el catálogo en este momento. Comprueba tu conexión e inténtalo otra vez."
            )
        case .invalidPackage:
            return EagleLocalization.text(
                en: "This wallpaper package does not have a compatible structure.",
                es: "El archivo de este fondo no tiene una estructura compatible."
            )
        case .packageTooLarge:
            return EagleLocalization.text(
                en: "This file is too large to process safely on your iPhone.",
                es: "El archivo supera el límite seguro de tamaño para procesarlo en el iPhone."
            )
        case .packageIntegrity:
            return EagleLocalization.text(
                en: "The downloaded wallpaper does not match the published package.",
                es: "El fondo descargado no coincide con el paquete publicado."
            )
        case .noDescriptors:
            return EagleLocalization.text(
                en: "This package does not contain a wallpaper Eagle can install.",
                es: "Este paquete no contiene fondos que Eagle pueda instalar."
            )
        case .tooManyDescriptors:
            return EagleLocalization.text(
                en: "This package contains too many wallpapers for one installation.",
                es: "El paquete contiene demasiados fondos para una sola instalación."
            )
        case .tooManyArchiveEntries:
            return EagleLocalization.text(
                en: "This wallpaper package has more than 4096 files or folders. Choose a smaller package.",
                es: "Este paquete de fondos contiene más de 4096 archivos o carpetas. Elige uno más pequeño."
            )
        case .prepareRequiredForMultipleWallpapers:
            return EagleLocalization.text(
                en: "Prepare Eagle before importing a package with multiple wallpapers. Saved UUID access cannot undo a partial import.",
                es: "Prepara Eagle antes de importar un paquete con varios fondos. El acceso con UUID guardado no puede deshacer una importación parcial."
            )
        case .restoreUnverified:
            return EagleLocalization.text(
                en: "Wallpaper import failed and Eagle could not verify removal of every new item. Inspect Wallpapers before retrying.",
                es: "Falló la importación y Eagle no pudo comprobar que se retiraran todos los elementos nuevos. Revisa Fondos antes de volver a intentarlo."
            )
        case .experimentalRestorePaused:
            return EagleLocalization.text(
                en: "Experimental PosterBoard import and Restore are paused because Restore could remove another wallpaper. Saved recovery records are kept; read-only diagnosis remains available.",
                es: "La importación y Restaurar experimentales de PosterBoard están en pausa porque Restaurar podría eliminar otro fondo. Se conservan los registros de recuperación; el diagnóstico sin cambios sigue disponible."
            )
        case .requiresIOS(let major):
            return EagleLocalization.text(
                en: "This wallpaper requires iOS \(major).",
                es: "Este fondo requiere iOS \(major)."
            )
        case .unsupportedExtension:
            return EagleLocalization.text(
                en: "This package uses a wallpaper category Eagle does not recognize yet.",
                es: "Este paquete usa una categoría de fondos que Eagle todavía no reconoce."
            )
        }
    }
}
