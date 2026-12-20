import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import CoreTransferable

private enum WallpaperMode: String, CaseIterable, Identifiable {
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

/// The Gallery / Create switch: a compact capsule that hugs its two options instead of a full-width
/// segmented control, with the chosen option sliding under the finger.
private struct WallpaperModeTabs: View {
    @Binding var mode: WallpaperMode
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(WallpaperMode.allCases) { option in
                let selected = option == mode
                Button {
                    guard !selected else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { mode = option }
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? EagleVisualTheme.actionText : Color.primary.opacity(0.62))
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(EagleVisualTheme.actionFill)
                                    .matchedGeometryEffect(id: "tab", in: selection)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1) }
    }
}

struct AnimatedWallpapersView: View {
    @ObservedObject private var access = EagleWallpaperGalleryAccess.live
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eagleTabIsCurrent) private var tabIsCurrent
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            WallpaperModeTabs(mode: $mode)
                .padding(.top, 8)
                .padding(.bottom, 12)

            if mode == .explore {
                WallpaperGalleryView()
            } else {
                creatorView
            }
        }
        .eagleScreenBackdrop()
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
            EagleNotifications.shared.show(title: EagleLocalization.text(en: "Animated wallpapers", es: "Fondos animados"),
                message: value, kind: installed ? .success : .information,
                actionTitle: installed ? EagleLocalization.text(en: "Open Wallpapers", es: "Abrir Fondos") : nil,
                action: installed ? { installer.openWallpaperPicker() } : nil)
            message = nil
        }
        .onChange(of: installer.resultMessage) { result in
            if let result { message = result }
        }
    }

    private var creatorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                intro
                preview

                if movie != nil {
                    options
                }

                actionArea
                attribution
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if movie != nil || !canInstall {
                EagleApplyBar(ready: canInstall) {
                    installArea
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(EagleLocalization.text(
                en: "Your video, on the Lock Screen",
                es: "Tu video, en la pantalla de bloqueo"
            ))
                .font(.title2.weight(.bold))
            Text(EagleLocalization.text(
                en: "Pick a short clip. Eagle adapts it and adds it to the iOS wallpaper collection.",
                es: "Elige un clip corto. Eagle lo adapta y lo agrega a la colección de fondos de iOS."
            ))
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The preview's aurora colours glow in the card's top corner and fade out before the text.
        .background { AnimatedWallpaperHeaderGlow().padding(-18) }
        .eagleHeaderCard()
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(Color.black)

            if player == nil {
                previewAurora
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .allowsHitTesting(false)
            }

            if let player {
                VideoPlayer(player: player)
                    .disabled(true)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .onAppear {
                        player.isMuted = true
                        updatePlayback()
                    }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 38, weight: .medium))
                    Text(EagleLocalization.text(en: "Select a video", es: "Selecciona un video"))
                        .font(.headline)
                }
                .foregroundStyle(.white.opacity(0.82))
            }

            VStack(spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.caption.weight(.medium))
                Text("9:41")
                    .font(.system(size: 60, weight: .semibold, design: .rounded))
                Spacer()
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
            .padding(.top, 46)
            .allowsHitTesting(false)

            // The Dynamic Island, so the mock reads as a real iPhone, like Composer's preview.
            Capsule()
                .fill(Color.black)
                .frame(width: 84, height: 24)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 11)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .aspectRatio(9.0 / 17.5, contentMode: .fit)
        .frame(maxWidth: 286)
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.13), radius: 20, y: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(movie == nil
            ? EagleLocalization.text(en: "Empty preview", es: "Vista previa vacía")
            : EagleLocalization.text(en: "Animated wallpaper preview", es: "Vista previa del fondo animado"))
    }

    // Slow, soft aurora that drifts behind the empty preview so the mock feels
    // alive. Hidden once a real video is loaded; frozen with Reduce Motion.
    // It fills the whole screen of the mock and the colours circle inside it
    // (the layer itself never turns), so its edge lies under the phone's own
    // rounded edge instead of showing as a blurred square inside the phone.
    private var previewAurora: some View {
        EagleAmbientTimeline(
            minimumInterval: 1.0 / 12.0,
            paused: reduceMotion || !tabIsCurrent || scenePhase != .active
        ) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let phase = reduceMotion
                ? 0
                : (seconds / 16).truncatingRemainder(dividingBy: 1) * 2 * Double.pi

            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                let drift = { (turn: Double) -> CGSize in
                    CGSize(width: cos(phase + turn) * w * 0.14, height: sin(phase + turn) * h * 0.07)
                }
                ZStack {
                    auroraBlob(Color(red: 0.30, green: 0.80, blue: 1.00), size: w * 0.95,
                               x: -w * 0.20 + drift(0).width, y: -h * 0.22 + drift(0).height)
                    auroraBlob(Color(red: 0.62, green: 0.40, blue: 1.00), size: w * 1.05,
                               x: w * 0.20 + drift(2.1).width, y: h * 0.02 + drift(2.1).height)
                    auroraBlob(Color(red: 1.00, green: 0.42, blue: 0.72), size: w * 0.90,
                               x: -w * 0.12 + drift(4.2).width, y: h * 0.26 + drift(4.2).height)
                }
                .frame(width: w, height: h)
                .blur(radius: 45)
                .opacity(0.5)
            }
        }
    }

    private func auroraBlob(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }

    private var options: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $autoReverses) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(EagleLocalization.text(en: "Smooth loop", es: "Repetición suave"))
                        .font(.body.weight(.medium))
                    Text(EagleLocalization.text(
                        en: "The video plays backward before starting over.",
                        es: "El video vuelve hacia atrás antes de comenzar otra vez."
                    ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.accentColor)
            .padding(18)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var actionArea: some View {
        VStack(spacing: 12) {
            PhotosPicker(selection: $pickerItem, matching: .videos) {
                Label(movie == nil
                    ? EagleLocalization.text(en: "Choose video", es: "Elegir video")
                    : EagleLocalization.text(en: "Choose another video", es: "Elegir otro video"),
                    systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EagleSecondaryButtonStyle())
            .disabled(installer.isWorking || loadingSelection)
        }
    }

    /// "Add to Wallpapers" and its progress, in the screen's fixed bottom bar.
    @ViewBuilder
    private var installArea: some View {
        VStack(spacing: 12) {
            if let routeNotice {
                Text(routeNotice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                .transition(.opacity)
            }

            if let movie {
                Button {
                    installer.install(movie: movie, autoReverses: autoReverses)
                } label: {
                    HStack {
                        if installer.isWorking {
                            EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                        }
                        Text(installer.isWorking
                            ? EagleLocalization.text(en: "Preparing wallpaper…", es: "Preparando fondo…")
                            : EagleLocalization.text(en: "Add to Wallpapers", es: "Agregar a Fondos"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleApplyButtonStyle(busy: installer.isWorking))
                .disabled(!canInstall || installer.isWorking)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: installer.isWorking)
    }

    private var attribution: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(EagleLocalization.text(
                en: "Up to 12 seconds. Audio is not included.",
                es: "Hasta 12 segundos. El audio no se incluye."
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)

            Link(EagleLocalization.text(en: "Powered by Pocket Poster", es: "Tecnología basada en Pocket Poster"), destination: URL(string: "https://github.com/leminlimez/Pocket-Poster")!)
                .font(.footnote.weight(.medium))
        }
        .padding(.top, 4)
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
                message = error.localizedDescription
            }
        }
    }
}

/// The empty preview's aurora colours (cyan, violet, pink) in the Create card's top corner, fading
/// out before the text, so the card and the phone below it read as one piece. Appearance only.
private struct AnimatedWallpaperHeaderGlow: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.height * 0.62, 120)
            ZStack {
                Circle()
                    .fill(Color(red: 0.30, green: 0.80, blue: 1.00))
                    .frame(width: size, height: size)
                    .offset(x: size * 0.30, y: -size * 0.18)
                Circle()
                    .fill(Color(red: 0.62, green: 0.40, blue: 1.00))
                    .frame(width: size, height: size)
                    .offset(x: -size * 0.30, y: size * 0.12)
                Circle()
                    .fill(Color(red: 1.00, green: 0.42, blue: 0.72))
                    .frame(width: size, height: size)
                    .offset(x: size * 0.20, y: size * 0.44)
            }
            .opacity(0.5)
            .blur(radius: size * 0.22)
            .position(x: proxy.size.width * 0.86, y: proxy.size.height * 0.34)
        }
        .mask(
            LinearGradient(
                colors: [.clear, .black.opacity(0.55), .black],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
