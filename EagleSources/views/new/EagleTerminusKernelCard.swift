import SwiftUI

/// Terminus's isolated kernel check is deliberately separate from Eagle's
/// full Prepare card. Passing it does not enable SpringBoard or file features.
struct EagleTerminusKernelCard: View {
    @ObservedObject private var probe = EagleTerminusKernelProbe.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Terminus", systemImage: "cpu")
                .font(.headline)

            if let profile = probe.profile {
                Text("\(profile.machine) · \(profile.systemBuild)")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)

                if profile.supportsMappedKernelIO {
                    Text(EagleLocalization.text(
                        en: "This profile can attempt a kernel read/write check. Keep Eagle open until it finishes. Dock, Island, Aura and file changes still need separate validation.",
                        es: "Este perfil puede intentar una prueba de lectura y escritura del kernel. Mantén Eagle abierto hasta que termine. Dock, Island, Aura y los cambios de archivos aún requieren validación propia."
                    ))
                    .font(.subheadline)

                    if probe.running {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(EagleLocalization.text(
                                en: "Checking and closing the kernel session…",
                                es: "Comprobando y cerrando la sesión del kernel…"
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

                    if !probe.restartRequired {
                        Button(EagleLocalization.text(
                            en: "Check Terminus kernel access",
                            es: "Comprobar acceso al kernel con Terminus"
                        )) { probe.run() }
                        .buttonStyle(.borderedProminent)
                        .disabled(probe.running)
                    }
                } else {
                    Text(EagleLocalization.text(
                        en: "Terminus registers this build, but it does not provide arbitrary mapped kernel read and write. Eagle cannot run the kernel check here.",
                        es: "Terminus registra esta build, pero no ofrece lectura y escritura arbitrarias del kernel. Eagle no puede ejecutar aquí la comprobación."
                    ))
                    .font(.subheadline)
                }
            } else {
                Text(EagleLocalization.text(
                    en: "No Terminus profile matches this exact device and build.",
                    es: "Ningún perfil de Terminus coincide con este dispositivo y esta build exactos."
                ))
                .font(.subheadline)
            }

            if let failure = probe.failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if probe.restartRequired {
                Text(EagleLocalization.text(
                    en: "Fully close Eagle before another check. If session cleanup failed, reboot the device before retrying.",
                    es: "Cierra Eagle completamente antes de otra prueba. Si falló el cierre de la sesión, reinicia el dispositivo antes de reintentar."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
