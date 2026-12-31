import Foundation
import UIKit

private final class IslandGalleryRemoteCallBox: @unchecked Sendable {
    let value: RemoteCall

    init(_ value: RemoteCall) {
        self.value = value
    }
}

private struct IslandGalleryNativeResponse: @unchecked Sendable {
    let result: Int32
    let targetPID: Int32
    let springBoardPID: Int32
    let healthy: Bool
    let timedOut: Bool
    let error: String?
}

struct IslandGalleryApplyResult {
    let succeeded: Bool
    let message: String
}

/// A prepared custom asset may finish after a later Restore or Apply. Keep
/// that older preparation from starting another native transaction.
@MainActor
struct EagleGalleryOperationGate {
    private(set) var generation: UInt64 = 0
    private(set) var isRunning = false

    func isCurrent(_ preparedGeneration: UInt64) -> Bool {
        generation == preparedGeneration
    }

    mutating func beginPreparation() -> UInt64? {
        guard !isRunning else { return nil }
        generation &+= 1
        return generation
    }

    mutating func begin(preparedGeneration: UInt64? = nil) -> Bool {
        guard !isRunning else { return false }
        if let preparedGeneration, preparedGeneration != generation { return false }
        isRunning = true
        generation &+= 1
        return true
    }

    mutating func end() {
        isRunning = false
    }
}

/// Runs the same isolated, one-surface native transaction as Aura Studio.
/// Gallery styles differ by native mode/asset, halo color and user-selected
/// shadow strength; every style is installed and read back by one verifier.
@MainActor
final class IslandGalleryExecutor {
    static let shared = IslandGalleryExecutor()

    private let manager = EagleAccessManager.shared
    private let islandFlag: UInt32 = 1
    private let supportedFlags: UInt32 = 1 | (1 << 5)
    private var operationGate = EagleGalleryOperationGate()

    private init() {}

    func apply(_ style: IslandGalleryStyle, shadowIntensity: Double) async -> IslandGalleryApplyResult {
        await run(style: style, restoring: false, shadowIntensity: shadowIntensity)
    }

    func applyLive(_ theme: IslandLiveTheme, shadowIntensity: Double) async -> IslandGalleryApplyResult {
        await run(
            style: .singularityLive,
            restoring: false,
            liveTheme: theme,
            shadowIntensity: shadowIntensity
        )
    }

