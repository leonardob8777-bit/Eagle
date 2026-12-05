import AVFoundation
import Combine
import PhotosUI
import SwiftUI
import UIKit

/// A local editor for the two existing Gallery surfaces. Preview stays in
/// Eagle; Apply/Restore use the existing Gallery executors and their checks.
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
    @State private var applying = false
    @State private var activeID: String?
    @State private var isVisible = false
    @State private var showDeleteConfirmation = false
    @State private var status: String?
    @State private var statusSucceeded: Bool?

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
                .foregroundStyle(Color.primary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12))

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
                    .frame(height: 50)
                    .foregroundStyle(Color.white)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(importing || applying)
                .accessibilityIdentifier("eagle-custom-media-import")

                if importing {
                    ProgressView(EagleLocalization.text(en: "Checking media…", es: "Verificando el archivo…"))
                }

                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(statusSucceeded == false ? Color.red : Color.primary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12))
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
                Button(EagleLocalization.text(en: "Done", es: "Listo")) {
                    guard !importing && !applying else { return }
                    dismiss()
                }
                .disabled(importing || applying)
            }
        }
        .interactiveDismissDisabled(importing || applying)
        .safeAreaInset(edge: .bottom) { applyBar }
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
        .onAppear {
            isVisible = true
            activeID = UserDefaults.standard.string(forKey: activeKey)
            synchronizeSelection()
        }
        .onChange(of: savedAssets.map(\.id)) { _ in synchronizeSelection() }
        .onChange(of: selectedID) { _ in synchronizeSelection() }
        .onChange(of: scenePhase) { _ in updatePlayback() }
        .onChange(of: reduceMotion) { _ in updatePlayback() }
        .onDisappear {
            isVisible = false
            playback.stop()
        }
    }

    private var systemEffectSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(en: "System effect", es: "Efecto del sistema"))
                .font(.headline)
            if !systemEffectOSSupported {
                Text(EagleLocalization.text(
                    en: "Import and preview are available. Applying to SpringBoard on this iOS version still needs a device test.",
                    es: "Puedes importar y previsualizar. Aplicar el contenido a SpringBoard en esta versión de iOS aún necesita una prueba en dispositivo."
                ))
                .font(.footnote.weight(.semibold))
            }
            Text(EagleLocalization.text(
                en: "Apply sends verified PNG frames through the existing Gallery engine on supported iOS 17/18 devices. A preview alone does not change the system. GIF uses its first frame.",
                es: "Aplicar envía fotogramas PNG verificados mediante el motor Gallery existente en dispositivos iOS 17/18 compatibles. La vista previa no cambia el sistema. GIF usa su primer fotograma."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            if selectedAsset?.kind == .video {
                Text(EagleLocalization.text(
                    en: "Up to the first 2.83 seconds of the video loop after Apply.",
                    es: "Se repiten hasta los primeros 2,83 segundos del video tras Aplicar."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var activeKey: String {
        surface == .island ? "eagle.customMedia.activeIslandID" : "eagle.customMedia.activeDockID"
    }

    private var systemEffectOSSupported: Bool {
        EagleSpringBoardEffectIdentity.supportsRenderer(
            ProcessInfo.processInfo.operatingSystemVersion
        )
    }

    private var applyBar: some View {
        VStack(spacing: 8) {
            if let asset = selectedAsset, isVerifiedActive(asset) {
                Label(EagleLocalization.text(en: "Applied on this SpringBoard session", es: "Aplicado en esta sesión de SpringBoard"),
                      systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
            HStack(spacing: 10) {
                Button { applySelected() } label: {
                    Group {
                        if applying { ProgressView().tint(.white) }
                        else {
                            Text(systemEffectOSSupported
                                ? EagleLocalization.text(en: "Apply", es: "Aplicar")
                                : EagleLocalization.text(en: "Preview only", es: "Solo vista previa"))
                        }
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(systemEffectOSSupported ? Color.black : Color.gray,
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(selectedAsset == nil || applying || importing || !systemEffectOSSupported)
                .accessibilityIdentifier("eagle-custom-media-apply")

                Button { restoreOriginal() } label: {
                    Text(EagleLocalization.text(en: "Restore original", es: "Restaurar original"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(height: 50)
                        .padding(.horizontal, 12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(applying || importing || !systemEffectOSSupported)
                .accessibilityIdentifier("eagle-custom-media-restore")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private func isVerifiedActive(_ asset: EagleCustomMediaAsset) -> Bool {
        let defaults = UserDefaults.standard
        let expectedFlag: UInt32 = surface == .island ? 1 : (1 << 5)
        let flags = EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags"))
        guard activeID == asset.id.uuidString, flags & expectedFlag == expectedFlag else {
            return false
        }
        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        return EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: savedPID,
            currentPID: currentPID,
            version: ProcessInfo.processInfo.operatingSystemVersion
        )
    }

    private func mustRestoreBeforeDeleting(_ asset: EagleCustomMediaAsset) -> Bool {
        let defaults = UserDefaults.standard
        let expectedFlag: UInt32 = surface == .island ? 1 : (1 << 5)
        let flags = EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags"))
        guard defaults.string(forKey: activeKey) == asset.id.uuidString,
              flags & expectedFlag == expectedFlag else { return false }

        let savedPID = defaults.integer(forKey: "eagle.auraStudio.activeSpringBoardPID")
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        // An unavailable PID is not proof that the applied effect disappeared.
        // A different, positive PID confirms that the old SpringBoard ended.
        return currentPID <= 0 || savedPID <= 0 || savedPID == Int(currentPID)
    }

    private func applySelected() {
        guard let asset = selectedAsset, !applying, !importing else { return }
        do {
            try library.updateEdit(id: asset.id, edit: draftEdit)
        } catch {
            status = EagleLocalization.text(en: "Adjustments could not be saved.", es: "No se pudieron guardar los ajustes.")
            statusSucceeded = false
            return
        }
        guard let saved = library.items.first(where: { $0.id == asset.id }) else { return }
        applying = true
        status = EagleLocalization.text(en: "Preparing media…", es: "Preparando el archivo…")
        statusSucceeded = nil
        Task { @MainActor in
            let result: (Bool, String)
            if surface == .island {
                let applied = await IslandGalleryExecutor.shared.applyCustom(saved)
                result = (applied.succeeded, applied.message)
            } else {
                let applied = await DockGalleryExecutor.shared.applyCustom(saved)
                result = (applied.succeeded, applied.message)
            }
            status = result.1
            statusSucceeded = result.0
            activeID = UserDefaults.standard.string(forKey: activeKey)
            applying = false
            EagleNotifications.shared.result(result.0, title: title, message: result.1)
        }
    }

    private func restoreOriginal() {
        guard !applying, !importing else { return }
        applying = true
        status = nil
        statusSucceeded = nil
        Task { @MainActor in
            let result: (Bool, String)
            if surface == .island {
                let restored = await IslandGalleryExecutor.shared.restore()
                result = (restored.succeeded, restored.message)
            } else {
                let restored = await DockGalleryExecutor.shared.restore()
                result = (restored.succeeded, restored.message)
            }
            status = result.1
            statusSucceeded = result.0
            activeID = UserDefaults.standard.string(forKey: activeKey)
            applying = false
            EagleNotifications.shared.result(result.0, title: title, message: result.1)
        }
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(en: "Your media", es: "Tus archivos"))
                .font(.headline)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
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
        .disabled(importing || applying)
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
        guard isVisible else {
            playback.stop()
            return
        }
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
            playback.configure(url: asset.mediaURL, duration: asset.duration)
        } else {
            playback.stop()
        }
        updatePlayback()
    }

    private func updatePlayback() {
        playback.setPlaying(
            isVisible && selectedAsset?.kind == .video && draftEdit.loop &&
                scenePhase == .active && !reduceMotion && !importing
        )
    }

    private func saveEdit(_ id: UUID) {
        do {
            try library.updateEdit(id: id, edit: draftEdit)
            status = nil
            statusSucceeded = nil
        } catch {
            status = EagleLocalization.text(en: "Adjustments could not be saved.", es: "No se pudieron guardar los ajustes.")
            statusSucceeded = false
        }
    }

    private func deleteSelected() {
        guard !applying, !importing else { return }
        guard let asset = selectedAsset else { return }
        guard !mustRestoreBeforeDeleting(asset) else {
            status = EagleLocalization.text(
                en: "Restore the original appearance before deleting applied media.",
                es: "Restaura la apariencia original antes de eliminar el archivo aplicado."
            )
            statusSucceeded = false
            return
        }
        do {
            playback.stop()
            try library.delete(asset)
            selectedID = nil
            synchronizeSelection()
            status = EagleLocalization.text(en: "Saved media deleted.", es: "Se eliminó el archivo guardado.")
            statusSucceeded = true
        } catch {
            status = EagleLocalization.text(en: "Media could not be deleted.", es: "No se pudo eliminar el archivo.")
            statusSucceeded = false
        }
    }

    private func importSelection(_ item: PhotosPickerItem) async {
        importing = true
        status = nil
        statusSucceeded = nil
        playback.setPlaying(false)
        defer {
            importing = false
            pickerSelection = nil
            updatePlayback()
        }
        do {
            let asset = try await library.importItem(item, for: surface)
            // A successful save has already committed the library index.
            // Do not discard that result if presentation cancellation races
            // with the final await.
            let savedMessage = EagleLocalization.text(en: "Saved in Eagle.", es: "Guardado en Eagle.")
            guard isVisible else {
                EagleNotifications.shared.result(true, title: title, message: savedMessage)
                return
            }
            selectedID = asset.id
            draftEdit = asset.edit
            synchronizeSelection()
            status = savedMessage
            statusSucceeded = true
        } catch is CancellationError {
            return
        } catch {
            status = EagleLocalization.text(
                en: "This media could not be imported. Check its format, size and duration.",
                es: "No se pudo importar el archivo. Comprueba su formato, tamaño y duración."
            )
            statusSucceeded = false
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
                    .mask {
                        if surface == .island {
                            Image("PhotoAuraVortex")
                                .resizable()
                                .frame(width: width, height: height)
                        } else {
                            Rectangle().fill(.white)
                        }
                    }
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
        .clipShape(RoundedRectangle(cornerRadius: surface == .island ? 48 : 999))
        .overlay {
            RoundedRectangle(cornerRadius: surface == .island ? 48 : 999)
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

    func configure(url: URL, duration: Double?) {
        guard currentURL != url else { return }
        stop()
        currentURL = url
        player.isMuted = true
        let item = AVPlayerItem(url: url)
        if let duration, duration.isFinite, duration > 0 {
            let segment = CMTime(seconds: min(duration, 17.0 / 6.0), preferredTimescale: 600)
            looper = AVPlayerLooper(
                player: player, templateItem: item,
                timeRange: CMTimeRange(start: .zero, duration: segment)
            )
        }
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
