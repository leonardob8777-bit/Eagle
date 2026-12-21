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
    @State private var flashChannel: EagleReleaseChannel?
    @State private var flashLevel: Double = 0
    @State private var showingSettings = false
    @State private var showingLaboratory = false
    /// The selected channel's pill slides between the three segments instead of jumping.
    @Namespace private var channelPill
    /// One height for the three channel symbols (they are drawn at different heights), growing with the
    /// text size, so Stable, Advanced and Laboratory sit on the same line.
    @ScaledMetric(relativeTo: .subheadline) private var channelIconHeight: CGFloat = 18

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
                    channelSelector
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
                                    )
                                )
                            }
                            .buttonStyle(EaglePressableStyle())
                            .eagleScrollDepth()

                            VStack(alignment: .leading, spacing: 10) {
                                Text(EagleLocalization.text(en: "Customize one part", es: "Personalizar una parte"))
                                    .font(.headline)
                                    .eagleBackdropText()
                                    .padding(.horizontal, 2)
                                    .accessibilityAddTraits(.isHeader)

                                VStack(spacing: 0) {
                                    NavigationLink(destination: islandGalleryDestination.onAppear { releaseNews.markSeen(.islandGallery) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Island Gallery", es: "Galería Island"),
                                            subtitle: EagleLocalization.text(
                                                en: "Photo styles with intense halos",
                                                es: "Estilos fotográficos con halos intensos"
                                            ),
                                            systemImage: "capsule.fill",
                                            accent: Color(red: 0.69, green: 0.32, blue: 0.87),
                                            badge: newBadge(.islandGallery)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: dockGalleryDestination.onAppear { releaseNews.markSeen(.dockGallery) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Dock Gallery", es: "Galería Dock"),
                                            subtitle: EagleLocalization.text(
                                                en: "Artwork behind your Dock apps",
                                                es: "Arte detrás de las apps del Dock"
                                            ),
                                            systemImage: "dock.rectangle",
                                            accent: Color(red: 1.00, green: 0.18, blue: 0.62),
                                            badge: newBadge(.dockGallery)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: hideSurfacesDestination) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Hide Dock + Island", es: "Ocultar Dock + Isla"),
                                            subtitle: EagleLocalization.text(en: "System visibility", es: "Visibilidad del sistema"),
                                            systemImage: "eye.slash.fill",
                                            accent: .indigo,
                                            badge: newBadge(.hideSurfaces)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: AnimatedWallpapersView().onAppear { releaseNews.markSeen(.wallpapers) }) {
                                    EagleHomeToolRow(
                                        title: EagleLocalization.text(en: "Wallpapers", es: "Fondos"),
                                        subtitle: EagleLocalization.text(en: "Explore or create", es: "Explora o crea"),
                                        systemImage: "photo.on.rectangle.angled",
                                        accent: Color(red: 0.34, green: 0.31, blue: 0.88),
                                        badge: newBadge(.wallpapers)
                                    )
                                }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: PasscodeView(access: passcodeAccess).onAppear { releaseNews.markSeen(.passcode) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Passcode", es: "Código"),
                                            subtitle: EagleLocalization.text(en: "Unlock key styles", es: "Números de desbloqueo"),
                                            systemImage: "circle.grid.3x3.fill",
                                            accent: Color(red: 0.56, green: 0.28, blue: 0.72),
                                            badge: newBadge(.passcode)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: CardView().onAppear { releaseNews.markSeen(.cards) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "Cards", es: "Tarjetas"),
                                            subtitle: EagleLocalization.text(en: "Wallet design", es: "Diseño de Wallet"),
                                            systemImage: "creditcard.fill",
                                            accent: Color(red: 0.08, green: 0.48, blue: 0.52),
                                            badge: newBadge(.cards)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: DockCustomizerView().onAppear { releaseNews.markSeen(.dock) }) {
                                        EagleHomeToolRow(
                                            title: "Dock",
                                            subtitle: EagleLocalization.text(en: "4–6 icons · experimental 7–50", es: "4–6 iconos · 7–50 en pruebas"),
                                            systemImage: "dock.rectangle",
                                            accent: Color(red: 0.12, green: 0.46, blue: 0.86),
                                            badge: newBadge(.dock)
                                        )
                                    }

                                    Divider().padding(.leading, 65)

                                    NavigationLink(destination: homeLabelColorDestination.onAppear { releaseNews.markSeen(.homeLabelColor) }) {
                                        EagleHomeToolRow(
                                            title: EagleLocalization.text(en: "App Name Color", es: "Color de nombres"),
                                            subtitle: EagleLocalization.text(
                                                en: "Solid Home Screen text colors · Advanced",
                                                es: "Colores sólidos para los textos de Inicio · Avanzado"
                                            ),
                                            systemImage: "textformat",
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

                            NavigationLink(destination: CompleteStylesView().onAppear { releaseNews.markSeen(.completeStyles) }) {
                                EagleHomeFeatureCard(
                                    title: EagleLocalization.text(en: "Styles", es: "Estilos"),
                                    subtitle: EagleLocalization.text(
                                        en: "A complete look for your wallpaper, passcode, and card.",
                                        es: "Un aspecto completo para el fondo, el código y tu tarjeta."
                                    ),
                                    systemImage: "sparkles",
                                    // Black and white like Eagle's mark; the iPhones bring the colour.
                                    accent: .primary,
                                    artwork: .styles,
                                    badge: newBadge(.completeStyles)
                                )
                            }
                            .buttonStyle(EaglePressableStyle())
                            .eagleScrollDepth()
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
                await EagleWallpaperGalleryStore.shared.load()
                await EaglePasscodeGalleryStore.shared.loadThemes()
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
                    flashChannelActivation(target)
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
                systemImage: "testtube.2",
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

    // Three equal, full-width segments (Stable / Advanced / Laboratory) that
    // replace the old search bar. The visual shell only flips the stored
    // channel and warns on a downgrade — the deeper feature handling lives
    // elsewhere.
    private var channelSelector: some View {
        HStack(spacing: 6) {
            ForEach(EagleReleaseChannel.allCases) { channel in
                channelButton(channel)
            }
        }
        .padding(6)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"))
    }

    private func channelButton(_ channel: EagleReleaseChannel) -> some View {
        let isSelected = currentChannel == channel
        return Button {
            selectChannel(channel)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: channelIcon(channel))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(channelIconColor(channel))
                    .frame(height: channelIconHeight)
                Text(channel.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .foregroundStyle(
                isSelected
                    ? AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
                    : AnyShapeStyle(Color.primary)
            )
            .background {
                // Only the selected pill is drawn, like the system segmented control: no tile behind the
                // other two, so the bar reads as one calm control instead of three boxes in a box.
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.primary)
                            .matchedGeometryEffect(id: "pill", in: channelPill)
                    }
                }
            }
            .overlay {
                // Green confirmation flash that fades out on selection.
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.green.opacity(
                        0.55 * (flashChannel == channel ? flashLevel : 0)
                    ))
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(EaglePressableStyle())
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: isSelected)
        .accessibilityLabel(channel.title)
        .accessibilityValue(
            isSelected ? EagleLocalization.text(en: "Active", es: "Activo") : ""
        )
        .accessibilityHint(channel.explanation)
    }

    private func channelIcon(_ channel: EagleReleaseChannel) -> String {
        switch channel {
        case .stable: return "checkmark.shield.fill"     // safe, proven
        case .beta: return "bolt.fill"                    // advanced, more power
        case .experimental: return "testtube.2"           // laboratory, experimental
        }
    }

    /// Each channel keeps its own accent so the icon reads as that function's
    /// colour, whether the pill is selected (white) or not (dark).
    private func channelIconColor(_ channel: EagleReleaseChannel) -> Color {
        switch channel {
        case .stable: return Color(red: 0.10, green: 0.72, blue: 0.30)       // vivid green
        case .beta: return Color(red: 1.00, green: 0.48, blue: 0.00)         // vivid amber
        case .experimental: return Color(red: 0.55, green: 0.22, blue: 1.00) // vivid purple
        }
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
            flashChannelActivation(channel)
        }
    }

    private func flashChannelActivation(_ channel: EagleReleaseChannel) {
        flashChannel = channel
        flashLevel = 1
        withAnimation(.easeOut(duration: 0.6)) {
            flashLevel = 0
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
        if route == .advancedSettings {
            Button { showingSettings = true } label: { toolSearchRow(for: route) }
        } else {
            NavigationLink {
                toolDestination(for: route)
                    .onAppear { releaseNews.markSeen(route) }
            } label: {
                toolSearchRow(for: route)
            }
            .accessibilityHint(EagleLocalization.text(
                en: "Opens \(route.title)",
                es: "Abre \(route.title)"
            ))
        }
    }

    private func toolSearchRow(for route: EagleHomeToolRoute) -> some View {
        EagleHomeToolRow(
            title: route.title,
            subtitle: route.subtitle,
            systemImage: route.systemImage,
            accent: route.accent,
            badge: newBadge(route)
        )
    }

    private func newBadge(_ route: EagleHomeToolRoute) -> String? {
        if releaseNews.isNew(route) || hasOtherNews(for: route) {
            return EagleLocalization.text(en: "NEW", es: "NUEVO")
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
        case .auraStudio, .completeStyles, .eagleSystem, .cards, .dock, .advancedSettings: return false
        }
    }

    @ViewBuilder
    private func toolDestination(for route: EagleHomeToolRoute) -> some View {
        switch route {
        case .completeStyles:
            CompleteStylesView()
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
            .onAppear { hasSeenHideSurfaces = true }
    }

    private var homeLabelColorDestination: some View {
        HomeLabelColorView()
            .onAppear {
                hasSeenHomeLabelColorBeta10 = true
            }
    }

    private var islandGalleryDestination: some View {
        IslandGalleryView()
            .onAppear {
                hasSeenIslandGallery = true
            }
    }

    private var dockGalleryDestination: some View {
        DockGalleryView()
            .onAppear {
                hasSeenDockGallery = true
            }
    }

}

private extension EagleHomeToolRoute {
    var systemImage: String {
        switch self {
        case .hideSurfaces: return "eye.slash.fill"
        case .completeStyles: return "sparkles"
        case .eagleSystem: return "checkmark.shield.fill"
        case .wallpapers: return "photo.on.rectangle.angled"
        case .homeLabelColor: return "textformat"
        case .cards: return "creditcard.fill"
        case .passcode: return "circle.grid.3x3.fill"
        case .dock: return "dock.rectangle"
        case .islandGallery: return "capsule.fill"
        case .dockGallery: return "dock.rectangle"
        case .advancedSettings: return "wrench.and.screwdriver.fill"
        case .auraStudio: return "sparkles"
        }
    }

    var accent: Color {
        switch self {
        case .hideSurfaces: return .indigo
        case .completeStyles: return Color(red: 0.33, green: 0.25, blue: 0.82)
        case .eagleSystem: return .indigo
        case .wallpapers: return Color(red: 0.34, green: 0.31, blue: 0.88)
        case .homeLabelColor: return Color(red: 0.36, green: 0.30, blue: 0.88)
        case .cards: return Color(red: 0.08, green: 0.48, blue: 0.52)
        case .passcode: return Color(red: 0.56, green: 0.28, blue: 0.72)
        case .dock: return Color(red: 0.12, green: 0.46, blue: 0.86)
        case .islandGallery: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .dockGallery: return Color(red: 1.00, green: 0.18, blue: 0.62)
        case .advancedSettings: return .orange
        case .auraStudio: return Color(red: 0.10, green: 0.78, blue: 1.00)
        }
    }
}
