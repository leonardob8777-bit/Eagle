import SwiftUI
import UIKit
import Darwin

private struct HomeLabelColorNotice: Identifiable {
    let id = UUID()
    let message: String
    var succeeded = false
}

private struct HomeLabelColorPreset: Identifiable {
    let id: String
    let englishName: String
    let spanishName: String
    let color: Color

    var title: String {
        EagleLocalization.text(en: englishName, es: spanishName)
    }

    static let all: [HomeLabelColorPreset] = [
        .init(id: "white", englishName: "White", spanishName: "Blanco", color: .white),
        .init(id: "black", englishName: "Black", spanishName: "Negro", color: .black),
        .init(id: "red", englishName: "Red", spanishName: "Rojo", color: .red),
        .init(id: "blue", englishName: "Blue", spanishName: "Azul", color: .blue),
        .init(id: "green", englishName: "Green", spanishName: "Verde", color: .green),
        .init(id: "yellow", englishName: "Yellow", spanishName: "Amarillo", color: .yellow),
        .init(id: "orange", englishName: "Orange", spanishName: "Naranja", color: .orange),
        .init(id: "purple", englishName: "Purple", spanishName: "Morado", color: .purple),
    ]
}

private enum HomeLabelColorDiagnostics {
    static func log(_ stage: String, _ detail: String = "") {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let suffix = detail.isEmpty ? "" : " \(detail)"
        globallogger.log(
            "[\(formatter.string(from: Date()))] " +
            "(eagle.home-label-color.apply) stage=\(stage)\(suffix)"
        )
    }
}

@MainActor
private enum HomeLabelColorApplyGate {
    private static var operationInFlight = false

    static func begin() -> Bool {
        guard !operationInFlight else { return false }
        operationInFlight = true
        return true
    }

    static func end() {
        operationInFlight = false
    }
}

struct HomeLabelColorView: View {
    @ObservedObject private var mgr = EagleAccessManager.shared
    private var access: EagleHomeAppearanceAccess { EagleHomeAppearanceAccess(manager: mgr) }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(EagleReleaseChannel.storageKey) private var releaseChannelRaw =
        EagleReleaseChannel.stable.rawValue
    @AppStorage("eagle.homeLabelColor.red") private var red = 1.0
    @AppStorage("eagle.homeLabelColor.green") private var green = 1.0
    @AppStorage("eagle.homeLabelColor.blue") private var blue = 1.0
    @AppStorage("eagle.homeLabelColor.activeSpringBoardPID")
    private var activeSpringBoardPID = 0
    @AppStorage("eagle.homeLabelColor.activePageCount")
    private var activePageCount = 0
    @AppStorage("eagle.homeLabelColor.cleanupRequired")
    private var cleanupRequired = false

    @State private var isApplying = false
    @State private var operationStage = ""
    @State private var notice: HomeLabelColorNotice?
    @State private var lastResult: Int32?
    @State private var showsDetails = false
    @State private var showsPrepare = false

    private var selectedColor: Color {
        Color(red: red, green: green, blue: blue)
    }

    private var selectedColorBinding: Binding<Color> {
        Binding(
            get: { selectedColor },
            set: { store($0) }
        )
    }

