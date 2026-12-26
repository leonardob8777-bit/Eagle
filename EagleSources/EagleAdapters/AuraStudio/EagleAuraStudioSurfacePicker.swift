import SwiftUI

/// Aura surface navigation; state, storage and hardware checks stay with the screen.
@MainActor
struct EagleAuraStudioSurfacePicker {
    let readEditingIcons: () -> Bool
    let writeEditingIcons: (Bool) -> Void
    let readTarget: () -> EagleAuraStudioTarget
    let writeTarget: (EagleAuraStudioTarget) -> Void
    let islandAvailable: () -> Bool
    let operationInProgress: () -> Bool
    let modeTitle: (EagleAuraStudioTarget) -> String
    let localizedText: (String, String) -> String
    var readEditingBattery: (() -> Bool)? = nil
    var writeEditingBattery: ((Bool) -> Void)? = nil

    var surfaceProfilesCard: some View {
        HStack(spacing: 8) {
            ForEach(EagleAuraStudioTarget.allCases) { target in
                profileButton(for: target)
            }
            homeIconCompactLink
            if writeEditingBattery != nil {
                batteryCompactLink
            }
        }
    }

    func profileButton(for target: EagleAuraStudioTarget) -> some View {
        let isSelected = !readEditingIcons() && !(readEditingBattery?() ?? false) && readTarget() == target
        let isHardwareAvailable = target != .island || islandAvailable()

        return Button {
            writeEditingBattery?(false)
            writeEditingIcons(false)
            writeTarget(target)
        } label: {
            tile(
                title: target == .island ? "Island" : target.title,
                selected: isSelected
            )
        }
        .buttonStyle(EaglePressableStyle(kind: .card))
        .disabled(operationInProgress() || !isHardwareAvailable)
        .opacity(isHardwareAvailable ? 1 : 0.64)
        .accessibilityLabel(target.title)
        .accessibilityValue(modeTitle(target))
        .accessibilityHint(localizedText(
            isHardwareAvailable
                ? "Edits only this surface."
                : "This model has no verified Dynamic Island. Dock remains available.",
            isHardwareAvailable
                ? "Edita únicamente esta superficie."
                : "Este modelo no tiene una Dynamic Island verificada. El Dock sigue disponible."
        ))
    }

    var homeIconCompactLink: some View {
        Button {
            writeEditingBattery?(false)
            writeEditingIcons(true)
        } label: {
            tile(title: localizedText("Icons", "Iconos"), selected: readEditingIcons())
        }
        .buttonStyle(EaglePressableStyle(kind: .card))
        .disabled(operationInProgress())
        .accessibilityLabel(localizedText("Home Icon Neon", "Neón de iconos"))
    }

    var batteryCompactLink: some View {
        Button {
            writeEditingIcons(false)
            writeEditingBattery?(true)
        } label: {
            tile(title: localizedText("Battery", "Batería"), selected: readEditingBattery?() ?? false)
        }
        .buttonStyle(EaglePressableStyle(kind: .card))
        .disabled(operationInProgress())
        .accessibilityLabel(localizedText("Battery appearance", "Apariencia de batería"))
    }

    /// One option. Solid colours, so it reads the same on the light top of the backdrop as on the dark:
    /// the chosen one in the action colours (white with black text in dark appearance, black with white
    /// text in light), the others on their own opaque surface with a hairline.
    private func tile(title: String, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let ink: Color = selected ? EagleVisualTheme.actionText : .primary
        return Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 8)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .background(selected ? EagleVisualTheme.actionFill : Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay {
                // The chosen one keeps an edge too: at the top of the backdrop it is nearly its own colour.
                shape.strokeBorder(ink.opacity(selected ? 0.2 : 0.08), lineWidth: 1)
            }
            // At once: without this, letting go of the button would fade the colours.
            .animation(nil, value: selected)
            .contentShape(Rectangle())
    }
}
