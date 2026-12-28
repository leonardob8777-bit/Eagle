import SwiftUI

struct OTAView: View {
    let access: EagleOTASettingsAccess
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("eagle.ota.lastVerifiedDisabled")
    private var lastVerifiedDisabled = false
    @AppStorage("eagle.ota.hasVerifiedConfiguration")
    private var hasVerifiedConfiguration = false

    @State private var configuration: EagleLaunchdConfigurationState = .checking
    @State private var isWorking = false
    @State private var actionTargetDisabled: Bool?
    @State private var lastResult: String?
    @State private var refreshGeneration = 0

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Text(EagleLocalization.text(en: "launchd configuration", es: "Configuración launchd"))
                    Spacer()
                    if configuration.isChecking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(configurationTitle)
                        .foregroundStyle(configurationColor)
                        .monospaced()
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)

                if case .unavailable(let lastVerifiedDisabled) = configuration {
                    Text(unavailableMessage(lastVerifiedDisabled: lastVerifiedDisabled))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                HeaderLabel(
                    text: EagleLocalization.text(en: "Status", es: "Estado"),
                    icon: "antenna.radiowaves.left.and.right"
                )
            } footer: {
                Text(EagleLocalization.text(
                    en: "This verifies the saved launchd configuration. A reboot is required before changes become effective.",
                    es: "Esto verifica la configuración guardada de launchd. Se requiere reiniciar para que los cambios sean efectivos."
                ))
            }

            Section {
                Button {
                    apply(disabled: true)
                } label: {
                    if isWorking && actionTargetDisabled == true {
                        progressLabel(EagleLocalization.text(en: "Disabling…", es: "Desactivando…"))
                    } else {
                        Text(EagleLocalization.text(en: "Disable OTA Updates", es: "Desactivar actualizaciones OTA"))
                    }
                }
                .disabled(
                    isWorking ||
                    configuration.isChecking ||
                    configuration.isConfiguredDisabled
                )

                Button {
                    apply(disabled: false)
                } label: {
                    if isWorking && actionTargetDisabled == false {
                        progressLabel(EagleLocalization.text(en: "Enabling…", es: "Activando…"))
                    } else {
                        Text(EagleLocalization.text(en: "Enable OTA Updates", es: "Activar actualizaciones OTA"))
                    }
                }
                .disabled(
                    isWorking ||
                    configuration.isChecking ||
                    configuration.isConfiguredEnabled
                )
            } header: {
                HeaderLabel(
                    text: EagleLocalization.text(en: "Actions", es: "Acciones"),
                    icon: "wrench.and.screwdriver"
                )
            } footer: {
                Text(access.usesLaraConfigurationFiles ? EagleLocalization.text(
                    en: "Lara saves and verifies only the four OTA launchd entries, with an original configuration backup. It does not stop running services. Reboot to apply the configuration.",
                    es: "Lara guarda y verifica sólo las cuatro entradas OTA de launchd, con una copia de la configuración original. No detiene servicios en ejecución. Reinicia para aplicar la configuración."
                ) : EagleLocalization.text(
                    en: "Changes launchd's disabled.plist through the existing system operation. Eagle verifies the resulting configuration afterward.",
                    es: "Modifica disabled.plist de launchd mediante la operación existente del sistema. Eagle verifica después la configuración resultante."
                ))
            }
        }
        .navigationTitle(EagleLocalization.text(en: "OTA Updates", es: "Actualizaciones OTA"))
        .onAppear(perform: refreshConfiguration)
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                refreshConfiguration()
            }
        }
        .eagleStatus($lastResult, title: "OTA")
    }

    private var configurationTitle: String {
        switch configuration {
        case .checking:
            return EagleLocalization.text(en: "Checking…", es: "Verificando…")
        case .configuredEnabled:
            return EagleLocalization.text(en: "Enabled", es: "Activada")
        case .configuredDisabled:
            return EagleLocalization.text(en: "Disabled", es: "Desactivada")
        case .partial(let disabled, let total):
            return EagleLocalization.text(
                en: "Partial \(disabled)/\(total)",
                es: "Parcial \(disabled)/\(total)"
            )
        case .unavailable:
            return EagleLocalization.text(en: "Not verified", es: "No verificada")
        }
    }

    private var configurationColor: Color {
        switch configuration {
        case .configuredEnabled: return .green
        case .configuredDisabled: return .red
        case .partial: return .orange
        case .checking, .unavailable: return .secondary
        }
    }

    private func progressLabel(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            ProgressView()
        }
    }

    private func unavailableMessage(lastVerifiedDisabled: Bool?) -> String {
        guard let lastVerifiedDisabled else {
            return EagleLocalization.text(
                en: "Could not verify the plist. No verified configuration is available yet.",
                es: "No se pudo verificar el plist. Todavía no hay una configuración verificada."
            )
        }
        return lastVerifiedDisabled
            ? EagleLocalization.text(
                en: "Could not verify the plist. Last verified configuration: disabled.",
                es: "No se pudo verificar el plist. Última configuración verificada: desactivada."
            )
            : EagleLocalization.text(
                en: "Could not verify the plist. Last verified configuration: enabled.",
                es: "No se pudo verificar el plist. Última configuración verificada: activada."
            )
    }

    private func refreshConfiguration() {
        guard !isWorking else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let cachedValue = hasVerifiedConfiguration ? lastVerifiedDisabled : nil
        let access = access
        configuration = .checking

        DispatchQueue.global(qos: .userInitiated).async {
            let readback = access.readConfiguration()
            DispatchQueue.main.async {
                guard generation == refreshGeneration else { return }
                if let readback {
                    configuration = readback
                    if readback.isConfiguredDisabled {
                        lastVerifiedDisabled = true
                        hasVerifiedConfiguration = true
                    } else if readback.isConfiguredEnabled {
                        lastVerifiedDisabled = false
                        hasVerifiedConfiguration = true
                    }
                } else {
                    configuration = .unavailable(lastKnownDisabled: cachedValue)
                }
            }
        }
    }

    private func apply(disabled: Bool) {
        refreshGeneration += 1
        isWorking = true
        actionTargetDisabled = disabled
        let access = access
        DispatchQueue.global(qos: .userInitiated).async {
            let succeeded = access.setDisabled(disabled)
            DispatchQueue.main.async {
                isWorking = false
                actionTargetDisabled = nil
                lastResult = succeeded
                    ? EagleLocalization.text(
                        en: "The request completed. Eagle is verifying the saved configuration. Reboot to apply it.",
                        es: "La solicitud terminó. Eagle está verificando la configuración guardada. Reinicia para aplicarla."
                    )
                    : EagleLocalization.text(
                        en: "The operation reported a failure. Eagle will still check for partial changes.",
                        es: "La operación informó un fallo. Eagle comprobará si hubo cambios parciales."
                    )
                refreshConfiguration()
            }
        }
    }
}
