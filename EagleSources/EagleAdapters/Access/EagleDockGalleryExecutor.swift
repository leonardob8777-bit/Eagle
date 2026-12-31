import Foundation

extension EagleDockGalleryBuiltInTheme {
    var title: String {
        let text = titleText
        if self == .springfield { return text.en }
        return EagleLocalization.text(en: text.en, es: text.es)
    }
}

extension EagleDockGalleryTheme {
    var localizedTitle: String { EagleLocalization.text(en: title, es: titleES) }
}

private final class DockGalleryRemoteCallBox: @unchecked Sendable {
    let value: RemoteCall

    init(_ value: RemoteCall) {
        self.value = value
    }
}

private struct DockGalleryNativeResponse: @unchecked Sendable {
    let result: Int32
    let targetPID: Int32
    let springBoardPID: Int32
    let healthy: Bool
    let timedOut: Bool
    let error: String?
}

struct DockGalleryApplyResult {
    let succeeded: Bool
    let message: String
}

@MainActor
final class DockGalleryExecutor {
    static let shared = DockGalleryExecutor()

    private let manager = EagleAccessManager.shared
    private let dockFlag: UInt32 = 1 << 5
    private let supportedFlags: UInt32 = 1 | (1 << 5)
    private var operationGate = EagleGalleryOperationGate()

    private init() {}

    func apply(_ style: EagleDockGalleryBuiltInTheme, intensity: Double) async -> DockGalleryApplyResult {
        await run(style: style, remote: nil, directory: nil, intensity: intensity, restoring: false)
    }

