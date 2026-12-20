import SwiftUI
import UIKit
import Combine

private typealias DockGalleryStyle = EagleDockGalleryBuiltInTheme

private extension EagleDockGalleryBuiltInTheme {
    var subtitle: String {
        let text = subtitleText
        return EagleLocalization.text(en: text.en, es: text.es)
    }

    var accent: Color {
        let components = accentComponents
        return Color(red: components.red, green: components.green, blue: components.blue)
    }
}

private typealias RemoteDockGalleryTheme = EagleDockGalleryTheme

private extension EagleDockGalleryTheme {
    var localizedSubtitle: String { EagleLocalization.text(en: subtitle, es: subtitleES) }
    var color: Color { Color(eagleHex: accent) }
}

private extension Color {
    init(eagleHex: String) {
        let hex = eagleHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(hex, radix: 16) ?? 0xDB40E0
        self.init(
            red: Double((value >> 16) & 0xff) / 255.0,
            green: Double((value >> 8) & 0xff) / 255.0,
            blue: Double(value & 0xff) / 255.0
        )
    }
}

struct DockGalleryView: View {
    private typealias MediaFilter = EagleDockGalleryMediaFilter

    @ObservedObject private var manager = EagleAccessManager.shared
    @StateObject private var remoteGallery = EagleGalleryServices.dock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("eagle.dockGallery.selectedStyle")
    private var selectedRaw = DockGalleryStyle.bubblegum.rawValue
    @AppStorage("eagle.dockGallery.activeStyle") private var activeRaw = 0
    @AppStorage("eagle.auraStudio.activeFlags") private var activeFlagsRaw = 0
    @AppStorage("eagle.auraStudio.activeSpringBoardPID") private var activeSpringBoardPID = 0
    @AppStorage("eagle.auraStudio.activeDockMode") private var activeDockModeRaw = 0
    @AppStorage("eagle.dockGallery.activeRemoteID") private var activeRemoteID = ""
    @AppStorage("eagle.dockGallery.glowIntensity") private var glowIntensity = 0.72
    @AppStorage("eagle.dockGallery.positionX") private var positionX = 0.0
    @AppStorage("eagle.dockGallery.positionY") private var positionY = 0.0
    @AppStorage("eagle.dockGallery.favoriteIDs") private var favoriteIDsJSON = "[]"
    @ObservedObject private var likes = EagleLikes.shared
    @AppStorage("eagle.dockGallery.lastViewedStaticID") private var lastViewedStaticID = ""
    @AppStorage("eagle.dockGallery.lastViewedLiveID") private var lastViewedLiveID = ""
    @State private var isApplying = false
    @State private var session: EagleDockGallerySession = .init()
    @State private var needsNewVisitOnResume = false
    @State private var showAccessSetup = false
    @State private var showCustomMedia = false

    private var selectedRemoteID: String {
        get { session.selectedRemoteID }
        nonmutating set { session.selectedRemoteID = newValue }
    }

    private var mediaFilter: MediaFilter {
        get { session.mediaFilter }
        nonmutating set { session.mediaFilter = newValue }
    }

    private var rememberedSelections: EagleDockGallerySelectionMemory {
        get { session.rememberedSelections }
        nonmutating set { session.rememberedSelections = newValue }
    }

    private var shuffledRemoteIDs: [String] {
        get { session.shuffledRemoteIDs }
        nonmutating set { session.shuffledRemoteIDs = newValue }
    }

    private var visitStarted: Bool {
        get { session.visitStarted }
        nonmutating set { session.visitStarted = newValue }
    }

