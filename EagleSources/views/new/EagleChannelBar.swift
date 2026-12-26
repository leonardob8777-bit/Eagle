import SwiftUI

/// Stable, Advanced and Laboratory: only their names, and one pill that slides to the chosen one. The further it
/// goes, the more it breaks, with the cracks of Eagle's icon: whole in Stable, one in Advanced, two in Laboratory.
struct EagleChannelBar: View {
    let selected: EagleReleaseChannel
    /// Inside a card it is told apart from it by its own tone.
    var inCard = false
    let select: (EagleReleaseChannel) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pill = EagleChannelPill(place: CGFloat(selected.level), count: EagleReleaseChannel.allCases.count)
        HStack(spacing: 0) {
            ForEach(EagleReleaseChannel.allCases) { channel in
                Button { select(channel) } label: {
                    EagleChannelName(title: channel.title).foregroundStyle(Color.primary.opacity(0.62))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(channel.title)
                .accessibilityValue(selected == channel ? EagleLocalization.text(en: "Active", es: "Activo") : "")
                .accessibilityAddTraits(selected == channel ? .isSelected : [])
                .accessibilityHint(channel.explanation)
            }
        }
        .overlay {
            // Each letter changes colour just as the pill reaches it.
            ZStack {
                pill.fill(EagleVisualTheme.actionFill)
                HStack(spacing: 0) {
                    ForEach(EagleReleaseChannel.allCases) {
                        EagleChannelName(title: $0.title).foregroundStyle(EagleVisualTheme.actionText)
                    }
                }
                .mask { pill }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        // The three always fit side by side and clear of the cracks, in every language.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: selected)
        .padding(5)
        .background(inCard ? Color(uiColor: .tertiarySystemFill) : Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(inCard ? 0 : 0.07), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"))
    }
}

/// One of the names, with the height the bar takes from it.
private struct EagleChannelName: View {
    let title: String
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 42

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
    }
}

/// The pill in its place along the bar, with the cracks it has there.
struct EagleChannelPill: Shape {
    /// From 0, the first one, to the last one.
    var place: CGFloat
    let count: Int

    var animatableData: CGFloat {
        get { place }
        set { place = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let place = min(max(place, 0), CGFloat(count - 1))
        let width = rect.width / CGFloat(count)
        let pill = CGRect(x: rect.minX + width * place, y: rect.minY, width: width, height: rect.height)
        let corner = min(13, pill.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: pill.minX + corner, y: pill.minY))
        // One comes down near an end, and the other goes up at the opposite one, clear of the name between them.
        crack(min(place, 1), at: CGPoint(x: pill.maxX - 18, y: pill.minY), pill.height, facing: 1, in: &path)
        path.addArc(tangent1End: CGPoint(x: pill.maxX, y: pill.minY), tangent2End: CGPoint(x: pill.maxX, y: pill.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: pill.maxX, y: pill.maxY), tangent2End: CGPoint(x: pill.minX, y: pill.maxY), radius: corner)
        crack(max(place - 1, 0), at: CGPoint(x: pill.minX + 18, y: pill.maxY), pill.height, facing: -1, in: &path)
        path.addArc(tangent1End: CGPoint(x: pill.minX, y: pill.maxY), tangent2End: CGPoint(x: pill.minX, y: pill.minY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: pill.minX, y: pill.minY), tangent2End: CGPoint(x: pill.maxX, y: pill.minY), radius: corner)
        path.closeSubpath()
        return path
    }

    private func crack(_ grown: CGFloat, at edge: CGPoint, _ height: CGFloat, facing: CGFloat, in path: inout Path) {
        let shape = EagleCrack.short
        for (index, point) in shape.enumerated() {
            // It opens right at the edge.
            let y = index == 0 || index == shape.count - 1 ? 0 : point.y * height * 0.42 * grown
            path.addLine(to: CGPoint(
                x: edge.x + facing * (point.x * 28 * grown + y * 0.3), y: edge.y + facing * y
            ))
        }
    }
}
