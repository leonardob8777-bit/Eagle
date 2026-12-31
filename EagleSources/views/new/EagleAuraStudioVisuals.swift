import SwiftUI
import UIKit

/// The iPhone's two physical openings (the Face ID pill and the round camera) over an aura capsule.
/// They stay black whatever the style paints, so every style shows them. Sizes are those of the applied
/// 134 × 44 pt capsule and scale with its height, 6 pt from its edge all around: the pill takes the width
/// that is left, so the margin stays even on a longer capsule. The capsule itself is not resized.
struct EagleIslandCutouts: View {
    let capsule: CGSize

    var body: some View {
        let scale = capsule.height / 44
        HStack(spacing: 8 * scale) {
            Capsule(style: .continuous)
                .frame(width: capsule.width - 52 * scale, height: 32 * scale)
            Circle()
                .frame(width: 32 * scale, height: 32 * scale)
        }
        .foregroundStyle(.black)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The stage's soft light: two wide glows in the effect's colours that drift slowly. They are gradients
/// with a bell-shaped falloff, not live blurs, so moving them costs almost nothing.
struct EagleAuraAmbient: View {
    let colors: [Color]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifted = false

    var body: some View {
        // The glows are wider than the stage: as an overlay they never push its size.
        Color(red: 0.035, green: 0.037, blue: 0.045)
            .overlay {
                ZStack {
                    glow(colors.first ?? .clear, x: drifted ? -46 : -112, y: drifted ? 26 : -30)
                    glow(colors.last ?? .clear, x: drifted ? 58 : 118, y: drifted ? -28 : 34)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 6).repeatForever(autoreverses: true)) { drifted = true }
            }
    }

    private func glow(_ color: Color, x: CGFloat, y: CGFloat) -> some View {
        EllipticalGradient(
            stops: (0...12).map { step in
                let distance = Double(step) / 12
                return .init(color: color.opacity(0.32 * (exp(-4.5 * distance * distance) - exp(-4.5))), location: distance)
            },
            center: .center,
            startRadiusFraction: 0,
            endRadiusFraction: 0.5
        )
        .frame(width: 460, height: 366)
        .offset(x: x, y: y)
    }
}

/// A small app icon for the previews, in the colours people already have on their Home Screen.
struct EagleStageAppIcon: View {
    enum App: CaseIterable, Identifiable {
        case phone, browser, messages, music

        var id: Self { self }

        var symbol: String {
            switch self {
            case .phone: return "phone.fill"
            case .browser: return "safari.fill"
            case .messages: return "message.fill"
            case .music: return "music.note"
            }
        }

        var colors: [Color] {
            switch self {
            case .phone, .messages:
                return [Color(red: 0.38, green: 0.93, blue: 0.45), Color(red: 0.05, green: 0.76, blue: 0.24)]
            case .browser:
                return [.white, Color(red: 0.93, green: 0.93, blue: 0.95)]
            case .music:
                return [Color(red: 1.00, green: 0.38, blue: 0.46), Color(red: 0.96, green: 0.12, blue: 0.28)]
            }
        }

        /// The browser is the other way round: a blue dial that almost fills a white tile.
        var symbolColors: [Color] {
            self == .browser
                ? [Color(red: 0.16, green: 0.72, blue: 1.00), Color(red: 0.08, green: 0.40, blue: 0.94)]
                : [.white, .white]
        }

        var symbolScale: CGFloat { self == .browser ? 0.74 : 0.52 }
    }

    let app: App
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: EagleIconOutlineBaseRadius(CGSize(width: size, height: size)), style: .continuous)
            .fill(LinearGradient(colors: app.colors, startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: app.symbol)
                    .font(.system(size: size * app.symbolScale, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: app.symbolColors, startPoint: .top, endPoint: .bottom))
            }
    }
}

extension View {
    /// The one card every preview sits on: Island, Dock and Icons share its size, edge and corner.
    /// The light inside is wider than the card and would stretch the accessible frame over the rest of
    /// the screen, so the label belongs to a clear element of exactly the card's size.
    func eagleAuraStage(label: String) -> some View {
        frame(height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.09), lineWidth: 1)
            }
            .eagleSurfaceShadow(cornerRadius: 22)
            .accessibilityHidden(true)
            .overlay {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel(label)
            }
    }

    /// A short, soft bounce and a light tick when the chosen style or colour changes. A screen whose
    /// selection already ticks asks for the bounce alone.
    func eagleAuraPop<Trigger: Equatable>(_ trigger: Trigger, ticks: Bool = true) -> some View {
        modifier(EagleAuraPop(trigger: trigger, ticks: ticks))
    }
}

private struct EagleAuraPop<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    let ticks: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.95 : 1)
            .onChange(of: trigger) { _ in
                if ticks { UISelectionFeedbackGenerator().selectionChanged() }
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.09)) { pressed = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.55)) { pressed = false }
                }
            }
    }
}
