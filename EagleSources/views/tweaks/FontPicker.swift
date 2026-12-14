//
//  FontPicker.swift
//  Eagle
//
//  Created by ruter on 28.03.26.
//

import SwiftUI
import Foundation
import CoreText
import UIKit
import UniformTypeIdentifiers
import Combine

enum styletarget: String, CaseIterable {
    case standard = "Standard"
    case mono = "Mono"
    case italic = "Italic"

    var path: String {
        switch self {
            case .standard: return EagleFontTargets.standard
            case .mono: return EagleFontTargets.mono
            case .italic: return EagleFontTargets.italic
        }
    }
}

struct FontPicker: View {
    @ObservedObject var access: EagleFontAccess
    @State private var showimporter = false
    private let fontLibrary = EagleImportedFontLibrary()
    @State private var customfonts: [EagleImportedFont] = EagleImportedFontLibrary().load()
    @StateObject private var repostore = EagleFontRepositoryStore()
    @State private var showrepomgr = false
    @AppStorage("eagle.fonts.selectedTarget")
    private var selectedTarget: styletarget = .standard
    @State private var searchText = ""
    @State private var pendingFontRemoval: EagleImportedFont?
    @State private var fontRemovalError: String?
    private let emojipath = EagleFontTargets.emoji

    private var normalizedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredCustomFonts: [EagleImportedFont] {
        guard !normalizedSearch.isEmpty else { return customfonts }
        return customfonts.filter { matchesSearch($0.name) }
    }

