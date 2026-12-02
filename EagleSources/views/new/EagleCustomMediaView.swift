import AVFoundation
import Combine
import PhotosUI
import SwiftUI
import UIKit

/// A local editor for the two existing Gallery surfaces. It never calls a
/// native effect executor; the Gallery's existing Apply/Restore controls own
/// those operations and their verification.
struct EagleCustomMediaView: View {
    let surface: EagleCustomMediaSurface

    @ObservedObject private var library = EagleCustomMediaLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var playback = EagleCustomMediaPlayback()
    @State private var pickerSelection: PhotosPickerItem?
    @State private var selectedID: UUID?
    @State private var draftEdit = EagleCustomMediaEdit()
    @State private var importing = false
    @State private var showDeleteConfirmation = false
    @State private var status: String?

    private var savedAssets: [EagleCustomMediaAsset] {
        library.items.filter { $0.surface == surface }
    }

    private var selectedAsset: EagleCustomMediaAsset? {
        savedAssets.first(where: { $0.id == selectedID }) ?? savedAssets.first
    }

    private var title: String {
        surface == .island
            ? EagleLocalization.text(en: "Island Custom Media", es: "Medios propios de Island")
            : EagleLocalization.text(en: "Dock Custom Media", es: "Medios propios del Dock")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                EagleCustomMediaStage(
                    surface: surface,
                    asset: selectedAsset,
                    edit: draftEdit,
                    player: playback.player
                )

                Text(EagleLocalization.text(
                    en: "Preview in Eagle. Your system appearance has not changed.",
                    es: "Vista previa en Eagle. La apariencia del sistema no ha cambiado."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)

                PhotosPicker(
                    selection: $pickerSelection,
                    matching: .any(of: [.images, .videos]),
                    preferredItemEncoding: .current
                ) {
                    Label(
                        EagleLocalization.text(en: "Import photo or video", es: "Importar foto o video"),
                        systemImage: "photo.badge.plus"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(importing)
                .accessibilityIdentifier("eagle-custom-media-import")

                if importing {
                    ProgressView(EagleLocalization.text(en: "Checking media…", es: "Verificando el archivo…"))
                }

                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("eagle-custom-media-status")
                }

                if !savedAssets.isEmpty {
                    librarySection
                }

                if let asset = selectedAsset {
                    editor(for: asset)
                }

                systemEffectSection
            }
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .eagleScreenBackdrop()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(EagleLocalization.text(en: "Done", es: "Listo")) { dismiss() }
            }
        }
        .confirmationDialog(
            EagleLocalization.text(en: "Delete this imported media?", es: "¿Eliminar este archivo importado?"),
            isPresented: $showDeleteConfirmation
        ) {
            Button(EagleLocalization.text(en: "Delete media", es: "Eliminar archivo"), role: .destructive) {
                deleteSelected()
            }
        } message: {
            Text(EagleLocalization.text(
                en: "This removes the saved copy and its preview from Eagle.",
                es: "Esto elimina la copia guardada y su vista previa de Eagle."
            ))
        }
        .task(id: pickerSelection) {
            guard let pickerSelection else { return }
            await importSelection(pickerSelection)
        }
        .onAppear { synchronizeSelection() }
        .onChange(of: savedAssets.map(\.id)) { _ in synchronizeSelection() }
        .onChange(of: selectedID) { _ in synchronizeSelection() }
        .onChange(of: scenePhase) { _ in updatePlayback() }
        .onChange(of: reduceMotion) { _ in updatePlayback() }
        .onDisappear { playback.stop() }
    }

    private var systemEffectSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(en: "System effect", es: "Efecto del sistema"))
                .font(.headline)
            Text(EagleLocalization.text(
                en: "Your photo or video is saved in Eagle. Applying custom media to the system still needs native verification. Existing Gallery styles and Restore remain on the previous screen.",
                es: "Tu foto o video está guardado en Eagle. Aplicar medios propios al sistema todavía requiere verificación nativa. Los estilos y Restaurar siguen en la pantalla anterior."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(en: "Your media", es: "Tus archivos"))
                .font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(savedAssets) { asset in
                        Button {
                            selectedID = asset.id
                            draftEdit = asset.edit
                            status = nil
                        } label: {
                            VStack(spacing: 5) {
                                if let image = UIImage(contentsOfFile: asset.thumbnailURL.path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 92, height: 66)
                                        .clipped()
                                } else {
                                    Image(systemName: "photo")
                                        .frame(width: 92, height: 66)
                                }
                                Text(asset.kind == .video ? EagleLocalization.text(en: "Video", es: "Video")
                                     : asset.kind == .gif ? "GIF" : EagleLocalization.text(en: "Photo", es: "Foto"))
                                    .font(.caption2)
                            }
                            .frame(width: 96)
                            .padding(4)
                            .background(
                                Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(asset.id == selectedAsset?.id ? Color.accentColor : .clear, lineWidth: 2)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("eagle-custom-media-\(asset.id.uuidString)")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func editor(for asset: EagleCustomMediaAsset) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(EagleLocalization.text(en: "Adjust preview", es: "Ajustar vista previa"))
                .font(.headline)

            HStack {
                Text(EagleLocalization.text(en: "Crop", es: "Recorte"))
                Spacer()
                Picker(EagleLocalization.text(en: "Crop", es: "Recorte"), selection: $draftEdit.cropMode) {
                    Text(EagleLocalization.text(en: "Fill", es: "Llenar")).tag(EagleCustomMediaCropMode.fill)
                    Text(EagleLocalization.text(en: "Fit", es: "Ajustar")).tag(EagleCustomMediaCropMode.fit)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
            }
            .onChange(of: draftEdit.cropMode) { _ in saveEdit(asset.id) }

            editorSlider(EagleLocalization.text(en: "Scale", es: "Escala"), value: $draftEdit.scale, range: 1...3, id: asset.id)
            editorSlider(EagleLocalization.text(en: "Horizontal position", es: "Posición horizontal"), value: $draftEdit.offsetX, range: -1...1, id: asset.id)
            editorSlider(EagleLocalization.text(en: "Vertical position", es: "Posición vertical"), value: $draftEdit.offsetY, range: -1...1, id: asset.id)
            if surface == .dock {
                editorSlider(EagleLocalization.text(en: "Transparency", es: "Transparencia"), value: $draftEdit.opacity, range: 0...1, id: asset.id)
            }
            if asset.kind != .photo {
                Toggle(EagleLocalization.text(en: "Loop preview", es: "Repetir vista previa"), isOn: $draftEdit.loop)
                    .onChange(of: draftEdit.loop) { _ in
                        saveEdit(asset.id)
                        updatePlayback()
                    }
            }

            HStack {
                Button(EagleLocalization.text(en: "Reset adjustments", es: "Restablecer ajustes")) {
                    draftEdit = EagleCustomMediaEdit()
                    saveEdit(asset.id)
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(role: .destructive) { showDeleteConfirmation = true } label: {
                    Label(EagleLocalization.text(en: "Delete", es: "Eliminar"), systemImage: "trash")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .disabled(importing)
    }

    private func editorSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            Slider(value: value, in: range) { editing in
                if !editing { saveEdit(id) }
            }
            .accessibilityLabel(title)
        }
    }

    private func synchronizeSelection() {
        guard let asset = selectedAsset else {
            selectedID = nil
            playback.stop()
            return
        }
        if selectedID != asset.id {
            selectedID = asset.id
            draftEdit = asset.edit
        }
        if asset.kind == .video {
            playback.configure(url: asset.mediaURL)
        } else {
            playback.stop()
        }
        updatePlayback()
    }

    private func updatePlayback() {
        playback.setPlaying(
            selectedAsset?.kind == .video && draftEdit.loop &&
                scenePhase == .active && !reduceMotion && !importing
        )
    }

    private func saveEdit(_ id: UUID) {
        do {
            try library.updateEdit(id: id, edit: draftEdit)
            status = nil
        } catch {
            status = EagleLocalization.text(en: "Adjustments could not be saved.", es: "No se pudieron guardar los ajustes.")
        }
    }

    private func deleteSelected() {
        guard let asset = selectedAsset else { return }
        do {
            playback.stop()
            try library.delete(asset)
            selectedID = nil
            synchronizeSelection()
            status = EagleLocalization.text(en: "Saved media deleted.", es: "Se eliminó el archivo guardado.")
        } catch {
            status = EagleLocalization.text(en: "Media could not be deleted.", es: "No se pudo eliminar el archivo.")
        }
    }

    private func importSelection(_ item: PhotosPickerItem) async {
        importing = true
        status = nil
        playback.setPlaying(false)
        defer {
            importing = false
            pickerSelection = nil
            updatePlayback()
        }
        do {
            let asset = try await library.importItem(item, for: surface)
            try Task.checkCancellation()
            selectedID = asset.id
            draftEdit = asset.edit
            synchronizeSelection()
            status = EagleLocalization.text(en: "Saved in Eagle.", es: "Guardado en Eagle.")
        } catch is CancellationError {
            return
        } catch {
            status = EagleLocalization.text(
                en: "This media could not be imported. Check its format, size and duration.",
                es: "No se pudo importar el archivo. Comprueba su formato, tamaño y duración."
            )
        }
    }

}

private struct EagleCustomMediaStage: View {
    let surface: EagleCustomMediaSurface
    let asset: EagleCustomMediaAsset?
    let edit: EagleCustomMediaEdit
    let player: AVQueuePlayer

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack {
                Color.black
                if let asset {
                    Group {
                        if asset.kind == .video {
                            EagleCustomMediaVideoLayer(player: player, cropMode: edit.cropMode)
                        } else if let image = UIImage(contentsOfFile: asset.thumbnailURL.path) {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: edit.cropMode == .fill ? .fill : .fit)
                        }
                    }
                    .frame(width: width, height: height)
                    .scaleEffect(edit.scale)
                    .offset(x: edit.offsetX * width * 0.5, y: edit.offsetY * height * 0.5)
                    .opacity(surface == .dock ? edit.opacity : 1)
                } else {
                    Label(EagleLocalization.text(en: "Choose your media", es: "Elige un archivo"), systemImage: "photo")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .overlay {
                if surface == .dock {
                    HStack(spacing: 18) {
                        ForEach(0..<4) { _ in
                            RoundedRectangle(cornerRadius: 10)
                                .fill(.white.opacity(0.86))
                                .frame(width: 42, height: 42)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .aspectRatio(surface == .island ? 2.4 : 3.6, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: surface == .island ? 48 : 28))
        .overlay {
            RoundedRectangle(cornerRadius: surface == .island ? 48 : 28)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Local media preview", es: "Vista previa local"))
    }
}

private struct EagleCustomMediaVideoLayer: UIViewRepresentable {
    let player: AVQueuePlayer
    let cropMode: EagleCustomMediaCropMode

    func makeUIView(context: Context) -> PlayerView { PlayerView() }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = cropMode == .fill ? .resizeAspectFill : .resizeAspect
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

@MainActor
private final class EagleCustomMediaPlayback: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var currentURL: URL?

    func configure(url: URL) {
        guard currentURL != url else { return }
        stop()
        currentURL = url
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }

    func setPlaying(_ playing: Bool) {
        if playing && looper != nil { player.play() } else { player.pause() }
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        currentURL = nil
    }
}
