//
//  EagleApp.swift
//  Eagle
//
//  Created by ruter on 23.03.26.
//

import SwiftUI
import UniformTypeIdentifiers

let g_isunsupported: Bool = isunsupported()
var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false

@main
struct EagleApp: App {
    @Environment(\.scenePhase) private var appScenePhase
    var body: some Scene {
        WindowGroup { EagleIdentityStartupView(scenePhase: appScenePhase) }
    }
}

/// Imported stores must be complete before any feature singleton reads them.
private struct EagleIdentityStartupView: View {
    let scenePhase: ScenePhase
    @State private var checking = true
    @State private var ready = false
    @State private var failure: String?
    private let migration = EagleIdentityMigrationService()

    var body: some View {
        Group {
            if ready {
                EagleRuntimeRoot(scenephase: scenePhase)
            } else if checking {
                ProgressView("Eagle")
            } else if let failure {
                VStack(spacing: 18) {
                    Text("Eagle").font(.title.bold())
                    Text(failure).multilineTextAlignment(.center)
                    Button("Retry / Reintentar") { Task { await prepare() } }
                }
                .padding(24)
            } else {
                NavigationStack {
                    EagleDataTransferView(mode: .welcome) { ready = true }
                }
            }
        }
        .task { await prepare() }
    }

    private func prepare() async {
        guard !ready else { return }
        checking = true
        failure = nil
        let service = migration
        do {
            try await Task.detached(priority: .userInitiated) {
                try service.recoverInterruptedImport()
            }.value
            ready = service.setupComplete
        } catch {
            failure = error.localizedDescription
        }
        checking = false
    }
}

/// The existing Eagle UI is initialized only after migration or an explicit
/// choice to start a fresh profile. It never reads a partially imported store.
private struct EagleRuntimeRoot: View {
    private static var didBootstrap = false
    @StateObject private var mgr = EagleAccessManager.shared
    private let passcodeAccess = EaglePasscodeScreenAccess.legacy(manager: .shared)
    let scenephase: ScenePhase
    @AppStorage("keepAlive") private var keepalive: Bool = false
    @AppStorage private var language: EagleLanguage
    @AppStorage(EagleAppearanceMode.storageKey)
    private var appearanceModeRaw = EagleAppearanceMode.dark.rawValue
    // The welcome is shown once per installation of Eagle, including an IPA installed over an existing copy.
    @State private var showingStableUpdate = EagleWelcomeInstall.needsWelcome
    // Every other launch opens with the logo from the launch screen growing into the app.
    @State private var showingLaunchSplash = !EagleWelcomeInstall.needsWelcome
    // The likes and people guide, once, inside Eagle after the welcome or the opening.
    @State private var showingGuide = false
    @AppStorage(EagleLikesGuide.seenKey) private var guideSeen = false

    private var preferredColorScheme: ColorScheme? {
        (EagleAppearanceMode(rawValue: appearanceModeRaw) ?? .dark).preferredColorScheme
    }
    