    private var hasCatalogMatch: Bool {
        repostore.repos.contains { repo in
            guard let data = repo.data else { return false }
            return !filtered(data.fonts).isEmpty || !filtered(data.emojis).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if repostore.repos.isEmpty {
                        Text("No repos added yet.")
                            .foregroundColor(.secondary)
                    }
                }

                ForEach(repostore.repos) { repo in
                    if let repodata = repo.data {
                        let fonts = filtered(repodata.fonts)
                        if !fonts.isEmpty {
                            Section {
                                ForEach(fonts) { font in
                                    repofontrow(access: access, repo: repodata, font: font, repostore: repostore)
                                }
                            } header: {
                                Text(repodata.name)
                            }
                        }
                    } else {
                        Section {
                            HStack {
                                Text(EagleLocalization.text(en: "Loading…", es: "Cargando…"))
                                Spacer()

                                if repo.isloading {
                                    ProgressView()
                                } else if let error = repo.error {
                                    Text(error)
                                        .font(.caption)
                                        .foregroundColor(.orange)
                                }
                            }
                        } header: {
                            Text(repo.url)
                        }
                    }
                }

                ForEach(repostore.repos) { repo in
                    if let repodata = repo.data {
                        let emojis = filtered(repodata.emojis)
                        if !emojis.isEmpty {
                            Section {
                                ForEach(emojis) { emoji in
                                    repoemojirow(access: access, repo: repodata, emoji: emoji, repostore: repostore, emojipath: emojipath)
                                }
                            } header: {
                                Text("Emojis — \(repodata.name)")
                            }
                        }
                    }
                }

                if !normalizedSearch.isEmpty &&
                    !hasCatalogMatch &&
                    filteredCustomFonts.isEmpty {
                    Section {
                        Label(
                            EagleLocalization.text(
                                en: "No matching fonts or emoji",
                                es: "No hay fuentes ni emojis coincidentes"
                            ),
                            systemImage: "magnifyingglass"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
	                
                Section {
                    Picker(
                        EagleLocalization.text(
                            en: "Target for imported fonts",
                            es: "Destino de fuentes importadas"
                        ),
                        selection: $selectedTarget
                    ) {
                        ForEach(styletarget.allCases, id: \.self) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 5)

                    if !filteredCustomFonts.isEmpty {
                        ForEach(filteredCustomFonts) { font in
                            Button {
                                if !FileManager.default.fileExists(atPath: font.path) {
                                    access.record("custom font missing: \(font.name)")
                                    customfonts.removeAll { $0.name == font.name }
                                    fontLibrary.save(customfonts)
                                    return
                                }
                                guard EagleFontRepositoryTransport.isFont(at: URL(fileURLWithPath: font.path)) else {
                                    access.record("Selected file is not a readable font")
                                    EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: EagleLocalization.text(en: "The selected file is not a readable font.", es: "El archivo seleccionado no es una fuente válida."))
                                    return
                                }
                                let success = access.write(target: selectedTarget.path, source: font.path)
                                success ? access.record("font changed to \(font.name)") : access.record("failed to change font")
                                EagleNotifications.shared.result(success, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: success
                                    ? EagleLocalization.text(en: "Font applied", es: "Fuente aplicada")
                                    : EagleLocalization.text(en: "Could not apply the font", es: "No se pudo aplicar la fuente"))
                            } label: {
                                Text(font.name)
                                    .font(viewfontfile(path: font.path, size: 17))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityLabel(font.name)
                            .accessibilityHint(EagleLocalization.text(
                                en: "Applies this font to the selected target style.",
                                es: "Aplica esta fuente al estilo de destino seleccionado."
                            ))
                            .accessibilityAction(named: EagleLocalization.text(
                                en: "Remove from library",
                                es: "Quitar de la biblioteca"
                            )) {
                                pendingFontRemoval = font
                            }
                            .swipeActions(allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingFontRemoval = font
                                } label: {
                                    Label(
                                        EagleLocalization.text(en: "Remove", es: "Quitar"),
                                        systemImage: "trash"
                                    )
                                }
                            }
                        }
                    }
                    
                    Button(EagleLocalization.text(en: "Import Font", es: "Importar fuente")) {
                        showimporter = true
                    }
                } header: {
                    Text(EagleLocalization.text(en: "Imported fonts", es: "Fuentes importadas"))
                } footer: {
                    Text(EagleLocalization.text(
                        en: "Some custom fonts may not work everywhere. Removing a font from this library does not restore a font that is already applied.",
                        es: "Algunas fuentes pueden no funcionar en todas partes. Quitar una fuente de esta biblioteca no restaura una fuente que ya esté aplicada."
                    ))
                }
                
                Section {
                    Text(globallogger.logs.last ?? "No logs yet")
                        .font(.system(size: 13, design: .monospaced))
                    
                    Button("Respring") {
                        access.requestRespring()
                    }
                }
            }
            .navigationTitle("Font Overwrite")
            .searchable(
                text: $searchText,
                prompt: EagleLocalization.text(
                    en: "Search fonts or emoji",
                    es: "Buscar fuentes o emojis"
                )
            )
            .task {
                await repostore.refreshrepos()
            }
            .fileImporter(
                isPresented: $showimporter,
                allowedContentTypes: [.font],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let importurl = urls.first {
                    importfont(importurl)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showrepomgr = true
                    } label: {
                        Image(systemName: "shippingbox")
                    }
                    .accessibilityLabel(EagleLocalization.text(
                        en: "Manage font repositories",
                        es: "Administrar repositorios de fuentes"
                    ))
                }
            }
            .sheet(isPresented: $showrepomgr) {
                FontRepoView(repostore: repostore)
            }
            .confirmationDialog(
                removalConfirmationTitle,
                isPresented: Binding(
                    get: { pendingFontRemoval != nil },
                    set: { if !$0 { pendingFontRemoval = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(
                    EagleLocalization.text(en: "Remove from Library", es: "Quitar de la biblioteca"),
                    role: .destructive
                ) {
                    if let font = pendingFontRemoval {
                        removeImportedFont(font)
                    }
                    pendingFontRemoval = nil
                }
                Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                    pendingFontRemoval = nil
                }
            } message: {
                Text(EagleLocalization.text(
                    en: "This deletes Eagle's imported copy. It does not restore a font that is already applied.",
                    es: "Esto elimina la copia importada de Eagle. No restaura una fuente que ya esté aplicada."
                ))
            }
            .alert(
                EagleLocalization.text(en: "Font Library Error", es: "Error de la biblioteca de fuentes"),
                isPresented: Binding(
                    get: { fontRemovalError != nil },
                    set: { if !$0 { fontRemovalError = nil } }
                )
            ) {
                Button("OK") { fontRemovalError = nil }
            } message: {
                Text(fontRemovalError ?? "")
            }
        }
    }

    private var removalConfirmationTitle: String {
        guard let font = pendingFontRemoval else {
            return EagleLocalization.text(en: "Remove imported font?", es: "¿Quitar fuente importada?")
        }
        return EagleLocalization.text(
            en: "Remove “\(font.name)” from the library?",
            es: "¿Quitar “\(font.name)” de la biblioteca?"
        )
    }

    private func filtered(_ items: [EagleFontRepoAsset]) -> [EagleFontRepoAsset] {
        guard !normalizedSearch.isEmpty else { return items }
        return items.filter { matchesSearch($0.name) }
    }

    private func matchesSearch(_ value: String) -> Bool {
        value.range(
            of: normalizedSearch,
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        ) != nil
    }
    
    func importfont(_ url: URL) {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        do {
            customfonts = try fontLibrary.importFont(url, into: customfonts)
        } catch {
            fontRemovalError = error.localizedDescription
        }
    }

    private func removeImportedFont(_ font: EagleImportedFont) {
        do {
            customfonts = try fontLibrary.remove(font, from: customfonts)
        } catch EagleImportedFontLibrary.RemovalError.outsideLibrary {
            fontRemovalError = EagleLocalization.text(
                en: "Eagle refused to remove a file outside the imported-font folder.",
                es: "Eagle rechazó borrar un archivo fuera de la carpeta de fuentes importadas."
            )
        } catch {
            fontRemovalError = error.localizedDescription
        }
    }
    
}

private func viewfontfile(path: String, size: CGFloat) -> Font {
    let fileurl = URL(fileURLWithPath: path)

    if let data = try? EagleFontRepositoryTransport.readBoundedData(
        at: fileurl, maximumBytes: EagleFontRepositoryTransport.maximumFontBytes
    ) as CFData,
       let provider = CGDataProvider(data: data),
       let cgFont = CGFont(provider) {

        let ctFont = CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
        let uiFont = ctFont as UIFont
        return Font(uiFont)
    }

    return .system(size: size)
}

struct repofontrow: View {
    @ObservedObject var access: EagleFontAccess
    let repo: EagleFontRepoData
    let font: EagleFontRepoAsset
    @ObservedObject var repostore: EagleFontRepositoryStore

