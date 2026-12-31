import SwiftUI
import UIKit

/// Whatever scrolls behind the controls that stay put, out of focus. An even blur that comes in little by
/// little over what is sharp, like a glow: a blur that grows from nothing would show a line where it begins.
/// It paints nothing of its own, no black and no white: the backdrop goes on underneath. Appearance only.
/// Leading is always the left.
struct EagleEdgeBlur: UIViewRepresentable {
    /// The side where only the blur is left.
    let edge: Edge
    /// The points it takes to come in, from the opposite side.
    let fade: CGFloat
    /// The points it takes to go away again at `edge`, for one that ends in the middle of the screen.
    var end: CGFloat = 0
    /// The points it takes to go away at its two ends, along `edge`, for one that does not reach the screen's.
    var ends: CGFloat = 0
    /// How out of focus it is. It stays the one it is made with.
    var radius: CGFloat = 24

    func makeUIView(context: Context) -> EagleEdgeBlurView { EagleEdgeBlurView(radius: radius) }

    func updateUIView(_ view: EagleEdgeBlurView, context: Context) { view.fade(to: edge, over: fade, end: end, ends: ends) }
}

/// All of what is behind out of focus, but for a circle. The circle is a circle of the real thing: nothing is
/// drawn again in it. Appearance only.
struct EagleSpotlightBlur: View, Animatable {
    let centre: CGPoint
    var circle: CGFloat
    /// Laid over what is out of focus, so that the circle stands out.
    let veil: Color
    var radius: CGFloat = 20

    var animatableData: CGFloat {
        get { circle }
        set { circle = newValue }
    }

    var body: some View { EagleCircleBlur(centre: centre, circle: circle, veil: veil, radius: radius) }
}

private struct EagleCircleBlur: UIViewRepresentable {
    let centre: CGPoint
    let circle: CGFloat
    let veil: Color
    let radius: CGFloat

    func makeUIView(context: Context) -> EagleEdgeBlurView { EagleEdgeBlurView(radius: radius) }

    func updateUIView(_ view: EagleEdgeBlurView, context: Context) {
        view.clear(circle: circle, at: centre)
        view.contentView.backgroundColor = UIColor(veil)
    }
}

private struct EagleActionBarFadeKey: EnvironmentKey {
    static let defaultValue: CGFloat = 30
}

extension EnvironmentValues {
    /// How far above the fixed bottom bar the content starts to melt away. Further where it is artwork that
    /// scrolls and has room to spare; nearer where it may be text that ends right above the bar.
    /// Zero where nothing passes behind the bar: then there is no blur at all.
    var eagleActionBarFade: CGFloat {
        get { self[EagleActionBarFadeKey.self] }
        set { self[EagleActionBarFadeKey.self] = newValue }
    }
}

extension View {
    /// For what scrolls behind one of these at the bottom of the screen: iOS 26 would darken it as well.
    @ViewBuilder
    func eagleBottomEdgeEffectHidden() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            self
        }
    }
}

/// A system blur without the system's tint, seen through a gradient.
final class EagleEdgeBlurView: UIVisualEffectView {
    private let radius: CGFloat
    private let gradient = EagleEdgeGradientView()
    private var stops: (edge: Edge, fade: CGFloat, end: CGFloat, ends: CGFloat) = (.top, 0, 0, 0)
    private var spotlight: (centre: CGPoint, circle: CGFloat)?
    /// What the gradient was last made for.
    private var fitted: [CGFloat] = []

    init(radius: CGFloat) {
        self.radius = radius
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        mask = gradient
        keepOnlyBlur()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func fade(to edge: Edge, over fade: CGFloat, end: CGFloat, ends: CGFloat) {
        stops = (edge, fade, end, ends)
        fitGradient()
    }

    /// Everywhere but in a circle.
    func clear(circle: CGFloat, at centre: CGPoint) {
        spotlight = (centre, circle)
        fitGradient()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        keepOnlyBlur()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        keepOnlyBlur()
        fitGradient()
    }

    /// The system's own filters are not there for it to update: calling `super` would stop the app.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        keepOnlyBlur()
    }

