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
        if response.enteredNative { refreshDiskState() }
        let result = response.result
        globallogger.log("(eagle.dock.recipe) op=\(operationID) stage=write.end result=\(result)")
        globallogger.flushToDisk()
        switch result {
        case .success:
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

    private func refreshDiskState() {
        do {
            let state = try recipes.state()
            hidden = state == .hidden
            needsRecovery = state == .mixed
            UserDefaults.standard.set(hidden, forKey: "eagle.dock.backgroundRecipeHidden")
        } catch {
            hidden = false
            needsRecovery = true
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
    @StateObject private var dockBackgroundController = EagleDockBackgroundController.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var notice: HideSurfacesNotice?
    @State private var systemIslandSuppressed = false
    @State private var isReadingSystemIslandSetting = false
    @State private var isUpdatingDockBackground = false
    @State private var isUpdatingIslandSetting = false
    @State private var islandReadFailed = false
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
    private var busy: Bool { isUpdatingDockBackground || isUpdatingIslandSetting }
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
            EmptyView()
        } bar: {
            EagleApplyBar {
                if !mgr.dsready || islandWaits ||
                    dockAdmission.requiresPreparedLara && dockSupported && !dockAdmission.canStartOperation {
                    EaglePrepareBarButton(showsPrepare: $showAccess)
                }
                if dockBackgroundController.needsRecovery, dockSupported {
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
            else { dockBackgroundController.cancelPendingWork() }
        }
    }

    private func refreshState() {
        guard !busy else { return }
        reconcileDockBackgroundState()
        readSystemIslandSetting()
        EagleHiddenIsland.remember()
    }

    /// One iPhone from top to bottom, seen from close: the Island, the Dock and, between them, where the rest of
    /// it has melted away, the two switches.
    private var iPhone: some View {
        VStack(spacing: 2) {
            EaglePhoneEnd(edge: .top, solid: 76) { scale in
                EaglePhoneIsland(hidden: islandHidden != (peeked == .top), scale: scale)
            }
            .contentShape(Rectangle())
            .onTapGesture { peek(.top) }

            switches
                .disabled(busy)
                // Its words go first; the iPhone takes what is left.
                .layoutPriority(1)

            EaglePhoneEnd(edge: .bottom, solid: 122) { scale in
                EaglePhoneDock(hidden: dockHidden != (peeked == .bottom), scale: scale)
            }
            .contentShape(Rectangle())
            .onTapGesture { peek(.bottom) }
        }
        .frame(maxWidth: 400)
        .padding(.horizontal, 20)
        .animation(.easeInOut(duration: 0.35), value: islandHidden)
        .animation(.easeInOut(duration: 0.35), value: dockHidden)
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
                EagleRainbowSpinner(size: 24)
            } else {
                Text(islandWaits
                    ? EagleLocalization.text(en: "Prepare access first", es: "Prepara el acceso primero")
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
    private var canPrepare: Bool { eagleSupportAssessment().allowsPrepare }

    /// Until Eagle is prepared they show what is on the iPhone, and a tap on them asks to prepare it.
    private var switches: some View {
        VStack(spacing: 0) {
            row(EagleLocalization.text(en: "Hide system Island", es: "Ocultar Island del sistema"),
                supported: islandSupported,
                isOn: Binding(get: { islandHidden }, set: { hidden in
                    guard mgr.sbxready else { return showAccess = true }
                    updateSystemIslandSuppression(hidden)
                    EagleHiddenIsland.remember()
                }))
                .disabled(
                    !islandSupported || islandReadFailed || !mgr.sbxready && !canPrepare ||
                    isReadingSystemIslandSetting || isUpdatingIslandSetting || isUpdatingDockBackground
                )

            Divider()
                .padding(.leading, 18)

            row(EagleLocalization.text(en: "Hide Dock background", es: "Ocultar fondo del Dock"),
                supported: dockSupported,
                isOn: Binding(get: { dockHidden }, set: { hidden in
                    guard dockAdmission.canStartOperation else { return showAccess = true }
                    updateDockBackgroundVisibility(hidden)
                }))
                .disabled(
                    !dockSupported || (!dockAdmission.requiresPreparedLara && mgr.dsready && !mgr.hasOffsets) ||
                    mgr.dsrunning || mgr.rcrunning ||
                    mgr.vfsrunning || mgr.fileopinprogress || scenePhase != .active ||
                    isUpdatingIslandSetting || isUpdatingDockBackground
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

    private func row(_ title: String, supported: Bool, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                // With neither of them, the bar says it once.
                if !supported, islandSupported || dockSupported {
                    Text(EagleLocalization.text(en: "Unavailable on this device", es: "No disponible en este dispositivo"))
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
        guard !isUpdatingIslandSetting, !isUpdatingDockBackground else { return }
        guard dockAdmission.canStartOperation else {
            notice = HideSurfacesNotice(message: EagleLocalization.text(
                en: "Prepare Eagle access before changing the Dock background.",
                es: "Prepara el acceso de Eagle antes de cambiar el fondo del Dock."
            ))
            return
        }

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
        dockBackgroundController.reconcileProcessIdentity()
    }

    private func readSystemIslandSetting() {
        islandReadFailed = false
        guard mgr.sbxready else {
            systemIslandSuppressed = false
            return
        }
        // Eagle treats an absent SpringBoard preferences domain as the
        // setting's normal default (`false`). Some devices have never created
        // this plist, so opening this screen must not show an error alert.
        guard FileManager.default.fileExists(
            atPath: springBoardPreferencesPath
        ) else {
            systemIslandSuppressed = false
            return
        }
        isReadingSystemIslandSetting = true
        defer { isReadingSystemIslandSetting = false }
        let result = mgr.getplistvalue(
            path: springBoardPreferencesPath,
            key: suppressSystemIslandKey
        )
        guard result.ok else {
            systemIslandSuppressed = false
            if !result.message.hasPrefix("key ") {
                islandReadFailed = true
                notice = HideSurfacesNotice(message: result.message)
            }
            return
        }
        guard let value = plistBoolean(result.value) else {
            islandReadFailed = true
            systemIslandSuppressed = false
            notice = HideSurfacesNotice(message: EagleLocalization.text(
                en: "Could not read \(suppressSystemIslandKey) as a Boolean value.",
                es: "No se pudo leer \(suppressSystemIslandKey) como un valor booleano."
            ))
            return
        }
        systemIslandSuppressed = value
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
        if !enabled,
           !FileManager.default.fileExists(atPath: springBoardPreferencesPath) {
            // Missing domain already means the original system behavior. Do
            // not create an empty protected plist merely to switch it off.
            systemIslandSuppressed = false
            logIslandSuppression("already-default", operationID: operationID, detail: "preferences-absent")
            return
        }
        let previousValue = systemIslandSuppressed
        // Snapshot the stored value (including an absent key) before writing.
        let original = mgr.getplistvalue(path: springBoardPreferencesPath, key: suppressSystemIslandKey)
        guard original.ok || original.message.hasPrefix("key ") ||
                !FileManager.default.fileExists(atPath: springBoardPreferencesPath) else {
            islandReadFailed = true
            logIslandSuppression("read.failed", operationID: operationID, detail: original.message)
            notice = HideSurfacesNotice(message: original.message)
            return
        }
        guard original.value == nil || plistBoolean(original.value) != nil else {
            islandReadFailed = true
            logIslandSuppression("read.failed", operationID: operationID, detail: "stored-value-not-boolean")
            notice = HideSurfacesNotice(message: EagleLocalization.text(
                en: "The stored Island setting is invalid. Nothing changed.",
                es: "El ajuste guardado de Island no es válido. Nada cambió."))
            return
        }
        let result = mgr.setplistvalue(
            path: springBoardPreferencesPath,
            key: (suppressSystemIslandKey, enabled ? true : nil),
            force: true
        )
        logIslandSuppression("write.returned", operationID: operationID,
            detail: "ok=\(result.ok) detail=\(result.message)")
        let verification = mgr.getplistvalue(
            path: springBoardPreferencesPath,
            key: suppressSystemIslandKey
        )
        let verified: Bool
        if verification.ok, let storedValue = plistBoolean(verification.value) {
            verified = storedValue == enabled
        } else {
            verified = !enabled &&
                (!FileManager.default.fileExists(atPath: springBoardPreferencesPath) ||
                 (verification.value == nil && verification.message.hasPrefix("key ")))
        }
        guard result.ok && verified else {
            let rollback = mgr.setplistvalue(path: springBoardPreferencesPath,
                key: (suppressSystemIslandKey, original.value), force: true)
            let restored = mgr.getplistvalue(path: springBoardPreferencesPath, key: suppressSystemIslandKey)
            let rollbackVerified = rollback.ok && (original.value == nil
                ? (!restored.ok && restored.message.hasPrefix("key "))
                : (restored.ok && plistBoolean(restored.value) == plistBoolean(original.value)))
            islandReadFailed = !rollbackVerified
            systemIslandSuppressed = previousValue
            logIslandSuppression("rollback", operationID: operationID,
                detail: "writeOK=\(result.ok) readbackVerified=\(verified) restored=\(rollbackVerified)")
            notice = HideSurfacesNotice(message: rollbackVerified
                ? EagleLocalization.text(en: "The change failed. The previous setting was restored.",
                               es: "El cambio falló. Se restauró el ajuste anterior.")
                : EagleLocalization.text(en: "The Island setting could not be verified. Retry its status before another change.",
                               es: "No se pudo verificar el ajuste de Island. Reintenta su estado antes de otro cambio."))
            return
        }

        systemIslandSuppressed = enabled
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
        globallogger.flushToDisk()
    }

    private func plistBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

}
