import SwiftUI
import UIKit
import Combine

private struct HideSurfacesNotice: Identifiable {
    let id = UUID()
    let message: String
    var offersRespring = false
}

private final class EagleDockRecipeWork: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var mayContinue: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled }
}

private struct EagleDockBackgroundResult {
    let succeeded: Bool
    let message: String
    var offersRespring = false
}

/// A recipe attempt is available wherever Eagle's full Prepare path is
/// admitted. The exact pair of material files and its schema are checked by
/// `EagleDockRecipes` before the first VFS write; a missing or changed recipe
/// fails without modifying the system. The private kernel-only lab cannot
/// initialize the VFS path used here.
private enum EagleDockRecipeAdmission {
    static func allows(_ support: EagleSupportAssessment) -> Bool {
        support.allowsPrepare && support.reason != .iphone16IOS185KernelStageLab
    }

    @MainActor static func assess(manager: EagleAccessManager) -> EagleDockBackgroundAdmission {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        let route = EagleAccessComposition.select(for: context)
        return EagleDockBackgroundAdmission(
            legacyAllowsRecipes: allows(eagleSupportAssessment()),
            route: route,
            fullPrepareBackendRegistered: route.map {
                EaglePrepareEngineRegistry.make(for: $0) != nil
            } ?? false,
            preparedEngineIdentifier: manager.preparedEngineIdentifier,
            kernelReady: manager.dsready,
            compatibilityReady: manager.hasOffsets,
            vfsReady: manager.vfsready,
            sandboxReady: manager.sbxready
        )
    }
}

@MainActor
private final class EagleDockBackgroundController: ObservableObject {
    static let shared = EagleDockBackgroundController()
    private let manager = EagleAccessManager.shared
    @Published private(set) var hidden = false
    @Published private(set) var needsRecovery = false
    private var operationInProgress = false
    private var work: EagleDockRecipeWork?
    private init() {}

    private var recipes: EagleDockRecipes {
        let raw = "\(devicemachine())-\(eagleSystemBuild() ?? "unknown")"
        let identity = raw.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined()
        return EagleDockRecipes(
            directory: EagleDockRecipes.systemDirectory,
            backupDirectory: URL.documents.appendingPathComponent("EagleDockBackgroundBackup"),
            identity: identity
        )
    }

    private var admission: EagleDockBackgroundAdmission {
        EagleDockRecipeAdmission.assess(manager: manager)
    }

    func setHidden(_ requested: Bool) async -> EagleDockBackgroundResult {
        guard !operationInProgress, !manager.fileopinprogress,
              !manager.dsrunning, !manager.rcrunning, !manager.vfsrunning, !manager.sbxrunning,
              UIApplication.shared.applicationState == .active else {
            return failure(en: "Wait for the current operation and return to Eagle.",
                           es: "Espera a que termine la operación y vuelve a Eagle.")
        }
        guard admission.canStartOperation else {
            return failure(en: "Prepare Eagle access before changing the Dock background.",
                           es: "Prepara el acceso de Eagle antes de cambiar el fondo del Dock.")
        }
        operationInProgress = true
        manager.fileopinprogress = true
        let token = EagleDockRecipeWork()
        work = token
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Dock recipes") { token.cancel() }
        defer {
            work = nil
            manager.fileopinprogress = false
            operationInProgress = false
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        }
        let operationID = String(UUID().uuidString.prefix(8))
        globallogger.log("(eagle.dock.recipe) op=\(operationID) stage=prepare hidden=\(requested)")
        globallogger.flushToDisk()
        if !manager.vfsready {
            let ready: Bool = await withCheckedContinuation { continuation in
                manager.vfsinit { continuation.resume(returning: $0) }
            }
            guard ready else {
                return failure(en: "VFS preparation failed. Dock files were not changed.",
                               es: "Falló la preparación de VFS. No se cambiaron los archivos del Dock.")
            }
        }
        guard token.mayContinue, UIApplication.shared.applicationState == .active,
              admission.canWrite else {
            return failure(en: "Dock update cancelled before writing.",
                           es: "Actualización del Dock cancelada antes de escribir.")
        }
        let engine = recipes
        let vfsManager = manager
        globallogger.log("(eagle.dock.recipe) op=\(operationID) stage=write.begin")
        globallogger.flushToDisk()
        let response: (result: Result<Void, Error>, enteredNative: Bool) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // Reserve the whole pair, including backups, readback and
                // rollback. Individual VFS writes may nest this reservation.
                guard eagle_rc_lease_begin_operation() else {
                    continuation.resume(returning: (
                        .failure(EagleDockRecipes.fail("Native access is busy. Dock files were not changed.")),
                        false
                    ))
                    return
                }
                let result = Result {
                    defer { eagle_rc_lease_end_operation() }
                    try engine.setHidden(requested, shouldContinue: { token.mayContinue }) { path, data in
                        // Use the public release's VFS primitive directly. Do
                        // not attempt an O_TRUNC sandbox write on system files.
                        vfsManager.vfsoverwritewithdata(target: path, data: data)
                    }
                }
                continuation.resume(returning: (result, true))
            }
        }
        let freshState = response.enteredNative ? refreshDiskState() : nil
        let result = response.result
        globallogger.log("(eagle.dock.recipe) op=\(operationID) stage=write.end result=\(result)")
        globallogger.flushToDisk()
        switch result {
        case .success:
            guard freshState == (requested ? .hidden : .original) else {
                globallogger.log("(eagle.dock.recipe) op=\(operationID) stage=readback.final requested=\(requested) state=\(freshState.map { String(describing: $0) } ?? "unreadable") verified=false")
                globallogger.flushToDisk()
                return failure(
                    en: "The Dock update could not be verified. Fully close and reopen Eagle before another operation.",
                    es: "No se pudo verificar el cambio del Dock. Cierra Eagle completamente y vuelve a abrirlo antes de otra operación."
                )
            }
            UserDefaults.standard.set(hidden, forKey: "eagle.dock.backgroundRecipeHidden")
            return EagleDockBackgroundResult(
                succeeded: true,
                message: EagleLocalization.text(
                    en: "Dock files verified. Respring to refresh the system background.",
                    es: "Archivos del Dock verificados. Haz respring para actualizar el fondo del sistema."),
                offersRespring: true)
        case .failure(let error):
            return failure(en: "Dock update failed: \(error.localizedDescription)",
                           es: "No se pudo actualizar el Dock: \(error.localizedDescription)")
        }
    }

    private func failure(en: String, es: String) -> EagleDockBackgroundResult {
        EagleDockBackgroundResult(succeeded: false, message: EagleLocalization.text(en: en, es: es))
    }

    @discardableResult private func refreshDiskState() -> EagleDockRecipes.State? {
        do {
            let state = try recipes.state()
            hidden = state == .hidden
            needsRecovery = state == .mixed
            UserDefaults.standard.set(hidden, forKey: "eagle.dock.backgroundRecipeHidden")
            return state
        } catch {
            needsRecovery = true
            return nil
        }
    }

    func reconcileProcessIdentity() {
        guard !operationInProgress, !manager.dsrunning, !manager.vfsrunning, !manager.rcrunning else { return }
        refreshDiskState()
    }

    func cancelPendingWork() { work?.cancel() }
}