    func applyCustom(_ asset: EagleCustomMediaAsset) async -> DockGalleryApplyResult {
        guard asset.surface == .dock else {
            return failure(en: "Choose a Dock photo or video.", es: "Elige una foto o un video para el Dock.")
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard (EagleSpringBoardEffectIdentity.supportsRenderer(
            version, surface: .dock, modelIdentifier: devicemachine()
        ) && eagleSupportAssessment().allowsPrepare)
              || manager.preparedSpringBoardAuraAccess != nil else {
            return failure(
                en: "This iOS version or device has no admitted Dock renderer. Nothing was changed.",
                es: "Esta versión de iOS o dispositivo no tiene un motor del Dock admitido. No se cambió nada."
            )
        }
        guard !Task.isCancelled else {
            return failure(
                en: "A newer Dock action replaced this media preparation. Apply it again if needed.",
                es: "Una acción posterior del Dock sustituyó esta preparación. Vuelve a aplicarla si hace falta."
            )
        }
        guard let preparedGeneration = operationGate.beginPreparation() else {
            return failure(
                en: "A Dock update is already running. Please wait.",
                es: "Ya hay una actualización del Dock en curso. Espera a que termine."
            )
        }
        do {
            let source = try EagleCustomMediaLibrary.shared.verifiedMediaURL(for: asset)
            let package = try await EagleCustomMediaFrameRenderer.prepare(asset: asset, source: source)
            guard !Task.isCancelled, operationGate.isCurrent(preparedGeneration) else {
                return failure(
                    en: "A newer Dock action replaced this media preparation. Apply it again if needed.",
                    es: "Una acción posterior del Dock sustituyó esta preparación. Vuelve a aplicarla si hace falta."
                )
            }
            return await run(style: nil, remote: nil, directory: nil,
                             custom: package, customID: asset.id,
                             intensity: 0, restoring: false,
                             preparedGeneration: preparedGeneration)
        } catch {
            return failure(
                en: "The custom Dock media could not be prepared. Your Dock was not changed.",
                es: "No se pudo preparar el archivo del Dock. El Dock no se cambió."
            )
        }
    }

    fileprivate func applyRemote(
        _ theme: EagleDockGalleryTheme,
        directory: URL,
        intensity: Double
    ) async -> DockGalleryApplyResult {
        await run(style: nil, remote: theme, directory: directory, intensity: intensity, restoring: false)
    }

    func restore() async -> DockGalleryApplyResult {
        await run(style: nil, remote: nil, directory: nil, restoring: true)
    }

    private func run(
        style: EagleDockGalleryBuiltInTheme?,
        remote: EagleDockGalleryTheme?,
        directory: URL?,
        custom: EagleCustomMediaFramePackage? = nil,
        customID: UUID? = nil,
        intensity: Double = 0.72,
        restoring: Bool,
        preparedGeneration: UInt64? = nil
    ) async -> DockGalleryApplyResult {
        log("request", "action=\(restoring ? "restore" : "apply")")
        guard operationGate.begin(preparedGeneration: preparedGeneration) else {
            return failure(
                en: "A Dock update is already running. Please wait.",
                es: "Ya hay una actualización del Dock en curso. Espera a que termine."
            )
        }
        defer { operationGate.end() }
        let journal = EagleApplyAttemptJournal.shared
        let media: EagleApplyAttemptJournal.Media
        if restoring { media = .restore }
        else if let custom { media = custom.frameCount > 1 ? .customLive : .customStatic }
        else if let remote { media = remote.frameCount > 1 ? .remoteLive : .remoteStatic }
        else { media = .builtIn }
        let attempt = journal.begin(
            action: restoring ? .restore : .apply, media: media,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            executableUUID: EagleExecutableIdentity.currentUUID,
            machine: devicemachine(), systemBuild: eagleSystemBuild() ?? "unknown",
            themeID: remote?.id ?? style.map { "builtin-\($0.rawValue)" } ?? (customID == nil ? "none" : "custom"),
            themeVersion: remote?.version
        )
        var verified = false
        defer { journal.finish(attempt, succeeded: verified) }
        guard !Task.isCancelled else {
            return failure(en: "The Dock action was canceled.", es: "Se canceló la acción del Dock.")
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let position = restoring
            ? EagleGalleryPosition(x: 0, y: 0)
            : EagleGalleryPosition.saved("dock")
        let laraPrepared = manager.preparedSpringBoardAuraAccess != nil
        guard manager.dsready || laraPrepared else {
            return failure(
                en: "Prepare Eagle access before changing the Dock.",
                es: "Prepara el acceso de Eagle antes de cambiar el Dock."
            )
        }
        guard !manager.rcSafetyLocked else {
            return failure(
                en: "Fully close and reopen Eagle before retrying the protected Dock call.",
                es: "Cierra Eagle completamente y vuelve a abrirlo antes de reintentar la llamada protegida del Dock."
            )
        }
        guard !isdebugged() else {
            return failure(
                en: "Open Eagle manually from the Home Screen before applying a Dock theme.",
                es: "Abre Eagle manualmente desde Inicio antes de aplicar un tema del Dock."
            )
        }
        guard (EagleSpringBoardEffectIdentity.supportsRenderer(
            version, surface: .dock, modelIdentifier: devicemachine()
        ) && eagleSupportAssessment().allowsPrepare) || laraPrepared else {
            return failure(
                en: "This iOS version or device has no admitted Dock renderer. Nothing was changed.",
                es: "Esta versión de iOS o dispositivo no tiene un motor del Dock admitido. No se cambió nada."
            )
        }
        let frameReceipt: EagleDockGalleryFrameReceipt?
        if let mediaDirectory = custom?.directory ?? directory {
            let frameCount = custom?.frameCount ?? remote?.frameCount ?? 0
            let expectedSHA256 = custom?.frameSHA256
            let worker = Task.detached(priority: .userInitiated) {
                try EagleDockGalleryFrameReceipt.prepare(
                    directory: mediaDirectory, frameCount: frameCount,
                    expectedSHA256: expectedSHA256
                )
            }
            do {
                frameReceipt = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
            } catch {
                return failure(
                    en: "The Dock frames could not be verified. Your Dock was not changed.",
                    es: "No se pudieron verificar los fotogramas del Dock. El Dock no se cambió."
                )
            }
        } else {
            frameReceipt = nil
        }
        guard !Task.isCancelled else {
            return failure(en: "The Dock action was canceled.", es: "Se canceló la acción del Dock.")
        }
        journal.mark(attempt, phase: .assetsVerified, frames: frameReceipt?.frameCount ?? 0,
                     frameDigests: frameReceipt?.digestString, duration: custom?.duration ?? remote?.duration)
        // lara paints the Dock through its own sealed renderer (no DarkSword
        // RemoteCall). Hand off before the RemoteCall path and reuse the same
        // result-code contract below in applyDockViaLara.
        if let aura = manager.preparedSpringBoardAuraAccess {
            let outcome = await applyDockViaLara(
                aura: aura, frameReceipt: frameReceipt, position: position,
                style: style, remote: remote, customID: customID, custom: custom,
                intensity: intensity, restoring: restoring, journalAttempt: attempt
            )
            verified = outcome.succeeded
            return outcome
        }
        journal.mark(attempt, phase: .targetIdentity, engine: .darkSword)
        let preparation: (RemoteCall?, String?) = await withCheckedContinuation { continuation in
            manager.prepareFreshRemoteCall(process: "SpringBoard", timeout: 20) { process, error in
                continuation.resume(returning: (process, error))
            }
        }
        guard let process = preparation.0 else {
            return failure(
                en: "A fresh SpringBoard session could not be prepared. Nothing changed. \(preparation.1 ?? "")",
                es: "No se pudo preparar una sesión nueva de SpringBoard. Nada cambió. \(preparation.1 ?? "")"
            )
        }
        let operationID = String(UUID().uuidString.prefix(8))
        let label = "Dock Gallery \(operationID)"
        guard !Task.isCancelled,
              manager.beginExclusiveRemoteCall(label: label, expectedSession: process) else {
            return failure(
                en: "Another protected SpringBoard operation is still active.",
                es: "Otra operación protegida de SpringBoard sigue activa."
            )
        }
        defer { manager.endExclusiveRemoteCall(label: label) }

        let targetPID = process.pid
        let currentPID = Self.readSpringBoardPID()
        guard targetPID > 0,
              targetPID == currentPID,
              process.creatingExtraThread else {
            return failure(
                en: "The SpringBoard identity changed before Apply. Nothing was sent.",
                es: "La identidad de SpringBoard cambió antes de Aplicar. No se envió nada."
            )
        }

        let processBox = DockGalleryRemoteCallBox(process)
        let rgb = style?.rgb ?? remote?.rgb ?? (0, 0, 0)
        let mode = Int32(remote == nil && custom == nil ? (style?.rawValue ?? 0) : 35)
        let remoteFrameCount = frameReceipt?.frameCount ?? 0
        let remoteDuration = custom?.duration ?? remote?.duration ?? 0
        let appliedIntensity = EagleStoredThemeValues.intensity(intensity)
        journal.mark(attempt, phase: .nativeCall)
        let response: DockGalleryNativeResponse = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // The package deletes its frame directory in deinit. Retain it
                // until native Apply has finished reading every frame.
                defer { withExtendedLifetime(custom) {} }
                let result = autoreleasepool {
                    eagle_configure_gallery_position(
                        0,
                        position.x,
                        position.y
                    )
                    defer { eagle_configure_gallery_position(0, 0, 0) }
                    eagle_set_dock_gallery_intensity(Int32((appliedIntensity * 100).rounded()))
                    if let frameReceipt {
                        return frameReceipt.directory.path.withCString { path in
                            frameReceipt.digestString.withCString { hashes in
                                guard eagle_configure_remote_dock_gallery(
                                    path, Int32(remoteFrameCount), remoteDuration, hashes
                                ) else { return Int32(-29) }
                                defer { _ = eagle_configure_remote_dock_gallery(nil, 0, 0, nil) }
                                return eagle_set_aura_studio(
                                    processBox.value, rgb.0, rgb.1, rgb.2,
                                    mode, self.dockFlag
                                )
                            }
                        }
                    }
                    _ = eagle_configure_remote_dock_gallery(nil, 0, 0, nil)
                    return eagle_set_aura_studio(
                        processBox.value, rgb.0, rgb.1, rgb.2,
                        mode, self.dockFlag
                    )
                }
                continuation.resume(returning: DockGalleryNativeResponse(
                    result: result,
                    targetPID: targetPID,
                    springBoardPID: Self.readSpringBoardPID(),
                    healthy: processBox.value.isHealthy,
                    timedOut: processBox.value.lastCallTimedOut,
                    error: processBox.value.lastError
                ))
            }
        }
        journal.mark(attempt, phase: .nativeReturned, nativeResult: response.result,
                     pidMatched: response.targetPID == response.springBoardPID)
        log(
            "native.end",
            "action=\(restoring ? "restore" : "apply") result=\(response.result) " +
                "pidMatch=\(response.targetPID == response.springBoardPID) " +
                "healthy=\(response.healthy) timeout=\(response.timedOut) " +
                "transportError=\(response.error?.isEmpty == false)"
        )

        guard response.targetPID == response.springBoardPID else {
            clearVerifiedDock()
            manager.quarantineRemoteCall(
                reason: "SpringBoard restarted during Dock Gallery verification"
            )
            return failure(
                en: "SpringBoard restarted during verification. The theme was not marked as applied.",
                es: "SpringBoard se reinició durante la verificación. El tema no se marcó como aplicado.",
                nativeResult: response.result
            )
        }
        guard response.healthy,
              !response.timedOut,
              response.error?.isEmpty != false else {
            clearVerifiedDock()
            manager.quarantineRemoteCall(
                reason: response.error ?? "Dock Gallery transport became unhealthy"
            )
            return failure(
                en: "The protected Dock call became unhealthy. Fully close and reopen Eagle.",
                es: "La llamada protegida del Dock dejó de estar disponible. Cierra Eagle completamente y vuelve a abrirlo.",
                nativeResult: response.result
            )
        }
        if response.result == -29 {
            return failure(
                en: "Dock frame identity could not be configured. Nothing changed.",
                es: "No se pudo configurar la identidad de los fotogramas del Dock. Nada cambió.",
                nativeResult: response.result
            )
        }
        if response.result == -24 {
            // A failed rollback cannot prove that either the old or new
            // overlay remains visible. Drop the verified badge, retain the
            // imported source for recovery, and require a fresh app session.
            clearVerifiedDock()
            manager.quarantineRemoteCall(reason: "Dock Gallery rollback could not be verified")
            return failure(
                en: "The Dock rollback could not be verified. Open Compatibility to create a diagnostic report, then fully close and reopen Eagle before trying Restore.",
                es: "No se pudo verificar la reversión del Dock. Abre Compatibilidad para crear un informe de diagnóstico, cierra Eagle completamente y vuelve a abrirlo antes de intentar Restaurar.",
                nativeResult: response.result
            )
        }
        if [16, 26].contains(version.majorVersion) && response.result == -20 {
            return failure(
                en: "SpringBoard did not expose the expected Dock host. Nothing was applied. Open Compatibility to create a diagnostic report for this device.",
                es: "SpringBoard no expuso el host esperado del Dock. No se aplicó nada. Abre Compatibilidad para crear un informe de diagnóstico de este dispositivo.",
                nativeResult: response.result
            )
        }
        if [16, 26].contains(version.majorVersion) && response.result == -21 {
            return failure(
                en: "The Dock change failed verification. Open Compatibility to create a diagnostic report, then try a different theme or Restore.",
                es: "El cambio del Dock no pasó la verificación. Abre Compatibilidad para crear un informe de diagnóstico y luego prueba otro tema o Restaurar.",
                nativeResult: response.result
            )
        }
        if [16, 26].contains(version.majorVersion) && response.result == -19 {
            // The previous pair may have been reattached, but that is not a
            // verified Restore receipt after an unhealthy remote operation.
            clearVerifiedDock()
            manager.quarantineRemoteCall(reason: "Dock Gallery restore could not be verified")
            return failure(
                en: "SpringBoard did not verify Dock restoration. Open Compatibility to create a diagnostic report, then fully close and reopen Eagle before retrying.",
                es: "SpringBoard no verificó la restauración del Dock. Abre Compatibilidad para crear un informe de diagnóstico, cierra Eagle completamente y vuelve a abrirlo antes de reintentar.",
                nativeResult: response.result
            )
        }
        guard response.result >= 0 else {
            return failure(
                en: "The Dock theme returned result \(response.result) and was not applied.",
                es: "El tema del Dock devolvió el resultado \(response.result) y no se aplicó.",
                nativeResult: response.result
            )
        }
        let flags = UInt32(bitPattern: response.result)
        // The native restore contract returns zero rather than Apply's flags.
        let verifiedResult = restoring ? response.result == 0 : flags & dockFlag == dockFlag
        guard verifiedResult else {
            clearVerifiedDock()
            return failure(
                en: "SpringBoard returned without verifying the Dock surface.",
                es: "SpringBoard terminó sin verificar la superficie del Dock.",
                nativeResult: response.result
            )
        }

        if restoring {
            verified = true
            clearVerifiedDock(springBoardPID: response.springBoardPID)
            log("verified", "action=restore result=\(response.result) receipt=surface-readback")
            if [16, 26].contains(version.majorVersion) {
                return DockGalleryApplyResult(
                    succeeded: true,
                    message: EagleLocalization.text(
                        en: "SpringBoard reported Dock restoration. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                        es: "SpringBoard informó que restauró el Dock. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
                    )
                )
            }
            return DockGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "The Dock artwork was removed.",
                    es: "Se quitó el arte del Dock."
                )
            )
        }
        guard style != nil || remote != nil || customID != nil else {
            return failure(en: "No theme was selected.", es: "No se seleccionó ningún tema.",
                           nativeResult: response.result)
        }
        if let style {
            persistVerified(style, springBoardPID: response.springBoardPID)
        } else if let remote {
            persistVerified(remote, springBoardPID: response.springBoardPID)
        } else if let customID {
            persistVerified(customID: customID, springBoardPID: response.springBoardPID)
        }
        UserDefaults.standard.set(appliedIntensity, forKey: "eagle.dockGallery.appliedGlowIntensity")
        verified = true
        log("verified", "action=apply result=\(response.result) receipt=surface-readback")
        if [16, 26].contains(version.majorVersion) {
            return DockGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "SpringBoard reported the Dock change. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                    es: "SpringBoard informó el cambio del Dock. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
                )
            )
        }
        let title = style?.title ?? remote?.localizedTitle ?? EagleLocalization.text(en: "Custom media", es: "Archivo propio")
        return DockGalleryApplyResult(
            succeeded: true,
            message: EagleLocalization.text(
                en: "\(title) was applied behind the Dock apps.",
                es: "\(title) se aplicó detrás de las apps del Dock."
            )
        )
    }

    /// Dock Gallery through the prepared lara engine. lara serializes each apply
    /// through its own native-operation lease and VFS gate (inside the door), so
    /// there is no RemoteCall session to reserve and no transport-health field to
    /// read; verification is the SpringBoard pid read back through lara plus the
    /// same result-code contract the DarkSword path uses. The iOS 16/26-only
    /// diagnostic branches do not apply on the iOS releases lara runs on.
    private func applyDockViaLara(
        aura: any EagleSpringBoardAuraAccess,
        frameReceipt: EagleDockGalleryFrameReceipt?,
        position: EagleGalleryPosition,
        style: EagleDockGalleryBuiltInTheme?,
        remote: EagleDockGalleryTheme?,
        customID: UUID?,
        custom: EagleCustomMediaFramePackage?,
        intensity: Double,
        restoring: Bool,
        journalAttempt: String?
    ) async -> DockGalleryApplyResult {
        let rgb = style?.rgb ?? remote?.rgb ?? (0, 0, 0)
        let mode = Int32(remote == nil && custom == nil ? (style?.rawValue ?? 0) : 35)
        let remoteFrameCount = Int32(frameReceipt?.frameCount ?? 0)
        let remoteDuration = custom?.duration ?? remote?.duration ?? 0
        let appliedIntensity = EagleStoredThemeValues.intensity(intensity)
        let intensityPercent = Int32((appliedIntensity * 100).rounded())
        let framePath = frameReceipt?.directory.path
        let frameHashes = frameReceipt?.digestString

        EagleApplyAttemptJournal.shared.mark(journalAttempt, phase: .targetIdentity, engine: .lara)
        let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
        guard targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID else {
            return failure(
                en: "SpringBoard was unavailable through the prepared engine. Nothing was changed.",
                es: "SpringBoard no estaba disponible por el motor preparado. No se cambió nada."
            )
        }
        let auraBox = EagleSpringBoardAuraAccessBox(aura)
        let px = Double(position.x)
        let py = Double(position.y)
        let dockFlagValue = dockFlag
        EagleApplyAttemptJournal.shared.mark(journalAttempt, phase: .nativeCall)
        let result: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // The package deletes its frame directory in deinit. Retain it
                // until the door has finished reading every frame.
                defer { withExtendedLifetime(custom) {} }
                let r = auraBox.value.applyDockGallery(
                    x: px, y: py,
                    dockIntensityPercent: intensityPercent,
                    framePath: framePath, frameCount: remoteFrameCount,
                    frameDuration: remoteDuration, frameHashes: frameHashes,
                    red: rgb.0, green: rgb.1, blue: rgb.2, mode: mode, flags: dockFlagValue
                )
                continuation.resume(returning: r)
            }
        }
        EagleApplyAttemptJournal.shared.mark(journalAttempt, phase: .nativeReturned, nativeResult: result)
        let springBoardPID = EagleAuraStudioAccess.currentSpringBoardPID()
        EagleApplyAttemptJournal.shared.mark(journalAttempt, phase: .identityChecked,
                                            pidMatched: targetPID == springBoardPID)
        log("native.end", "action=\(restoring ? "restore" : "apply") engine=lara result=\(result) target=\(targetPID) current=\(springBoardPID)")

        guard targetPID == springBoardPID else {
            clearVerifiedDock()
            return failure(
                en: "SpringBoard restarted during verification. The theme was not marked as applied.",
                es: "SpringBoard se reinició durante la verificación. El tema no se marcó como aplicado.",
                nativeResult: result
            )
        }
        if result == -29 {
            return failure(
                en: "Dock frame identity could not be configured. Nothing changed.",
                es: "No se pudo configurar la identidad de los fotogramas del Dock. Nada cambió.",
                nativeResult: result
            )
        }
        guard result >= 0 else {
            return failure(
                en: "The Dock theme returned result \(result) and was not applied.",
                es: "El tema del Dock devolvió el resultado \(result) y no se aplicó.",
                nativeResult: result
            )
        }
        let flags = UInt32(bitPattern: result)
        let verifiedResult = restoring ? result == 0 : flags & dockFlag == dockFlag
        guard verifiedResult else {
            clearVerifiedDock()
            return failure(
                en: "SpringBoard returned without verifying the Dock surface.",
                es: "SpringBoard terminó sin verificar la superficie del Dock.",
                nativeResult: result
            )
        }
        if restoring {
            clearVerifiedDock(springBoardPID: springBoardPID)
            log("verified", "action=restore engine=lara result=\(result)")
            return DockGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(en: "The Dock artwork was removed.", es: "Se quitó el arte del Dock.")
            )
        }
        guard style != nil || remote != nil || customID != nil else {
            return failure(en: "No theme was selected.", es: "No se seleccionó ningún tema.", nativeResult: result)
        }
        if let style {
            persistVerified(style, springBoardPID: springBoardPID)
        } else if let remote {
            persistVerified(remote, springBoardPID: springBoardPID)
        } else if let customID {
            persistVerified(customID: customID, springBoardPID: springBoardPID)
        }
        UserDefaults.standard.set(appliedIntensity, forKey: "eagle.dockGallery.appliedGlowIntensity")
        log("verified", "action=apply engine=lara result=\(result)")
        let title = style?.title ?? remote?.localizedTitle ?? EagleLocalization.text(en: "Custom media", es: "Archivo propio")
        return DockGalleryApplyResult(
            succeeded: true,
            message: EagleLocalization.text(
                en: "\(title) was applied behind the Dock apps.",
                es: "\(title) se aplicó detrás de las apps del Dock."
            )
        )
    }

    private func persistVerified(
        _ style: EagleDockGalleryBuiltInTheme,
        springBoardPID: Int32
    ) {
        let defaults = UserDefaults.standard
        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        var flags = savedPID == Int(springBoardPID)
            ? EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
            : 0
        flags |= dockFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        defaults.set(style.rawValue, forKey: "eagle.auraStudio.activeDockMode")
        defaults.set(style.rawValue, forKey: "eagle.dockGallery.activeStyle")
        defaults.set(style.rawValue, forKey: "eagle.dockGallery.selectedStyle")
        defaults.set(Int(style.rgb.0), forKey: "eagle.auraStudio.activeDockRed")
        defaults.set(Int(style.rgb.1), forKey: "eagle.auraStudio.activeDockGreen")
        defaults.set(Int(style.rgb.2), forKey: "eagle.auraStudio.activeDockBlue")
        defaults.removeObject(forKey: "eagle.dockGallery.activeRemoteID")
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: dockFlag, defaults: defaults)
    }

    private func persistVerified(
        _ theme: EagleDockGalleryTheme,
        springBoardPID: Int32
    ) {
        let defaults = UserDefaults.standard
        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        var flags = savedPID == Int(springBoardPID)
            ? EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
            : 0
        flags |= dockFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        defaults.set(35, forKey: "eagle.auraStudio.activeDockMode")
        defaults.set(0, forKey: "eagle.dockGallery.activeStyle")
        defaults.set(theme.id, forKey: "eagle.dockGallery.activeRemoteID")
        EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: dockFlag, defaults: defaults)
        defaults.set(Int(theme.rgb.0), forKey: "eagle.auraStudio.activeDockRed")
        defaults.set(Int(theme.rgb.1), forKey: "eagle.auraStudio.activeDockGreen")
        defaults.set(Int(theme.rgb.2), forKey: "eagle.auraStudio.activeDockBlue")
    }

    private func persistVerified(customID: UUID, springBoardPID: Int32) {
        let defaults = UserDefaults.standard
        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        var flags = savedPID == Int(springBoardPID)
            ? EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
            : 0
        flags |= dockFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        defaults.set(35, forKey: "eagle.auraStudio.activeDockMode")
        defaults.set(0, forKey: "eagle.dockGallery.activeStyle")
        defaults.removeObject(forKey: "eagle.dockGallery.activeRemoteID")
        EagleCustomMediaActiveIdentity.markVerified(
            id: customID,
            surface: .dock,
            springBoardPID: springBoardPID,
            defaults: defaults
        )
        defaults.set(0, forKey: "eagle.auraStudio.activeDockRed")
        defaults.set(0, forKey: "eagle.auraStudio.activeDockGreen")
        defaults.set(0, forKey: "eagle.auraStudio.activeDockBlue")
    }

    private func clearVerifiedDock(springBoardPID: Int32? = nil) {
        let defaults = UserDefaults.standard
        var flags = EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
        flags &= ~dockFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(0, forKey: "eagle.auraStudio.activeDockMode")
        defaults.set(0, forKey: "eagle.dockGallery.activeStyle")
        defaults.removeObject(forKey: "eagle.dockGallery.activeRemoteID")
        // Keep the imported source after an uncertain native result; it is
        // released only when Restore has a verified SpringBoard receipt.
        if springBoardPID != nil {
            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: dockFlag, defaults: defaults)
        }
        if flags == 0 {
            defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        } else if let springBoardPID {
            defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        }
    }

    private func failure(en: String, es: String, nativeResult: Int32? = nil) -> DockGalleryApplyResult {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        let build = String((eagleSystemBuild() ?? "unknown").prefix(24))
        log(
            "failure",
            "surface=dock ios=\(os) build=\(build) " +
                "native=\(nativeResult.map { String($0) } ?? "not-invoked") " +
                "verification=\(nativeResult == nil ? "not-run" : "failed")"
        )
        return DockGalleryApplyResult(
            succeeded: false,
            message: EagleLocalization.text(en: en, es: es)
        )
    }

    nonisolated private static func readSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    private func log(_ stage: String, _ detail: String) {
        globallogger.log("(eagle.dock.gallery) stage=\(stage) \(detail)")
    }
}

/// Transitional adapter: Eagle owns the call boundary while the existing
/// protected executor continues to perform the operation without changes.
@MainActor
struct CurrentDockGalleryPort: EagleDockGalleryPort {
    func applyRemote(
        _ request: EagleDockGalleryApplyRequest
    ) async -> EagleDockGalleryOutcome {
        let result = await DockGalleryExecutor.shared.applyRemote(
            request.theme,
            directory: request.directory,
            intensity: request.intensity
        )
        return EagleDockGalleryOutcome(
            succeeded: result.succeeded,
            message: result.message
        )
    }

    func restore() async -> EagleDockGalleryOutcome {
        let result = await DockGalleryExecutor.shared.restore()
        return EagleDockGalleryOutcome(
            succeeded: result.succeeded,
            message: result.message
        )
    }
}
