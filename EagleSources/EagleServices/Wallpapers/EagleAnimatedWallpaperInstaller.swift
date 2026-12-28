import Combine
import Foundation

nonisolated private final class AnimatedWallpaperCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancellationRequested = false

    func reset() {
        lock.lock()
        cancellationRequested = false
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancellationRequested = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancellationRequested
    }
}

@MainActor
final class EagleAnimatedWallpaperInstaller: ObservableObject {
    @Published private(set) var isWorking = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var progressLabel = EagleLocalization.text(en: "Preparing", es: "Preparando")
    @Published private(set) var resultMessage: String?
    @Published private(set) var didInstall = false
    /// The wallpaper was added, but Wallpapers did not open: nothing failed with the wallpaper itself.
    private(set) var pickerFailed = false

    private let cancellation = AnimatedWallpaperCancellation()
    private let access: EagleWallpaperGalleryAccess

    init(access: EagleWallpaperGalleryAccess) {
        self.access = access
    }

    func install(movie: EagleWallpaperMovie, autoReverses: Bool) {
        let prepared = access.isPrepared()
        let selectedEngine = EaglePosterBoardAccesses.selected
        let laraEngine: (any EaglePosterBoardAccess)? = selectedEngine.identifier == "lara" ? selectedEngine : nil
        guard !isWorking, prepared || EaglePosterBoardUUID.allowsInstallWithoutPreparing else { return }
        if let laraEngine, !laraEngine.canAttemptAccess { return }

        cancellation.reset()

        didInstall = false
        pickerFailed = false
        resultMessage = nil
        isWorking = true
        progress = 0
        progressLabel = EagleLocalization.text(en: "Analyzing video", es: "Analizando video")

        let screenSize = AnimatedWallpaperBuilder.recommendedPixelSize()

        let cancellation = cancellation
        Task.detached(priority: .userInitiated) { [self, cancellation, movie] in
            var completedBuild: AnimatedWallpaperBuilder.BuildResult?
            do {
                let build = try await AnimatedWallpaperBuilder.build(
                    video: movie.url,
                    autoReverses: autoReverses,
                    targetSize: screenSize,
                    isCancelled: { cancellation.isCancelled },
                    progress: { [self] value, label in
                        Task { @MainActor in
                            self.progress = value * 0.88
                            self.progressLabel = label
                        }
                    }
                )
                completedBuild = build

                if cancellation.isCancelled { throw AnimatedWallpaperError.cancelled }
                await MainActor.run {
                    self.progress = 0.92
                    self.progressLabel = EagleLocalization.text(en: "Adding to Wallpapers", es: "Agregando a Fondos")
                }

                if let laraEngine {
                    let proof = try laraEngine.verifyAccess()
                    guard proof.canRead, proof.canWrite, proof.writeProbeVerified else {
                        throw AnimatedWallpaperError.posterBoardUnavailable
                    }
                    _ = try laraEngine.installDescriptor(build.descriptorURL,
                                                        provider: PosterBoardWriter.collectionsExtension)
                } else {
                    _ = try PosterBoardWriter.install(descriptor: build.descriptorURL)
                }

                await MainActor.run {
                    // As in the gallery: the refresh only on the prepared route (Coconut does none).
                    if prepared && laraEngine == nil {
                        let refreshed = self.access.refreshCollections()
                        self.access.record("(wallpaper) collection refresh requested, success=\(refreshed)")
                    }
                    self.progress = 1
                    self.progressLabel = EagleLocalization.text(en: "Done", es: "Listo")
                    self.didInstall = true
                    self.resultMessage = laraEngine != nil
                        ? EagleLocalization.text(
                            en: "Imported and read back through prepared lara access. Check it in Wallpapers. Gallery Restore retains Eagle's recorded files in its recovery folder.",
                            es: "Se importó y leyó mediante el acceso preparado de lara. Compruébalo en Fondos. Restaurar en Galería conserva los archivos registrados por Eagle en su carpeta de recuperación."
                        )
                        : prepared ? EagleLocalization.text(
                            en: "Imported and verified. Open Wallpapers, select the new wallpaper, then close Wallpapers from the app switcher if it does not appear immediately.",
                            es: "Importado y verificado. Abre Fondos, selecciona el fondo nuevo y, si no aparece de inmediato, cierra Fondos desde el selector de apps."
                        )
                        // Saved-UUID route: the copy cannot be read back, so no "verified" claim.
                        : EagleLocalization.text(
                            en: "Eagle sent the wallpaper to Wallpapers. If it is not there yet, close Wallpapers from the app switcher and look in Collections.",
                            es: "Eagle envió el fondo a Fondos. Si todavía no aparece, cierra Fondos desde el selector de apps y búscalo en Colecciones."
                        )
                }
                // Like Coconut: let the move settle, then open the wallpaper gallery.
                try? await Task.sleep(nanoseconds: 350_000_000)
                await MainActor.run { _ = self.openWallpaperPicker() }
            } catch {
                await MainActor.run {
                    self.didInstall = false
                    self.resultMessage = error.localizedDescription
                }
            }

            _ = completedBuild?.cleanup()
            // Keep the install gate held through the picker launch and temporary
            // cleanup. A second tap must not start while the first operation
            // can still update its result or remove its build files.
            await MainActor.run { self.isWorking = false }
        }
    }

    func cancel() {
        cancellation.cancel()
        progressLabel = EagleLocalization.text(en: "Canceling", es: "Cancelando")
    }

    @discardableResult
    func openWallpaperPicker() -> Bool {
        let opened = access.openPicker()
        access.record("(wallpaper) PosterBoard launch success=\(opened)")
        pickerFailed = !opened
        if !opened {
            didInstall = false
            resultMessage = EagleLocalization.text(
                en: "Eagle imported the wallpaper, but Wallpapers could not be opened. Open Wallpapers manually and select the new item.",
                es: "Eagle importó el fondo, pero no pudo abrir Fondos. Abre Fondos manualmente y selecciona el elemento nuevo."
            )
        }
        return opened
    }

}
