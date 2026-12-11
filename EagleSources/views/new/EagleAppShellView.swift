import SwiftUI
import SafariServices

private enum EagleAppSection {
    case access
    case customize
}

struct EagleAppShellView: View {
    let passcodeAccess: EaglePasscodeScreenAccess
    @ObservedObject private var sceneManager = EagleSceneManager.shared
    @State private var selectedSection = EagleAppSection.customize
    /// Observed so the tab titles and contents change language at once, like the rest of the app.
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    /// Bumped a moment after the language changes, once no menu or sheet is still open: the tabs are
    /// then rebuilt in the new language. Rebuilding them at once tore the language menu and the
    /// Settings sheet out from under the finger while they were still on screen, freezing the app.
    @State private var languageEpoch = 0
    @State private var languageRebuildPending = false

    private let shellBackground = Color(uiColor: .systemGroupedBackground)

    var body: some View {
        TabView(selection: $selectedSection) {
            EagleBeta10AccessView()
                // Rebuilt in the new language at once (cards that hold no language state otherwise
                // keep their old text until reopened). The tab itself stays where it is.
                .id(languageEpoch)
                .environment(\.eagleMediaPreviewsEnabled, selectedSection == .access)
                .environment(\.eagleTabIsCurrent, selectedSection == .access)
                .tabItem {
                    Label(EagleLocalization.text(en: "Access", es: "Acceso"), systemImage: "lock.shield.fill")
                }
                .tag(EagleAppSection.access)

            EagleHomeView(passcodeAccess: passcodeAccess)
                .id(languageEpoch)
                .environment(\.eagleMediaPreviewsEnabled, selectedSection == .customize)
                .environment(\.eagleTabIsCurrent, selectedSection == .customize)
                .tabItem {
                    Label(EagleLocalization.text(en: "Customize", es: "Personalizar"), systemImage: "sparkles")
                }
                .tag(EagleAppSection.customize)
        }
        .tint(.primary)
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .background(shellBackground.ignoresSafeArea())
        // A light tick when switching tabs, like a system picker.
        .onChange(of: selectedSection) { _ in UISelectionFeedbackGenerator().selectionChanged() }
        .onChange(of: language) { _ in rebuildTabsWhenSettled() }
        .onAppear {
            // The screens land as soon as Eagle opens. With the welcome on top this happens out of sight,
            // so when it opens they are already in place and nothing lands afterwards.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { EagleArrival.shared.arrive() }
        }
        .eagleNotice(item: $sceneManager.notice, title: "Eagle Scenes") { $0.message }
        .overlay {
            if sceneManager.isApplying {
                EagleBlockingProgress(
                    title: EagleLocalization.text(
                        en: "Applying Scene safely",
                        es: "Aplicando Scene de forma segura"
                    ),
                    progress: sceneManager.progress
                )
            }
        }
    }

    /// Lets the language menu finish closing, and waits for any sheet or alert (Settings shows its own
    /// texts in the new language meanwhile), then rebuilds both tabs in the new language.
    private func rebuildTabsWhenSettled() {
        guard !languageRebuildPending else { return }
        languageRebuildPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { finishLanguageRebuild() }
    }

    private func finishLanguageRebuild() {
        if Self.windowIsPresenting {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { finishLanguageRebuild() }
            return
        }
        languageRebuildPending = false
        EagleThemeCrossfade.run()
        languageEpoch += 1
    }

    /// True while the app's window shows a sheet, cover or alert (the notification window is ignored).
    private static var windowIsPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { window in
                window.windowLevel == .normal && !window.isHidden
                    && window.rootViewController?.presentedViewController != nil
            }
    }

}

/// Eagle's official Telegram channel.
enum EagleLinks {
    static let telegram = URL(string: "https://t.me/LBsignapp")!
}

/// Opens a link (Telegram) in Safari inside Eagle, tinted Telegram blue.
struct TelegramSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(red: 0.15, green: 0.62, blue: 0.87, alpha: 1)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct EagleBeta10AccessView: View {
    @ObservedObject private var sceneManager = EagleSceneManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    @State private var showingSettings = false
    @State private var showingTelegram = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    accessHeader
                        .eagleArrival(0)

