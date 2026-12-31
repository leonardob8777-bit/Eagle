import SwiftUI

/// The Card screen: the themes, one at a time and large, one over another like the cards in Wallet. It looks the
/// same whether one is applied or not, and never shows the person's own cards: CardView asks which one when a
/// theme is applied, and remains the single owner of Wallet writes, first-copy backups, cache invalidation and
/// restoration. Presentation only.
struct CardThemeGalleryView: View {
    /// Not drawn: only for who listens to the screen instead of looking at it.
    let activeThemeIDs: Set<String>
    /// While Eagle looks for the cards or checks the one that was chosen.
    let isCheckingCard: Bool
    let onApply: (EagleWalletTheme) -> Void
    /// CardSkin's own site, for whoever wants one of its cards.
    let onCardSkin: () -> Void

    /// Read-only: the gallery only decides whether to offer Apply or Prepare.
    @ObservedObject private var access = EagleWalletCardAccess.live
    /// Themes come from Eagle-Gallery; the hearts count publicly like Eagle's other galleries.
    @ObservedObject private var store = EagleCardThemeStore.shared
    @ObservedObject private var likes = EagleLikes.shared
    @State private var browsing = EagleWallpaperBrowsing()
    @State private var favoriteIDs: Set<String> = []
    @State private var showsAccessHelp = false
    @FocusState private var typing: Bool

    /// Most liked first, like Eagle's other galleries.
    private var themes: [EagleWalletTheme] {
        let name = browsing.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return likes.sortedByLikes(EagleWalletTheme.visible, .card, id: \.id).filter { theme in
            (!browsing.favoritesOnly || favoriteIDs.contains(theme.id)) && (name.isEmpty
                || theme.title.localizedStandardContains(name) || theme.categoryTitle.localizedStandardContains(name))
        }
    }

    var body: some View {
        // It opens on the most liked, and waits a moment for its order the first time of all.
        let themes = likes.isSettled(.card) ? themes : []
        let theme = themes.first { $0.id == browsing.chosenID } ?? themes.first
        EagleWallpaperLayout(typing: typing, fitted: EagleCardStage.height) {
            if let theme {
                deck(of: themes, chosen: theme)
            } else {
                notice
            }
        } name: {
            if let theme { name(of: theme, in: themes) }
        } options: {
            EagleWallpaperOptions(
                mode: .constant(.explore), browsing: $browsing, shownID: theme?.id,
                prompt: EagleLocalization.text(en: "Search themes", es: "Buscar temas"),
                accessibilityPrefix: "card", creates: false,
                searches: browsing.searching || EagleWalletTheme.visible.count > 8,
                elsewhere: ("CardSkin", onCardSkin), typing: $typing
            )
        } bar: {
            bar(for: theme)
        }
        .modifier(EagleGalleryOrder(kind: .card, hasThemes: !store.themes.isEmpty))
        .task { await store.refresh() }
        .task { await likes.refresh(.card, favorites: EagleWalletThemeSelection().favorites()) }
        .task(id: theme?.id) {
            // Seen, not just passed on the way to another one: from here on only a person changes it.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let theme else { return }
            browsing.chosenID = theme.id
        }
        .onAppear { favoriteIDs = EagleWalletThemeSelection().favorites() }
        // A favorite of a theme that had not been downloaded yet.
        .onChange(of: store.themes) { _ in favoriteIDs = EagleWalletThemeSelection().favorites() }
    }

    // MARK: - Themes