    private var selectedRGB: (red: Int32, green: Int32, blue: Int32) {
        let resolved = UIColor(selectedColor).resolvedColor(with: .current)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return (255, 255, 255)
        }
        return (
            Int32((r * 255).rounded()),
            Int32((g * 255).rounded()),
            Int32((b * 255).rounded())
        )
    }

    private func matchesSelection(_ preset: HomeLabelColorPreset) -> Bool {
        let resolved = UIColor(preset.color).resolvedColor(with: .current)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        let target = selectedRGB
        return Int32((r * 255).rounded()) == target.red
            && Int32((g * 255).rounded()) == target.green
            && Int32((b * 255).rounded()) == target.blue
    }

    private var releaseChannel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: releaseChannelRaw)
    }

    private var policyAllowsApply: Bool {
        EagleFeaturePolicy.allows(.homeLabelColor, channel: releaseChannel)
    }

    // lara carries its own sealed label-color renderer + door, so a prepared lara
    // engine can apply where the DarkSword support table and dsready do not.
    private var laraReady: Bool { mgr.preparedSpringBoardAuraAccess != nil }
    private var supportedDevice: Bool {
        eagleSupportAssessment().allowsPrepare || laraReady
    }

    private var hasRecordedEffect: Bool {
        activePageCount > 0 || cleanupRequired
    }

    var body: some View {
        EagleWallpaperLayout(typing: false, least: 300) {
            // Black behind light names and white behind dark ones, so that they always read.
            EaglePhoneEnd(edge: .top, wallpaper: labelIsLight ? .black : .white, solid: 262) { scale in
                VStack(spacing: 20 * scale) {
                    EaglePhoneIsland(scale: scale)
                    EaglePhoneNames(color: selectedColor, isLight: labelIsLight, scale: scale)
                }
            }
            .frame(maxWidth: 400)
            .padding(.horizontal, 20)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: labelIsLight)
        } name: {
            note
        } options: {
            colors
        } bar: {
            // Apply stays fixed at the bottom, in reach of the thumb; Prepare takes its place until ready.
            EagleApplyBar {
                if mgr.dsready {
                    applyButton
                    if hasRecordedEffect {
                        restoreButton
                    }
                } else {
                    EaglePrepareBarButton(showsPrepare: $showsPrepare)
                }
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "App Name Color", es: "Color de nombres"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isApplying)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showsDetails = true } label: { Image(systemName: "info") }
                    .disabled(isApplying)
                    .accessibilityLabel(EagleLocalization.text(en: "How it works", es: "Cómo funciona"))
            }
        }
        .sheet(isPresented: $showsDetails) { details }
        .eaglePrepareSheet(isPresented: $showsPrepare)
        .eagleNotice(item: $notice, title: EagleLocalization.text(en: "App Name Color", es: "Color de nombres"),
                     kind: { $0.succeeded ? .success : .error }) { $0.message }
        .overlay {
            if isApplying {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    VStack(spacing: 12) {
                        EagleRainbowSpinner(size: 28)
                        Text(operationStage)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                    .padding(22)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
                .transition(.eagleWorking)
            }
        }
        .onAppear(perform: reconcileState)
        .onChange(of: scenePhase) { phase in
            if phase == .active { reconcileState() }
        }
    }

    /// What it changes or, once there is something changed, what is on the iPhone now.
    private var note: some View {
        Group {
            if cleanupRequired {
                Text(EagleLocalization.text(en: "Restore required", es: "Se requiere restaurar"))
            } else if !policyAllowsApply {
                Text(EagleLocalization.text(
                    en: "Switch the feature channel to Advanced to apply. Restore remains available.",
                    es: "Cambia el canal de funciones a Avanzado para aplicar. Restaurar sigue disponible."
                ))
            } else if activePageCount > 0 {
                Text(EagleLocalization.text(
                    en: "\(activePageCount) Home page\(activePageCount == 1 ? "" : "s") recorded",
                    es: "\(activePageCount) página\(activePageCount == 1 ? "" : "s") registrada\(activePageCount == 1 ? "" : "s")"
                ))
            } else {
                Text(EagleLocalization.text(
                    en: "Only the names on the current Home page change.",
                    es: "Solo cambian los nombres de la página de inicio actual."
                ))
            }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .opacity(0.75)
        .frame(maxWidth: .infinity)
        .eagleBackdropText()
    }

    /// Whether the chosen name colour is a light one; the preview's wallpaper turns the other way.
    private var labelIsLight: Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(selectedColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return true }
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.45
    }

    /// The eight colours and, as the ninth, any colour at all.
    private var colors: some View {
        let chosen = HomeLabelColorPreset.all.first(where: matchesSelection)
        return HStack(spacing: 0) {
            ForEach(HomeLabelColorPreset.all) { preset in
                let selected = preset.id == chosen?.id
                Button {
                    guard !selected else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    store(preset.color)
                } label: {
                    EagleColorSwatch(fill: preset.color, selected: selected)
                        // White on a white card, and black on a black one.
                        .overlay {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
                                .frame(width: 34, height: 34)
                                .scaleEffect(selected ? 0.82 : 1)
                        }
                        .scaleEffect(0.88)
                }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .accessibilityLabel(preset.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

            ColorPicker(
                EagleLocalization.text(en: "Choose any color", es: "Elegir cualquier color"),
                selection: selectedColorBinding,
                supportsOpacity: false
            )
            .labelsHidden()
            // The system's well is 28 pt; the colours beside it, 30.
            .scaleEffect(30.0 / 28)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .disabled(isApplying)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
        }
    }

    /// Limits, compatibility and logs, on a sheet of their own.
    private var details: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(EagleLocalization.text(
                        en: "Visit the Home page you want, reopen Eagle, then apply. Dock, folders, App Library, Dynamic Island, and Prepare are excluded.",
                        es: "Visita la página de inicio deseada, vuelve a abrir Eagle y aplica. Dock, carpetas, Biblioteca, Dynamic Island y Preparar quedan excluidos."
                    ))
                    Text(EagleLocalization.text(
                        en: "SpringBoard may rebuild labels after changing pages, rotating, or respringing. Restore removes only Eagle's colored copy; the original system label is not modified.",
                        es: "SpringBoard puede reconstruir los nombres al cambiar de página, rotar o hacer respring. Restaurar elimina solo la copia coloreada de Eagle; el nombre original del sistema no se modifica."
                    ))
                    Text(supportedDevice
                        ? EagleLocalization.text(
                            en: "The access engine supports this device. This effect still needs testing on each device and iOS version.",
                            es: "El motor de acceso admite este dispositivo. Este efecto aún necesita pruebas en cada dispositivo y versión de iOS."
                        )
                        : EagleLocalization.text(
                            en: "The access engine does not support this device and iOS version.",
                            es: "El motor de acceso no admite este dispositivo y esta versión de iOS."
                        ))
                    if let lastResult {
                        Text(EagleLocalization.text(en: "Native result: \(lastResult)", es: "Resultado nativo: \(lastResult)"))
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        LogsView(logger: globallogger)
                    } label: {
                        Text(EagleLocalization.text(en: "Open Eagle Logs", es: "Abrir registros de Eagle"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.top, 4)
                }
                .font(.subheadline)
                .eagleHeaderCard()
                .padding(.horizontal, 20)
            }
            .eagleScreenBackdrop()
            .navigationTitle(EagleLocalization.text(en: "How it works", es: "Cómo funciona"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(EagleLocalization.text(en: "Done", es: "Listo")) { showsDetails = false }
                }
            }
        }
    }

    private var applyButton: some View {
        Button {
            run(enabled: true)
        } label: {
            Text(EagleLocalization.text(en: "Apply to Current Page", es: "Aplicar a la página actual"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EagleApplyButtonStyle(busy: isApplying))
        .disabled(
            isApplying || !(mgr.dsready || laraReady) || mgr.rcSafetyLocked ||
            !supportedDevice || !policyAllowsApply
        )
    }

    private var restoreButton: some View {
        Button {
            run(enabled: false)
        } label: {
            Text(EagleLocalization.text(en: "Restore System Color", es: "Restaurar color del sistema"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EagleSecondaryButtonStyle())
        .disabled(isApplying || !(mgr.dsready || laraReady) || mgr.rcSafetyLocked)
    }

    private func store(_ color: Color) {
        let resolved = UIColor(color).resolvedColor(with: .current)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        red = Double(r)
        green = Double(g)
        blue = Double(b)
    }

    private func reconcileState() {
        guard hasRecordedEffect else { return }
        // Looked up while the screen slides in: on the main thread it would hold it.
        let savedPID = activeSpringBoardPID
        DispatchQueue.global(qos: .userInitiated).async {
            let currentPID = EagleHomeAppearanceAccess.currentSpringBoardPID()
            DispatchQueue.main.async {
                // Something applied in the meantime has already left its own state.
                guard !isApplying, hasRecordedEffect, activeSpringBoardPID == savedPID else { return }
                reconcileState(currentPID: currentPID)
            }
        }
    }

    private func reconcileState(currentPID: Int32) {
        guard currentPID > 0 else {
            cleanupRequired = true
            return
        }
        if activeSpringBoardPID > 0, currentPID != activeSpringBoardPID {
            activeSpringBoardPID = 0
            activePageCount = 0
            cleanupRequired = false
        }
    }

    private func run(enabled: Bool) {
        let operationRGB = selectedRGB
        HomeLabelColorDiagnostics.log(
            "request",
            "action=\(enabled ? "apply" : "restore") " +
            "rgb=\(operationRGB.red),\(operationRGB.green),\(operationRGB.blue) " +
            "device=\(devicemachine()) channel=\(releaseChannel.rawValue)"
        )

        guard !isApplying, HomeLabelColorApplyGate.begin() else {
            notice = HomeLabelColorNotice(message: EagleLocalization.text(
                en: "App Name Color is still finishing the previous operation.",
                es: "Color de nombres todavía está terminando la operación anterior."
            ))
            return
        }

        func finishBeforeCall(_ message: String) {
            HomeLabelColorApplyGate.end()
            isApplying = false
            notice = HomeLabelColorNotice(message: message)
        }

        guard !enabled || policyAllowsApply else {
            finishBeforeCall(EagleLocalization.text(
                en: "Select the Advanced feature channel before applying.",
                es: "Selecciona el canal Avanzado antes de aplicar."
            ))
            return
        }
        guard supportedDevice else {
            finishBeforeCall(EagleLocalization.text(
                en: "No system call was sent. The access engine does not support this device and iOS version.",
                es: "No se envió ninguna llamada. El motor de acceso no admite este dispositivo y esta versión de iOS."
            ))
            return
        }
        guard !isdebugged() else {
            finishBeforeCall(EagleLocalization.text(
                en: "Stop the Xcode run and open Eagle manually from the Home Screen before applying.",
                es: "Detén la ejecución de Xcode y abre Eagle manualmente desde Inicio antes de aplicar."
            ))
            return
        }
        guard (mgr.dsready || laraReady), !mgr.rcSafetyLocked else {
            finishBeforeCall(EagleLocalization.text(
                en: "Prepare Eagle access first, or fully reopen Eagle if the safety lock is active.",
                es: "Prepara primero el acceso de Eagle o vuelve a abrir la app si el bloqueo de seguridad está activo."
            ))
            return
        }

        if let aura = mgr.preparedSpringBoardAuraAccess {
            applyLabelColorViaLara(aura, enabled: enabled,
                                   red: operationRGB.red, green: operationRGB.green, blue: operationRGB.blue)
            return
        }

        isApplying = true
        operationStage = EagleLocalization.text(
            en: "Preparing the current Home page…",
            es: "Preparando la página actual…"
        )

        access.prepareFreshSession { session, error in
            guard let session else {
                let reason = error ?? "Fresh SpringBoard session unavailable"
                let preflight =
                    reason.localizedCaseInsensitiveContains("access is not ready") ||
                    reason.localizedCaseInsensitiveContains("still running") ||
                    reason.localizedCaseInsensitiveContains("safety locked")
                if !preflight {
                    access.quarantine(reason: "Home label color session failed: \(reason)")
                }
                finishBeforeCall(reason)
                return
            }

            let targetPID = session.pid
            let currentPID = EagleHomeAppearanceAccess.currentSpringBoardPID()
            guard targetPID > 0,
                  currentPID == targetPID,
                  session.creatingExtraThread else {
                let reason = "Home label color session identity failed " +
                    "(target \(targetPID), current \(currentPID), isolated \(session.creatingExtraThread))"
                access.quarantine(reason: reason)
                finishBeforeCall(reason)
                return
            }

            let label = "Home Label Color \(UUID().uuidString)"
            guard access.beginExclusive(label: label, session: session) else {
                finishBeforeCall(EagleLocalization.text(
                    en: "Another protected operation is active. Wait and try again.",
                    es: "Hay otra operación protegida activa. Espera e inténtalo de nuevo."
                ))
                return
            }

            operationStage = enabled
                ? EagleLocalization.text(en: "Applying and verifying the text color…", es: "Aplicando y verificando el color del texto…")
                : EagleLocalization.text(en: "Restoring the automatic system color…", es: "Restaurando el color automático del sistema…")

            var nativeFinished = false
            var deadlineExceeded = false
            let deadlineWork = DispatchWorkItem {
                guard !nativeFinished else { return }
                deadlineExceeded = true
                cleanupRequired = true
                access.quarantine(
                    reason: "Home label color exceeded the 60-second safety deadline"
                )
                operationStage = EagleLocalization.text(
                    en: "Waiting safely · no automatic retry…",
                    es: "Esperando de forma segura · sin reintento automático…"
                )
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: deadlineWork)

            DispatchQueue.global(qos: .userInitiated).async {
                let result = session.applyLabelColor(
                    red: operationRGB.red,
                    green: operationRGB.green,
                    blue: operationRGB.blue,
                    enabled: enabled
                )
                let healthy = session.isHealthy
                let timedOut = session.lastCallTimedOut
                let processError = session.lastError
                let pidAfter = EagleHomeAppearanceAccess.currentSpringBoardPID()

                DispatchQueue.main.async {
                    nativeFinished = true
                    deadlineWork.cancel()
                    access.endExclusive(label: label)
                    HomeLabelColorApplyGate.end()
                    isApplying = false
                    lastResult = result

                    HomeLabelColorDiagnostics.log(
                        "native.end",
                        "result=\(result) target=\(targetPID) current=\(pidAfter) " +
                        "healthy=\(healthy) timeout=\(timedOut) error=\(processError ?? "none")"
                    )

                    if deadlineExceeded {
                        notice = HomeLabelColorNotice(message: EagleLocalization.text(
                            en: "The safety deadline expired. Fully close and reopen Eagle before using Restore on the same page.",
                            es: "Venció el límite de seguridad. Cierra y abre Eagle antes de usar Restaurar en la misma página."
                        ))
                        return
                    }

                    let transportVerified = healthy && !timedOut && pidAfter == targetPID
                    if !transportVerified || result == -7 || result == -12 {
                        cleanupRequired = true
                        access.quarantine(
                            reason: "Home label color unverified transport/result \(result)"
                        )
                        notice = HomeLabelColorNotice(message: EagleLocalization.text(
                            en: "The protected result could not be verified. Fully close Eagle, reopen it, return to the same page, and use Restore.",
                            es: "No se pudo verificar el resultado protegido. Cierra Eagle, vuelve a abrirla, regresa a la misma página y usa Restaurar."
                        ))
                        return
                    }

                    if enabled, result > 0 {
                        activePageCount = min(32, max(activePageCount, 0) + 1)
                        activeSpringBoardPID = Int(targetPID)
                        cleanupRequired = false
                        notice = HomeLabelColorNotice(message: EagleLocalization.text(
                            en: "Applied and verified the selected color on \(result) app name\(result == 1 ? "" : "s") on this page. Dock, folders, App Library, Island, and Prepare were not changed.",
                            es: "Se aplicó y verificó el color elegido en \(result) nombre\(result == 1 ? "" : "s") de apps de esta página. Dock, carpetas, Biblioteca, Isla y Preparar no cambiaron."
                        ), succeeded: true)
                    } else if !enabled, result > 0 {
                        activePageCount = max(0, activePageCount - 1)
                        if activePageCount == 0 { activeSpringBoardPID = 0 }
                        cleanupRequired = false
                        notice = HomeLabelColorNotice(message: EagleLocalization.text(
                            en: "Restored the automatic system color for \(result) app name\(result == 1 ? "" : "s") on this page.",
                            es: "Se restauró el color automático del sistema en \(result) nombre\(result == 1 ? "" : "s") de apps de esta página."
                        ), succeeded: true)
                    } else {
                        notice = HomeLabelColorNotice(
                            message: message(for: result, restoring: !enabled)
                        )
                    }
                }
            }
        }
    }

    // lara path: paint the label color through the prepared engine's sealed door.
    // No DarkSword RemoteCall session/watchdog — the door carries lara's own gate.
    // Same native result contract, so the same persistence/messages apply.
    private func applyLabelColorViaLara(
        _ aura: any EagleSpringBoardAuraAccess,
        enabled: Bool, red: Int32, green: Int32, blue: Int32
    ) {
        isApplying = true
        operationStage = enabled
            ? EagleLocalization.text(en: "Applying and verifying the text color…", es: "Aplicando y verificando el color del texto…")
            : EagleLocalization.text(en: "Restoring the automatic system color…", es: "Restaurando el color automático del sistema…")
        let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
        guard targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID else {
            HomeLabelColorApplyGate.end(); isApplying = false
            notice = HomeLabelColorNotice(message: EagleLocalization.text(
                en: "SpringBoard was unavailable through the prepared engine. Nothing was changed.",
                es: "SpringBoard no estaba disponible por el motor preparado. No se cambió nada."
            ))
            return
        }
        let box = EagleSpringBoardAuraAccessBox(aura)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = box.value.applyLabelColor(red: red, green: green, blue: blue, enabled: enabled)
            let pidAfter = EagleAuraStudioAccess.currentSpringBoardPID()
            DispatchQueue.main.async {
                HomeLabelColorApplyGate.end()
                isApplying = false
                lastResult = result
                HomeLabelColorDiagnostics.log(
                    "native.end",
                    "result=\(result) target=\(targetPID) current=\(pidAfter) engine=lara"
                )
                guard pidAfter == targetPID, result != -7, result != -12 else {
                    cleanupRequired = true
                    notice = HomeLabelColorNotice(message: EagleLocalization.text(
                        en: "The protected result could not be verified. Fully close Eagle, reopen it, return to the same page, and use Restore.",
                        es: "No se pudo verificar el resultado protegido. Cierra Eagle, vuelve a abrirla, regresa a la misma página y usa Restaurar."
                    ))
                    return
                }
                if enabled, result > 0 {
                    activePageCount = min(32, max(activePageCount, 0) + 1)
                    activeSpringBoardPID = Int(targetPID)
                    cleanupRequired = false
                    notice = HomeLabelColorNotice(message: EagleLocalization.text(
                        en: "Applied and verified the selected color on \(result) app name\(result == 1 ? "" : "s") on this page. Dock, folders, App Library, Island, and Prepare were not changed.",
                        es: "Se aplicó y verificó el color elegido en \(result) nombre\(result == 1 ? "" : "s") de apps de esta página. Dock, carpetas, Biblioteca, Isla y Preparar no cambiaron."
                    ), succeeded: true)
                } else if !enabled, result > 0 {
                    activePageCount = max(0, activePageCount - 1)
                    if activePageCount == 0 { activeSpringBoardPID = 0 }
                    cleanupRequired = false
                    notice = HomeLabelColorNotice(message: EagleLocalization.text(
                        en: "Restored the automatic system color for \(result) app name\(result == 1 ? "" : "s") on this page.",
                        es: "Se restauró el color automático del sistema en \(result) nombre\(result == 1 ? "" : "s") de apps de esta página."
                    ), succeeded: true)
                } else {
                    notice = HomeLabelColorNotice(message: message(for: result, restoring: !enabled))
                }
            }
        }
    }

    private func message(for result: Int32, restoring: Bool) -> String {
        switch result {
        case -2:
            return EagleLocalization.text(
                en: "SpringBoard did not expose a current root Home page with visible app names. Visit the desired page, reopen Eagle, and try again.",
                es: "SpringBoard no expuso una página raíz actual con nombres visibles. Visita la página deseada, vuelve a abrir Eagle e inténtalo otra vez."
            )
        case -3:
            return EagleLocalization.text(en: "The selected color is invalid.", es: "El color seleccionado no es válido.")
        case -4:
            return EagleLocalization.text(en: "The isolated protected thread was unavailable.", es: "El hilo protegido aislado no estaba disponible.")
        case -5:
            return EagleLocalization.text(en: "This device/build is outside the verified allowlist.", es: "Este dispositivo o versión no está en la lista verificada.")
        case -6:
            return EagleLocalization.text(en: "SpringBoard did not expose the complete label-image renderer.", es: "SpringBoard no expuso el renderizador completo de imágenes de nombres.")
        case -8:
            return EagleLocalization.text(en: "The current page hierarchy exceeded the safe limit.", es: "La jerarquía de la página superó el límite seguro.")
        case -9:
            return EagleLocalization.text(en: "This page already has Eagle-colored app names. Use Restore before applying another color.", es: "Esta página ya tiene nombres coloreados por Eagle. Usa Restaurar antes de aplicar otro color.")
        case -10:
            return EagleLocalization.text(
                en: "The color did not verify and the original system labels were restored.",
                es: "El color no se verificó y se restauraron los nombres originales del sistema."
            )
        case -13:
            return EagleLocalization.text(en: "The page exceeded the safe call budget before changing text.", es: "La página superó el presupuesto seguro antes de cambiar el texto.")
        case -14:
            return EagleLocalization.text(
                en: "iOS did not preserve the selected color in every copied label parameter. Nothing was attached or marked active.",
                es: "iOS no conservó el color elegido en todos los parámetros copiados. No se adjuntó ni marcó nada como activo."
            )
        default:
            return EagleLocalization.text(
                en: "App Name Color returned result \(result). \(restoring ? "Restore was not confirmed." : "No active state was recorded.")",
                es: "Color de nombres devolvió \(result). \(restoring ? "No se confirmó la restauración." : "No se registró ningún estado activo.")"
            )
        }
    }
}
