import SwiftUI
import UIKit
import Darwin

private struct HomeIconNeonNotice: Identifiable {
    let id = UUID()
    let message: String
    var succeeded = false
}

private enum HomeIconNeonStyle: Int, CaseIterable, Identifiable {
    case glow = 1
    case outline = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .glow: return EagleLocalization.text(en: "Glow", es: "Sombra")
        case .outline: return EagleLocalization.text(en: "Outline", es: "Contorno")
        }
    }

    var detail: String {
        switch self {
        case .glow:
            return EagleLocalization.text(
                en: "A soft neon light spreads beneath each icon.",
                es: "Una luz neón suave se difumina debajo de cada icono."
            )
        case .outline:
            return EagleLocalization.text(
                en: "A precise neon line follows the icon's real size.",
                es: "Una línea neón precisa sigue el tamaño real del icono."
            )
        }
    }
}

private enum HomeIconNeonPalette: Int, CaseIterable, Identifiable {
    case electric = 1
    case signalRed = 2
    case hotPink = 3
    case acidGreen = 4
    case ultraviolet = 5
    case amber = 6
    case custom = 7

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .electric: return EagleLocalization.text(en: "Electric blue", es: "Azul eléctrico")
        case .signalRed: return EagleLocalization.text(en: "Signal red", es: "Rojo señal")
        case .hotPink: return EagleLocalization.text(en: "Hot pink", es: "Rosa intenso")
        case .acidGreen: return EagleLocalization.text(en: "Acid green", es: "Verde ácido")
        case .ultraviolet: return EagleLocalization.text(en: "Ultraviolet", es: "Ultravioleta")
        case .amber: return EagleLocalization.text(en: "Amber", es: "Ámbar")
        case .custom: return EagleLocalization.text(en: "Custom", es: "Personalizado")
        }
    }

    var color: Color {
        switch self {
        case .electric: return .cyan
        case .signalRed: return .red
        case .hotPink: return .pink
        case .acidGreen: return .green
        case .ultraviolet: return .purple
        case .amber: return .orange
        case .custom: return .white
        }
    }
}

private enum HomeIconNeonDiagnostics {
    static func log(_ stage: String, _ detail: String = "") {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let suffix = detail.isEmpty ? "" : " \(detail)"
        globallogger.log(
            "[\(formatter.string(from: Date()))] " +
            "(eagle.home-icon-neon.apply) stage=\(stage)\(suffix)"
        )
    }
}

@MainActor
private enum HomeIconNeonApplyGate {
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

@MainActor
struct HomeIconNeonView: View {
    var embedded = false
    /// Aura Studio's own pieces around the embedded editor: its tabs above, its safety note below.
    var tabs: AnyView?
    var note: AnyView?
    var onOperationChange: ((Bool) -> Void)? = nil

    @ObservedObject private var mgr = EagleAccessManager.shared
    private var access: EagleHomeAppearanceAccess { EagleHomeAppearanceAccess(manager: mgr) }
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(EagleReleaseChannel.storageKey) private var releaseChannelRaw =
        EagleReleaseChannel.stable.rawValue
    @AppStorage("eagle.homeIconNeon.palette")
    private var selectedPaletteRaw = HomeIconNeonPalette.electric.rawValue
    @AppStorage("eagle.homeIconNeon.style")
    private var selectedStyleRaw = HomeIconNeonStyle.glow.rawValue
    @AppStorage("eagle.homeIconNeon.intensity")
    private var selectedIntensityRaw = 2
    @AppStorage("eagle.homeIconNeon.shadowIntensity")
    private var selectedShadowIntensityRaw = -1.0
    @AppStorage("eagle.homeIconNeon.customRed")
    private var customRed = 0.12
    @AppStorage("eagle.homeIconNeon.customGreen")
    private var customGreen = 0.78
    @AppStorage("eagle.homeIconNeon.customBlue")
    private var customBlue = 1.0
    @AppStorage("eagle.homeIconNeon.activePalette")
    private var activePaletteRaw = 0
    @AppStorage("eagle.homeIconNeon.activeIntensity")
    private var activeIntensityRaw = 0
    @AppStorage("eagle.homeIconNeon.activeShadowPercent")
    private var activeShadowPercent = -1
    @AppStorage("eagle.homeIconNeon.activeSpringBoardPID")
    private var activeSpringBoardPID = 0
    @AppStorage("eagle.homeIconNeon.activePageCount")
    private var activePageCount = 0
    @AppStorage("eagle.homeIconNeon.cleanupRequired")
    private var cleanupRequired = false

    @State private var isApplying = false
    @State private var operationStage = ""
    @State private var notice: HomeIconNeonNotice?
    @State private var lastResult: Int32?

    private var selectedPalette: HomeIconNeonPalette {
        get { HomeIconNeonPalette(rawValue: selectedPaletteRaw) ?? .electric }
        nonmutating set { selectedPaletteRaw = newValue.rawValue }
    }

