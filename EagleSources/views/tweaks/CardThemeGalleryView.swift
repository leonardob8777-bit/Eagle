import SwiftUI

/// Presentation only. CardView remains the single owner of Wallet writes,
/// first-copy backups, cache invalidation and restoration.
struct CardThemeGalleryView: View {
    let currentImage: UIImage?
    let activeThemeID: String?
    let hasOriginalBackup: Bool
    let hasSelectedCard: Bool
    let selectedCardApplyReady: Bool
    let selectedCardApplyChecking: Bool
    var initialThemeID: String? = nil
    let onApply: (EagleWalletTheme) -> Void
    let onCheckSelectedCard: () -> Void
    let onRestoreOriginal: () -> Void

    /// Read-only: the gallery only decides whether to offer Apply or Prepare.
    @ObservedObject private var access = EagleWalletCardAccess.live
    @ObservedObject private var hotd0gState = EagleHotd0gAccessState.shared
    /// Themes come from Eagle-Gallery; the hearts count publicly like Eagle's other galleries.
    @ObservedObject private var store = EagleCardThemeStore.shared
    @ObservedObject private var likes = EagleLikes.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedThemeID: String?
    @State private var showPrepare = false
    @State private var preparingRestore = false
    @State private var category: String?
    @State private var favoritesOnly = false
    @State private var favoriteIDs: Set<String> = []

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var selectedTheme: EagleWalletTheme? {
        EagleWalletTheme.catalog.first { $0.id == selectedThemeID }
    }

    /// Categories in catalog order, each once: (key, title).
    private var visibleCategories: [(key: String, title: String)] {
        var seen: Set<String> = []
        return EagleWalletTheme.visible.compactMap { theme in
            seen.insert(theme.categoryKey).inserted ? (theme.categoryKey, theme.categoryTitle) : nil
        }
    }

    /// Most liked first, like Eagle's other galleries.
    private var sortedThemes: [EagleWalletTheme] {
        likes.sortedByLikes(EagleWalletTheme.visible, .card, id: \.id)
    }

    private var visibleThemes: [EagleWalletTheme] {
        sortedThemes.filter { theme in
            (category == nil || theme.categoryKey == category) &&
            (!favoritesOnly || favoriteIDs.contains(theme.id))
        }
    }

