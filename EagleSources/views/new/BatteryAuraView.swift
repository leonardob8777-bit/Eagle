import SwiftUI
import UIKit

private struct BatteryAuraNotice: Identifiable {
    let id = UUID()
    let message: String
}

/// The direct renderer returns a count only after original getters read back.
nonisolated enum BatteryAuraRestoreFeedback {
    static func message(for restoredViews: Int32, localizedText: (String, String) -> String) -> String? {
        guard restoredViews > 0 else { return nil }
        return localizedText(
            "Original appearance was restored and read back on \(restoredViews) SpringBoard battery view.",
            "Se restauró y se comprobó el aspecto original en \(restoredViews) vista de batería de SpringBoard."
        )
    }
}

private enum BatteryAuraStyle: Int, CaseIterable, Identifiable {
    case fill = 1, full = 2, neon = 3, numbers = 4
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .fill: return EagleLocalization.text(en: "Fill", es: "Carga")
        case .full: return EagleLocalization.text(en: "Full", es: "Completa")
        case .neon: return EagleLocalization.text(en: "Neon", es: "Neón")
        case .numbers: return EagleLocalization.text(en: "Numbers", es: "Números")
        }
    }
    var summary: String {
        switch self {
        case .fill: return EagleLocalization.text(en: "Color inside the original battery outline.", es: "Color dentro del contorno original de la batería.")
        case .full: return EagleLocalization.text(en: "Color the battery drawing and keep its real percentage.", es: "Colorea el dibujo de batería y conserva su porcentaje real.")
        case .neon: return EagleLocalization.text(en: "Color and a soft shadow around the system battery.", es: "Color y una sombra suave alrededor de la batería del sistema.")
        case .numbers: return EagleLocalization.text(en: "Keep the real percentage and hide the battery drawing. Text keeps its system color when iOS does not expose a color setter.", es: "Conserva el porcentaje real y oculta el dibujo de batería. El texto conserva el color del sistema si iOS no permite cambiarlo.")
        }
    }
}

private enum BatteryAuraDiagnostics {
    static func log(_ stage: String, _ detail: String = "") {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        globallogger.log("[\(formatter.string(from: Date()))] (eagle.battery.direct) stage=\(stage) \(detail)")
    }
}

@MainActor
private enum BatteryAuraApplyGate {
    private static var operationInFlight = false
    static func begin() -> Bool {
        guard !operationInFlight else { return false }
        operationInFlight = true
        return true
    }
    static func end() { operationInFlight = false }
}

nonisolated enum BatteryAuraNativeResult {
    static let nativeText: Int32 = 1 << 16
    static let moreSaved: Int32 = 1 << 17
    static let flags = nativeText | moreSaved
    static func count(_ value: Int32) -> Int32 { value & 0xFFFF }
    static func isVerified(_ value: Int32, restoring: Bool) -> Bool {
        guard value >= 0, value & ~(flags | 0xFFFF) == 0 else { return false }
        if restoring { return value & nativeText == 0 && count(value) <= 1 }
        return value & moreSaved == 0 && count(value) == 1
    }
    static func needsQuarantine(result: Int32, expectedPID: Int32, currentPID: Int32, healthy: Bool, timedOut: Bool) -> Bool {
        !healthy || timedOut || expectedPID <= 0 || currentPID != expectedPID || [-7, -23, -24].contains(result)
    }
}

struct BatteryAuraView: View {
    let embedded: Bool
    let tabs: AnyView?
    let note: AnyView?
    let onOperationChange: ((Bool) -> Void)?
    init(embedded: Bool = false, tabs: AnyView? = nil, note: AnyView? = nil,
         onOperationChange: ((Bool) -> Void)? = nil) {
        self.embedded = embedded; self.tabs = tabs; self.note = note
        self.onOperationChange = onOperationChange
    }

