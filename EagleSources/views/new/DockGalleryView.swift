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
    var family: EagleGalleryColor { EagleGalleryColor(red: rgb.0, green: rgb.1, blue: rgb.2) }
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
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("eagle.dockGallery.selectedStyle")
    private var selectedRaw = DockGalleryStyle.bubblegum.rawValue
    @AppStorage("eagle.dockGallery.activeStyle") private var activeRaw = 0
    @AppStorage("eagle.auraStudio.activeFlags") private var activeFlagsRaw = 0
    @AppStorage("eagle.auraStudio.activeSpringBoardPID") private var activeSpringBoardPID = 0
    @AppStorage("eagle.auraStudio.activeDockMode") private var activeDockModeRaw = 0
    @AppStorage("eagle.dockGallery.activeRemoteID") private var activeRemoteID = ""
    @AppStorage("eagle.dockGallery.glowIntensity") private var glowIntensity = 0.0
    @AppStorage("eagle.dockGallery.positionX") private var positionX = 0.0
    @AppStorage("eagle.dockGallery.positionY") private var positionY = 0.0
    @AppStorage("eagle.dockGallery.favoriteIDs") private var favoriteIDsJSON = "[]"
    @ObservedObject private var likes = EagleLikes.shared
    @AppStorage("eagle.dockGallery.lastViewedStaticID") private var lastViewedStaticID = ""
    @AppStorage("eagle.dockGallery.lastViewedLiveID") private var lastViewedLiveID = ""
    @State private var search = ""
    @State private var searching = false
    @FocusState private var typing: Bool
    /// The one colour the wall is narrowed to.
    @State private var color: EagleGalleryColor?
    @State private var adjusting = false
    @State private var light = EagleGalleryLight()
    /// The theme on the stage whose artwork could not be downloaded.
    @State private var failedID = ""
    @State private var isApplying = false
    @State private var session: EagleDockGallerySession = .init()
    @State private var needsNewVisitOnResume = false
    /// Whether it is already on the theme it opens with. Until then there is nothing that could change by itself.
    @State private var opened = false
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
        // Asked for once here: every tile would sort the whole collection again.
        let visible = opened ? visibleRemoteThemes : []
        let chosen = opened ? selectedRemoteTheme : nil
        let active = remoteGallery.themes.first(where: activeCheck)
        let hotID = likes.hottest(.dock, among: visible.map(\.id))
        let colors = Set(visible.map(\.family))
        EagleGalleryLayout(typing: typing) {
            if let chosen {
                stage(chosen, active: chosen.id == active?.id)
            } else {
                notice
            }
        } filters: {
            if !remoteGallery.themes.isEmpty {
                EagleGalleryLibraryBar(
                    categories: { mediaFilterControl },
                    color: $color,
                    colors: colors,
                    search: $search,
                    searching: $searching,
                    typing: $typing,
                    disabled: isApplying || remoteGallery.downloadingID != nil,
                    accessibilityPrefix: "dock"
                )
            }
        } wall: {
            if let active, active.id != chosen?.id {
                EagleGalleryActiveRow(status: onYourDock, title: active.localizedTitle,
                                      disabled: isApplying || remoteGallery.downloadingID != nil) { restore() }
            }
            wall(shown(of: visible), chosenID: chosen?.id, hotID: hotID)
        }
        // A colour with nothing left in this category would leave the wall empty.
        .onChange(of: colors) { left in
            if let color, !left.contains(color) { self.color = nil }
        }
        // The selected theme's Apply stays fixed at the bottom, in reach of the thumb.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if opened, let theme = selectedRemoteTheme, !typing {
                EagleApplyBar {
                    remoteActionButton(theme)
                }
                .environment(\.eagleActionBarFade, 74)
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
        .modifier(DockGalleryOpening(
            hasThemes: !remoteGallery.themes.isEmpty, canOpen: canOpen, visitStarted: visitStarted,
            opened: $opened, session: $session, open: openOnMostLiked
        ))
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
                        ? previewOnlyTitle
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
            .disabled(isApplying || (!manager.dsready && !laraReady) || !systemEffectsSupported)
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

    /// What the stage says while there is no theme to show on it.
    private var notice: some View {
        if let error = remoteGallery.errorMessage, remoteGallery.themes.isEmpty, !remoteGallery.loading {
            return EagleGalleryNotice(
                message: error,
                actionTitle: EagleLocalization.text(en: "Try again", es: "Reintentar")
            ) { Task { await remoteGallery.load(force: true) } }
        }
        guard opened else {
            return EagleGalleryNotice(
                message: EagleLocalization.text(en: "Loading online collection…", es: "Cargando colección en línea…"),
                busy: true
            )
        }
        return EagleGalleryNotice(
            message: mediaFilter == .favorites
                ? EagleLocalization.text(en: "Save your favorites with ♡", es: "Guarda tus favoritos con ♡")
                : EagleLocalization.text(en: "No styles in this category yet.", es: "Aún no hay estilos en esta categoría."),
            actionTitle: EagleLocalization.text(en: "Explore all", es: "Explorar todo")
        ) { selectMediaFilter(.still) }
    }

    private var onYourDock: String { EagleLocalization.text(en: "On your Dock", es: "En tu Dock") }

    /// Whether a theme is the one on the Dock now. SpringBoard is asked once, not for every theme.
    private var activeCheck: (RemoteDockGalleryTheme) -> Bool {
        guard !activeRemoteID.isEmpty, hasVerifiedDock else { return { _ in false } }
        return { theme in
            activeRemoteID == theme.id &&
                (activeDockModeRaw == 35 || Self.remoteID(forLegacyMode: activeDockModeRaw) == theme.id)
        }
    }

    /// The category narrowed to the colour chosen or the name typed.
    private func shown(of themes: [RemoteDockGalleryTheme]) -> [RemoteDockGalleryTheme] {
        let name = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return themes.filter {
            (color == nil || $0.family == color) && (name.isEmpty ||
                $0.title.localizedCaseInsensitiveContains(name) || $0.titleES.localizedCaseInsensitiveContains(name))
        }
    }

    @ViewBuilder
    private func wall(_ themes: [RemoteDockGalleryTheme], chosenID: String?, hotID: String?) -> some View {
        let liked = favoriteIDs
        // While a name is being typed the stage, which would say it, is not there.
        if themes.isEmpty, typing || !search.isEmpty {
            Text(search.isEmpty
                ? EagleLocalization.text(en: "Save your favorites with ♡", es: "Guarda tus favoritos con ♡")
                : EagleLocalization.text(en: "No matching styles.", es: "No encontramos ese estilo."))
                .font(.subheadline.weight(.semibold))
                .eagleBackdropText()
                .padding(.vertical, 24)
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 260 : 130), spacing: 16)],
            spacing: 10
        ) {
            ForEach(themes) { theme in
                tile(theme, isChosen: theme.id == chosenID, isHot: theme.id == hotID, isLiked: liked.contains(theme.id))
            }
        }
        .padding(.top, 8)
    }

    /// The Dock itself, as wide as its column and moving if it is Live, with its name below. No box.
    private func tile(_ theme: RemoteDockGalleryTheme, isChosen: Bool, isHot: Bool, isLiked: Bool) -> some View {
        VStack(spacing: 2) {
            Button { choose(theme) } label: {
                Color.clear
                    .aspectRatio(DockGalleryArtwork.proportion, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            let corner = proxy.size.height * DockGalleryArtwork.corner
                            let shape = RoundedRectangle(cornerRadius: corner, style: .circular)
                            DockGalleryArtwork(
                                theme: theme, pixels: Int((proxy.size.width * UIScreen.main.scale).rounded(.up)), playing: !isApplying && !covered
                            )
                            .clipShape(shape)
                            .eagleGalleryEdge(hot: isHot, exclusive: EagleExclusive.includes(theme.id), corner: corner, shape)
                            .eagleGalleryRing(isChosen, shape)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(EaglePressableStyle())
            .accessibilityLabel(EagleLocalization.text(en: "Preview \(theme.localizedTitle)", es: "Ver \(theme.localizedTitle)"))
            .accessibilityValue(isHot ? EagleLocalization.text(en: "Most liked", es: "El más gustado") : "")
            EagleGalleryCaption(
                title: theme.localizedTitle, kind: .dock, id: theme.id, isLiked: isLiked, isHot: isHot,
                choose: { choose(theme) },
                toggleLike: { toggleFavorite(theme) }
            )
        }
        .disabled(isApplying || remoteGallery.downloadingID != nil)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("dock-tile-\(theme.id)")
    }

    private func choose(_ theme: RemoteDockGalleryTheme) {
        typing = false
        selectRemote(theme)
    }

    private func selectRemote(_ theme: RemoteDockGalleryTheme) {
        guard !isApplying, remoteGallery.downloadingID == nil, theme.id != selectedRemoteTheme?.id else { return }
        readyRemotePreviewID = ""
        selectedRemoteID = theme.id
        rememberViewedTheme()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var glowIntensityControl: some View {
        EagleGalleryIntensityRow(title: EagleLocalization.text(en: "Shadow", es: "Sombra"), value: glowIntensity) {
            Slider(value: $glowIntensity, in: 0...1, step: 0.01)
                .disabled(isApplying || remoteGallery.downloadingID != nil)
                .accessibilityLabel(EagleLocalization.text(en: "Dock light intensity", es: "Intensidad de luz del Dock"))
        }
    }

    /// Nothing moves behind a sheet.
    private var covered: Bool { showCustomMedia || showAccessSetup }

    private func stage(_ theme: RemoteDockGalleryTheme, active: Bool) -> some View {
        EagleGalleryStage(
            title: theme.localizedTitle,
            status: active ? onYourDock : nil,
            exclusive: EagleExclusive.includes(theme.id),
            adjusting: $adjusting
        ) {
            dockPreview(theme)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            animatedStepRemote(value.translation.width < 0 ? 1 : -1)
                        }
                )
                .accessibilityElement(children: failedID == theme.id ? .contain : .ignore)
                .accessibilityLabel(theme.localizedTitle)
                .accessibilityAdjustableAction { animatedStepRemote($0 == .increment ? 1 : -1) }
        } like: {
            EagleLikeButton(kind: .dock, id: theme.id, isLiked: favoriteIDs.contains(theme.id), onArtwork: false) {
                toggleFavorite(theme)
            }
            .disabled(isApplying || remoteGallery.downloadingID != nil)
        } adjustments: {
            glowIntensityControl
            GalleryPositionControl(
                x: $positionX,
                y: $positionY,
                disabled: isApplying || remoteGallery.downloadingID != nil,
                compact: true
            )
        }
    }

    /// The Dock practically at its real size, with the light it will have and the four apps over it, which
    /// stay where they are when the artwork is moved.
    private func dockPreview(_ theme: RemoteDockGalleryTheme) -> some View {
        GeometryReader { proxy in
            let actualDockWidth = min(max(UIScreen.main.bounds.width - 30, 250), 570)
            let actualDockHeight: CGFloat = 102.333333
            // A little narrower than the screen: the light needs its room on both sides too.
            let dockWidth = min(max(proxy.size.width - 20, 1), actualDockWidth)
            let lightScale = dockWidth / actualDockWidth
            let dockHeight = actualDockHeight * lightScale
            let lightPadding = CGFloat(eagle_dock_gallery_glow_padding()) * lightScale
            let outline = RoundedRectangle(cornerRadius: 40 * lightScale, style: .circular)
            // The artwork fills the Dock, which is wider in landscape and on an iPad: what does not fit gives no light.
            let artWidth = dockHeight * DockGalleryArtwork.proportion
            let shown = CGSize(width: min(dockWidth / artWidth, 1), height: min(artWidth / dockWidth, 1))
            let size = CGSize(width: dockWidth, height: dockHeight)
            let shape = EagleGalleryLightShape(
                size: size, corner: 40 * lightScale, rays: EagleGalleryRay.dock,
                crop: CGRect(x: (1 - shown.width) / 2, y: (1 - shown.height) / 2, width: shown.width, height: shown.height),
                scale: EagleGalleryLightShape.scale,
                room: EagleGalleryLightShape.room(
                    for: size, in: proxy.size.width, moved: GalleryPosition.component(positionY) * lightScale
                )
            )

            ZStack {
                ZStack {
                    EagleGalleryAura(light: light, shape: shape)
                    if glowIntensity > 0, let halo = eagle_dock_gallery_glow_image(
                        theme.rgb.0, theme.rgb.1, theme.rgb.2,
                        Double(actualDockWidth), Double(actualDockHeight)) {
                        Image(uiImage: halo)
                            .resizable()
                            .frame(width: dockWidth + 2 * lightPadding, height: dockHeight + 2 * lightPadding)
                            .opacity(min(max(glowIntensity, 0), 1))
                            .allowsHitTesting(false)
                    }
                    DockGalleryArtwork(
                        theme: theme, pixels: 1100, playing: !isApplying && !covered, showsRetry: true,
                        onReady: { ready in
                            EagleDockGalleryPreviewReadiness.update(
                                ready,
                                themeID: theme.id,
                                selectedThemeID: { selectedRemoteTheme?.id },
                                readyPreviewID: { readyRemotePreviewID },
                                setReadyPreviewID: { readyRemotePreviewID = $0 }
                            )
                        },
                        onFrame: { light.show($0, moving: $1, of: theme.id, on: shape) },
                        onFailed: { failedID = $0 ? theme.id : "" }
                    )
                    .frame(width: dockWidth, height: dockHeight)
                    .clipShape(outline)
                    // A little depth, so the artwork stands apart from the light that comes from under it.
                    .shadow(color: .black.opacity(0.55), radius: 9, y: 5)
                }
                .offset(
                    x: GalleryPosition.component(positionX) * lightScale,
                    y: GalleryPosition.component(positionY) * lightScale
                )

                // They would cover "Try again".
                if failedID != theme.id {
                    HStack(spacing: dockHeight * 0.25) {
                        ForEach(EagleStageAppIcon.App.allCases) { app in
                            EagleStageAppIcon(app: app, size: dockHeight * 0.58)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .eagleAuraPop(theme.id, ticks: false)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func remoteActionButton(_ theme: RemoteDockGalleryTheme) -> some View {
        let active = hasVerifiedDock && activeRemoteID == theme.id &&
            (activeDockModeRaw == 35 || Self.remoteID(forLegacyMode: activeDockModeRaw) == theme.id)
        let downloading = remoteGallery.downloadingID == theme.id
        return HStack(spacing: 10) {
            Button {
                if !manager.dsready && !laraReady {
                    showAccessSetup = true
                } else {
                    applyRemote(theme)
                }
            } label: {
                HStack(spacing: 8) {
                    if downloading || isApplying {
                        EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                    }
                    Text(!systemEffectsSupported
                        ? previewOnlyTitle
                        : (!(manager.dsready || laraReady)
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

            if active && (manager.dsready || laraReady) {
                Button(role: .destructive) {
                    restore()
                } label: {
                    Text(EagleLocalization.text(en: "Remove", es: "Quitar"))
                        .foregroundStyle(.red)
                }
                .buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15))
                .accessibilityLabel(EagleLocalization.text(
                    en: "Remove Dock theme",
                    es: "Quitar tema del Dock"
                ))
            }
        }
        .disabled(isApplying || remoteGallery.downloadingID != nil || !systemEffectsSupported)
        .animation(.none, value: theme.id)
    }

    /// Its themes and their order are here.
    private var canOpen: Bool { visitStarted && likes.isSettled(.dock) && !remoteGallery.themes.isEmpty }

    /// It always opens on the most liked of all, in the category it belongs to. From there on only the person
    /// changes it.
    private func openOnMostLiked() {
        guard canOpen, !opened,
              let first = likes.sortedByLikes(remoteGallery.themes, .dock, id: \.id).first else { return }
        synchronizeRemoteSelection()
        mediaFilter = first.frameCount > 1 ? .live : .still
        selectedRemoteID = first.id
        rememberViewedTheme()
        opened = true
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
                GalleryFilterItem(id: $0.rawValue, title: $0.title)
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

    /// Previous or next on the stage, within what the wall is showing.
    private func animatedStepRemote(_ step: Int) {
        guard color != nil || !search.isEmpty else { return stepRemote(step) }
        let themes = shown(of: visibleRemoteThemes)
        guard !themes.isEmpty else { return }
        let current = themes.firstIndex { $0.id == selectedRemoteTheme?.id }
        selectRemote(themes[current.map { ($0 + step + themes.count) % themes.count } ?? 0])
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

    private var previewOnlyTitle: String {
        if manager.preparedEngineIdentifier == "lara" {
            return EagleLocalization.text(
                en: "Preview only with lara",
                es: "Solo vista previa con lara"
            )
        }
        return EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS")
    }

    /// lara carries its own sealed renderer + gallery doors, so a prepared lara
    /// engine can apply even where the static DarkSword table (and dsready) do not.
    private var laraReady: Bool {
        manager.preparedSpringBoardAuraAccess != nil
    }
    private var systemEffectsSupported: Bool {
        EagleSpringBoardEffectIdentity.supportsRenderer(
            ProcessInfo.processInfo.operatingSystemVersion,
            surface: .dock,
            modelIdentifier: devicemachine()
        ) || laraReady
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

/// A theme's artwork, sized by whoever shows it.
private struct DockGalleryArtwork: View {
    /// Every theme is 1146 × 318, and the Dock's corner is 40 of its 102.33 points.
    static let proportion: CGFloat = 1146 / 318
    static let corner: CGFloat = 40 / 102.333333

    let theme: RemoteDockGalleryTheme
    let pixels: Int
    let playing: Bool
    var showsRetry = false
    var onReady: ((Bool) -> Void)? = nil
    var onFrame: ((CGImage?, Bool) -> Void)? = nil
    var onFailed: ((Bool) -> Void)? = nil

    var body: some View {
        EagleGalleryArt(
            url: theme.presentationPreviewURL, pixels: pixels, playing: playing && theme.frameCount > 1,
            showsRetry: showsRetry, onReady: onReady, onFrame: onFrame, onFailed: onFailed
        ) {
            EagleGalleryPlaceholder(accent: theme.color)
        }
        // A new version of the same theme has a new address.
        .id(theme.presentationPreviewURL)
        .accessibilityHidden(!showsRetry)
    }
}
