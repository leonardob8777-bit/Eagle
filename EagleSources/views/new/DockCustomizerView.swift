import SwiftUI
import UIKit

private struct EagleDockAlert: Identifiable {
    let id = UUID()
    let message: String
    var succeeded = false
}

struct DockCustomizerView: View {
    @ObservedObject private var mgr = EagleAccessManager.shared
    @AppStorage("eagle.dock.capacity") private var selectedCapacity = 5
    @AppStorage("rcDockUnlimited") private var allowExtendedCapacity = false
    @AppStorage("eagle.dock.extendedCapacity") private var extendedCapacity = 7
    @AppStorage("eagle.dock.backgroundRecipeHidden") private var hideDockBackground = false

    @State private var isApplying = false
    @State private var alert: EagleDockAlert?

    private let capacities = [4, 5, 6]
    /// The chosen capacity's card slides between the three choices instead of jumping.
    @Namespace private var capacitySelection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                dockPreview
                capacityPicker
                extendedCapacityControls
                Label(
                    EagleLocalization.text(
                        en: "After applying, drag apps into the new spaces. A respring returns the standard Dock.",
                        es: "Después de aplicar, arrastra apps a los espacios nuevos. Un respring devuelve el Dock estándar."
                    ),
                    systemImage: "hand.draw"
                )
                .font(.footnote)
                .opacity(0.7)
                .eagleBackdropText()
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        // Apply stays fixed at the bottom, in reach of the thumb.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EagleApplyBar(ready: true) {
                applyButton
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle("Dock")
        .navigationBarTitleDisplayMode(.inline)
        .eagleNotice(item: $alert, title: "Dock", kind: { $0.succeeded ? .success : .error }) { $0.message }
        .overlay {
            if isApplying {
                ZStack {
                    Color.black.opacity(0.14).ignoresSafeArea()
                    VStack(spacing: 12) {
                        EagleRainbowSpinner(size: 28)
                        Text(EagleLocalization.text(
                            en: "Updating the Dock…",
                            es: "Actualizando el Dock…"
                        ))
                            .font(.headline)
                    }
                    .padding(22)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .transition(.eagleWorking)
            }
        }
    }

