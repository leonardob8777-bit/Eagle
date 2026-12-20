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
        // A deleted selection falls back to the latest remaining import.
        savedAssets.first(where: { $0.id == selectedID }) ?? savedAssets.max(by: { $0.createdAt < $1.createdAt })
    }

    private var title: String {
        surface == .island
            ? EagleLocalization.text(en: "Island Custom Media", es: "Medios propios de Island")
            : EagleLocalization.text(en: "Dock Custom Media", es: "Medios propios del Dock")
    }

    var body: some View {
        // The preview stays put above the scrolling part, so every adjustment below
        // can be watched while it is made.
        VStack(spacing: 0) {
            EagleCustomMediaStage(
                surface: surface,
                asset: selectedAsset,
                edit: draftEdit,
                player: playback.player
            )
            .frame(maxWidth: 540)
            .padding(.horizontal, 20)
            .padding(.bottom, 4)

        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PhotosPicker(
                    selection: $pickerSelection,
                    matching: .any(of: [.images, .videos]),
                    preferredItemEncoding: .current
                ) {
                    HStack(spacing: 12) {
                        EagleCustomMediaIconTile(systemImage: "photo.badge.plus")
                        Text(EagleLocalization.text(en: "Import photo or video", es: "Importar foto o video"))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if importing {
                            EagleRainbowSpinner(size: 18)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 62)
                    .eagleCustomMediaCard(cornerRadius: 18)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(EaglePressableStyle(kind: .card))
                .disabled(importing || applying || library.loadError != nil)
                .accessibilityIdentifier("eagle-custom-media-import")

                if importing {
                    Text(EagleLocalization.text(en: "Checking media…", es: "Verificando el archivo…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, -14)
                        .padding(.horizontal, 4)
                }

                if library.loadError != nil {
                    libraryRecoveryCard
                }

                if let status {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: statusSucceeded == false ? "exclamationmark.triangle.fill"
                              : statusSucceeded == true ? "checkmark.circle.fill" : "hourglass")
                            .foregroundStyle(statusSucceeded == false ? Color.red
                                             : statusSucceeded == true ? Color.green : Color.secondary)
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .eagleCustomMediaCard(cornerRadius: 16)
                    .accessibilityElement(children: .combine)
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
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
        // On the scroll view itself: the list runs under the bar and fades out,
        // instead of being cut in a straight line at the bar's top.
        .safeAreaInset(edge: .bottom) { applyBar }
        // What scrolls up dissolves under the preview instead of ending in a straight cut.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
                Color.black
            }
        }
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

    private var systemEffectSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(EagleLocalization.text(en: "System effect", es: "Efecto del sistema"))
            VStack(alignment: .leading, spacing: 10) {
            if !systemEffectOSSupported {
                Label {
                    Text(EagleLocalization.text(
                        en: "Import and preview are available. Applying to SpringBoard on this iOS version still needs a device test.",
                        es: "Puedes importar y previsualizar. Aplicar el contenido a SpringBoard en esta versión de iOS aún necesita una prueba en dispositivo."
                    ))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.footnote.weight(.semibold))
            } else if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 16 {
                Text(EagleLocalization.text(
                    en: "iOS 16 uses a candidate native renderer. Apply and Restore still need a visible check on the device.",
                    es: "iOS 16 usa un motor nativo candidato. Aplicar y Restaurar aún requieren comprobar el resultado visible en el dispositivo."
                ))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            }
            Text(EagleLocalization.text(
                en: "Apply sends validated PNG frames through the existing Gallery engine when SpringBoard exposes a compatible host. A preview alone does not change the system. GIF uses its first frame.",
                es: "Aplicar envía fotogramas PNG validados mediante el motor Gallery existente cuando SpringBoard expone un host compatible. La vista previa no cambia el sistema. GIF usa su primer fotograma."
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
            .eagleCustomMediaCard(cornerRadius: 20)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.bold())
            .padding(.horizontal, 4)
            .eagleBackdropText()
    }

    private var libraryRecoveryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(EagleLocalization.text(
                    en: "Your media library could not be loaded. Eagle has not reset it.",
                    es: "No se pudo cargar tu biblioteca de medios. Eagle no la ha restablecido."
                ))
                .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.subheadline.weight(.semibold))

            Button(EagleLocalization.text(en: "Retry", es: "Reintentar")) {
                do {
                    try library.reload()
                    status = nil
                    statusSucceeded = nil
                    synchronizeSelection()
                } catch {
                    // The visible library error remains until a successful read.
                }
            }
            .buttonStyle(.bordered)
            .disabled(importing || applying)
            .accessibilityIdentifier("eagle-custom-media-retry")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .eagleCustomMediaCard(cornerRadius: 20)
        .accessibilityIdentifier("eagle-custom-media-library-error")
    }

    private var activeKey: String {
        surface == .island ? "eagle.customMedia.activeIslandID" : "eagle.customMedia.activeDockID"
    }

    private var systemEffectOSSupported: Bool {
        EagleSpringBoardEffectIdentity.supportsRenderer(
            ProcessInfo.processInfo.operatingSystemVersion,
            surface: surface == .island ? .island : .dock,
            modelIdentifier: devicemachine()
        )
    }

    private var applyBar: some View {
        VStack(spacing: 8) {
            if let asset = selectedAsset, isVerifiedActive(asset) {
                Label(EagleLocalization.text(
                    en: [16, 26].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
                        ? "Registered in SpringBoard; check appearance"
                        : "Applied on this SpringBoard session",
                    es: [16, 26].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
                        ? "Registrado en SpringBoard; comprueba el aspecto"
                        : "Aplicado en esta sesión de SpringBoard"
                ),
                      systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
            HStack(spacing: 10) {
                Button { applySelected() } label: {
                    Group {
                        if applying { EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText) }
                        else {
                            Text(systemEffectOSSupported
                                ? EagleLocalization.text(en: "Apply", es: "Aplicar")
                                : EagleLocalization.text(en: "Preview only", es: "Solo vista previa"))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                // Eagle's own Apply look, as on every other Apply screen.
                .buttonStyle(EagleApplyButtonStyle(busy: applying))
                .disabled(selectedAsset == nil || applying || importing ||
                          library.loadError != nil || !systemEffectOSSupported)
                .accessibilityIdentifier("eagle-custom-media-apply")

                Button { restoreOriginal() } label: {
                    Label(EagleLocalization.text(en: "Restore original", es: "Restaurar original"),
                          systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 14)
                        .frame(height: 50)
                        .eagleCustomMediaCard(cornerRadius: 15)
                        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .disabled(applying || importing || !systemEffectOSSupported)
                .opacity(applying || importing || !systemEffectOSSupported ? 0.45 : 1)
                .accessibilityIdentifier("eagle-custom-media-restore")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 40)
        .padding(.bottom, 10)
        // Fades into the screen instead of a grey band with a hard top edge.
        .background {
            LinearGradient(
                stops: [
                    .init(color: Color(uiColor: .systemBackground).opacity(0), location: 0),
                    .init(color: Color(uiColor: .systemBackground).opacity(0.55), location: 0.14),
                    .init(color: Color(uiColor: .systemBackground).opacity(0.92), location: 0.26),
                    .init(color: Color(uiColor: .systemBackground), location: 0.34)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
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

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(EagleLocalization.text(en: "Your media", es: "Tus archivos"))

            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(savedAssets) { asset in
                        let selected = asset.id == selectedAsset?.id
                        let kind = asset.kind == .video
                            ? EagleLocalization.text(en: "Video", es: "Video")
                            : asset.kind == .gif ? "GIF" : EagleLocalization.text(en: "Photo", es: "Foto")
                        Button {
                            selectedID = asset.id
                            draftEdit = asset.edit
                            status = nil
                            statusSucceeded = nil
                        } label: {
                            VStack(spacing: 6) {
                                if let image = UIImage(contentsOfFile: asset.thumbnailURL.path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 92, height: 66)
                                        .clipped()
                                } else {
                                    Image(systemName: "photo")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 92, height: 66)
                                }
                                Text(kind)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                            .frame(width: 96)
                            .padding(5)
                            .eagleCustomMediaCard(cornerRadius: 13)
                            .overlay {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                            }
                        }
                        .buttonStyle(EaglePressableStyle(kind: .card))
                        .disabled(importing || applying)
                        .accessibilityLabel(kind)
                        .accessibilityValue(selected
                            ? EagleLocalization.text(en: "Selected", es: "Seleccionado") : "")
                        .accessibilityIdentifier("eagle-custom-media-\(asset.id.uuidString)")
                    }
                }
                .padding(2)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func editor(for asset: EagleCustomMediaAsset) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(EagleLocalization.text(en: "Adjust preview", es: "Ajustar vista previa"))

            VStack(alignment: .leading, spacing: 0) {
                Picker(EagleLocalization.text(en: "Crop", es: "Recorte"), selection: $draftEdit.cropMode) {
                    Text(EagleLocalization.text(en: "Fill", es: "Llenar")).tag(EagleCustomMediaCropMode.fill)
                    Text(EagleLocalization.text(en: "Fit", es: "Ajustar")).tag(EagleCustomMediaCropMode.fit)
                }
                .pickerStyle(.segmented)
                .padding(.bottom, 14)
                .onChange(of: draftEdit.cropMode) { _ in saveEdit(asset.id) }

                editorSlider(EagleLocalization.text(en: "Scale", es: "Escala"), symbol: "arrow.up.left.and.arrow.down.right",
                             value: $draftEdit.scale, range: 1...3, readout: String(format: "%.1f×", draftEdit.scale), id: asset.id)
                editorSlider(EagleLocalization.text(en: "Horizontal position", es: "Posición horizontal"), symbol: "arrow.left.and.right",
                             value: $draftEdit.offsetX, range: -1...1, readout: signedPercent(draftEdit.offsetX), id: asset.id)
                editorSlider(EagleLocalization.text(en: "Vertical position", es: "Posición vertical"), symbol: "arrow.up.and.down",
                             value: $draftEdit.offsetY, range: -1...1, readout: signedPercent(draftEdit.offsetY), id: asset.id)
                if surface == .dock {
                    editorSlider(EagleLocalization.text(en: "Transparency", es: "Transparencia"), symbol: "circle.lefthalf.filled",
                                 value: $draftEdit.opacity, range: 0...1,
                                 readout: "\(Int((draftEdit.opacity * 100).rounded()))%", id: asset.id)
                }
                if asset.kind != .photo {
                    Divider().padding(.vertical, 6)
                    Toggle(isOn: $draftEdit.loop) {
                        Label(EagleLocalization.text(en: "Loop preview", es: "Repetir vista previa"),
                              systemImage: "repeat")
                            .font(.subheadline)
                    }
                    .onChange(of: draftEdit.loop) { _ in
                        saveEdit(asset.id)
                        updatePlayback()
                    }
                }

                Divider().padding(.vertical, 10)

                HStack {
                    Button {
                        draftEdit = EagleCustomMediaEdit()
                        saveEdit(asset.id)
                    } label: {
                        Label(EagleLocalization.text(en: "Reset adjustments", es: "Restablecer ajustes"),
                              systemImage: "arrow.counterclockwise")
                    }
                    .foregroundStyle(.primary)
                    Spacer()
                    Button(role: .destructive) { showDeleteConfirmation = true } label: {
                        Label(EagleLocalization.text(en: "Delete", es: "Eliminar"), systemImage: "trash")
                    }
                    .foregroundStyle(.red)
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
            .padding(16)
            .eagleCustomMediaCard(cornerRadius: 20)
        }
        .disabled(importing || applying || library.loadError != nil)
    }

    private func signedPercent(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }

    private func editorSlider(_ title: String, symbol: String, value: Binding<Double>, range: ClosedRange<Double>,
                              readout: String, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title).font(.subheadline)
                Spacer()
                Text(readout)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range) { editing in
                if !editing { saveEdit(id) }
            }
            .tint(.primary)
            .accessibilityLabel(title)
            .accessibilityValue(readout)
        }
        .padding(.vertical, 4)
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
                en: "Restore the original appearance before deleting applied media.",
                es: "Restaura la apariencia original antes de eliminar el archivo aplicado."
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

private struct EagleCustomMediaIconTile: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .frame(width: 36, height: 36)
            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private extension View {
    /// Eagle's grouped card: system card colour, continuous corners, hairline edge.
    func eagleCustomMediaCard(cornerRadius: CGFloat) -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }
    }
}

/// The preview drawn the way Island Gallery and Dock Gallery draw theirs: only the exact shape
/// of the island or the Dock, straight on Eagle's backdrop, with the status bar or app icons
/// around it. Presentation only.
private struct EagleCustomMediaStage: View {
    let surface: EagleCustomMediaSurface
    let asset: EagleCustomMediaAsset?
    let edit: EagleCustomMediaEdit
    let player: AVQueuePlayer

    var body: some View {
        Group {
            if surface == .island { islandStage } else { dockStage }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Local media preview", es: "Vista previa local"))
    }

    /// The media laid out on a canvas of the given size, with the user's crop, scale and offset.
    @ViewBuilder
    private func media(width: CGFloat, height: CGFloat) -> some View {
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
            .frame(width: width, height: height)
            .clipped()
        }
    }

    // Same sizes as Island Gallery's stage: the 1200x500 canvas, island inset in it,
    // cut by the island mask and enlarged 1.4 times between the time and the status icons.
    private var islandStage: some View {
        GeometryReader { proxy in
            let islandWidth = min(max(proxy.size.width - 145, 126), 210)
            let canvasHeight = islandWidth / 2.4
            HStack(spacing: 10) {
                Text(verbatim: "9:41")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .fixedSize()
                    .frame(width: 38, alignment: .leading)
                    .eagleBackdropText()

                ZStack {
                    Color.black
                    media(width: islandWidth, height: canvasHeight)
                }
                .frame(width: islandWidth, height: canvasHeight)
                .mask {
                    Image("PhotoAuraVortex")
                        .resizable()
                        .frame(width: islandWidth, height: canvasHeight)
                }
                .scaleEffect(1.40)
                .frame(width: islandWidth, height: canvasHeight)

                HStack(spacing: 5) {
                    Image(systemName: "cellularbars")
                    Image(systemName: "wifi")
                    Image(systemName: "battery.100percent")
                }
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
                .eagleBackdropText()
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 112)
    }

    // Use the exact 1146×318 canvas sent to Gallery. Screen width is not the
    // Dock frame width on iPad or in a split view.
    private var dockStage: some View {
        GeometryReader { proxy in
            let actualHeight: CGFloat = 102.333333
            let previewSize = EagleCustomMediaDockCanvas.previewSize(available: proxy.size)
            let width = previewSize.width
            let height = previewSize.height
            let scale = height / actualHeight
            let shape = RoundedRectangle(cornerRadius: height / 2, style: .circular)

            ZStack {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    media(width: width, height: height)
                        .opacity(edit.opacity)
                }
                .frame(width: width, height: height)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }

                HStack(spacing: 14 * scale) {
                    ForEach(0..<4, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                            .fill(Color.white.opacity(0.90 - Double(index) * 0.08))
                            .frame(width: 43 * scale, height: 43 * scale)
                            .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                    }
                }
                .allowsHitTesting(false)
            }
            .environment(\.colorScheme, .dark)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 150)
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
