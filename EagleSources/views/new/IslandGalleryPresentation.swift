import SwiftUI
import UIKit

/// One identity per artwork, including every Live style that shares native mode 36.
struct IslandGalleryArtwork: Identifiable {
    let style: IslandGalleryStyle
    var liveTheme: IslandLiveTheme? = nil
    var id: String { liveTheme?.id ?? (style == .singularityLive ? "singularity-live" : "island-\(style.rawValue)") }
    var isRemote: Bool { style == .singularityLive }
    var isLive: Bool { isRemote && (liveTheme?.isAnimated ?? true) }
    var title: String { liveTheme.map { EagleLocalization.text(en: $0.title, es: $0.titleES) } ?? style.title }
    var subtitle: String {
        if isLive { return EagleLocalization.text(en: "Art in motion. Made for your Island.", es: "Arte en movimiento. Hecho para tu isla.") }
        if isRemote { return EagleLocalization.text(en: "Still art for your Island.", es: "Arte fijo para tu isla.") }
        return style.subtitle
    }
    var accent: Color {
        guard let rgb = liveTheme?.rgb else { return style.accent }
        return Color(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }
    var actionTextColor: Color {
        let rgb = liveTheme?.rgb ?? style.rgb
        let brightness = (0.2126 * Double(rgb.red) + 0.7152 * Double(rgb.green) + 0.0722 * Double(rgb.blue)) / 255
        return brightness > 0.65 ? .black : .white
    }
    var posterURL: URL? { isRemote ? (liveTheme?.posterURL ?? IslandLiveMedia.posterURL) : nil }
    var motionURL: URL? { isRemote ? (liveTheme?.previewURL ?? IslandLiveMedia.previewURL) : nil }
}

typealias IslandGalleryFilter = EagleIslandGalleryFilter

extension EagleIslandGalleryFilter {
    var title: String {
        title(localizedText: { EagleLocalization.text(en: $0, es: $1) })
    }
    func includes(_ artwork: IslandGalleryArtwork, favorites: Set<String>) -> Bool {
        includes(isLive: artwork.isLive, artworkID: artwork.id, favorites: favorites)
    }
}

struct IslandGalleryView: View {
    @ObservedObject private var manager = EagleAccessManager.shared
    @AppStorage("eagle.islandGallery.selectedStyle") private var selectedRaw = IslandGalleryStyle.starlight.rawValue
    @AppStorage("eagle.islandGallery.selectedArtworkID") private var selectedID = ""
    @AppStorage("eagle.islandGallery.favoriteIDs") private var favoritesJSON = "[]"
    @ObservedObject private var likes = EagleLikes.shared
    @AppStorage("eagle.islandGallery.shadowIntensity") private var shadowIntensity = 0.0
    @AppStorage("eagle.islandGallery.positionX") private var positionX = 0.0
    @AppStorage("eagle.islandGallery.positionY") private var positionY = 0.0
    @AppStorage("eagle.auraStudio.activeFlags") private var activeFlagsRaw = 0
    @AppStorage("eagle.auraStudio.activeSpringBoardPID") private var activeSpringBoardPID = 0
    @AppStorage("eagle.auraStudio.activeIslandMode") private var activeIslandModeRaw = 0
    @AppStorage("eagle.islandGallery.activeLiveID") private var activeLiveID = "singularity-live"
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var liveThemes: [IslandLiveTheme] = EagleGalleryWarmUp.island
    @State private var loading = false
    @State private var catalogStatus: EagleIslandGalleryLoadStatus = .idle
    // No "All" chip: the gallery opens on Static, or on Live when the chosen style is live.
    @State private var filter: IslandGalleryFilter = .still
    /// Whether it is already on the theme it opens with. Until then there is nothing that could change by itself.
    @State private var opened = false
    /// With a connection that does not answer, Eagle's own styles do not wait any longer.
    @State private var waitedEnough = false
    @State private var search = ""
    @State private var searching = false
    @FocusState private var typing: Bool
    /// The one colour the wall is narrowed to.
    @State private var color: EagleGalleryColor?
    @State private var adjusting = false
    @State private var applying = false
    @State private var showAccess = false
    @State private var showCustomMedia = false
    /// Until the sheet has gone altogether: starting everything again while it goes down would hold it up.
    @State private var underSheet = false
    @State private var rememberedSelections: [IslandGalleryFilter: String] = [:]