struct HideDockIslandView: View {
    @ObservedObject private var mgr = EagleAccessManager.shared
    @ObservedObject private var prepareAvailability = EaglePrepareAvailability.shared
    @StateObject private var dockBackgroundController = EagleDockBackgroundController.shared
    @StateObject private var liveBackgroundController = EagleNativeBackgroundController.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var notice: HideSurfacesNotice?
    @State private var systemIslandSuppressed = false
    @State private var isReadingSystemIslandSetting = false
    @State private var isUpdatingDockBackground = false
    @State private var isUpdatingIslandSetting = false
    @State private var islandReadFailed = false
    @State private var isInspectingIslandCutouts = false
    @State private var islandInspectionID: UUID?
    @State private var islandInspectionStatus: String?
    @State private var isInspectingDockBackground = false
    @State private var dockInspectionID: UUID?
    @State private var dockInspectionStatus: String?
    @State private var isUpdatingLiveIsland = false
    @State private var liveBackgroundOwnerID = UUID()
    @State private var liveBackgroundRequestID: UUID?
    @State private var liveReconciliationID: UUID?
    @State private var showAccess = false
    /// As they were the last time they could be read, which is how they are shown until Eagle is prepared.
    @AppStorage(EagleHiddenIsland.key) private var islandHidden = false
    @AppStorage("eagle.dock.backgroundRecipeHidden") private var dockHidden = false
    /// What a tap on the preview shows the other way round for a moment.
    @State private var peeked: VerticalEdge?
    @State private var peeks = 0
    /// With large text the two switches need more, and the screen scrolls.
    @ScaledMetric private var least: CGFloat = 400
    private let springBoardPreferencesPath =
        "/var/Managed Preferences/mobile/com.apple.springboard.plist"
    private let suppressSystemIslandKey = "SBSuppressDynamicIslandCompletely"
    private var busy: Bool {
        isUpdatingDockBackground || isUpdatingIslandSetting ||
            isInspectingIslandCutouts || isInspectingDockBackground ||
            isUpdatingLiveIsland || liveBackgroundController.isOperating
    }
    private var usesLiveBackgrounds: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27
    }
    private var liveBackgroundReady: Bool {
        usesLiveBackgrounds && mgr.preparedEngineIdentifier == "lara" &&
            mgr.dsready && mgr.hasOffsets && mgr.vfsready && mgr.sbxready &&
            mgr.preparedSpringBoardAuraAccess != nil && !mgr.rcSafetyLocked
    }
    private var islandPreviewSeparated: Bool {
        usesLiveBackgrounds ? liveBackgroundController.hidden[.island] == true : islandHidden
    }
    private var dockPreviewHidden: Bool {
        usesLiveBackgrounds ? liveBackgroundController.hidden[.dock] == true : dockHidden
    }
    private var islandSupported: Bool {
        EagleDynamicIslandCompatibility.current.canAttemptLiveIslandAura
    }
    private var dockSupported: Bool {
        dockAdmission.canOfferPrepare
    }
    private var dockAdmission: EagleDockBackgroundAdmission {
        EagleDockRecipeAdmission.assess(manager: mgr)
    }

    var body: some View {
        EagleWallpaperLayout(typing: false, least: least) {
            iPhone
        } name: {
            note
        } options: {
            if offersIslandInspection || offersDockInspection { surfaceInspectionOptions }
        } bar: {
            EagleApplyBar {
                if !mgr.dsready || islandWaits ||
                    dockAdmission.requiresPreparedLara && dockSupported && !dockAdmission.canStartOperation {
                    EaglePrepareBarButton(showsPrepare: $showAccess)
                }
                if usesLiveBackgrounds, liveBackgroundReady {
                    if islandRestoreHardwareAllowed {
                        Button {
                            updateLiveBackgroundVisibility(false, surface: .island)
                        } label: {
                            Text(EagleLocalization.text(en: "Restore Island background", es: "Restaurar fondo de Island"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(EagleSecondaryButtonStyle())
                    }
                    Button {
                        updateLiveBackgroundVisibility(false, surface: .dock)
                    } label: {
                        Text(EagleLocalization.text(en: "Restore Dock background", es: "Restaurar fondo del Dock"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EagleSecondaryButtonStyle())
                } else if !usesLiveBackgrounds, dockBackgroundController.needsRecovery, dockSupported {
                    Button {
                        updateDockBackgroundVisibility(false)
                    } label: {
                        Text(EagleLocalization.text(en: "Restore Dock", es: "Restaurar Dock"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EagleSecondaryButtonStyle())
                    .disabled(!dockAdmission.canStartOperation)
                }
                if islandReadFailed {
                    Button {
                        readSystemIslandSetting()
                    } label: {
                        Text(EagleLocalization.text(en: "Retry Island status", es: "Reintentar estado de Island"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EagleSecondaryButtonStyle())
                }
            }
            .disabled(busy)
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .eaglePrepareSheet(isPresented: $showAccess)
        .onChange(of: notice?.id) { _ in
            guard let value = notice, !value.offersRespring else { return }
            EagleNotifications.shared.show(title: EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock"), message: value.message, kind: .error)
            notice = nil
        }
        .alert(item: Binding(get: { notice?.offersRespring == true ? notice : nil }, set: { notice = $0 })) { notice in
            if notice.offersRespring {
                return Alert(title: Text(EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock")), message: Text(notice.message),
                    primaryButton: .default(Text(EagleLocalization.text(en: "Respring now", es: "Respring ahora"))) {
                        mgr.respring()
                    }, secondaryButton: .cancel(Text(EagleLocalization.text(en: "Later", es: "Después"))))
            }
            return Alert(title: Text(EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock")), message: Text(notice.message),
                         dismissButton: .default(Text("OK")))
        }
        .onAppear { refreshState() }
        .onChange(of: mgr.sbxready) { _ in refreshState() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshState() }
            else {
                islandInspectionID = nil
                dockInspectionID = nil
                liveReconciliationID = nil
                dockBackgroundController.cancelPendingWork()
                invalidateLiveBackgroundPresentation()
            }
        }
        .onDisappear {
            islandInspectionID = nil
            dockInspectionID = nil
            liveReconciliationID = nil
            invalidateLiveBackgroundPresentation()
        }
    }

    private func refreshState() {
        guard !busy else { return }
        reconcileDockBackgroundState()
        // It also remembers what it reads, for the rest of Eagle.
        readSystemIslandSetting()
    }

    /// One iPhone from top to bottom, seen from close: the Island, the Dock and, between them, where the rest of
    /// it has melted away, the two switches.
    private var iPhone: some View {
        VStack(spacing: 2) {
            EaglePhoneEnd(edge: .top, solid: 76) { scale in
                EaglePhoneIsland(hidden: islandPreviewSeparated != (peeked == .top), scale: scale)
            }
            .contentShape(Rectangle())
            .onTapGesture { peek(.top) }

            switches
                .disabled(busy)
                // Its words go first; the iPhone takes what is left.
                .layoutPriority(1)

            EaglePhoneEnd(edge: .bottom, solid: 122) { scale in
                EaglePhoneDock(hidden: dockPreviewHidden != (peeked == .bottom), scale: scale)
            }
            .contentShape(Rectangle())
            .onTapGesture { peek(.bottom) }
        }
        .frame(maxWidth: 400)
        .padding(.horizontal, 20)
        .animation(.easeInOut(duration: 0.35), value: islandPreviewSeparated)
        .animation(.easeInOut(duration: 0.35), value: dockPreviewHidden)
        .animation(.easeInOut(duration: 0.35), value: peeked)
    }

    /// Without touching anything on the iPhone: what it would look like, and back.
    private func peek(_ edge: VerticalEdge) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
        peeked = edge
        peeks += 1
        let this = peeks
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if this == peeks { peeked = nil }
        }
    }

    private var note: some View {
        ZStack {
            if busy {
                HStack(spacing: 8) {
                    EagleRainbowSpinner(size: 24)
                    if isInspectingIslandCutouts {
                        Text(EagleLocalization.text(
                            en: "Checking camera cutouts…", es: "Comprobando recortes de cámara…"
                        ))
                        .font(.footnote)
                    } else if isInspectingDockBackground {
                        Text(EagleLocalization.text(
                            en: "Checking Dock background…", es: "Comprobando fondo del Dock…"
                        ))
                        .font(.footnote)
                    }
                }
            } else {
                Text(dockInspectionStatus != nil
                    ? EagleLocalization.text(
                        en: "Diagnostic only. The Dock was not changed.",
                        es: "Solo diagnóstico. No se cambió el Dock."
                    )
                    : islandInspectionStatus != nil
                    ? EagleLocalization.text(
                        en: "Diagnostic only. No separate cutout mode was enabled.",
                        es: "Solo diagnóstico. No se activó ningún modo de recortes separados."
                    )
                    : islandWaits
                    ? EagleLocalization.text(en: "Prepare access first", es: "Prepara el acceso primero")
                    : usesLiveBackgrounds
                    ? EagleLocalization.text(
                        en: "Live changes may be temporary. Check the result on the Home Screen.",
                        es: "Los cambios en vivo pueden ser temporales. Comprueba el resultado en Inicio."
                    )
                    : mgr.dsready && (islandSupported || dockSupported)
                    ? EagleLocalization.text(en: "Requires respring", es: "Requiere respring")
                    : EagleLocalization.text(
                        en: "Tap the Island or the Dock to see how it looks.",
                        es: "Toca la isla o el Dock para ver cómo queda."
                    ))
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .opacity(0.75)
                    .eagleBackdropText()
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Prepare got half way: enough for the Dock, not for the Island.
    private var islandWaits: Bool { mgr.dsready && islandSupported && !mgr.sbxready }
    private var canPrepare: Bool { prepareAvailability.canRequestPrepare }

    private var islandRestoreHardwareAllowed: Bool {
        let hardware = EagleDynamicIslandCompatibility.current
        return !hardware.isSimulator && hardware.availability != .unsupported
    }

    private var islandControlAvailable: Bool {
        let hardware = EagleDynamicIslandCompatibility.current
        return !hardware.isSimulator && hardware.availability == .supported &&
            (islandSupported || canPrepare)
    }

    private var canToggleSystemIsland: Bool {
        islandControlAvailable && !islandReadFailed && !busy &&
            !isReadingSystemIslandSetting && (mgr.sbxready || canPrepare) &&
            !mgr.dsrunning && !mgr.rcrunning && !mgr.vfsrunning && !mgr.sbxrunning &&
            !mgr.fileopinprogress && scenePhase == .active &&
            UIApplication.shared.applicationState == .active
    }

    private var islandUnavailableMessage: String? {
        let hardware = EagleDynamicIslandCompatibility.current
        if hardware.isSimulator {
            return EagleLocalization.text(en: "Preview only in Simulator", es: "Solo vista previa en el simulador")
        }
        if hardware.availability == .unknown {
            return EagleLocalization.text(en: "Island hardware not verified", es: "Hardware de Island sin verificar")
        }
        if hardware.availability == .unsupported { return nil }
        if prepareAvailability.isChecking {
            return EagleLocalization.text(en: "Checking compatibility…", es: "Comprobando compatibilidad…")
        }
        if prepareAvailability.canRetryMetadata {
            return EagleLocalization.text(en: "Compatibility not verified", es: "Compatibilidad sin verificar")
        }
        if !islandSupported && !canPrepare {
            return EagleLocalization.text(en: "Prepare unavailable with the current access", es: "Preparar no disponible con el acceso actual")
        }
        return nil
    }

    private func requestSystemIslandSuppression(_ hidden: Bool) {
        guard canToggleSystemIsland else { return }
        guard mgr.sbxready, islandSupported else { showAccess = true; return }
        updateSystemIslandSuppression(hidden)
        EagleHiddenIsland.remember()
    }

    private var offersIslandInspection: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 && islandSupported
    }

    private var canInspectIslandCutouts: Bool {
        offersIslandInspection && mgr.preparedSpringBoardAuraAccess != nil &&
            mgr.hasOffsets && mgr.vfsready && mgr.sbxready && !busy &&
            !isReadingSystemIslandSetting && !mgr.dsrunning && !mgr.rcrunning &&
            !mgr.vfsrunning && !mgr.sbxrunning && !mgr.fileopinprogress && scenePhase == .active
    }

    private var offersDockInspection: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 && dockSupported
    }

    private var canInspectDockBackground: Bool {
        offersDockInspection && mgr.preparedSpringBoardAuraAccess != nil &&
            mgr.hasOffsets && mgr.vfsready && mgr.sbxready && !busy &&
            !isReadingSystemIslandSetting && !mgr.dsrunning && !mgr.rcrunning &&
            !mgr.vfsrunning && !mgr.sbxrunning && !mgr.fileopinprogress && !mgr.rcSafetyLocked &&
            scenePhase == .active &&
            UIApplication.shared.applicationState == .active
    }

    private var surfaceInspectionOptions: some View {
        DisclosureGroup(EagleLocalization.text(en: "Diagnostics", es: "Diagnóstico")) {
            VStack(alignment: .leading, spacing: 12) {
                if offersDockInspection {
                    Text(EagleLocalization.text(
                        en: "This check reads the Dock background and its relationship to the icons. It does not change the Dock or request a reload.",
                        es: "Esta comprobación lee el fondo del Dock y su relación con los iconos. No cambia el Dock ni solicita una recarga."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button {
                        inspectDockBackground()
                    } label: {
                        HStack {
                            if isInspectingDockBackground { ProgressView() }
                            Text(isInspectingDockBackground
                                ? EagleLocalization.text(
                                    en: "Checking Dock background…", es: "Comprobando fondo del Dock…"
                                )
                                : EagleLocalization.text(
                                    en: "Check Dock background", es: "Comprobar fondo del Dock"
                                ))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(EagleSecondaryButtonStyle())
                    .disabled(!canInspectDockBackground)
                    .accessibilityIdentifier("eagle-dock-check-background")
                    if let dockInspectionStatus {
                        Text(dockInspectionStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("eagle-dock-background-status")
                    }
                }
                if offersIslandInspection {
                    Text(EagleLocalization.text(
                        en: "This check reads the current Island layout. It does not change its appearance or enable a separate pill and circle mode.",
                        es: "Esta comprobación lee la estructura actual de la Island. No cambia su apariencia ni activa un modo de píldora y círculo separados."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button {
                        inspectIslandCutouts()
                    } label: {
                        HStack {
                            if isInspectingIslandCutouts { ProgressView() }
                            Text(isInspectingIslandCutouts
                                ? EagleLocalization.text(
                                    en: "Checking camera cutouts…", es: "Comprobando recortes de cámara…"
                                )
                                : EagleLocalization.text(
                                    en: "Check camera cutouts", es: "Comprobar recortes de cámara"
                                ))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(EagleSecondaryButtonStyle())
                    .disabled(!canInspectIslandCutouts)
                    .accessibilityIdentifier("eagle-island-check-camera-cutouts")
                    if mgr.preparedSpringBoardAuraAccess == nil {
                        Text(EagleLocalization.text(en: "Prepare Eagle first.", es: "Prepara Eagle primero."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let islandInspectionStatus {
                        Text(islandInspectionStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("eagle-island-camera-cutouts-status")
                    }
                }
                if mgr.preparedSpringBoardAuraAccess == nil && !offersIslandInspection {
                    Text(EagleLocalization.text(en: "Prepare Eagle first.", es: "Prepara Eagle primero."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                EaglePrepareReportButton()
                    .disabled(isInspectingIslandCutouts || isInspectingDockBackground)
            }
            .padding(.top, 12)
        }
    }

    private func inspectIslandCutouts() {
        guard canInspectIslandCutouts, let access = mgr.preparedSpringBoardAuraAccess else { return }
        let requestID = UUID()
        let operationID = String(requestID.uuidString.prefix(8))
        let engineIdentifier = mgr.preparedEngineIdentifier
        let box = EagleSpringBoardAuraAccessBox(access)
        islandInspectionID = requestID
        isInspectingIslandCutouts = true
        dockInspectionStatus = nil
        islandInspectionStatus = EagleLocalization.text(
            en: "Checking camera cutouts…", es: "Comprobando recortes de cámara…"
        )
        globallogger.log("(eagle.island.cutouts) op=\(operationID) stage=request action=inspect engine=\(engineIdentifier ?? "none")")
        globallogger.flushToDisk()
        DispatchQueue.global(qos: .userInitiated).async {
            let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
            let result: Int32 = targetPID > 0 && targetPID != EagleSpringBoardProcessIdentity.busyPID
                ? box.value.inspectIslandCutouts() : -100
            let currentPID = EagleAuraStudioAccess.currentSpringBoardPID()
            let pidStable = targetPID > 0 && targetPID == currentPID
            globallogger.log("(eagle.island.cutouts) op=\(operationID) stage=result result=\(result) targetPID=\(targetPID) currentPID=\(currentPID) pidStable=\(pidStable) readOnly=1")
            globallogger.flushToDisk()
            DispatchQueue.main.async {
                isInspectingIslandCutouts = false
                let currentPresentation = islandInspectionID == requestID && scenePhase == .active &&
                    UIApplication.shared.applicationState == .active
                let current = currentPresentation &&
                    mgr.preparedEngineIdentifier == engineIdentifier &&
                    mgr.hasOffsets && mgr.vfsready && mgr.sbxready &&
                    mgr.preparedSpringBoardAuraAccess != nil && pidStable
                islandInspectionID = nil
                presentIslandInspectionResult(result, current: current, showNotice: currentPresentation)
            }
        }
    }

    private func inspectDockBackground() {
        guard canInspectDockBackground, let access = mgr.preparedSpringBoardAuraAccess else { return }
        let requestID = UUID()
        let operationID = String(requestID.uuidString.prefix(8))
        let engineIdentifier = mgr.preparedEngineIdentifier
        let box = EagleSpringBoardAuraAccessBox(access)
        let styleReader = EagleMobileGestaltAccess.makeGlobalStyleReader(manager: mgr)
        dockInspectionID = requestID
        isInspectingDockBackground = true
        islandInspectionStatus = nil
        dockInspectionStatus = EagleLocalization.text(
            en: "Checking Dock background…", es: "Comprobando fondo del Dock…"
        )
        globallogger.log("(eagle.dock.background) op=\(operationID) stage=request action=inspect engine=\(engineIdentifier ?? "none")")
        globallogger.flushToDisk()
        DispatchQueue.global(qos: .userInitiated).async {
            // The file reservation ends inside read(), before the native UI session opens.
            let styleReport = styleReader.read()
            for line in styleReport.diagnosticLines {
                globallogger.log("(eagle.dock.background) op=\(operationID) stage=preferences \(line) readOnly=1")
            }
            globallogger.flushToDisk()
            let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
            let nativeResult: Int32 = targetPID > 0 && targetPID != EagleSpringBoardProcessIdentity.busyPID
                ? box.value.inspectDockBackground() : -100
            let result: Int32 = nativeResult == 0 && !styleReport.isComplete ? 1 : nativeResult
            let currentPID = EagleAuraStudioAccess.currentSpringBoardPID()
            let pidStable = targetPID > 0 && targetPID == currentPID
            globallogger.log("(eagle.dock.background) op=\(operationID) stage=result result=\(result) nativeResult=\(nativeResult) preferencesComplete=\(styleReport.isComplete) targetPID=\(targetPID) currentPID=\(currentPID) pidStable=\(pidStable) readOnly=1")
            globallogger.flushToDisk()
            DispatchQueue.main.async {
                isInspectingDockBackground = false
                let currentPresentation = dockInspectionID == requestID && scenePhase == .active &&
                    UIApplication.shared.applicationState == .active
                let current = currentPresentation &&
                    mgr.preparedEngineIdentifier == engineIdentifier &&
                    mgr.hasOffsets && mgr.vfsready && mgr.sbxready &&
                    mgr.preparedSpringBoardAuraAccess != nil && pidStable
                dockInspectionID = nil
                presentDockInspectionResult(result, current: current, showNotice: currentPresentation)
            }
        }
    }

    private func presentDockInspectionResult(_ result: Int32, current: Bool, showNotice: Bool) {
        let summary: String
        if current && result == 0 {
            summary = EagleLocalization.text(
                en: "Read-only diagnostic completed. The Dock was not changed.",
                es: "Diagnóstico de solo lectura completado. No se cambió el Dock."
            )
        } else if current && result > 0 {
            summary = EagleLocalization.text(
                en: "Read-only diagnostic completed with partial data. The Dock was not changed.",
                es: "Diagnóstico de solo lectura completado con datos parciales. No se cambió el Dock."
            )
        } else {
            summary = EagleLocalization.text(
                en: "The read-only diagnostic could not be verified. The Dock was not changed.",
                es: "No se pudo verificar el diagnóstico de solo lectura. No se cambió el Dock."
            ) + " (\(result))"
        }
        let message = summary + "\n" + EagleLocalization.text(
            en: "Create a new Diagnostic report below, then tap Share.",
            es: "Crea un nuevo Reporte de diagnóstico debajo y después toca Compartir."
        )
        dockInspectionStatus = message
        guard showNotice else { return }
        EagleNotifications.shared.show(
            title: EagleLocalization.text(en: "Dock background diagnostic", es: "Diagnóstico del fondo del Dock"),
            message: message,
            kind: current && result >= 0 ? .information : .error
        )
    }

    private func presentIslandInspectionResult(_ result: Int32, current: Bool, showNotice: Bool) {
        let summary: String
        if current && result == 0 {
            summary = EagleLocalization.text(
                en: "Read-only diagnostic completed. The Island was not changed.",
                es: "Diagnóstico de solo lectura completado. La Island no se cambió."
            )
        } else if current && result > 0 {
            summary = EagleLocalization.text(
                en: "Read-only diagnostic completed with partial data. The Island was not changed.",
                es: "Diagnóstico de solo lectura completado con datos parciales. La Island no se cambió."
            )
        } else {
            summary = EagleLocalization.text(
                en: "The read-only diagnostic could not be verified. The Island was not changed.",
                es: "No se pudo verificar el diagnóstico de solo lectura. La Island no se cambió."
            ) + " (\(result))"
        }
        let message = summary + "\n" + EagleLocalization.text(
            en: "Create a new Diagnostic report below, then tap Share.",
            es: "Crea un nuevo Reporte de diagnóstico debajo y después toca Compartir."
        )
        islandInspectionStatus = message
        guard showNotice else { return }
        EagleNotifications.shared.show(
            title: EagleLocalization.text(en: "Camera cutout diagnostic", es: "Diagnóstico de recortes de cámara"),
            message: message,
            kind: current && result >= 0 ? .information : .error
        )
    }

    /// Until Eagle is prepared they show what is on the iPhone, and a tap on them asks to prepare it.
    private var switches: some View {
        VStack(spacing: 0) {
            row(EagleLocalization.text(en: "Hide system Island", es: "Ocultar Island del sistema"),
                supported: islandControlAvailable,
                isOn: Binding(get: { islandHidden }, set: { hidden in
                    requestSystemIslandSuppression(hidden)
                }), unavailableMessage: islandUnavailableMessage)
                .disabled(!canToggleSystemIsland)

            if usesLiveBackgrounds, islandControlAvailable {
                Divider()
                    .padding(.leading, 18)
                row(EagleLocalization.text(en: "Separate camera cutouts", es: "Separar recortes de cámara"),
                    supported: islandControlAvailable,
                    isOn: Binding(get: { liveBackgroundController.hidden[.island] == true }, set: { hidden in
                        updateLiveBackgroundVisibility(hidden, surface: .island)
                    }))
                    .disabled(busy || isReadingSystemIslandSetting ||
                        mgr.dsrunning || mgr.rcrunning || mgr.vfsrunning || mgr.sbxrunning ||
                        mgr.fileopinprogress || scenePhase != .active ||
                        UIApplication.shared.applicationState != .active)
            }

            Divider()
                .padding(.leading, 18)

            row(EagleLocalization.text(en: "Hide Dock background", es: "Ocultar fondo del Dock"),
                supported: dockSupported,
                isOn: Binding(get: { dockPreviewHidden }, set: { hidden in
                    guard dockAdmission.canStartOperation else { return showAccess = true }
                    updateDockBackgroundVisibility(hidden)
                }))
                .disabled(
                    !dockSupported || (!dockAdmission.requiresPreparedLara && mgr.dsready && !mgr.hasOffsets) ||
                    mgr.dsrunning || mgr.rcrunning ||
                    mgr.vfsrunning || mgr.fileopinprogress || scenePhase != .active ||
                    isUpdatingIslandSetting || isUpdatingDockBackground || isInspectingIslandCutouts
                )
        }
        .background(
            Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private func row(_ title: String, supported: Bool, isOn: Binding<Bool>,
                     unavailableMessage: String? = nil) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                // With neither of them, the bar says it once.
                if !supported, unavailableMessage != nil || islandControlAvailable || dockSupported {
                    Text(unavailableMessage ?? EagleLocalization.text(en: "Unavailable on this device", es: "No disponible en este dispositivo"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
    }

    private func updateDockBackgroundVisibility(_ enabled: Bool) {
        guard !busy else { return }
        if usesLiveBackgrounds {
            updateLiveBackgroundVisibility(enabled, surface: .dock)
            return
        }
        guard dockAdmission.canStartOperation else {
            notice = HideSurfacesNotice(message: EagleLocalization.text(
                en: "Prepare Eagle access before changing the Dock background.",
                es: "Prepara el acceso de Eagle antes de cambiar el fondo del Dock."
            ))
            return
        }

        islandInspectionStatus = nil
        dockInspectionStatus = nil
        isUpdatingDockBackground = true
        Task { @MainActor in
            let result = await EagleDockBackgroundController.shared.setHidden(enabled)
            isUpdatingDockBackground = false
            if result.succeeded {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            if result.offersRespring {
                notice = HideSurfacesNotice(message: result.message, offersRespring: true)
            } else {
                EagleNotifications.shared.result(result.succeeded, title: EagleLocalization.text(en: "Hide Dock", es: "Ocultar Dock"), message: result.message)
            }
        }
    }

    private func reconcileDockBackgroundState() {
        if usesLiveBackgrounds {
            guard !mgr.fileopinprogress, !mgr.dsrunning, !mgr.rcrunning,
                  !mgr.vfsrunning, !mgr.sbxrunning else { return }
            liveBackgroundController.reconcile()
            guard liveBackgroundReady, !busy, scenePhase == .active,
                  UIApplication.shared.applicationState == .active else {
                liveReconciliationID = nil
                return
            }
            let requestID = UUID()
            liveReconciliationID = requestID
            let revision = liveBackgroundController.stateRevision
            let engineIdentifier = mgr.preparedEngineIdentifier
            let generation = mgr.fileBrowserReadSnapshot().nativeReservation?.generation
            DispatchQueue.global(qos: .userInitiated).async {
                // Process identity only; this does not open a renderer session.
                let pid = EagleAuraStudioAccess.currentSpringBoardPID()
                DispatchQueue.main.async {
                    guard liveReconciliationID == requestID,
                          revision == liveBackgroundController.stateRevision,
                          engineIdentifier == mgr.preparedEngineIdentifier,
                          let generation,
                          generation == mgr.fileBrowserReadSnapshot().nativeReservation?.generation,
                          liveBackgroundReady, !busy, !mgr.fileopinprogress,
                          !mgr.dsrunning, !mgr.rcrunning, !mgr.vfsrunning, !mgr.sbxrunning,
                          scenePhase == .active,
                          UIApplication.shared.applicationState == .active else { return }
                    liveReconciliationID = nil
                    liveBackgroundController.reconcile(knownPID: pid)
                }
            }
        } else {
            dockBackgroundController.reconcileProcessIdentity()
        }
    }

    private func updateLiveBackgroundVisibility(
        _ enabled: Bool, surface: EagleNativeBackgroundController.Surface
    ) {
        guard !busy, scenePhase == .active,
              UIApplication.shared.applicationState == .active else { return }
        // Island restoration refuses known absent hardware and Simulator. An
        // unknown model may recover only through its owned native receipt.
        guard surface != .island || islandRestoreHardwareAllowed else { return }
        guard !enabled || (surface == .dock ? dockSupported : islandControlAvailable) else { return }
        guard liveBackgroundReady else { showAccess = true; return }
        islandInspectionStatus = nil
        dockInspectionStatus = nil
        if surface == .dock { isUpdatingDockBackground = true }
        else { isUpdatingLiveIsland = true }
        let ownerID = liveBackgroundOwnerID
        let requestID = UUID()
        liveBackgroundRequestID = requestID
        Task { @MainActor in
            guard ownerID == liveBackgroundOwnerID, liveBackgroundRequestID == requestID,
                  scenePhase == .active, UIApplication.shared.applicationState == .active else {
                finishLiveBackgroundRequest(requestID, surface: surface)
                return
            }
            let result = await liveBackgroundController.setHidden(enabled, for: surface, ownerID: ownerID)
            let currentRequest = liveBackgroundRequestID == requestID
            finishLiveBackgroundRequest(requestID, surface: surface)
            guard currentRequest, result.shouldNotify, ownerID == liveBackgroundOwnerID,
                  scenePhase == .active, UIApplication.shared.applicationState == .active else { return }
            EagleNotifications.shared.result(result.succeeded,
                title: EagleLocalization.text(en: "System background", es: "Fondo del sistema"),
                message: result.message)
        }
    }

    private func finishLiveBackgroundRequest(
        _ requestID: UUID, surface: EagleNativeBackgroundController.Surface
    ) {
        guard liveBackgroundRequestID == requestID else { return }
        liveBackgroundRequestID = nil
        if surface == .dock { isUpdatingDockBackground = false }
        else { isUpdatingLiveIsland = false }
    }

    private func invalidateLiveBackgroundPresentation() {
        let previousOwner = liveBackgroundOwnerID
        liveBackgroundOwnerID = UUID()
        liveBackgroundController.cancelPendingWork(ownerID: previousOwner)
        // A queued old task must not start after leaving this presentation or
        // clear flags belonging to a newer request when it eventually runs.
        if liveBackgroundRequestID != nil {
            liveBackgroundRequestID = nil
            isUpdatingDockBackground = false
            isUpdatingLiveIsland = false
        }
    }

    private func readSystemIslandSetting() {
        islandReadFailed = false
        let operationID = String(UUID().uuidString.prefix(8))
        guard mgr.sbxready else {
            logIslandSuppression("status.read.skipped", operationID: operationID,
                detail: "known=false value=unknown reason=sandbox-not-ready storedPreferenceOnly=1")
            return
        }
        isReadingSystemIslandSetting = true
        defer { isReadingSystemIslandSetting = false }
        let result = EagleMobileGestaltAccess.legacy(manager: mgr).readIslandSuppression(
            path: springBoardPreferencesPath
        )
        let known = result.ok && result.value != nil
        let observedValue = known ? result.value.map { $0 ? "true" : "false" } ?? "unknown" : "unknown"
        logIslandSuppression("status.read", operationID: operationID,
            detail: "known=\(known) value=\(observedValue) storedPreferenceOnly=1")
        guard result.ok, let value = result.value else {
            // An inaccessible file is not evidence that the setting is OFF.
            // Keep the last known state and allow an explicit status retry.
            islandReadFailed = true
            notice = HideSurfacesNotice(message: result.message)
            return
        }
        systemIslandSuppressed = value
        EagleHiddenIsland.save(value)
    }

    private func updateSystemIslandSuppression(_ enabled: Bool) {
        let operationID = String(UUID().uuidString.prefix(8))
        logIslandSuppression("request", operationID: operationID,
            detail: "enabled=\(enabled) engine=\(mgr.preparedEngineIdentifier ?? "none") sandbox=\(mgr.sbxready) vfs=\(mgr.vfsready) hardware=\(islandSupported)")
        guard !busy, !isReadingSystemIslandSetting, !islandReadFailed,
              islandSupported, UIApplication.shared.applicationState == .active else {
            logIslandSuppression("rejected", operationID: operationID,
                detail: "busy=\(busy) reading=\(isReadingSystemIslandSetting) previousReadFailed=\(islandReadFailed) active=\(UIApplication.shared.applicationState == .active)")
            return
        }
        isUpdatingIslandSetting = true
        defer { isUpdatingIslandSetting = false }
        guard mgr.sbxready else {
            logIslandSuppression("rejected", operationID: operationID, detail: "sandbox-not-ready")
            systemIslandSuppressed = false
            notice = HideSurfacesNotice(message: EagleLocalization.text(
                en: "Prepare Eagle access before changing the system Island setting.",
                es: "Prepara el acceso de Eagle antes de cambiar el ajuste de la Island del sistema."
            ))
            return
        }
        islandInspectionStatus = nil
        dockInspectionStatus = nil
        // Preserve the entire plist, so a torn write can be rolled back even
        // when the damaged document can no longer be parsed to edit one key.
        let access = EagleMobileGestaltAccess.legacy(manager: mgr)
        let result = access.setVerifiedIslandSuppression(
            path: springBoardPreferencesPath, enabled: enabled)
        logIslandSuppression("write.returned", operationID: operationID,
            detail: "ok=\(result.ok) detail=\(result.message)")
        guard result.ok else {
            readSystemIslandSetting()
            logIslandSuppression("preference.failed", operationID: operationID,
                detail: "readbackValid=\(!islandReadFailed) detail=\(result.message)")
            notice = HideSurfacesNotice(message: result.message)
            return
        }

        systemIslandSuppressed = enabled
        EagleHiddenIsland.save(enabled)
        logIslandSuppression("preference.verified", operationID: operationID,
            detail: "enabled=\(enabled) visibleEffect=unverified")
        let message = EagleSystemIslandSuppressionNotice.text(
            enabled: enabled,
            version: ProcessInfo.processInfo.operatingSystemVersion
        )
        notice = HideSurfacesNotice(message: EagleLocalization.text(
            en: message.en,
            es: message.es
        ), offersRespring: true)
    }

    private func logIslandSuppression(_ stage: String, operationID: String, detail: String) {
        globallogger.log("(eagle.island.suppression) op=\(operationID) stage=\(stage) \(String(detail.prefix(512)))")
        // Only changes have to survive a restart; waiting for the disk would hold the screen as it comes in.
        if !stage.hasPrefix("status.read") { globallogger.flushToDisk() }
    }

    private func plistBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

}