    private var hottestID: String? {
        likes.hottest(.card, among: EagleWalletTheme.visible.map(\.id))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    preview

                    if showPrepare && !access.canMutate && !preparingRestore {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(access.providerIdentifier == "darksword"
                                 ? EagleLocalization.text(
                                    en: "Eagle needs to prepare this iPhone before it can change a Wallet card. Your theme stays selected.",
                                    es: "Eagle necesita preparar este iPhone antes de cambiar una tarjeta de Wallet. Tu tema sigue seleccionado."
                                 ) : EagleLocalization.text(
                                    en: "Configure file access in Compatibility, then return to Card. Eagle must verify your exact Wallet card before applying a design.",
                                    es: "Configura el acceso a archivos en Compatibilidad y vuelve a Card. Eagle debe verificar tu tarjeta de Wallet antes de aplicar un diseño."
                                 ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            if access.providerIdentifier == "darksword" {
                                EagleAccessView(compact: true)
                            }
                        }
                        .id("prepare")
                    }

                    HStack {
                        Text(EagleLocalization.text(en: "Card themes", es: "Temas de tarjeta"))
                            .font(.title3.bold())
                        Spacer()
                        Button {
                            favoritesOnly.toggle()
                        } label: {
                            Label(EagleLocalization.text(en: "Favorites", es: "Favoritos"),
                                  systemImage: favoritesOnly ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(favoritesOnly ? .pink : .secondary)
                    }
                    // Follows the backdrop, so it stays readable when scrolled onto the light top.
                    .eagleBackdropText()

                    if visibleCategories.count > 1 {
                        categoryPicker
                    }

                    if EagleWalletTheme.visible.isEmpty {
                        CardThemeLoadingState(isLoading: store.isLoading || !store.lastLoadFailed) {
                            Task { await store.refresh(force: true) }
                        }
                    } else if visibleThemes.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "heart")
                                .font(.system(size: 30))
                                .foregroundStyle(.secondary)
                            Text(EagleLocalization.text(en: "No favorite themes yet", es: "Aún no hay temas favoritos"))
                                .font(.headline)
                            Text(EagleLocalization.text(
                                en: "Tap a heart on a theme to save it here.",
                                es: "Toca el corazón de un tema para guardarlo aquí."
                            ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(visibleThemes) { theme in
                                themeTile(theme)
                            }
                        }
                    }

                    if hasOriginalBackup {
                        Button(role: .destructive) {
                            if access.canMutate {
                                dismiss()
                                onRestoreOriginal()
                            } else {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
                                    preparingRestore = true
                                    showPrepare = true
                                }
                            }
                        } label: {
                            Label(access.canMutate
                                  ? EagleLocalization.text(en: "Restore saved card design", es: "Restaurar diseño guardado de la tarjeta")
                                  : EagleLocalization.text(en: "Prepare to restore saved card design", es: "Prepara para restaurar el diseño guardado de la tarjeta"),
                                  systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 8)
                        if showPrepare && preparingRestore && !access.canMutate {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(EagleLocalization.text(
                                    en: "Eagle needs Prepare before it can restore this Wallet card.",
                                    es: "Eagle necesita Prepare antes de restaurar esta tarjeta de Wallet."
                                ))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                EagleAccessView(compact: true)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .eagleScreenBackdrop()
            .navigationTitle(EagleLocalization.text(en: "Card Theme Gallery", es: "Galería de tarjetas"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(EagleLocalization.text(en: "Done", es: "Listo")) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // While the Prepare panel is on screen it carries its own button.
                if let selectedTheme, access.canMutate || !showPrepare {
                    Button {
                        if access.canMutate {
                            if hasSelectedCard && !selectedCardApplyReady {
                                onCheckSelectedCard()
                            } else {
                                dismiss()
                                onApply(selectedTheme)
                            }
                        } else {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
                                preparingRestore = false
                                showPrepare = true
                            }
                        }
                    } label: {
                        Text(access.canMutate
                             ? hasSelectedCard
                                ? selectedCardApplyReady
                                    ? EagleLocalization.text(en: "Apply design", es: "Aplicar diseño")
                                    : selectedCardApplyChecking
                                        ? EagleLocalization.text(en: "Checking card access…", es: "Comprobando acceso a la tarjeta…")
                                        : EagleLocalization.text(en: "Check card access", es: "Comprobar acceso a la tarjeta")
                                : EagleLocalization.text(en: "Choose card", es: "Elegir tarjeta")
                             : access.providerIdentifier == "darksword"
                                ? EagleLocalization.text(en: "Prepare iPhone", es: "Preparar iPhone")
                                : EagleLocalization.text(en: "Set up file access", es: "Configurar acceso a archivos"))
                            .frame(maxWidth: .infinity)
                    }
                    // Eagle's own Apply look: the system prominent style takes the app's
                    // white accent and left white text on a white button.
                    .buttonStyle(EagleApplyButtonStyle())
                    .disabled(access.canMutate && hasSelectedCard && selectedCardApplyChecking)
                    .padding(.horizontal, 20)
                    .padding(.top, 40)
                    .padding(.bottom, 10)
                    // Fades into the screen instead of a grey band.
                    .background {
                        LinearGradient(
                            stops: [
                                .init(color: Color(uiColor: .systemBackground).opacity(0), location: 0),
                                .init(color: Color(uiColor: .systemBackground).opacity(0.55), location: 0.14),
                                .init(color: Color(uiColor: .systemBackground).opacity(0.92), location: 0.26),
                                .init(color: Color(uiColor: .systemBackground), location: 0.34)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .ignoresSafeArea(edges: .bottom)
                    }
                }
            }
            .task {
                await store.refresh()
                await likes.refresh(.card, favorites: EagleWalletThemeSelection().favorites())
            }
            .onAppear {
                access.refreshProbeIfNeeded()
                favoriteIDs = EagleWalletThemeSelection().favorites()
                if selectedThemeID == nil, let initialThemeID, EagleWalletTheme.contains(initialThemeID) {
                    selectedThemeID = initialThemeID
                    // Opened by tapping a theme without Prepare: ask for it right away.
                    showPrepare = !access.canMutate
                }
            }
            .onChange(of: hotd0gState.generation) { _ in
                access.refreshProbeIfNeeded()
                showPrepare = !access.canMutate
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedTheme?.title ?? EagleLocalization.text(en: "Current design", es: "Diseño actual"))
                        .font(.headline)
                    Text(selectedTheme?.categoryTitle ?? EagleLocalization.text(
                        en: "Your Wallet card", es: "Tu tarjeta de Wallet"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let selectedTheme, selectedTheme.id == activeThemeID {
                    Label(EagleLocalization.text(en: "Active", es: "Activo"), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            EagleCardArtPreview(image: selectedTheme.map { EagleWalletThemeArtwork.display(for: $0) } ?? currentImage)
                .animation(.easeInOut(duration: 0.25), value: selectedThemeID)

            if selectedTheme != nil {
                Button(EagleLocalization.text(en: "View current design", es: "Ver diseño actual")) {
                    selectedThemeID = nil
                }
                .font(.subheadline)
            } else {
                Text(EagleLocalization.text(
                    en: "Select a theme below to preview it before applying.",
                    es: "Selecciona un tema para verlo antes de aplicarlo."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        // The same hairline edge as Eagle's header cards, so it reads over the light top and the dark.
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryButton(nil, title: EagleLocalization.text(en: "All", es: "Todos"))
                ForEach(visibleCategories, id: \.key) { option in
                    categoryButton(option.key, title: option.title)
                }
            }
        }
    }

    private func categoryButton(_ option: String?, title: String) -> some View {
        Button(title) { category = option }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(category == option ? .primary : .secondary)
            .controlSize(.small)
    }

    private func themeTile(_ theme: EagleWalletTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Button {
                    selectedThemeID = theme.id
                } label: {
                    Image(uiImage: EagleWalletThemeArtwork.thumbnail(for: theme))
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1.586, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            // A hairline edge on every card; the chosen one gets a ring just outside
                            // it in Eagle's black and white, so its artwork stays whole.
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(Color.primary, lineWidth: 2)
                                .padding(-5)
                                .opacity(selectedThemeID == theme.id ? 1 : 0)
                                .allowsHitTesting(false)
                        }
                        .animation(.easeOut(duration: 0.2), value: selectedThemeID)
                }
                .buttonStyle(EaglePressableStyle(kind: .card))
                .accessibilityLabel(theme.title)

                EagleLikeButton(kind: .card, id: theme.id, isLiked: favoriteIDs.contains(theme.id)) {
                    favoriteIDs = CardThemeFavorites.toggle(theme.id)
                }
            }
            .overlay(alignment: .topLeading) {
                if theme.id == hottestID {
                    EagleHotBadge()
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 4) {
                Text(theme.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if theme.id == activeThemeID {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel(EagleLocalization.text(en: "Active", es: "Activo"))
                }
            }
            .eagleBackdropText()
            Text(theme.categoryTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .eagleBackdropText()
        }
    }
}


/// A Wallet card picture with Eagle's slow specular sheen, hairline edge and
/// shadow. Shared by Card's own card rows, the theme strip and the gallery.
/// Presentation only.
struct EagleCardArtPreview: View {
    let image: UIImage?
    var cornerRadius: CGFloat = 18
    /// The showcase lights the card from behind in its own colours instead of the dark shadow.
    var castsShadow = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // A blank card: opaque and drawn as one layer, so the shadow below stays behind it
                // instead of showing through as grey steps and a halo round the glyph.
                ZStack {
                    Color(uiColor: .tertiarySystemGroupedBackground)
                    Image(systemName: "creditcard")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                }
                .compositingGroup()
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1.586, contentMode: .fit)
        .overlay { sheen }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(castsShadow ? 0.35 : 0), radius: 18, y: 10)
    }

    // A light band crosses the card and "breathes", like light on a physical card.
    @ViewBuilder private var sheen: some View {
        if image != nil {
            EagleAmbientTimeline(paused: reduceMotion) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let sweep = 6.5
                let breath = 5.0
                let phase = (t.truncatingRemainder(dividingBy: sweep)) / sweep
                let p = phase * 1.4 - 0.2
                let lo = min(max(p - 0.16, 0), 1)
                let mid = min(max(p, 0), 1)
                let hi = min(max(p + 0.16, 0), 1)
                let breathPhase = (t.truncatingRemainder(dividingBy: breath)) / breath
                let breathe = 0.5 + 0.5 * sin(breathPhase * 2 * .pi)
                let peak = reduceMotion ? 0.0 : (0.07 + 0.06 * breathe)
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: lo),
                        .init(color: .white.opacity(peak), location: mid),
                        .init(color: .clear, location: hi)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
            }
        }
    }
}

/// Theme carousel at the top of Card: one full-width card per page. Visible
/// with or without Prepare; tapping only opens the gallery, it never writes.
struct CardThemeShowcase: View {
    let activeThemeIDs: Set<String>
    let onSelect: (EagleWalletTheme) -> Void
    let onSeeAll: () -> Void

    @ObservedObject private var store = EagleCardThemeStore.shared
    @ObservedObject private var likes = EagleLikes.shared
    @State private var selection = ""
    @State private var favoriteIDs: Set<String> = []

    /// Most liked first, from Eagle-Gallery.
    private var themes: [EagleWalletTheme] {
        likes.sortedByLikes(EagleWalletTheme.visible, .card, id: \.id)
    }
    private var current: EagleWalletTheme? { themes.first { $0.id == selection } ?? themes.first }
    private var hottestID: String? { likes.hottest(.card, among: themes.map(\.id)) }

    /// A paged view clips to its own bounds, so the card's shadow (radius 18, 10 down)
    /// needs the whole blur inside each page or it ends in a hard, straight line.
    /// Measured with ImageRenderer: the blur reaches 25 pt above, 45 below, 35 at the sides.
    private let sideRoom: CGFloat = 40
    private let shadowTop: CGFloat = 30
    private let shadowBottom: CGFloat = 50
    /// Space the strip actually takes above and below the card in the layout. The
    /// rest of the shadow room overlaps the header and info row, drawn underneath them.
    private let topRoom: CGFloat = 10
    private let bottomRoom: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(EagleLocalization.text(en: "Card themes", es: "Temas de tarjeta"))
                    .font(.title3.bold())
                Spacer()
                Button(EagleLocalization.text(en: "See all", es: "Ver todos"), action: onSeeAll)
                    .font(.subheadline.weight(.semibold))
            }
            .eagleBackdropText()
            .zIndex(1)

            Color.clear
                .aspectRatio(1.586, contentMode: .fit)
                .padding(.top, topRoom)
                .padding(.bottom, bottomRoom)
                .overlay {
                    if themes.isEmpty {
                        CardThemeLoadingState(isLoading: store.isLoading || !store.lastLoadFailed) {
                            Task { await store.refresh(force: true) }
                        }
                        .padding(.top, topRoom)
                        .padding(.bottom, bottomRoom)
                    } else {
                    TabView(selection: $selection) {
                        ForEach(themes) { theme in
                            let art = EagleWalletThemeArtwork.display(for: theme)
                            Button { onSelect(theme) } label: {
                                EagleCardArtPreview(image: art, castsShadow: false)
                                    .overlay(alignment: .topLeading) {
                                        if theme.id == hottestID {
                                            EagleHotBadge().padding(12)
                                        }
                                    }
                            }
                            .buttonStyle(ShowcaseCardStyle())
                            // The card's own colours spill softly onto the backdrop, like the
                            // islands in Island Gallery. Kept inside the page's shadow room.
                            .background { CardShowcaseAmbientGlow(image: art) }
                            .padding(.top, shadowTop)
                            .padding(.bottom, shadowBottom)
                            .padding(.horizontal, sideRoom)
                            .tag(theme.id)
                            .accessibilityLabel(theme.title)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    // The pager reaches past its layout box by the shadow's room on
                    // every side, so the card itself still lines up with everything else.
                    .padding(.horizontal, -sideRoom)
                    .padding(.top, topRoom - shadowTop)
                    .padding(.bottom, bottomRoom - shadowBottom)
                    }
                }

            if let current {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(current.title)
                                .font(.headline)
                            if activeThemeIDs.contains(current.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityLabel(EagleLocalization.text(en: "Active", es: "Activo"))
                            }
                        }
                        Text(current.categoryTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if themes.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(themes) { theme in
                                Capsule()
                                    .fill(Color.primary.opacity(theme.id == current.id ? 0.9 : 0.25))
                                    .frame(width: theme.id == current.id ? 18 : 6, height: 6)
                            }
                        }
                        .animation(.easeOut(duration: 0.25), value: selection)
                        .accessibilityHidden(true)
                    }
                    EagleLikeButton(kind: .card, id: current.id, isLiked: favoriteIDs.contains(current.id),
                                    onArtwork: false) {
                        favoriteIDs = CardThemeFavorites.toggle(current.id)
                    }
                }
                .padding(.horizontal, 4)
                .eagleBackdropText()
                .zIndex(1)
            }
        }
        .task {
            await store.refresh()
            await likes.refresh(.card, favorites: EagleWalletThemeSelection().favorites())
        }
        .onAppear { favoriteIDs = EagleWalletThemeSelection().favorites() }
        // The gallery sheet may change favorites while this strip stays on screen.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let latest = EagleWalletThemeSelection().favorites()
            if latest != favoriteIDs { favoriteIDs = latest }
        }
    }

    private struct ShowcaseCardStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
        }
    }
}

