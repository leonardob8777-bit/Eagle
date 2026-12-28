//
//  TweaksView.swift
//  Eagle
//
//  Created by lunginspector on 5/3/26.
//

import SwiftUI

struct TweaksView: View {
    @ObservedObject var mgr: EagleAccessManager
    
    var body: some View {
        NavigationStack {
            List {
                Section(header: HeaderLabel(text: "SpringBoard", icon: "house")) {
                    if EagleFeatureProfile.includes(.remoteCallCustomizer) {
                        NavigationLink("RemoteCall Customizer", destination: RemoteView(mgr: mgr))
                            .disabled(!mgr.dsready || !mgr.rcready)
                    }
                    if EagleFeatureProfile.includes(.liquidGlass) {
                        NavigationLink("Liquid Glass", destination: LiquidGlassView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.vfsready)
                    }
                    if EagleFeatureProfile.includes(.springBoardCustomizer) {
                        NavigationLink("SpringBoard Customizer", destination: SpringBoardView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.vfsready)
                    }
                }
                
                Section(header: HeaderLabel(text: "Lock Screen", icon: "lock")) {
                    if EagleFeatureProfile.includes(.passcodeTheme) {
                        NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))
                    }
                }
                
                Section(header: HeaderLabel(text: "Apps", icon: "app")) {
                    if EagleFeatureProfile.includes(.cardOverwrite) {
                        NavigationLink("Card Overwrite", destination: CardView())
                    }
                    if EagleFeatureProfile.includes(.appDecrypt) {
                        NavigationLink("App Decrypt", destination: DecryptView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                    if EagleFeatureProfile.includes(.threeAppBypass) {
                        NavigationLink("3 App Bypass", destination: AppsView(engine: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                    if EagleFeatureProfile.includes(.unblacklist) {
                        NavigationLink("Unblacklist", destination: WhitelistView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                    if EagleFeatureProfile.includes(.jitEnabler) {
                        NavigationLink("JIT Enabler", destination: JitView())
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                }
                
                Section(header: HeaderLabel(text: "User Interface", icon: "eye")) {
                if EagleFeatureProfile.includes(.dirtyZero) {
                        NavigationLink("dirtyZero", destination: dirtyZeroView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.vfsready)
                    }
                if EagleFeatureProfile.includes(.showHiddenIcons) {
                        NavigationLink("Show Hidden Icons", destination: ShowHiddenIconsView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || (!mgr.sbxready && !mgr.vfsready))
                    }
                if EagleFeatureProfile.includes(.mobileGestalt) {
                        NavigationLink("MobileGestalt", destination: GestaltView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                if EagleFeatureProfile.includes(.fontOverwrite) {
                        NavigationLink("Font Overwrite", destination: FontPicker(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.vfsready)
                    }
                if EagleFeatureProfile.includes(.systemColorPatcher) {
                        NavigationLink("SystemColor Patcher", destination: SystemColor(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready || !mgr.vfsready)
                    }
                }
                
                Section(header: HeaderLabel(text: "System", icon: "gear")) {
                if EagleFeatureProfile.includes(.varClean) {
                        NavigationLink("VarClean", destination: VarCleanView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.sbxready)
                    }
                if EagleFeatureProfile.includes(.customOverwrite) {
                        NavigationLink("Custom Overwrite", destination: CustomView(access: .legacy(manager: mgr)))
                            .disabled(!mgr.dsready || !mgr.vfsready)
                    }
                if EagleFeatureProfile.includes(.otaUpdates) {
                        NavigationLink(
                            EagleLocalization.text(en: "OTA Updates", es: "Actualizaciones OTA"),
                            destination: OTAView(access: .selected(manager: mgr))
                        )
                        .disabled(!mgr.dsready)
                    }
                if EagleFeatureProfile.includes(.screenTime) {
                        NavigationLink(
                            EagleLocalization.text(en: "Screen Time", es: "Tiempo en Pantalla"),
                            destination: ScreenTimeView(access: .selected(manager: mgr))
                        )
                        .disabled(!mgr.dsready)
                    }
                }
                
                if EagleFeatureProfile.includes(.extraTools) {
                    NavigationLink("Extra Tools", destination: ToolsView(access: .legacy(manager: mgr)))
                        .disabled(!mgr.dsready)
                }
            }
            .navigationTitle("Tweaks")
            .toolbar {
                Button(action: {
                    mgr.showLogs = true
                }) {
                    Image(systemName: "terminal")
                }
                .accessibilityLabel(EagleLocalization.text(en: "Open logs", es: "Abrir logs"))
            }
            .sheet(isPresented: $mgr.showLogs) {
                LogsView(logger: globallogger)
            }
        }
    }
}
