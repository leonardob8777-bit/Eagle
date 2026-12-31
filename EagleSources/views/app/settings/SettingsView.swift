//
//  SettingsView.swift
//
//  Created by ruter on 29.03.26.
//

import SwiftUI
import UIKit

/// Subtle press feedback for custom card-style buttons (e.g. the developer card).
/// Honors Reduce Motion by dropping the scale transform and animation.
struct PressableCardButtonStyle: ButtonStyle {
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(EagleReleaseChannel.storageKey)
    private var channelRaw = EagleReleaseChannel.stable.rawValue
    @AppStorage(EagleAppearanceMode.storageKey)
    private var appearanceModeRaw = EagleAppearanceMode.dark.rawValue
    @AppStorage("keepAlive") private var keepAlive: Bool = false

    @AppStorage(EagleLanguage.storageKey) private var language = EagleLanguage.english
    @State private var showingTelegram = false
    @AppStorage(EagleBackdrop.storageKey) private var backdropEnabled = true
    @ObservedObject private var appIcon = EagleAppIconStore.shared

    private var channel: EagleReleaseChannel {
        EagleFeaturePolicy.channel(from: channelRaw)
    }

    private var advancedToolsAllowed: Bool {
        EagleFeaturePolicy.allows(.advancedSystemTools, channel: channel)
    }

    /// Eagle, straight on the cracks: its icon and name, which one it is, and who made it.
    private var identity: some View {
        VStack(spacing: 6) {
            EagleAppIconArt(icon: appIcon.icon, side: 76)
            Text("Eagle")
                .font(.system(size: 32, weight: .semibold, design: .serif).lowercaseSmallCaps())
                .tracking(1.5)
            Text(EagleLocalization.text(
                en: "Version \(AppInfo.appVersion) (\(AppInfo.appBuild))",
                es: "Versión \(AppInfo.appVersion) (\(AppInfo.appBuild))"
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Link(destination: URL(string: "https://github.com/leonardob8777-bit")!) {
                HStack(spacing: 8) {
                    Image("LeonardoAvatar")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 26, height: 26)
                        .clipShape(Circle())
                    Text(EagleLocalization.text(en: "Made by Leonardo", es: "Hecho por Leonardo"))
                        .font(.footnote.weight(.semibold))
                    Image(systemName: "arrow.up.forward")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.leading, 5)
                .padding(.trailing, 13)
                .padding(.vertical, 5)
                .frame(minHeight: 36)
                .background(Color.eagleSettingsCard(opaque: reduceTransparency), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressableCardButtonStyle())
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(EagleLocalization.text(
                en: "Leonardo, creator of Eagle. Opens GitHub profile.",
                es: "Leonardo, creador de Eagle. Abre el perfil de GitHub."
            ))
            .accessibilityAddTraits(.isLink)
        }
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        NavigationStack {
            List {
                preferencesSections
            }
            .eagleSettingsList(title: EagleLocalization.text(en: "Settings", es: "Ajustes"), dismiss: dismiss)
            .eagleDarkNavigationBar()
            .modifier(EagleAppliedStyleNotice())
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
            identity
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
        }

        Section {
            Picker(selection: $language) {
                ForEach(EagleLanguage.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Language", es: "Idioma"))
            }
            .pickerStyle(.menu)

            Picker(selection: $appearanceModeRaw) {
                ForEach(EagleAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Appearance", es: "Apariencia"))
            }
            .pickerStyle(.menu)
            // The menu keeps the chosen option's old text; rebuilt so it follows a language change.
            .id(language)

            EagleEnterLink(destination: EagleAppIconView()) {
                LabeledContent {
                    Text(appIcon.icon.design.title)
                } label: {
                    SettingsRowLabel(EagleLocalization.text(en: "Eagle icon", es: "Icono de Eagle"))
                }
            }

            // The Eagle background, moved here from Access. From a sheet there is no switch on the
            // screen to open the circle from, so the background simply fades in or out.
            Toggle(isOn: Binding(
                get: { backdropEnabled },
                set: { on in
                    EagleBackdrop.toggleOrigin = nil
                    withAnimation(.easeInOut(duration: EagleBackdrop.toggleDuration)) { backdropEnabled = on }
                }
            )) {
                SettingsRowLabel(EagleLocalization.text(en: "Eagle background", es: "Fondo Eagle"))
            }

            Toggle(isOn: $keepAlive) {
                SettingsRowLabel(
                    EagleLocalization.text(en: "Keep Alive", es: "Mantener activa"),
                    detail: EagleLocalization.text(en: "Eagle keeps working in the background.", es: "Eagle sigue funcionando en segundo plano.")
                )
            }
            .onChange(of: keepAlive) { _ in
                if keepAlive {
                    if !kaenabled { toggleka() }
                } else {
                    if kaenabled { toggleka() }
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
        .listRowBackground(Color.eagleSettingsCard(opaque: reduceTransparency))

        Section {
            EagleEnterLink(destination: EagleDataTransferView(mode: .export)) {
                SettingsRowLabel(EagleLocalization.text(en: "Transfer Eagle data", es: "Trasladar datos de Eagle"))
            }
            EagleEnterLink(destination: EagleCompatibilityCenterView()) {
                SettingsRowLabel(EagleLocalization.text(en: "Compatibility", es: "Compatibilidad"))
            }
            LabeledContent {
                Text(channel.title)
            } label: {
                SettingsRowLabel(EagleLocalization.text(en: "Feature channel", es: "Canal de funciones"))
            }
            EagleEnterLink(destination: CreditsView()) {
                SettingsRowLabel(EagleLocalization.text(en: "Credits", es: "Créditos"))
            }
        } footer: {
            if !advancedToolsAllowed {
                Text(EagleLocalization.text(
                    en: "Kernelcache and RemoteCall controls require the Laboratory channel.",
                    es: "Los controles de Kernelcache y RemoteCall requieren el canal Laboratorio."
                ))
            }
        }
        .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
        .listRowBackground(Color.eagleSettingsCard(opaque: reduceTransparency))

        EagleAppliedStyleSection(background: Color.eagleSettingsCard(opaque: reduceTransparency))

        // The same Telegram button as the welcome, closing the list.
        Section {
            EagleTelegramButton { showingTelegram = true }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        }
    }
}
