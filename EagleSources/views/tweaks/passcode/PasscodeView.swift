//
//  PasscodeView.swift
//  Eagle
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Combine

struct PasscodeKey: Identifiable {
    let id: String
    let digit: String
    let displayName: String
    
    var sourceFilename: String { "\(id).png" }
}

struct PasscodeView: View {
    @ObservedObject var access: EaglePasscodeScreenAccess

    /// All and Saves show Eagle's styles; Create, the numbers that are going to be applied.
    @State private var mode: WallpaperMode = .explore
    @State private var browsing = EagleWallpaperBrowsing()
    @FocusState private var typing: Bool
    /// The ones seen for the first time now: they go on saying so until the screen is left.
    @State private var justSeen: Set<String> = []
    @State private var selectedKeys: [String: Data] = [:]
    @State private var showImagePicker: String?
    @State private var showFilePicker = false
    @State private var processing = false
    @State private var statusMessage: String = ""
    @State private var statusIsError = false
    @State private var showRestoreConfirmation = false
    @State private var styleLoadID = UUID()
    @State private var loadedStyleName: String?
    @State private var needsApply = false
    @State private var showVisualReloadConfirmation = false
    @State private var reloadOptionsInFlight = false
    @State private var visualReloadPending = false
    @ObservedObject private var styleGallery = EaglePasscodeGalleryStore.shared
    @ObservedObject private var likes = EagleLikes.shared
    @ObservedObject private var newItems = EagleNewItems.shared
#if os(iOS)
    @ObservedObject private var alternativeCarrier = EagleHotd0gAccessState.shared
    @State private var checkingAlternative = false
#endif
    @AppStorage(EaglePasscodeFavorites.storageKey) private var favoriteStyleIDsJSON = "[]"
    
    @ObservedObject private var originalPasscodeThemeManager: EaglePasscodeThemeManager
#if os(iOS)
    @ObservedObject private var alternativePasscodeThemeManager: EaglePasscodeThemeManager
#endif

    private var passcodeThemeManager: EaglePasscodeThemeManager { access.themeManager }
    
    let initialImportURL: URL?
    
    init(access: EaglePasscodeScreenAccess, initialImportURL: URL? = nil) {
        self.access = access
        self._originalPasscodeThemeManager = ObservedObject(wrappedValue: access.originalThemeManager)
#if os(iOS)
        self._alternativePasscodeThemeManager = ObservedObject(wrappedValue: access.alternativeThemeManager)
#endif
        self.initialImportURL = initialImportURL
    }
    
    let passcodeKeys: [PasscodeKey] = [
        PasscodeKey(id: "0", digit: "0", displayName: "0"),
        PasscodeKey(id: "1", digit: "1", displayName: "1"),
        PasscodeKey(id: "2", digit: "2", displayName: "2"),
        PasscodeKey(id: "3", digit: "3", displayName: "3"),
        PasscodeKey(id: "4", digit: "4", displayName: "4"),
        PasscodeKey(id: "5", digit: "5", displayName: "5"),
        PasscodeKey(id: "6", digit: "6", displayName: "6"),
        PasscodeKey(id: "7", digit: "7", displayName: "7"),
        PasscodeKey(id: "8", digit: "8", displayName: "8"),
        PasscodeKey(id: "9", digit: "9", displayName: "9"),
    ]

    private var passcodeKeyMap: [String: PasscodeKey] { Dictionary(uniqueKeysWithValues: passcodeKeys.map { ($0.id, $0) }) }

    private let passcodeKeyLayout: [String?] = [
        "1", "2", "3",
        "4", "5", "6",
        "7", "8", "9",
        nil, "0", nil
    ]
    
    /// Most liked first.
    private var displayedStyles: [PasscodeGalleryTheme] {
        var styles = likes.sortedByLikes(styleGallery.themes, .passcode, id: \.id)
        if browsing.favoritesOnly {
            let favorites = EaglePasscodeFavorites.decode(favoriteStyleIDsJSON)
            styles = styles.filter { favorites.contains($0.id) }
        }
        guard !browsing.search.isEmpty else { return styles }
        return styles.filter {
            "\($0.name) \($0.displayName) \($0.authorLine)".range(
                of: browsing.search,
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            ) != nil
        }
    }