    private var selectedStyle: HomeIconNeonStyle {
        get { HomeIconNeonStyle(rawValue: selectedStyleRaw) ?? .glow }
        nonmutating set { selectedStyleRaw = newValue.rawValue }
    }

    private var selectedShadowIntensity: Double {
        guard selectedShadowIntensityRaw.isFinite, selectedShadowIntensityRaw >= 0 else {
            return EagleAuraShadowIntensity.legacyIconUnit(
                preset: selectedIntensityRaw, style: selectedStyle.rawValue
            )
        }
        return EagleAuraShadowIntensity.unit(selectedShadowIntensityRaw)
    }

    private var shadowIntensityBinding: Binding<Double> {
        Binding(
            get: { selectedShadowIntensity },
            set: { selectedShadowIntensityRaw = EagleAuraShadowIntensity.unit($0) }
        )
    }

    private var customColor: Color {
        Color(red: customRed, green: customGreen, blue: customBlue)
    }

    private var selectedDisplayColor: Color {
        selectedPalette == .custom ? customColor : selectedPalette.color
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { customColor },
            set: { newValue in
                let resolved = UIColor(newValue).resolvedColor(with: .current)
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                if resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                    customRed = Double(red)
                    customGreen = Double(green)
                    customBlue = Double(blue)
                    selectedPalette = .custom
                }
            }
        )
    }

    private var selectedRGB: (red: Int32, green: Int32, blue: Int32) {
        let color = selectedPalette == .custom
            ? UIColor(customColor).resolvedColor(with: .current)
            : UIColor(selectedPalette.color).resolvedColor(with: .current)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return (0, 199, 255)
        }
        return (
            Int32((red * 255).rounded()),
            Int32((green * 255).rounded()),
            Int32((blue * 255).rounded())
        )
    }

    private var releaseChannel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: releaseChannelRaw)
    }

    private var policyAllowsApply: Bool {
        EagleFeaturePolicy.allows(.homeIconNeon, channel: releaseChannel)
    }

    // lara carries its own sealed icon-neon renderer + door, so a prepared lara
    // engine can apply where the DarkSword support table and dsready do not.
    private var laraReady: Bool { mgr.preparedSpringBoardAuraAccess != nil }
    private var supportedDevice: Bool {
        eagleSupportAssessment().allowsPrepare || laraReady
    }

    private var recordedPageCount: Int {
        max(activePageCount, activePaletteRaw != 0 ? 1 : 0)
    }

    private var hasRecordedEffect: Bool {
        recordedPageCount > 0 || cleanupRequired
    }

    var body: some View {
        Group {
            if embedded {
                compactEditor
            } else {
                standaloneEditor
            }
        }
        .eagleNotice(item: $notice, title: EagleLocalization.text(en: "Home Icon Neon", es: "Neón de iconos"),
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
        .onAppear {
            migrateShadowIntensity()
            reconcileState()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { reconcileState() }
        }
        .onChange(of: isApplying) { value in
            onOperationChange?(value)
        }
    }

    private var standaloneEditor: some View {
        ScrollView {
            VStack(spacing: 18) {
                previewCard
                styleCard
                paletteCard
                intensityCard
                scopeCard
                diagnosticsCard
            }
            .padding(20)
        }
        // Apply stays fixed at the bottom, in reach of the thumb; Prepare takes its place until ready.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EagleApplyBar(ready: mgr.dsready) {
                applyButton
                removeButton
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Home Icon Neon", es: "Neón de iconos"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isApplying)
    }

    private var compactEditor: some View {
        ScrollView {
            VStack(spacing: 12) {
                tabs
                compactPreview
                compactControls
                if !policyAllowsApply {
                    // Like the system's own footers: Apply would otherwise stay off without saying why.
                    channelNote
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                }
                note
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // The same bar as Island and Dock. Until Eagle is prepared, Aura Studio shows Prepare there.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if mgr.dsready {
                EagleApplyBar {
                    applyButton
                    removeButton
                }
                // Fixed to the screen, like the system's own bars: the largest sizes would cover the editor.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .multilineTextAlignment(.center)
            }
        }
    }

    /// The same single stage as Island and Dock in Aura Studio.
    private var compactPreview: some View {
            ZStack {
                EagleAuraAmbient(colors: [selectedDisplayColor, selectedDisplayColor])

                // The four apps carry the neon as it is applied: beneath each icon or along its edge.
                HStack(spacing: 22) {
                    ForEach(EagleStageAppIcon.App.allCases) { app in
                        EagleStageAppIcon(app: app, size: 60)
                            .overlay {
                                if selectedStyle == .outline {
                                    let outline = EagleIconOutlineGeometryMake(CGSize(width: 60, height: 60), 2)
                                    RoundedRectangle(cornerRadius: outline.outerCornerRadius, style: .continuous)
                                        .strokeBorder(selectedDisplayColor, lineWidth: outline.borderWidth)
                                        .padding(-outline.outset)
                                }
                            }
                            // As one piece: only the icon's outline casts light, not the drawing inside it.
                            .compositingGroup()
                            .shadow(
                                color: selectedDisplayColor.opacity(selectedShadowIntensity),
                                radius: selectedStyle == .glow ? 16 : 9.5
                            )
                    }
                }
                .eagleAuraPop("\(selectedPaletteRaw)|\(selectedStyleRaw)")
            }
            .eagleAuraStage(label: EagleLocalization.text(
                en: "Home icon preview, \(selectedStyle.title), \(selectedPalette.title)",
                es: "Vista previa del icono, \(selectedStyle.title), \(selectedPalette.title)"
            ))
    }

    private var compactControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(
                EagleLocalization.text(en: "Icon neon effect", es: "Efecto neón del icono"),
                selection: $selectedStyleRaw
            ) {
                ForEach(HomeIconNeonStyle.allCases) { style in
                    Text(style.title).tag(style.rawValue)
                }
            }
            .pickerStyle(.segmented)

            shadowIntensitySlider

            HStack(spacing: 0) {
                ForEach(HomeIconNeonPalette.allCases.filter { $0 != .custom }) { palette in
                    Button {
                        selectedPalette = palette
                    } label: {
                        EagleColorSwatch(fill: palette.color, selected: selectedPalette == palette)
                    }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
                    .accessibilityLabel(palette.title)
                    .accessibilityAddTraits(selectedPalette == palette ? .isSelected : [])
                }
                ColorPicker(
                    EagleLocalization.text(en: "Custom color", es: "Color personalizado"),
                    selection: customColorBinding,
                    supportsOpacity: false
                )
                .labelsHidden()
                // The system's well is 28 pt; the colours beside it, 34.
                .scaleEffect(34.0 / 28)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
        }
        .disabled(isApplying)
    }

    private var previewCard: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(EagleLocalization.text(
                    en: "Light up the current page",
                    es: "Ilumina la página actual"
                ))
                .font(.headline)
                Text(selectedStyle.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }

            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { index in
                    let outline = EagleIconOutlineGeometryMake(CGSize(width: 46, height: 46), 2)
                    RoundedRectangle(cornerRadius: selectedStyle == .outline ? outline.baseCornerRadius : 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(hue: Double(index) / 9.0, saturation: 0.78, brightness: 0.96),
                                    Color(hue: Double(index + 1) / 9.0, saturation: 0.86, brightness: 0.64),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 46, height: 46)
                        .overlay {
                            Image(systemName: index.isMultiple(of: 2) ? "sparkles" : "app.fill")
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        .shadow(
                            color: selectedDisplayColor.opacity(selectedShadowIntensity),
                            radius: selectedStyle == .glow
                                ? 16 * (46.0 / 60)
                                : 9.5 * (46.0 / 60)
                        )
                        .overlay {
                            if selectedStyle == .outline {
                                RoundedRectangle(cornerRadius: outline.outerCornerRadius, style: .continuous)
                                    .strokeBorder(
                                        selectedDisplayColor,
                                        lineWidth: outline.borderWidth
                                    )
                                    .padding(-outline.outset)
                            }
                        }
                }
            }
            .padding(.vertical, 5)
            .accessibilityHidden(true)

            Label(
                hasRecordedEffect
                    ? EagleLocalization.text(
                        en: cleanupRequired
                            ? "Cleanup required"
                            : "\(recordedPageCount) Home page\(recordedPageCount == 1 ? "" : "s") recorded",
                        es: cleanupRequired
                            ? "Se requiere limpieza"
                            : "\(recordedPageCount) página\(recordedPageCount == 1 ? "" : "s") registrada\(recordedPageCount == 1 ? "" : "s")"
                    )
                    : EagleLocalization.text(
                        en: "No icon glow recorded",
                        es: "Sin brillo de iconos registrado"
                    ),
                systemImage: cleanupRequired
                    ? "exclamationmark.triangle.fill"
                    : (activePaletteRaw != 0 ? "checkmark.circle.fill" : "circle")
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(cleanupRequired ? .orange : (activePaletteRaw != 0 ? .green : .secondary))
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.96), selectedDisplayColor.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .foregroundStyle(.white)
    }

    private var styleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(EagleLocalization.text(en: "Effect", es: "Efecto"))
                .font(.headline)
            Picker(
                EagleLocalization.text(en: "Icon neon effect", es: "Efecto neón del icono"),
                selection: $selectedStyleRaw
            ) {
                ForEach(HomeIconNeonStyle.allCases) { style in
                    Text(style.title).tag(style.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isApplying)

            Text(selectedStyle.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var paletteCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(EagleLocalization.text(en: "Neon color", es: "Color neón"))
                    .font(.headline)
                Spacer()
                Text(selectedPalette.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 44, maximum: 52), spacing: 12)],
                spacing: 12
            ) {
                ForEach(HomeIconNeonPalette.allCases.filter { $0 != .custom }) { palette in
                    Button {
                        selectedPalette = palette
                    } label: {
                        ZStack {
                            Circle()
                                .fill(palette.color)
                                .frame(width: 34, height: 34)
                                .shadow(color: palette.color.opacity(0.48), radius: 5)
                            if selectedPalette == palette {
                                Circle()
                                    .strokeBorder(.primary, lineWidth: 2.5)
                                    .frame(width: 42, height: 42)
                                    .transition(.eagleCheck)
                                Image(systemName: "checkmark")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .transition(.eagleCheck)
                            }
                        }
                        .frame(width: 48, height: 48)
                    }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
                    .disabled(isApplying)
                    .accessibilityLabel(palette.title)
                    .accessibilityAddTraits(selectedPalette == palette ? .isSelected : [])
                }
            }

            Divider()

            ColorPicker(
                EagleLocalization.text(en: "Choose any color", es: "Elegir cualquier color"),
                selection: customColorBinding,
                supportsOpacity: false
            )
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .disabled(isApplying)
            .accessibilityHint(EagleLocalization.text(
                en: "Selects Custom and uses this exact color for the icon glow.",
                es: "Selecciona Personalizado y usa este color exacto para el brillo."
            ))
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var intensityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            shadowIntensitySlider
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var shadowIntensitySlider: some View {
        EagleGalleryIntensityRow(
            title: EagleLocalization.text(en: "Shadow", es: "Sombra"),
            value: selectedShadowIntensity
        ) {
            Slider(value: shadowIntensityBinding, in: 0...1, step: 0.01)
                .disabled(isApplying)
                .accessibilityLabel(EagleLocalization.text(
                    en: "Icon shadow intensity", es: "Intensidad de sombra de los iconos"
                ))
                .accessibilityValue(selectedShadowIntensity <= 0.005
                    ? EagleLocalization.text(en: "No shadow", es: "Sin sombra")
                    : "\(EagleAuraShadowIntensity.percent(selectedShadowIntensity))%")
        }
    }

    private var scopeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                EagleLocalization.text(
                    en: "Current Home page only",
                    es: "Solo la página de inicio actual"
                ),
                systemImage: "checkmark.shield.fill"
            )
            .font(.headline)
            .foregroundStyle(.green)

            Text(EagleLocalization.text(
                en: "Before Apply, visit the Home page you want, then reopen Eagle. Eagle accepts only app icons from that current root page. Dock, App Library, folders, Dynamic Island, and Prepare are outside this transaction.",
                es: "Antes de Aplicar, visita la página de inicio deseada y vuelve a abrir Eagle. Eagle acepta únicamente iconos de apps de esa página raíz actual. Dock, Biblioteca de apps, carpetas, Dynamic Island y Preparar quedan fuera de esta transacción."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)

            Text(EagleLocalization.text(
                en: "This is a one-time page snapshot. SpringBoard may recreate icon views after changing pages, opening folders, rotating, or respringing. Return to the same page before Remove.",
                es: "Es una captura puntual de la página. SpringBoard puede recrear los iconos al cambiar de página, abrir carpetas, rotar o hacer respring. Vuelve a la misma página antes de Quitar."
            ))
            .font(.caption)
            .foregroundStyle(.orange)

            Text(EagleLocalization.text(
                en: "You can repeat Apply page by page. Up to 24 app icons are accepted on each page; two simultaneous pages were verified in the jailbreak lab.",
                es: "Puedes repetir Aplicar página por página. Se aceptan hasta 24 iconos de apps por página; el laboratorio jailbreak verificó dos páginas simultáneas."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var applyButton: some View {
        Button {
            run(intensity: 2)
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

    private var removeButton: some View {
        Button(role: .destructive) {
            run(intensity: 0)
        } label: {
            Text(EagleLocalization.text(en: "Remove from Current Page", es: "Quitar de la página actual"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15))
        .disabled(isApplying || !(mgr.dsready || laraReady) || mgr.rcSafetyLocked)
    }

    private var channelNote: Text {
        Text(EagleLocalization.text(
            en: "Switch the feature channel to Advanced to apply. Remove remains available for recovery.",
            es: "Cambia el canal de funciones a Avanzado para aplicar. Quitar sigue disponible para recuperación."
        ))
    }

    private var diagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(
                EagleLocalization.text(en: "Field-test status", es: "Estado de prueba"),
                systemImage: "stethoscope"
            )
            .font(.headline)

            Text(
                supportedDevice
                    ? EagleLocalization.text(
                        en: "The access engine supports this device. This effect still needs testing on each device and iOS version.",
                        es: "El motor de acceso admite este dispositivo. Este efecto aún necesita pruebas en cada dispositivo y versión de iOS."
                    )
                    : EagleLocalization.text(
                        en: "The access engine does not support this device and iOS version.",
                        es: "El motor de acceso no admite este dispositivo y esta versión de iOS."
                    )
            )
            .font(.footnote)
            .foregroundStyle(.secondary)

            if !policyAllowsApply {
                channelNote
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let lastResult {
                Text("Native result: \(lastResult)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }

            NavigationLink {
                LogsView(logger: globallogger)
            } label: {
                Label(
                    EagleLocalization.text(en: "Open Eagle Logs", es: "Abrir registros de Eagle"),
                    systemImage: "doc.text.magnifyingglass"
                )
                .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func migrateShadowIntensity() {
        let migrated = selectedShadowIntensity
        if selectedShadowIntensityRaw != migrated {
            selectedShadowIntensityRaw = migrated
        }
    }

    private func reconcileState() {
        guard hasRecordedEffect else { return }
        if activePageCount == 0, activePaletteRaw != 0 {
            activePageCount = 1
        }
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
            activePaletteRaw = 0
            activeIntensityRaw = 0
            activeShadowPercent = -1
            activeSpringBoardPID = 0
            activePageCount = 0
            cleanupRequired = false
        }
    }

    private func run(intensity: Int) {
        let removing = intensity == 0
        let operationStyle = selectedStyle
        let operationPalette = selectedPalette
        let operationRGB = selectedRGB
        let operationShadowPercent = EagleAuraShadowIntensity.percent(selectedShadowIntensity)
        HomeIconNeonDiagnostics.log(
            "request",
            "action=\(removing ? "remove" : "apply") style=\(operationStyle.rawValue) " +
            "palette=\(operationPalette.rawValue) " +
            "rgb=\(operationRGB.red),\(operationRGB.green),\(operationRGB.blue) " +
            "intensity=\(intensity) shadowPercent=\(operationShadowPercent) " +
            "device=\(devicemachine()) channel=\(releaseChannel.rawValue)"
        )

        guard !isApplying, HomeIconNeonApplyGate.begin() else {
            notice = HomeIconNeonNotice(message: EagleLocalization.text(
                en: "Home Icon Neon is still finishing the previous operation.",
                es: "Neón de iconos todavía está terminando la operación anterior."
            ))
            return
        }

        func finishBeforeCall(_ message: String) {
            HomeIconNeonApplyGate.end()
            isApplying = false
            notice = HomeIconNeonNotice(message: message)
        }

        guard removing || policyAllowsApply else {
            finishBeforeCall(EagleLocalization.text(
                en: "Select the Advanced feature channel before applying this field test.",
                es: "Selecciona el canal Avanzado antes de aplicar esta prueba."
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
            applyIconNeonViaLara(
                aura, removing: removing,
                styleRaw: Int32(operationStyle.rawValue),
                paletteRawForCall: Int32(removing ? 0 : operationPalette.rawValue),
                paletteRawForState: operationPalette.rawValue,
                red: operationRGB.red, green: operationRGB.green, blue: operationRGB.blue,
                shadowPercent: operationShadowPercent, intensity: intensity,
                isOutline: operationStyle == .outline
            )
            return
        }

        isApplying = true
        operationStage = EagleLocalization.text(
            en: "Preparing a fresh Home Screen session…",
            es: "Preparando una sesión nueva de Inicio…"
        )

        access.prepareFreshSession { session, error in
            guard let session else {
                let reason = error ?? "Fresh SpringBoard session unavailable"
                let preflight =
                    reason.localizedCaseInsensitiveContains("access is not ready") ||
                    reason.localizedCaseInsensitiveContains("still running") ||
                    reason.localizedCaseInsensitiveContains("safety locked")
                if !preflight {
                    access.quarantine(reason: "Home Icon Neon session failed: \(reason)")
                }
                finishBeforeCall(reason)
                return
            }

            let targetPID = session.pid
            let currentPID = EagleHomeAppearanceAccess.currentSpringBoardPID()
            guard targetPID > 0,
                  currentPID == targetPID,
                  session.creatingExtraThread else {
                let reason = "Home Icon Neon fresh-session identity check failed " +
                    "(target \(targetPID), current \(currentPID), isolated \(session.creatingExtraThread))"
                access.quarantine(reason: reason)
                finishBeforeCall(reason)
                return
            }

            let label = "Home Icon Neon \(UUID().uuidString)"
            guard access.beginExclusive(label: label, session: session) else {
                finishBeforeCall(EagleLocalization.text(
                    en: "Another protected operation is active. Wait and try again.",
                    es: "Hay otra operación protegida activa. Espera e inténtalo de nuevo."
                ))
                return
            }

            operationStage = removing
                ? EagleLocalization.text(en: "Removing only tagged icon glows…", es: "Quitando solo brillos etiquetados…")
                : operationStyle == .outline
                    ? EagleLocalization.text(en: "Staging and verifying icon outlines…", es: "Preparando y verificando los contornos…")
                    : EagleLocalization.text(en: "Staging and verifying icon glows…", es: "Preparando y verificando los brillos…")

            var nativeFinished = false
            var deadlineExceeded = false
            let deadlineWork = DispatchWorkItem {
                guard !nativeFinished else { return }
                deadlineExceeded = true
                cleanupRequired = true
                let reason = "Home Icon Neon exceeded the 60-second safety deadline"
                access.quarantine(reason: reason)
                operationStage = EagleLocalization.text(
                    en: "Waiting safely · no automatic retry will start…",
                    es: "Esperando de forma segura · no habrá reintento automático…"
                )
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: deadlineWork)
            let cancelDeadline: @MainActor @Sendable () -> Void = {
                deadlineWork.cancel()
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let result = session.applyIconNeon(
                    style: Int32(operationStyle.rawValue),
                    palette: Int32(removing ? 0 : operationPalette.rawValue),
                    intensity: Int32(intensity),
                    red: operationRGB.red,
                    green: operationRGB.green,
                    blue: operationRGB.blue,
                    shadowPercent: removing ? nil : operationShadowPercent
                )
                let healthy = session.isHealthy
                let timedOut = session.lastCallTimedOut
                let processError = session.lastError
                let pidAfter = EagleHomeAppearanceAccess.currentSpringBoardPID()
                DispatchQueue.main.async {
                    nativeFinished = true
                    cancelDeadline()
                    access.endExclusive(label: label)
                    HomeIconNeonApplyGate.end()
                    isApplying = false
                    lastResult = result

                    HomeIconNeonDiagnostics.log(
                        "native.end",
                        "result=\(result) target=\(targetPID) current=\(pidAfter) " +
                        "healthy=\(healthy) timeout=\(timedOut) error=\(processError ?? "none")"
                    )

                    if deadlineExceeded {
                        notice = HomeIconNeonNotice(message: EagleLocalization.text(
                            en: "The safety deadline expired. Fully close and reopen Eagle before another test, then use Remove on the same Home page.",
                            es: "Venció el límite de seguridad. Cierra y abre Eagle antes de otra prueba y usa Quitar en la misma página."
                        ))
                        return
                    }

                    let transportVerified = healthy && !timedOut && pidAfter == targetPID
                    if !transportVerified || result == -7 || result == -12 {
                        cleanupRequired = true
                        let reason = "Home Icon Neon unverified transport/result \(result)"
                        access.quarantine(reason: reason)
                        notice = HomeIconNeonNotice(message: EagleLocalization.text(
                            en: "The protected result could not be verified. No retry will start. Fully close Eagle, reopen it, return to the same page, and use Remove.",
                            es: "No se pudo verificar el resultado protegido. No habrá reintento. Cierra Eagle, vuelve a abrirla, regresa a la misma página y usa Quitar."
                        ))
                        return
                    }

                    if removing {
                        if result > 0 {
                            activePageCount = max(0, recordedPageCount - 1)
                            if activePageCount == 0 {
                                activePaletteRaw = 0
                                activeIntensityRaw = 0
                                activeShadowPercent = -1
                                activeSpringBoardPID = 0
                            }
                            notice = HomeIconNeonNotice(message: EagleLocalization.text(
                                en: "Removed \(result) tagged icon glow\(result == 1 ? "" : "s") from the current page. \(activePageCount) other page\(activePageCount == 1 ? " remains" : "s remain") recorded. Dock and Island were not changed.",
                                es: "Se quitaron \(result) brillo\(result == 1 ? "" : "s") etiquetado\(result == 1 ? "" : "s") de la página actual. Quedan \(activePageCount) página\(activePageCount == 1 ? "" : "s") registrada\(activePageCount == 1 ? "" : "s"). Dock e Isla no cambiaron."
                            ), succeeded: true)
                        } else if result == 0 {
                            cleanupRequired = true
                            notice = HomeIconNeonNotice(message: EagleLocalization.text(
                                en: "No tagged glow was found on this page. Return to the exact Home page where you applied it, then try Remove again.",
                                es: "No se encontró brillo etiquetado en esta página. Vuelve a la página exacta donde lo aplicaste e intenta Quitar otra vez."
                            ))
                        } else {
                            notice = HomeIconNeonNotice(message: message(for: result, removing: true))
                        }
                        return
                    }

                    if result > 0 {
                        let effectName = operationStyle == .outline
                            ? EagleLocalization.text(en: "neon outline", es: "contorno neón")
                            : EagleLocalization.text(en: "diffuse glow", es: "resplandor difuminado")
                        activePageCount = min(32, recordedPageCount + 1)
                        activePaletteRaw = operationPalette.rawValue
                        activeIntensityRaw = intensity
                        activeShadowPercent = Int(operationShadowPercent)
                        activeSpringBoardPID = Int(targetPID)
                        notice = HomeIconNeonNotice(message: EagleLocalization.text(
                            en: "Applied and verified \(effectName) on \(result) app icon\(result == 1 ? "" : "s") on this Home page. \(activePageCount) page\(activePageCount == 1 ? " is" : "s are") now recorded. Dock, folders, App Library, Island, and Prepare were not changed.",
                            es: "Se aplicó y verificó \(effectName) en \(result) icono\(result == 1 ? "" : "s") de esta página. Ahora hay \(activePageCount) página\(activePageCount == 1 ? "" : "s") registrada\(activePageCount == 1 ? "" : "s"). Dock, carpetas, Biblioteca, Isla y Preparar no cambiaron."
                        ), succeeded: true)
                    } else {
                        if result == -9 { cleanupRequired = true }
                        notice = HomeIconNeonNotice(message: message(for: result, removing: false))
                    }
                }
            }
        }
    }

    // lara path: paint the icon neon through the prepared engine's sealed door.
    // No DarkSword RemoteCall session/watchdog — the door carries lara's own gate.
    // Same native result contract, so the same persistence/messages apply.
    private func applyIconNeonViaLara(
        _ aura: any EagleSpringBoardAuraAccess,
        removing: Bool,
        styleRaw: Int32,
        paletteRawForCall: Int32,
        paletteRawForState: Int,
        red: Int32, green: Int32, blue: Int32,
        shadowPercent: Int32,
        intensity: Int,
        isOutline: Bool
    ) {
        isApplying = true
        operationStage = removing
            ? EagleLocalization.text(en: "Removing only tagged icon glows…", es: "Quitando solo brillos etiquetados…")
            : isOutline
                ? EagleLocalization.text(en: "Staging and verifying icon outlines…", es: "Preparando y verificando los contornos…")
                : EagleLocalization.text(en: "Staging and verifying icon glows…", es: "Preparando y verificando los brillos…")
        let targetPID = EagleAuraStudioAccess.currentSpringBoardPID()
        guard targetPID > 0, targetPID != EagleSpringBoardProcessIdentity.busyPID else {
            HomeIconNeonApplyGate.end(); isApplying = false
            notice = HomeIconNeonNotice(message: EagleLocalization.text(
                en: "SpringBoard was unavailable through the prepared engine. Nothing was changed.",
                es: "SpringBoard no estaba disponible por el motor preparado. No se cambió nada."
            ))
            return
        }
        let box = EagleSpringBoardAuraAccessBox(aura)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = box.value.applyIconNeon(
                style: styleRaw, palette: paletteRawForCall, intensity: Int32(intensity),
                red: red, green: green, blue: blue,
                shadowPercent: removing ? nil : shadowPercent
            )
            let pidAfter = EagleAuraStudioAccess.currentSpringBoardPID()
            DispatchQueue.main.async {
                HomeIconNeonApplyGate.end()
                isApplying = false
                lastResult = result
                HomeIconNeonDiagnostics.log(
                    "native.end",
                    "result=\(result) target=\(targetPID) current=\(pidAfter) engine=lara"
                )
                guard pidAfter == targetPID, result != -7, result != -12 else {
                    cleanupRequired = true
                    notice = HomeIconNeonNotice(message: EagleLocalization.text(
                        en: "The protected result could not be verified. No retry will start. Fully close Eagle, reopen it, return to the same page, and use Remove.",
                        es: "No se pudo verificar el resultado protegido. No habrá reintento. Cierra Eagle, vuelve a abrirla, regresa a la misma página y usa Quitar."
                    ))
                    return
                }
                if removing {
                    if result > 0 {
                        activePageCount = max(0, recordedPageCount - 1)
                        if activePageCount == 0 {
                            activePaletteRaw = 0; activeIntensityRaw = 0
                            activeShadowPercent = -1; activeSpringBoardPID = 0
                        }
                        notice = HomeIconNeonNotice(message: EagleLocalization.text(
                            en: "Removed \(result) tagged icon glow\(result == 1 ? "" : "s") from the current page. \(activePageCount) other page\(activePageCount == 1 ? " remains" : "s remain") recorded. Dock and Island were not changed.",
                            es: "Se quitaron \(result) brillo\(result == 1 ? "" : "s") etiquetado\(result == 1 ? "" : "s") de la página actual. Quedan \(activePageCount) página\(activePageCount == 1 ? "" : "s") registrada\(activePageCount == 1 ? "" : "s"). Dock e Isla no cambiaron."
                        ), succeeded: true)
                    } else if result == 0 {
                        cleanupRequired = true
                        notice = HomeIconNeonNotice(message: EagleLocalization.text(
                            en: "No tagged glow was found on this page. Return to the exact Home page where you applied it, then try Remove again.",
                            es: "No se encontró brillo etiquetado en esta página. Vuelve a la página exacta donde lo aplicaste e intenta Quitar otra vez."
                        ))
                    } else {
                        notice = HomeIconNeonNotice(message: message(for: result, removing: true))
                    }
                    return
                }
                if result > 0 {
                    let effectName = isOutline
                        ? EagleLocalization.text(en: "neon outline", es: "contorno neón")
                        : EagleLocalization.text(en: "diffuse glow", es: "resplandor difuminado")
                    activePageCount = min(32, recordedPageCount + 1)
                    activePaletteRaw = paletteRawForState
                    activeIntensityRaw = intensity
                    activeShadowPercent = Int(shadowPercent)
                    activeSpringBoardPID = Int(targetPID)
                    notice = HomeIconNeonNotice(message: EagleLocalization.text(
                        en: "Applied and verified \(effectName) on \(result) app icon\(result == 1 ? "" : "s") on this Home page. \(activePageCount) page\(activePageCount == 1 ? " is" : "s are") now recorded. Dock, folders, App Library, Island, and Prepare were not changed.",
                        es: "Se aplicó y verificó \(effectName) en \(result) icono\(result == 1 ? "" : "s") de esta página. Ahora hay \(activePageCount) página\(activePageCount == 1 ? "" : "s") registrada\(activePageCount == 1 ? "" : "s"). Dock, carpetas, Biblioteca, Isla y Preparar no cambiaron."
                    ), succeeded: true)
                } else {
                    if result == -9 { cleanupRequired = true }
                    notice = HomeIconNeonNotice(message: message(for: result, removing: false))
                }
            }
        }
    }

    private func message(for result: Int32, removing: Bool) -> String {
        switch result {
        case -2:
            return EagleLocalization.text(
                en: "SpringBoard did not expose a current root Home page with app icons. Visit the desired Home page once, reopen Eagle, and try again.",
                es: "SpringBoard no expuso una página raíz actual con iconos. Visita la página deseada, vuelve a abrir Eagle e inténtalo otra vez."
            )
        case -3:
            return EagleLocalization.text(en: "The selected effect, color, or intensity is invalid.", es: "El efecto, color o intensidad no son válidos.")
        case -4:
            return EagleLocalization.text(en: "The isolated protected thread was unavailable.", es: "El hilo protegido aislado no estaba disponible.")
        case -5:
            return EagleLocalization.text(en: "This device/build is outside the first safe allowlist.", es: "Este dispositivo o versión no está en la primera lista segura.")
        case -6:
            return EagleLocalization.text(en: "SpringBoard could not create the selected system neon color.", es: "SpringBoard no pudo crear el color neón seleccionado.")
        case -8:
            return EagleLocalization.text(en: "The current page hierarchy was larger or more ambiguous than the safe limit.", es: "La jerarquía de la página era mayor o más ambigua que el límite seguro.")
        case -9:
            return EagleLocalization.text(
                en: "Tagged icon glow already exists on this page. Use Remove before choosing another color or intensity.",
                es: "Ya existe brillo etiquetado en esta página. Usa Quitar antes de elegir otro color o intensidad."
            )
        case -10:
            return EagleLocalization.text(
                en: "The candidate did not verify and Eagle removed its staging views. Nothing was marked active.",
                es: "La candidata no se verificó y Eagle quitó las vistas temporales. Nada se marcó como activo."
            )
        case -11:
            return EagleLocalization.text(en: "The existing direct-child state could not be read safely.", es: "No se pudo leer con seguridad el estado de hijos directos.")
        case -13:
            return EagleLocalization.text(en: "The page exceeded the safe call budget before mutation.", es: "La página superó el presupuesto seguro antes de la mutación.")
        default:
            return EagleLocalization.text(
                en: "Home Icon Neon returned result \(result). \(removing ? "No cleanup was confirmed." : "Nothing was marked active.")",
                es: "Neón de iconos devolvió \(result). \(removing ? "No se confirmó la limpieza." : "Nada se marcó como activo.")"
            )
        }
    }
}

/// A flat colour of a row that shares the width evenly; the chosen one steps in a little and takes a
/// ring, like the system's own pickers. Used by the three surfaces of Aura Studio.
struct EagleColorSwatch<Fill: ShapeStyle>: View {
    let fill: Fill
    let selected: Bool

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 34, height: 34)
            .scaleEffect(selected ? 0.82 : 1)
            .overlay {
                Circle()
                    .strokeBorder(Color.primary, lineWidth: 2)
                    .frame(width: 38, height: 38)
                    .opacity(selected ? 1 : 0)
            }
            // At once: without this, letting go of the button would fade the ring in.
            .animation(nil, value: selected)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }
}