    func applyCustom(_ asset: EagleCustomMediaAsset) async -> IslandGalleryApplyResult {
        guard asset.surface == .island else {
            return failure(en: "Choose an Island photo or video.", es: "Elige una foto o un video para Island.")
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard (EagleSpringBoardEffectIdentity.supportsRenderer(
            version, surface: .island,
            modelIdentifier: EagleDynamicIslandCompatibility.current.modelIdentifier
        ) && eagleSupportAssessment().allowsPrepare)
              || manager.preparedSpringBoardAuraAccess != nil else {
            return failure(
                en: "This iOS version or device has no admitted Island renderer. Nothing was changed.",
                es: "Esta versión de iOS o dispositivo no tiene un motor Island admitido. No se cambió nada."
            )
        }
        guard !Task.isCancelled else {
            return failure(
                en: "A newer Island action replaced this media preparation. Apply it again if needed.",
                es: "Una acción posterior de Island sustituyó esta preparación. Vuelve a aplicarla si hace falta."
            )
        }
        guard let preparedGeneration = operationGate.beginPreparation() else {
            return failure(en: "An Island update is already running. Please wait.",
                           es: "Ya hay una actualización de Island en curso. Espera a que termine.")
        }
        do {
            let source = try EagleCustomMediaLibrary.shared.verifiedMediaURL(for: asset)
            let package = try await EagleCustomMediaFrameRenderer.prepare(asset: asset, source: source)
            guard !Task.isCancelled, operationGate.isCurrent(preparedGeneration) else {
                return failure(
                    en: "A newer Island action replaced this media preparation. Apply it again if needed.",
                    es: "Una acción posterior de Island sustituyó esta preparación. Vuelve a aplicarla si hace falta."
                )
            }
            return await run(style: .singularityLive, restoring: false,
                             custom: package, customID: asset.id,
                             shadowIntensity: 0, preparedGeneration: preparedGeneration)
        } catch {
            return failure(
                en: "The custom Island media could not be prepared. Your Island was not changed.",
                es: "No se pudo preparar el archivo de Island. Island no se cambió."
            )
        }
    }

    func restore() async -> IslandGalleryApplyResult {
        await run(style: nil, restoring: true)
    }

    private func run(
        style: IslandGalleryStyle?,
        restoring: Bool,
        liveTheme: IslandLiveTheme? = nil,
        custom: EagleCustomMediaFramePackage? = nil,
        customID: UUID? = nil,
        shadowIntensity: Double = 0.72,
        preparedGeneration: UInt64? = nil
    ) async -> IslandGalleryApplyResult {
        // Views can disappear and be reopened while a package is downloading.
        // The singleton owns the lock across every suspension, not just the UI.
        guard operationGate.begin(preparedGeneration: preparedGeneration) else {
            return failure(en: "An Island update is already running. Please wait.",
                           es: "Ya hay una actualización de Island en curso. Espera a que termine.")
        }
        defer { operationGate.end() }
        let journal = EagleApplyAttemptJournal.shared
        let media: EagleApplyAttemptJournal.Media
        if restoring { media = .restore }
        else if let custom { media = custom.frameCount > 1 ? .customLive : .customStatic }
        else { media = liveTheme == nil ? .builtIn : .remoteLive }
        let attempt = journal.begin(
            action: restoring ? .restore : .apply, media: media,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            executableUUID: EagleExecutableIdentity.currentUUID,
            machine: devicemachine(), systemBuild: eagleSystemBuild() ?? "unknown",
            themeID: liveTheme?.id ?? style.map { "builtin-\($0.rawValue)" } ?? (customID == nil ? "none" : "custom"),
            surface: .islandGallery
        )
        var verified = false
        defer { journal.finish(attempt, succeeded: verified) }
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else {
            return failure(en: "Return to Eagle before applying a theme.",
                           es: "Vuelve a Eagle antes de aplicar un tema.")
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        log("request", "action=\(restoring ? "restore" : "apply")")
        let position = restoring
            ? GalleryPosition(x: 0, y: 0)
            : GalleryPosition.saved("island")
        let compatibility = EagleDynamicIslandCompatibility.current

        let laraPrepared = manager.preparedSpringBoardAuraAccess != nil
        guard manager.dsready || laraPrepared else {
            return failure(
                en: "Prepare Eagle access before changing Dynamic Island.",
                es: "Prepara el acceso de Eagle antes de cambiar Dynamic Island."
            )
        }
        guard !manager.rcSafetyLocked else {
            return failure(
                en: "The protected call channel is safety locked. Fully close and reopen Eagle before retrying.",
                es: "El canal protegido está bloqueado por seguridad. Cierra Eagle completamente y vuelve a abrirlo antes de reintentar."
            )
        }
        guard !isdebugged() else {
            return failure(
                en: "Stop the Xcode run and open Eagle manually from the Home Screen before applying a style.",
                es: "Detén la ejecución de Xcode y abre Eagle manualmente desde Inicio antes de aplicar un estilo."
            )
        }
        guard (EagleSpringBoardEffectIdentity.supportsRenderer(
            version, surface: .island,
            modelIdentifier: compatibility.modelIdentifier
        ) && eagleSupportAssessment().allowsPrepare) || laraPrepared else {
            return failure(
                en: "This iOS version or device has no admitted Island renderer. Nothing was changed.",
                es: "Esta versión de iOS o dispositivo no tiene un motor Island admitido. No se cambió nada."
            )
        }
        guard compatibility.canAttemptLiveIslandAura else {
            return failure(
                en: "This physical iPhone does not expose a verified Dynamic Island host.",
                es: "Este iPhone físico no expone un host verificado de Dynamic Island."
            )
        }
        if !restoring {
            guard style != nil,
                  EagleFeaturePolicy.allows(.auraRainbow) else {
                return failure(
                    en: "Island Gallery requires the same feature level as advanced Island styles.",
                    es: "Galería Island requiere el mismo nivel de funciones que los estilos avanzados de Island."
                )
            }
        }

        let livePackage: EagleIslandLiveFrameReceipt?
        if let custom, !restoring {
            livePackage = EagleIslandLiveFrameReceipt(
                directory: custom.directory, frameSHA256: custom.frameSHA256
            )
        } else if style == .singularityLive && !restoring {
            do {
                livePackage = try await EagleIslandGalleryPackage.prepareVerified(
                    theme: liveTheme, log: EagleAppDiagnostics.log
                )
            } catch {
                return failure(
                    en: "The Island video could not be downloaded or verified. Your current Island was not changed.",
                    es: "No se pudo descargar o verificar el video de Island. Tu Island actual no se cambió."
                )
            }
        } else {
            livePackage = nil
        }
        guard livePackage == nil || livePackage?.digestString != nil else {
            return failure(
                en: "Island frame identity is incomplete. Your Island was not changed.",
                es: "La identidad de los fotogramas Island está incompleta. Island no se cambió."
            )
        }

        guard !Task.isCancelled, UIApplication.shared.applicationState == .active,
              manager.dsready || laraPrepared, !manager.rcSafetyLocked else {
            return failure(en: "The theme is ready. Return to Eagle and apply it again.",
                           es: "El tema está listo. Vuelve a Eagle y aplícalo de nuevo.")
        }

        // lara paints Island through its own sealed renderer (no DarkSword
        // RemoteCall). Hand off with the frames already prepared above.
        journal.mark(attempt, phase: .assetsVerified, frames: livePackage == nil ? 0 : 17,
                     frameDigests: livePackage?.digestString,
                     duration: livePackage == nil ? nil : (custom?.duration ?? 17.0 / 6.0))
        if let aura = manager.preparedSpringBoardAuraAccess {
            let outcome = await applyIslandViaLara(
                aura: aura, livePackage: livePackage, position: position,
                style: style, liveTheme: liveTheme, customID: customID, custom: custom,
                shadowIntensity: shadowIntensity, restoring: restoring, journalAttempt: attempt
            )
            verified = outcome.succeeded
            return outcome
        }

        let operationID = String(UUID().uuidString.prefix(8))
        log(
            "begin",
            "op=\(operationID) action=\(restoring ? "restore" : "apply") " +
                "mode=\(style?.rawValue ?? 0) source=\(customID == nil ? (liveTheme == nil ? "built-in" : "catalog") : "imported") " +
                "device=\(compatibility.modelIdentifier) " +
                "display=\(AuraStudioDisplayGeometry.current.isDisplayZoomed ? "zoomed" : "standard")"
        )

        journal.mark(attempt, phase: .targetIdentity, engine: .darkSword)
        let preparation: (RemoteCall?, String?) = await withCheckedContinuation { continuation in
            manager.prepareFreshRemoteCall(process: "SpringBoard", timeout: 20) { process, error in
                continuation.resume(returning: (process, error))
            }
        }
        guard let process = preparation.0 else {
            return failure(
                en: "A fresh SpringBoard session could not be prepared. Nothing was changed. \(preparation.1 ?? "")",
                es: "No se pudo preparar una sesión nueva de SpringBoard. No se cambió nada. \(preparation.1 ?? "")"
            )
        }

        let label = "Island Gallery \(operationID)"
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
                en: "The SpringBoard session identity changed before Apply. Nothing was sent.",
                es: "La identidad de la sesión de SpringBoard cambió antes de Aplicar. No se envió nada."
            )
        }

        let processBox = IslandGalleryRemoteCallBox(process)
        let mode = Int32(style?.rawValue ?? 0)
        let rgb = liveTheme?.rgb ?? style?.rgb ?? (red: 0, green: 0, blue: 0)
        let requestedFlag = islandFlag
        let requestedShadowIntensity = Int32(
            (min(max(shadowIntensity.isFinite ? shadowIntensity : 0.72, 0), 1) * 100).rounded()
        )
        journal.mark(attempt, phase: .nativeCall)
        let response: IslandGalleryNativeResponse = await withCheckedContinuation { continuation in
            let workItem = DispatchWorkItem {
                // The package deletes its frame directory in deinit. Keep its
                // owner through both poster and Live reads, then release it.
                defer { withExtendedLifetime(custom) {} }
                let nativeResult = autoreleasepool {
                    eagle_configure_gallery_position(
                        1,
                        position.x,
                        position.y
                    )
                    defer { eagle_configure_gallery_position(1, 0, 0) }
                    let configured: Bool
                    if let livePackage, let digestString = livePackage.digestString {
                        configured = livePackage.directory.path.withCString { path in
                            digestString.withCString { hashes in
                                eagle_configure_island_live_gallery(path, hashes)
                            }
                        }
                    } else {
                        configured = eagle_configure_island_live_gallery(nil, nil)
                    }
                    defer { _ = eagle_configure_island_live_gallery(nil, nil) }
                    guard configured else { return Int32(-29) }
                    eagle_set_island_gallery_shadow_intensity(requestedShadowIntensity)
                    return eagle_set_aura_studio(
                        processBox.value,
                        rgb.red,
                        rgb.green,
                        rgb.blue,
                        mode,
                        requestedFlag
                    )
                }
                continuation.resume(returning: IslandGalleryNativeResponse(
                    result: nativeResult,
                    targetPID: targetPID,
                    springBoardPID: Self.readSpringBoardPID(),
                    healthy: processBox.value.isHealthy,
                    timedOut: processBox.value.lastCallTimedOut,
                    error: processBox.value.lastError
                ))
            }
            DispatchQueue.global(qos: .userInitiated).async(execute: workItem)
        }
        journal.mark(attempt, phase: .nativeReturned, nativeResult: response.result,
                     pidMatched: response.targetPID == response.springBoardPID)
        log(
            "native.end",
            "op=\(operationID) result=\(response.result) target=\(response.targetPID) " +
                "current=\(response.springBoardPID) healthy=\(response.healthy) " +
                "timeout=\(response.timedOut) transportError=\(response.error?.isEmpty == false)"
        )

        guard response.targetPID == response.springBoardPID else {
            clearVerifiedIsland()
            manager.quarantineRemoteCall(reason: "SpringBoard restarted during Island Gallery verification")
            return failure(
                en: "SpringBoard restarted during verification. The style was not reported as applied.",
                es: "SpringBoard se reinició durante la verificación. El estilo no se marcó como aplicado.",
                nativeResult: response.result
            )
        }
        guard response.healthy,
              !response.timedOut,
              response.error?.isEmpty != false else {
            clearVerifiedIsland()
            manager.quarantineRemoteCall(
                reason: response.error ?? "Island Gallery transport became unhealthy"
            )
            return failure(
                en: "The protected call channel became unhealthy. Fully close and reopen Eagle before retrying.",
                es: "El canal protegido dejó de estar disponible. Cierra Eagle completamente y vuelve a abrirlo antes de reintentar.",
                nativeResult: response.result
            )
        }
        if response.result == -29 {
            return failure(
                en: "Island frame identity could not be configured. Nothing was changed.",
                es: "No se pudo configurar la identidad de Island. No se cambió nada.",
                nativeResult: response.result
            )
        }
        if response.result == -12 {
            return failure(
                en: "The new Island could not be read back safely, so Eagle removed it and preserved the previous verified Island. You may retry without restarting.",
                es: "No se pudo verificar la Island nueva, así que Eagle la eliminó y conservó la Island verificada anterior. Puedes reintentar sin reiniciar.",
                nativeResult: response.result
            )
        }
        if [-2, -17, -20].contains(response.result) {
            return failure(
                en: "SpringBoard did not expose the verified Island surface in its current state. Nothing was changed.",
                es: "SpringBoard no expuso la superficie Island verificada en su estado actual. Nada cambió.",
                nativeResult: response.result
            )
        }
        guard response.result >= 0 else {
            clearVerifiedIsland()
            manager.quarantineRemoteCall(
                reason: "Island Gallery returned unverified result \(response.result)"
            )
            return failure(
                en: "Native Apply returned unverified result \(response.result). Fully close and reopen Eagle before retrying.",
                es: "Aplicar devolvió el resultado no verificado \(response.result). Cierra Eagle completamente y vuelve a abrirlo antes de reintentar.",
                nativeResult: response.result
            )
        }

        let flags = UInt32(bitPattern: response.result)
        // Restore returns zero; Apply returns verified surface flags. Requiring
        // an Apply flag after a successful restore incorrectly safety-locks it.
        let verifiedResult = restoring ? response.result == 0 : flags & islandFlag == islandFlag
        guard verifiedResult else {
            clearVerifiedIsland()
            manager.quarantineRemoteCall(reason: "Island Gallery did not verify its requested host")
            return failure(
                en: "SpringBoard returned without verifying Dynamic Island.",
                es: "SpringBoard terminó sin verificar Dynamic Island.",
                nativeResult: response.result
            )
        }

        if restoring {
            verified = true
            clearVerifiedIsland(springBoardPID: response.springBoardPID)
            log("verified", "action=restore result=\(response.result) receipt=surface-readback")
            if [16, 26].contains(version.majorVersion) {
                return IslandGalleryApplyResult(
                    succeeded: true,
                    message: EagleLocalization.text(
                        en: "SpringBoard reported Island restoration. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                        es: "SpringBoard informó que restauró Island. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
                    )
                )
            }
            return IslandGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "The original Dynamic Island appearance was restored and verified.",
                    es: "Se restauró y verificó la apariencia original de Dynamic Island."
                )
            )
        }
        guard let style else {
            return failure(en: "No style was selected.", es: "No se seleccionó ningún estilo.",
                           nativeResult: response.result)
        }
        persistVerified(
            style: style,
            springBoardPID: response.springBoardPID,
            liveTheme: liveTheme,
            customID: customID,
            shadowIntensity: Double(requestedShadowIntensity) / 100.0
        )
        verified = true
        log("verified", "action=apply result=\(response.result) receipt=surface-readback")
        if [16, 26].contains(version.majorVersion) {
            return IslandGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "SpringBoard reported the Island change. Check the visible result on your device. If it differs, open Compatibility to create a diagnostic report.",
                    es: "SpringBoard informó el cambio de Island. Comprueba el resultado visible en tu dispositivo. Si es distinto, abre Compatibilidad para crear un informe de diagnóstico."
                )
            )
        }
        let title = customID == nil
            ? (liveTheme.map { EagleLocalization.text(en: $0.title, es: $0.titleES) } ?? style.title)
            : EagleLocalization.text(en: "Custom media", es: "Archivo propio")
        if style == .singularityLive && UIAccessibility.isReduceMotionEnabled {
            return IslandGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "\(title) was applied as a still image because Reduce Motion is enabled.",
                    es: "\(title) se aplicó como imagen fija porque Reducir movimiento está activado."
                )
            )
        }
        if style == .singularityLive {
            return IslandGalleryApplyResult(succeeded: true, message: EagleLocalization.text(
                en: "\(title) was applied with Live playback.",
                es: "\(title) se aplicó con reproducción Live."
            ))
        }
        return IslandGalleryApplyResult(
            succeeded: true,
            message: EagleLocalization.text(
                en: "\(style.title) was applied and verified with its \(haloName(for: style)) halo.",
                es: "\(style.title) se aplicó y verificó con su halo \(haloName(for: style))."
            )
        )
    }

    /// Island Gallery through the prepared lara engine. Same contract as the
    /// DarkSword path minus the RemoteCall transport-health checks (lara has no
    /// such session; it serializes inside the door through its lease + VFS gate),
    /// and minus the iOS 16/26-only diagnostic branches, which do not apply on the
    /// iOS releases lara runs on. Verification is the pid read back through lara
    /// plus the same result-code contract.
    private func applyIslandViaLara(
        aura: any EagleSpringBoardAuraAccess,
        livePackage: EagleIslandLiveFrameReceipt?,
        position: GalleryPosition,
        style: IslandGalleryStyle?,
        liveTheme: IslandLiveTheme?,
        customID: UUID?,
        custom: EagleCustomMediaFramePackage?,
        shadowIntensity: Double,
        restoring: Bool,
        journalAttempt: String?
    ) async -> IslandGalleryApplyResult {
        let mode = Int32(style?.rawValue ?? 0)
        let rgb = liveTheme?.rgb ?? style?.rgb ?? (red: 0, green: 0, blue: 0)
        let requestedShadowIntensity = Int32(
            (min(max(shadowIntensity.isFinite ? shadowIntensity : 0.72, 0), 1) * 100).rounded()
        )
        let framePath = livePackage?.directory.path
        let frameHashes = livePackage?.digestString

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
        let islandFlagValue = islandFlag
        EagleApplyAttemptJournal.shared.mark(journalAttempt, phase: .nativeCall)
        let result: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { withExtendedLifetime(custom) {} }
                let r = auraBox.value.applyIslandGallery(
                    x: px, y: py,
                    shadowPercent: requestedShadowIntensity,
                    framePath: framePath, frameHashes: frameHashes,
                    red: rgb.red, green: rgb.green, blue: rgb.blue, mode: mode, flags: islandFlagValue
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
            clearVerifiedIsland()
            return failure(
                en: "SpringBoard restarted during verification. The style was not reported as applied.",
                es: "SpringBoard se reinició durante la verificación. El estilo no se marcó como aplicado.",
                nativeResult: result
            )
        }
        if result == -29 {
            return failure(
                en: "Island frame identity could not be configured. Nothing was changed.",
                es: "No se pudo configurar la identidad de Island. No se cambió nada.",
                nativeResult: result
            )
        }
        if result == -12 {
            return failure(
                en: "The new Island could not be read back safely, so Eagle removed it and preserved the previous verified Island. You may retry without restarting.",
                es: "No se pudo verificar la Island nueva, así que Eagle la eliminó y conservó la Island verificada anterior. Puedes reintentar sin reiniciar.",
                nativeResult: result
            )
        }
        if [-2, -17, -20].contains(result) {
            return failure(
                en: "SpringBoard did not expose the verified Island surface in its current state. Nothing was changed.",
                es: "SpringBoard no expuso la superficie Island verificada en su estado actual. Nada cambió.",
                nativeResult: result
            )
        }
        guard result >= 0 else {
            clearVerifiedIsland()
            return failure(
                en: "Native Apply returned unverified result \(result). Fully close and reopen Eagle before retrying.",
                es: "Aplicar devolvió el resultado no verificado \(result). Cierra Eagle completamente y vuelve a abrirlo antes de reintentar.",
                nativeResult: result
            )
        }
        let flags = UInt32(bitPattern: result)
        let verifiedResult = restoring ? result == 0 : flags & islandFlag == islandFlag
        guard verifiedResult else {
            clearVerifiedIsland()
            return failure(
                en: "SpringBoard returned without verifying Dynamic Island.",
                es: "SpringBoard terminó sin verificar Dynamic Island.",
                nativeResult: result
            )
        }
        if restoring {
            clearVerifiedIsland(springBoardPID: springBoardPID)
            log("verified", "action=restore engine=lara result=\(result)")
            return IslandGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "The original Dynamic Island appearance was restored and verified.",
                    es: "Se restauró y verificó la apariencia original de Dynamic Island."
                )
            )
        }
        guard let style else {
            return failure(en: "No style was selected.", es: "No se seleccionó ningún estilo.", nativeResult: result)
        }
        persistVerified(
            style: style,
            springBoardPID: springBoardPID,
            liveTheme: liveTheme,
            customID: customID,
            shadowIntensity: Double(requestedShadowIntensity) / 100.0
        )
        log("verified", "action=apply engine=lara result=\(result)")
        let title = customID == nil
            ? (liveTheme.map { EagleLocalization.text(en: $0.title, es: $0.titleES) } ?? style.title)
            : EagleLocalization.text(en: "Custom media", es: "Archivo propio")
        if style == .singularityLive && UIAccessibility.isReduceMotionEnabled {
            return IslandGalleryApplyResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "\(title) was applied as a still image because Reduce Motion is enabled.",
                    es: "\(title) se aplicó como imagen fija porque Reducir movimiento está activado."
                )
            )
        }
        if style == .singularityLive {
            return IslandGalleryApplyResult(succeeded: true, message: EagleLocalization.text(
                en: "\(title) was applied with Live playback.",
                es: "\(title) se aplicó con reproducción Live."
            ))
        }
        return IslandGalleryApplyResult(
            succeeded: true,
            message: EagleLocalization.text(
                en: "\(style.title) was applied and verified with its \(haloName(for: style)) halo.",
                es: "\(style.title) se aplicó y verificó con su halo \(haloName(for: style))."
            )
        )
    }

    private func persistVerified(
        style: IslandGalleryStyle,
        springBoardPID: Int32,
        liveTheme: IslandLiveTheme? = nil,
        customID: UUID? = nil,
        shadowIntensity: Double
    ) {
        let defaults = UserDefaults.standard
        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        var flags = savedPID == Int(springBoardPID)
            ? EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
            : 0
        flags |= islandFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        defaults.set(style.rawValue, forKey: "eagle.auraStudio.island.mode")
        defaults.set(style.rawValue, forKey: "eagle.auraStudio.activeMode")
        defaults.set(style.rawValue, forKey: "eagle.auraStudio.activeIslandMode")
        defaults.set(style.rawValue, forKey: "eagle.islandGallery.selectedStyle")
        defaults.set(shadowIntensity, forKey: "eagle.islandGallery.appliedShadowIntensity")
        let rgb = liveTheme?.rgb ?? style.rgb
        defaults.set(Int(rgb.red), forKey: "eagle.auraStudio.activeIslandRed")
        defaults.set(Int(rgb.green), forKey: "eagle.auraStudio.activeIslandGreen")
        defaults.set(Int(rgb.blue), forKey: "eagle.auraStudio.activeIslandBlue")
        if style == .singularityLive {
            defaults.set(customID.map { "custom-\($0.uuidString)" } ?? liveTheme?.id ?? "singularity-live",
                         forKey: "eagle.islandGallery.activeLiveID")
        } else {
            defaults.removeObject(forKey: "eagle.islandGallery.activeLiveID")
        }
        if let customID {
            EagleCustomMediaActiveIdentity.markVerified(
                id: customID,
                surface: .island,
                springBoardPID: springBoardPID,
                defaults: defaults
            )
        } else {
            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: islandFlag, defaults: defaults)
        }
    }

    private func clearVerifiedIsland(springBoardPID: Int32? = nil) {
        let defaults = UserDefaults.standard
        var flags = EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags")) & supportedFlags
        flags &= ~islandFlag
        defaults.set(Int(flags), forKey: "eagle.auraStudio.activeFlags")
        defaults.set(0, forKey: "eagle.auraStudio.activeIslandMode")
        defaults.set(0, forKey: "eagle.auraStudio.activeMode")
        defaults.removeObject(forKey: "eagle.islandGallery.activeLiveID")
        // A failed native call clears the verified badge, but may have left
        // imported artwork live. Only a confirmed Restore retires its source.
        if springBoardPID != nil {
            EagleCustomMediaActiveIdentity.retireVerifiedReplacement(flags: islandFlag, defaults: defaults)
        }
        if flags == 0 {
            defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        } else if let springBoardPID {
            defaults.set(Int(springBoardPID), forKey: "eagle.auraStudio.activeSpringBoardPID")
        }
    }

    private func haloName(for style: IslandGalleryStyle) -> String {
        switch style {
        case .starlight: return EagleLocalization.text(en: "magenta", es: "magenta")
        case .inferno: return EagleLocalization.text(en: "red", es: "rojo")
        case .horizon: return EagleLocalization.text(en: "blue", es: "azul")
        case .vortex: return EagleLocalization.text(en: "green", es: "verde")
        case .bubblegum: return EagleLocalization.text(en: "pink", es: "rosa")
        case .traffic: return EagleLocalization.text(en: "orange", es: "naranja")
        case .duckMood: return EagleLocalization.text(en: "orange", es: "naranja")
        case .blueScreen: return EagleLocalization.text(en: "blue", es: "azul")
        case .walkingFlame: return EagleLocalization.text(en: "fire orange", es: "naranja fuego")
        case .singularityLive: return EagleLocalization.text(en: "silver", es: "plateado")
        }
    }

    private func failure(en: String, es: String, nativeResult: Int32? = nil) -> IslandGalleryApplyResult {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        let build = String((eagleSystemBuild() ?? "unknown").prefix(24))
        log(
            "failure",
            "surface=island ios=\(os) build=\(build) " +
                "native=\(nativeResult.map { String($0) } ?? "not-invoked") " +
                "verification=\(nativeResult == nil ? "not-run" : "failed")"
        )
        return IslandGalleryApplyResult(
            succeeded: false,
            message: EagleLocalization.text(en: en, es: es)
        )
    }

    nonisolated private static func readSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    private func log(_ stage: String, _ detail: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        globallogger.log(
            "[\(formatter.string(from: Date()))] (eagle.island.gallery) stage=\(stage) \(detail)"
        )
    }
}