/// The heart on a card theme: a local favorite, also counted publicly (EagleLikes, kind "card").
@MainActor
enum CardThemeFavorites {
    /// Flips the favorite and returns the new set.
    static func toggle(_ id: String) -> Set<String> {
        let selection = EagleWalletThemeSelection()
        let liked = !selection.favorites().contains(id)
        selection.setFavorite(liked, themeID: id)
        EagleLikes.shared.setLiked(.card, id, liked: liked)
        return selection.favorites()
    }
}

/// Shown while the first download of card themes runs, or when it failed with nothing cached.
struct CardThemeLoadingState: View {
    let isLoading: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if isLoading {
                EagleMarkSpinner(size: 30, color: .secondary)
                Text(EagleLocalization.text(en: "Loading…", es: "Cargando…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(EagleLocalization.text(en: "The online collection could not be loaded.",
                                            es: "No se pudo cargar la colección en línea."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(EagleLocalization.text(en: "Try again", es: "Reintentar"), action: onRetry)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 160)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A soft light in the card's own colours behind the showcase card: a smaller, blurred copy of its
/// artwork, a little lower, so the colours glow out around the edges. It stays within the room each
/// page leaves for the card's shadow (40 pt at the sides, 30 above, 50 below), so the pager never
/// cuts it in a straight line. Appearance only.
private struct CardShowcaseAmbientGlow: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(0.94)
            .offset(y: 14)
            .blur(radius: 20)
            .opacity(0.85)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
