import SwiftUI

/// "New": the blue dot iOS puts beside a just updated app, with the word in plain letters.
struct EagleNewBadge: View {
    var text = EagleLocalization.text(en: "New", es: "Nuevo")
    /// In a row the card is background enough. Over artwork it sits on a dark capsule, like HOT.
    var inRow = false

    var body: some View {
        if inRow {
            label
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                // The row's name keeps the space at the largest text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            label
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Color(white: 0.05), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
        }
    }

    private var label: some View {
        HStack(spacing: inRow ? 6 : 4) {
            Circle()
                .fill(Color(uiColor: .systemBlue))
                .frame(width: inRow ? 7 : 6, height: inRow ? 7 : 6)
            Text(text)
        }
        .fixedSize()
    }
}