    var body: some View {
        // It opens on the most liked, and waits a moment for its order the first time of all.
        let isOrdered = likes.isSettled(.passcode)
        let styles = isOrdered ? displayedStyles : []
        let chosen = styles.first { $0.id == browsing.chosenID } ?? styles.first
        EagleWallpaperLayout(typing: typing) {
            if mode == .create {
                EaglePasscodeKeypad(layout: passcodeKeyLayout) { keyId in
                    if let digit = passcodeKeyMap[keyId] {
                        PasscodeKeyButton(
                            key: digit,
                            imageData: selectedKeys[digit.id],
                            onSelect: { showImagePicker = digit.id }
                        )
                        .disabled(processing || passcodeThemeManager.isApplying)
                    }
                }
            } else if let chosen {
                EaglePasscodeCarousel(styles: styles, chosen: chosen, gallery: styleGallery) {
                    browsing.chosenID = $0.id
                }
            } else {
                notice
            }
        } name: {
            VStack(spacing: 12) {
                // What is still going on is said under the name instead.
                if !statusMessage.isEmpty, !statusMessage.hasSuffix("…") {
                    PasscodeStatusBanner(message: statusMessage, isError: statusIsError) { statusMessage = "" }
                }
                // Applying or restoring says how far it is in every tab.
                if mode == .create || passcodeThemeManager.isApplying {
                    ownNumbers
                } else if let chosen {
                    name(of: chosen, in: styles)
                }
            }
        } options: {
            EagleWallpaperOptions(
                mode: $mode, browsing: $browsing, shownID: chosen?.id,
                prompt: EagleLocalization.text(en: "Search style or creator", es: "Buscar estilo o creador"),
                accessibilityPrefix: "passcode", typing: $typing
            )
        } bar: {
            actionBar(for: chosen)
        }
        .task(id: mode == .explore ? chosen?.id : nil) {
            // Seen, not just passed on the way to another one: no longer news.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, mode == .explore, let chosen else { return }
            // From here on only a person changes it: what the button uses is what is being looked at.
            browsing.chosenID = chosen.id
            guard newItems.isNew(.passcode, chosen.id) else { return }
            justSeen.insert(chosen.id)
            newItems.markSeen(.passcode, chosen.id)
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Passcode", es: "Código"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label(
                            EagleLocalization.text(en: "Import .passthm file", es: "Importar archivo .passthm"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .disabled(processing || passcodeThemeManager.isApplying)

                    if visualReloadPending, access.canReloadVisualInterface {
                        Button {
                            showVisualReloadConfirmation = true
                        } label: {
                            Label(EagleLocalization.text(en: "Reload options", es: "Opciones de recarga"),
                                  systemImage: "arrow.clockwise")
                        }
                        .disabled(!access.isReady || reloadOptionsInFlight || processing || passcodeThemeManager.isApplying || EaglePasscodeOperationGate.shared.isBusy)
                    }

                    Divider()

                    Button(role: .destructive) {
                        selectedKeys.removeAll()
                        loadedStyleName = nil
                    } label: {
                        Label(
                            EagleLocalization.text(en: "Clear selection", es: "Limpiar selección"),
                            systemImage: "xmark.circle"
                        )
                    }
                    .disabled(selectedKeys.isEmpty || processing || passcodeThemeManager.isApplying)

                    Button(role: .destructive) {
                        showRestoreConfirmation = true
                    } label: {
                        Label(
                            EagleLocalization.text(
                                en: "Restore saved digit images",
                                es: "Restaurar imágenes guardadas"
                            ),
                            systemImage: "arrow.uturn.backward"
                        )
                    }
                    .disabled(processing || passcodeThemeManager.isApplying || !access.isReady)

#if os(iOS)
                    Divider()
                    Button {
                        Task { await checkAlternativePasscode() }
                    } label: {
                        Label(
                            EagleLocalization.text(en: "Check alternative Passcode access", es: "Comprobar acceso alternativo al código"),
                            systemImage: "checkmark.shield"
                        )
                    }
                    .disabled(
                        !alternativeCarrier.hasCarrier || access.isDarkSwordReady ||
                        processing || passcodeThemeManager.isApplying || checkingAlternative ||
                        EaglePasscodeOperationGate.shared.isBusy
                    )
                    if access.isAlternativeSelected {
                        Button {
                            access.selectDarkSword()
                        } label: {
                            Label(
                                EagleLocalization.text(en: "Use original access", es: "Usar acceso original"),
                                systemImage: "arrow.uturn.backward"
                            )
                        }
                        .disabled(processing || passcodeThemeManager.isApplying ||
                                  EaglePasscodeOperationGate.shared.isBusy)
                    }
#endif
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await styleGallery.loadThemes(forceRefresh: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(styleGallery.isLoading)
                .accessibilityLabel(EagleLocalization.text(en: "Refresh collection", es: "Actualizar colección"))
            }
        }
        .sheet(item: $showImagePicker) { keyId in
            ImagePicker(imageData: $selectedKeys[keyId])
        }
        .confirmationDialog(
            EagleLocalization.text(en: "Restore saved digit images?", es: "¿Restaurar las imágenes guardadas de los números?"),
            isPresented: $showRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                EagleLocalization.text(en: "Restore saved digit images", es: "Restaurar imágenes guardadas"),
                role: .destructive
            ) { restoreTheme() }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {}
        } message: {
            Text(EagleLocalization.text(
                en: "This restores the saved image for each digit. If you used Styles before those backups were made, a Styles theme may reappear. Your passcode number stays the same.",
                es: "Esto restaura la imagen guardada de cada número. Si usaste Estilos antes de crear esas copias, puede volver a aparecer un tema de Estilos. El número de tu código no cambia."
            ))
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [UTType(filenameExtension: "passthm") ?? .zip, .zip],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
            // What was brought in is there to be seen, and changed, before applying it.
            if processing { mode = .create }
        }
        .task {
            if let url = initialImportURL {
                importPassthmFile(url: url)
                mode = .create
            }
        }
        .onChange(of: selectedKeys) { keys in needsApply = !keys.isEmpty }
        .alert(EagleLocalization.text(en: "Open reload options?", es: "¿Abrir opciones de recarga?"),
               isPresented: $showVisualReloadConfirmation) {
            Button(EagleLocalization.text(en: "Open options", es: "Abrir opciones")) {
                requestVisualReload()
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {}
        } message: {
            Text(EagleLocalization.text(
                en: "The digit image files were verified. A respring may refresh the interface and reset temporary Dock or Aura effects. Check the keypad afterwards. If it is unchanged, manually restart the iPhone completely to reload its visual cache.",
                es: "Se verificaron los archivos de imágenes de los números. El respring puede actualizar la interfaz y restablecer efectos temporales del Dock o Aura. Comprueba el teclado después. Si no cambia, reinicia completamente el iPhone de forma manual para recargar su caché visual."
            ))
        }
        .modifier(EagleGalleryOrder(kind: .passcode, hasThemes: !styleGallery.themes.isEmpty))
        .task {
            // Home may be loading it. What is here may also be the list of the last time.
            while styleGallery.isLoading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            if styleGallery.themes.isEmpty || styleGallery.loadError != nil {
                await styleGallery.loadThemes()
            }
        }
        .task {
            await EagleLikes.shared.refresh(.passcode, favorites: EaglePasscodeFavorites.decode(favoriteStyleIDsJSON))
        }
#if os(iOS)
        .onChange(of: alternativeCarrier.generation) { _ in
            access.refreshAlternativeAvailability()
            if access.isAlternativeSelected && alternativeCarrier.hasCarrier &&
                !processing && !passcodeThemeManager.isApplying {
                Task { await checkAlternativePasscode() }
            }
        }
#endif
    }

    /// The style in the middle: its name, how much it is liked and, where there is one, the wallpaper that goes
    /// with it.
    private func name(of style: PasscodeGalleryTheme, in styles: [PasscodeGalleryTheme]) -> some View {
        // Of the whole collection: finding one by its name does not make it the most liked.
        let isHot = style.id == likes.hottest(.passcode, among: styleGallery.themes.map(\.id))
        let isNew = justSeen.contains(style.id) || newItems.isNew(.passcode, style.id)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 7) {
                    Text(style.displayName)
                        .font(.title3.bold())
                        .lineLimit(1)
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
                if isNew || !style.canInstall || EagleExclusive.includes(style.id) {
                    EagleExclusiveRow(exclusive: EagleExclusive.includes(style.id)) {
                        HStack(spacing: 7) {
                            if isNew { EagleNewBadge(inRow: true) }
                            if !style.canInstall {
                                Text(EagleLocalization.text(
                                    en: "Preview only for now", es: "Por ahora, solo vista previa"
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                        }
                    }
                } else if style.authorLine != "Eagle" {
                    Text(style.authorLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .eagleBackdropText()
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                EagleLikeButton(
                    kind: .passcode, id: style.id,
                    isLiked: EaglePasscodeFavorites.decode(favoriteStyleIDsJSON).contains(style.id), onArtwork: false
                ) {
                    // Taken out of Saves, the one beside it comes to the middle, not the first of all.
                    if browsing.favoritesOnly, let place = styles.firstIndex(where: { $0.id == style.id }) {
                        browsing.chosenID = (styles.dropFirst(place + 1).first ?? styles.prefix(place).last)?.id
                    }
                    toggleStyleLike(style)
                }
                if let wallpaperID = style.wallpaperID {
                    NavigationLink {
                        WallpaperGalleryView(matchingWallpaperID: wallpaperID)
                            .navigationTitle(EagleLocalization.text(en: "Matching wallpaper", es: "Fondo a juego"))
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        EagleRoundAction(systemImage: "photo")
                    }
                    .buttonStyle(EaglePressableStyle(kind: .swatch))
                    .accessibilityLabel(EagleLocalization.text(en: "Matching wallpaper", es: "Fondo a juego"))
                }
            }
            .fixedSize()
        }
        .padding(.leading, 4)
    }

    /// The numbers that are going to be applied: the style they come from and, while Eagle works, how far it is.
    private var ownNumbers: some View {
        let working = passcodeThemeManager.isApplying
        return VStack(alignment: .leading, spacing: 1) {
            Text(loadedStyleName ?? EagleLocalization.text(en: "Your passcode", es: "Tu código"))
                .font(.title3.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack {
                Text(working ? passcodeThemeManager.message : statusMessage.hasSuffix("…") ? statusMessage
                    : needsApply
                        ? EagleLocalization.text(en: "Preview ready · tap Apply style", es: "Vista previa lista · pulsa Aplicar estilo")
                        : visualReloadPending
                            ? EagleLocalization.text(en: "Files verified · interface reload pending", es: "Archivos verificados · falta recargar la interfaz")
                            : EagleLocalization.text(en: "Tap a number to replace it", es: "Toca un número para cambiarlo"))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if working {
                    Text("\(Int(passcodeThemeManager.progress * 100))%")
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .eagleBackdropText()
        .padding(.leading, 4)
        .overlay(alignment: .bottom) {
            if working {
                ProgressView(value: passcodeThemeManager.progress, total: 1.0)
                    .tint(.primary)
                    .offset(y: 8)
            }
        }
    }

    /// Restore stays in sight beside the main button, so a user can return to Eagle's saved digit images
    /// without hunting through the menu.
    private func actionBar(for style: PasscodeGalleryTheme?) -> some View {
        // On an iOS that Eagle cannot prepare it says so, in one line, instead of offering Prepare.
        EagleApplyBar(ready: access.isReady || isunsupported()) {
            if access.isReady {
                let usesStyle = mode == .explore && style?.canInstall == true
                let applies = mode == .create && !selectedKeys.isEmpty
                let offersReload = mode == .create && visualReloadPending && !needsApply && access.canReloadVisualInterface
                HStack(spacing: 8) {
                    if offersReload {
                        Button {
                            showVisualReloadConfirmation = true
                        } label: {
                            Text(EagleLocalization.text(en: "Reload options", es: "Opciones de recarga"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(EagleApplyButtonStyle())
                        .disabled(reloadOptionsInFlight || processing || passcodeThemeManager.isApplying || EaglePasscodeOperationGate.shared.isBusy)
                    } else if usesStyle, let style {
                        Button {
                            // One tap from the gallery: download the style from the server
                            // (taking the time it needs) and apply it straight away.
                            Task { await useStyle(style, applyAfter: true) }
                        } label: {
                            Text(EagleLocalization.text(en: "Apply style", es: "Aplicar estilo"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(EagleApplyButtonStyle(busy: styleGallery.isDownloading(style) || processing || passcodeThemeManager.isApplying))
                        .disabled(styleGallery.isDownloading(style) || processing || passcodeThemeManager.isApplying)
                    } else if applies {
                        Button {
                            applyTheme()
                        } label: {
                            Text(EagleLocalization.text(en: "Apply style", es: "Aplicar estilo"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(EagleApplyButtonStyle(busy: processing || passcodeThemeManager.isApplying))
                        .disabled(
                            selectedKeys.isEmpty ||
                            processing ||
                            passcodeThemeManager.isApplying ||
                            access.isRecoveryOnly ||
                            !access.isReady
                        )
                    }
                    Button {
                        showRestoreConfirmation = true
                    } label: {
                        Text(usesStyle || applies || offersReload
                            ? EagleLocalization.text(en: "Restore", es: "Restaurar")
                            : EagleLocalization.text(en: "Restore saved digit images", es: "Restaurar imágenes guardadas"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: usesStyle || applies || offersReload ? nil : .infinity)
                    }
                    .buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15))
                    .disabled(processing || passcodeThemeManager.isApplying)
                    .accessibilityLabel(EagleLocalization.text(en: "Restore saved digit images", es: "Restaurar imágenes guardadas"))
                    .accessibilityIdentifier("eagle-passcode-restore-original")
                }
            } else {
                Button {} label: {
                    Text(EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle())
                .disabled(true)
            }
        }
    }

    /// The screen with nothing to show: it says why in the same place, so nothing below it moves.
    @ViewBuilder
    private var notice: some View {
        if styleGallery.themes.isEmpty
            ? styleGallery.isLoading || styleGallery.repos.isEmpty : !likes.isSettled(.passcode) {
            EagleGalleryNotice(message: EagleLocalization.text(en: "Loading styles…", es: "Cargando estilos…"), busy: true)
        } else if styleGallery.themes.isEmpty, styleGallery.loadError != nil {
            EagleGalleryNotice(
                message: EagleLocalization.text(en: "Styles could not be loaded.", es: "No se pudieron cargar los estilos."),
                actionTitle: EagleLocalization.text(en: "Try again", es: "Intentar de nuevo")
            ) { Task { await styleGallery.loadThemes(forceRefresh: true) } }
        } else if !browsing.search.isEmpty {
            EagleGalleryNotice(message: """
            \(EagleLocalization.text(en: "No styles found", es: "No encontramos estilos"))
            \(EagleLocalization.text(en: "Try another name or creator.", es: "Prueba con otro nombre o creador."))
            """)
        } else if browsing.favoritesOnly {
            EagleGalleryNotice(message: """
            \(EagleLocalization.text(en: "No favorite styles yet", es: "Todavía no hay estilos favoritos"))
            \(EagleLocalization.text(
                en: "Tap the heart on a style to save it here.", es: "Toca el corazón de un estilo para guardarlo aquí."
            ))
            """)
        } else {
            EagleGalleryNotice(message: """
            \(EagleLocalization.text(en: "Eagle styles are coming soon", es: "Pronto habrá estilos Eagle"))
            \(EagleLocalization.text(
                en: "New styles will appear here when published.", es: "Los estilos nuevos aparecerán aquí al publicarse."
            ))
            """)
        }
    }

    private func toggleStyleLike(_ theme: PasscodeGalleryTheme) {
        var favoriteIDs = EaglePasscodeFavorites.decode(favoriteStyleIDsJSON)
        let liked = favoriteIDs.insert(theme.id).inserted
        if !liked {
            favoriteIDs.remove(theme.id)
        }
        favoriteStyleIDsJSON = EaglePasscodeFavorites.encode(favoriteIDs)
        EagleLikes.shared.setLiked(.passcode, theme.id, liked: liked)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func useStyle(_ theme: PasscodeGalleryTheme, applyAfter: Bool = false) async {
        guard !processing && !passcodeThemeManager.isApplying else { return }
        let requestID = UUID()
        styleLoadID = requestID
        do {
            let url = try await styleGallery.downloadAndImport(theme)
            guard styleLoadID == requestID, !processing && !passcodeThemeManager.isApplying else { return }
            importPassthmFile(url: url, styleName: theme.displayName, applyAfter: applyAfter)
        } catch {
            guard styleLoadID == requestID else { return }
            showStatus(failureMessage(error), failed: true, keepVisible: true)
        }
    }

    func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importPassthmFile(url: url)
        case .failure(let error):
            showStatus(failureMessage(error), failed: true, keepVisible: true)
        }
    }
    
    func importPassthmFile(url: URL, styleName: String? = nil, applyAfter: Bool = false) {
        guard !processing && !passcodeThemeManager.isApplying else { return }
        styleLoadID = UUID()
        let name = styleName ?? url.deletingPathExtension().lastPathComponent
        processing = true
        showStatus(EagleLocalization.text(en: "Importing style…", es: "Importando estilo…"))
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extractedKeys = try EaglePasscodePackageImporter.importImages(from: url)

                DispatchQueue.main.async {
                    for (keyId, imageData) in extractedKeys {
                        selectedKeys[keyId] = imageData
                    }
                    if !extractedKeys.isEmpty { loadedStyleName = name }
                    if !extractedKeys.isEmpty { needsApply = true }
                    processing = false
                    if applyAfter {
                        if selectedKeys.isEmpty {
                            showStatus(EagleLocalization.text(
                                en: "The style could not be read.", es: "No se pudo leer el estilo."
                            ), failed: true, keepVisible: true)
                        } else {
                            applyTheme()
                        }
                        return
                    }
                    showStatus(EagleLocalization.text(
                        en: "\(extractedKeys.count) digits ready in preview. Tap Apply style.",
                        es: "\(extractedKeys.count) números listos en la vista previa. Pulsa Aplicar estilo."
                    ), informational: true)
                }
            } catch {
                DispatchQueue.main.async {
                    processing = false
                    showStatus(failureMessage(error), failed: true, keepVisible: true)
                }
            }
        }
    }
    
    func applyTheme() {
        let operationID = String(UUID().uuidString.prefix(8))
        access.record("(eagle.passcode.visual) op=\(operationID) stage=request action=apply selected=\(selectedKeys.count) ready=\(access.isReady) recoveryOnly=\(access.isRecoveryOnly) processing=\(processing) applying=\(passcodeThemeManager.isApplying) gateBusy=\(EaglePasscodeOperationGate.shared.isBusy)")
        guard !processing && !passcodeThemeManager.isApplying && !selectedKeys.isEmpty else { return }
        styleLoadID = UUID()
        guard !access.isRecoveryOnly else {
            showStatus(EagleLocalization.text(
                en: "Restore the saved digit images before applying another style.",
                es: "Restaura las imágenes guardadas de los números antes de aplicar otro estilo."
            ), failed: true, keepVisible: true)
            return
        }
        guard access.isReady else {
            showStatus(access.isAlternativeSelected ? EagleLocalization.text(
                en: "The alternative Passcode cache changed or access expired. Check access again; no digits were changed.",
                es: "La caché alternativa del código cambió o caducó el acceso. Comprueba el acceso de nuevo; no se cambió ningún número."
            ) : EagleLocalization.text(
                en: "Error: prepare Eagle first.", es: "Error: prepara el acceso de Eagle primero."
            ), failed: true, keepVisible: true)
            return
        }
        guard let passcodeToken = EaglePasscodeOperationGate.shared.begin() else {
            showStatus(EaglePasscodeOperationGate.busyMessage, failed: true, keepVisible: true)
            return
        }

        let keysToApply = selectedKeys
        visualReloadPending = false
        processing = true
        statusMessage = ""
        passcodeThemeManager.isApplying = true
        passcodeThemeManager.progress = 0
        passcodeThemeManager.message = EagleLocalization.text(en: "Preparing style…", es: "Preparando estilo…")

        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                DispatchQueue.main.async {
                    processing = false
                    passcodeThemeManager.isApplying = false
                    EaglePasscodeOperationGate.shared.end(passcodeToken)
                }
            }
            EaglePasscodeTelephonyCache.recordInventory {
                access.record("(eagle.passcode.visual) op=\(operationID) stage=cache.inventory \($0)")
            }
            guard let basePath = EaglePasscodeTelephonyCache.resolve(record: access.record) else {
                access.record("(eagle.passcode.visual) op=\(operationID) stage=rejected reason=cache-unavailable")
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo."), failed: true, keepVisible: true)
                }
                return
            }
            access.record("(eagle.passcode.visual) op=\(operationID) stage=cache.selected action=apply path=\(basePath)")
            guard access.acceptsCache(basePath) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(
                        en: "The alternative Passcode cache changed or access expired. Check access again; no digits were changed.",
                        es: "La caché alternativa del código cambió o caducó el acceso. Comprueba el acceso de nuevo; no se cambió ningún número."
                    ), failed: true, keepVisible: true)
                }
                return
            }

            let targets = access.isAlternativeSelected
                ? EaglePasscodeTargets.discoverBounded(at: basePath)
                : EaglePasscodeTargets.discover(at: basePath)
            guard let targets else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(en: "Error: the current digits could not be located.", es: "Error: no se pudieron localizar los números actuales."), failed: true, keepVisible: true)
                }
                return
            }

            let selectedPaths = keysToApply.keys.flatMap { targets[$0] ?? [] }
            access.record("(eagle.passcode.visual) op=\(operationID) stage=targets selected=\(keysToApply.count) files=\(selectedPaths.count)")
            guard keysToApply.keys.allSatisfy({ !(targets[$0] ?? []).isEmpty }) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(
                        en: "A selected digit has no compatible target. No digits were changed.",
                        es: "Un número elegido no tiene un destino compatible. No se cambió ningún número."
                    ), failed: true, keepVisible: true)
                }
                return
            }
            guard keysToApply.values.allSatisfy({
                !$0.isEmpty && $0.count <= 8 * 1024 * 1024
            }) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(
                        en: "A selected digit image is empty or exceeds 8 MB. No digits were changed.",
                        es: "Una imagen elegida está vacía o supera 8 MB. No se cambió ningún número."
                    ), failed: true, keepVisible: true)
                }
                return
            }
            let preflightSnapshots: [String: Data]
            do {
                preflightSnapshots = try passcodeThemeManager.preflightFirstBackups(targetPaths: selectedPaths)
            } catch {
                DispatchQueue.main.async {
                    showStatus(error.localizedDescription, failed: true, keepVisible: true)
                }
                return
            }

            let total = max(Double(keysToApply.count), 1.0)
            var successCount = 0
            var failCount = 0
            var errors: [String] = []

            for (index, item) in keysToApply.enumerated() {
                autoreleasepool {
                    let keyId = item.key
                    let imageData = item.value
                    let matched = targets[keyId] ?? []

                    DispatchQueue.main.async {
                        passcodeThemeManager.progress = Double(index) / total
                        passcodeThemeManager.message = EagleLocalization.text(en: "Applying digit \(keyId)", es: "Aplicando número \(keyId)")
                    }

                    if matched.isEmpty {
                        failCount += 1
                        errors.append("no target found for \(keyId)")
                        return
                    }

                    for path in matched {
                        do {
                            try passcodeThemeManager.applyImage(
                                data: imageData, to: path,
                                expectedCurrent: preflightSnapshots[path]
                            )
                            successCount += 1
                            access.record("applied \(keyId) -> \(path)")
                        } catch {
                            failCount += 1
                            errors.append("\(path): \(error.localizedDescription)")
                            access.record("failed \(path): \(error.localizedDescription)")
                        }
                    }
                }
            }

            DispatchQueue.main.async {
                passcodeThemeManager.progress = 1.0

                if failCount == 0 {
                    needsApply = false
                    access.record("(eagle.passcode.visual) op=\(operationID) stage=files.verified action=apply files=\(successCount) readback=matched visibleEffect=unverified")
                    passcodeThemeManager.message = EagleLocalization.text(en: "Done", es: "Listo")
                    showStatus(EagleLocalization.text(
                        en: "The style was applied. Lock the phone to see the new keypad.",
                        es: "El estilo se aplicó. Bloquea el teléfono para ver el nuevo teclado."
                    ), keepVisible: true)
                } else {
                    access.record("(eagle.passcode.visual) op=\(operationID) stage=failed action=apply verified=\(successCount) failed=\(failCount) reloadPending=0")
                    passcodeThemeManager.message = EagleLocalization.text(en: "Finished with errors", es: "Terminado con errores")
                    showStatus(EagleLocalization.text(
                        en: "Error: \(successCount) files were applied and \(failCount) failed.\n\n\(errors.joined(separator: "\n"))",
                        es: "Error: se aplicaron \(successCount) archivos y fallaron \(failCount).\n\n\(errors.joined(separator: "\n"))"
                    ), failed: true, keepVisible: true)
                }
            }
        }
    }

    func restoreTheme() {
        let operationID = String(UUID().uuidString.prefix(8))
        access.record("(eagle.passcode.visual) op=\(operationID) stage=request action=restore ready=\(access.isReady) processing=\(processing) applying=\(passcodeThemeManager.isApplying) gateBusy=\(EaglePasscodeOperationGate.shared.isBusy)")
        guard !processing && !passcodeThemeManager.isApplying else { return }
        styleLoadID = UUID()
        guard access.isReady else {
            showStatus(access.isAlternativeSelected ? EagleLocalization.text(
                en: "The alternative Passcode cache changed or access expired. Check access again; no digits were changed.",
                es: "La caché alternativa del código cambió o caducó el acceso. Comprueba el acceso de nuevo; no se cambió ningún número."
            ) : EagleLocalization.text(
                en: "Error: prepare Eagle first.", es: "Error: prepara el acceso de Eagle primero."
            ), failed: true, keepVisible: true)
            return
        }
        guard let passcodeToken = EaglePasscodeOperationGate.shared.begin() else {
            showStatus(EaglePasscodeOperationGate.busyMessage, failed: true, keepVisible: true)
            return
        }
        processing = true
        visualReloadPending = false
        statusMessage = ""
        passcodeThemeManager.isApplying = true
        passcodeThemeManager.progress = 0
        passcodeThemeManager.message = EagleLocalization.text(en: "Restore saved digit images", es: "Restaurar imágenes guardadas")

        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                DispatchQueue.main.async {
                    processing = false
                    passcodeThemeManager.isApplying = false
                    EaglePasscodeOperationGate.shared.end(passcodeToken)
                }
            }
            EaglePasscodeTelephonyCache.recordInventory {
                access.record("(eagle.passcode.visual) op=\(operationID) stage=cache.inventory \($0)")
            }
            guard let basePath = access.restoreCachePath(record: access.record) else {
                access.record("(eagle.passcode.visual) op=\(operationID) stage=rejected reason=restore-cache-unavailable")
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo."), failed: true, keepVisible: true)
                }
                return
            }
            access.record("(eagle.passcode.visual) op=\(operationID) stage=cache.selected action=restore path=\(basePath)")
            guard access.acceptsCache(basePath, forRestore: true) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(
                        en: "The alternative Passcode cache changed or access expired. Check access again; no digits were changed.",
                        es: "La caché alternativa del código cambió o caducó el acceso. Comprueba el acceso de nuevo; no se cambió ningún número."
                    ), failed: true, keepVisible: true)
                }
                return
            }

            let verifiedTargets: [String]?
            if access.isAlternativeSelected {
                guard let discovered = EaglePasscodeTargets.discoverBounded(
                    at: basePath,
                    recoverableEmpty: { passcodeThemeManager.canRecoverEmptyTarget($0) }
                ) else {
                    DispatchQueue.main.async {
                        showStatus(EagleLocalization.text(
                            en: "The alternative Passcode cache changed or access expired. Check access again; no digits were changed.",
                            es: "La caché alternativa del código cambió o caducó el acceso. Comprueba el acceso de nuevo; no se cambió ningún número."
                        ), failed: true, keepVisible: true)
                    }
                    return
                }
                verifiedTargets = discovered.values.flatMap { $0 }.sorted()
            } else {
                verifiedTargets = nil
            }
            do {
                var restoredCount = 0
                try passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets) { msg in
                    if msg.hasPrefix("restored ") { restoredCount += 1 }
                    access.record(msg)
                }
                let verifiedRestoreCount = restoredCount
                DispatchQueue.main.async {
                    access.finishRecoveryIfComplete()
                    passcodeThemeManager.progress = 1
                    selectedKeys.removeAll()
                    loadedStyleName = nil
                    needsApply = false
                    access.record("(eagle.passcode.visual) op=\(operationID) stage=files.verified action=restore files=\(verifiedRestoreCount) readback=matched visibleEffect=unverified")
                    showStatus(EagleLocalization.text(
                        en: "Saved digit images restored. Lock the phone to see the keypad.",
                        es: "Se restauraron las imágenes guardadas. Bloquea el teléfono para ver el teclado."
                    ), keepVisible: true)
                }
            } catch {
                access.record("(eagle.passcode.visual) op=\(operationID) stage=failed action=restore reloadPending=0")
                DispatchQueue.main.async {
                    showStatus(failureMessage(error), failed: true, keepVisible: true)
                }
            }
        }
    }