    @ObservedObject private var mgr = EagleAccessManager.shared
    @Environment(\.scenePhase) private var scenePhase
    private var access: EagleBatteryAuraAccess { EagleBatteryAuraAccess(manager: mgr) }
    @AppStorage("eagle.batteryAura.red") private var red = 0.22
    @AppStorage("eagle.batteryAura.green") private var green = 0.92
    @AppStorage("eagle.batteryAura.blue") private var blue = 0.48
    @AppStorage("eagle.batteryAura.style") private var selectedStyleRaw = BatteryAuraStyle.neon.rawValue
    @AppStorage("eagle.batteryAura.shadowIntensity") private var shadowIntensity = 1.0
    @AppStorage("eagle.batteryAura.activeStyle") private var activeStyleRaw = 0
    @AppStorage("eagle.batteryAura.activeRed") private var activeRed = 56
    @AppStorage("eagle.batteryAura.activeGreen") private var activeGreen = 235
    @AppStorage("eagle.batteryAura.activeBlue") private var activeBlue = 122
    @AppStorage("eagle.batteryAura.activeShadowIntensity") private var activeShadow = 1.0
    @AppStorage("eagle.batteryAura.lastVerified") private var lastVerified = false
    @AppStorage("eagle.batteryAura.activeSpringBoardPID") private var activeSpringBoardPID = 0
    @AppStorage("eagle.batteryAura.nativeTextColor") private var usesNativeText = true
    @State private var isApplying = false
    @State private var safetyBlocked = false
    @State private var notice: BatteryAuraNotice?

