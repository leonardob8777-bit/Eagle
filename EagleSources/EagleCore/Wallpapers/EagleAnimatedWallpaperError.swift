import Foundation

nonisolated enum AnimatedWallpaperError: LocalizedError {
    case invalidVideo
    case videoTooLong
    case cancelled
    case noFrames
    case posterBoardNotFound
    case posterBoardUnavailable
    case installationFailed
    case invalidDescriptor
    case descriptorAlreadyExists

    var errorDescription: String? {
        switch self {
        case .invalidVideo:
            return EagleLocalization.text(en: "That video could not be read. Try another file.", es: "No se pudo leer ese video. Prueba con otro archivo.")
        case .videoTooLong:
            return EagleLocalization.text(en: "The video must be 12 seconds or shorter.", es: "El video debe durar 12 segundos o menos.")
        case .cancelled:
            return EagleLocalization.text(en: "Preparation was canceled.", es: "La preparación fue cancelada.")
        case .noFrames:
            return EagleLocalization.text(en: "No frames could be extracted from the video.", es: "No se pudieron extraer imágenes del video.")
        case .posterBoardNotFound:
            return EagleLocalization.text(en: "Eagle could not find the system wallpaper collection.", es: "Eagle no pudo encontrar la colección de fondos del sistema.")
        case .posterBoardUnavailable:
            return EagleLocalization.text(en: "The wallpaper collection is not ready on this device yet.", es: "La colección de fondos todavía no está preparada en este dispositivo.")
        case .installationFailed:
            return EagleLocalization.text(en: "The wallpaper could not be installed. Eagle could not confirm whether the system collection changed. Check it before trying again.", es: "No se pudo instalar el fondo. Eagle no pudo confirmar si cambió la colección del sistema. Revísala antes de intentarlo de nuevo.")
        case .invalidDescriptor:
            return EagleLocalization.text(en: "The package does not contain every file PosterBoard needs.", es: "El paquete no contiene todos los archivos que PosterBoard necesita.")
        case .descriptorAlreadyExists:
            return EagleLocalization.text(en: "The new wallpaper destination is already occupied. Eagle left it unchanged. Try again.", es: "El destino del nuevo fondo ya está ocupado. Eagle lo dejó intacto. Inténtalo de nuevo.")
        }
    }
}
