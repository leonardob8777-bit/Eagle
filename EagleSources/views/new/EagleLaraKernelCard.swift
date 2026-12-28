import SwiftUI

/// Isolated kernel check card for the sealed lara (libkrw) engine. Shown next to
/// the Terminus card on iOS 27. Passing it does not enable any Eagle feature.
struct EagleLaraKernelCard: View {
    @ObservedObject private var probe = EagleLaraKernelProbe.shared
    @ObservedObject private var manager = EagleAccessManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Lara (libkrw)", systemImage: "cpu")
                .font(.headline)

            Text("\(devicemachine()) · \(eagleSystemBuild() ?? "build unknown")")
                .font(.subheadline.monospaced())
                .foregroundStyle(.secondary)

            Text(EagleLocalization.text(
                en: "Isolated check using the lara engine: kernel read/write, then the VFS (file) and sandbox primitives Prepare relies on. Keep Eagle open until it finishes. This does not enable Prepare, Dock, Island, Aura or file changes.",
                es: "Prueba aislada con el motor de lara: lectura/escritura del kernel y luego las primitivas de VFS (archivos) y sandbox en que se apoya Preparar. Mantén Eagle abierto hasta que termine. No habilita Preparar, Dock, Island, Aura ni los cambios de archivos."
            ))
            .font(.subheadline)

            if probe.running {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(EagleLocalization.text(
                        en: "Checking and closing the lara session…",
                        es: "Comprobando y cerrando la sesión de lara…"
                    ))
                }
                .font(.subheadline)
            } else if probe.verified {
                Label(EagleLocalization.text(
                    en: "Kernel read, write and restore verified. Session closed.",
                    es: "Lectura, escritura y restauración del kernel verificadas. Sesión cerrada."
                ), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.subheadline)
            }

            if probe.kernelBase != 0 {
                Text(String(format: "kernel base 0x%llx", probe.kernelBase))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if probe.verified, probe.prepareVerified {
                Label(EagleLocalization.text(
                    en: "VFS (read/write) and sandbox escape verified.",
                    es: "VFS (lectura/escritura) y escape de sandbox verificados."
                ), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.subheadline)
            }

            if let prepareFailure = probe.prepareFailure {
                Text(prepareFailure)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            if probe.remoteCallVerified {
                Label(EagleLocalization.text(
                    en: "RemoteCall verified: ran real Objective-C code inside SpringBoard (the target of the visual effects).",
                    es: "RemoteCall verificado: ejecutó código Objective-C real dentro de SpringBoard (el objetivo de los efectos visuales)."
                ), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.subheadline)
            }

            if let remoteCallFailure = probe.remoteCallFailure {
                Text(remoteCallFailure)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            if let failure = probe.failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Button(EagleLocalization.text(
                en: "Check kernel access with lara",
                es: "Comprobar acceso al kernel con lara"
            )) { probe.run() }
            .buttonStyle(.borderedProminent)
            .disabled(probe.running || manager.dsrunning || manager.dsready)

            Text(EagleLocalization.text(
                en: "RemoteCall is the capability Dock, Island, Aura and Live Icons need. This test enters SpringBoard and runs a harmless Objective-C call ([UIApplication sharedApplication]). It is the most delicate check: in the worst case the screen may restart (respring); it recovers on its own.",
                es: "RemoteCall es la capacidad que necesitan Dock, Island, Aura y Live Icons. Esta prueba entra a SpringBoard y hace una llamada Objective-C inofensiva ([UIApplication sharedApplication]). Es la comprobación más delicada: en el peor caso la pantalla puede reiniciarse (respring); se recupera sola."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)

            Button(EagleLocalization.text(
                en: "Test RemoteCall (experimental)",
                es: "Probar RemoteCall (experimental)"
            )) { probe.runRemoteCall() }
            .buttonStyle(.bordered)
            .disabled(probe.running || manager.dsrunning || manager.dsready)

            Divider().padding(.vertical, 2)

            Text(EagleLocalization.text(
                en: "Aura is the first visual effect over lara. Tap below, then watch the Dynamic Island at the very top of the screen — it should glow red for a few seconds.",
                es: "Aura es el primer efecto visual sobre lara. Toca abajo y mira la Dynamic Island, arriba del todo: debería brillar en rojo unos segundos."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)

            Button(EagleLocalization.text(
                en: "Test Aura on the Island (experimental)",
                es: "Probar Aura en la isla (experimental)"
            )) { probe.runAura() }
            .buttonStyle(.bordered)
            .disabled(probe.running || manager.dsrunning || manager.dsready)

            if probe.auraApplied {
                if probe.auraConfirmed == true {
                    Label(EagleLocalization.text(
                        en: "Aura draws on iOS 27. 🎉",
                        es: "El aura se dibuja en iOS 27. 🎉"
                    ), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline)
                } else if probe.auraConfirmed == false {
                    Label(EagleLocalization.text(
                        en: "It ran with no error, but nothing showed. The engine works on lara — the renderer still needs the iOS 27 SpringBoard layout.",
                        es: "Corrió sin error pero no se vio nada. El motor funciona sobre lara; al renderer le falta el layout de SpringBoard de iOS 27."
                    ), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
                } else {
                    Label(EagleLocalization.text(
                        en: "Did you see a red glow on the Dynamic Island?",
                        es: "¿Viste un brillo rojo en la Dynamic Island?"
                    ), systemImage: "eye")
                    .foregroundStyle(.blue)
                    .font(.subheadline)

                    HStack(spacing: 10) {
                        Button(EagleLocalization.text(en: "Yes, I saw it", es: "Sí, lo vi")) {
                            probe.confirmAura(true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)

                        Button(EagleLocalization.text(en: "No, nothing", es: "No, nada")) {
                            probe.confirmAura(false)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            if let auraFailure = probe.auraFailure {
                Label(auraFailure, systemImage: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
