import SwiftUI

/// Behind Settings: the cracks of Eagle's icon, thin and few. They come in from the sides of the screen, where
/// nothing is written, and stay there while the list goes over them. Appearance only.
struct EagleSettingsCracks: View {
    var body: some View {
        EagleSideCracks()
            .fill(Color.white.opacity(0.88))
            .accessibilityHidden(true)
    }
}

extension Color {
    /// The cards of Settings, which let a little of the cracks through.
    static func eagleSettingsCard(opaque: Bool) -> Color {
        Color(uiColor: .secondarySystemGroupedBackground).opacity(opaque ? 1 : 0.88)
    }
}

private struct EagleSideCracks: Shape {
    private struct Place {
        /// Traced from the icon, in 1024ths of it, from the point where it comes in: x goes inwards.
        let crack: [CGFloat]
        let onRight: Bool
        /// How far down the screen it comes in, from 0 to 1.
        let at: CGFloat
        let size: CGFloat
        var flipped = false
    }

    private static let topCorner: [CGFloat] = [
        0, 0, 36, 0, 88, 69, 86, 106, 121, 124, 178, 178, 110, 150, 105, 151, 129, 178, 108, 230, 124, 317,
        88, 230, 94, 187, 40, 151, 27, 95, 0, 77
    ]
    private static let bottomCorner: [CGFloat] = [
        0, -128, 50, -163, 87, -236, 170, -274, 183, -316, 233, -345, 268, -402, 247, -334, 205, -300, 204, -249,
        134, -199, 130, -181, 177, -177, 214, -148, 282, -150, 210, -132, 171, -154, 121, -139, 117, -118, 21, 0, 0, 0
    ]
    private static let long: [CGFloat] = [
        0, 0, 73, 21, 102, 80, 151, 82, 212, 140, 145, 102, 86, 111, 45, 61, 0, 62
    ]
    private static let short: [CGFloat] = [
        0, 0, 61, 29, 82, 80, 125, 89, 162, 150, 115, 106, 66, 103, 36, 59, 0, 52
    ]

    private static let places = [
        Place(crack: topCorner, onRight: true, at: 0, size: 0.52),
        Place(crack: long, onRight: false, at: 0.27, size: 0.4),
        Place(crack: short, onRight: true, at: 0.355, size: 0.5),
        Place(crack: short, onRight: false, at: 0.545, size: 0.48),
        Place(crack: long, onRight: true, at: 0.645, size: 0.4, flipped: true),
        Place(crack: bottomCorner, onRight: false, at: 1, size: 0.46),
        Place(crack: long, onRight: true, at: 0.885, size: 0.38)
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // As wide as an iPhone at most, and smaller where the screen is not tall.
        let unit = min(rect.width, rect.height / 2, 440) / 1024
        for place in Self.places {
            let size = place.size * unit
            path.addLines(stride(from: 0, to: place.crack.count, by: 2).map { index in
                let inwards = place.crack[index] * size, down = place.crack[index + 1] * size
                return CGPoint(
                    x: place.onRight ? rect.maxX - inwards : rect.minX + inwards,
                    y: rect.minY + rect.height * place.at + (place.flipped ? -down : down)
                )
            })
            path.closeSubpath()
        }
        return path
    }
}
