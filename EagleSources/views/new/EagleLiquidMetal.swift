import SwiftUI

/// Liquid metal going by slowly, black in the dark and silver in the light: the one option of its row that is
/// alive. The picture ends as it begins, so it never jumps, and Core Animation moves it without waking the app.
struct EagleLiquidMetal: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> EagleLiquidMetalSurface { EagleLiquidMetalSurface() }

    func updateUIView(_ surface: EagleLiquidMetalSurface, context: Context) {
        surface.show(UIImage(named: colorScheme == .dark ? "LiquidMetalDark" : "LiquidMetalLight"), moving: !reduceMotion)
    }
}

final class EagleLiquidMetalSurface: UIView {
    private let row = CAReplicatorLayer()
    private let piece = CALayer()
    private var isMoving: Bool?
    /// As tall as the option, which does not change.
    private static let size = CGSize(width: 400, height: 44)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        piece.frame = CGRect(origin: .zero, size: Self.size)
        piece.contentsGravity = .resize
        row.addSublayer(piece)
        row.anchorPoint = .zero
        row.instanceCount = 4
        row.instanceTransform = CATransform3DMakeTranslation(Self.size.width, 0, 0)
        layer.addSublayer(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ image: UIImage?, moving: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        piece.contents = image?.cgImage
        CATransaction.commit()
        guard moving != isMoving else { return }
        isMoving = moving
        row.removeAllAnimations()
        guard moving else { return }
        let flow = CABasicAnimation(keyPath: "position.x")
        flow.fromValue = -Self.size.width
        flow.toValue = 0
        flow.duration = 16
        flow.repeatCount = .infinity
        // It goes on after another app has been in front.
        flow.isRemovedOnCompletion = false
        row.add(flow, forKey: "flow")
    }
}

extension View {
    /// An option of the same size as the others (`eagleGalleryTab`), made of liquid metal: the way into something
    /// that is not one more list.
    func eagleMetalTab() -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return font(.subheadline.weight(.bold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(.primary)
            // Whatever goes by behind the word.
            .shadow(color: Color(uiColor: .systemBackground).opacity(0.8), radius: 3)
            .frame(height: 44)
            .background {
                ZStack {
                    EagleLiquidMetal()
                    // The metal is calmer behind the word, which is read at any moment.
                    EllipticalGradient(
                        colors: [Color(uiColor: .systemBackground).opacity(0.5), Color(uiColor: .systemBackground).opacity(0)],
                        endRadiusFraction: 0.55
                    )
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.42), lineWidth: 1) }
            .contentShape(Rectangle())
    }
}
