import SwiftUI

/// The arrow at the end of a row that opens something: heavy, with flat ends, and split over its point by the same
/// cut as Eagle's icons. It takes the place of Apple's thin one.
struct EagleEnterArrow: View {
    /// It grows with the text beside it.
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private static let size = CGSize(width: 8.667, height: 13)
    private static let drawing: Path = {
        let arrow = CGMutablePath(), cut = CGMutablePath()
        arrow.addLines(between: [(0, 0), (3.333, 0), (8.667, 6.5), (3.333, 13), (0, 13), (5.333, 6.5)].map { CGPoint(x: $0.0, y: $0.1) })
        arrow.closeSubpath()
        // From the inner corner, across the upper arm: both pieces stay solid at this size.
        let slope: CGFloat = 37.3 / 69
        cut.move(to: CGPoint(x: 5.333 - 20, y: 6.2 + 20 * slope))
        cut.addLine(to: CGPoint(x: 5.333 + 20, y: 6.2 - 20 * slope))
        return Path(arrow.subtracting(cut.copy(strokingWithWidth: 1.25, lineCap: .butt, lineJoin: .miter, miterLimit: 10)))
    }()

    var body: some View {
        Self.drawing
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .fill(.secondary)
            .frame(width: Self.size.width * scale, height: Self.size.height * scale)
            .accessibilityHidden(true)
    }
}

/// A row of a list that opens a page, with Eagle's arrow. iOS 16 cannot take its own arrow out, so there it stays.
struct EagleEnterLink<Destination: View, Label: View>: View {
    private let destination: Destination
    private let label: Label

    init(destination: Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    var body: some View {
        if #available(iOS 17.0, *) {
            NavigationLink(destination: destination) {
                HStack(spacing: 10) {
                    label.frame(maxWidth: .infinity, alignment: .leading)
                    EagleEnterArrow()
                }
            }
            .navigationLinkIndicatorVisibility(.hidden)
        } else {
            NavigationLink(destination: destination) { label }
        }
    }
}

/// What opens in place, under its own row: the same arrow, that turns down.
struct EagleDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .default) { configuration.isExpanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                configuration.label
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                EagleEnterArrow()
                    .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .accessibilityValue(configuration.isExpanded
            ? EagleLocalization.text(en: "Expanded", es: "Abierto")
            : EagleLocalization.text(en: "Collapsed", es: "Cerrado"))
        if configuration.isExpanded { configuration.content }
    }
}