    var body: some View {
        let localurl = EagleFontRepositoryStore.localFontURL(repo: repo, font: font)
        let iddownloaded = localurl.map { FileManager.default.fileExists(atPath: $0.path) } ?? false

        Button {
            if iddownloaded, let localurl {
                guard !repostore.requiresIOSPreparation(font) else {
                    EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: EagleLocalization.text(en: "This upstream font needs iOS preparation before it can replace a system font. Your current font was kept.", es: "Esta fuente original necesita preparación para iOS antes de reemplazar una fuente del sistema. Se conservó tu fuente actual."))
                    return
                }
                guard repostore.isValidFont(at: localurl, for: font) else {
                    Task { await repostore.dlfont(font, repo: repo) }
                    return
                }
                let success = access.write(
                    target: EagleFontTargets.standard,
                    source: localurl.path
                )
                success ? access.record("font changed to \(font.name)") : access.record("failed to change font")
                EagleNotifications.shared.result(success, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: success
                    ? EagleLocalization.text(en: "Font applied", es: "Fuente aplicada")
                    : EagleLocalization.text(en: "Could not apply the font", es: "No se pudo aplicar la fuente"))
            } else {
                Task {
                    await repostore.dlfont(font, repo: repo)
                }
            }
        } label: {
            HStack {
                Text(font.name)
                    .font(iddownloaded && localurl != nil
                        ? viewfontfile(path: localurl!.path, size: 17)
                        : .system(size: 17))
                if repostore.requiresIOSPreparation(font) {
                    Text(EagleLocalization.text(en: "Requires iOS preparation", es: "Requiere preparación para iOS"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if repostore.downloading.contains(font.url) {
                    ProgressView()
                }
            }
        }
    }
}

private struct repoemojirow: View {
    @ObservedObject var access: EagleFontAccess
    let repo: EagleFontRepoData
    let emoji: EagleFontRepoAsset
    @ObservedObject var repostore: EagleFontRepositoryStore
    let emojipath: String

    var body: some View {
        let localurl = EagleFontRepositoryStore.localEmojiURL(repo: repo, emoji: emoji)
        let isdownloaded = localurl.map { FileManager.default.fileExists(atPath: $0.path) } ?? false

        Button {
            if isdownloaded, let localurl {
                guard !repostore.requiresIOSPreparation(emoji) else {
                    EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: EagleLocalization.text(en: "This upstream font needs iOS preparation before it can replace a system font. Your current font was kept.", es: "Esta fuente original necesita preparación para iOS antes de reemplazar una fuente del sistema. Se conservó tu fuente actual."))
                    return
                }
				guard localurl.pathExtension.lowercased() == "ttc" else {
                access.record("emoji font must be .ttc, got .\(localurl.pathExtension)")
            		return
        		}
                guard repostore.isValidFont(at: localurl, for: emoji) else {
                    Task { await repostore.dlemoji(emoji, repo: repo) }
                    return
                }
                let success = access.write(target: emojipath, source: localurl.path)
                success ? access.record("emoji changed to \(emoji.name)") : access.record("failed to change emojis")
                EagleNotifications.shared.result(success, title: EagleLocalization.text(en: "Emoji", es: "Emoji"), message: success
                    ? EagleLocalization.text(en: "Emoji applied", es: "Emoji aplicados")
                    : EagleLocalization.text(en: "Could not apply the emoji", es: "No se pudieron aplicar los emoji"))
            } else {
                Task { await repostore.dlemoji(emoji, repo: repo) }
            }
        } label: {
            HStack {
                Text(emoji.name)
				if let remoteurl = URL(string: emoji.url),
           			remoteurl.pathExtension.lowercased() != "ttc" {
            		Text("not .ttc")
                	.font(.caption2)
                	.foregroundColor(.red)
                	.padding(.horizontal, 5)
                	.padding(.vertical, 2)
                	.background(Color.red.opacity(0.1))
                	.clipShape(Capsule())
        		}
                Spacer()
                if repostore.downloading.contains(emoji.url) {
                    ProgressView()
                }
            }
        }
    }
}

struct FontRepoView: View {
    @ObservedObject var repostore: EagleFontRepositoryStore
    @State private var showaddrepo = false
    @State private var newrepourl = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(repostore.repos) { repo in
                        HStack {
                            if let iconurl = repo.data?.icon, let iconimgurl = URL(string: iconurl) {
                                AsyncImage(url: iconimgurl) { image in
                                    image
                                        .resizable()
                                        .scaledToFill()
                                } placeholder: {
                                    ProgressView()
                                }
                                .frame(width: 32, height: 32)
                                .clipShape(Circle())
                            } else {
                                ProgressView()
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.data?.name ?? repo.url)
                                    .font(.headline)
                                if let author = repo.data?.author, !author.isEmpty {
                                    Text(author)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if repo.isloading {
                                ProgressView()
                            } else if let error = repo.error {
                                Text(error)
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            } else if !repostore.isDefaultRepo(repo.url) {
                                Button(role: .destructive) {
                                    repostore.removerepo(repo.url)
                                } label: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                        .swipeActions {
                            if !repostore.isDefaultRepo(repo.url) {
                                Button(role: .destructive) {
                                    repostore.removerepo(repo.url)
                                } label: {
                                    Text("Remove")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Repos")
                } footer: {
                    if let guideURL = Bundle.main.url(forResource: "EagleFontRepositoryGuide", withExtension: "txt") {
                        ShareLink(item: guideURL) {
                            Text(EagleLocalization.text(en: "Font repository guide", es: "Guía de repositorios de fuentes"))
                        }
                    }
                }
            }
            .navigationTitle("Font Repos")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        newrepourl = ""
                        showaddrepo = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Task { await repostore.refreshrepos() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .alert("Add Font Repo", isPresented: $showaddrepo) {
                TextField("URL:", text: $newrepourl)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Button("Add") {
                    Task { await repostore.addrepo(newrepourl) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Example: \n\(repostore.defaultRepoURL)")
            }
        }
    }
}