    private func deck(of themes: [EagleWalletTheme], chosen: EagleWalletTheme) -> some View {
        EaglePhoneCarousel(
            kind: .card, items: themes, chosen: chosen, choose: { browsing.chosenID = $0.id }, open: apply
        ) { theme in
            EagleCardFace(ready: store.readyFace(for: theme.id)) { await store.face(for: theme.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chosen.title)
        .accessibilityValue(activeThemeIDs.contains(chosen.id) ? EagleLocalization.text(en: "Active", es: "Activo") : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { apply(chosen) }
        .accessibilityAdjustableAction { direction in
            let index = (themes.firstIndex { $0.id == chosen.id } ?? 0) + (direction == .increment ? 1 : -1)
            if themes.indices.contains(index) { browsing.chosenID = themes[index].id }
        }
        .accessibilityIdentifier("card-deck")
    }

    /// A tap on the theme does the same as the button, which until then says what is missing.
    private func apply(_ theme: EagleWalletTheme) {
        guard !isCheckingCard else { return }
        if access.canMutate {
            onApply(theme)
        } else {
            showsAccessHelp = true
        }
    }

    private func name(of theme: EagleWalletTheme, in themes: [EagleWalletTheme]) -> some View {
        // Of the whole collection: finding one by its name does not make it the most liked.
        let isHot = theme.id == likes.hottest(.card, among: EagleWalletTheme.visible.map(\.id))
        return EagleCardName(theme: theme, isHot: isHot) {
            EagleLikeButton(kind: .card, id: theme.id, isLiked: favoriteIDs.contains(theme.id), onArtwork: false) {
                // Taken out of Saves, the one beside it comes to the middle, not the first of all.
                if browsing.favoritesOnly, let place = themes.firstIndex(where: { $0.id == theme.id }) {
                    browsing.chosenID = (themes.dropFirst(place + 1).first ?? themes.prefix(place).last)?.id
                }
                favoriteIDs = CardThemeFavorites.toggle(theme.id)
            }
        }
    }

    /// Why there is no theme to show, in the place where it would be.
    @ViewBuilder
    private var notice: some View {
        if store.themes.isEmpty || !likes.isSettled(.card) {
            if store.isLoading || !store.lastLoadFailed {
                EagleGalleryNotice(message: EagleLocalization.text(en: "Loading…", es: "Cargando…"), busy: true)
            } else {
                EagleGalleryNotice(
                    message: EagleLocalization.text(
                        en: "The online collection could not be loaded.", es: "No se pudo cargar la colección en línea."
                    ),
                    actionTitle: EagleLocalization.text(en: "Try again", es: "Reintentar")
                ) { Task { await store.refresh(force: true) } }
            }
        } else if browsing.search.isEmpty {
            EagleGalleryNotice(message: """
            \(EagleLocalization.text(en: "No favorite themes yet", es: "Aún no hay temas favoritos"))
            \(EagleLocalization.text(
                en: "Tap a heart on a theme to save it here.", es: "Toca el corazón de un tema para guardarlo aquí."
            ))
            """)
        } else {
            EagleGalleryNotice(message: EagleLocalization.text(en: "No results", es: "Sin resultados"))
        }
    }

    // MARK: - The main button

    /// Prepare takes its place until Eagle is ready. Where Eagle cannot prepare the iPhone by itself, it says
    /// what to do instead.
    private func bar(for theme: EagleWalletTheme?) -> some View {
        EagleApplyBar(ready: access.canMutate || access.providerIdentifier != "darksword") {
            if access.canMutate {
                Button {
                    if let theme { onApply(theme) }
                } label: {
                    Text(isCheckingCard
                        ? EagleLocalization.text(en: "Checking card access…", es: "Comprobando acceso a la tarjeta…")
                        : EagleLocalization.text(en: "Apply design", es: "Aplicar diseño"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: isCheckingCard))
                .disabled(theme == nil || isCheckingCard)
            } else {
                if showsAccessHelp {
                    Text(EagleLocalization.text(
                        en: "Configure file access in Compatibility, then return to Card. Eagle must verify your exact Wallet card before applying a design.",
                        es: "Configura el acceso a archivos en Compatibilidad y vuelve a Card. Eagle debe verificar tu tarjeta de Wallet antes de aplicar un diseño."
                    ))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .eagleActionBarCard()
                }
                Button {
                    showsAccessHelp.toggle()
                } label: {
                    Text(showsAccessHelp
                        ? EagleLocalization.text(en: "Close", es: "Cerrar")
                        : EagleLocalization.text(en: "Set up file access", es: "Configurar acceso a archivos"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle())
            }
        }
    }
}

/// The picture of a card theme, still: nothing crosses it.
private struct EagleCardFace: View {
    /// Nil until it has been read.
    let ready: UIImage?
    let load: () async -> UIImage?
    @State private var loaded: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { proxy in
            let outline = RoundedRectangle(cornerRadius: proxy.size.width * EagleCardStage.corner, style: .continuous)
            ZStack {
                if let image = ready ?? loaded {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    // A blank card.
                    Color(uiColor: .secondarySystemGroupedBackground)
                    if !failed { EagleRainbowSpinner(size: 18) }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(outline)
            .overlay { outline.strokeBorder(.white.opacity(0.14), lineWidth: 1) }
            .contentShape(outline)
        }
        .task(id: ready) {
            // Kept here too: the store lets go of the ones it has not shown for a while.
            if let ready {
                loaded = ready
            } else {
                loaded = await load()
                failed = loaded == nil
            }
        }
    }
}

/// The theme in the middle: its name, what kind it is and its heart.
private struct EagleCardName<Heart: View>: View {
    let theme: EagleWalletTheme
    let isHot: Bool
    @ViewBuilder let heart: Heart
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isExclusive = EagleExclusive.includes(theme.id)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 7) {
                    Text(theme.title)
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
                EagleExclusiveRow(exclusive: isExclusive) {
                    if !isExclusive {
                        Text(theme.categoryTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            heart.fixedSize()
        }
        .padding(.leading, 4)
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