    init(scenephase: ScenePhase) {
        self.scenephase = scenephase
        // SwiftUI can recreate this value repeatedly. Swizzling and global
        // startup effects must execute once, after the migration gate.
        if !Self.didBootstrap {
            Self.didBootstrap = true
            // Repair only Eagle's interrupted App Group cache lease before any
            // gallery action. An unknown symlink or conflicting directory is left
            // intact and the later access probe will fail closed.
            do {
                _ = try EagleKamuiBridge.recoverInterruptedLease()
            } catch {
                NSLog("(kamui lease recovery) %@", error.localizedDescription)
            }
            EagleLanguage.migratePreference(defaults: .standard)
            EaglePreferenceMigration.runIfNeeded()
            EagleMigrateEnginePreferences(.standard)
            // Simplified Chinese interface text (the table lives outside the core module).
            EagleLocalization.chineseText = EagleChineseText.translate
            EagleLocalization.russianText = EagleRussianText.translate
            EagleLocalization.vietnameseText = EagleVietnameseText.translate
            EagleStyleRecoveryStorage.shared.prewarmLegacyImportIfPresent()
            // The screens are in place from the first frame: the opening (or the welcome) reveals them.
            EagleArrival.shared.arrive()
            EagleSpectrumStyle.configureGlobalNavigationAppearance()

            #if DEBUG
            weonadebugbuild_pjbweouttahereexclamationmark = true
            #endif
        
            // fix file picker
            if let fixMethod = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:))
            ), let origMethod = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:))
            ) {
                method_exchangeImplementations(origMethod, fixMethod)
            } else {
                NSLog("(document picker) initializer fix unavailable; continuing without swizzle")
            }
        
            if UserDefaults.standard.bool(forKey: "keepAlive") {
                toggleka()
            }

            globallogger.capture()
        }
        _language = AppStorage(
            wrappedValue: EagleLanguage.resolve(defaults: .standard), EagleLanguage.storageKey
        )
    }
    
    var body: some View {
            EagleAppShellView(passcodeAccess: passcodeAccess)
            .background(EagleNotificationInstaller().frame(width: 0, height: 0))
            .environmentObject(mgr)
            .environment(\.eagleDeviceIdentified, mgr.sbxready)
            .environment(\.locale, language.locale)
            // Every switch in the app keeps its knob visible (see EagleSwitchToggleStyle).
            .toggleStyle(EagleSwitchToggleStyle())
            .preferredColorScheme(preferredColorScheme)
            // Choosing Light, Dark or System in Settings crossfades the window instead of flipping.
            .onChange(of: appearanceModeRaw) { _ in EagleThemeCrossfade.run() }
            // Switching the language crossfades the texts the same way.
            .onChange(of: language) { _ in EagleThemeCrossfade.run() }
            .overlay {
                if mgr.showrespring {
                    respringview()
                        .brightness(-1.0)
                        .ignoresSafeArea()
                }
            }
            .onAppear {
                // The first launch does not report a change to .active, so the heartbeat starts here too.
                EagleLikes.shared.startPresence()
                if !isunsupported() {
                    // WindowGroup can appear again while a native worker is
                    // active. Cached XPF resolution writes shared offsets.
                    if let cachedOffsets = EagleKernelCacheOperation.tryRun({
                        init_offsets()
                        offsets_init()
                        return emergencyfixfunctiontobereplacedlateronquestionmark()
                    }) {
                        mgr.hasOffsets = cachedOffsets
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if !showingStableUpdate {
                        EagleSceneManager.shared.applyPendingShortcutIfNeeded()
                    }
                }
            }
            .onChange(of: scenephase, perform: handleScenePhase)
            // Once Eagle is prepared, PosterBoard's UUID is saved: wallpapers can then be added later
            // without preparing again (Coconut's way).
            .onChange(of: mgr.sbxready) { ready in
                if ready { EaglePosterBoardUUID.discoverAndSave() }
            }
            .allowsHitTesting(!showingStableUpdate && !showingLaunchSplash)
            .accessibilityHidden(showingStableUpdate || showingLaunchSplash)
            // No zoom while the welcome closes: the welcome clears onto the app's own backdrop, so only
            // the app's content appears. (A scaled app also lays its backdrop out below the top safe area
            // until it is back at full size, which showed as a band and a jump at the end.)
            .overlay {
                if showingStableUpdate {
                    EagleBeta10WelcomeView(onContinue: {
                        EagleWelcomeInstall.markSeen()
                        showingStableUpdate = false
                        EagleArrival.shared.arrive()
                        EagleSceneManager.shared.applyPendingShortcutIfNeeded()
                    }, onReveal: {
                        // The app's content lands on the backdrop as the welcome clears.
                        EagleArrival.shared.arrive()
                    })
                    .environment(\.locale, language.locale)
                    .ignoresSafeArea()
                    .zIndex(100)
                }
            }
            .overlay {
                if showingGuide {
                    EagleLikesGuide { showingGuide = false }
                        .environment(\.locale, language.locale)
                        .zIndex(99)
                }
            }
            .overlay {
                if showingLaunchSplash {
                    EagleLaunchSplash { showingLaunchSplash = false }
                        .zIndex(101)
                }
            }
            // One owner: leaving either opening restores the bar on every app route.
            .statusBarHidden(showingStableUpdate || showingLaunchSplash)
            .onChange(of: showingStableUpdate) { _ in EagleStatusBar.refresh() }
            .onChange(of: showingLaunchSplash) { _ in EagleStatusBar.refresh() }
            .onChange(of: showingStableUpdate) { _ in showGuideIfNeeded() }
            .onChange(of: showingLaunchSplash) { _ in showGuideIfNeeded() }
    }
    
    private func showGuideIfNeeded() {
        guard !guideSeen, !showingStableUpdate, !showingLaunchSplash else { return }
        // A moment after the app is in place, so the guide does not land on the opening.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if !guideSeen { showingGuide = true }
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            // Permission sheets and Control Center also make the app inactive.
            // They must not tear down a session while a user action is running.
            break

        case .background:
            mgr.remoteAppDidEnterBackground()
            EagleLikes.shared.stopPresence()
            // Preserve cleanup diagnostics without closing stdout underneath
            // a worker that is still finishing a native operation.
            globallogger.flushToDisk()

        case .active:
            globallogger.capture()
            mgr.remoteAppDidBecomeActive()
            EagleLikes.shared.startPresence()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if !showingStableUpdate {
                    EagleSceneManager.shared.applyPendingShortcutIfNeeded()
                }
            }

        @unknown default:
            break
        }
    }

}

// file picker fixes
extension UIDocumentPickerViewController {
    @objc func fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        return fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}

// make strings compatiable with errors
extension String: @retroactive Error {}
