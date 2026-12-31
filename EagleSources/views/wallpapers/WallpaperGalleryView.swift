import SwiftUI
import AVKit

/// Presentation only. Installation and restoration still use their existing access gates.
nonisolated enum EagleWallpaperRouteNotice {
    enum Creator: Equatable {
        case prepared
        case savedUUIDWriteOnly
        case experimentalUnavailable
        case requiresPrepare
    }

    enum Gallery: Equatable {
        case ordinary
        case versionUnavailable
        case restorePaused
        case signedAppGroupRequired
        case canCheckAccess
    }

    static func creator(prepared: Bool, savedUUIDRoute: Bool, experimental: Bool) -> Creator {
        if prepared { return .prepared }
        if savedUUIDRoute { return .savedUUIDWriteOnly }
        return experimental ? .experimentalUnavailable : .requiresPrepare
    }

    static func gallery(
        version: OperatingSystemVersion,
        experimental: Bool,
        canAttempt: Bool
    ) -> Gallery {
        guard experimental else { return .ordinary }
        guard EaglePosterBoardExperimentPolicy.permitsKamuiProbe(version) else {
            return .versionUnavailable
        }
        if EaglePosterBoardExperimentPolicy.mutationPaused { return .restorePaused }
        return canAttempt ? .canCheckAccess : .signedAppGroupRequired
    }
}

/// The wallpapers to choose from, one at a time and large. Used by the Wallpapers screen and, with only one of
/// them, as a passcode style's matching wallpaper.
struct WallpaperGalleryView: View {
    let matchingWallpaperID: String?
    /// Nil where there is only the matching wallpaper, and nothing to browse.
    private let mode: Binding<WallpaperMode>?
    @Binding private var browsing: EagleWallpaperBrowsing
    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
    @ObservedObject private var likes = EagleLikes.shared
    @ObservedObject private var newItems = EagleNewItems.shared
    @AppStorage(EagleWallpaperFavorites.storageKey)
    private var favoriteIDsJSON = "[]"

    @FocusState private var typing: Bool
    /// The ones seen for the first time now: they go on saying so until the screen is left.
    @State private var justSeen: Set<String> = []
    /// The one whose video is open.
    @State private var watching: EagleWallpaper?
    @State private var kamuiResult: String?
    @State private var choosingKamuiInstallMethod = false
    /// Whether there is one of Eagle's to restore. It is in a file: not read each time the screen is drawn.
    @State private var hasInstalled = false
    @AppStorage("eagle.posterBoard.installationMethod") private var kamuiInstallMethod = "unknown"
    @AppStorage(EaglePosterBoardAccesses.experimentalPreferenceKey) private var experimentalAdapter = "kamui"

    init(matchingWallpaperID: String) {
        self.matchingWallpaperID = matchingWallpaperID
        mode = nil
        _browsing = .constant(EagleWallpaperBrowsing())
    }

    init(mode: Binding<WallpaperMode>, browsing: Binding<EagleWallpaperBrowsing>) {
        matchingWallpaperID = nil
        self.mode = mode
        _browsing = browsing
    }

    private var showsFavoritesOnly: Bool { browsing.favoritesOnly }
    private var searchText: String { browsing.search }

    /// It opens on the most liked, and waits a moment for its order the first time of all.
    private var isOrdered: Bool { matchingWallpaperID != nil || likes.isSettled(.wallpaper) }

    private var displayedItems: [EagleWallpaper] {
        EagleWallpaperCollection.visible(
            gallery.wallpapers,
            matchingWallpaperID: matchingWallpaperID,
            showsFavoritesOnly: showsFavoritesOnly,
            favoriteIDsJSON: favoriteIDsJSON,
            searchText: searchText,
            sort: { likes.sortedByLikes($0, .wallpaper, id: \.id) }
        )
    }

    var body: some View {
        if mode == nil {
            content.eagleScreenBackdrop().modifier(EagleWallpaperResults())
        } else {
            content
        }
    }

