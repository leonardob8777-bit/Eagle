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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedKeys: [String: Data] = [:]
    @State private var showImagePicker: String?
    @State private var showFilePicker = false
    @State private var processing = false
    @State private var statusMessage: String = ""
    @State private var statusIsError = false
    @State private var showRestoreConfirmation = false
    @State private var styleLoadID = UUID()
    @State private var loadedStyleName: String?
    @State private var openedStyle: PasscodeGalleryTheme?
    @ObservedObject private var styleGallery = EaglePasscodeGalleryStore.shared
    @ObservedObject private var likes = EagleLikes.shared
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
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                lockScreenPreview

                if passcodeThemeManager.isApplying {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(passcodeThemeManager.message)
                                .font(.footnote.weight(.medium))
                            Spacer()
                            Text("\(Int(passcodeThemeManager.progress * 100))%")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: passcodeThemeManager.progress, total: 1.0)
                    }
                    .eagleHeaderCard()
                }

                if !statusMessage.isEmpty {
                    PasscodeStatusBanner(message: statusMessage, isError: statusIsError)
                }

                stylesCarousel
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .padding(.bottom, 24)
        }
        // Keep Restore visible beside Apply so a user can return to Eagle's saved
        // digit images without hunting through the overflow menu.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EagleApplyBar(ready: access.isReady) {
                if !selectedKeys.isEmpty {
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
                    Label(
                        EagleLocalization.text(en: "Restore saved digit images", es: "Restaurar imágenes guardadas"),
                        systemImage: "arrow.uturn.backward"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleSecondaryButtonStyle())
                .disabled(processing || passcodeThemeManager.isApplying)
                .accessibilityIdentifier("eagle-passcode-restore-original")
            }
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
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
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
        .sheet(item: $openedStyle) { theme in
            PasscodeStyleSheet(theme: theme, gallery: styleGallery, access: access) {
                Task { await useStyle(theme) }
            }
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [UTType(filenameExtension: "passthm") ?? .zip, .zip],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .task {
            if let url = initialImportURL {
                importPassthmFile(url: url)
            }
        }
        .task {
            if styleGallery.themes.isEmpty {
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

    /// The keypad as the lock screen shows it, on a complete iPhone: the loaded style's digits on
    /// Eagle's dark backdrop. Each digit can still be replaced on its own by tapping it.
    private var lockScreenPreview: some View {
        VStack(spacing: 14) {
            EagleDeviceFrame {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let key = width * 0.21
                    ZStack {
                        PasscodePreviewBackdrop(reduceMotion: reduceMotion)
                        VStack(spacing: 0) {
                            Text(EagleLocalization.text(en: "Enter Passcode", es: "Introduce el código"))
                                .font(.system(size: width * 0.068))
                                .foregroundStyle(.white)
                                .padding(.top, proxy.size.height * 0.2)
                            HStack(spacing: width * 0.045) {
                                ForEach(0..<6, id: \.self) { _ in
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1)
                                        .frame(width: width * 0.036, height: width * 0.036)
                                }
                            }
                            .padding(.top, width * 0.05)
                            .accessibilityHidden(true)

                            LazyVGrid(
                                columns: Array(repeating: GridItem(.fixed(key), spacing: width * 0.07), count: 3),
                                spacing: width * 0.045
                            ) {
                                ForEach(Array(passcodeKeyLayout.enumerated()), id: \.offset) { _, keyId in
                                    if let keyId, let digit = passcodeKeyMap[keyId] {
                                        PasscodeKeyButton(
                                            key: digit,
                                            imageData: selectedKeys[digit.id],
                                            onSelect: { showImagePicker = digit.id }
                                        )
                                        .disabled(processing || passcodeThemeManager.isApplying)
                                    } else {
                                        Color.clear.frame(width: key, height: key)
                                    }
                                }
                            }
                            .padding(.top, width * 0.1)

                            Spacer(minLength: 0)

                            HStack {
                                Text(EagleLocalization.text(en: "Emergency", es: "Emergencia"))
                                Spacer()
                                Text(EagleLocalization.text(en: "Cancel", es: "Cancelar"))
                            }
                            .font(.system(size: width * 0.052))
                            .foregroundStyle(.white)
                            .padding(.horizontal, width * 0.11)
                            .padding(.bottom, proxy.size.height * 0.05)
                            .accessibilityHidden(true)
                        }

                        // The Dynamic Island, so the preview reads as a real iPhone.
                        Capsule(style: .continuous)
                            .fill(Color.black)
                            .frame(width: width * 0.31, height: width * 0.09)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, width * 0.035)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: 220)
            .environment(\.colorScheme, .dark)

            VStack(spacing: 2) {
                Text(loadedStyleName ?? EagleLocalization.text(en: "Your passcode", es: "Tu código"))
                    .font(.headline)
                Text(EagleLocalization.text(en: "Tap a number to replace it", es: "Toca un número para cambiarlo"))
                    .font(.caption)
                    .opacity(0.6)
            }
            .multilineTextAlignment(.center)
            .eagleBackdropText()
        }
        .frame(maxWidth: .infinity)
    }

    /// Eagle's styles at hand: a row of complete iPhones, each opening its sheet, and the gallery.
    @ViewBuilder
    private var stylesCarousel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(EagleLocalization.text(en: "Eagle styles", es: "Estilos Eagle"))
                    .font(.title3.weight(.bold))
                Spacer()
                NavigationLink {
                    PasscodeExploreView(access: access) { url in
                        let id = url.deletingPathExtension().lastPathComponent
                        importPassthmFile(url: url, styleName: styleGallery.themes.first { $0.id == id }?.displayName)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(EagleLocalization.text(en: "See all", es: "Ver todos"))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .eagleBackdropText()
            .padding(.horizontal, 2)

            if styleGallery.themes.isEmpty {
                HStack(spacing: 10) {
                    if styleGallery.isLoading {
                        EagleMarkSpinner(size: 18, color: .secondary)
                    }
                    Text(styleGallery.isLoading
                        ? EagleLocalization.text(en: "Loading styles…", es: "Cargando estilos…")
                        : EagleLocalization.text(en: "Styles could not be loaded.", es: "No se pudieron cargar los estilos."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .eagleHeaderCard()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        // Most liked first, with the same like button and HOT tag as the gallery.
                        let themes = likes.sortedByLikes(styleGallery.themes, .passcode, id: \.id)
                        let hotID = likes.hottest(.passcode, among: themes.map(\.id))
                        let favoriteIDs = EaglePasscodeFavorites.decode(favoriteStyleIDsJSON)
                        ForEach(themes) { theme in
                            PasscodeStyleThumbnail(
                                theme: theme,
                                previewURL: styleGallery.previewURL(for: theme),
                                isDownloading: styleGallery.isDownloading(theme),
                                isFavorite: favoriteIDs.contains(theme.id),
                                isSelected: theme.displayName == loadedStyleName,
                                isHot: theme.id == hotID,
                                onLike: { toggleStyleLike(theme) },
                                onOpen: { openedStyle = theme }
                            )
                            .frame(width: 86)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                }
                .padding(.horizontal, -18)
            }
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

    private func useStyle(_ theme: PasscodeGalleryTheme) async {
        guard !processing && !passcodeThemeManager.isApplying else { return }
        let requestID = UUID()
        styleLoadID = requestID
        do {
            let url = try await styleGallery.downloadAndImport(theme)
            guard styleLoadID == requestID, !processing && !passcodeThemeManager.isApplying else { return }
            importPassthmFile(url: url, styleName: theme.displayName)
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
    
    func importPassthmFile(url: URL, styleName: String? = nil) {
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
                    processing = false
                    showStatus(EagleLocalization.text(
                        en: "Imported \(extractedKeys.count) digits.",
                        es: "Se importaron \(extractedKeys.count) números."
                    ))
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
            guard let basePath = EaglePasscodeTelephonyCache.resolve(record: access.record) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo."), failed: true, keepVisible: true)
                }
                return
            }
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
                    passcodeThemeManager.message = EagleLocalization.text(en: "Done", es: "Listo")
                    showStatus(access.isAlternativeSelected ? EagleLocalization.text(
                        en: "The digit files were written and read back. Confirm their visible appearance on the device.",
                        es: "Se escribieron y releyeron los archivos de los números. Confirma su apariencia visible en el dispositivo."
                    ) : EagleLocalization.text(
                        en: "The style was applied successfully.", es: "El estilo se aplicó correctamente."
                    ), keepVisible: true)
                } else {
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
            guard let basePath = access.restoreCachePath(record: access.record) else {
                DispatchQueue.main.async {
                    showStatus(EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo."), failed: true, keepVisible: true)
                }
                return
            }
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
                try passcodeThemeManager.restoreAll(basePath: basePath, verifiedTargets: verifiedTargets) { msg in
                    access.record(msg)
                }
                DispatchQueue.main.async {
                    access.finishRecoveryIfComplete()
                    passcodeThemeManager.progress = 1
                    selectedKeys.removeAll()
                    loadedStyleName = nil
                    showStatus(access.isAlternativeSelected ? EagleLocalization.text(
                        en: "The saved digit files were restored and read back. Confirm their visible appearance on the device.",
                        es: "Se restauraron y releyeron los archivos guardados de los números. Confirma su apariencia visible en el dispositivo."
                    ) : EagleLocalization.text(
                        en: "Saved digit images restored.", es: "Se restauraron las imágenes guardadas de los números."
                    ), keepVisible: true)
                }
            } catch {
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

    private func showStatus(_ message: String, failed: Bool = false, keepVisible: Bool = false) {
        statusIsError = failed
        if !message.isEmpty && !message.hasSuffix("…") {
            let firstLine = message.components(separatedBy: "\n").first ?? message
            EagleNotifications.shared.result(!failed, title: EagleLocalization.text(en: "Passcode", es: "Código"), message: firstLine)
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
                    Circle()
                        .fill(Color.white.opacity(0.12))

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

private struct PasscodePreviewBackdrop: View {
    var reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 0.10
            let breath = 0.5 + 0.5 * sin(phase * 1.3)

            ZStack {
                Color.black
                RadialGradient(
                    colors: [Color.purple.opacity(0.30 + 0.10 * breath), .clear],
                    center: UnitPoint(
                        x: CGFloat(0.30 + 0.14 * cos(phase)),
                        y: CGFloat(0.26 + 0.10 * sin(phase * 0.9))
                    ),
                    startRadius: 4,
                    endRadius: 280
                )
                RadialGradient(
                    colors: [Color(red: 0.28, green: 0.20, blue: 0.55).opacity(0.36), .clear],
                    center: UnitPoint(
                        x: CGFloat(0.74 + 0.12 * cos(phase * 0.8 + 1.6)),
                        y: CGFloat(0.78 + 0.10 * sin(phase * 1.1 + 0.5))
                    ),
                    startRadius: 4,
                    endRadius: 320
                )
            }
        }
    }
}

private struct PasscodeStatusBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(isError ? Color.red : Color.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            (isError ? Color.red : Color.green).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((isError ? Color.red : Color.green).opacity(0.22), lineWidth: 1)
        )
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
