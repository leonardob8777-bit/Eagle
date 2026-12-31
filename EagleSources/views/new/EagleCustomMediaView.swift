import AVFoundation
import Combine
import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// A local editor for the two existing Gallery surfaces. Preview stays in
/// Eagle; Apply/Restore use the existing Gallery executors and their checks.
struct EagleCustomMediaView: View {
    let surface: EagleCustomMediaSurface

    @ObservedObject private var library = EagleCustomMediaLibrary.shared
    @ObservedObject private var manager = EagleAccessManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height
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
        // A deleted selection falls back to the latest remaining import.
        savedAssets.first(where: { $0.id == selectedID }) ?? savedAssets.max(by: { $0.createdAt < $1.createdAt })
    }

    private var title: String {
        surface == .island
            ? EagleLocalization.text(en: "Island Custom Media", es: "Medios propios de Island")
            : EagleLocalization.text(en: "Dock Custom Media", es: "Medios propios del Dock")
    }

    var body: some View {
        let asset = selectedAsset
        // The adjustments are taller than the filters of a gallery: they stay put only where there is room.
        EagleGalleryLayout(typing: false, pinsFiltersFrom: 900) {
            stage(asset)
        } filters: {
            VStack(spacing: 14) {
                // What went wrong comes first, never under the adjustments.
                if library.loadError != nil { libraryRecoveryCard }
                if let status {
                    Text(status)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(statusSucceeded == false ? Color.red : Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        // Red does not read over the grey of the backdrop's fade.
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .accessibilityIdentifier("eagle-custom-media-status")
                }
                if let asset { editor(for: asset) }
            }
        } wall: {
            librarySection
            systemEffectSection
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { applyBar }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Your media", es: "Tus archivos"))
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
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                // A paused looper still retains queued AVPlayerItems and their
                // decoder. Release them while Eagle is offscreen.
                playback.stop()
            } else if phase == .active {
                // Rebuild the local preview after a background release.
                synchronizeSelection()
            } else {
                updatePlayback()
            }
        }
        .onChange(of: reduceMotion) { _ in updatePlayback() }
        .onDisappear {
            isVisible = false
            playback.stop()
        }
    }

    /// Only what changes with the chosen file.
    private var systemEffectSection: some View {
        VStack(spacing: 6) {
            if selectedAsset?.kind == .video {
                Text(EagleLocalization.text(
                    en: "Up to the first 2.83 seconds of the video loop after Apply.",
                    es: "Se repiten hasta los primeros 2,83 segundos del video tras Aplicar."
                ))
            } else if selectedAsset?.kind == .gif {
                Text(EagleLocalization.text(
                    en: "A GIF uses its first frame when applied.",
                    es: "Al aplicarlo, un GIF usa su primer fotograma."
                ))
            }
            if systemEffectOSSupported, ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 16 {
                Text(EagleLocalization.text(
                    en: "iOS 16 uses a candidate native renderer. Apply and Restore still need a visible check on the device.",
                    es: "iOS 16 usa un motor nativo candidato. Aplicar y Restaurar aún requieren comprobar el resultado visible en el dispositivo."
                ))
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// Without a file yet, the Island or the Dock with nothing in it.
    private func stage(_ asset: EagleCustomMediaAsset?) -> some View {
        VStack(spacing: 0) {
            EagleCustomMediaStage(surface: surface, asset: asset, edit: draftEdit, player: playback.player)
                .frame(maxWidth: .infinity)
                .frame(height: EagleGalleryStage<EmptyView, EmptyView, EmptyView>.previewHeight - 14)
                // Room for its light.
                .padding(.bottom, 14)
            // With large text the buttons go under the name, which would be cut beside them.
            let row = textSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            row {
                VStack(alignment: .leading, spacing: 0) {
                    Text(asset.map(kind) ?? EagleLocalization.text(en: "Use your own photo", es: "Pon tu propia foto"))
                        .font(.title3.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let detail = detail(of: asset) {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(Color.primary.opacity(0.75))
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .eagleBackdropText()
                if let asset { actions(for: asset) }
            }
            .frame(minHeight: 44)
            .padding(.leading, 4)
        }
    }

    private func kind(of asset: EagleCustomMediaAsset) -> String {
        switch asset.kind {
        case .video: EagleLocalization.text(en: "Video", es: "Video")
        case .gif: "GIF"
        case .photo: EagleLocalization.text(en: "Photo", es: "Foto")
        }
    }

    private func detail(of asset: EagleCustomMediaAsset?) -> String? {
        guard let asset else {
            let files = EagleLocalization.text(en: "Photo, video or GIF", es: "Foto, video o GIF")
            // Said before choosing one, not after.
            return systemEffectOSSupported ? files : files + " · " + EagleLocalization.text(
                en: "Preview only on this iOS", es: "Solo vista previa en este iOS"
            )
        }
        guard isVerifiedActive(asset) else { return nil }
        return surface == .island
            ? EagleLocalization.text(en: "On your Island", es: "En tu isla")
            : EagleLocalization.text(en: "On your Dock", es: "En tu Dock")
    }

    private func actions(for asset: EagleCustomMediaAsset) -> some View {
        HStack(spacing: 8) {
            Button {
                draftEdit = EagleCustomMediaEdit()
                saveEdit(asset.id)
            } label: {
                Text(EagleLocalization.text(en: "Reset", es: "Restablecer")).eagleGalleryCapsule()
            }
            // There while there is something to undo. Its place stays, so nothing beside it moves.
            .opacity(draftEdit == EagleCustomMediaEdit() ? 0 : 1)
            .disabled(draftEdit == EagleCustomMediaEdit())
            Button(role: .destructive) { showDeleteConfirmation = true } label: {
                Text(EagleLocalization.text(en: "Delete", es: "Eliminar")).eagleGalleryCapsule()
            }
        }
        .buttonStyle(EaglePressableStyle(kind: .swatch))
        .fixedSize()
        .disabled(importing || applying || library.loadError != nil)
    }

    private var libraryRecoveryCard: some View {
        EagleGalleryNotice(
            message: EagleLocalization.text(
                en: "Your media library could not be loaded. Eagle has not reset it.",
                es: "No se pudo cargar tu biblioteca de medios. Eagle no la ha restablecido."
            ),
            actionTitle: EagleLocalization.text(en: "Retry", es: "Reintentar"),
            compact: selectedAsset != nil
        ) {
            do {
                try library.reload()
                status = nil
                statusSucceeded = nil
                synchronizeSelection()
            } catch {
                // The visible library error remains until a successful read.
            }
        }
        .disabled(importing || applying)
        .accessibilityIdentifier("eagle-custom-media-library-error")
    }

    private var activeKey: String {
        surface == .island ? "eagle.customMedia.activeIslandID" : "eagle.customMedia.activeDockID"
    }

    /// A prepared engine with its own renderer can apply where the static table does not,
    /// matching both Galleries and the executors behind Apply.
    private var systemEffectOSSupported: Bool {
        EagleSpringBoardEffectIdentity.supportsRenderer(
            ProcessInfo.processInfo.operatingSystemVersion,
            surface: surface == .island ? .island : .dock,
            modelIdentifier: devicemachine()
        ) || manager.preparedSpringBoardAuraAccess != nil
    }

    /// Without a file yet, what there is to do is to choose one.
    private var applyBar: some View {
        HStack(spacing: 10) {
            if selectedAsset == nil {
                picker {
                    HStack(spacing: 8) {
                        if importing { EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText) }
                        Text(importing
                            ? EagleLocalization.text(en: "Checking media…", es: "Verificando el archivo…")
                            : EagleLocalization.text(en: "Import photo or video", es: "Importar foto o video"))
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(EagleVisualTheme.actionText)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: importing))
                .accessibilityIdentifier("eagle-custom-media-import")
            } else {
                Button { applySelected() } label: {
                    HStack(spacing: 8) {
                        if applying { EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText) }
                        Text(systemEffectOSSupported
                            ? EagleLocalization.text(en: "Apply", es: "Aplicar")
                            : EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS"))
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(EagleVisualTheme.actionText)
                }
                // Eagle's own Apply look, as on every other Apply screen.
                .buttonStyle(EagleApplyButtonStyle(busy: applying))
                .disabled(applying || importing || library.loadError != nil || !systemEffectOSSupported)
                .accessibilityIdentifier("eagle-custom-media-apply")
            }

            if systemEffectOSSupported {
                Button(role: .destructive) { restoreOriginal() } label: {
                    Text(EagleLocalization.text(en: "Remove", es: "Quitar"))
                        .foregroundStyle(.red)
                }
                .buttonStyle(EagleSecondaryButtonStyle(cornerRadius: 15))
                .disabled(applying || importing)
                .accessibilityLabel(EagleLocalization.text(en: "Restore original", es: "Restaurar original"))
                .accessibilityIdentifier("eagle-custom-media-restore")
            }
        }
        .eagleActionBar()
        .environment(\.eagleActionBarFade, 74)
    }

    private func picker<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        PhotosPicker(
            selection: $pickerSelection,
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current,
            label: label
        )
        .disabled(importing || applying || library.loadError != nil)
    }

    private func isVerifiedActive(_ asset: EagleCustomMediaAsset) -> Bool {
        let defaults = UserDefaults.standard
        let expectedFlag: UInt32 = surface == .island ? 1 : (1 << 5)
        let flags = EagleStoredThemeValues.flags(defaults.integer(forKey: "eagle.auraStudio.activeFlags"))
        guard activeID == asset.id.uuidString,
              defaults.string(forKey: activeKey) == asset.id.uuidString,
              flags & expectedFlag == expectedFlag else {
            return false
        }
        let savedPID = EagleCustomMediaActiveIdentity.protectedPID(for: surface, defaults: defaults)
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        return EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: savedPID,
            currentPID: currentPID,
            version: ProcessInfo.processInfo.operatingSystemVersion,
            surface: surface == .island ? .island : .dock,
            modelIdentifier: devicemachine()
        )
    }

    private func mustRestoreBeforeDeleting(_ asset: EagleCustomMediaAsset) -> Bool {
        let defaults = UserDefaults.standard
        // An unhealthy native call may clear the verified badge without
        // proving that SpringBoard removed the imported artwork. Keep its
        // recovery source while this same process may still own the effect.
        guard defaults.string(forKey: activeKey) == asset.id.uuidString else { return false }

        let savedPID = EagleCustomMediaActiveIdentity.protectedPID(for: surface, defaults: defaults)
        let currentPID = "SpringBoard".withCString { find_process_pid($0) }
        // An unavailable PID is not proof that the applied effect disappeared.
        // A different, positive PID confirms that the old SpringBoard ended.
        return currentPID <= 0 || savedPID <= 0 || savedPID == Int(currentPID)
    }

    private func applySelected() {
        guard let asset = selectedAsset, !applying, !importing,
              library.loadError == nil else { return }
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

    /// The person's files in the shape they will have, and faint places for those to come.
    private var librarySection: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 10) {
            tile(EagleLocalization.text(en: "Add", es: "Añadir")) {
                picker {
                    EagleCustomMediaTile(surface: surface) {
                        ZStack {
                            Color(uiColor: .secondarySystemGroupedBackground)
                            if importing {
                                EagleRainbowSpinner(size: 18)
                            } else {
                                Image(systemName: "plus")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                            }
                        }
                    }
                }
                .buttonStyle(EaglePressableStyle())
                .accessibilityLabel(EagleLocalization.text(en: "Import photo or video", es: "Importar foto o video"))
                .accessibilityIdentifier("eagle-custom-media-add")
            }
            ForEach(savedAssets) { asset in
                let selected = asset.id == selectedAsset?.id
                tile(kind(of: asset)) {
                    Button {
                        guard !selected else { return }
                        selectedID = asset.id
                        draftEdit = asset.edit
                        status = nil
                        statusSucceeded = nil
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        EagleCustomMediaTile(surface: surface, selected: selected) {
                            EagleCustomMediaArtwork(
                                surface: surface, edit: selected ? draftEdit : asset.edit,
                                picture: EagleCustomMediaPictures.thumbnail(of: asset)
                            )
                        }
                    }
                    .buttonStyle(EaglePressableStyle())
                    .disabled(importing || applying)
                    .accessibilityLabel(kind(of: asset))
                    .accessibilityValue(selected
                        ? EagleLocalization.text(en: "Selected", es: "Seleccionado") : "")
                    .accessibilityIdentifier("eagle-custom-media-\(asset.id.uuidString)")
                }
            }
            ForEach(Array((savedAssets.count + 1)..<max(savedAssets.count + 1, 8)), id: \.self) { place in
                tile("") {
                    EagleCustomMediaTile(surface: surface) { Color.primary.opacity(0.07) }
                        .opacity(1 - Double(place) * 0.11)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func tile<Artwork: View>(_ caption: String, @ViewBuilder artwork: () -> Artwork) -> some View {
        VStack(spacing: 2) {
            artwork()
            Text(caption)
                .font(.footnote.weight(.semibold))
                .eagleBackdropText()
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
        }
    }

    private func editor(for asset: EagleCustomMediaAsset) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                crop(.fill, EagleLocalization.text(en: "Fill", es: "Llenar"))
                crop(.fit, EagleLocalization.text(en: "Whole", es: "Entera"))
            }
            .padding(.horizontal, scrolls ? 0 : -4)
            .onChange(of: draftEdit.cropMode) { _ in saveEdit(asset.id) }

            Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                editorSlider(EagleLocalization.text(en: "Size", es: "Tamaño"),
                             value: $draftEdit.scale, range: 1...3, readout: String(format: "%.1f×", draftEdit.scale), id: asset.id)
                editorSlider(EagleLocalization.text(en: "Horizontal", es: "Horizontal"),
                             value: $draftEdit.offsetX, range: -1...1, readout: signedPercent(draftEdit.offsetX), id: asset.id)
                editorSlider(EagleLocalization.text(en: "Vertical", es: "Vertical"),
                             value: $draftEdit.offsetY, range: -1...1, readout: signedPercent(draftEdit.offsetY), id: asset.id)
                if surface == .dock {
                    editorSlider(EagleLocalization.text(en: "Transparency", es: "Transparencia"),
                                 value: $draftEdit.opacity, range: 0...1,
                                 readout: "\(Int((draftEdit.opacity * 100).rounded()))%", id: asset.id)
                }
            }
            if asset.kind != .photo {
                Toggle(EagleLocalization.text(en: "Loop preview", es: "Repetir vista previa"), isOn: $draftEdit.loop)
                    .font(.subheadline.weight(.semibold))
                    .onChange(of: draftEdit.loop) { _ in
                        saveEdit(asset.id)
                        updatePlayback()
                    }
            }
        }
        .padding(.horizontal, scrolls ? 14 : 4)
        .padding(.vertical, scrolls ? 14 : 0)
        // Scrolling takes it over the whole backdrop, its light part and its dark one.
        .background {
            if scrolls {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .disabled(importing || applying || library.loadError != nil)
    }

    private var scrolls: Bool { textSize.isAccessibilitySize || height == .compact }

    private func crop(_ mode: EagleCustomMediaCropMode, _ title: String) -> some View {
        Button {
            guard draftEdit.cropMode != mode else { return }
            draftEdit.cropMode = mode
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .eagleGalleryTab(selected: draftEdit.cropMode == mode)
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityAddTraits(draftEdit.cropMode == mode ? .isSelected : [])
    }

    private func signedPercent(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }

    /// One row, with its slider as long as those over and under it. With the largest text the slider goes under
    /// its name and keeps the whole width.
    @ViewBuilder
    private func editorSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                              readout: String, id: UUID) -> some View {
        let name = Text(title)
            .font(.subheadline.weight(.semibold))
        let slider = Slider(value: value, in: range) { editing in
            if !editing { saveEdit(id) }
        }
        .tint(.primary)
        .accessibilityLabel(title)
        .accessibilityValue(readout)
        let reading = Text(readout)
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                name
                reading
                slider
            }
        } else {
            GridRow {
                name.gridColumnAlignment(.leading)
                slider
                reading.frame(minWidth: 40, alignment: .trailing)
            }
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
        if asset.kind == .video && scenePhase != .background {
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
        guard library.loadError == nil else { return }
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
        guard !applying, !importing, library.loadError == nil else { return }
        guard let asset = selectedAsset else { return }
        guard !mustRestoreBeforeDeleting(asset) else {
            status = EagleLocalization.text(
                en: "This file is in use. Tap Remove first, and then delete it.",
                es: "Este archivo está en uso. Toca primero Quitar y después elimínalo."
            )
            statusSucceeded = false
            return
        }
        do {
            playback.stop()
            let storageCleanupVerified = try library.delete(asset)
            selectedID = nil
            synchronizeSelection()
            status = storageCleanupVerified
                ? EagleLocalization.text(en: "Saved media deleted.", es: "Se eliminó el archivo guardado.")
                : EagleLocalization.text(
                    en: "The selection was removed, but Eagle could not confirm storage cleanup.",
                    es: "Se quitó la selección, pero Eagle no pudo confirmar la limpieza del almacenamiento."
                )
            statusSucceeded = storageCleanupVerified
        } catch {
            status = EagleLocalization.text(en: "Media could not be deleted.", es: "No se pudo eliminar el archivo.")
            statusSucceeded = false
        }
    }

    private func importSelection(_ item: PhotosPickerItem) async {
        guard library.loadError == nil else {
            pickerSelection = nil
            return
        }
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
            if library.loadError != nil {
                // The save may have committed before the catalog read failed.
                // The recovery card offers Retry without claiming a format
                // failure or that SpringBoard has changed.
                status = nil
                statusSucceeded = nil
            } else {
                status = EagleLocalization.text(
                    en: "This media could not be imported. Check its format, size and duration.",
                    es: "No se pudo importar el archivo. Comprueba su formato, tamaño y duración."
                )
                statusSucceeded = false
            }
        }
    }

}

/// Where a file goes on each surface: the canvas that Eagle draws for the system, and what of it can be seen.
private extension EagleCustomMediaSurface {
    var canvas: CGSize {
        self == .island
            ? CGSize(width: 1200, height: 500)
            : CGSize(width: EagleCustomMediaDockCanvas.pixelWidth, height: EagleCustomMediaDockCanvas.pixelHeight)
    }

    /// The Island's pill, where it is in all of its artwork, or the whole Dock.
    var shown: CGRect {
        self == .island ? CGRect(x: 142, y: 122, width: 920, height: 298) : CGRect(origin: .zero, size: canvas)
    }
}

/// A picture laid out like the one that Eagle will apply: cropped, enlarged and moved on the same canvas. It
/// takes the size it is given, which is that of the pill or of the Dock.
private struct EagleCustomMediaArtwork: View {
    let surface: EagleCustomMediaSurface
    let edit: EagleCustomMediaEdit
    let picture: CGImage?
    /// The video, instead of the picture.
    var player: AVQueuePlayer? = nil

    var body: some View {
        GeometryReader { proxy in
            let shown = surface.shown, scale = proxy.size.width / shown.width
            let canvas = CGSize(width: surface.canvas.width * scale, height: surface.canvas.height * scale)
            ZStack {
                if surface == .island {
                    // With nothing in it yet, its openings still show.
                    picture == nil && player == nil ? Color(white: 0.19) : Color.black
                } else {
                    Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                }
                Group {
                    if let player {
                        EagleCustomMediaVideoLayer(player: player, cropMode: edit.cropMode)
                    } else if let picture {
                        Image(decorative: picture, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: edit.cropMode == .fill ? .fill : .fit)
                    }
                }
                .frame(width: canvas.width, height: canvas.height)
                .scaleEffect(edit.scale)
                .offset(x: edit.offsetX * canvas.width * 0.5, y: edit.offsetY * canvas.height * 0.5)
                .frame(width: canvas.width, height: canvas.height)
                .clipped()
                .opacity(surface == .dock ? edit.opacity : 1)
                .offset(
                    x: (surface.canvas.width / 2 - shown.midX) * scale,
                    y: (surface.canvas.height / 2 - shown.midY) * scale
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    /// The same, as a small picture: what its light comes from.
    static func drawn(_ picture: CGImage, _ edit: EagleCustomMediaEdit, on surface: EagleCustomMediaSurface) -> CGImage? {
        let size = CGSize(width: surface.canvas.width / 3, height: surface.canvas.height / 3)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let across = size.width / CGFloat(picture.width), down = size.height / CGFloat(picture.height)
        let scale = (edit.cropMode == .fill ? max(across, down) : min(across, down)) * edit.scale
        let drawn = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(
            x: (size.width - drawn.width + edit.offsetX * size.width) / 2,
            y: (size.height - drawn.height - edit.offsetY * size.height) / 2,
            width: drawn.width, height: drawn.height
        ))
        return context.makeImage()
    }
}

/// One of the person's files as it was saved, still, at the size of the pill or of the Dock that it is given.
struct EagleCustomMediaStill: View {
    let asset: EagleCustomMediaAsset
    @State private var sharp: CGImage?

    var body: some View {
        EagleCustomMediaArtwork(
            surface: asset.surface, edit: asset.edit,
            picture: sharp ?? EagleCustomMediaPictures.thumbnail(of: asset)
        )
        .task {
            guard asset.kind != .video else { return }
            sharp = await EagleCustomMediaPictures.sharp(asset.mediaURL)
        }
    }
}

/// A place on the wall, in the shape of the Island or of the Dock.
private struct EagleCustomMediaTile<Content: View>: View {
    let surface: EagleCustomMediaSurface
    var selected = false
    @ViewBuilder let content: Content

    var body: some View {
        let shape = Capsule(style: surface == .island ? .continuous : .circular)
        Color.clear
            .aspectRatio(surface.shown.width / surface.shown.height, contentMode: .fit)
            .overlay { content }
            .clipShape(shape)
            .eagleGalleryEdge(hot: false, shape)
            .eagleGalleryRing(selected, shape)
            .contentShape(shape)
    }
}

/// The pictures of the person's files, read once each.
private enum EagleCustomMediaPictures {
    private static let thumbnails = NSCache<NSUUID, UIImage>()

    @MainActor static func thumbnail(of asset: EagleCustomMediaAsset) -> CGImage? {
        if let known = thumbnails.object(forKey: asset.id as NSUUID) { return known.cgImage }
        guard let image = UIImage(contentsOfFile: asset.thumbnailURL.path) else { return nil }
        thumbnails.setObject(image, forKey: asset.id as NSUUID)
        return image.cgImage
    }

    /// Sharp enough for the stage: the saved thumbnail is a small one.
    nonisolated static func sharp(_ url: URL) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
            ) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1400
            ] as CFDictionary)
        }.value
    }

    /// The part of a video that plays, in small frames: its light moves with them.
    nonisolated static func frames(of url: URL, duration: Double) async -> (start: Double, frames: [CGImage]) {
        let movie = AVURLAsset(url: url)
        guard let track = try? await movie.loadTracks(withMediaType: .video).first else { return (0, []) }
        let start = await EagleCustomMediaVideoTimeline.firstFrameSecond(for: track, duration: duration)
        let reader = AVAssetImageGenerator(asset: movie), fps = EagleCustomMediaVideoTimeline.framesPerSecond
        reader.appliesPreferredTrackTransform = true
        reader.maximumSize = CGSize(width: 400, height: 400)
        reader.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 12)
        reader.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 12)
        var frames: [CGImage] = []
        for index in 0..<EagleCustomMediaVideoTimeline.framesPerLoop {
            let second = start + Double(index) / fps
            guard !Task.isCancelled, second < duration,
                  let frame = try? await reader.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
            else { break }
            frames.append(frame)
        }
        return (start, frames)
    }
}