    /// The real Dock straight on Eagle's backdrop, with Dock Gallery's proportions (the iPhone's Dock
    /// width, 102.33 pt tall, 40 pt corners at that size) and the chosen number of apps, which
    /// rearrange as the choice changes. No box around it: the backdrop shows through, as in the galleries.
    private var dockPreview: some View {
        let count = EagleStoredThemeValues.dockPreviewCapacity(selectedCapacity)

        return GeometryReader { proxy in
            // Size from this window, so Split View does not shrink the Dock against
            // the iPad's full screen width. Cap the mock at an iPhone-sized Dock.
            let actualWidth = min(max(proxy.size.width, 250), 430)
            let actualHeight: CGFloat = 102.333333
            let width = min(proxy.size.width, actualWidth)
            let scale = width / actualWidth
            let height = actualHeight * scale
            let icon = (count >= 6 ? 46 : (count == 5 ? 52 : 60)) * scale
            let spacing = (count >= 6 ? 9 : (count == 5 ? 14 : 24)) * scale
            let shape = RoundedRectangle(cornerRadius: 40 * scale, style: .circular)

            VStack(spacing: 14) {
                HStack(spacing: 7) {
                    ForEach(0..<3, id: \.self) { page in
                        Circle()
                            .fill(Color.white.opacity(page == 0 ? 0.9 : 0.35))
                            .frame(width: 6, height: 6)
                    }
                }
                .eagleBackdropText()

                ZStack {
                    EagleDockWallpaperLight(width: width, height: height)

                    if !hideDockBackground {
                        shape.fill(.ultraThinMaterial)
                        shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    }

                    HStack(spacing: spacing) {
                        ForEach(0..<count, id: \.self) { index in
                            RoundedRectangle(cornerRadius: icon * 0.225, style: .continuous)
                                .fill(previewColor(for: index).gradient)
                                .frame(width: icon, height: icon)
                                .overlay {
                                    Image(systemName: previewSymbol(for: index))
                                        .font(.system(size: icon * 0.42, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }
                .frame(width: width, height: height)
                .animation(.spring(response: 0.42, dampingFraction: 0.8), value: count)
                .animation(.easeInOut(duration: 0.2), value: hideDockBackground)
            }
            .environment(\.colorScheme, .dark)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(
            en: "Dock preview with \(count) apps",
            es: "Vista previa del Dock con \(count) apps"
        ))
    }

    /// Three large choices, each with a miniature of its Dock.
    private var capacityPicker: some View {
        HStack(spacing: 10) {
            ForEach(capacities, id: \.self) { capacity in
                let selected = capacity == selectedCapacity
                Button {
                    guard !selected else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        selectedCapacity = capacity
                    }
                } label: {
                    VStack(spacing: 8) {
                        HStack(spacing: 2.5) {
                            ForEach(0..<capacity, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .frame(width: 8, height: 8)
                            }
                        }
                        .opacity(0.55)
                        Text("\(capacity)")
                            .font(.title.weight(.bold))
                            .monospacedDigit()
                        Text(capacityLabel(capacity))
                            .font(.caption.weight(.semibold))
                            .opacity(0.75)
                    }
                    .foregroundStyle(selected ? EagleVisualTheme.actionText : Color.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                            if selected {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(EagleVisualTheme.actionFill)
                                    .matchedGeometryEffect(id: "capacity", in: capacitySelection)
                            }
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(.primary.opacity(selected ? 0 : 0.06), lineWidth: 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(EaglePressableStyle())
                .accessibilityLabel("\(capacity) · \(capacityLabel(capacity))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var applyButton: some View {
        Button(action: applySelectedCapacity) {
            Text(selectedCapacity == 4 && UIDevice.current.userInterfaceIdiom != .pad
                 ? EagleLocalization.text(en: "Restore Standard Dock", es: "Restaurar Dock estándar")
                 : EagleLocalization.text(en: "Apply \(selectedCapacity)-Icon Dock", es: "Aplicar Dock de \(selectedCapacity) iconos"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EagleApplyButtonStyle(busy: isApplying))
        .disabled(isApplying)
    }

    private var safeExtendedCapacity: Int {
        min(max(extendedCapacity, 7), 50)
    }

    private var usesPreparedDockAccess: Bool { mgr.preparedSpringBoardAuraAccess != nil }

    private var extendedCapacityBinding: Binding<Int> {
        Binding(
            get: { safeExtendedCapacity },
            set: { extendedCapacity = min(max($0, 7), 50) }
        )
    }

    private var extendedCapacityControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $allowExtendedCapacity) {
                Text(EagleLocalization.text(
                    en: "Extended Dock capacity",
                    es: "Capacidad ampliada del Dock"
                ))
                    .font(.headline)
            }

            if allowExtendedCapacity {
                if usesPreparedDockAccess {
                    Text(EagleLocalization.text(
                        en: "The current prepared access supports 4, 5 or 6 Dock icons. Extended capacity is unavailable through this access.",
                        es: "El acceso preparado actual admite 4, 5 o 6 iconos en el Dock. La capacidad ampliada no está disponible con este acceso."
                    ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Stepper(value: extendedCapacityBinding, in: 7...50) {
                    Text("\(safeExtendedCapacity)")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }

                Text(EagleLocalization.text(
                    en: "Extended capacity changes only after Apply. The preview above shows 4–6 icons. Check the result on the Home Screen; the 7–50 range needs testing on your iOS version.",
                    es: "La capacidad ampliada solo cambia al pulsar Aplicar. La vista previa de arriba muestra de 4 a 6 iconos. Comprueba el resultado en la pantalla de inicio; el rango de 7 a 50 requiere pruebas en tu versión de iOS."
                ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text(EagleLocalization.text(
                    en: "Restoring from Eagle System or Settings cannot bring back an extended Dock count. Reapply it here afterwards.",
                    es: "Restaurar desde Eagle System o Ajustes no puede recuperar un Dock ampliado. Vuelve a aplicarlo aquí después."
                ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    applyDockCapacity(safeExtendedCapacity)
                } label: {
                    Text(EagleLocalization.text(
                        en: "Apply \(safeExtendedCapacity)-Icon Dock",
                        es: "Aplicar Dock de \(safeExtendedCapacity) iconos"
                    ))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: isApplying))
                // Forced always-on at the architect's request: anyone may try extended
                // capacity at their own risk. The runtime check below and the native
                // prepared-access engine (returns -101 for >6) remain the real guards,
                // so an unsupported path reports it rather than breaking the Dock.
                .accessibilityIdentifier("eagle-dock-extended-apply")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .disabled(isApplying)
    }

    private func capacityLabel(_ capacity: Int) -> String {
        switch capacity {
        case 4:
            return UIDevice.current.userInterfaceIdiom == .pad
                ? EagleLocalization.text(en: "4 icons", es: "4 iconos")
                : EagleLocalization.text(en: "Original", es: "Original")
        case 5:
            return EagleLocalization.text(en: "Balanced", es: "Equilibrado")
        default:
            return EagleLocalization.text(en: "Compact", es: "Compacto")
        }
    }

    private func previewColor(for index: Int) -> Color {
        let colors: [Color] = [.green, .blue, .indigo, .orange, .pink, .teal]
        return colors[index % colors.count]
    }

    private func previewSymbol(for index: Int) -> String {
        let symbols = ["phone.fill", "safari.fill", "message.fill", "music.note", "camera.fill", "envelope.fill"]
        return symbols[index % symbols.count]
    }

    private func applySelectedCapacity() {
        applyDockCapacity(selectedCapacity)
    }

    private func applyDockCapacity(_ capacity: Int) {
        guard !isApplying else { return }
        guard UIApplication.shared.applicationState == .active,
              !mgr.dsrunning, !mgr.rcrunning,
              !mgr.rcSafetyLocked else {
            finishWithError(mgr.rcLastError ?? EagleLocalization.text(
                en: "Finish the current operation before changing the Dock.",
                es: "Termina la operación actual antes de cambiar el Dock."
            ))
            return
        }
        guard capacities.contains(capacity) ||
              (allowExtendedCapacity && (7...50).contains(capacity)) else {
            finishWithError(EagleLocalization.text(
                en: "Choose 4, 5, or 6 Dock icons, or enable the extended 7–50 range.",
                es: "Elige 4, 5 o 6 iconos para el Dock, o activa el rango ampliado de 7 a 50."
            ))
            return
        }
        isApplying = true

        if let preparedAccess = mgr.preparedSpringBoardAuraAccess {
            // Forced at the architect's request: let the extended request reach the native
            // prepared-access engine instead of pre-blocking it here. The engine still
            // returns -101 ("only 4, 5 or 6") for unsupported counts and does not change
            // the Dock, so an extended attempt is tried at the user's own risk and a path
            // that cannot do it reports that rather than breaking the Dock.
            applyPreparedDockCapacity(preparedAccess, capacity: capacity)
            return
        }

        let applyWithSession = {
            guard let process = self.mgr.sbProc else {
                self.finishWithError(EagleLocalization.text(
                    en: "Eagle connected to SpringBoard but did not receive a live session.",
                    es: "Eagle se conectó a SpringBoard, pero no recibió una sesión activa."
                ))
                return
            }

            let operationLabel = "Dock capacity \(UUID().uuidString)"
            guard self.mgr.beginExclusiveRemoteCall(label: operationLabel, expectedSession: process) else {
                self.finishWithError(self.mgr.rcLastError ?? EagleLocalization.text(
                    en: "The Dock session is busy or unavailable.",
                    es: "La sesión del Dock está ocupada o no está disponible."
                ))
                return
            }
            // An accepted native call does not prove the visible Dock count.
            // Treat a pending extended request as possibly active for Undo.
            if capacity > 6 {
                UserDefaults.standard.set(true, forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let capacityResult = EagleRemoteSpringBoardEffects().setDockIconCount(
                    session: process,
                    count: Int32(capacity)
                )
                let healthy = process.isHealthy && !process.lastCallTimedOut
                DispatchQueue.main.async {
                    if !healthy {
                        self.mgr.quarantineRemoteCall(reason: "Dock capacity session failed verification")
                    }
                    self.mgr.endExclusiveRemoteCall(label: operationLabel)
                    self.isApplying = false
                    if healthy && capacityResult == 0 && capacity <= 6 {
                        UserDefaults.standard.set(false, forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey)
                    }
                    if !healthy {
                        self.alert = EagleDockAlert(message: EagleLocalization.text(
                            en: "The Dock update could not be verified. Fully close and reopen Eagle before another operation.",
                            es: "No se pudo verificar el cambio del Dock. Cierra Eagle completamente y vuelve a abrirlo antes de otra operación."
                        ))
                    } else if capacityResult == 0 {
                        self.alert = EagleDockAlert(message: capacity > 6
                            ? EagleLocalization.text(
                                en: "SpringBoard reported success for the \(capacity)-icon Dock request. Check the visible result on the Home Screen; it can vary by iOS version.",
                                es: "SpringBoard informó que la solicitud de \(capacity) iconos para el Dock tuvo éxito. Comprueba el resultado visible en la pantalla de inicio; puede variar según la versión de iOS."
                            )
                            : EagleLocalization.text(
                                en: "The Dock now accepts \(capacity) icons. Return to the Home Screen and drag apps into the new spaces.",
                                es: "El Dock ahora acepta \(capacity) iconos. Vuelve a la pantalla de inicio y arrastra apps a los espacios nuevos."
                            ), succeeded: true)
                    } else {
                        self.alert = EagleDockAlert(message: self.message(forResult: capacityResult))
                    }
                }
            }
        }

        if mgr.rcready, mgr.sbProc != nil {
            applyWithSession()
            return
        }

        guard mgr.dsready else {
            finishWithError(EagleLocalization.text(
                en: "Complete Eagle setup before changing the Dock.",
                es: "Completa la preparación de Eagle antes de cambiar el Dock."
            ))
            return
        }

        mgr.rcinit(process: "SpringBoard") { success in
            if success {
                applyWithSession()
            } else {
                let detail = self.mgr.rcLastError?.trimmingCharacters(in: .whitespacesAndNewlines)
                self.finishWithError(detail?.isEmpty == false
                    ? detail!
                    : EagleLocalization.text(
                        en: "Eagle could not start the live SpringBoard session.",
                        es: "Eagle no pudo iniciar la sesión en vivo con SpringBoard."
                    ))
            }
        }
    }

    private func applyPreparedDockCapacity(_ access: any EagleSpringBoardAuraAccess, capacity: Int) {
        let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
        guard targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID else {
            finishWithError(EagleLocalization.text(
                en: "SpringBoard is busy or unavailable. The Dock was not changed.",
                es: "SpringBoard está ocupado o no está disponible. No se cambió el Dock."
            ))
            return
        }
        let box = EagleSpringBoardAuraAccessBox(access)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = box.value.applyDockCapacity(Int32(capacity))
            let currentPID = EagleAuraStudioAccess.currentSpringBoardPID()
            DispatchQueue.main.async {
                self.isApplying = false
                guard currentPID == targetPID else {
                    self.alert = EagleDockAlert(message: EagleLocalization.text(
                        en: "SpringBoard changed during the Dock update. The result was not verified.",
                        es: "SpringBoard cambió durante la actualización del Dock. No se verificó el resultado."
                    ))
                    return
                }
                guard result == 0 else {
                    self.alert = EagleDockAlert(message: self.message(forResult: result))
                    return
                }
                UserDefaults.standard.set(false, forKey: EagleStoredThemeValues.extendedDockMayBeActiveKey)
                self.alert = EagleDockAlert(message: EagleLocalization.text(
                    en: "The Dock now accepts \(capacity) icons. Return to the Home Screen and drag apps into the new spaces.",
                    es: "El Dock ahora acepta \(capacity) iconos. Vuelve a la pantalla de inicio y arrastra apps a los espacios nuevos."
                ), succeeded: true)
            }
        }
    }

    private func finishWithError(_ message: String) {
        DispatchQueue.main.async {
            self.isApplying = false
            self.alert = EagleDockAlert(message: message)
        }
    }

    private func message(forResult result: Int32) -> String {
        switch result {
        case -100:
            return EagleLocalization.text(
                en: "The prepared SpringBoard session was unavailable. The Dock was not changed.",
                es: "La sesión preparada de SpringBoard no estaba disponible. No se cambió el Dock."
            )
        case -101:
            return EagleLocalization.text(
                en: "The current prepared access supports only 4, 5 or 6 Dock icons.",
                es: "El acceso preparado actual admite solo 4, 5 o 6 iconos en el Dock."
            )
        case -2:
            return EagleLocalization.text(
                en: "SpringBoard did not expose its icon controller.",
                es: "SpringBoard no mostró su controlador de iconos."
            )
        case -3:
            return EagleLocalization.text(
                en: "Eagle could not find the active Dock. Unlock the iPhone, visit the Home Screen once, and try again.",
                es: "Eagle no encontró el Dock activo. Desbloquea el iPhone, visita la pantalla de inicio una vez e inténtalo de nuevo."
            )
        case -4:
            return EagleLocalization.text(
                en: "Eagle could not verify a compatible editable Dock layout.",
                es: "Eagle no pudo verificar una disposición del Dock compatible y editable."
            )
        case -5:
            return EagleLocalization.text(
                en: "SpringBoard could not confirm the Dock update.",
                es: "SpringBoard no pudo confirmar el cambio del Dock."
            )
        default:
            return EagleLocalization.text(
                en: "The Dock was found, but iOS did not accept the new capacity.",
                es: "Se encontró el Dock, pero iOS no aceptó la nueva capacidad."
            )
        }
    }

}

/// Soft wallpaper light behind Dock previews (Dock, Hide Island & Dock Background), so its frosted glass picks up color the way
/// the real Dock does over a wallpaper. Heavily blurred: no edges, no box.
struct EagleDockWallpaperLight: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let blob = height * 1.05
        ZStack {
            Circle()
                .fill(Color(red: 0.52, green: 0.34, blue: 0.98))
                .frame(width: blob, height: blob)
                .offset(x: -width * 0.28, y: height * 0.06)
            Circle()
                .fill(Color(red: 0.16, green: 0.74, blue: 0.88))
                .frame(width: blob * 0.95, height: blob * 0.95)
                .offset(x: width * 0.02, y: -height * 0.08)
            Circle()
                .fill(Color(red: 0.98, green: 0.46, blue: 0.56))
                .frame(width: blob * 0.9, height: blob * 0.9)
                .offset(x: width * 0.30, y: height * 0.08)
        }
        .opacity(0.78)
        .blur(radius: height * 0.36)
        .frame(width: width, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
