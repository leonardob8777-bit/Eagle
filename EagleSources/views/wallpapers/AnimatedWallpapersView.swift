import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import CoreTransferable

enum WallpaperMode: String, CaseIterable, Identifiable {
    case explore
    case create

    var id: String { rawValue }
    var title: String {
        self == .explore
            ? EagleLocalization.text(en: "Gallery", es: "Galería")
            : EagleLocalization.text(en: "Create", es: "Crear")
    }
}

/// A picker result may finish after a newer selection or after this screen exits.
@MainActor
struct EagleWallpaperSelectionGate {
    private var generation: UInt64 = 0
    private(set) var isVisible = false

    mutating func appear() { isVisible = true }

    mutating func disappear() {
        isVisible = false
        generation &+= 1
    }

    mutating func begin() -> UInt64 {
        generation &+= 1
        return generation
    }

    func accepts(_ selection: UInt64) -> Bool {
        isVisible && generation == selection
    }

    func shouldPlay(createMode: Bool, currentTab: Bool, activeScene: Bool) -> Bool {
        isVisible && createMode && currentTab && activeScene
    }
}

struct AnimatedWallpapersView: View {
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
    @ObservedObject private var gallery = EagleWallpaperGalleryStore.shared
    @StateObject private var installer = EagleAnimatedWallpaperInstaller(access: .live)
    /// Observed so Add appears as soon as PosterBoard's UUID is saved.
    @AppStorage(EaglePosterBoardUUID.storageKey) private var savedPosterBoardUUID = ""

    /// Prepared access, or PosterBoard's saved UUID: Prepare is only needed while neither exists.
    private var canInstall: Bool {
        access.isPrepared() || (!savedPosterBoardUUID.isEmpty && EaglePosterBoardUUID.allowsInstallWithoutPreparing)
    }

    private var routeNotice: String? {
        switch EagleWallpaperRouteNotice.creator(
            prepared: access.isPrepared(),
            savedUUIDRoute: !savedPosterBoardUUID.isEmpty && EaglePosterBoardUUID.allowsInstallWithoutPreparing,
            experimental: EagleWallpaperGalleryAccess.showsExperimentalInstallation
        ) {
        case .savedUUIDWriteOnly:
            return EagleLocalization.text(
                en: "Create can send using a saved PosterBoard ID, but Eagle cannot verify or restore this item. Check Wallpapers after adding. Gallery's App Group import and Restore are paused.",
                es: "Crear puede enviar con un ID de PosterBoard guardado, pero Eagle no puede verificar ni restaurar este elemento. Comprueba Fondos después de agregarlo. La importación y Restaurar de Galería mediante App Group están en pausa."
            )
        case .experimentalUnavailable:
            return EagleLocalization.text(
                en: "Create cannot use a saved PosterBoard ID here. Gallery can show App Group diagnosis, but its import and Restore are paused.",
                es: "Crear no puede usar aquí un ID de PosterBoard guardado. Galería puede mostrar el diagnóstico de App Group, pero su importación y Restaurar están en pausa."
            )
        case .prepared, .requiresPrepare:
            return nil
        }
    }