#if os(iOS)
    @MainActor
    private func checkAlternativePasscode() async {
        guard !checkingAlternative, !processing, !passcodeThemeManager.isApplying,
              !EaglePasscodeOperationGate.shared.isBusy else { return }
        checkingAlternative = true
        defer { checkingAlternative = false }
        do {
            try await access.checkAndSelectAlternative()
            alternativeCarrier.recordPasscodeVerified()
            showStatus(access.isRecoveryOnly ? EagleLocalization.text(
                en: "A saved original matches the damaged digit. Restore it before applying another style.",
                es: "Una copia original coincide con el número dañado. Restáuralo antes de aplicar otro estilo."
            ) : EagleLocalization.text(
                en: "The exact Passcode cache and an original digit were read. Apply will back up and verify each selected image; the visible effect still needs a device check.",
                es: "Se leyeron la caché exacta del código y un número original. Aplicar guardará y verificará cada imagen elegida; aún hay que comprobar el efecto visible en el dispositivo."
            ), keepVisible: true)
        } catch {
            alternativeCarrier.recordPasscodeProbe(error)
            showStatus(error.localizedDescription, failed: true, keepVisible: true)
        }
    }
#endif

    private func requestVisualReload() {
        guard visualReloadPending, !reloadOptionsInFlight, !processing, !passcodeThemeManager.isApplying,
              !EaglePasscodeOperationGate.shared.isBusy, access.isReady else { return }
        let operationID = String(UUID().uuidString.prefix(8))
        reloadOptionsInFlight = true
        guard access.requestVisualReload(operationID: operationID) else {
            reloadOptionsInFlight = false
            return
        }
        // The shared action presents a menu. Opening or cancelling that menu
        // does not verify a reload or consume the pending visual check.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            reloadOptionsInFlight = false
        }
    }

    private func showStatus(_ message: String, failed: Bool = false, keepVisible: Bool = false,
                            informational: Bool = false) {
        statusIsError = failed
        if !message.isEmpty && !message.hasSuffix("…") {
            let firstLine = message.components(separatedBy: "\n").first ?? message
            if informational && !failed {
                EagleNotifications.shared.show(title: EagleLocalization.text(en: "Passcode", es: "Código"),
                                               message: firstLine, kind: .information)
            } else {
                EagleNotifications.shared.result(!failed, title: EagleLocalization.text(en: "Passcode", es: "Código"), message: firstLine)
            }
        }
        // Notify on every result, including the same message twice. Keep restore
        // results and detailed failures visible until the next operation.
        statusMessage = keepVisible || message.contains("\n") || message.hasSuffix("…") ? message : ""
    }

    private func failureMessage(_ error: Error) -> String {
        "\(EagleLocalization.text(en: "Error:", es: "Error:")) \(error.localizedDescription)"
    }
}

