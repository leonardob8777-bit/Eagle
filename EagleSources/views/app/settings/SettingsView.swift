//
//  SettingsView.swift
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import UIKit

/// Subtle press feedback for custom card-style buttons (e.g. the developer card).
/// Honors Reduce Motion by dropping the scale transform and animation.
private struct PressableCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
            .opacity(configuration.isPressed ? 0.96 : 1)
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.16),
                value: configuration.isPressed
            )
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @AppStorage(EagleAppearanceMode.storageKey)
    private var appearanceModeRaw = EagleAppearanceMode.dark.rawValue
    @AppStorage("keepAlive") private var keepAlive: Bool = false

    @AppStorage(EaglePreferenceKeys.disableLogDividers) private var loggerNoBS: Bool = true
    @AppStorage("showFMInTabs") private var showFMInTabs: Bool = true
    @AppStorage("selectedFMAppsDisplayMode") private var selectedFMAppsDisplayMode: EagleFileManagerAppsDisplayMode = .appName
    @AppStorage("fmRecursiveSearch") private var fmRecursiveSearch: Bool = false
    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    @State private var showingTelegram = false
    @AppStorage(EagleBackdrop.storageKey) private var backdropEnabled = true

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var advancedToolsAllowed: Bool {
        EagleFeaturePolicy.allows(.advancedSystemTools, channel: channel)
    }

    /// On iOS 26 the navigation bar keeps no black band of its own: the list slides under the title and
    /// Close behind the system's soft edge instead of being cut by a straight line. Earlier systems keep
    /// the bar exactly as before. Appearance only.
    private static var navigationBarBackgroundVisibility: Visibility {
        if #available(iOS 26.0, *) { return .hidden }
        return .automatic
    }

    /// Eagle and its creator in one card: the app with its version, then the link to Leonardo's GitHub.
    private var identityCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                AppIcon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.appName)
                        .font(.title3.weight(.semibold))
                    Text(EagleLocalization.text(
                        en: "Version \(AppInfo.appVersion) (\(AppInfo.appBuild))",
                        es: "Versión \(AppInfo.appVersion) (\(AppInfo.appBuild))"
                    ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)

            Divider()
                .padding(.leading, 16)
                .padding(.trailing, identityCardDividerTrailingInset)

            Link(destination: URL(string: "https://github.com/leonardob8777-bit")!) {
                HStack(spacing: 12) {
                    Image("LeonardoAvatar")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(EagleLocalization.text(en: "Made by Leonardo", es: "Hecho por Leonardo"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("@leonardob8777-bit")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(EagleLocalization.text(
                en: "Leonardo, creator of Eagle. Opens GitHub profile.",
                es: "Leonardo, creador de Eagle. Abre el perfil de GitHub."
            ))
            .accessibilityAddTraits(.isLink)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: identityCardCornerRadius, style: .continuous))
    }

    /// On iOS 26 the card takes the 26 pt corners of the grouped sections below it; earlier systems keep its original 20 pt.
    private var identityCardCornerRadius: CGFloat {
        if #available(iOS 26.0, *) { return 26 }
        return 20
    }

    /// On iOS 26 the list separators stop 16 pt before the trailing edge, so this divider does too; earlier systems keep it running to the edge.
    private var identityCardDividerTrailingInset: CGFloat {
        if #available(iOS 26.0, *) { return 16 }
        return 0
    }

    var body: some View {
        NavigationStack {
            List {
                preferencesSections
            }
            .eagleSettingsList(title: EagleLocalization.text(en: "Settings", es: "Ajustes"), dismiss: dismiss)
            // iOS 26: a soft edge under the title bar instead of a straight black cut (see above).
            .toolbarBackground(Self.navigationBarBackgroundVisibility, for: .navigationBar)
            .sheet(isPresented: $showingTelegram) {
                TelegramSafariView(url: EagleLinks.telegram)
                    .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Settings

    @ViewBuilder
    private var preferencesSections: some View {
        Section {
            identityCard
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
        }

        Section {
            Picker(selection: $language) {
                ForEach(EagleLanguage.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Language", es: "Idioma"), systemImage: "globe")
            }
            .pickerStyle(.menu)

            Picker(selection: $appearanceModeRaw) {
                ForEach(EagleAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Appearance", es: "Apariencia"), systemImage: "circle.lefthalf.filled")
            }
            .pickerStyle(.menu)
            // The menu keeps the chosen option's old text; rebuilt so it follows a language change.
            .id(language)

            // The Eagle background, moved here from Access. From a sheet there is no switch on the
            // screen to open the circle from, so the background simply fades in or out.
            Toggle(isOn: Binding(
                get: { backdropEnabled },
                set: { on in
                    EagleBackdrop.toggleOrigin = nil
                    withAnimation(.easeInOut(duration: EagleBackdrop.toggleDuration)) { backdropEnabled = on }
                }
            )) {
                SettingsRowLabel(EagleLocalization.text(en: "Eagle background", es: "Fondo Eagle"), systemImage: "photo.fill.on.rectangle.fill")
            }

            Toggle(isOn: $keepAlive) {
                SettingsRowLabel(EagleLocalization.text(en: "Keep Alive", es: "Mantener activa"), systemImage: "bolt.fill")
            }
            .onChange(of: keepAlive) { _ in
                if keepAlive {
                    if !kaenabled { toggleka() }
                } else {
                    if kaenabled { toggleka() }
                }
            }
        } header: {
            Text(EagleLocalization.text(en: "General", es: "General"))
        } footer: {
            Text(EagleLocalization.text(
                en: "Keep Alive lets Eagle keep working while it is in the background.",
                es: "Mantener activa permite que Eagle siga funcionando en segundo plano."
            ))
        }

        Section {
            NavigationLink(destination: EagleCompatibilityCenterView()) {
                SettingsRowLabel(EagleLocalization.text(en: "Compatibility", es: "Compatibilidad"), systemImage: "checkmark.shield.fill")
            }
            LabeledContent {
                Text(channel.title)
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"), systemImage: "slider.horizontal.3")
            }
            NavigationLink(destination: CreditsView()) {
                SettingsRowLabel(EagleLocalization.text(en: "Credits", es: "Créditos"), systemImage: "heart.fill")
            }
        } header: {
            Text("Eagle")
        } footer: {
            if !advancedToolsAllowed {
                Text(EagleLocalization.text(
                    en: "Kernelcache and RemoteCall controls require the Laboratory channel.",
                    es: "Los controles de Kernelcache y RemoteCall requieren el canal Laboratorio."
                ))
            }
        }

        Section {
            Toggle(isOn: $loggerNoBS) {
                SettingsRowLabel(EagleLocalization.text(en: "Hide log dividers", es: "Ocultar separadores del registro"), systemImage: "text.alignleft")
            }
            .onChange(of: loggerNoBS) { disabled in
                EaglePreferenceMigration.persistDisableLogDividers(disabled)
            }

            if advancedToolsAllowed {
                Picker(selection: $selectedFMAppsDisplayMode) {
                    ForEach(EagleFileManagerAppsDisplayMode.allCases, id: \.self) { mode in
                        Text(fileManagerModeTitle(mode)).tag(mode)
                    }
                } label: {
                    SettingsRowLabel(EagleLocalization.text(en: "App folders shown as", es: "Carpetas de apps como"), systemImage: "folder.fill")
                }
                .pickerStyle(.menu)
                Toggle(isOn: $fmRecursiveSearch) {
                    SettingsRowLabel(EagleLocalization.text(en: "Search inside folders", es: "Buscar dentro de carpetas"), systemImage: "magnifyingglass")
                }
                Toggle(isOn: $showFMInTabs) {
                    SettingsRowLabel(EagleLocalization.text(en: "File Manager in tabs", es: "Archivos en las pestañas"), systemImage: "rectangle.split.3x1.fill")
                }
            }
        } header: {
            Text(EagleLocalization.text(en: "Advanced", es: "Avanzado"))
        }

        // The same Telegram button as the welcome, closing the list.
        Section {
            EagleTelegramButton { showingTelegram = true }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
        }
    }

    private func fileManagerModeTitle(_ mode: EagleFileManagerAppsDisplayMode) -> String {
        switch mode {
        case .UUID: return "UUID"
        case .bundleID: return "Bundle ID"
        case .appName: return EagleLocalization.text(en: "App name", es: "Nombre de la app")
        }
    }
}