    private var artworks: [IslandGalleryArtwork] {
        EagleIslandGalleryCollection.assemble(
            styles: { IslandGalleryStyle.allCases },
            isAvailable: { $0.isAvailableInGallery },
            remoteStyle: IslandGalleryStyle.singularityLive,
            themes: { liveThemes },
            makeArtwork: { IslandGalleryArtwork(style: $0, liveTheme: $1) }
        )
    }
    private var favorites: Set<String> {
        EagleIslandGalleryFavorites.decode(favoritesJSON)
    }
    private var visibleArtworks: [IslandGalleryArtwork] {
        // The saved ones are read once, not for every artwork. Most liked first.
        let saved = favorites
        return likes.sortedByLikes(EagleIslandGalleryCollection.visible(
            search: { search },
            artworks: { artworks },
            filter: { filter },
            favorites: { saved },
            isLive: { $0.isLive },
            title: { $0.title },
            subtitle: { $0.subtitle }
        ), .island, id: \.id)
    }

    private var selected: IslandGalleryArtwork? {
        selectionController.selected
    }
    /// The one on the Island now. SpringBoard is asked once, not for every artwork.
    private var activeArtwork: IslandGalleryArtwork? {
        guard hasVerifiedIslandSession else { return nil }
        return artworks.first { item in
            activeIslandModeRaw == item.style.rawValue && (!item.isRemote || activeLiveID == item.id)
        }
    }
    private var hasRetiredIslandStyle: Bool {
        hasVerifiedIslandSession && (activeFlagsRaw & 1) != 0 &&
            IslandGalleryStyle(rawValue: activeIslandModeRaw)?.isAvailableInGallery == false
    }
    private var hasVerifiedIslandSession: Bool {
        guard (activeFlagsRaw & 1) != 0 else { return false }
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        return EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: activeSpringBoardPID,
            currentPID: currentPID,
            version: ProcessInfo.processInfo.operatingSystemVersion,
            surface: .island,
            modelIdentifier: EagleDynamicIslandCompatibility.current.modelIdentifier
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
            surface: .island,
            modelIdentifier: EagleDynamicIslandCompatibility.current.modelIdentifier
        ) || laraReady
    }
    private var selectionIndex: Int {
        selectionController.selectionIndex
    }

    private var selectionController: EagleIslandGallerySelection<IslandGalleryArtwork> {
        EagleIslandGallerySelection(
            readVisibleArtworks: { self.visibleArtworks },
            readApplying: { self.applying },
            readSelectedID: { self.selectedID },
            writeSelectedID: { self.selectedID = $0 },
            writeSelectedRaw: { self.selectedRaw = $0 },
            readFilter: { self.filter },
            writeFilter: { self.filter = $0 },
            readMemory: { self.rememberedSelections },
            writeMemory: { self.rememberedSelections = $0 },
            rawStyle: { $0.style.rawValue },
            feedback: { UISelectionFeedbackGenerator().selectionChanged() }
        )
    }