struct PasscodeKeyButton: View {
    let key: PasscodeKey
    let imageData: Data?
    let onSelect: () -> Void
    
    var body: some View {
        let isCustom = imageData != nil
        return Button(action: onSelect) {
            GeometryReader { geo in
                ZStack {
                    // A chosen picture takes the place of all of the key, not only of its number.
                    Circle()
                        .fill(Color.white.opacity(isCustom ? 0 : 0.12))

                    if let data = imageData,
                       let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(
                                width: geo.size.width,
                                height: geo.size.width
                            )
                            .clipShape(Circle())
                    } else {
                        Text(key.digit)
                            .font(.system(size: geo.size.width * 0.46, weight: .regular))
                            .foregroundStyle(.white)
                    }

                    Circle()
                        .strokeBorder(
                            Color.white.opacity(isCustom ? 0 : 0.12),
                            lineWidth: 1
                        )
                }
                .frame(
                    width: geo.size.width,
                    height: geo.size.width
                )
            }
            .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(PasscodePressStyle(scale: 0.94))
    }
}

private struct PasscodePressStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// How the last thing ended. It stays until the next one, or until it is closed.
private struct PasscodeStatusBanner: View {
    let message: String
    let isError: Bool
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Color.red : Color.green)
            // As tall as what it says, up to five lines: a failure may list every file, and then it scrolls in
            // its place instead of pushing the iPhone out.
            text
                .lineLimit(5)
                .hidden()
                .overlay(alignment: .top) {
                    ViewThatFits(in: .vertical) {
                        text
                        // Also while the screen itself does not scroll.
                        ScrollView { text }.scrollDisabled(false)
                    }
                }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(-13)
            .accessibilityLabel(EagleLocalization.text(en: "Close", es: "Cerrar"))
        }
        .font(.footnote)
        .padding(14)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var text: some View {
        Text(message)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String: @retroactive Identifiable {
    public var id: String { self }
}

struct ImagePicker: UIViewControllerRepresentable {
    @Binding var imageData: Data?
    @Environment(\.dismiss) var dismiss

    func makeUIViewController(
        context: Context
    ) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        
        let picker = PHPickerViewController(
            configuration: config
        )
        
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(
        _ uiViewController: PHPickerViewController,
        context: Context
    ) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: ImagePicker
        init(_ parent: ImagePicker) {
            self.parent = parent
        }
        
        func picker(
            _ picker: PHPickerViewController,
            didFinishPicking results: [PHPickerResult]
        ) {
            parent.dismiss()
            guard let result = results.first else { return }
            result.itemProvider.loadObject( ofClass: UIImage.self ) {
                [weak self] object, error in
                guard let image = object as? UIImage else { return }
                guard let self else { return }
                let resized = self.resizeImage(
                    image,
                    targetHeight: 202
                )
                if let pngData = resized.pngData() {
                    DispatchQueue.main.async {
                        self.parent.imageData = pngData
                    }
                }
            }
        }

        func resizeImage(
            _ image: UIImage,
            targetHeight: CGFloat
        ) -> UIImage {
            let scale = targetHeight / image.size.height
            let newWidth = image.size.width * scale
            let newSize = CGSize(
                width: newWidth,
                height: targetHeight
            )
            
            let renderer = UIGraphicsImageRenderer( size: newSize )
            return renderer.image { _ in
                image.draw(
                    in: CGRect(
                        origin: .zero,
                        size: newSize
                    )
                )
            }
        }
    }
}
