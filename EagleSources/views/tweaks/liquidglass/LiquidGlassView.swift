//
//  LGView.swift
//  Eagle
//
//  Created by jurre111 on 24.04.26.
//

// Credits to leminlimez and Duy Tran for most of the code
// thank you lunginspector for the rewrite

import SwiftUI

let gpCurrentPath = "/var/Managed Preferences/mobile/.GlobalPreferences.plist"

struct LiquidGlassView: View {
    let access: EagleLiquidGlassAccess
    private let maximumPreferencesSize = 16 * 1024 * 1024
    private var documentStore: EagleLiquidGlassDocumentStore {
        EagleLiquidGlassDocumentStore(
            currentURL: URL(fileURLWithPath: gpCurrentPath),
            savedURL: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SavedGlobalPrefs.plist")
        )
    }
    
    @State private var gpCurrentDict: NSMutableDictionary = NSMutableDictionary()
    @State private var trueBool: Bool = true
    
    @State private var dumbassToggleThatMakesTheViewUpdate: Bool = false
    
    var body: some View {
        NavigationStack {
            List {
                Section(header: HeaderLabel(text: "Applying", icon: "checkmark")) {
                    Button("Apply Tweaks", action: { applyLiquidGlass() })
                    Button("Reset Tweaks", action: { restoreLiquidGlass() })
                }
                
                Section(header: HeaderLabel(text: "Preview", icon: "eye")) {
                    LiquidGlassPreview(lgDisabled: gpKeyBinding("com.apple.SwiftUI.DisableSolarium"), lgFallback: gpKeyBinding("SolariumForceFallback"))
                        .listRowInsets(EdgeInsets())
                }
                
                Section(header: HeaderLabel(text: "User Interface", icon: "iphone"), footer: Text("Solarium Fallback - This will give all liquid glass elements a gray background.\n\nDisable Liquid Glass - This will actually disable liquid glass, reverting back to the iOS 18 UI, with some major visual bugs (especially in the Control Center).")) {
                    Toggle("Enable Solarium Fallback", isOn: gpKeyBinding("SolariumForceFallback"))
                    Toggle("Disable Liquid Glass", isOn: gpKeyBinding("com.apple.SwiftUI.DisableSolarium"))
                }
                
                Section(header: HeaderLabel(text: "Liquid Glass", icon: "square.on.square.intersection.dashed")) {
                    Toggle("Disable Specular Motion", isOn: gpKeyBinding("SBDisableSpecularEverywhereUsingLSSAssertion"))
                    Toggle("Disable Outer Refraction", isOn: gpKeyBinding("SolariumDisableOuterRefraction"))
                    Toggle("Disable Solarium HDR", isOn: gpKeyBinding("SolariumAllowHDR", default: true, enable: false))
                }
                
                Section(header: HeaderLabel(text: "Visibility", icon: "loupe")) {
                    Toggle("Ignore Liquid Glass App Build Check", isOn: gpKeyBinding("com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck"))
                    Toggle("Disable Liquid Glass on LS Clock", isOn: gpKeyBinding("SBDisallowGlassTime"))
                    Toggle("Disable Liquid Glass on Dock", isOn: gpKeyBinding("SBDisableGlassDock"))
                }
            }
            .navigationTitle("Liquid Glass")
            .onAppear {
                loadGPData()
            }
        }
    }
    
    // MARK: file loading functions. root you said that making my comments uppercase sounds like i'm vibecoding so this will all be lowercase from now on.
    private func loadGPData() {
        do {
            gpCurrentDict = try documentStore.loadCurrentPreservingOriginal()
        } catch {
            Alertinator.shared.notice(title: "Failed to load Global Preferences data!", body: "Please restart the app and try again.", succeeded: false)
        }
    }
    