    var body: some View {
        // Asked for once here: every tile would sort the whole collection again.
        let visible = opened ? visibleArtworks : []
        let chosen = visible.first { $0.id == selectedID } ?? visible.first
        let active = activeArtwork
        let hotID = likes.hottest(.island, among: visible.map(\.id))
        let colors = Set(visible.map(\.color))
        EagleGalleryLayout(typing: typing) {
            if let chosen {
                stage(chosen, active: chosen.id == active?.id)
            } else if !opened {
                EagleGalleryNotice(
                    message: EagleLocalization.text(en: "Loading collection…", es: "Cargando colección…"), busy: true
                )
            } else {
                EagleGalleryNotice(
                    message: emptyMessage,
                    actionTitle: EagleLocalization.text(en: "Explore all", es: "Explorar todo")
                ) {
                    search = ""
                    searching = false
                    selectFilter(.still)
                }
            }
        } filters: {
            EagleGalleryLibraryBar(
                categories: { filterPicker },
                color: $color,
                colors: colors,
                search: $search,
                searching: $searching,
                typing: $typing,
                disabled: applying,
                accessibilityPrefix: "island"
            )
        } wall: {
            if let active, active.id != chosen?.id {
                EagleGalleryActiveRow(status: onYourIsland, title: active.title, disabled: applying) { restore() }
            } else if hasRetiredIslandStyle {
                EagleGalleryActiveRow(status: onYourIsland, title: EagleLocalization.text(
                    en: "A previous Island style is active",
                    es: "Hay un estilo anterior activo en Island"
                ), disabled: applying) { restore() }
            }
            wall(visible.filter { color == nil || $0.color == color }, chosenID: chosen?.id, hotID: hotID)
            if catalogStatus == .cached || catalogStatus == .failed { catalogRetry }
            if loading, opened, liveThemes.isEmpty {
                HStack(spacing: 8) {
                    EagleRainbowSpinner(size: 16)
                    Text(EagleLocalization.text(en: "Loading collection…", es: "Cargando colección…"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        // Apply stays fixed at the bottom, in reach of the thumb, and the wall goes on behind it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typing, let chosen { actionBar(chosen, isActive: chosen.id == active?.id) }
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Island Gallery", es: "Galería Island"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showCustomMedia = true } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                }
                .accessibilityLabel(EagleLocalization.text(en: "Your Island media", es: "Tus archivos de Island"))
                .accessibilityIdentifier("eagle-island-custom-media")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await loadCatalog(force: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading || applying)
                .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
            }
        }
        .onChange(of: showCustomMedia || showAccess) { if $0 { underSheet = true } }
        .sheet(isPresented: $showAccess, onDismiss: { underSheet = false }) { accessSheet }
        .sheet(isPresented: $showCustomMedia, onDismiss: { underSheet = false }) {
            NavigationStack { EagleCustomMediaView(surface: .island) }
        }
        .task { await loadCatalog() }
        .task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { waitedEnough = true }
        }
        .task { await EagleLikes.shared.refresh(.island, favorites: favorites) }
        .onAppear {
            restoreSelection()
            openOnMostLiked()
        }
        .modifier(EagleGalleryOrder(kind: .island, hasThemes: hasThemes))
        .onChange(of: canOpen) { _ in openOnMostLiked() }
        .onChange(of: search) { _ in synchronizeSelection() }
        .onChange(of: favoritesJSON) { _ in synchronizeSelection() }
        // A colour with nothing left in this category would leave the wall empty.
        .onChange(of: colors) { left in
            if let color, !left.contains(color) { self.color = nil }
        }
    }

    private var filterPicker: some View {
        GalleryFilterBar(
            items: [IslandGalleryFilter.still, .live, .favorites].map {
                GalleryFilterItem(id: $0.rawValue, title: $0.title)
            },
            selectedID: filter.rawValue,
            disabled: applying,
            accessibilityPrefix: "island"
        ) { id in
            guard let option = IslandGalleryFilter(rawValue: id) else { return }
            selectFilter(option)
        }
    }

    private var emptyMessage: String {
        filter == .favorites && search.isEmpty
            ? EagleLocalization.text(en: "No favorites yet", es: "Sin favoritos")
            : EagleLocalization.text(en: "No matching styles.", es: "No encontramos ese estilo.")
    }

    private var onYourIsland: String { EagleLocalization.text(en: "On your Island", es: "En tu isla") }

    /// Nothing moves behind a sheet.
    private var covered: Bool { showCustomMedia || showAccess || underSheet }

    private func stage(_ item: IslandGalleryArtwork, active: Bool) -> some View {
        EagleGalleryStage(
            title: item.title,
            status: active ? onYourIsland : nil,
            exclusive: EagleExclusive.includes(item.id),
            adjusting: $adjusting
        ) {
            IslandGalleryStage(
                artwork: item,
                playing: !applying && !covered,
                shadowIntensity: shadowIntensity,
                position: GalleryPosition(x: positionX, y: positionY)
            )
                .contentShape(Rectangle())
                .modifier(EagleStageSwipe(step: animatedStep))
                .accessibilityAdjustableAction { animatedStep($0 == .increment ? 1 : -1) }
        } like: {
            EagleLikeButton(kind: .island, id: item.id, isLiked: favorites.contains(item.id), onArtwork: false) {
                toggleFavorite(item)
            }
            .disabled(applying)
            .accessibilityIdentifier("island-favorite")
        } adjustments: {
            EagleGalleryIntensityRow(title: EagleLocalization.text(en: "Shadow", es: "Sombra"), value: shadowIntensity) {
                Slider(value: $shadowIntensity, in: 0...1, step: 0.01)
                    .disabled(applying)
                    .accessibilityLabel(EagleLocalization.text(
                        en: "Island shadow intensity",
                        es: "Intensidad de sombra de Island"
                    ))
                    .accessibilityValue(shadowIntensity <= 0.005
                        ? EagleLocalization.text(en: "No shadow", es: "Sin sombra")
                        : "\(Int((shadowIntensity * 100).rounded()))%")
            }
            GalleryPositionControl(x: $positionX, y: $positionY, disabled: applying, compact: true)
        }
    }

    @ViewBuilder
    private func wall(_ items: [IslandGalleryArtwork], chosenID: String?, hotID: String?) -> some View {
        let liked = favorites
        // While a name is being typed the stage, which would say it, is not there.
        if items.isEmpty, typing {
            Text(emptyMessage)
                .font(.subheadline.weight(.semibold))
                .eagleBackdropText()
                .padding(.vertical, 24)
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: dynamicType.isAccessibilitySize ? 260 : 130), spacing: 16)],
            spacing: 10
        ) {
            ForEach(items) { item in
                tile(item, isChosen: item.id == chosenID, isHot: item.id == hotID, isLiked: liked.contains(item.id))
            }
        }
        .padding(.top, 8)
    }

    /// The Island itself, as wide as its column and moving if it is Live, with its name below. No box.
    private func tile(_ item: IslandGalleryArtwork, isChosen: Bool, isHot: Bool, isLiked: Bool) -> some View {
        VStack(spacing: 2) {
            Button { choose(item) } label: {
                Color.clear
                    .aspectRatio(IslandGalleryArtworkImage.pill.width / IslandGalleryArtworkImage.pill.height, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            IslandGalleryArtworkImage(artwork: item, pillWidth: proxy.size.width, playing: !applying && !covered)
                        }
                    }
                    .clipShape(Capsule(style: .continuous))
                    .eagleGalleryEdge(hot: isHot, exclusive: EagleExclusive.includes(item.id), Capsule(style: .continuous))
                    .eagleGalleryRing(isChosen, Capsule(style: .continuous))
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(EaglePressableStyle())
            .accessibilityLabel(EagleLocalization.text(en: "Preview \(item.title)", es: "Ver \(item.title)"))
            .accessibilityValue(isHot ? EagleLocalization.text(en: "Most liked", es: "El más gustado") : "")
            EagleGalleryCaption(
                title: item.title, kind: .island, id: item.id, isLiked: isLiked, isHot: isHot,
                choose: { choose(item) },
                toggleLike: { toggleFavorite(item) }
            )
        }
        .disabled(applying)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("island-tile-\(item.id)")
    }

    private func choose(_ item: IslandGalleryArtwork) {
        guard !applying else { return }
        typing = false
        selectForPreview(item)
    }

    private var catalogRetry: some View {
        HStack(spacing: 12) {
            Text(catalogStatus == .cached
                ? EagleLocalization.text(
                    en: "The Live collection couldn't be refreshed. Showing previously loaded themes.",
                    es: "No pudimos actualizar la colección Live. Mostramos los temas cargados anteriormente."
                )
                : EagleLocalization.text(en: "The Live collection couldn't be refreshed.", es: "No pudimos actualizar la colección Live."))
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(EagleLocalization.text(en: "Retry", es: "Reintentar")) { Task { await loadCatalog(force: true) } }
                .font(.caption.weight(.semibold)).disabled(loading || applying)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
    }

    private func actionBar(_ item: IslandGalleryArtwork, isActive: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                if !manager.dsready && !laraReady { showAccess = true }
                else { apply(item) }
            } label: {
                HStack(spacing: 8) {
                    if applying { EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText) }
                    Text(!systemEffectsSupported
                        ? previewOnlyTitle
                        : (!(manager.dsready || laraReady)
                            ? EagleLocalization.text(en: "Prepare to apply", es: "Preparar para aplicar")
                            : (isActive
                                ? EagleLocalization.text(en: "Reapply \(item.title)", es: "Reaplicar \(item.title)")
                                : EagleLocalization.text(en: "Apply \(item.title)", es: "Aplicar \(item.title)"))))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(EagleVisualTheme.actionText)
            }
            .buttonStyle(EagleApplyButtonStyle(busy: applying))
            .disabled(!systemEffectsSupported)
            .accessibilityIdentifier("island-apply")

            if isActive && (manager.dsready || laraReady) {
                Button(role: .destructive) { restore() } label: {
                    Text(EagleLocalization.text(en: "Remove", es: "Quitar"))
                        .foregroundStyle(.red)
                }
                .buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15))
                .accessibilityLabel(EagleLocalization.text(en: "Remove Island theme", es: "Quitar tema de Island"))
                .accessibilityIdentifier("island-remove")
            }
        }
        .disabled(applying)
        .eagleActionBar()
        .environment(\.eagleActionBarFade, 74)
    }

    private var accessSheet: some View {
        NavigationStack {
            ScrollView {
                EagleAccessView(compact: true) { showAccess = false }.padding(20)
            }
            .navigationTitle(EagleLocalization.text(en: "Prepare Eagle", es: "Preparar Eagle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(EagleLocalization.text(en: "Done", es: "Listo")) { showAccess = false }
                }
            }
        }
    }

    private func toggleFavorite(_ item: IslandGalleryArtwork) {
        let wasLiked = favorites.contains(item.id)
        defer {
            let liked = favorites.contains(item.id)
            if liked != wasLiked { EagleLikes.shared.setLiked(.island, item.id, liked: liked) }
        }
        EagleIslandGalleryFavorites.toggle(
            applying: { applying },
            favorites: { favorites },
            artworkID: { item.id },
            save: { favoritesJSON = $0 },
            feedback: { UISelectionFeedbackGenerator().selectionChanged() }
        )
    }

    private func select(_ item: IslandGalleryArtwork) {
        selectionController.select(item)
    }

    private func selectForPreview(_ item: IslandGalleryArtwork) {
        select(item)
    }

    private func selectFilter(_ value: IslandGalleryFilter) {
        selectionController.selectFilter(value)
    }

    private func synchronizeSelection() {
        selectionController.synchronizeSelection()
    }

    private func restoreSelection() {
        EagleIslandGalleryRecovery.restore(
            readSelectedRaw: { selectedRaw },
            writeSelectedRaw: { selectedRaw = $0 },
            readSelectedID: { selectedID },
            writeSelectedID: { selectedID = $0 },
            styleForRaw: { IslandGalleryStyle(rawValue: $0) },
            isAvailable: { $0.isAvailableInGallery },
            defaultStyle: { IslandGalleryStyle.starlight },
            remoteStyle: { IslandGalleryStyle.singularityLive },
            artworkID: { IslandGalleryArtwork(style: $0).id },
            readActiveFlags: { activeFlagsRaw },
            readActiveMode: { activeIslandModeRaw },
            readActiveLiveID: { activeLiveID },
            activeArtworkID: { activeArtwork?.id }
        )
    }

    /// Its themes are here, or it is known that they will not come and it opens with Eagle's own.
    private var hasThemes: Bool { !liveThemes.isEmpty || catalogStatus == .failed || waitedEnough }

    /// Its themes and their order are here.
    private var canOpen: Bool { likes.isSettled(.island) && hasThemes }

    /// It always opens on the most liked of all, in the category it belongs to. From there on only the person
    /// changes it.
    private func openOnMostLiked() {
        guard canOpen, !opened,
              let first = likes.sortedByLikes(artworks, .island, id: \.id).first else { return }
        filter = first.isLive ? .live : .still
        selectedID = first.id
        selectedRaw = first.style.rawValue
        opened = true
    }

    private func step(_ delta: Int) {
        selectionController.step(delta)
    }

    /// Previous or next on the stage, within the colour the wall is showing.
    private func animatedStep(_ delta: Int) {
        guard let color else { return step(delta) }
        let shown = visibleArtworks.filter { $0.color == color }
        guard !shown.isEmpty else { return }
        let next = shown.firstIndex { $0.id == selected?.id }.map { ($0 + delta + shown.count) % shown.count } ?? 0
        select(shown[next])
    }

    private func loadCatalog(force: Bool = false) async {
        // The one of a visit that was left half way goes on: its themes are for this one.
        while loading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        if liveThemes.isEmpty { liveThemes = await EagleGalleryWarmUp.savedIsland() }
        await EagleIslandGalleryLoadFlow.load(
            force: force,
            readLoading: { loading },
            writeLoading: { loading = $0 },
            hasCurrentThemes: { !liveThemes.isEmpty },
            fetch: { try await EagleGalleryWarmUp.loadIsland(force: $0) },
            writeThemes: { liveThemes = $0 },
            writeStatus: { catalogStatus = $0 },
            restoreSelection: { restoreSelection() },
            synchronizeSelection: { synchronizeSelection() }
        )
    }

    private func apply(_ item: IslandGalleryArtwork) {
        EagleIslandGalleryActionFlow.apply(
            item,
            isApplying: { applying },
            select: { select($0) },
            setApplying: { applying = $0 },
            liveTheme: { $0.liveTheme },
            applyLive: { await IslandGalleryExecutor.shared.applyLive($0, shadowIntensity: shadowIntensity) },
            applyStyle: { await IslandGalleryExecutor.shared.apply($0.style, shadowIntensity: shadowIntensity) },
            feedback: { UINotificationFeedbackGenerator().notificationOccurred($0.succeeded ? .success : .error) },
            notify: { EagleNotifications.shared.result($0.succeeded, title: EagleLocalization.text(en: "Island Gallery", es: "Galería Island"), message: $0.message) }
        )
    }

    private func restore() {
        EagleIslandGalleryActionFlow.restore(
            isApplying: { applying },
            setApplying: { applying = $0 },
            execute: { await IslandGalleryExecutor.shared.restore() },
            feedback: { UINotificationFeedbackGenerator().notificationOccurred($0.succeeded ? .success : .error) },
            notify: { EagleNotifications.shared.result($0.succeeded, title: EagleLocalization.text(en: "Island Gallery", es: "Galería Island"), message: $0.message) }
        )
    }
}

