import Foundation
import SwiftUI
import UIKit

struct EagleHomeFeatureCard: View {
    enum Artwork {
        case aura
        case styles
        case wallpaper
        case card
        case passcode
    }

    let title: String
    let subtitle: String
    let systemImage: String
    let accent: Color
    let artwork: Artwork
    let badge: String?

    init(
        title: String,
        subtitle: String,
        systemImage: String,
        accent: Color,
        artwork: Artwork,
        badge: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accent = accent
        self.artwork = artwork
        self.badge = badge
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                accent.opacity(0.12)

                switch artwork {
                case .aura:
                    auraArtwork
                case .styles:
                    stylesArtwork
                case .wallpaper:
                    wallpaperArtwork
                case .card:
                    cardArtwork
                case .passcode:
                    passcodeArtwork
                }
            }
            .frame(height: 154)
            .overlay(alignment: .bottom) {
                // The artwork melts into the card instead of ending on a straight edge.
                LinearGradient(
                    stops: [
                        .init(color: Color(uiColor: .secondarySystemGroupedBackground).opacity(0), location: 0),
                        .init(color: Color(uiColor: .secondarySystemGroupedBackground).opacity(0.55), location: 0.55),
                        .init(color: Color(uiColor: .secondarySystemGroupedBackground), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 46)
                .allowsHitTesting(false)
            }
            .clipped()
            .accessibilityHidden(true)

            HStack(alignment: .center, spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(18)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) {
            if let badge {
                EagleNewBadge(text: badge)
                    .padding(12)
                    .accessibilityLabel(EagleLocalization.text(en: "New", es: "Nuevo"))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
    }

    private var auraArtwork: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black, Color(red: 0.11, green: 0.05, blue: 0.24), Color.black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Capsule(style: .continuous)
                .stroke(Color.purple.opacity(0.20), lineWidth: 15)
                .frame(width: 164, height: 58)
                .blur(radius: 13)

            Capsule(style: .continuous)
                .fill(Color.black)
                .frame(width: 154, height: 49)
                .overlay {
                    Capsule(style: .continuous)
                        .stroke(
                            AngularGradient(
                                colors: [.cyan, .blue, .purple, .pink, .orange, .cyan],
                                center: .center
                            ),
                            lineWidth: 3.5
                        )
                }
                .shadow(color: .cyan.opacity(0.52), radius: 11)
                .shadow(color: .pink.opacity(0.34), radius: 20)
        }
    }

    /// Three real iPhones fanned out: a passcode style on the left, wallpapers in the middle and on
    /// the right, all from Eagle-Gallery (the gallery's light still images, nothing bundled).
    private var stylesArtwork: some View {
        let previews = "https://raw.githubusercontent.com/leonardob8777-bit/Eagle-Gallery/main/previews/"
        return HStack(alignment: .center, spacing: -24) {
            coverPhone(previews + "passcode/symbols-v1/iced-out.jpg")
                .rotationEffect(.degrees(-9))
                .offset(y: 12)
            coverPhone(previews + "wallpapers/hora-dorada.png")
                .scaleEffect(1.1)
                .zIndex(1)
            coverPhone(previews + "wallpapers/avion-azul.png")
                .rotationEffect(.degrees(9))
                .offset(y: 12)
        }
        .padding(.top, 14)
    }

    private func coverPhone(_ address: String) -> some View {
        EagleDeviceFrame {
            EagleGalleryMediaPreview(
                url: URL(string: address),
                animated: false,
                contentMode: .fill,
                showsRetry: false,
                compactPlaceholder: true
            )
        }
        .frame(width: 64)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
    }

    private var wallpaperArtwork: some View {
        HStack(spacing: -22) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(accent.opacity(0.35))
                .frame(width: 92, height: 126)
                .rotationEffect(.degrees(-8))
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(accent)
                .frame(width: 96, height: 132)
                .overlay(alignment: .top) {
                    VStack(spacing: 1) {
                        Text("9:41")
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                        Text("jueves, 13 de agosto")
                            .font(.system(size: 6, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.top, 22)
                }
                .shadow(color: accent.opacity(0.25), radius: 18, y: 10)
        }
    }

    private var cardArtwork: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(accent)
            .frame(width: 220, height: 132)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 34) {
                    Image(systemName: "wave.3.right")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.primary)
                    HStack {
                        Text("•••• 4242")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        Spacer()
                        Image(systemName: "apple.logo")
                            .foregroundStyle(.primary)
                    }
                }
                .foregroundStyle(.white.opacity(0.95))
                .padding(18)
            }
            .rotationEffect(.degrees(-3))
            .shadow(color: accent.opacity(0.25), radius: 18, y: 10)
    }

    private var passcodeArtwork: some View {
        VStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach(1..<4, id: \.self) { column in
                        let number = row * 3 + column
                        Circle()
                            .fill(accent.opacity(number.isMultiple(of: 2) ? 0.82 : 1))
                            .frame(width: 35, height: 35)
                            .overlay {
                                Text("\(number)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                    }
                }
            }
        }
        .padding(18)
        .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .rotationEffect(.degrees(2))
        .shadow(color: accent.opacity(0.22), radius: 18, y: 10)
    }
}