/// The file as it looks on the iPhone, drawn like Island Gallery and Dock Gallery draw theirs: on the Island
/// behind its two openings, on the Dock under four apps, and with the file's own light. Presentation only.
private struct EagleCustomMediaStage: View {
    let surface: EagleCustomMediaSurface
    let asset: EagleCustomMediaAsset?
    let edit: EagleCustomMediaEdit
    let player: AVQueuePlayer
    @State private var light = EagleGalleryLight()
    @State private var sharp: (id: UUID, picture: CGImage)?
    /// The adjustments as they are now, for the light of a video, which goes on while they change.
    @State private var latest = EagleCustomMediaEdit()
    /// What a video shows, also while it is paused.
    @State private var frame: (id: UUID, picture: CGImage)?

    var body: some View {
        GeometryReader { proxy in
            let shape = shape(in: proxy.size.width)
            let outline = Capsule(style: surface == .island ? .continuous : .circular)
            EagleCustomMediaArtwork(
                surface: surface, edit: edit, picture: picture,
                player: asset?.kind == .video ? player : nil
            )
            .frame(width: shape.size.width, height: shape.size.height)
            .clipShape(outline)
            .overlay {
                if asset == nil { outline.strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
            }
            // A little depth, so it stands apart from the light that comes from under it.
            .shadow(color: .black.opacity(0.55), radius: 9, y: 5)
            .background {
                EagleGalleryAura(light: light, shape: shape)
                    .opacity(surface == .dock && asset != nil ? edit.opacity : 1)
            }
            .overlay {
                if surface == .island {
                    EagleIslandCutouts(capsule: shape.size)
                } else {
                    HStack(spacing: shape.size.height * 0.25) {
                        ForEach(EagleStageAppIcon.App.allCases) { app in
                            EagleStageAppIcon(app: app, size: shape.size.height * 0.58)
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear {
                latest = edit
                shine(picture, on: shape)
            }
            .onChange(of: edit) { edit in
                latest = edit
                // A video that is playing takes it with its next frame.
                guard asset?.kind == .video else { return shine(picture, on: shape) }
                if player.rate == 0 { shine(frame?.id == asset?.id ? frame?.picture : picture, on: shape) }
            }
            .task(id: "\(asset?.id.uuidString ?? "")-\(shape.size.width)") { await follow(on: shape) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Local media preview", es: "Vista previa local"))
    }

    /// Nothing until there is a file: only what the person chooses is ever shown here.
    private var picture: CGImage? {
        guard let asset else { return nil }
        if let sharp, sharp.id == asset.id { return sharp.picture }
        return EagleCustomMediaPictures.thumbnail(of: asset)
    }

    private func shape(in column: CGFloat) -> EagleGalleryLightShape {
        let shown = surface.shown, canvas = surface.canvas
        let width = surface == .island
            ? EagleIslandArtworkGeometry.auraCapsuleSize(availableWidth: 355).width
            // A little narrower than the screen, as in Dock Gallery: its light needs room on both sides.
            : EagleCustomMediaDockCanvas.previewSize(available: CGSize(
                width: max(column - 20, 1), height: 102.333333
            )).width
        let size = CGSize(width: width, height: width * shown.height / shown.width)
        return EagleGalleryLightShape(
            size: size, corner: size.height / 2, rays: surface == .island ? EagleGalleryRay.island : EagleGalleryRay.dock,
            crop: CGRect(
                x: shown.minX / canvas.width, y: shown.minY / canvas.height,
                width: shown.width / canvas.width, height: shown.height / canvas.height
            ),
            scale: EagleGalleryLightShape.scale,
            room: EagleGalleryLightShape.room(for: size, in: column, moved: 0)
        )
    }

    private func shine(_ picture: CGImage?, moving: Bool = false, on shape: EagleGalleryLightShape) {
        let edit = latest
        light.show(
            picture.flatMap { EagleCustomMediaArtwork.drawn($0, edit, on: surface) },
            moving: moving, of: asset?.id.uuidString ?? "", on: shape
        )
    }

    /// It starts again with each file, and when the last one is deleted. A photo gets sharper as soon as it is
    /// read. The light of a video goes with what is playing.
    private func follow(on shape: EagleGalleryLightShape) async {
        latest = edit
        shine(picture, on: shape)
        guard let asset else { return }
        guard asset.kind == .video else {
            guard let picture = await EagleCustomMediaPictures.sharp(asset.mediaURL), !Task.isCancelled else { return }
            sharp = (asset.id, picture)
            shine(picture, on: shape)
            return
        }
        let (start, frames) = await EagleCustomMediaPictures.frames(of: asset.mediaURL, duration: asset.duration ?? 0)
        var last: Int?
        while !Task.isCancelled, frames.count > 1 {
            if player.rate > 0 {
                let played = max(player.currentTime().seconds - start, 0)
                let index = Int(played * EagleCustomMediaVideoTimeline.framesPerSecond) % frames.count
                if index != last {
                    frame = (asset.id, frames[index])
                    shine(frames[index], moving: true, on: shape)
                }
                last = index
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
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
    private var preparation: Task<Void, Never>?
    private var wantsPlaying = false

    func configure(url: URL, duration: Double?) {
        guard currentURL != url else { return }
        stop()
        currentURL = url
        player.isMuted = true
        guard let duration, duration.isFinite, duration > 0 else { return }
        preparation = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            // AVPlayerLooper must receive a duration already loaded from the
            // current asset; doing this asynchronously keeps the editor live.
            guard let loadedDuration = try? await asset.load(.duration),
                  loadedDuration.isNumeric, loadedDuration.seconds.isFinite,
                  loadedDuration.seconds > 0, !Task.isCancelled,
                  let tracks = try? await asset.loadTracks(withMediaType: .video),
                  let track = tracks.first, !Task.isCancelled else { return }
            let playableDuration = min(duration, loadedDuration.seconds)
            let first = await EagleCustomMediaVideoTimeline.firstFrameSecond(
                for: track, duration: playableDuration
            )
            guard let range = EagleCustomMediaVideoTimeline.previewLoopRange(
                assetDuration: loadedDuration, savedDuration: duration, first: first
            ), !Task.isCancelled, let self, self.currentURL == url else { return }
            self.looper = AVPlayerLooper(
                player: self.player, templateItem: AVPlayerItem(asset: asset), timeRange: range
            )
            if self.wantsPlaying { self.player.play() }
        }
    }

    func setPlaying(_ playing: Bool) {
        wantsPlaying = playing
        if playing && looper != nil { player.play() } else { player.pause() }
    }

    func stop() {
        preparation?.cancel()
        preparation = nil
        wantsPlaying = false
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        currentURL = nil
    }
}
