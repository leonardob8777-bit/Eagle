import SwiftUI

struct EagleHomeView: View {
    let passcodeAccess: EaglePasscodeScreenAccess
    /// NEW on Wallpapers and Passcode only while their galleries hold something really new.
    @ObservedObject private var newItems = EagleNewItems.shared
    /// NEW on each option this version of Eagle changed, until it is opened.
    @ObservedObject private var releaseNews = EagleReleaseNews.shared
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    @AppStorage("eagle.home.homeLabelColor.beta10Seen")
    private var hasSeenHomeLabelColorBeta10 = false
    @AppStorage("eagle.home.islandGallery.galleryStabilitySeen")
    private var hasSeenIslandGallery = false
    @AppStorage("eagle.home.dockGallery.galleryStabilitySeen")
    private var hasSeenDockGallery = false
    @AppStorage("eagle.home.hideSurfaces.galleryStabilitySeen")
    private var hasSeenHideSurfaces = false
    @State private var toolSearchQuery = ""
    @FocusState private var isToolSearchFocused: Bool
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @State private var pendingDowngrade: EagleReleaseChannel?
    @State private var showingSettings = false
    @State private var showingLaboratory = false
    private static var catalogsRead = false

    var body: some View {
        let query = EagleHomeToolRoute.normalizedQuery(toolSearchQuery)
        let results = EagleHomeToolRoute.search(
            query,
            includesAdvancedSettings: EagleFeaturePolicy.allows(.advancedSystemTools, channel: currentChannel)
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                        .eagleArrival(0)
                    EagleChannelBar(selected: currentChannel, select: selectChannel)
                        .eagleArrival(1)
                    if EagleFeaturePolicy.allows(.advancedSystemTools, channel: currentChannel) {
                        laboratoryTools
                            .eagleArrival(2)
                    }

                    if query.isEmpty {
                        VStack(alignment: .leading, spacing: 20) {
                            NavigationLink(destination: auraStudioDestination) {
                                EagleHomeAuraCard(
                                    title: "Aura Studio",
                                    subtitle: EagleLocalization.text(
                                        en: "Dynamic Island neon, rainbow, and glow.",
                                        es: "Neón, arcoíris y brillo para Dynamic Island."
                                    ),
                                    covered: showingSettings || showingLaboratory
                                )
                            }
                            .buttonStyle(EaglePressableStyle())
                            .eagleScrollDepth()

                            VStack(alignment: .leading, spacing: 10) {
                                VStack(spacing: 0) {
                                    NavigationLink(destination: islandGalleryDestination.onceItIsIn { releaseNews.markSeen(.islandGallery) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Island Gallery", es: "Galería Island"),
                                            subtitle: EagleLocalization.text(
                                                en: "Photo styles with intense halos",
                                                es: "Estilos fotográficos con halos intensos"
                                            ),
                                            icon: .islandGallery,
                                            accent: Color(red: 0.69, green: 0.32, blue: 0.87),
                                            badge: newBadge(.islandGallery)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: dockGalleryDestination.onceItIsIn { releaseNews.markSeen(.dockGallery) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"),
                                            subtitle: EagleLocalization.text(
                                                en: "Artwork behind your Dock apps",
                                                es: "Arte detrás de las apps del Dock"
                                            ),
                                            icon: .dockGallery,
                                            accent: Color(red: 1.00, green: 0.18, blue: 0.62),
                                            badge: newBadge(.dockGallery)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    lockedToolRow(for: .battery)

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: hideSurfacesDestination) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Hide Island & Dock Background", es: "Ocultar isla y fondo del Dock"),
                                            subtitle: EagleLocalization.text(en: "System visibility", es: "Visibilidad del sistema"),
                                            icon: .hideSurfaces,
                                            accent: .indigo,
                                            badge: newBadge(.hideSurfaces)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: AnimatedWallpapersView().onceItIsIn { releaseNews.markSeen(.wallpapers) }) {
                                    EagleHomeToolRow(
                                        title: EagleLocalization.text(en: "Wallpapers", es: "Fondos"),
                                        subtitle: EagleLocalization.text(en: "Explore or create", es: "Explora o crea"),
                                        icon: .wallpapers,
                                        accent: Color(red: 0.34, green: 0.31, blue: 0.88),
                                        badge: newBadge(.wallpapers)
                                    )
                                }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: PasscodeView(access: passcodeAccess).onceItIsIn { releaseNews.markSeen(.passcode) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Passcode", es: "Código"),
                                            subtitle: EagleLocalization.text(en: "Unlock key styles", es: "Números de desbloqueo"),
                                            icon: .passcode,
                                            accent: Color(red: 0.56, green: 0.28, blue: 0.72),
                                            badge: newBadge(.passcode)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: CardView().onceItIsIn { releaseNews.markSeen(.cards) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Cards", es: "Tarjetas"),
                                            subtitle: EagleLocalization.text(en: "Wallet design", es: "Diseño de Wallet"),
                                            icon: .cards,
                                            accent: Color(red: 0.08, green: 0.48, blue: 0.52),
                                            badge: newBadge(.cards)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: DockCustomizerView().onceItIsIn { releaseNews.markSeen(.dock) }) {
                                        EagleHomeToolRow(
                                            title: "Dock",
                                            subtitle: EagleLocalization.text(en: "4–6 icons · experimental 7–50", es: "4–6 iconos · 7–50 en pruebas"),
                                            icon: .dock,
                                            accent: Color(red: 0.12, green: 0.46, blue: 0.86),
                                            badge: newBadge(.dock)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: homeLabelColorDestination.onceItIsIn { releaseNews.markSeen(.homeLabelColor) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "App Name Color", es: "Color de nombres"),
                                            subtitle: EagleLocalization.text(
                                                en: "Solid Home Screen text colors · Advanced",
                                                es: "Colores sólidos para los textos de Inicio · Avanzado"
                                            ),
                                            icon: .nameColor,
                                            accent: Color(red: 0.36, green: 0.30, blue: 0.88),
                                            badge: newBadge(.homeLabelColor)
                                        )
                                    }

                                }
                                .buttonStyle(EaglePressableStyle(kind: .row))
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
                                }
                            }
                            // No title on screen; VoiceOver still says what the group is.
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(EagleLocalization.text(en: "Customize one part", es: "Personalizar una parte"))
                        }
                        .eagleArrival(3)
                    } else {
                        toolSearchResults(results)
                            // Results slide in and out as the query changes instead of jumping.
                            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: results)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 36)
                // Starting or clearing a search crossfades between the tools and the results.
                .animation(.easeInOut(duration: 0.22), value: query.isEmpty)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EagleBackdrop().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .eagleRootNavigationBar()
            .eagleStatusBarVeil()
            // The two catalogs are read once at launch, so NEW shows here before the galleries open.
            .task {
                EagleGalleryWarmUp.start()
                // Coming back to Home runs this again, while the screen that is left slides away.
                guard !Self.catalogsRead else { return }
                Self.catalogsRead = true
                // Leaving Home does not cut them off.
                Task {
                    await EagleWallpaperGalleryStore.shared.load()
                    await EaglePasscodeGalleryStore.shared.loadThemes()
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showingLaboratory) {
                LaboratoryToolsView()
            }
            .alert(
                EagleLocalization.text(en: "You'll lose features", es: "Perderás funciones"),
                isPresented: Binding(
                    get: { pendingDowngrade != nil },
                    set: { if !$0 { pendingDowngrade = nil } }
                ),
                presenting: pendingDowngrade
            ) { target in
                Button(role: .destructive) {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                        channelRaw = target.rawValue
                    }
                    pendingDowngrade = nil
                } label: {
                    Text(EagleLocalization.text(en: "Switch anyway", es: "Cambiar igualmente"))
                }
                Button(role: .cancel) {
                    pendingDowngrade = nil
                } label: {
                    Text(EagleLocalization.text(en: "Cancel", es: "Cancelar"))
                }
            } message: { target in
                Text(downgradeMessage(for: target))
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private var header: some View {
        EagleHeaderBar(language: $language) {
            showingSettings = true
        }
    }

    private var laboratoryTools: some View {
        Button { showingLaboratory = true } label: {
            EagleHomeToolRow(
                title: EagleLocalization.text(en: "Laboratory tools", es: "Herramientas de Laboratorio"),
                subtitle: "Kernelcache · RemoteCall",
                icon: .laboratory,
                accent: .primary
            )
        }
        .buttonStyle(EaglePressableStyle(kind: .row))
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("laboratory-tools")
    }

    private var currentChannel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private func selectChannel(_ channel: EagleReleaseChannel) {
        guard channel != currentChannel else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if channel.level < currentChannel.level {
            pendingDowngrade = channel
        } else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                channelRaw = channel.rawValue
            }
        }
    }

    private func downgradeMessage(for target: EagleReleaseChannel) -> String {
        let names = EagleFeaturePolicy.lostFeatures(from: currentChannel, to: target)
            .map(\.title)
            .joined(separator: ", ")
        return EagleLocalization.text(
            en: "Switching to \(target.title) makes these features unavailable: \(names). Existing visual effects are not removed automatically; restore them normally or respring. You can get the features back by moving up a level again.",
            es: "Cambiar a \(target.title) deja estas funciones no disponibles: \(names). Los efectos visuales existentes no se eliminan automáticamente; restáuralos normalmente o haz respring. Puedes recuperar las funciones volviendo a subir de nivel."
        )
    }

    private var toolSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(
                EagleLocalization.text(en: "Search tools", es: "Buscar herramientas"),
                text: $toolSearchQuery
            )
            .focused($isToolSearchFocused)
            .submitLabel(.search)
            .onSubmit {
                isToolSearchFocused = false
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .frame(minHeight: 44)
            .accessibilityLabel(EagleLocalization.text(
                en: "Search tools",
                es: "Buscar herramientas"
            ))
            .accessibilityHint(EagleLocalization.text(
                en: "Searches every customization tool.",
                es: "Busca en todas las herramientas de personalización."
            ))

            if !toolSearchQuery.isEmpty {
                Button {
                    toolSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .accessibilityLabel(EagleLocalization.text(
                    en: "Clear search",
                    es: "Limpiar búsqueda"
                ))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, toolSearchQuery.isEmpty ? 14 : 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func toolSearchResults(_ results: [EagleHomeToolRoute]) -> some View {
        if results.isEmpty {
            VStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(EagleLocalization.text(
                    en: "No matching tools",
                    es: "No hay herramientas coincidentes"
                ))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(EagleLocalization.text(
                    en: "Try another customization name.",
                    es: "Prueba otro nombre de personalización."
                ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
            .padding(.horizontal, 18)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 0) {
                ForEach(results) { route in
                    searchResult(for: route)
                    if route != results.last {
                        Divider().padding(.leading, 65)
                    }
                }
            }
            .buttonStyle(EaglePressableStyle(kind: .row))
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func searchResult(for route: EagleHomeToolRoute) -> some View {
        if route.isPermanentlyLocked {
            lockedToolRow(for: route)
        } else if route == .advancedSettings {
            Button { showingSettings = true } label: { toolSearchRow(for: route) }
        } else {
            NavigationLink {
                toolDestination(for: route)
                    .onceItIsIn { releaseNews.markSeen(route) }
            } label: {
                toolSearchRow(for: route)
            }
            .accessibilityHint(EagleLocalization.text(
                en: "Opens \(route.title)",
                es: "Abre \(route.title)"
            ))
        }
    }

    private func lockedToolRow(for route: EagleHomeToolRoute) -> some View {
        EagleHomeToolRow(
            title: route.title,
            subtitle: route.subtitle,
            icon: .lock,
            accent: .secondary,
            badge: EagleLocalization.text(en: "Locked", es: "Bloqueado"),
            badgeIsMuted: true,
            showsDisclosureIndicator: false
        )
        .opacity(0.62)
    }

    private func toolSearchRow(for route: EagleHomeToolRoute) -> some View {
        EagleHomeToolRow(
            title: route.title,
            subtitle: route.subtitle,
            icon: route.icon,
            accent: route.accent,
            badge: newBadge(route)
        )
    }

    private func newBadge(_ route: EagleHomeToolRoute) -> String? {
        if releaseNews.isNew(route) || hasOtherNews(for: route) {
            return EagleLocalization.text(en: "New", es: "Nuevo")
        }
        return nil
    }

    private func hasOtherNews(for route: EagleHomeToolRoute) -> Bool {
        switch route {
        case .islandGallery: return !hasSeenIslandGallery
        case .dockGallery: return !hasSeenDockGallery
        case .hideSurfaces: return !hasSeenHideSurfaces
        case .homeLabelColor: return !hasSeenHomeLabelColorBeta10
        case .wallpapers: return newItems.hasNew(.wallpaper)
        case .passcode: return newItems.hasNew(.passcode)
        case .auraStudio, .eagleSystem, .cards, .dock, .battery, .advancedSettings: return false
        }
    }

    @ViewBuilder
    private func toolDestination(for route: EagleHomeToolRoute) -> some View {
        switch route {
        case .eagleSystem:
            EagleSystemView()
        case .wallpapers:
            AnimatedWallpapersView()
        case .homeLabelColor:
            homeLabelColorDestination
        case .cards:
            CardView()
        case .passcode:
            PasscodeView(access: passcodeAccess)
        case .dock:
            DockCustomizerView()
        case .islandGallery:
            islandGalleryDestination
        case .dockGallery:
            dockGalleryDestination
        case .battery:
            EmptyView()
        case .hideSurfaces:
            hideSurfacesDestination
        case .advancedSettings:
            SettingsView()
        case .auraStudio:
            auraStudioDestination
        }
    }

    private var auraStudioDestination: some View {
        AuraStudioView()
    }

    private var hideSurfacesDestination: some View {
        HideDockIslandView()
            .onceItIsIn { if !hasSeenHideSurfaces { hasSeenHideSurfaces = true } }
    }

    private var homeLabelColorDestination: some View {
        HomeLabelColorView()
            .onceItIsIn { if !hasSeenHomeLabelColorBeta10 { hasSeenHomeLabelColorBeta10 = true } }
    }

    private var islandGalleryDestination: some View {
        IslandGalleryView()
            .onceItIsIn { if !hasSeenIslandGallery { hasSeenIslandGallery = true } }
    }

    private var dockGalleryDestination: some View {
        DockGalleryView()
            .onceItIsIn { if !hasSeenDockGallery { hasSeenDockGallery = true } }
    }

}

private extension View {
    /// What Home has to change because this screen was opened waits until it has come in: Home is still on
    /// screen until then, and drawing it again would hold up the movement.
    func onceItIsIn(_ change: @escaping () -> Void) -> some View {
        onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: change) }
    }
}

private extension EagleHomeToolRoute {
    var icon: EagleOptionIcon {
        switch self {
        case .hideSurfaces: return .hideSurfaces
        case .eagleSystem: return .system
        case .wallpapers: return .wallpapers
        case .homeLabelColor: return .nameColor
        case .cards: return .cards
        case .passcode: return .passcode
        case .dock: return .dock
        case .islandGallery, .auraStudio: return .islandGallery
        case .dockGallery: return .dockGallery
        case .battery: return .lock
        case .advancedSettings: return .laboratory
        }
    }

    var accent: Color {
        switch self {
        case .hideSurfaces: return .indigo
        case .eagleSystem: return .indigo
        case .wallpapers: return Color(red: 0.34, green: 0.31, blue: 0.88)
        case .homeLabelColor: return Color(red: 0.36, green: 0.30, blue: 0.88)
        case .cards: return Color(red: 0.08, green: 0.48, blue: 0.52)
        case .passcode: return Color(red: 0.56, green: 0.28, blue: 0.72)
        case .dock: return Color(red: 0.12, green: 0.46, blue: 0.86)
        case .islandGallery: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .dockGallery: return Color(red: 1.00, green: 0.18, blue: 0.62)
        case .battery: return .secondary
        case .advancedSettings: return .orange
        case .auraStudio: return Color(red: 0.10, green: 0.78, blue: 1.00)
        }
    }
}
