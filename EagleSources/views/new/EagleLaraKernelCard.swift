import SwiftUI

/// Isolated kernel check card for the sealed lara (libkrw) engine. Shown next to
/// the Terminus card on iOS 27. Passing it does not enable any Eagle feature.
struct EagleLaraKernelCard: View {
    @ObservedObject private var probe = EagleLaraKernelProbe.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Lara (libkrw)", systemImage: "cpu")
                .font(.headline)

            Text("\(devicemachine()) · \(eagleSystemBuild() ?? "build unknown")")
                .font(.subheadline.monospaced())
                .foregroundStyle(.secondary)

            Text(EagleLocalization.text(
                en: "Isolated kernel read/write check using the lara engine. Keep Eagle open until it finishes. This does not enable Prepare, Dock, Island, Aura or file changes.",
                es: "Prueba aislada de lectura y escritura del kernel con el motor de lara. Mantén Eagle abierto hasta que termine. No habilita Preparar, Dock, Island, Aura ni los cambios de archivos."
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
            .disabled(probe.running)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
