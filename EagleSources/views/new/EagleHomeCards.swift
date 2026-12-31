import Foundation
import SwiftUI
import UIKit

/// The way into Aura Studio: its name and, next to it, an iPhone seen from close by whose Island gives off
/// the light that it puts there. Only the light moves.
struct EagleHomeAuraCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var onScreen = false

    let title: String
    let subtitle: String
    /// Under a sheet it stays still.
    var covered = false

    private static let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    private static let phone = CGSize(width: 200, height: 410)
    private static let island = CGSize(width: 98, height: 31)
    /// How far the light gets around the Island, in points. It ends by itself before that.
    private static let reach: CGFloat = 92

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: -3) {
                ForEach(title.split(separator: " "), id: \.self) { Text($0) }
            }
            .font(.system(size: 32, weight: .bold))
            .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
        .frame(height: 140)
        .background {
            GeometryReader { card in
                iPhone
                    .rotationEffect(.degrees(-12))
                    // On a narrow card it goes further out on the right, never under the name.
                    .offset(x: max(card.size.width - 194, 160), y: 25)
            }
        }
        // The same surface as every other card.
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1) }
        .eagleSurfaceShadow(cornerRadius: 24)
        .contentShape(Self.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    /// Its metal edge, the black one inside it and the screen, all concentric.
    private var iPhone: some View {
        let corner = Self.phone.width * 0.172
        func outline(_ inset: CGFloat) -> RoundedRectangle {
            RoundedRectangle(cornerRadius: corner - inset, style: .continuous)
        }
        return ZStack {
            outline(0).fill(LinearGradient(
                stops: [
                    .init(color: Color(white: 0.30), location: 0), .init(color: Color(white: 0.72), location: 0.1),
                    .init(color: Color(white: 0.36), location: 0.24), .init(color: Color(white: 0.55), location: 0.5),
                    .init(color: Color(white: 0.22), location: 1)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            outline(1.1).fill(Color(white: 0.17)).padding(1.1)
            outline(2.6).fill(.black).padding(2.6)
            Color(white: 0.015)
                .overlay(alignment: .top) { litIsland.padding(.top, 16) }
                .clipShape(outline(7))
                .padding(7)
        }
        .frame(width: Self.phone.width, height: Self.phone.height)
    }

    private var litIsland: some View {
        let size = Self.island, edge = size.height * 0.1
        let opening = size.height - 2 * edge, gap = edge * 1.35
        return ZStack {
            // The colours are painted once and only turned, which costs next to nothing. The same ones give
            // the edge and its light, so each side is lit in the colour that it has.
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || !onScreen || covered)) { context in
                let turned = reduceMotion ? 0.08 : (context.date.timeIntervalSinceReferenceDate / 8)
                    .truncatingRemainder(dividingBy: 1)
                ZStack {
                    colors(size: 370, turned: turned, stretch: 1.5)
                        .frame(width: size.width + 2 * Self.reach, height: size.height + 2 * Self.reach)
                        .mask { Image(uiImage: Self.light) }
                    colors(size: 80, turned: turned, stretch: 2.2)
                        .frame(width: size.width, height: size.height)
                        .mask { Capsule(style: .continuous) }
                }
            }
            HStack(spacing: gap) {
                Capsule(style: .continuous)
                    .frame(width: size.width - 2 * edge - opening - gap, height: opening)
                Circle()
                    .frame(width: opening, height: opening)
            }
            .foregroundStyle(.black)
        }
        .frame(width: size.width, height: size.height)
    }

    private func colors(size: CGFloat, turned: Double, stretch: CGFloat) -> some View {
        AngularGradient(colors: Self.rainbow, center: .center)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turned * 360))
            .scaleEffect(x: stretch)
    }

    /// A rainbow without corners: each colour comes and goes in a wave, so no ray shows where one ends.
    private static let rainbow: [Color] = (0...36).map { step in
        let angle = Double(step) / 36 * 2 * .pi
        func wave(_ start: Double) -> Double { pow(0.5 + 0.5 * cos(angle - start), 0.8) }
        return Color(red: wave(0), green: wave(2.2) * 0.86, blue: wave(4.2))
    }

    /// How strong the light is at each point around the Island: bright at its edge, like a neon tube, and then a
    /// round cloud that falls a little down the screen and reaches zero by itself.
    private static let light: UIImage = {
        let width = Int(island.width + 2 * reach), height = Int(island.height + 2 * reach)
        let radius = Double(island.height / 2), straight = Double(island.width / 2) - radius
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        // The context reads them until its image is made.
        defer { withExtendedLifetime(pixels) {} }
        for row in 0..<height {
            for column in 0..<width {
                let x = Double(column) + 0.5 - Double(width) / 2, y = Double(row) + 0.5 - Double(height) / 2
                let past = max(abs(x) - straight, 0)
                let distance = max((past * past + y * y).squareRoot() - radius, 0)
                let across = 2 * x / Double(width), down = 2 * (y < 0 ? y * 1.25 : y) / Double(height)
                let away = (across * across + down * down).squareRoot()
                let end = max(1 - away * away, 0)
                let strength = 0.62 * exp(-distance / 7) * min(end * 3, 1) + 0.85 * end * end * exp(-2.2 * away)
                let value = UInt8(min(strength, 1) * 255), start = (row * width + column) * 4
                for channel in start..<(start + 4) { pixels[channel] = value }
            }
        }
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        return context?.makeImage().map { UIImage(cgImage: $0) } ?? UIImage()
    }()
}

struct EagleHomeToolRow: View {
    let title: String
    let subtitle: String
    let icon: EagleOptionIcon
    let accent: Color
    var badge: String? = nil
    /// SOON: a grey capsule, without the blue dot of New.
    var badgeIsMuted: Bool = false
    var badgeCount: Int? = nil
    var showsDisclosureIndicator = true

    var body: some View {
        HStack(spacing: 13) {
            EagleOptionIconView(icon: icon)
                .eagleArrivalBounce(drawing: true)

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
                    EagleNewBadge(text: badge, inRow: true)
                        .accessibilityHidden(true)
                }
            }
            if showsDisclosureIndicator {
                EagleEnterArrow()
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