                    if sceneManager.hasPendingShortcut {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(
                                EagleLocalization.text(en: "Scene waiting", es: "Scene en espera"),
                                systemImage: "bolt.shield.fill"
                            )
                            .font(.headline)
                            .foregroundStyle(.primary)

                            EagleAccessView(compact: true) {
                                sceneManager.applyPendingShortcutIfNeeded()
                            }
                        }
                        .eagleArrival(1)
                    } else {
                        EagleAccessView(compact: false) {
                            sceneManager.applyPendingShortcutIfNeeded()
                        }
                        .eagleArrival(1)
                        .eagleScrollDepth()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(EagleLocalization.text(en: "Prepare report", es: "Reporte de Preparar"))
                            .font(.headline)
                            .eagleBackdropText()
                            .padding(.horizontal, 2)
                            .accessibilityAddTraits(.isHeader)
                        EaglePrepareCrashReportCard()
                    }
                    .eagleArrival(2)
                    .eagleScrollDepth()

                    VStack(alignment: .leading, spacing: 10) {
                        Text(EagleLocalization.text(en: "Access tools", es: "Herramientas de acceso"))
                            .font(.headline)
                            .eagleBackdropText()
                            .padding(.horizontal, 2)
                            .accessibilityAddTraits(.isHeader)

                        VStack(spacing: 0) {
                            NavigationLink(destination: EagleCompatibilityCenterView()) {
                                accessRow(
                                    title: EagleLocalization.text(en: "Compatibility", es: "Compatibilidad"),
                                    subtitle: EagleLocalization.text(
                                        en: "Device support and reports",
                                        es: "Compatibilidad y reportes"
                                    ),
                                    systemImage: "checkmark.shield.fill",
                                    accent: .blue
                                )
                            }

                            Divider().padding(.leading, 65)

                            NavigationLink(destination: EagleSystemView()) {
                                accessRow(
                                    title: "Eagle System",
                                    subtitle: EagleLocalization.text(
                                        en: "Guardian and recovery",
                                        es: "Guardian y recuperación"
                                    ),
                                    systemImage: "shield.lefthalf.filled",
                                    accent: .indigo
                                )
                            }
                        }
                        .buttonStyle(EaglePressableStyle(kind: .row))
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
                        }
                        .eagleSurfaceShadow(cornerRadius: 22)
                    }
                    .eagleArrival(3)
                    .eagleScrollDepth()

                    telegramCard
                        .eagleArrival(4)
                        .eagleScrollDepth()

                    trustNote
                        .eagleArrival(5)
                        .eagleScrollDepth()
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .background(EagleBackdrop().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .eagleRootNavigationBar()
            .eagleStatusBarVeil()
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private var accessHeader: some View {
        EagleHeaderBar(language: $language) {
            showingSettings = true
        }
    }

    private func accessRow(
        title: String,
        subtitle: String,
        systemImage: String,
        accent: Color
    ) -> some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .eagleArrivalBounce(delay: 0.5)
                .frame(width: 38, height: 38)
                .background(
                    Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var telegramCard: some View {
        Button {
            showingTelegram = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.24, green: 0.70, blue: 0.90),
                                    Color(red: 0.11, green: 0.52, blue: 0.79),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: -1, y: 1)
                }
                .frame(width: 54, height: 54)

                Text(EagleLocalization.text(en: "Text me", es: "Escríbeme"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .eagleRainbowSweep()

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(EaglePressableStyle(kind: .row))
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
        }
        .eagleSurfaceShadow(cornerRadius: 22)
        .sheet(isPresented: $showingTelegram) {
            TelegramSafariView(url: EagleLinks.telegram)
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EagleLocalization.text(en: "Text me", es: "Escríbeme"))
        .accessibilityAddTraits(.isButton)
    }

    private var trustNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.primary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(EagleLocalization.text(en: "You stay in control", es: "Tú mantienes el control"))
                    .font(.subheadline.weight(.semibold))
                Text(EagleLocalization.text(
                    en: "Preparation starts only when you press Prepare iPhone.",
                    es: "La preparación comienza solo cuando pulsas Preparar iPhone."
                ))
                .font(.footnote)
                .foregroundStyle(EagleVisualTheme.secondaryText(for: colorScheme))
            }
            Spacer()
        }
        .padding(.top, 4)
    }
}
