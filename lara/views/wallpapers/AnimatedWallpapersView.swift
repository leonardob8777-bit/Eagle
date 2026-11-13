import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import Combine
import CoreTransferable
import UniformTypeIdentifiers
import CryptoKit

struct LaraMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let fm = FileManager.default
            let folder = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Wallpaper Drafts", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            try fm.copyItem(at: received.file, to: destination)
            return LaraMovie(url: destination)
        }
    }
}

private enum WallpaperMode: String, CaseIterable, Identifiable {
    case explore
    case create

    var id: String { rawValue }
    var title: String {
        self == .explore
            ? LaraL10n.text(en: "Gallery", es: "Galería")
            : LaraL10n.text(en: "Create", es: "Crear")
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

    @State private var pickerItem: PhotosPickerItem?
    @State private var movieURL: URL?
    @State private var player: AVPlayer?
    @AppStorage("eagle.wallpapers.autoReverses")
    private var autoReverses = false
    @State private var loadingSelection = false
    @State private var message: String?
    @AppStorage("eagle.wallpapers.mode")
    private var mode: WallpaperMode = .explore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .navigationTitle(LaraL10n.text(en: "Wallpapers", es: "Fondos"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { selectedMode in
            if selectedMode == .explore {
                player?.pause()
            } else {
                player?.play()
            }
        }
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            load(item)
        }
        .onDisappear {
            player?.pause()
        }
        .onChange(of: message) { value in
            guard let value else { return }
            let installed = installer.didInstall
            EagleNotifications.shared.show(title: LaraL10n.text(en: "Animated wallpapers", es: "Fondos animados"),
                message: value, kind: installed ? .success : .information,
                actionTitle: installed ? LaraL10n.text(en: "Open Wallpapers", es: "Abrir Fondos") : nil,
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

                if movieURL != nil {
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
            if movieURL != nil || !canInstall {
                EagleApplyBar(ready: canInstall) {
                    installArea
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(LaraL10n.text(
                en: "Your video, on the Lock Screen",
                es: "Tu video, en la pantalla de bloqueo"
            ))
                .font(.title2.weight(.bold))
            Text(LaraL10n.text(
                en: "Pick a short clip. Eagle adapts it and adds it to the iOS wallpaper collection.",
                es: "Elige un clip corto. Eagle lo adapta y lo agrega a la colección de fondos de iOS."
            ))
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .eagleHeaderCard()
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
                        player.play()
                    }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 38, weight: .medium))
                    Text(LaraL10n.text(en: "Select a video", es: "Selecciona un video"))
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
            .padding(.top, 38)
            .allowsHitTesting(false)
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
        .accessibilityLabel(movieURL == nil
            ? LaraL10n.text(en: "Empty preview", es: "Vista previa vacía")
            : LaraL10n.text(en: "Animated wallpaper preview", es: "Vista previa del fondo animado"))
    }

    // Slow, soft aurora that orbits behind the empty preview so the mock feels
    // alive. Hidden once a real video is loaded; frozen with Reduce Motion.
    private var previewAurora: some View {
        EagleAmbientTimeline(paused: reduceMotion) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let spin = reduceMotion
                ? 0
                : (seconds / 16).truncatingRemainder(dividingBy: 1) * 360

            ZStack {
                auroraBlob(Color(red: 0.30, green: 0.80, blue: 1.00), size: 220, x: -60, y: -150)
                auroraBlob(Color(red: 0.62, green: 0.40, blue: 1.00), size: 240, x: 70, y: -20)
                auroraBlob(Color(red: 1.00, green: 0.42, blue: 0.72), size: 200, x: -50, y: 150)
            }
            .rotationEffect(.degrees(spin))
            .blur(radius: 45)
            .opacity(0.5)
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
                    Text(LaraL10n.text(en: "Smooth loop", es: "Repetición suave"))
                        .font(.body.weight(.medium))
                    Text(LaraL10n.text(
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
                Label(movieURL == nil
                    ? LaraL10n.text(en: "Choose video", es: "Elegir video")
                    : LaraL10n.text(en: "Choose another video", es: "Elegir otro video"),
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

                    Button(LaraL10n.text(en: "Cancel", es: "Cancelar"), role: .cancel) {
                        installer.cancel()
                    }
                    .font(.footnote.weight(.medium))
                }
                .transition(.opacity)
            }

            if let movieURL {
                Button {
                    installer.install(video: movieURL, autoReverses: autoReverses)
                } label: {
                    HStack {
                        if installer.isWorking {
                            ProgressView()
                                .tint(EagleVisualTheme.actionText)
                        }
                        Text(installer.isWorking
                            ? LaraL10n.text(en: "Preparing wallpaper…", es: "Preparando fondo…")
                            : LaraL10n.text(en: "Add to Wallpapers", es: "Agregar a Fondos"))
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
            Text(LaraL10n.text(
                en: "Up to 12 seconds. Audio is not included.",
                es: "Hasta 12 segundos. El audio no se incluye."
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)

            Link(LaraL10n.text(en: "Powered by Pocket Poster", es: "Tecnología basada en Pocket Poster"), destination: URL(string: "https://github.com/leminlimez/Pocket-Poster")!)
                .font(.footnote.weight(.medium))
        }
        .padding(.top, 4)
    }

    private func load(_ item: PhotosPickerItem) {
        loadingSelection = true
        Task {
            do {
                guard let movie = try await item.loadTransferable(type: LaraMovie.self) else {
                    throw AnimatedWallpaperError.invalidVideo
                }
                let durationTime = try await AVURLAsset(url: movie.url).load(.duration)
                let duration = CMTimeGetSeconds(durationTime)
                guard duration.isFinite, duration > 0 else {
                    throw AnimatedWallpaperError.invalidVideo
                }
                guard duration <= AnimatedWallpaperBuilder.maximumDuration else {
                    throw AnimatedWallpaperError.videoTooLong
                }

                await MainActor.run {
                    player?.pause()
                    movieURL = movie.url
                    player = AVPlayer(url: movie.url)
                    player?.isMuted = true
                    player?.play()
                    loadingSelection = false
                    pickerItem = nil
                }
            } catch {
                await MainActor.run {
                    loadingSelection = false
                    pickerItem = nil
                    message = error.localizedDescription
                }
            }
        }
    }
}
