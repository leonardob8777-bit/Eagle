import SwiftUI

/// The Island as it is now: its theme, behind the iPhone's two openings, or the plain black pill it has by
/// itself. Presentation only.
struct EagleSystemIsland: View {
    let theme: EagleSurfaceTheme?
    /// The theme's own artwork, once the collection is known.
    let artwork: IslandGalleryArtwork?
    let file: EagleCustomMediaAsset?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size = CGSize(width: 194, height: 194 * 298 / 920)

    var body: some View {
        content
            .frame(width: Self.size.width, height: Self.size.height)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        let size = Self.size
        if let artwork {
            IslandGalleryArtworkImage(artwork: artwork, pillWidth: size.width, playing: true)
                // The artwork's own edge has no half tones, and over a light card it shows as teeth.
                .background { Capsule(style: .circular).inset(by: 0.5).fill(.black) }
                .overlay { EagleIslandCutouts(capsule: size) }
        } else if let file {
            EagleCustomMediaStill(asset: file)
                .id(file.id)
                .clipShape(Capsule(style: .continuous))
                .overlay { EagleIslandCutouts(capsule: size) }
        } else if case .aura(let mode, let red, let green, let blue) = theme {
            aura(mode, Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255), size)
                .overlay { EagleIslandCutouts(capsule: size) }
        } else {
            // The themes cover a little more than the iPhone's own pill: 134 × 44 pt over 126 × 37.33.
            Capsule(style: .continuous)
                .fill(.black)
                .frame(width: size.width * 126 / 134, height: size.width * 37.33 / 134)
        }
    }

    /// The same drawing and the same clock as in Aura Studio.
    private func aura(_ mode: EagleAuraStudioMode, _ color: Color, _ size: CGSize) -> some View {
        let styles = EagleAuraStudioPreviewStyles(
            mode: { _ in mode }, color: { _ in color }, tintFillColor: { color }
        )
        let moves = [.eagle, .rainbow, .pulse].contains(mode) && !reduceMotion
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moves || scenePhase != .active)) { context in
            if mode == .eagle {
                styles.signatureCapsule(
                    size: size, phase: moves ? EagleAuraStudioPreview.signaturePhase(at: context.date) : 0
                )
            } else {
                let angle = mode == .rainbow && moves ? EagleAuraStudioPreview.spectrumPhase(at: context.date) * 360 : 0
                Capsule()
                    .fill(styles.islandFillStyle(for: mode, angle: angle))
                    .overlay {
                        if mode != .rainbow {
                            Capsule().strokeBorder(styles.islandRingStyle(for: mode, angle: angle), lineWidth: 6)
                        }
                    }
                    .opacity(mode == .pulse && moves ? EagleAuraStudioPreview.pulseLevel(at: context.date) : 1)
            }
        }
    }
}

/// The Dock as it is now, under four apps, in its real proportions. Presentation only.
struct EagleSystemDock: View {
    let theme: EagleSurfaceTheme?
    /// The theme in the collection, once it is known.
    let artwork: EagleDockGalleryTheme?
    let file: EagleCustomMediaAsset?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .aspectRatio(1146.0 / 318, contentMode: .fit)
            .frame(maxWidth: 400)
            .overlay {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    let outline = RoundedRectangle(cornerRadius: height * 40 / 102.333333, style: .circular)
                    content(outline, proxy.size)
                        .overlay {
                            HStack(spacing: height * 0.25) {
                                ForEach(EagleStageAppIcon.App.allCases) { app in
                                    EagleStageAppIcon(app: app, size: height * 0.58)
                                }
                            }
                        }
                        .frame(width: proxy.size.width, height: height)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func content(_ outline: RoundedRectangle, _ size: CGSize) -> some View {
        let height = size.height
        if let artwork {
            EagleGalleryArt(url: artwork.presentationPreviewURL, pixels: 1100, playing: artwork.frameCount > 1) {
                plain(outline)
            }
            .id(artwork.presentationPreviewURL)
            .clipShape(outline)
        } else if let file {
            EagleCustomMediaStill(asset: file)
                .id(file.id)
                .clipShape(outline)
        } else if case .aura(let mode, let red, let green, let blue) = theme {
            let color = Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
            if mode.fillsDockBackground {
                filledAura(mode, color, size)
            } else {
                let styles = EagleAuraStudioPreviewStyles(
                    mode: { _ in mode }, color: { _ in color }, tintFillColor: { color }
                )
                let moves = [.rainbow, .pulse].contains(mode) && !reduceMotion
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moves || scenePhase != .active)) { context in
                    plain(outline)
                        .overlay { outline.strokeBorder(styles.previewRingStyle(for: .dock), lineWidth: height * 0.04) }
                        .hueRotation(.degrees(
                            mode == .rainbow && moves ? EagleAuraStudioPreview.spectrumPhase(at: context.date) * 360 : 0
                        ))
                        .opacity(mode == .pulse && moves ? EagleAuraStudioPreview.pulseLevel(at: context.date) : 1)
                }
            }
        } else {
            plain(outline)
        }
    }

    /// The same filled color, palette and signature artwork as Aura Studio.
    /// The System card supplies its own measured preview size; app icons stay
    /// above this drawing in the shared outer overlay.
    private func filledAura(_ mode: EagleAuraStudioMode, _ color: Color, _ size: CGSize) -> some View {
        let styles = EagleAuraStudioPreviewStyles(
            mode: { _ in mode }, color: { _ in color }, tintFillColor: { color }
        )
        let scale = max(size.height / 102.3333333333, 0.001)
        let outline = RoundedRectangle(cornerRadius: 40 * scale, style: .continuous)
        let moves = [.solidRainbow, .eagleDock].contains(mode) && !reduceMotion && scenePhase == .active
        return TimelineView(.animation(
            minimumInterval: mode == .eagleDock ? 1.0 / 20 : 1.0 / 60,
            paused: !moves
        )) { context in
            if mode == .eagleDock {
                styles.dockSignature(
                    size: size,
                    phase: moves ? EagleAuraStudioPreview.signaturePhase(at: context.date) : 0
                )
            } else {
                let phase = moves ? EagleAuraStudioPreview.dockRainbowPhase(at: context.date) : 0
                let light = mode == .solidRainbow ? styles.dockPaletteColor(phase: phase) : color
                outline
                    .fill(styles.dockFillStyle(for: mode, phase: phase))
                    .overlay { outline.strokeBorder(light, lineWidth: 3 * scale) }
                    .shadow(color: light.opacity(0.85), radius: 13 * scale)
            }
        }
    }

    /// The iPhone's own glass.
    private func plain(_ outline: RoundedRectangle) -> some View {
        outline
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
            .overlay { outline.strokeBorder(Color.primary.opacity(0.06), lineWidth: 1) }
    }
}