    /// Takes away the tint and the stronger colours that the system lays over a blur.
    private func keepOnlyBlur() {
        guard let backdrop = subviews.first?.layer else { return }
        subviews.dropFirst().forEach { if $0 !== contentView { $0.alpha = 0 } }
        let current = backdrop.filters as? [NSObject]
        guard current?.count != 1 || current?.first?.value(forKey: "type") as? String != "gaussianBlur" else { return }
        let make = NSSelectorFromString("filterWithType:")
        guard let filters = NSClassFromString("CAFilter") as? NSObject.Type, filters.responds(to: make),
              let blur = filters.perform(make, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else {
            effect = nil
            return
        }
        blur.setValue(radius, forKey: "inputRadius")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        backdrop.filters = [blur]
    }

    private func fitGradient() {
        guard bounds.height > 0, bounds.width > 0 else { return }
        let wanted = [bounds.width, bounds.height, CGFloat(stops.edge.rawValue), stops.fade, stops.end, stops.ends]
            + (spotlight.map { [$0.centre.x, $0.centre.y, $0.circle] } ?? [])
        guard wanted != fitted else { return }
        fitted = wanted
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        // As flat where it starts as where it ends: that is what leaves no line.
        func eased(_ part: CGFloat) -> CGFloat {
            let u = min(max(part, 0), 1)
            return u * u * u * (u * (6 * u - 15) + 10)
        }
        if let spotlight {
            // Its edge is softer while it is large.
            let edge = 2 + max(spotlight.circle - 60, 0) * 0.16
            let reach = max(spotlight.circle, 0) + edge
            let inside = max(spotlight.circle, 0) / reach
            let centre = CGPoint(x: spotlight.centre.x / bounds.width, y: spotlight.centre.y / bounds.height)
            gradient.layer.type = .radial
            gradient.layer.startPoint = centre
            gradient.layer.endPoint = CGPoint(x: centre.x + reach / bounds.width, y: centre.y + reach / bounds.height)
            gradient.layer.locations = (0...12).map { NSNumber(value: Double(inside + (1 - inside) * CGFloat($0) / 12)) }
            gradient.layer.colors = (0...12).map { UIColor(white: 0, alpha: eased(CGFloat($0) / 12)).cgColor }
            CATransaction.commit()
            return
        }
        let stops = stops, sideways = stops.edge == .leading || stops.edge == .trailing
        let length = sideways ? bounds.width : bounds.height
        gradient.layer.startPoint = sideways ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
        gradient.layer.endPoint = sideways ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
        let steps = 48
        gradient.layer.locations = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        gradient.layer.colors = (0...steps).map { step in
            let along = CGFloat(step) / CGFloat(steps) * length
            let part = stops.edge == .bottom || stops.edge == .trailing ? along : length - along
            let shown = eased(part / max(stops.fade, 1)) * (stops.end > 0 ? eased((length - part) / stops.end) : 1)
            return UIColor(white: 0, alpha: shown).cgColor
        }
        if stops.ends > 0 {
            let across = sideways ? bounds.height : bounds.width
            let both = gradient.layer.mask as? CAGradientLayer ?? CAGradientLayer()
            both.frame = gradient.bounds
            both.startPoint = sideways ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            both.endPoint = sideways ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
            both.locations = gradient.layer.locations
            both.colors = (0...steps).map { step in
                let along = CGFloat(step) / CGFloat(steps) * across
                return UIColor(white: 0, alpha: eased(min(along, across - along) / stops.ends)).cgColor
            }
            gradient.layer.mask = both
        } else {
            gradient.layer.mask = nil
        }
        CATransaction.commit()
    }
}

private final class EagleEdgeGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override var layer: CAGradientLayer { super.layer as! CAGradientLayer }
}
