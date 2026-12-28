import Combine
import Foundation

@MainActor
final class EagleWallpaperGalleryStore: ObservableObject {
    static let shared = EagleWallpaperGalleryStore(access: .live)

    private let access: EagleWallpaperGalleryAccess

    init(access: EagleWallpaperGalleryAccess) {
        self.access = access
    }

    @Published private(set) var wallpapers: [EagleWallpaper] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var installingID: String?
    @Published private(set) var resultMessage: String?
    @Published private(set) var didInstall = false

    func load(forceRefresh: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        if wallpapers.isEmpty { wallpapers = EagleWallpaperGalleryTransport.live.saved() }
        do {
            let received = try await EagleWallpaperGalleryTransport.live.fetch(forceRefresh: forceRefresh)
            if wallpapers != received { wallpapers = received }
            EagleNewItems.shared.observe(.wallpaper, ids: wallpapers.filter(\.listed).map(\.id))
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func install(_ wallpaper: EagleWallpaper) async {
        guard installingID == nil else { return }
        let engine = EaglePosterBoardAccesses.selected
        let prepared = access.isPrepared()
        if EaglePosterBoardExperimentPolicy.mutationPaused(for: engine.identifier) {
            didInstall = false
            resultMessage = EagleWallpaperError.experimentalRestorePaused.localizedDescription
            return
        }
        if (engine.identifier == "kamui" || engine.identifier == "worse_query"),
           EaglePosterBoardExperimentPolicy.usesExperimentalRoute(
            ProcessInfo.processInfo.operatingSystemVersion
        ),
           (UserDefaults.standard.string(forKey: "eagle.posterBoard.installationMethod") ?? "unknown") == "unknown" {
            resultMessage = EagleLocalization.text(
                en: "Record the installation method with the gallery information button before the adapter test.",
                es: "Registra el método de instalación con el botón de información antes de probar el adaptador."
            )
            return
        }
        guard engine.canAttemptAccess else {
            if engine.identifier == "kamui" {
                resultMessage = EagleLocalization.text(
                    en: "Kamui cannot start: this test requires iOS 26.1 or later in the 26 series, or iOS 27.0.1–27.2, and a usable App Group in Eagle's signature. Run the gallery diagnosis first.",
                    es: "Kamui no puede iniciar: esta prueba requiere iOS 26.1 o posterior de la serie 26, o iOS 27.0.1–27.2, y un App Group válido en la firma de Eagle. Ejecuta primero el diagnóstico de la galería."
                )
            } else if engine.identifier == "worse_query" {
                resultMessage = EagleLocalization.text(
                    en: "worse_query cannot start: this comparison requires iOS 27.2 and a usable App Group in Eagle's signature.",
                    es: "worse_query no puede iniciar: esta comparación requiere iOS 27.2 y un App Group válido en la firma de Eagle."
                )
            } else {
                resultMessage = EagleLocalization.text(
                    en: "Prepare Eagle before installing a wallpaper.",
                    es: "Prepara el acceso de Eagle antes de instalar un fondo."
                )
            }
            return
        }
        if !wallpaper.isCompatibleWithCurrentIOS {
            resultMessage = EagleWallpaperError.requiresIOS(wallpaper.minimumIOSMajor).localizedDescription
            return
        }

        installingID = wallpaper.id
        defer { installingID = nil }
        resultMessage = nil
        didInstall = false
        access.record("(wallpaper) engine=\(engine.identifier), machine=\(devicemachine()), iOS=\(ProcessInfo.processInfo.operatingSystemVersionString), build=\(eagleSystemBuild() ?? "unknown")")

        do {
            let data = try await EagleWallpaperGalleryTransport.live.download(wallpaper)
            let result = try await Task.detached(priority: .userInitiated) {
                try TendiesInstaller.install(data: data, engine: engine)
            }.value
            // Coconut never refreshes collections or changes the language; Eagle keeps its refresh
            // only on the prepared route, where it can write PosterBoard's preferences.
            if prepared && engine.identifier == "darksword" {
                let refreshed = access.refreshCollections()
                access.record("(wallpaper) collection refresh requested, success=\(refreshed)")
            }
            didInstall = true
            if engine.identifier == "lara" {
                resultMessage = EagleLocalization.text(
                    en: "Imported and read back \(result.installedCount) wallpapers through prepared lara access. Check them in Wallpapers. Restore moves only Eagle's recorded item to its recovery folder; the visible effect remains to be checked.",
                    es: "Se importaron y leyeron \(result.installedCount) fondos mediante el acceso preparado de lara. Compruébalos en Fondos. Restaurar mueve sólo el elemento registrado de Eagle a su carpeta de recuperación; el efecto visible queda por comprobar."
                )
            } else if engine.identifier != "darksword" {
                resultMessage = EagleLocalization.text(
                    en: "Copied and read back one test wallpaper. Check it in Wallpapers; the gallery's restore button removes this test item.",
                    es: "Se copió y verificó la lectura de un fondo de prueba. Compruébalo en Fondos; el botón de restauración de la galería retira este elemento de prueba."
                )
            } else if !prepared {
                // Saved-UUID route: the copy cannot be read back, so no "verified" claim (as Coconut).
                resultMessage = EagleLocalization.text(
                    en: "Eagle sent \(wallpaper.displayName) to Wallpapers. If it is not there yet, close Wallpapers from the app switcher and look in Collections.",
                    es: "Eagle envió \(wallpaper.displayName) a Fondos. Si todavía no aparece, cierra Fondos desde el selector de apps y búscalo en Colecciones."
                )
            } else if result.installedCount == 0, result.existingCount > 0 {
                resultMessage = EagleLocalization.text(
                    en: "\(wallpaper.displayName) is already imported. Open Wallpapers and select it; close Wallpapers from the app switcher if it does not appear immediately.",
                    es: "\(wallpaper.displayName) ya está importado. Abre Fondos y selecciónalo; si no aparece de inmediato, cierra Fondos desde el selector de apps."
                )
            } else if result.installedCount == 1 {
                resultMessage = EagleLocalization.text(
                    en: "\(wallpaper.displayName) was imported and verified. Open Wallpapers and select it; close Wallpapers from the app switcher if it does not appear immediately.",
                    es: "\(wallpaper.displayName) se importó y verificó. Abre Fondos y selecciónalo; si no aparece de inmediato, cierra Fondos desde el selector de apps."
                )
            } else {
                resultMessage = EagleLocalization.text(
                    en: "Imported and verified \(result.installedCount) wallpapers from \(wallpaper.displayName). Open Wallpapers and select one.",
                    es: "Se importaron y verificaron \(result.installedCount) fondos de \(wallpaper.displayName). Abre Fondos y selecciona uno."
                )
            }
        } catch {
            didInstall = false
            resultMessage = error.localizedDescription
        }
        // Read now: the screen shows and clears the result while this waits.
        if didInstall {
            // Like Coconut: let the move settle, then open the wallpaper gallery.
            try? await Task.sleep(nanoseconds: 350_000_000)
            openWallpaperPicker()
        }
    }

    @discardableResult
    func openWallpaperPicker() -> Bool {
        let opened = access.openPicker()
        access.record("(wallpaper) PosterBoard launch success=\(opened)")
        if !opened {
            didInstall = false
            resultMessage = EagleLocalization.text(
                en: "Eagle imported the wallpaper, but Wallpapers could not be opened. Open Wallpapers manually and select the new item.",
                es: "Eagle importó el fondo, pero no pudo abrir Fondos. Abre Fondos manualmente y selecciona el elemento nuevo."
            )
        }
        return opened
    }

    func clearResult() {
        resultMessage = nil
        didInstall = false
    }
}
