//
//  PasscodeView.swift
//  lara
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Compression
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
    @State private var loadedStyleName: String?
    @State private var openedStyle: PasscodeGalleryTheme?
    @ObservedObject private var styleGallery = PasscodeGalleryManager.shared
    @ObservedObject private var likes = EagleLikes.shared
    @AppStorage(EaglePasscodeFavorites.storageKey) private var favoriteStyleIDsJSON = "[]"
    
    @ObservedObject private var passcodeThemeManager = EaglePasscodeThemeManager.shared
    
    let initialImportURL: URL?
    
    init(access: EaglePasscodeScreenAccess, initialImportURL: URL? = nil) {
        self.access = access
        self.initialImportURL = initialImportURL
    }
    
    let telephonyOptions = [
        "TelephonyUI-15",
        "TelephonyUI-14",
        "TelephonyUI-13",
        "TelephonyUI-12",
        "TelephonyUI-11",
        "TelephonyUI-10",
        "TelephonyUI-9",
        "TelephonyUI-8"
    ]
    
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
                    PasscodeStatusBanner(message: statusMessage)
                }

                stylesCarousel
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .padding(.bottom, 24)
        }
        // Apply stays fixed at the bottom once the iPhone is ready. Before that, Prepare is offered
        // inside each style; here it shows only when the user changed keys by hand.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if access.isReady || !selectedKeys.isEmpty {
                EagleApplyBar(ready: access.isReady) {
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
                        !access.isReady
                    )
                }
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
                    .disabled(selectedKeys.isEmpty)

                    Button(role: .destructive) {
                        restoreTheme()
                    } label: {
                        Label(
                            EagleLocalization.text(
                                en: "Restore original digits",
                                es: "Restaurar números originales"
                            ),
                            systemImage: "arrow.uturn.backward"
                        )
                    }
                    .disabled(processing || passcodeThemeManager.isApplying || !access.isReady)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
            }
        }
        .sheet(item: $showImagePicker) { keyId in
            ImagePicker(imageData: $selectedKeys[keyId])
        }
        // Results arrive as an Eagle notification, as on every other screen. Progress ("…") stays
        // on the page, and so do errors with details, which do not fit in a notification.
        .onChange(of: statusMessage) { message in
            guard !message.isEmpty, !message.hasSuffix("…") else { return }
            let failed = message.hasPrefix("Error")
            let firstLine = message.components(separatedBy: "\n").first ?? message
            let short = failed ? String(firstLine.dropFirst("Error:".count)).trimmingCharacters(in: .whitespaces) : firstLine
            EagleNotifications.shared.result(!failed, title: EagleLocalization.text(en: "Passcode", es: "Código"), message: short)
            if !message.contains("\n") { statusMessage = "" }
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
                        ProgressView()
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
        do {
            let url = try await styleGallery.downloadAndImport(theme)
            importPassthmFile(url: url, styleName: theme.displayName)
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importPassthmFile(url: url)
        case .failure(let error):
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }
    
    func importPassthmFile(url: URL, styleName: String? = nil) {
        let name = styleName ?? url.deletingPathExtension().lastPathComponent
        processing = true
        statusMessage = EagleLocalization.text(en: "Importing style…", es: "Importando estilo…")
        
        DispatchQueue.global(qos: .userInitiated).async {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            
            do {
                let data = try Data(contentsOf: url)
                let tempDir =
                    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer {
                    try? FileManager.default.removeItem(at: tempDir)
                }
                
                let zipPath = tempDir.appendingPathComponent("theme.zip")
                try data.write(to: zipPath)
                try EagleThemeArchiveExtractor.extract(
                    at: zipPath,
                    to: tempDir,
                    archiveLog: EagleAppDiagnostics.log,
                    log: { EagleAppDiagnostics.log("(zip) " + $0) }
                )
                
                let extractedKeys = try findAndExtractImages(from: tempDir)
                
                DispatchQueue.main.async {
                    for (keyId, imageData) in extractedKeys {
                        selectedKeys[keyId] = imageData
                    }
                    if !extractedKeys.isEmpty { loadedStyleName = name }
                    processing = false
                    statusMessage = EagleLocalization.text(
                        en: "Imported \(extractedKeys.count) digits.",
                        es: "Se importaron \(extractedKeys.count) números."
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = "Error: \(error.localizedDescription)"
                }
            }
        }
    }
    
    struct ZipEntry {
        let compressionMethod: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let nameLength: Int
        let extraLength: Int
    }

    func readLocalFileEntry(
        data: Data,
        offset: Int
    ) -> ZipEntry? {
        guard offset + 30 <= data.count else { return nil }
        let compressionMethod = data.subdata(in: offset + 8..<offset + 10).withUnsafeBytes { $0.load(as: UInt16.self) }
        let compressedSize = Int(data.subdata(in: offset + 18..<offset + 22).withUnsafeBytes { $0.load(as: UInt32.self) })
        let uncompressedSize = Int(data.subdata(in: offset + 22..<offset + 26).withUnsafeBytes { $0.load(as: UInt32.self) })
        let nameLength = Int(data.subdata(in: offset + 26..<offset + 28).withUnsafeBytes { $0.load(as: UInt16.self) })
        let extraLength = Int(data.subdata(in: offset + 28..<offset + 30).withUnsafeBytes { $0.load(as: UInt16.self) })

        return ZipEntry(
            compressionMethod: compressionMethod,
            compressedSize: compressedSize,
            uncompressedSize: uncompressedSize,
            nameLength: nameLength,
            extraLength: extraLength
        )
    }
    
    func decompress(
        deflate data: Data,
        originalSize: Int
    ) -> Data? {
        guard originalSize > 0 else { return Data() }
        let destinationBuffer = UnsafeMutablePointer<UInt8>
            .allocate(capacity: originalSize)
        defer { destinationBuffer.deallocate() }
        
        let result = data.withUnsafeBytes { (sourceBuffer: UnsafeRawBufferPointer) -> Int in
            guard let baseAddress = sourceBuffer.baseAddress else { return 0 }
            return compression_decode_buffer(
                destinationBuffer,
                originalSize,
                baseAddress.assumingMemoryBound(to: UInt8.self),
                data.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        
        return result == originalSize ? Data(bytes: destinationBuffer, count: originalSize) : nil
    }
    
    func findAndExtractImages(from directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let fileManager = FileManager.default
        
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return result }
        
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == "png" || ext == "jpg" || ext == "jpeg" else { continue }
            
            let filename = fileURL.lastPathComponent.lowercased()
            let fullPath = fileURL.path.lowercased()
            
            if let keyId =
                matchFilenameToKey(filename) ??
                matchFilenameToKey(fullPath) {
                if let imageData = try? Data(contentsOf: fileURL) {
                    result[keyId] = imageData
                }
            }
        }
        
        return result
    }
    
    func matchFilenameToKey(_ filename: String) -> String? {
        EaglePasscodeDigitFilename.digit(in: filename)
    }
    
    func applyTheme() {
        guard access.isReady else {
            statusMessage = EagleLocalization.text(en: "Error: prepare Eagle first.", es: "Error: prepara el acceso de Eagle primero.")
            return
        }

        processing = true
        statusMessage = ""

        DispatchQueue.global(qos: .userInitiated).async {
            guard let basePath = resolveTelephonyBasePath() else {
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo.")
                }
                return
            }

            let fm = FileManager.default
            guard let enumerator = fm.enumerator(atPath: basePath) else {
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = EagleLocalization.text(en: "Error: the current digits could not be located.", es: "Error: no se pudieron localizar los números actuales.")
                }
                return
            }

            var targets: [String: [String]] = [:]

            for case let file as String in enumerator {
                let lower = file.lowercased()
                guard lower.hasSuffix(".png") else { continue }

                if let digit = EaglePasscodeDigitFilename.digit(in: file) {
                    targets[digit, default: []].append("\(basePath)/\(file)")
                }
            }

            let total = max(Double(selectedKeys.count), 1.0)
            var successCount = 0
            var failCount = 0
            var errors: [String] = []

            DispatchQueue.main.async {
                passcodeThemeManager.isApplying = true
                passcodeThemeManager.progress = 0
                passcodeThemeManager.message = EagleLocalization.text(en: "Preparing style…", es: "Preparando estilo…")
            }

            defer {
                DispatchQueue.main.async {
                    processing = false
                    passcodeThemeManager.isApplying = false
                }
            }

            for (index, item) in selectedKeys.enumerated() {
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
                            try passcodeThemeManager.applyImage(data: imageData, to: path)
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
                    statusMessage = EagleLocalization.text(en: "The style was applied successfully.", es: "El estilo se aplicó correctamente.")
                } else {
                    passcodeThemeManager.message = EagleLocalization.text(en: "Finished with errors", es: "Terminado con errores")
                    statusMessage = EagleLocalization.text(
                        en: "Error: \(successCount) files were applied and \(failCount) failed.\n\n\(errors.joined(separator: "\n"))",
                        es: "Error: se aplicaron \(successCount) archivos y fallaron \(failCount).\n\n\(errors.joined(separator: "\n"))"
                    )
                }
            }
        }
    }

    func resolveTelephonyBasePath() -> String? {
        for version in telephonyOptions {
            let path = "/var/mobile/Library/Caches/\(version)"

            if sbxdirExists(path: path) {
                access.record("TelephonyUI cache: \(path)")
                return path
            }
        }
        
        return nil
    }

    func sbxdirExists(path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(
            atPath: path,
            isDirectory: &isDir
        ) && isDir.boolValue
    }
    
    func restoreTheme() {
        guard access.isReady else {
            statusMessage = EagleLocalization.text(en: "Error: prepare Eagle first.", es: "Error: prepara el acceso de Eagle primero.")
            return
        }
        processing = true
        statusMessage = ""

        DispatchQueue.global(qos: .userInitiated).async {
            guard let basePath = resolveTelephonyBasePath() else {
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = EagleLocalization.text(en: "Error: the passcode interface was not found on this device.", es: "Error: no se encontró la interfaz del código en este dispositivo.")
                }
                return
            }

            do {
                try passcodeThemeManager.restoreAll(basePath: basePath) { msg in
                    access.record(msg)
                }
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = EagleLocalization.text(en: "The original digits were restored.", es: "Se restauraron los números originales.")
                }
            } catch {
                DispatchQueue.main.async {
                    processing = false
                    statusMessage = "Error: \(error.localizedDescription)"
                }
            }
        }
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

    private var isError: Bool { message.hasPrefix("Error") }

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
