import SwiftUI
import UIKit

struct EagleCurrentStyleCard: View {
    let symbol: String
    let name: String
    let isUndoDisabled: Bool
    let onUndo: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 46, height: 46)
                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(EagleLocalization.text(en: "Current style", es: "Estilo actual"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(name)
                    .font(.headline)
                    .lineLimit(1)
            }
            Spacer()
            if let onUndo {
                Button(EagleLocalization.text(en: "Undo", es: "Deshacer"), action: onUndo)
                    .font(.subheadline.weight(.semibold))
                    .disabled(isUndoDisabled)
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }
}

/// One of Eagle's creative tools as a square tile: its symbol in black or white on a flat tile, the
/// name and one line of what it does.
struct EagleStyleToolTile: View {
    enum Artwork {
        case composer
        case resonance
    }

    let title: String
    let subtitle: String
    let systemImage: String
    var isNew = false
    var artwork: Artwork?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer()
                if isNew {
                    EagleNewBadge()
                }
            }
            Spacer(minLength: 18)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .padding(.top, 3)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background {
            switch artwork {
            case .composer:
                EagleComposerTileArt()
            case .resonance:
                EagleResonanceTileArt()
            case nil:
                EmptyView()
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// A row of the "Create with your own" list.
struct EagleStyleCreateRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// Tactile press feedback for card-like buttons: a gentle scale and dimming with
/// a spring settle. Purely visual — it forwards the label untouched.
struct EagleStyleToolPressFeedback: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Three soft colours overlapping, like the palette Composer takes from one photo. Drawn in the
/// tile's empty middle; it fades out before the title so the text always reads.
private struct EagleComposerTileArt: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width * 0.42, 74)
            ZStack {
                Circle()
                    .fill(Color(red: 1.00, green: 0.45, blue: 0.55).opacity(0.55))
                    .frame(width: size, height: size)
                    .offset(x: -size * 0.32, y: size * 0.12)
                Circle()
                    .fill(Color(red: 1.00, green: 0.76, blue: 0.30).opacity(0.50))
                    .frame(width: size, height: size)
                    .offset(x: size * 0.30, y: -size * 0.14)
                Circle()
                    .fill(Color(red: 0.28, green: 0.72, blue: 0.95).opacity(0.50))
                    .frame(width: size, height: size)
                    .offset(x: size * 0.22, y: size * 0.40)
            }
            .blur(radius: 12)
            .opacity(0.85)
            .position(x: proxy.size.width * 0.68, y: proxy.size.height * 0.38)
        }
        .mask(fadeTowardTitle)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A quiet waveform that breathes slowly, like the sound Resonance listens to.
private struct EagleResonanceTileArt: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eagleTabIsCurrent) private var tabIsCurrent
    @Environment(\.scenePhase) private var scenePhase
    private let bars = 12

    var body: some View {
        // The slow breath needs few frames. EagleAmbientTimeline also stops when this screen
        // disappears; the tab and scene checks cover tabs kept alive by TabView and app backgrounding.
        EagleAmbientTimeline(
            minimumInterval: 1.0 / 12.0,
            paused: reduceMotion || !tabIsCurrent || scenePhase != .active
        ) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                let spacing: CGFloat = 4
                let width = (proxy.size.width * 0.48 - spacing * CGFloat(bars - 1)) / CGFloat(bars)
                HStack(alignment: .center, spacing: spacing) {
                    ForEach(0..<bars, id: \.self) { index in
                        let base = 0.35 + 0.65 * abs(sin(Double(index) * 0.82 + 0.6))
                        let breath = 0.82 + 0.18 * sin(time * 1.6 + Double(index) * 0.55)
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.55, green: 0.50, blue: 1.00),
                                        Color(red: 0.30, green: 0.85, blue: 0.95)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: max(width, 2), height: proxy.size.height * 0.26 * base * breath)
                    }
                }
                .opacity(0.6)
                .position(x: proxy.size.width * 0.70, y: proxy.size.height * 0.42)
            }
        }
        .mask(fadeTowardTitle)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keeps tile artwork in the upper part and lets it vanish smoothly before the title.
private var fadeTowardTitle: some View {
    LinearGradient(
        stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: 0.46),
            .init(color: .clear, location: 0.66)
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}