struct EagleHomeAuraCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var neonOnScreen = false

    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 16) {
            neonCapsule

            VStack(alignment: .leading, spacing: -2) {
                Text("Aura")
                Text("Studio")
            }
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)

            Spacer(minLength: 6)

            Image(systemName: "chevron.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(auraBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
        }
        .eagleSurfaceShadow(cornerRadius: 24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
    }

    private var auraBackground: some View {
        ZStack {
            // Same neutral system surface as every other card — no more purple.
            Color(uiColor: .secondarySystemGroupedBackground)

            // A soft aurora gathered on the left, behind the dynamic-island
            // preview, so the island reads with some colour and style without
            // repainting the whole card.
            auroraGlow
        }
    }

    private var auroraGlow: some View {
        ZStack {
            auroraBlob(Color(red: 0.28, green: 0.82, blue: 1.00), size: 165,
                       x: -128, y: -16, opacity: colorScheme == .dark ? 0.34 : 0.20)
            auroraBlob(Color(red: 0.60, green: 0.42, blue: 1.00), size: 150,
                       x: -74, y: 20, opacity: colorScheme == .dark ? 0.30 : 0.17)
            auroraBlob(Color(red: 1.00, green: 0.44, blue: 0.74), size: 135,
                       x: -158, y: 26, opacity: colorScheme == .dark ? 0.26 : 0.15)
            auroraBlob(Color(red: 0.35, green: 0.95, blue: 0.72), size: 120,
                       x: -104, y: 34, opacity: colorScheme == .dark ? 0.22 : 0.13)
        }
        // The card's full size, flattened into one image: the four large blurs are rendered once and
        // kept, instead of being composed again on every frame of the turning neon ring above them.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .drawingGroup()
        .allowsHitTesting(false)
    }

    private func auroraBlob(
        _ color: Color, size: CGFloat, x: CGFloat, y: CGFloat, opacity: Double
    ) -> some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .offset(x: x, y: y)
            .blur(radius: 42)
            .opacity(opacity)
    }

    /// The neon ring turns at 60 frames a second (at 30 its edge stepped visibly) and stops while the
    /// card is off screen. Only the coloured ring is redrawn each frame: the glow and the capsule do not
    /// depend on the turn (the shadows follow the ring's shape, not its colours), so they are drawn
    /// once, outside the clock, instead of re-blurring two shadows every frame. Looks the same.
    private var neonCapsule: some View {
        ZStack {
            Capsule(style: .continuous)
                .stroke(Color.purple.opacity(0.30), lineWidth: 15)
                .frame(width: 128, height: 48)
                .blur(radius: 14)

            // The capsule with the ring's exact outline, and its glow.
            Capsule(style: .continuous)
                .fill(Color.black)
                .frame(width: 122, height: 44)
                .overlay {
                    Capsule(style: .continuous)
                        .stroke(Color.black, lineWidth: 3)
                }
                .shadow(color: .cyan.opacity(0.5), radius: 10)
                .shadow(color: .pink.opacity(0.36), radius: 16)

            // The colours are painted once and only turned (a transform, nearly free to draw); turning
            // the gradient about the centre is exactly what changing its angle did.
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || !neonOnScreen)) { context in
                let cycles = context.date.timeIntervalSinceReferenceDate / 5.2
                let angle = reduceMotion ? 0 : (cycles - floor(cycles)) * 360
                AngularGradient(
                    colors: [.cyan, .blue, .purple, .pink, .orange, .cyan],
                    center: .center
                )
                // Big enough that, turning, it always covers the capsule's ends (half-diagonal ≈ 66 pt).
                .frame(width: 140, height: 140)
                .rotationEffect(.degrees(angle))
                .frame(width: 122, height: 44)
                .mask {
                    Capsule(style: .continuous)
                        .stroke(lineWidth: 3)
                        .frame(width: 122, height: 44)
                }
            }
        }
        .frame(width: 138, height: 96)
        .onAppear { neonOnScreen = true }
        .onDisappear { neonOnScreen = false }
        .accessibilityHidden(true)
    }
}

struct EagleHomeToolRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let accent: Color
    var badge: String? = nil
    /// Keep SOON visually quieter than the monochrome NEW badge.
    var badgeIsMuted: Bool = false
    var badgeCount: Int? = nil
    var showsDisclosureIndicator = true

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                // Symbols such as "textformat" are redrawn per language (格式 in Chinese); the row
                // icons keep their Latin design in every language.
                .environment(\.locale, Locale(identifier: "en"))
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .eagleArrivalBounce()
                .frame(width: 38, height: 38)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            Spacer()
            if let badgeCount {
                EagleCountBadge(count: badgeCount)
            } else if let badge {
                if badgeIsMuted {
                    Text(badge)
                        .font(.system(size: 10, weight: .heavy))
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 20)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                        .accessibilityHidden(true)
                } else {
                    EagleNewBadge(text: badge)
                        .accessibilityHidden(true)
                }
            }
            if showsDisclosureIndicator {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(
            badgeCount != nil
                ? EagleLocalization.text(
                    en: "\(subtitle). \(badgeCount ?? 0) features",
                    es: "\(subtitle). \(badgeCount ?? 0) funciones"
                )
                : (badge == nil ? subtitle : "\(subtitle). \(badge ?? "")")
        )
    }
}

/// A small notification-style badge: a bell followed by the number of features
/// available inside that entry.
struct EagleCountBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "bell.fill")
                .font(.system(size: 9, weight: .bold))
                .eagleArrivalBounce(delay: 0.6)
            Text("\(count)")
                .font(.system(size: 11, weight: .heavy))
                .contentTransition(.numericText())
        }
        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
        .padding(.horizontal, 8)
        .frame(minHeight: 20)
        .background(colorScheme == .dark ? Color.white : Color.black, in: Capsule())
        .accessibilityHidden(true)
    }
}