private extension IslandGalleryArtwork {
    /// The picture both the stage and the wall draw: a Live style's is its animation.
    var artURL: URL? { isLive ? motionURL : posterURL }
    var artAsset: String? { isRemote ? nil : style.assetName }
    var color: EagleGalleryColor {
        let rgb = liveTheme?.rgb ?? style.rgb
        return EagleGalleryColor(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// An artwork measured by its pill, which is what sits on the Island. Whatever comes out of the pill in the
/// artwork comes out of this view too.
struct IslandGalleryArtworkImage: View {
    /// Where the pill is inside every 1200 × 500 artwork, in its own pixels.
    static let pill = CGRect(x: 142, y: 122, width: 920, height: 298)

    let artwork: IslandGalleryArtwork
    let pillWidth: CGFloat
    let playing: Bool
    var showsRetry = false
    var onFrame: ((CGImage?, Bool) -> Void)? = nil
    var onFailed: ((Bool) -> Void)? = nil

    var body: some View {
        let scale = pillWidth / Self.pill.width
        let pill = CGSize(width: pillWidth, height: Self.pill.height * scale)
        let shift = CGSize(width: (600 - Self.pill.midX) * scale, height: (250 - Self.pill.midY) * scale)
        EagleGalleryArt(
            url: artwork.artURL, quick: artwork.isLive ? nil : artwork.motionURL, asset: artwork.artAsset,
            pixels: Int((1200 * scale * UIScreen.main.scale).rounded(.up)),
            playing: playing, showsRetry: showsRetry, onFrame: onFrame, onFailed: onFailed
        ) {
            EagleGalleryPlaceholder(accent: artwork.accent)
                .clipShape(Capsule(style: .continuous))
                .frame(width: pill.width, height: pill.height)
                .offset(x: -shift.width, y: -shift.height)
        }
        .id(artwork.id)
        .frame(width: 1200 * scale, height: 500 * scale)
        .offset(shift)
        .frame(width: pill.width, height: pill.height)
        .accessibilityHidden(!showsRetry)
    }
}

/// The artwork as it looks on the iPhone: at Aura Studio's size and behind the two openings, which stay
/// where they are when the artwork is moved.
private struct IslandGalleryStage: View {
    let artwork: IslandGalleryArtwork
    let playing: Bool
    let shadowIntensity: Double
    let position: GalleryPosition
    @State private var light = EagleGalleryLight()
    /// The artwork that could not be downloaded.
    @State private var failedID = ""

    private func shape(in column: CGFloat) -> EagleGalleryLightShape {
        let pill = IslandGalleryArtworkImage.pill
        let width = EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: 355).width
        let size = CGSize(width: width, height: width * pill.height / pill.width)
        return EagleGalleryLightShape(
            size: size, corner: size.height / 2, rays: EagleGalleryRay.island,
            crop: CGRect(x: pill.minX / 1200, y: pill.minY / 500, width: pill.width / 1200, height: pill.height / 500),
            scale: EagleGalleryLightShape.scale,
            room: EagleGalleryLightShape.room(for: size, in: column, moved: position.y)
        )
    }

    var body: some View {
        let failed = failedID == artwork.id
        GeometryReader { proxy in
            let shape = shape(in: proxy.size.width)
            IslandGalleryArtworkImage(
                artwork: artwork, pillWidth: shape.size.width, playing: playing, showsRetry: true,
                onFrame: { light.show($0, moving: $1, of: artwork.id, on: shape) },
                onFailed: { failedID = $0 ? artwork.id : "" }
            )
            // A little depth, so the artwork stands apart from the light that comes from under it.
            .shadow(color: .black.opacity(0.55), radius: 9, y: 5)
            .shadow(
                color: artwork.accent.opacity(0.9 * shadowIntensity),
                radius: 17 * shadowIntensity
            )
            .background { EagleGalleryAura(light: light, shape: shape) }
            .offset(x: position.x, y: position.y)
            .overlay {
                // They would cover "Try again".
                if !failed { EagleIslandCutouts(capsule: shape.size) }
            }
            .eagleAuraPop(artwork.id, ticks: false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: failed ? .contain : .ignore)
        .accessibilityLabel(artwork.title)
        .accessibilityIdentifier("island-featured-stage")
    }
}