    // MARK: applying/reloading functions
    func applyLiquidGlass() {
        guard access.isReady else {
            Alertinator.shared.notice(title: "Failed to enable Liquid Glass Tweaks!", body: "Eagle access is not ready.", succeeded: false)
            return
        }
        do {
            _ = try documentStore.restorationDraft()
            guard let previous = access.readCompletePreferences(
                path: gpCurrentPath, maximumSize: maximumPreferencesSize
            ) else {
                throw EagleLocalization.text(
                    en: "The current preferences could not be read completely. No change was made.",
                    es: "No se pudieron leer completamente las preferencias actuales. No se realizó ningún cambio."
                )
            }
            let gpData = try verifyPlist(gpCurrentDict, targetPath: gpCurrentPath)
            guard gpData.count <= maximumPreferencesSize else {
                throw EagleLocalization.text(en: "The preferences file is too large.", es: "El archivo de preferencias es demasiado grande.")
            }
            let outcome = access.writeVerifiedPreferences(
                path: gpCurrentPath, previous: previous,
                desired: gpData, maximumSize: maximumPreferencesSize
            )
            switch outcome {
            case .applied, .alreadyDesired:
                Alertinator.shared.notice(title: "Successfully applied Liquid Glass Tweaks!", body: "Reboot your device to see any changes", succeeded: true)
            case .unchanged:
                throw EagleLocalization.text(en: "The preferences were not changed.", es: "Las preferencias no cambiaron.")
            case .recovered:
                throw EagleLocalization.text(en: "The write was not verified. Previous preferences were restored.", es: "No se verificó la escritura. Se restauraron las preferencias anteriores.")
            case .recoveryUnverified:
                throw EagleLocalization.text(en: "The write and recovery could not be verified. The original backup was kept.", es: "No se pudieron verificar la escritura ni la recuperación. Se conservó la copia original.")
            }
        } catch {
            Alertinator.shared.notice(title: "Failed to enable Liquid Glass Tweaks!", body: "\(error)", succeeded: false)
        }
    }
    
    func restoreLiquidGlass() {
        guard access.isReady else {
            Alertinator.shared.notice(title: "Failed to restore Liquid Glass!", body: "Eagle access is not ready.", succeeded: false)
            return
        }
        do {
            let restored = try documentStore.restorationDraft()
            guard let previous = access.readCompletePreferences(
                path: gpCurrentPath, maximumSize: maximumPreferencesSize
            ) else {
                throw EagleLocalization.text(
                    en: "The current preferences could not be read completely. No change was made.",
                    es: "No se pudieron leer completamente las preferencias actuales. No se realizó ningún cambio."
                )
            }
            let gpData = try verifyPlist(restored, targetPath: gpCurrentPath)
            guard gpData.count <= maximumPreferencesSize else {
                throw EagleLocalization.text(en: "The preferences file is too large.", es: "El archivo de preferencias es demasiado grande.")
            }
            let outcome = access.writeVerifiedPreferences(
                path: gpCurrentPath, previous: previous,
                desired: gpData, maximumSize: maximumPreferencesSize
            )
            switch outcome {
            case .applied, .alreadyDesired:
                gpCurrentDict = restored
                Alertinator.shared.notice(title: "Successfully restored Liquid Glass!", body: "Reboot your device to see any changes", succeeded: true)
            case .unchanged:
                throw EagleLocalization.text(en: "The original preferences were not restored.", es: "No se restauraron las preferencias originales.")
            case .recovered:
                throw EagleLocalization.text(en: "Restore was not verified. Previous preferences were recovered.", es: "No se verificó la restauración. Se recuperaron las preferencias anteriores.")
            case .recoveryUnverified:
                throw EagleLocalization.text(en: "Restore and recovery could not be verified. The original backup was kept.", es: "No se pudieron verificar la restauración ni la recuperación. Se conservó la copia original.")
            }
        } catch {
            Alertinator.shared.notice(title: "Failed to restore Liquid Glass!", body: "\(error)", succeeded: false)
        }
    }
    
    // MARK: bindings
    private func gpKeyBinding(_ key: String, default defaultValue: Bool = false, enable: Bool = true) -> Binding<Bool> {
        return Binding(get: {
            _ = dumbassToggleThatMakesTheViewUpdate
            return documentStore.isEnabled(in: gpCurrentDict, key: key, defaultValue: defaultValue, enableValue: enable)
        }, set: { enabled in
            dumbassToggleThatMakesTheViewUpdate.toggle()
            documentStore.setEnabled(enabled, in: gpCurrentDict, key: key, enableValue: enable)
        })
    }
}

#Preview {
    LiquidGlassView(access: .legacy(manager: EagleAccessManager.shared))
}
