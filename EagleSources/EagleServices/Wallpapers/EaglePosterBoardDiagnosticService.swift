import Foundation

/// Diagnostic and selective recovery actions requested by the wallpaper gallery.
@MainActor
struct EaglePosterBoardDiagnosticService {
    let record: (String) -> Void

    static let live = EaglePosterBoardDiagnosticService(record: { globallogger.log($0) })

    func diagnose(engine: any EaglePosterBoardAccess, method: String) async -> String {
        let diagnosis = await Task.detached(priority: .userInitiated) {
            engine.diagnose(installationMethod: method)
        }.value
        record("(posterboard diagnosis) \(diagnosis.report)")
        return diagnosis.report
    }

    func verify(engine: any EaglePosterBoardAccess, method: String) async -> String {
        _ = await diagnose(engine: engine, method: method)
        do {
            let proof = try await Task.detached(priority: .userInitiated) {
                try engine.verifyAccess()
            }.value
            record("(posterboard access) engine=\(engine.identifier) probeVerified=\(proof.writeProbeVerified) canInstall=\(proof.canWrite) \(proof.detail)")
            return proof.detail
        } catch {
            record("(posterboard access) engine=\(engine.identifier) verified=NO error=\(error.localizedDescription)")
            return error.localizedDescription
        }
    }

    func restore(
        engine: any EaglePosterBoardAccess,
        destination: URL,
        method: String
    ) async -> String {
        _ = await diagnose(engine: engine, method: method)
        if EaglePosterBoardExperimentPolicy.mutationPaused(for: engine.identifier) {
            let message = EagleWallpaperError.experimentalRestorePaused.localizedDescription
            record("(posterboard restore) paused=YES engine=\(engine.identifier)")
            return message
        }
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let before = try engine.verifyAccess()
                try engine.restoreDescriptor(at: destination)
                let after = try engine.verifyAccess()
                let status = engine.identifier == "lara" ? EagleLocalization.text(
                    en: "Eagle's recorded wallpaper operation was recovered and its owned files remain in Eagle's recovery folder. Check Wallpapers for the visible result.",
                    es: "Se recuperó la operación de fondo registrada por Eagle y sus archivos propios se conservan en la carpeta de recuperación de Eagle. Comprueba el resultado visible en Fondos."
                ) : EagleLocalization.text(
                    en: "Restore request for \(destination.lastPathComponent) returned without error. The exact descriptor removal and visible wallpaper effect are unverified.",
                    es: "La solicitud de restauración de \(destination.lastPathComponent) terminó sin error. No se han comprobado la eliminación de ese descriptor ni el efecto visible en el fondo."
                )
                let beforeLabel = EagleLocalization.text(en: "Access before", es: "Acceso antes")
                let afterLabel = EagleLocalization.text(en: "Access after", es: "Acceso después")
                return "\(status) \(beforeLabel): \(before.detail). \(afterLabel): \(after.detail)."
            }.value
            record("(posterboard restore) \(result)")
            return result
        } catch {
            record("(posterboard restore) failed=\(error.localizedDescription)")
            return error.localizedDescription
        }
    }
}