    @State private var pickerItem: PhotosPickerItem?
    @State private var movie: EagleWallpaperMovie?
    @State private var player: AVPlayer?
    @State private var selectionGate = EagleWallpaperSelectionGate()
    @State private var selectionTask: Task<Void, Never>?
    @AppStorage("eagle.wallpapers.autoReverses")
    private var autoReverses = false
    @State private var loadingSelection = false
    @State private var message: String?
    @AppStorage("eagle.wallpapers.mode")
    private var mode: WallpaperMode = .explore
    @State private var browsing = EagleWallpaperBrowsing()
    /// Until someone opens or closes it, the notice shows when there is something to know before adding.
    @State private var showsNotice: Bool?
    @FocusState private var typing: Bool
    @Environment(\.eagleTabIsCurrent) private var tabIsCurrent
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if mode == .explore {
                WallpaperGalleryView(mode: $mode, browsing: $browsing)
            } else {
                creatorView
            }
        }
        .eagleScreenBackdrop()
        .modifier(EagleWallpaperResults())
        .navigationTitle(EagleLocalization.text(en: "Wallpapers", es: "Fondos"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selectionGate.appear()
            updatePlayback()
        }
        .onChange(of: mode) { _ in updatePlayback() }
        .onChange(of: tabIsCurrent) { _ in updatePlayback() }
        .onChange(of: scenePhase) { _ in updatePlayback() }
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            load(item)
        }
        .onDisappear {
            selectionGate.disappear()
            selectionTask?.cancel()
            selectionTask = nil
            loadingSelection = false
            pickerItem = nil
            releasePreviewPlayback()
        }
        .onChange(of: message) { value in
            guard let value else { return }
            let installed = installer.didInstall
            // Cancelling is not a failure, nor is having to open Wallpapers by hand.
            let harmless = installer.pickerFailed || value == AnimatedWallpaperError.cancelled.localizedDescription
            EagleNotifications.shared.show(title: EagleLocalization.text(en: "Animated wallpapers", es: "Fondos animados"),
                message: value, kind: installed ? .success : (harmless ? .information : .error),
                actionTitle: installed ? EagleLocalization.text(en: "Open Wallpapers", es: "Abrir Fondos") : nil,
                action: installed ? { installer.openWallpaperPicker() } : nil)
            message = nil
        }
        .onChange(of: installer.resultMessage) { result in
            if let result { message = result }
        }
    }

    /// Laid out like the gallery, so going from one to the other moves nothing: the iPhone, what it is,
    /// choosing the video and the options.
    private var creatorView: some View {
        EagleWallpaperLayout(typing: false) {
            preview
        } name: {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(EagleLocalization.text(
                        en: "Your video, on the Lock Screen",
                        es: "Tu video, en la pantalla de bloqueo"
                    ))
                        .font(.title3.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(movie == nil
                        ? EagleLocalization.text(
                            en: "Up to 12 seconds. Audio is not included.",
                            es: "Hasta 12 segundos. El audio no se incluye."
                        )
                        : EagleLocalization.text(
                            en: "The video plays backward before starting over.",
                            es: "El video vuelve hacia atrás antes de comenzar otra vez."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .opacity(movie == nil || autoReverses ? 1 : 0)
                        .accessibilityHidden(movie != nil && !autoReverses)
                }
                .eagleBackdropText()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        if movie != nil { loopOption }
                        videoPicker {
                            Text(movie == nil
                                ? EagleLocalization.text(en: "Choose video", es: "Elegir video")
                                : EagleLocalization.text(en: "Choose another video", es: "Elegir otro video"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity)
                                .eagleGalleryTab(selected: false)
                        }
                        .buttonStyle(EaglePressableStyle())
                    }
                    Link(
                        EagleLocalization.text(en: "Powered by Pocket Poster", es: "Tecnología basada en Pocket Poster"),
                        destination: URL(string: "https://github.com/leminlimez/Pocket-Poster")!
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .eagleBackdropText()
                }
            }
        } options: {
            EagleWallpaperOptions(mode: $mode, browsing: $browsing, shownID: nil, typing: $typing)
        } bar: {
            // On an iOS that Eagle cannot prepare it says so, in one line, instead of offering Prepare.
            EagleApplyBar(ready: canInstall || isunsupported()) {
                installArea
            }
        }
    }

    /// Smooth loop: chosen or not, like the rest of the options.
    private var loopOption: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            autoReverses.toggle()
        } label: {
            Text(EagleLocalization.text(en: "Smooth loop", es: "Repetición suave"))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .eagleGalleryTab(selected: autoReverses)
        }
        .buttonStyle(EaglePressableStyle())
        .disabled(installer.isWorking)
        .accessibilityAddTraits(autoReverses ? .isSelected : [])
        .accessibilityHint(EagleLocalization.text(
            en: "The video plays backward before starting over.",
            es: "El video vuelve hacia atrás antes de comenzar otra vez."
        ))
    }

    private func videoPicker<Content: View>(@ViewBuilder label: @escaping () -> Content) -> some View {
        PhotosPicker(selection: $pickerItem, matching: .videos, label: label)
            .disabled(installer.isWorking || loadingSelection)
    }

    private var lastSeen: EagleWallpaper? {
        gallery.wallpapers.first { $0.id == browsing.chosenID } ?? gallery.wallpapers.first(where: \.listed)
    }

    /// The same iPhone as in the gallery. Without a video, a tap on it chooses one.
    private var preview: some View {
        videoPicker {
            EagleDeviceFrame {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack {
                        Color(white: 0.07)
                        if movie == nil, let url = lastSeen?.showsURL {
                            // Something of the wallpaper that was being looked at, waiting for the video.
                            EagleGalleryArt(url: url, pixels: 1200) { Color.clear }
                                .scaleEffect(1.25)
                                .blur(radius: 20)
                                .opacity(0.6)
                        }
                        if let player {
                            VideoPlayer(player: player)
                                .disabled(true)
                                .allowsHitTesting(false)
                                .onAppear {
                                    player.isMuted = true
                                    updatePlayback()
                                }
                        } else if loadingSelection {
                            EagleRainbowSpinner(size: 22)
                        } else if movie == nil {
                            Image(systemName: "plus")
                                .font(.system(size: width * 0.13, weight: .medium))
                                .foregroundStyle(.white)
                        }
                        VStack(spacing: 0) {
                            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(
                                Locale(identifier: EagleLocalization.language.rawValue))))
                                .font(.system(size: width * 0.062, weight: .medium))
                            Text("9:41")
                                .font(.system(size: width * 0.29, weight: .semibold, design: .rounded))
                            Spacer()
                        }
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(player == nil ? 0 : 0.35), radius: 6, y: 1)
                        .padding(.top, width * 0.2)
                        Capsule()
                            .fill(Color.black)
                            .frame(width: width * 0.31, height: width * 0.09)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, width * 0.035)
                    }
                    .frame(width: width, height: proxy.size.height)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(EaglePressableStyle())
        .accessibilityLabel(movie == nil
            ? EagleLocalization.text(en: "Empty preview", es: "Vista previa vacía")
            : EagleLocalization.text(en: "Animated wallpaper preview", es: "Vista previa del fondo animado"))
        .accessibilityHint(movie == nil
            ? EagleLocalization.text(en: "Choose video", es: "Elegir video")
            : EagleLocalization.text(en: "Choose another video", es: "Elegir otro video"))
    }

    /// "Add to Wallpapers" and its progress, in the screen's fixed bottom bar.
    @ViewBuilder
    private var installArea: some View {
        VStack(spacing: 12) {
            if installer.isWorking {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(installer.progressLabel)
                            .font(.footnote.weight(.medium))
                        Spacer()
                        Text("\(Int(installer.progress * 100))%")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: installer.progress)

                    Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                        installer.cancel()
                    }
                    .font(.footnote.weight(.medium))
                }
                .eagleActionBarCard()
                .transition(.opacity)
            }

            EagleWallpaperBar(
                hasNotice: routeNotice != nil,
                showsNotice: Binding(get: { showsNotice ?? canInstall }, set: { showsNotice = $0 })
            ) {
                Text(routeNotice ?? "")
            } action: {
                Button {
                    guard let movie else { return }
                    installer.install(movie: movie, autoReverses: autoReverses)
                } label: {
                    HStack {
                        if installer.isWorking {
                            EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                        }
                        Text(installer.isWorking
                            ? EagleLocalization.text(en: "Preparing wallpaper…", es: "Preparando fondo…")
                            : canInstall
                                ? EagleLocalization.text(en: "Add to Wallpapers", es: "Agregar a Fondos")
                                : EagleLocalization.text(en: "Preview only on this iOS", es: "Solo vista previa en este iOS"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: installer.isWorking))
                .disabled(movie == nil || !canInstall || installer.isWorking)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: installer.isWorking)
    }

    private func updatePlayback() {
        if selectionGate.shouldPlay(
            createMode: mode == .create,
            currentTab: tabIsCurrent,
            activeScene: scenePhase == .active
        ) {
            preparePreviewPlaybackIfNeeded()
            player?.play()
        } else {
            player?.pause()
            if scenePhase == .background || mode != .create || !tabIsCurrent || !selectionGate.isVisible {
                releasePreviewPlayback()
            }
        }
    }

    private func preparePreviewPlaybackIfNeeded() {
        guard player == nil, let movie else { return }
        let prepared = AVPlayer(url: movie.url)
        prepared.isMuted = true
        player = prepared
    }

    private func releasePreviewPlayback() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func load(_ item: PhotosPickerItem) {
        selectionTask?.cancel()
        let selection = selectionGate.begin()
        loadingSelection = true
        selectionTask = Task {
            do {
                guard let movie = try await item.loadTransferable(type: EagleWallpaperMovie.self) else {
                    throw AnimatedWallpaperError.invalidVideo
                }
                guard !Task.isCancelled, selectionGate.accepts(selection) else { return }
                let durationTime = try await AVURLAsset(url: movie.url).load(.duration)
                guard !Task.isCancelled, selectionGate.accepts(selection) else { return }
                let duration = CMTimeGetSeconds(durationTime)
                guard duration.isFinite, duration > 0 else {
                    throw AnimatedWallpaperError.invalidVideo
                }
                guard duration <= AnimatedWallpaperBuilder.maximumDuration else {
                    throw AnimatedWallpaperError.videoTooLong
                }

                releasePreviewPlayback()
                self.movie = movie
                loadingSelection = false
                pickerItem = nil
                selectionTask = nil
                updatePlayback()
            } catch {
                guard !Task.isCancelled, selectionGate.accepts(selection) else { return }
                loadingSelection = false
                pickerItem = nil
                selectionTask = nil
                EagleNotifications.shared.show(title: EagleLocalization.text(en: "Animated wallpapers", es: "Fondos animados"),
                    message: error.localizedDescription, kind: .error)
            }
        }
    }
}