    private var readyRemotePreviewID: String {
        get { session.readyRemotePreviewID }
        nonmutating set { session.readyRemotePreviewID = newValue }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    onlineCollection
                        .id("dock-top")
                    if !remoteGallery.themes.isEmpty, !visibleRemoteThemes.isEmpty {
                        collectionGrid(proxy: proxy)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
        }
        // The selected theme's Apply stays fixed at the bottom, in reach of the thumb.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let theme = selectedRemoteTheme {
                EagleApplyBar {
                    remoteActionButton(theme)
                }
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"))
        // Refresh in the navigation bar, as in Island Gallery.
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showCustomMedia = true } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                }
                .accessibilityLabel(EagleLocalization.text(en: "Your Dock media", es: "Tus archivos del Dock"))
                .accessibilityIdentifier("eagle-dock-custom-media")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await remoteGallery.load(force: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(remoteGallery.loading || isApplying)
                .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCustomMedia) {
            NavigationStack { EagleCustomMediaView(surface: .dock) }
        }
        .sheet(isPresented: $showAccessSetup) {
            NavigationStack {
                ScrollView {
                    EagleAccessView(compact: true) {
                        showAccessSetup = false
                    }
                    .padding(20)
                }
                .eagleScreenBackdrop()
                .navigationTitle(EagleLocalization.text(en: "Prepare Eagle", es: "Preparar Eagle"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(EagleLocalization.text(en: "Done", es: "Listo")) {
                            showAccessSetup = false
                        }
                    }
                }
            }
        }
        .onAppear {
            EagleDockGalleryLifecycle.appear(
                visitStarted: { visitStarted },
                beginVisit: { beginGalleryVisit() }
            )
            EagleDockGalleryStoredSelection.reconcile(
                selectedRaw: { selectedRaw },
                setSelectedRaw: { selectedRaw = $0 },
                hasVerifiedDock: { hasVerifiedDock },
                activeRaw: { activeRaw },
                setActiveRaw: { activeRaw = $0 },
                activeDockModeRaw: { activeDockModeRaw },
                setActiveDockModeRaw: { activeDockModeRaw = $0 },
                activeRemoteID: { activeRemoteID },
                setActiveRemoteID: { activeRemoteID = $0 }
            )
        }
        .onDisappear {
            EagleDockGalleryLifecycle.disappear(
                showAccessSetup: { showAccessSetup },
                setVisitStarted: { visitStarted = $0 }
            )
        }
        .onChange(of: scenePhase) { phase in
            EagleDockGalleryLifecycle.sceneChanged(
                phase == .background ? .background : (phase == .active ? .active : .other),
                visitStarted: { visitStarted },
                needsNewVisitOnResume: { needsNewVisitOnResume },
                setNeedsNewVisitOnResume: { needsNewVisitOnResume = $0 },
                showAccessSetup: { showAccessSetup },
                isApplying: { isApplying },
                downloadingID: { remoteGallery.downloadingID },
                beginVisit: { beginGalleryVisit() }
            )
        }
        .task {
            await remoteGallery.load()
            synchronizeRemoteSelection()
        }
        .task {
            await EagleLikes.shared.refresh(.dock, favorites: favoriteIDs)
        }
        .onChange(of: remoteGallery.themes) { _ in
            synchronizeRemoteSelection()
        }
        .onChange(of: favoriteIDsJSON) { _ in
            synchronizeRemoteSelection()
        }
    }

    private func themeCard(_ style: DockGalleryStyle) -> some View {
        let active = hasVerifiedDock &&
            activeDockModeRaw == style.rawValue &&
            activeRaw == style.rawValue
        return VStack(alignment: .leading, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black)
                artworkPreview(style)
                    .id(style.rawValue)
                    .transition(.opacity)
                    .shadow(color: style.accent.opacity(0.95), radius: 18)
                    .padding(.horizontal, 8)
                HStack(spacing: 14) {
                    ForEach(0..<4, id: \.self) { index in
                        DockGalleryGlassIcon()
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: style.rawValue)
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(style.title).font(.headline)
                    Text(style.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(style.accent)
                }
            }

            Button(role: active ? .destructive : nil) {
                active ? restore() : apply(style)
            } label: {
                HStack(spacing: 8) {
                    if isApplying {
                        EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                    } else {
                        Image(systemName: active
                            ? "arrow.counterclockwise"
                            : "sparkles")
                    }
                    Text(!systemEffectsSupported
                        ? EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS")
                        : (active
                            ? EagleLocalization.text(en: "Remove", es: "Quitar")
                            : EagleLocalization.text(
                                en: "Apply \(style.title)",
                                es: "Aplicar \(style.title)"
                            )))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(EagleApplyButtonStyle(fill: active ? .red : EagleVisualTheme.actionFill,
                                               text: active ? .white : EagleVisualTheme.actionText,
                                               busy: isApplying))
            .disabled(isApplying || !manager.dsready || !systemEffectsSupported)
        }
        .padding(14)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    active ? style.accent : Color.primary.opacity(0.08),
                    lineWidth: active ? 2 : 1
                )
        }
    }

    @ViewBuilder
    private var onlineCollection: some View {
        if remoteGallery.loading && remoteGallery.themes.isEmpty {
            HStack(spacing: 10) {
                EagleRainbowSpinner(size: 18)
                Text(EagleLocalization.text(en: "Loading online collection…", es: "Cargando colección en línea…"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else if let error = remoteGallery.errorMessage, remoteGallery.themes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(error).foregroundStyle(.secondary)
                Button(EagleLocalization.text(en: "Try again", es: "Reintentar")) {
                    Task { await remoteGallery.load(force: true) }
                }
                .buttonStyle(.bordered)
            }
        } else if !remoteGallery.themes.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                mediaFilterControl

                if let theme = selectedRemoteTheme {
                    remoteThemeCard(theme)
                    GalleryPositionControl(
                        x: $positionX,
                        y: $positionY,
                        disabled: isApplying || remoteGallery.downloadingID != nil
                    )
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: mediaFilter == .favorites ? "heart" : "photo")
                            .font(.title2)
                        Text(mediaFilter == .favorites
                            ? EagleLocalization.text(en: "Save your favorites with ♡", es: "Guarda tus favoritos con ♡")
                            : EagleLocalization.text(en: "No styles in this category yet.", es: "Aún no hay estilos en esta categoría."))
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 180)
                }
            }
        }
    }

    /// Every theme of the current filter at a glance, as in Island Gallery: a tap shows it in the preview above.
    private func collectionGrid(proxy: ScrollViewProxy) -> some View {
        let themes = visibleRemoteThemes
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(mediaFilter == .favorites
                    ? EagleLocalization.text(en: "Your collection", es: "Tu colección")
                    : EagleLocalization.text(en: "Collection", es: "Colección"))
                    .font(.headline).tracking(-0.4)
                Spacer(minLength: 8)
                Text("\(themes.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                ForEach(themes) { theme in
                    collectionTile(theme) {
                        selectRemote(theme)
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                            proxy.scrollTo("dock-top", anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private func collectionTile(_ theme: RemoteDockGalleryTheme, action: @escaping () -> Void) -> some View {
        let isSelected = theme.id == selectedRemoteTheme?.id
        let isActive = hasVerifiedDock && activeRemoteID == theme.id &&
            (activeDockModeRaw == 35 || Self.remoteID(forLegacyMode: activeDockModeRaw) == theme.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: action) {
                ZStack {
                    Color(red: 0.045, green: 0.047, blue: 0.06)
                    RadialGradient(colors: [theme.color.opacity(0.3), .clear], center: .center,
                                   startRadius: 0, endRadius: 100)
                    EagleGalleryMediaPreview(
                        url: theme.previewURL,
                        animated: false,
                        contentMode: .fill,
                        showsRetry: false,
                        compactPlaceholder: true,
                        thumbnail: true
                    )
                        .aspectRatio(3.6, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .circular))
                        .padding(.horizontal, 10)
                        .shadow(color: theme.color.opacity(0.4), radius: 9)
                    VStack {
                        HStack(spacing: 4) {
                            Image(systemName: theme.frameCount > 1 ? "play.fill" : "sparkle")
                            Text(theme.frameCount > 1 ? "LIVE" : "STATIC")
                            Spacer()
                            if isActive { Image(systemName: "checkmark.seal.fill").foregroundStyle(.mint) }
                        }
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .tracking(1).foregroundStyle(.white.opacity(0.7))
                        Spacer()
                    }
                    .padding(12)
                }
                .frame(height: 107)
                .clipShape(RoundedRectangle(cornerRadius: 19))
                .contentShape(Rectangle())
            }
            .buttonStyle(EaglePressableStyle())
            .overlay(alignment: .bottomTrailing) {
                EagleLikeButton(kind: .dock, id: theme.id, isLiked: favoriteIDs.contains(theme.id)) {
                    toggleFavorite(theme)
                }
                .padding(2)
            }
            .accessibilityLabel(EagleLocalization.text(en: "Preview \(theme.localizedTitle)", es: "Ver \(theme.localizedTitle)"))
            Button(action: action) {
                Text(theme.localizedTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(EaglePressableStyle(kind: .card))
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19)
                .strokeBorder(isSelected ? theme.color.opacity(0.9) : Color.primary.opacity(0.065), lineWidth: isSelected ? 1.5 : 1)
                .animation(.easeInOut(duration: 0.22), value: isSelected)
        }
        .disabled(isApplying || remoteGallery.downloadingID != nil)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("dock-tile-\(theme.id)")
    }

    private func selectRemote(_ theme: RemoteDockGalleryTheme) {
        guard !isApplying, remoteGallery.downloadingID == nil, theme.id != selectedRemoteTheme?.id else { return }
        readyRemotePreviewID = ""
        selectedRemoteID = theme.id
        rememberViewedTheme()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var glowIntensityControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(EagleLocalization.text(en: "Shadow", es: "Sombra"), systemImage: "circle.lefthalf.filled")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(glowIntensity <= 0.005
                    ? EagleLocalization.text(en: "Off", es: "Sin sombra")
                    : "\(Int((glowIntensity * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $glowIntensity, in: 0...1, step: 0.01)
                .tint(.primary)
                .disabled(isApplying || remoteGallery.downloadingID != nil)
                .accessibilityLabel(EagleLocalization.text(en: "Dock light intensity", es: "Intensidad de luz del Dock"))
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
    }

    private func remoteThemeCard(_ theme: RemoteDockGalleryTheme) -> some View {
        let active = hasVerifiedDock && activeRemoteID == theme.id &&
            (activeDockModeRaw == 35 || Self.remoteID(forLegacyMode: activeDockModeRaw) == theme.id)
        return VStack(alignment: .center, spacing: 14) {
            GeometryReader { proxy in
                let availableWidth = max(proxy.size.width - 16, 1)
                let actualDockWidth = max(UIScreen.main.bounds.width - 30, 250)
                let actualDockHeight: CGFloat = 102.333333
                let aspectRatio = actualDockWidth / actualDockHeight
                let dockHeight = min(proxy.size.height, availableWidth / aspectRatio)
                let dockWidth = min(availableWidth, dockHeight * aspectRatio)
                let intensity = CGFloat(min(max(glowIntensity, 0), 1))
                let lightScale = dockHeight / actualDockHeight
                let lightPadding = CGFloat(eagle_dock_gallery_glow_padding()) * lightScale

                ZStack {
                    if readyRemotePreviewID == theme.id,
                       let halo = eagle_dock_gallery_glow_image(
                           theme.rgb.0, theme.rgb.1, theme.rgb.2,
                           Double(actualDockWidth), Double(actualDockHeight)) {
                        Image(uiImage: halo)
                            .resizable()
                            .frame(width: dockWidth + 2 * lightPadding, height: dockHeight + 2 * lightPadding)
                            .opacity(Double(intensity))
                            .offset(
                                x: GalleryPosition.component(positionX) * lightScale,
                                y: GalleryPosition.component(positionY) * lightScale
                            )
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    EagleGalleryMediaPreview(
                        url: theme.presentationPreviewURL,
                        animated: theme.frameCount > 1,
                        contentMode: .fill,
                        showsRetry: true,
                        background: .clear,
                        presentationMotion: theme.frameCount == 1,
                        onReady: { ready in
                            EagleDockGalleryPreviewReadiness.update(
                                ready,
                                themeID: theme.id,
                                selectedThemeID: { selectedRemoteTheme?.id },
                                readyPreviewID: { readyRemotePreviewID },
                                setReadyPreviewID: { readyRemotePreviewID = $0 }
                            )
                        }
                    )
                    .id("dock-preview-\(theme.id)")
                    .transition(.opacity)
                    .frame(width: dockWidth, height: dockHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 40 * lightScale, style: .circular))
                    .offset(
                        x: GalleryPosition.component(positionX) * lightScale,
                        y: GalleryPosition.component(positionY) * lightScale
                    )
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: theme.id)

                    if readyRemotePreviewID == theme.id {
                        HStack(spacing: 14) {
                            ForEach(0..<4, id: \.self) { index in
                                DockGalleryGlassIcon()
                            }
                        }
                        .transaction { transaction in
                            transaction.animation = nil
                        }
                    }

                    EagleGalleryPreviewSheen(
                        active: readyRemotePreviewID == theme.id && !isApplying,
                        opacity: 0.095
                    )
                    .frame(width: dockWidth, height: dockHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 40 * lightScale, style: .circular))
                    .offset(
                        x: GalleryPosition.component(positionX) * lightScale,
                        y: GalleryPosition.component(positionY) * lightScale
                    )
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: 212)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        animatedStepRemote(value.translation.width < 0 ? 1 : -1)
                    }
            )

            HStack(spacing: 8) {
                Text(theme.localizedTitle)
                    .font(.title3.bold())
                    .lineLimit(2)
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(theme.color)
                }
                if theme.id == likes.hottest(.dock, among: visibleRemoteThemes.map(\.id)) {
                    EagleHotBadge()
                }
                Spacer(minLength: 6)
                EagleLikeButton(kind: .dock, id: theme.id, isLiked: favoriteIDs.contains(theme.id), onArtwork: false) {
                    toggleFavorite(theme)
                }
                .disabled(isApplying || remoteGallery.downloadingID != nil)
            }

            HStack(spacing: 28) {
                remoteArrowButton(symbol: "chevron.left", step: -1)
                Text(remotePositionText)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 54)
                remoteArrowButton(symbol: "chevron.right", step: 1)
            }
            .frame(maxWidth: .infinity)

            glowIntensityControl
        }
        .animation(.easeOut(duration: 0.16), value: glowIntensity)
    }

    private func remoteActionButton(_ theme: RemoteDockGalleryTheme) -> some View {
        let active = hasVerifiedDock && activeRemoteID == theme.id &&
            (activeDockModeRaw == 35 || Self.remoteID(forLegacyMode: activeDockModeRaw) == theme.id)
        let downloading = remoteGallery.downloadingID == theme.id
        return HStack(spacing: 10) {
            Button {
                if !manager.dsready {
                    showAccessSetup = true
                } else {
                    applyRemote(theme)
                }
            } label: {
                HStack(spacing: 8) {
                    if downloading || isApplying {
                        EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                    } else {
                        Image(systemName: !systemEffectsSupported
                            ? "eye"
                            : (!manager.dsready
                                ? "lock.shield.fill"
                                : (active ? "arrow.clockwise" : "arrow.down.circle.fill")))
                    }
                    Text(!systemEffectsSupported
                        ? EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS")
                        : (!manager.dsready
                            ? EagleLocalization.text(en: "Prepare to apply", es: "Preparar para aplicar")
                            : (active
                                ? EagleLocalization.text(en: "Reapply \(theme.localizedTitle)", es: "Reaplicar \(theme.localizedTitle)")
                                : EagleLocalization.text(en: "Apply \(theme.localizedTitle)", es: "Aplicar \(theme.localizedTitle)"))))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(EagleApplyButtonStyle(busy: downloading || isApplying))

            if active && manager.dsready {
                Button(role: .destructive) {
                    restore()
                } label: {
                    Image(systemName: "trash.fill")
                        .font(.headline)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityLabel(EagleLocalization.text(
                    en: "Remove Dock theme",
                    es: "Quitar tema del Dock"
                ))
            }
        }
        .disabled(isApplying || remoteGallery.downloadingID != nil || !systemEffectsSupported)
        .animation(.none, value: theme.id)
    }

    private var selectedRemoteTheme: RemoteDockGalleryTheme? {
        EagleDockGallerySelection.selected(in: visibleRemoteThemes, selectedID: selectedRemoteID)
    }

    private var visibleRemoteThemes: [RemoteDockGalleryTheme] {
        let favorites = favoriteIDs
        // Most liked first; themes nobody liked yet keep this visit's shuffled order.
        return likes.sortedByLikes(EagleDockGalleryCollection.visible(
            themes: remoteGallery.themes,
            orderedIDs: shuffledRemoteIDs,
            filter: mediaFilter,
            favorites: favorites
        ), .dock, id: \.id)
    }

    private var favoriteIDs: Set<String> {
        EagleDockGalleryFavorites.decode(favoriteIDsJSON)
    }

    private func toggleFavorite(_ theme: RemoteDockGalleryTheme) {
        let wasLiked = favoriteIDs.contains(theme.id)
        defer {
            let liked = favoriteIDs.contains(theme.id)
            if liked != wasLiked { EagleLikes.shared.setLiked(.dock, theme.id, liked: liked) }
        }
        EagleDockGalleryInteractions.toggleFavorite(
            theme,
            readFavorites: { favoriteIDs },
            writeFavoritesJSON: { favoriteIDsJSON = $0 },
            synchronize: { synchronizeRemoteSelection() },
            feedback: { UISelectionFeedbackGenerator().selectionChanged() }
        )
    }

    private func selectMediaFilter(_ filter: MediaFilter) {
        EagleDockGalleryInteractions.selectCategory(
            filter,
            readSession: { session },
            writeSession: { session = $0 },
            isApplying: { isApplying },
            downloadingID: { remoteGallery.downloadingID },
            selectedThemeID: { selectedRemoteTheme?.id },
            synchronize: { synchronizeRemoteSelection() },
            feedback: { UISelectionFeedbackGenerator().selectionChanged() }
        )
    }

    private func animatedSelectMediaFilter(_ filter: MediaFilter) {
        selectMediaFilter(filter)
    }

    private var mediaFilterControl: some View {
        GalleryFilterBar(
            items: MediaFilter.allCases.map {
                GalleryFilterItem(id: $0.rawValue, title: $0.title, icon: $0.icon)
            },
            selectedID: mediaFilter.rawValue,
            disabled: isApplying || remoteGallery.downloadingID != nil,
            accessibilityPrefix: "dock"
        ) { id in
            guard let filter = MediaFilter(rawValue: id) else { return }
            animatedSelectMediaFilter(filter)
        }
    }

    private func beginGalleryVisit() {
        EagleDockGalleryInteractions.beginVisit(
            readSession: { session },
            writeSession: { session = $0 },
            synchronize: { synchronizeRemoteSelection() }
        )
    }

    private func synchronizeRemoteSelection() {
        EagleDockGallerySynchronization.synchronize(
            catalog: { remoteGallery.themes },
            readSession: { session },
            writeSession: { session = $0 },
            shuffle: { $0.shuffled() },
            lastViewedStaticID: { lastViewedStaticID },
            lastViewedLiveID: { lastViewedLiveID },
            visibleThemes: { visibleRemoteThemes },
            rememberViewedTheme: { rememberViewedTheme() }
        )
    }

    private func rememberViewedTheme() {
        guard let lastViewed = EagleDockGallerySelection.lastViewed(selectedRemoteTheme) else { return }
        switch lastViewed {
        case .live(let id):
            lastViewedLiveID = id
        case .still(let id):
            lastViewedStaticID = id
        }
    }

    private var collectionHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.fill.on.rectangle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(EagleLocalization.text(en: "Choose your Dock", es: "Elige tu Dock"))
                    .font(.headline)
                Text(EagleLocalization.text(
                    en: "\(remoteGallery.themes.count) styles available",
                    es: "\(remoteGallery.themes.count) estilos disponibles"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                Task { await remoteGallery.load(force: true) }
            } label: {
                // Turns while the collection refreshes (from the clock, so it really stops at the end).
                EagleAmbientTimeline(paused: !remoteGallery.loading) { context in
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .rotationEffect(.degrees(remoteGallery.loading
                            ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360
                            : 0))
                }
                .frame(width: 40, height: 40)
                .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(EaglePressableStyle())
            .disabled(remoteGallery.loading)
            .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        // On its own opaque surface, like the filters below it, so it reads over the light top of the
        // backdrop as well as over the dark.
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var remotePositionText: String {
        let themes = visibleRemoteThemes
        let current = EagleDockGallerySelection.currentIndex(in: themes, selectedID: selectedRemoteID)
        return String(format: "%02d", current + 1) + " / " + String(format: "%02d", themes.count)
    }

    private func remoteArrowButton(symbol: String, step: Int) -> some View {
        Button {
            animatedStepRemote(step)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .eagleGlass(.circle, shadow: false)
        }
        .buttonStyle(EaglePressableStyle())
        .disabled(isApplying || remoteGallery.downloadingID != nil || visibleRemoteThemes.count < 2)
        .accessibilityLabel(step < 0
            ? EagleLocalization.text(en: "Previous theme", es: "Tema anterior")
            : EagleLocalization.text(en: "Next theme", es: "Tema siguiente"))
    }

    private func stepRemote(_ step: Int) {
        EagleDockGalleryInteractions.step(
            step,
            readSession: { session },
            writeSession: { session = $0 },
            isApplying: { isApplying },
            downloadingID: { remoteGallery.downloadingID },
            visibleThemes: { visibleRemoteThemes },
            rememberViewedTheme: { rememberViewedTheme() },
            feedback: { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        )
    }

    private func animatedStepRemote(_ step: Int) {
        stepRemote(step)
    }

    @ViewBuilder
    private func artworkPreview(_ style: DockGalleryStyle) -> some View {
        if style.isAnimated {
            TimelineView(.animation(
                minimumInterval: 1.0 / 6.0,
                paused: reduceMotion
            )) { context in
                Image(reduceMotion ? style.assetName : style.previewAsset(at: context.date))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
        } else {
            Image(style.assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        }
    }

    // MARK: - Carousel

    private var currentStyle: DockGalleryStyle {
        DockGalleryStyle(rawValue: selectedRaw) ?? .bubblegum
    }

    private var hasVerifiedDock: Bool {
        guard EagleStoredThemeValues.flags(activeFlagsRaw) & (1 << 5) != 0 else {
            return false
        }
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        return EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: activeSpringBoardPID,
            currentPID: currentPID,
            version: ProcessInfo.processInfo.operatingSystemVersion,
            surface: .dock,
            modelIdentifier: devicemachine()
        )
    }

    private var systemEffectsSupported: Bool {
        EagleSpringBoardEffectIdentity.supportsRenderer(
            ProcessInfo.processInfo.operatingSystemVersion,
            surface: .dock,
            modelIdentifier: devicemachine()
        )
    }

    private var currentIndex: Int {
        DockGalleryStyle.allCases.firstIndex(of: currentStyle) ?? 0
    }

    private var carousel: some View {
        VStack(spacing: 16) {
            themeCard(currentStyle)

            navigationRow
        }
    }

    private var navigationRow: some View {
        HStack(spacing: 16) {
            arrowButton(symbol: "chevron.left", step: -1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(DockGalleryStyle.allCases) { style in
                    let isCurrent = style == currentStyle
                    Circle()
                        .fill(isCurrent ? Color.primary : Color.primary.opacity(0.22))
                        .frame(width: isCurrent ? 8 : 6, height: isCurrent ? 8 : 6)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: currentStyle)

            Spacer(minLength: 8)

            arrowButton(symbol: "chevron.right", step: 1)
        }
        .padding(.horizontal, 4)
    }

    private func arrowButton(symbol: String, step delta: Int) -> some View {
        Button {
            step(delta)
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 52, height: 52)
                .eagleGlass(.circle, shadow: false)
        }
        .buttonStyle(EaglePressableStyle())
        .disabled(isApplying)
        .accessibilityLabel(delta < 0
            ? EagleLocalization.text(en: "Previous theme", es: "Tema anterior")
            : EagleLocalization.text(en: "Next theme", es: "Tema siguiente"))
    }

    private func step(_ delta: Int) {
        let all = DockGalleryStyle.allCases
        guard !all.isEmpty else { return }
        let next = (currentIndex + delta + all.count) % all.count
        selectedRaw = all[next].rawValue
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func apply(_ style: DockGalleryStyle) {
        EagleDockGalleryBuiltInApplyFlow.start(
            style,
            isApplying: { isApplying },
            selectStyle: { selectedRaw = $0 },
            setApplying: { isApplying = $0 },
            intensity: { glowIntensity },
            apply: {
                let result = await DockGalleryExecutor.shared.apply($0, intensity: $1)
                return EagleDockGalleryOutcome(succeeded: result.succeeded, message: result.message)
            },
            successFeedback: { UINotificationFeedbackGenerator().notificationOccurred(.success) },
            notify: { EagleNotifications.shared.result($0, title: EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"), message: $1) }
        )
    }

    private func applyRemote(_ theme: RemoteDockGalleryTheme) {
        EagleDockGalleryApplyFlow.start(
            theme,
            isApplying: { isApplying },
            downloadingID: { remoteGallery.downloadingID },
            intensity: { glowIntensity },
            setApplying: { isApplying = $0 },
            prepare: { try await remoteGallery.prepare($0) },
            apply: {
                await EagleDockGalleryCore(port: CurrentDockGalleryPort()).applyRemote($0)
            },
            successFeedback: { UINotificationFeedbackGenerator().notificationOccurred(.success) },
            notify: { EagleNotifications.shared.result($0, title: EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"), message: $1) },
            preparationFailureMessage: {
                EagleLocalization.text(
                    en: "The original theme package could not be downloaded or verified. Nothing changed.",
                    es: "No se pudo descargar o verificar el paquete original. Nada cambió."
                )
            }
        )
    }

    private func restore() {
        EagleDockGalleryRestoreFlow.start(
            isApplying: { isApplying },
            setApplying: { isApplying = $0 },
            restore: { await EagleDockGalleryCore(port: CurrentDockGalleryPort()).restore() },
            successFeedback: { UINotificationFeedbackGenerator().notificationOccurred(.success) },
            notify: { EagleNotifications.shared.result($0, title: EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"), message: $1) }
        )
    }

    private static func remoteID(forLegacyMode mode: Int) -> String? {
        EagleDockGalleryStoredSelection.remoteID(forLegacyMode: mode)
    }
}

/// Placeholder app icon for dock previews: frosted glass like iOS clear
/// icons, so the dock artwork stays visible behind it.
private struct DockGalleryGlassIcon: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape
            .fill(.ultraThinMaterial)
            .environment(\.colorScheme, .light)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.42), .white.opacity(0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.75), .white.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            }
            .frame(width: 43, height: 43)
            .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
