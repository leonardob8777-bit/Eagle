import SwiftUI

struct GalleryFilterItem: Identifiable {
    let id: String
    let title: String
}

struct GalleryFilterBar: View {
    let items: [GalleryFilterItem]
    let selectedID: String
    let disabled: Bool
    let accessibilityPrefix: String
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                let selected = selectedID == item.id
                Button { onSelect(item.id) } label: {
                    Text(item.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .eagleGalleryTab(selected: selected)
                }
                .buttonStyle(EaglePressableStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("\(accessibilityPrefix)-filter-\(item.id)")
            }
        }
        .disabled(disabled)
    }
}

typealias GalleryPosition = EagleGalleryPosition

struct GalleryPositionControl: View {
    @Binding var x: Double
    @Binding var y: Double
    var disabled: Bool
    /// One row without its own card, for a screen that already groups its controls (Aura Studio).
    var compact = false

    @State private var step = 0.5
    @State private var resetTurns = 0.0

    var body: some View {
        if compact {
            compactRow
        } else {
            card
        }
    }

    private var compactRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                directions
                stepPicker
                    .fixedSize()
                resetButton
                    .foregroundStyle(x == 0 && y == 0 ? .tertiary : .primary)
            }
            // Below the arrows, so they stay under the finger when it appears.
            if x != 0 || y != 0 {
                coordinates
            }
        }
        // In one row the largest text sizes would push the first and last buttons out of the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .buttonStyle(EaglePressableStyle(kind: .swatch))
        .disabled(disabled)
        .accessibilityElement(children: .contain)
    }

    private var card: some View {
        VStack(spacing: 12) {
            HStack {
                Text(EagleLocalization.text(en: "Position", es: "Posición"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                stepPicker

                resetButton
            }

            HStack(spacing: 12) {
                directions
            }

            coordinates
        }
        .padding(14)
        // Opaque like the other cards, so it does not take the backdrop's fade through it.
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .buttonStyle(EaglePressableStyle())
        .disabled(disabled)
        .accessibilityElement(children: .contain)
    }

    private var coordinates: some View {
        Text(
            "X \(GalleryPosition.component(x).formatted()) · " +
                "Y \(GalleryPosition.component(y).formatted())"
        )
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        // On the card the coordinates roll to each new value; in the one-row layout they just change.
        .contentTransition(compact ? .identity : .numericText())
        .animation(compact ? nil : .easeOut(duration: 0.2), value: x)
        .animation(compact ? nil : .easeOut(duration: 0.2), value: y)
    }

    private var stepPicker: some View {
        Picker(
            EagleLocalization.text(en: "Step", es: "Paso"),
            selection: $step
        ) {
            ForEach([0.25, 0.5, 1.0], id: \.self) { value in
                Text(value.formatted() + " pt").tag(value)
            }
        }
        .pickerStyle(.menu)
        .tint(.primary)
    }

    private var resetButton: some View {
        Button {
            x = 0
            y = 0
            resetTurns += 1
        } label: {
            // On the card it winds back a full turn as the position resets; in one row nothing moves.
            Image(systemName: "arrow.counterclockwise")
                .rotationEffect(.degrees(-360 * resetTurns))
                .animation(compact ? nil : .spring(response: 0.5, dampingFraction: 0.75), value: resetTurns)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(EagleLocalization.text(
            en: "Reset position",
            es: "Restablecer posición"
        ))
        .accessibilityIdentifier("gallery-position-reset")
    }

    @ViewBuilder
    private var directions: some View {
        direction(
            "arrow.left", dx: -1, dy: 0,
            en: "Move left", es: "Mover a la izquierda"
        )
        direction(
            "arrow.up", dx: 0, dy: -1,
            en: "Move up", es: "Mover hacia arriba"
        )
        direction(
            "arrow.down", dx: 0, dy: 1,
            en: "Move down", es: "Mover hacia abajo"
        )
        direction(
            "arrow.right", dx: 1, dy: 0,
            en: "Move right", es: "Mover a la derecha"
        )
    }

    private func direction(
        _ symbol: String,
        dx: Double,
        dy: Double,
        en: String,
        es: String
    ) -> some View {
        Button {
            x = GalleryPosition.component(x + dx * step)
            y = GalleryPosition.component(y + dy * step)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                // In one row the arrows are narrower: the gaps between them count as button too.
                .contentShape(Rectangle().inset(by: compact ? -4 : 0))
        }
        .accessibilityLabel(EagleLocalization.text(en: en, es: es))
        .accessibilityIdentifier("gallery-position-\(symbol)")
        .disabled(
            (dx != 0 && GalleryPosition.component(x + dx * step) ==
                GalleryPosition.component(x)) ||
            (dy != 0 && GalleryPosition.component(y + dy * step) ==
                GalleryPosition.component(y))
        )
    }
}
