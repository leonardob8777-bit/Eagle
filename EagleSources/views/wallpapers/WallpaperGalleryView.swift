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

struct WallpaperGalleryView: View {
    let matchingWallpaperID: String?
    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
    @ObservedObject private var likes = EagleLikes.shared
    @ObservedObject private var newItems = EagleNewItems.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage(EagleWallpaperFavorites.storageKey)
    private var favoriteIDsJSON = "[]"

    @State private var searchText = ""
    @State private var showsFavoritesOnly = false
    @State private var kamuiResult: String?
    @State private var choosingKamuiInstallMethod = false
    @AppStorage("eagle.posterBoard.installationMethod") private var kamuiInstallMethod = "unknown"
    @AppStorage(EaglePosterBoardAccesses.experimentalPreferenceKey) private var experimentalAdapter = "kamui"

    init(matchingWallpaperID: String? = nil) {
        self.matchingWallpaperID = matchingWallpaperID
    }

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        }
        if horizontalSizeClass == .regular || verticalSizeClass == .compact {
            return [GridItem(.adaptive(minimum: 130), spacing: 14)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)
    }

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

    /// Browse the personal collection and Eagle's gallery when no filter is active.
    private var showsShowcase: Bool {
        matchingWallpaperID == nil && !showsFavoritesOnly && searchText.isEmpty
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if gallery.isLoading && gallery.wallpapers.isEmpty {
                    loadingView
                } else if let error = gallery.errorMessage,
                          gallery.wallpapers.isEmpty {
                    errorView(error)
                } else {
                    let items = displayedItems
                    if items.isEmpty {
                        emptyView
                    } else {
                        // Both sections use the same HOT badge winner.
                        let hotID = likes.hottest(.wallpaper, among: items.map(\.id))
                        let favoriteIDs = EagleWallpaperFavorites.decode(favoriteIDsJSON)
                        if showsShowcase {
                            showcase(items, favoriteIDs: favoriteIDs, hotID: hotID)
                        } else {
                            grid(items, favoriteIDs: favoriteIDs, hotID: hotID)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 36)
        }
        .searchable(
            text: $searchText,
            prompt: EagleLocalization.text(en: "Search wallpaper or creator", es: "Buscar fondo o creador")
        )
        .refreshable { await gallery.load(forceRefresh: true) }
        .task {
            if gallery.wallpapers.isEmpty {
                await gallery.load()
            }
        }
        .task {
            await EagleLikes.shared.refresh(.wallpaper, favorites: EagleWallpaperFavorites.decode(favoriteIDsJSON))
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showsFavoritesOnly.toggle()
                } label: {
                    Image(systemName: showsFavoritesOnly ? "heart.fill" : "heart")
                }
                .accessibilityLabel(showsFavoritesOnly
                    ? EagleLocalization.text(en: "Show all wallpapers", es: "Mostrar todos los fondos")
                    : EagleLocalization.text(en: "Show favorite wallpapers", es: "Mostrar fondos favoritos"))
                .accessibilityValue(showsFavoritesOnly
                    ? EagleLocalization.text(en: "Favorites only", es: "Solo favoritos")
                    : EagleLocalization.text(en: "All wallpapers", es: "Todos los fondos"))
            }
            if EagleWallpaperGalleryAccess.showsExperimentalInstallation {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        choosingKamuiInstallMethod = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(EagleLocalization.text(
                        en: "Record read-only PosterBoard diagnosis",
                        es: "Registrar diagnóstico de PosterBoard sin cambios"
                    ))
                    .disabled(gallery.installingID != nil)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        checkKamuiAccess()
                    } label: {
                        Image(systemName: "checkmark.shield")
                    }
                    .accessibilityLabel(EagleLocalization.text(
                        en: "Verify experimental wallpaper access",
                        es: "Verificar acceso experimental a Fondos"
                    ))
                    .disabled(kamuiInstallMethod == "unknown" || gallery.installingID != nil)
                }
            }
            if EagleWallpaperGalleryAccess.showsExperimentalInstallation,
               EaglePosterBoardAccesses.selected.latestInstalledDestination != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        if EaglePosterBoardExperimentPolicy.mutationPaused {
                            diagnoseKamuiAccess(method: kamuiInstallMethod)
                        } else {
                            restoreLatestKamuiWallpaper()
                        }
                    } label: {
                        Image(systemName: EaglePosterBoardExperimentPolicy.mutationPaused
                            ? "doc.text.magnifyingglass" : "arrow.uturn.backward.circle")
                    }
                    .accessibilityLabel(EagleLocalization.text(
                        en: EaglePosterBoardExperimentPolicy.mutationPaused
                            ? "Check wallpaper recovery status"
                            : "Restore last adapter test wallpaper",
                        es: EaglePosterBoardExperimentPolicy.mutationPaused
                            ? "Consultar el estado de recuperación del fondo"
                            : "Restaurar el último fondo de prueba del adaptador"
                    ))
                    .disabled(gallery.installingID != nil)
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
                engine: engine, method: kamuiInstallMethod
            )
        }
    }

    private func restoreLatestKamuiWallpaper() {
        let engine = EaglePosterBoardAccesses.selected
        guard let destination = engine.latestInstalledDestination else { return }
        Task {
            kamuiResult = await EaglePosterBoardDiagnosticService.live.restore(
                engine: engine, destination: destination, method: kamuiInstallMethod
            )
        }
    }

    @ViewBuilder
    private func showcase(_ items: [EagleWallpaper], favoriteIDs: Set<String>, hotID: String?) -> some View {
        let personal = items.filter(\.isPersonal)
        let eagle = items.filter { !$0.isPersonal }

        if !personal.isEmpty {
            section(EagleLocalization.text(en: "Personal collection", es: "Colección personal"), personal,
                    favoriteIDs: favoriteIDs, hotID: hotID)
        }
        if !eagle.isEmpty {
            section(EagleLocalization.text(en: "Eagle Gallery", es: "Galería Eagle"), eagle,
                    favoriteIDs: favoriteIDs, hotID: hotID)
        }
    }

    private func section(
        _ title: String, _ items: [EagleWallpaper], favoriteIDs: Set<String>, hotID: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.title3.weight(.bold))
                Spacer()
                Text("\(items.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .eagleBackdropText()
            .padding(.horizontal, 4)
            grid(items, favoriteIDs: favoriteIDs, hotID: hotID)
        }
    }

    private func grid(_ items: [EagleWallpaper], favoriteIDs: Set<String>, hotID: String?) -> some View {
        LazyVGrid(columns: columns, alignment: .center, spacing: 22) {
            ForEach(items) { wallpaper in
                let favorite = favoriteIDs.contains(wallpaper.id)
                VStack(spacing: 8) {
                    NavigationLink {
                        EagleWallpaperDetail(wallpaper: wallpaper)
                    } label: {
                        EaglePhoneFrame(wallpaper: wallpaper)
                    }
                    .buttonStyle(EaglePressableStyle())
                    .contextMenu {
                        Button {
                            toggleFavorite(wallpaper)
                        } label: {
                            Label(
                                favorite
                                    ? EagleLocalization.text(en: "Remove like", es: "Quitar me gusta")
                                    : EagleLocalization.text(en: "Like", es: "Me gusta"),
                                systemImage: favorite ? "heart.slash" : "heart"
                            )
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            if wallpaper.id == hotID {
                                EagleHotBadge()
                                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                            }
                            if newItems.isNew(.wallpaper, wallpaper.id) {
                                EagleNewBadge()
                            }
                        }
                        .padding(.top, 10)
                        .padding(.leading, 9)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        EagleLikeButton(kind: .wallpaper, id: wallpaper.id, isLiked: favorite) {
                            toggleFavorite(wallpaper)
                        }
                        .padding(2)
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hotID)

                    Text(wallpaper.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .eagleBackdropText()
                }
            }
        }
    }

    private func toggleFavorite(_ wallpaper: EagleWallpaper) {
        let favorite = EagleWallpaperFavorites.toggled(wallpaper.id, in: favoriteIDsJSON)
        favoriteIDsJSON = favorite.json
        EagleLikes.shared.setLiked(.wallpaper, wallpaper.id, liked: favorite.isFavorite)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var loadingView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                EagleRainbowSpinner(size: 22)
                Text(EagleLocalization.text(en: "Loading the wallpaper collection…", es: "Cargando la colección…"))
                    .font(.headline)
            }
            Text(EagleLocalization.text(
                en: "Looking for wallpapers and preparing their previews.",
                es: "Buscando fondos y preparando sus vistas previas."
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func errorView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                EagleLocalization.text(en: "Could not load the wallpaper collection", es: "No pudimos cargar la colección"),
                systemImage: "wifi.exclamationmark"
            )
                .font(.headline)
                .foregroundStyle(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(EagleLocalization.text(en: "Try again", es: "Intentar de nuevo")) {
                Task { await gallery.load(forceRefresh: true) }
            }
            .buttonStyle(.borderedProminent)
            // The contrasting colour on the black/white fill, grey while disabled.
            .eagleProminentLabel()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.14), lineWidth: 1)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: showsFavoritesOnly ? "heart.slash" : "sparkles.rectangle.stack")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.secondary)
            Text(emptyTitle)
                .font(.headline)
            Text(emptyMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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

private struct EagleWallpaperArtwork: View {
    let wallpaper: EagleWallpaper
    let contentMode: ContentMode
    var animated = false

    var body: some View {
        ZStack {
            // Thumbnails use the light still image; the animated preview (a few MB) only when the
            // wallpaper is open.
            EagleGalleryMediaPreview(
                url: animated ? wallpaper.previewURL : (wallpaper.stillPreviewURL ?? wallpaper.previewURL),
                animated: animated,
                contentMode: contentMode,
                showsRetry: false,
                // Thumbnails show only the spinner while loading: the caption crowded the narrow phone.
                compactPlaceholder: !animated
            )
            if let foregroundURL = wallpaper.foregroundPreviewURL {
                AsyncImage(url: foregroundURL) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: contentMode)
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// The previews are whole lock-screen captures (clock, island and all), so they are shown as a
/// complete iPhone at the screen's own proportions: never cropped, nothing laid over them.
private struct EaglePhoneFrame: View {
    let wallpaper: EagleWallpaper
    var animated = false

    var body: some View {
        EagleDeviceFrame {
            EagleWallpaperArtwork(wallpaper: wallpaper, contentMode: .fill, animated: animated)
        }
    }
}

private struct EagleWallpaperDetail: View {
    let wallpaper: EagleWallpaper

    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
    @AppStorage(EagleWallpaperFavorites.storageKey)
    private var favoriteIDsJSON = "[]"
    /// Observed so Add appears as soon as PosterBoard's UUID is saved.
    @AppStorage(EaglePosterBoardUUID.storageKey) private var savedPosterBoardUUID = ""
    @State private var isPreparingDownload = false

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
    @State private var shareImage: EagleWallpaperShareImage?

    private var isInstalling: Bool {
        gallery.installingID == wallpaper.id
    }

    private var isIncompatible: Bool {
        !wallpaper.isCompatibleWithCurrentIOS
    }

    private var isFavorite: Bool {
        EagleWallpaperFavorites.decode(favoriteIDsJSON).contains(wallpaper.id)
    }

    var body: some View {
        content
            // Opened: no longer news.
            .onAppear { EagleNewItems.shared.markSeen(.wallpaper, wallpaper.id) }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if wallpaper.previewURL != nil {
                    EaglePhoneFrame(wallpaper: wallpaper, animated: true)
                        .frame(maxWidth: 220)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }

                // Name on the left, the two secondary actions as small round buttons on the right.
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wallpaper.displayName)
                            .font(.title3.weight(.bold))
                            .lineLimit(1)
                        Text(wallpaper.contest.flatMap { $0.isEmpty ? nil : $0 } ?? wallpaper.authorLine)
                            .font(.footnote.weight(.medium))
                            .opacity(0.6)
                            .lineLimit(1)
                    }
                    .eagleBackdropText()

                    Spacer(minLength: 8)

                    EagleLikeButton(kind: .wallpaper, id: wallpaper.id, isLiked: isFavorite, onArtwork: false) {
                        toggleLike()
                    }

                    if let movie = wallpaper.motionPreviewURL {
                        NavigationLink {
                            EagleWallpaperVideoPreview(url: movie, title: wallpaper.displayName)
                        } label: {
                            EagleRoundAction(systemImage: "play.fill")
                        }
                        .buttonStyle(EaglePressableStyle(kind: .swatch))
                        .accessibilityLabel(EagleLocalization.text(en: "Watch video preview", es: "Ver video de muestra"))
                    }

                    Button {
                        Task { await downloadImageForSharing() }
                    } label: {
                        EagleRoundAction(systemImage: "arrow.down.to.line", busy: isPreparingDownload)
                    }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
                    .disabled(isPreparingDownload)
                    .accessibilityLabel(EagleLocalization.text(en: "Save or share image", es: "Guardar o compartir imagen"))
                }
                .padding(.horizontal, 4)

                if isIncompatible {
                    Label(
                        EagleLocalization.text(
                            en: "Requires iOS \(wallpaper.minimumIOSMajor)",
                            es: "Requiere iOS \(wallpaper.minimumIOSMajor)"
                        ),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                if isPosterBoardExperiment {
                    Label(
                        experimentalRouteNotice,
                        systemImage: experimentalRouteStatus == .canCheckAccess
                            ? "checkmark.shield" : "exclamationmark.triangle"
                    )
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        // "Add to Wallpapers" stays fixed at the bottom; Prepare takes its place until Eagle is ready.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EagleApplyBar(ready: canInstall || isPosterBoardExperiment) {
                Button {
                    Task { await gallery.install(wallpaper) }
                } label: {
                    HStack {
                        if isInstalling {
                            EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text(isInstalling
                            ? EagleLocalization.text(en: "Downloading and installing…", es: "Descargando e instalando…")
                            : EagleLocalization.text(en: "Add to Wallpapers", es: "Agregar a Fondos"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: isInstalling))
                .disabled(!canInstall || gallery.installingID != nil || isIncompatible)
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: gallery.resultMessage) { value in
            guard let value else { return }
            let installed = gallery.didInstall
            EagleNotifications.shared.show(title: EagleLocalization.text(en: "Wallpapers", es: "Fondos"),
                message: value, kind: installed ? .success : .error,
                actionTitle: installed ? EagleLocalization.text(en: "Open Wallpapers", es: "Abrir Fondos") : nil,
                action: installed ? { gallery.openWallpaperPicker() } : nil)
            gallery.clearResult()
        }
        .sheet(item: $shareImage) { item in
            EagleWallpaperShareSheet(url: item.url)
        }
    }

    private func toggleLike() {
        let favorite = EagleWallpaperFavorites.toggled(wallpaper.id, in: favoriteIDsJSON)
        favoriteIDsJSON = favorite.json
        EagleLikes.shared.setLiked(.wallpaper, wallpaper.id, liked: favorite.isFavorite)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

/// A secondary action as a small round button.
private struct EagleRoundAction: View {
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