    private var content: some View {
        let items = isOrdered ? displayedItems : []
        let chosen = items.first { $0.id == browsing.chosenID } ?? items.first
        // Of the whole collection: finding one by its name does not make it the most liked.
        let hotID = likes.hottest(.wallpaper, among: gallery.wallpapers.filter { $0.listed && $0.isCompatibleWithCurrentIOS }.map(\.id))
        return EagleWallpaperLayout(typing: typing) {
            if let chosen {
                EagleWallpaperCarousel(
                    items: items, chosen: chosen, active: watching == nil,
                    choose: { browsing.chosenID = $0.id }, open: { watching = $0.motionPreviewURL == nil ? nil : $0 }
                )
            } else {
                notice
            }
        } name: {
            if let chosen {
                EagleWallpaperName(
                    wallpaper: chosen,
                    isHot: matchingWallpaperID == nil && chosen.id == hotID,
                    isNew: justSeen.contains(chosen.id) || newItems.isNew(.wallpaper, chosen.id),
                    isLiked: EagleWallpaperFavorites.decode(favoriteIDsJSON).contains(chosen.id),
                    toggleLike: {
                        // Taken out of Saves, the one beside it comes to the middle, not the first of all.
                        if showsFavoritesOnly, let place = items.firstIndex(where: { $0.id == chosen.id }) {
                            browsing.chosenID = (items.dropFirst(place + 1).first ?? items.prefix(place).last)?.id
                        }
                        toggleFavorite(chosen)
                    }
                )
            }
        } options: {
            if let mode { EagleWallpaperOptions(mode: mode, browsing: $browsing, shownID: chosen?.id, typing: $typing) }
        } bar: {
            // "Add to Wallpapers" stays fixed at the bottom; Prepare takes its place until Eagle is ready.
            EagleWallpaperInstallBar(wallpaper: chosen)
        }
        .onAppear(perform: lookForInstalled)
        .onChange(of: gallery.installingID) { if $0 == nil { lookForInstalled() } }
        .modifier(EagleGalleryOrder(kind: .wallpaper, hasThemes: !gallery.wallpapers.isEmpty))
        .task {
            // Home may be loading it. What is here may also be the list of the last time.
            while gallery.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            if gallery.wallpapers.isEmpty || gallery.errorMessage != nil {
                await gallery.load()
            }
        }
        .task {
            await EagleLikes.shared.refresh(.wallpaper, favorites: EagleWallpaperFavorites.decode(favoriteIDsJSON))
        }
        .task(id: chosen?.id) {
            // Seen, not just passed on the way to another one: no longer news.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let chosen else { return }
            // From here on only a person changes it: what the buttons act on is what is being looked at.
            browsing.chosenID = chosen.id
            guard newItems.isNew(.wallpaper, chosen.id) else { return }
            justSeen.insert(chosen.id)
            newItems.markSeen(.wallpaper, chosen.id)
        }
        .sheet(item: $watching) { wallpaper in
            if let movie = wallpaper.motionPreviewURL {
                NavigationStack {
                    EagleWallpaperVideoPreview(url: movie, title: wallpaper.displayName)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button { watching = nil } label: { Image(systemName: "xmark") }
                                    .accessibilityLabel(EagleLocalization.text(en: "Close", es: "Cerrar"))
                            }
                        }
                }
            }
        }
        .toolbar {
            if EaglePosterBoardAccesses.usesLaraRoute || EagleWallpaperGalleryAccess.showsExperimentalInstallation {
                ToolbarItem(placement: .navigationBarTrailing) { laboratoryTools }
            }
            if mode != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { Task { await gallery.load(forceRefresh: true) } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(gallery.isLoading)
                    .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
                }
            }
        }
        .alert(EagleLocalization.text(en: "PosterBoard adapter test", es: "Prueba del adaptador de PosterBoard"),
               isPresented: Binding(get: { kamuiResult != nil },
                                    set: { if !$0 { kamuiResult = nil } })) {
            Button("OK", role: .cancel) { kamuiResult = nil }
        } message: {
            Text(kamuiResult ?? "")
        }
        .sheet(isPresented: $choosingKamuiInstallMethod) {
            NavigationStack {
                Form {
                    if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 &&
                       ProcessInfo.processInfo.operatingSystemVersion.minorVersion == 2 {
                        Picker(EagleLocalization.text(en: "Access adapter", es: "Adaptador de acceso"),
                               selection: Binding(
                                   get: { EagleKamuiBridge.latestInstalledAdapterIdentifier() ?? experimentalAdapter },
                                   set: { if EagleKamuiBridge.latestInstalledAdapterIdentifier() == nil {
                                       experimentalAdapter = $0
                                   } }
                               )) {
                            Text("Kamui").tag("kamui")
                            Text("worse_query").tag("worse_query")
                        }
                        .disabled(EagleKamuiBridge.latestInstalledAdapterIdentifier() != nil)
                    }
                    TextField(
                        EagleLocalization.text(en: "Installation method", es: "Método de instalación"),
                        text: $kamuiInstallMethod
                    )
                    .textInputAutocapitalization(.never)
                    Section {
                        Text(EagleLocalization.text(
                            en: "Create can send with a saved PosterBoard ID on eligible iOS versions, but cannot read back or restore that item. Gallery's separate App Group import and Restore are paused.",
                            es: "Crear puede enviar con un ID de PosterBoard guardado en versiones elegibles de iOS, pero no puede releer ni restaurar ese elemento. La importación y Restaurar de Galería mediante App Group están en pausa."
                        ))
                        Text(EagleLocalization.text(
                            en: "Check access reads PosterBoard and creates then removes a temporary test file. It does not add a wallpaper.",
                            es: "Comprobar acceso lee PosterBoard y crea y elimina un archivo temporal de prueba. No agrega un fondo."
                        ))
                        Text(EagleLocalization.text(
                            en: "An existing test wallpaper may still have a saved recovery record. Keep Eagle installed and export a report from Compatibility before changing it manually.",
                            es: "Un fondo de prueba anterior puede conservar un registro de recuperación. Mantén Eagle instalada y exporta un reporte desde Compatibilidad antes de cambiarlo manualmente."
                        ))
                    }
                    Button(EagleLocalization.text(en: "Record read-only diagnosis", es: "Registrar diagnóstico sin cambios")) {
                        let method = kamuiInstallMethod.trimmingCharacters(in: .whitespacesAndNewlines)
                        kamuiInstallMethod = method
                        choosingKamuiInstallMethod = false
                        diagnoseKamuiAccess(method: method)
                    }
                    .disabled(kamuiInstallMethod.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              kamuiInstallMethod == "unknown")
                }
                .navigationTitle(EagleLocalization.text(en: "PosterBoard diagnosis", es: "Diagnóstico de PosterBoard"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(EagleLocalization.text(en: "Cancel", es: "Cancelar")) {
                            choosingKamuiInstallMethod = false
                        }
                    }
                }
            }
        }
    }

    private var laraWallpaperRoute: Bool { EaglePosterBoardAccesses.usesLaraRoute }
    private var wallpaperRestorePaused: Bool {
        EaglePosterBoardExperimentPolicy.mutationPaused(for: EaglePosterBoardAccesses.selected.identifier)
    }
    private var wallpaperAccessMethod: String { laraWallpaperRoute ? "prepared-lara" : kamuiInstallMethod }

    /// Prepared Lara custody and the separately paused experimental routes.
    private var laboratoryTools: some View {
        Menu {
            Section {
                Button {
                    if laraWallpaperRoute { diagnoseKamuiAccess(method: "prepared-lara") }
                    else { choosingKamuiInstallMethod = true }
                } label: {
                    Label(EagleLocalization.text(
                        en: "Record read-only PosterBoard diagnosis",
                        es: "Registrar diagnóstico de PosterBoard sin cambios"
                    ), systemImage: "info.circle")
                }
                .disabled(gallery.installingID != nil)
                Button {
                    checkKamuiAccess()
                } label: {
                    Label(EagleLocalization.text(
                        en: laraWallpaperRoute ? "Verify prepared wallpaper access" : "Verify experimental wallpaper access",
                        es: laraWallpaperRoute ? "Verificar acceso preparado a Fondos" : "Verificar acceso experimental a Fondos"
                    ), systemImage: "checkmark.shield")
                }
                .disabled((!laraWallpaperRoute && kamuiInstallMethod == "unknown") || gallery.installingID != nil)
                if hasInstalled {
                    Button {
                        if wallpaperRestorePaused {
                            diagnoseKamuiAccess(method: wallpaperAccessMethod)
                        } else {
                            restoreLatestKamuiWallpaper()
                        }
                    } label: {
                        Label(EagleLocalization.text(
                            en: wallpaperRestorePaused
                                ? "Check wallpaper recovery status"
                                : (laraWallpaperRoute ? "Restore last Eagle wallpaper" : "Restore last adapter test wallpaper"),
                            es: wallpaperRestorePaused
                                ? "Consultar el estado de recuperación del fondo"
                                : (laraWallpaperRoute ? "Restaurar el último fondo de Eagle" : "Restaurar el último fondo de prueba del adaptador")
                        ), systemImage: wallpaperRestorePaused
                            ? "doc.text.magnifyingglass" : "arrow.uturn.backward.circle")
                    }
                    .disabled(gallery.installingID != nil ||
                              (!wallpaperRestorePaused && !EaglePosterBoardAccesses.selected.canAttemptAccess))
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(EagleLocalization.text(en: "Laboratory tools", es: "Herramientas de Laboratorio"))
    }

    private func diagnoseKamuiAccess(method: String) {
        let engine = EaglePosterBoardAccesses.selected
        Task {
            kamuiResult = await EaglePosterBoardDiagnosticService.live.diagnose(
                engine: engine, method: method
            )
        }
    }

    private func checkKamuiAccess() {
        let engine = EaglePosterBoardAccesses.selected
        Task {
            kamuiResult = await EaglePosterBoardDiagnosticService.live.verify(
                engine: engine, method: wallpaperAccessMethod
            )
        }
    }

    private func lookForInstalled() {
        hasInstalled = EaglePosterBoardAccesses.selected.latestInstalledDestination != nil
    }

    private func restoreLatestKamuiWallpaper() {
        let engine = EaglePosterBoardAccesses.selected
        guard let destination = engine.latestInstalledDestination else { return }
        Task {
            kamuiResult = await EaglePosterBoardDiagnosticService.live.restore(
                engine: engine, destination: destination, method: wallpaperAccessMethod
            )
            lookForInstalled()
        }
    }

    private func toggleFavorite(_ wallpaper: EagleWallpaper) {
        let favorite = EagleWallpaperFavorites.toggled(wallpaper.id, in: favoriteIDsJSON)
        favoriteIDsJSON = favorite.json
        EagleLikes.shared.setLiked(.wallpaper, wallpaper.id, liked: favorite.isFavorite)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Why there is no wallpaper to show, in the place where it would be.
    @ViewBuilder
    private var notice: some View {
        if gallery.wallpapers.isEmpty ? gallery.isLoading : !isOrdered {
            EagleGalleryNotice(
                message: EagleLocalization.text(en: "Loading the wallpaper collection…", es: "Cargando la colección…"),
                busy: true
            )
        } else if let error = gallery.errorMessage, gallery.wallpapers.isEmpty {
            EagleGalleryNotice(
                message: error, actionTitle: EagleLocalization.text(en: "Try again", es: "Intentar de nuevo")
            ) { Task { await gallery.load(forceRefresh: true) } }
        } else {
            EagleGalleryNotice(message: "\(emptyTitle)\n\(emptyMessage)")
        }
    }

    private var emptyTitle: String {
        if showsFavoritesOnly {
            return searchText.isEmpty
                ? EagleLocalization.text(
                    en: "No favorite wallpapers yet",
                    es: "Todavía no hay fondos favoritos"
                )
                : EagleLocalization.text(
                    en: "No matching favorites",
                    es: "No hay favoritos coincidentes"
                )
        }
        return searchText.isEmpty
            ? EagleLocalization.text(en: "Eagle wallpapers are coming soon", es: "Pronto habrá fondos Eagle")
            : EagleLocalization.text(en: "No results", es: "Sin resultados")
    }

    private var emptyMessage: String {
        if showsFavoritesOnly && searchText.isEmpty {
            return EagleLocalization.text(
                en: "Tap the heart on a wallpaper to save it here.",
                es: "Toca el corazón de un fondo para guardarlo aquí."
            )
        }
        return searchText.isEmpty
            ? EagleLocalization.text(en: "New wallpapers will appear here when published.", es: "Los fondos nuevos aparecerán aquí al publicarse.")
            : EagleLocalization.text(en: "Try another name or creator.", es: "Prueba con otro nombre o creador.")
    }
}

/// The wallpaper in the middle: its name and what can be done with it besides installing it.
private struct EagleWallpaperName: View {
    let wallpaper: EagleWallpaper
    let isHot: Bool
    let isNew: Bool
    let isLiked: Bool
    let toggleLike: () -> Void
    @State private var isPreparingDownload = false
    @State private var shareImage: EagleWallpaperShareImage?
    @Environment(\.dynamicTypeSize) private var textSize

    /// The contest it won or who made it. The personal collection is all by the same person.
    private var credit: String? {
        if let contest = wallpaper.contest, !contest.isEmpty { return contest }
        return wallpaper.isPersonal ? nil : wallpaper.authorLine
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 7) {
                    Text(wallpaper.displayName)
                        .font(.title3.bold())
                        .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.7)
                    if isHot {
                        Text("HOT")
                            .font(.caption.weight(.heavy))
                            .tracking(0.6)
                            .foregroundStyle(EagleHotBadge.warm)
                            .fixedSize()
                            .accessibilityLabel(EagleLocalization.text(en: "Most liked", es: "El más gustado"))
                    }
                }
                .eagleBackdropText()
                EagleExclusiveRow(exclusive: EagleExclusive.includes(wallpaper.id)) {
                    if isNew {
                        EagleNewBadge(inRow: true)
                    } else if let credit {
                        Text(credit)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                EagleLikeButton(
                    kind: .wallpaper, id: wallpaper.id, isLiked: isLiked, onArtwork: false, action: toggleLike
                )
                Button {
                    Task { await downloadImageForSharing() }
                } label: {
                    EagleRoundAction(systemImage: "arrow.down.to.line", busy: isPreparingDownload)
                }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .disabled(isPreparingDownload)
                .accessibilityLabel(EagleLocalization.text(en: "Save or share image", es: "Guardar o compartir imagen"))
            }
            .fixedSize()
        }
        .padding(.leading, 4)
        .sheet(item: $shareImage) { item in
            EagleWallpaperShareSheet(url: item.url)
        }
    }

    @MainActor
    private func downloadImageForSharing() async {
        guard !isPreparingDownload else { return }
        isPreparingDownload = true
        defer { isPreparingDownload = false }
        do {
            let destination = try await EagleWallpaperShareService.live.prepare(wallpaper)
            shareImage = EagleWallpaperShareImage(url: destination)
        } catch {
            EagleNotifications.shared.show(
                title: EagleLocalization.text(en: "Wallpapers", es: "Fondos"),
                message: error.localizedDescription,
                kind: .error
            )
        }
    }

}

/// Says how an installation went, wherever the person is in the screen by then: searching or in Create.
struct EagleWallpaperResults: ViewModifier {
    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared

    func body(content: Content) -> some View {
        content
        .onChange(of: gallery.resultMessage) { value in
            guard let value else { return }
            let installed = gallery.didInstall
            EagleNotifications.shared.show(title: EagleLocalization.text(en: "Wallpapers", es: "Fondos"),
                message: value, kind: installed ? .success : .error,
                actionTitle: installed ? EagleLocalization.text(en: "Open Wallpapers", es: "Abrir Fondos") : nil,
                action: installed ? { gallery.openWallpaperPicker() } : nil)
            gallery.clearResult()
        }
    }
}

/// "Add to Wallpapers" for the wallpaper in the middle, and what there is to know before pressing it.
private struct EagleWallpaperInstallBar: View {
    /// Nil while there is none to add: the bar stays where it is.
    let wallpaper: EagleWallpaper?

    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
    /// Observed so Add appears as soon as PosterBoard's UUID is saved.
    @AppStorage(EaglePosterBoardUUID.storageKey) private var savedPosterBoardUUID = ""
    /// Until someone opens or closes it, the notice shows when there is something to do before adding.
    @State private var showsNotice: Bool?

    /// Prepared access, or PosterBoard's saved UUID: Prepare is only needed while neither exists.
    private var canInstall: Bool {
        access.canAttemptInstallation()
    }
    private var isPosterBoardExperiment: Bool {
        EagleWallpaperGalleryAccess.showsExperimentalInstallation
    }

    private var experimentalRouteStatus: EagleWallpaperRouteNotice.Gallery {
        EagleWallpaperRouteNotice.gallery(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            experimental: isPosterBoardExperiment,
            canAttempt: canInstall
        )
    }

    private var experimentalRouteNotice: String {
        switch experimentalRouteStatus {
        case .ordinary:
            return ""
        case .versionUnavailable:
            return EagleLocalization.text(
                en: "Gallery's adapter is outside its declared iOS range. An App Group alone cannot enable this version.",
                es: "El adaptador de Galería está fuera de su rango de iOS declarado. Un App Group por sí solo no habilita esta versión."
            )
        case .restorePaused:
            return EagleWallpaperError.experimentalRestorePaused.localizedDescription
        case .signedAppGroupRequired:
            return EagleLocalization.text(
                en: "Gallery needs a signed, usable App Group. Create's saved-ID route is separate and cannot verify or restore its item.",
                es: "Galería necesita un App Group firmado y utilizable. La ruta de Crear con ID guardado es distinta y no puede verificar ni restaurar su elemento."
            )
        case .canCheckAccess:
            return EagleLocalization.text(
                en: "Gallery can check App Group access. Check it before adding one test item; then confirm the item appears and Restore removes it.",
                es: "Galería puede comprobar el acceso con App Group. Hazlo antes de agregar un elemento de prueba; luego confirma que aparece y que Restaurar lo retira."
            )
        }
    }

    private var isInstalling: Bool {
        wallpaper != nil && gallery.installingID == wallpaper?.id
    }

    private var isIncompatible: Bool {
        wallpaper.map { !$0.isCompatibleWithCurrentIOS } ?? true
    }

    private var title: String {
        if isInstalling {
            return EagleLocalization.text(en: "Downloading and installing…", es: "Descargando e instalando…")
        }
        if let wallpaper, isIncompatible {
            return EagleLocalization.text(
                en: "Requires iOS \(wallpaper.minimumIOSMajor)",
                es: "Requiere iOS \(wallpaper.minimumIOSMajor)"
            )
        }
        return isPosterBoardExperiment && !canInstall
            ? EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS")
            : EagleLocalization.text(en: "Add to Wallpapers", es: "Agregar a Fondos")
    }

    var body: some View {
        EagleApplyBar(ready: canInstall || isPosterBoardExperiment) {
            EagleWallpaperBar(
                hasNotice: isPosterBoardExperiment,
                showsNotice: Binding(
                    get: { showsNotice ?? (experimentalRouteStatus == .canCheckAccess) }, set: { showsNotice = $0 }
                )
            ) {
                Label(
                    experimentalRouteNotice,
                    systemImage: experimentalRouteStatus == .canCheckAccess
                        ? "checkmark.shield" : "exclamationmark.triangle"
                )
            } action: {
                Button {
                    guard let wallpaper else { return }
                    Task { await gallery.install(wallpaper) }
                } label: {
                    HStack {
                        if isInstalling {
                            EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                        }
                        Text(title)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: isInstalling))
                .disabled(!canInstall || gallery.installingID != nil || isIncompatible)
            }
        }
    }
}

/// A secondary action as a small round button.
struct EagleRoundAction: View {
    let systemImage: String
    var busy = false

    var body: some View {
        ZStack {
            if busy {
                EagleMarkSpinner(size: 18)
            } else {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.bold))
            }
        }
        .foregroundStyle(.primary)
        .frame(width: 44, height: 44)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
        .overlay { Circle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1) }
    }
}

private struct EagleWallpaperVideoPreview: View {
    let url: URL
    let title: String
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = EagleVideoPreviewPlayback()

    var body: some View {
        VideoPlayer(player: playback.player)
        .background(Color.black)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            playback.appear(url: url, autoplay: true, active: scenePhase == .active)
        }
        .onChange(of: url) { nextURL in
            playback.appear(url: nextURL, autoplay: true, active: scenePhase == .active)
        }
        .onChange(of: scenePhase) { phase in
            playback.sceneChanged(active: phase == .active, background: phase == .background)
        }
        .onDisappear { playback.disappear() }
    }
}

private struct EagleWallpaperShareImage: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct EagleWallpaperShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