    private var selectedStyle: BatteryAuraStyle {
        get { BatteryAuraStyle(rawValue: selectedStyleRaw) ?? .neon }
        nonmutating set { selectedStyleRaw = newValue.rawValue }
    }
    // lara carries its own sealed battery renderer, so a prepared lara engine can
    // apply where the DarkSword OS table (iOS 17/18 only) and dsready do not.
    private var laraReady: Bool { mgr.preparedSpringBoardAuraAccess != nil }
    private var supportedOS: Bool { [17, 18].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) || laraReady }
    private var locked: Bool { safetyBlocked || mgr.rcSafetyLocked }
    private var disabled: Bool { isApplying || locked || !supportedOS || !(mgr.dsready || laraReady) }
    private var intensity: Double { EagleAuraShadowIntensity.unit(shadowIntensity) }
    private func channel(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }

    // Match the named palette used by the existing Dock color constructor.
    private var paletteColor: Color {
        let r = Int((channel(red) * 255).rounded()), g = Int((channel(green) * 255).rounded()), b = Int((channel(blue) * 255).rounded())
        let value: UIColor
        if r > 205 && g < 125 && b < 155 { value = .systemRed }
        else if r > 205 && g < 120 && b > 100 { value = .systemPink }
        else if g > 180 && r < 145 && b < 175 { value = .systemGreen }
        else if b > 185 && r < 145 && g < 180 { value = .systemBlue }
        else if r > 205 && g > 195 && b < 135 { value = .systemYellow }
        else if r > 180 && g > 125 && b < 120 { value = .systemOrange }
        else if r >= 150 && b > 155 && g < 155 { value = .systemPurple }
        else if (r + g + b) / 3 > 215 { value = .white }
        else if (r + g + b) / 3 < 55 { value = .black }
        else { value = .systemCyan }
        return Color(uiColor: value)
    }
    private var colorBinding: Binding<Color> {
        Binding(get: { Color(red: channel(red), green: channel(green), blue: channel(blue)) }, set: { value in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(value).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            red = channel(Double(r)); green = channel(Double(g)); blue = channel(Double(b))
        })
    }
    private var shadowBinding: Binding<Double> {
        Binding(get: { intensity }, set: { shadowIntensity = EagleAuraShadowIntensity.unit($0) })
    }

    var body: some View {
        Group {
            if embedded { content }
            else { content.eagleScreenBackdrop().navigationTitle("Battery").navigationBarTitleDisplayMode(.inline) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !embedded || mgr.dsready || laraReady {
                EagleApplyBar(ready: mgr.dsready || laraReady) { applyButton; restoreButton }
            }
        }
        .eagleNotice(item: $notice, title: EagleLocalization.text(en: "Battery", es: "Batería")) { $0.message }
        .onAppear { reconcileVerifiedProfile() }
        .onChange(of: mgr.dsready) { _ in reconcileVerifiedProfile() }
        .onChange(of: scenePhase) { phase in if phase == .active { reconcileVerifiedProfile() } }
        .onChange(of: isApplying) { value in onOperationChange?(value) }
        .overlay {
            if isApplying {
                ZStack {
                    Color.black.opacity(0.14).ignoresSafeArea()
                    VStack(spacing: 12) {
                        EagleRainbowSpinner(size: 28)
                        Text(EagleLocalization.text(en: "Checking battery appearance…", es: "Comprobando el aspecto de la batería…")).font(.headline)
                    }.padding(22).background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius: 18))
                }.transition(.eagleWorking)
            }
        }
    }
    private var content: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let tabs { tabs }
                previewCard
                controlsCard
                scopeCard
                if let note { note }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
    }
    private var previewCard: some View {
        VStack(spacing: 16) {
            ZStack {
                LinearGradient(colors: [.black, paletteColor.opacity(0.18), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack {
                    Text("9:41"); Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "cellularbars"); Image(systemName: "wifi"); batteryGlyph
                    }
                }.font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 24)
            }.frame(height: 116).clipShape(RoundedRectangle(cornerRadius: 22))
            Text(lastVerified && activeStyleRaw != 0
                ? EagleLocalization.text(en: "Last application verified on SpringBoard", es: "Última aplicación verificada en SpringBoard")
                : EagleLocalization.text(en: "Battery appearance preview", es: "Vista previa de la batería"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity).background(.thinMaterial).clipShape(RoundedRectangle(cornerRadius: 24))
    }
    private var batteryGlyph: some View {
        Group {
            if selectedStyle == .numbers {
                Text("72").font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(usesNativeText ? Color.white : paletteColor)
            } else {
                HStack(spacing: 2) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(selectedStyle == .fill ? .white : paletteColor, lineWidth: 1.6).frame(width: 34, height: 17)
                        RoundedRectangle(cornerRadius: 2.2).fill(paletteColor).frame(width: 24, height: 12).offset(x: -2)
                        Text("72").font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(Color.black)
                    }
                    Capsule().fill(selectedStyle == .fill ? .white : paletteColor).frame(width: 2.5, height: 7)
                }
            }
        }.shadow(color: paletteColor.opacity(0.95 * intensity), radius: selectedStyle == .neon ? 6 : 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(EagleLocalization.text(en: "Battery preview, example 72 percent", es: "Vista previa de batería, ejemplo 72 por ciento"))
    }
    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            Picker(EagleLocalization.text(en: "Style", es: "Estilo"), selection: Binding(get: { selectedStyle }, set: { selectedStyle = $0 })) {
                ForEach(BatteryAuraStyle.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Text(selectedStyle.summary).font(.footnote).foregroundStyle(.secondary)
            ColorPicker(EagleLocalization.text(en: "System palette color", es: "Color de la paleta del sistema"), selection: colorBinding, supportsOpacity: false)
            HStack(spacing: 14) {
                ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                    Button { red = preset.0; green = preset.1; blue = preset.2 } label: {
                        Circle().fill(Color(red: preset.0, green: preset.1, blue: preset.2)).frame(width: 32, height: 32)
                    }.buttonStyle(EaglePressableStyle(kind: .swatch))
                }
            }
            EagleGalleryIntensityRow(title: EagleLocalization.text(en: "Shadow intensity", es: "Intensidad de sombra"), value: intensity) {
                Slider(value: shadowBinding, in: 0...1, step: 0.01)
                    .accessibilityLabel(EagleLocalization.text(en: "Shadow intensity", es: "Intensidad de sombra"))
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial).clipShape(RoundedRectangle(cornerRadius: 24))
    }
    private var scopeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(supportedOS ? EagleLocalization.text(en: "Home Screen battery · experimental", es: "Batería de Inicio · experimental") : EagleLocalization.text(en: "Unavailable on this iOS version", es: "No disponible en esta versión de iOS")).font(.subheadline.weight(.semibold))
            Text(EagleLocalization.text(en: "Appearance options depend on the controls exposed by iOS 17 or 18. If a change cannot be verified, Eagle attempts to restore the preceding appearance. Other apps may draw their own status bar. Numbers uses the real iOS percentage; battery level and health are unchanged.", es: "Las opciones de aspecto dependen de los controles que exponga iOS 17 o 18. Si un cambio no se verifica, Eagle intenta restaurar el aspecto anterior. Otras apps pueden dibujar su propia barra de estado. Números usa el porcentaje real de iOS; la carga y la salud de la batería no cambian.")).font(.footnote).foregroundStyle(.secondary)
            if locked { Text(EagleLocalization.text(en: "The previous operation could not be verified. Fully close and reopen Eagle before another test.", es: "No se pudo verificar la operación anterior. Cierra y abre Eagle completamente antes de otra prueba.")).font(.footnote).foregroundStyle(.orange) }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial).clipShape(RoundedRectangle(cornerRadius: 24))
    }
    private var applyButton: some View {
        Button { apply(style: selectedStyle.rawValue) } label: {
            Text(EagleLocalization.text(en: "Apply Battery", es: "Aplicar batería"))
                .font(.headline).foregroundStyle(EagleVisualTheme.actionText)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(EagleVisualTheme.actionFill).clipShape(RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(EagleApplyButtonStyle(fill: nil, busy: isApplying)).disabled(disabled)
    }
    private var restoreButton: some View {
        Button { apply(style: 0) } label: {
            Text(EagleLocalization.text(en: "Restore System Battery", es: "Restaurar batería del sistema")).frame(maxWidth: .infinity).frame(height: 48)
        }.buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15)).disabled(disabled)
    }
    private var presets: [(Double, Double, Double)] {
        [(0.22, 0.92, 0.48), (0.10, 0.78, 1), (1, 0.16, 0.62), (1, 0.62, 0.12), (0.62, 0.25, 1), (1, 1, 1)]
    }

    private func finish(_ message: String) {
        BatteryAuraApplyGate.end(); isApplying = false; notice = BatteryAuraNotice(message: message)
    }
    private func reconcileVerifiedProfile() {
        guard lastVerified else { return }
        guard mgr.dsready else { lastVerified = false; return }
        let pid = EagleBatteryAuraAccess.currentSpringBoardPID()
        if pid <= 0 || Int(pid) != activeSpringBoardPID { lastVerified = false }
    }
    private func apply(style: Int) {
        guard !isApplying else { return }
        guard supportedOS, (mgr.dsready || laraReady), !locked, !isdebugged() else {
            notice = BatteryAuraNotice(message: EagleLocalization.text(en: "Prepare access on a supported iOS 17 or 18 device before applying. A safety-locked session must be reopened.", es: "Prepara el acceso en un dispositivo con iOS 17 o 18 antes de aplicar. Una sesión bloqueada debe abrirse de nuevo."))
            return
        }
        if let aura = mgr.preparedSpringBoardAuraAccess {
            applyViaLara(aura, style: style)
            return
        }
        guard BatteryAuraApplyGate.begin() else { return }
        isApplying = true
        let redValue = Int32((channel(red) * 255).rounded())
        let greenValue = Int32((channel(green) * 255).rounded())
        let blueValue = Int32((channel(blue) * 255).rounded())
        let shadowValue = EagleAuraShadowIntensity.percent(shadowIntensity)
        let label = "Battery Aura \(UUID().uuidString.prefix(8))"
        BatteryAuraDiagnostics.log("request", "style=\(style) shadow=\(shadowValue) fresh=1")
        access.prepareFreshSession { session, error in
            guard let session else {
                BatteryAuraDiagnostics.log("session.rejected", error ?? "missing-session")
                self.reconcileVerifiedProfile()
                self.finish(EagleLocalization.text(en: "A fresh SpringBoard battery session could not be verified.", es: "No se pudo verificar una sesión nueva de batería de SpringBoard."))
                return
            }
            let preparedPID = EagleBatteryAuraAccess.currentSpringBoardPID()
            guard session.isHealthy, !session.lastCallTimedOut, session.creatingExtraThread,
                session.pid > 0, session.pid == preparedPID, !self.mgr.rcSafetyLocked else {
                if !session.isHealthy || session.lastCallTimedOut || session.pid != preparedPID {
                    self.safetyBlocked = true; self.lastVerified = false
                    self.access.quarantine(reason: "Battery session could not be verified")
                }
                BatteryAuraDiagnostics.log("session.rejected", error ?? session.lastError ?? "invalid-session")
                self.finish(EagleLocalization.text(en: "A fresh SpringBoard battery session could not be verified.", es: "No se pudo verificar una sesión nueva de batería de SpringBoard."))
                return
            }
            guard self.access.beginExclusive(label: label, session: session) else {
                self.finish(EagleLocalization.text(en: "Another system operation is still running.", es: "Otra operación del sistema sigue en curso."))
                return
            }
            let targetPID = session.pid
            DispatchQueue.global(qos: .userInitiated).async {
                let result = session.apply(red: redValue, green: greenValue, blue: blueValue, style: Int32(style), shadowPercent: shadowValue)
                DispatchQueue.main.async {
                    self.access.endExclusive(label: label)
                    // Revalidate at admission, after the worker and immediately
                    // before any persisted applied state can change.
                    let currentPID = EagleBatteryAuraAccess.currentSpringBoardPID()
                    let uncertain = BatteryAuraNativeResult.needsQuarantine(result: result, expectedPID: targetPID, currentPID: currentPID, healthy: session.isHealthy, timedOut: session.lastCallTimedOut)
                    BatteryAuraDiagnostics.log("result", "style=\(style) result=\(result) target=\(targetPID) current=\(currentPID) uncertain=\(uncertain)")
                    if uncertain || (result >= 0 && !BatteryAuraNativeResult.isVerified(result, restoring: style == 0)) {
                        let reason = EagleLocalization.text(en: "Battery appearance could not be verified.", es: "No se pudo verificar el aspecto de la batería.")
                        BatteryAuraDiagnostics.log("failure.detail", session.lastError ?? reason)
                        self.safetyBlocked = true; self.lastVerified = false
                        self.access.quarantine(reason: reason)
                        self.finish(reason + " " + EagleLocalization.text(en: "Fully close and reopen Eagle before another test.", es: "Cierra y abre Eagle completamente antes de otra prueba."))
                        return
                    }
                    guard BatteryAuraNativeResult.isVerified(result, restoring: style == 0) else {
                        self.finish(self.message(for: result)); return
                    }
                    let count = BatteryAuraNativeResult.count(result)
                    if style == 0 {
                        if result & BatteryAuraNativeResult.moreSaved != 0 {
                            self.lastVerified = false
                            self.finish(EagleLocalization.text(en: "The checked battery view was restored. Other saved views remain; tap Restore again.", es: "Se restauró la vista de batería comprobada. Quedan otras vistas guardadas; pulsa Restaurar de nuevo."))
                        } else {
                            self.activeStyleRaw = 0; self.lastVerified = false; self.activeSpringBoardPID = 0
                            self.finish(BatteryAuraRestoreFeedback.message(for: count, localizedText: { EagleLocalization.text(en: $0, es: $1) }) ?? EagleLocalization.text(en: "No saved Battery appearance was found on the exposed SpringBoard views.", es: "No se encontró un aspecto de batería guardado en las vistas expuestas de SpringBoard."))
                        }
                    } else {
                        self.activeStyleRaw = style; self.activeRed = Int(redValue); self.activeGreen = Int(greenValue); self.activeBlue = Int(blueValue)
                        self.activeShadow = Double(shadowValue) / 100; self.lastVerified = true
                        self.activeSpringBoardPID = Int(targetPID)
                        if style == BatteryAuraStyle.numbers.rawValue {
                            self.usesNativeText = result & BatteryAuraNativeResult.nativeText != 0
                        }
                        self.finish(self.usesNativeText && style == BatteryAuraStyle.numbers.rawValue
                            ? EagleLocalization.text(en: "Numbers only was verified. iOS keeps the percentage's native text color on this battery view.", es: "Se verificó Solo números. iOS conserva el color nativo del porcentaje en esta vista de batería.")
                            : EagleLocalization.text(en: "Battery appearance was applied and read back on the SpringBoard view. Return to Home to check it.", es: "Se aplicó y se comprobó el aspecto de la batería de SpringBoard. Vuelve a Inicio para verlo."))
                    }
                }
            }
        }
    }

    // lara path: paint through the prepared engine's sealed battery door. No
    // DarkSword RemoteCall session — the door carries lara's own VFS/kernel gate.
    // The native result follows the SAME contract, so it feeds the same handler.
    private func applyViaLara(_ aura: any EagleSpringBoardAuraAccess, style: Int) {
        guard BatteryAuraApplyGate.begin() else { return }
        isApplying = true
        let redValue = Int32((channel(red) * 255).rounded())
        let greenValue = Int32((channel(green) * 255).rounded())
        let blueValue = Int32((channel(blue) * 255).rounded())
        let shadowValue = EagleAuraShadowIntensity.percent(shadowIntensity)
        BatteryAuraDiagnostics.log("request", "style=\(style) shadow=\(shadowValue) engine=lara")
        let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
        guard targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID else {
            self.reconcileVerifiedProfile()
            self.finish(EagleLocalization.text(en: "A fresh SpringBoard battery session could not be verified.", es: "No se pudo verificar una sesión nueva de batería de SpringBoard."))
            return
        }
        let box = EagleSpringBoardAuraAccessBox(aura)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = box.value.applyBattery(shadowPercent: shadowValue, red: redValue, green: greenValue, blue: blueValue, style: Int32(style))
            DispatchQueue.main.async {
                let currentPID = EagleAuraStudioAccess.currentSpringBoardPID()
                let uncertain = BatteryAuraNativeResult.needsQuarantine(result: result, expectedPID: targetPID, currentPID: currentPID, healthy: true, timedOut: false)
                BatteryAuraDiagnostics.log("result", "style=\(style) result=\(result) target=\(targetPID) current=\(currentPID) engine=lara uncertain=\(uncertain)")
                if uncertain || (result >= 0 && !BatteryAuraNativeResult.isVerified(result, restoring: style == 0)) {
                    self.lastVerified = false
                    self.finish(EagleLocalization.text(en: "Battery appearance could not be verified.", es: "No se pudo verificar el aspecto de la batería."))
                    return
                }
                guard BatteryAuraNativeResult.isVerified(result, restoring: style == 0) else {
                    self.finish(self.message(for: result)); return
                }
                let count = BatteryAuraNativeResult.count(result)
                if style == 0 {
                    if result & BatteryAuraNativeResult.moreSaved != 0 {
                        self.lastVerified = false
                        self.finish(EagleLocalization.text(en: "The checked battery view was restored. Other saved views remain; tap Restore again.", es: "Se restauró la vista de batería comprobada. Quedan otras vistas guardadas; pulsa Restaurar de nuevo."))
                    } else {
                        self.activeStyleRaw = 0; self.lastVerified = false; self.activeSpringBoardPID = 0
                        self.finish(BatteryAuraRestoreFeedback.message(for: count, localizedText: { EagleLocalization.text(en: $0, es: $1) }) ?? EagleLocalization.text(en: "No saved Battery appearance was found on the exposed SpringBoard views.", es: "No se encontró un aspecto de batería guardado en las vistas expuestas de SpringBoard."))
                    }
                } else {
                    self.activeStyleRaw = style; self.activeRed = Int(redValue); self.activeGreen = Int(greenValue); self.activeBlue = Int(blueValue)
                    self.activeShadow = Double(shadowValue) / 100; self.lastVerified = true
                    self.activeSpringBoardPID = Int(targetPID)
                    if style == BatteryAuraStyle.numbers.rawValue {
                        self.usesNativeText = result & BatteryAuraNativeResult.nativeText != 0
                    }
                    self.finish(self.usesNativeText && style == BatteryAuraStyle.numbers.rawValue
                        ? EagleLocalization.text(en: "Numbers only was verified. iOS keeps the percentage's native text color on this battery view.", es: "Se verificó Solo números. iOS conserva el color nativo del porcentaje en esta vista de batería.")
                        : EagleLocalization.text(en: "Battery appearance was applied and read back on the SpringBoard view. Return to Home to check it.", es: "Se aplicó y se comprobó el aspecto de la batería de SpringBoard. Vuelve a Inicio para verlo."))
                }
            }
        }
    }
    private func message(for result: Int32) -> String {
        switch result {
        case -2, -8: return EagleLocalization.text(en: "SpringBoard did not expose a drawable battery view. Visit Home once, then return to Eagle.", es: "SpringBoard no expuso una batería dibujable. Visita Inicio una vez y vuelve a Eagle.")
        case -5: return EagleLocalization.text(en: "Battery appearance currently supports iOS 17 and 18.", es: "El aspecto de batería admite por ahora iOS 17 y 18.")
        case -11: return EagleLocalization.text(en: "This battery view does not expose the required readable color setters. Nothing was applied.", es: "Esta vista de batería no expone los setters de color con lectura posterior necesarios. No se aplicó nada.")
        case -12: return EagleLocalization.text(en: "Numbers only is unavailable on this battery view: iOS did not expose a readable percentage control and reversible drawing colors. Nothing was applied.", es: "Solo números no está disponible en esta batería: iOS no expuso un control legible de porcentaje y colores reversibles del dibujo. No se aplicó nada.")
        case -10: return EagleLocalization.text(en: "iOS repainted the battery during verification. Eagle restored the preceding appearance.", es: "iOS volvió a pintar la batería durante la comprobación. Eagle restauró el aspecto anterior.")
        default: return EagleLocalization.text(en: "The battery change was not verified. The preceding appearance was preserved when it could be read back.", es: "No se verificó el cambio de batería. Se conservó el aspecto anterior cuando pudo comprobarse.")
        }
    }
}
