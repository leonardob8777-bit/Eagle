import SwiftUI

/// Terminus's isolated kernel check is deliberately separate from Eagle's
/// full Prepare card. Passing it does not enable SpringBoard or file features.
struct EagleTerminusKernelCard: View {
    @ObservedObject private var probe = EagleTerminusKernelProbe.shared
    @ObservedObject private var remoteProbe = EagleTerminusLegacyRemoteProbe.shared
    @State private var kernelcacheShareURL: URL?
    @State private var kernelcacheExporting = false
    @State private var kernelcacheExportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Terminus", systemImage: "cpu")
                .font(.headline)

            if let profile = probe.profile {
                Text("\(profile.machine) · \(profile.systemBuild)")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)

                Label(EagleLocalization.text(
                    en: "\(profile.readiness.title) · Eagle effects remain unavailable",
                    es: "\(profile.readiness.title) · los efectos de Eagle siguen sin estar disponibles"
                ), systemImage: profile.eagleEffectsAvailable ? "checkmark.circle" : "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if EagleTerminusPR15Assessment.matches(
                    machine: profile.machine, systemBuild: profile.systemBuild
                ) {
                    Text(EagleLocalization.text(
                        en: EagleTerminusPR15Assessment.summary,
                        es: "La ruta de acceso al kernel del PR #15 de Terminus (iPhone16,2 / 24A446) está integrada para diagnósticos KRW aislados; la ruta Duo RemoteCall retiene el manejador de excepciones (reboot_required=1), por lo que Preparar y los efectos de Eagle siguen sin estar disponibles."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                }

                if profile.supportsMappedKernelIO {
                    Text(EagleLocalization.text(
                        en: "This profile can attempt a kernel read/write check. Keep Eagle open until it finishes. This check does not enable Prepare, Dock, Island, Aura or file changes.",
                        es: "Este perfil puede intentar una prueba de lectura y escritura del kernel. Mantén Eagle abierto hasta que termine. Esta prueba no habilita Preparar, Dock, Island, Aura ni los cambios de archivos."
                    ))
                    .font(.subheadline)
                } else {
                    Text(EagleLocalization.text(
                        en: "Terminus registers this build with a persistent lifecycle only. Check its runtime capabilities and include the result in a report. This does not verify mapped kernel access or enable Eagle effects.",
                        es: "Terminus registra esta build solo con un ciclo de vida persistente. Comprueba sus capacidades reales e incluye el resultado en un reporte. Esto no verifica acceso mapeado al kernel ni activa efectos de Eagle."
                    ))
                    .font(.subheadline)
                }

                if probe.running {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(EagleLocalization.text(
                            en: "Checking and closing the Terminus session…",
                            es: "Comprobando y cerrando la sesión de Terminus…"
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

                if let report = probe.capabilityReport {
                    Text(report)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if !probe.restartRequired {
                    Button(EagleLocalization.text(
                        en: profile.supportsMappedKernelIO
                            ? "Check Terminus kernel access" : "Check Terminus capabilities",
                        es: profile.supportsMappedKernelIO
                            ? "Comprobar acceso al kernel con Terminus" : "Comprobar capacidades de Terminus"
                    )) { probe.run() }
                    .buttonStyle(.borderedProminent)
                    .disabled(probe.running || remoteProbe.running || remoteProbe.restartRequired)
                }

                if profile == .iPhone12_8_24B156 {
                    Divider()
                    Label(EagleLocalization.text(
                        en: "SpringBoard transport test",
                        es: "Prueba de conexión con SpringBoard"
                    ), systemImage: "rectangle.connected.to.line.below")
                        .font(.subheadline.weight(.semibold))
                    Text(EagleLocalization.text(
                        en: "Checks a remote call, zero result, memory readback and cleanup on this exact Terminus demo route. A failed native session may restart SpringBoard; save your work first. No Dock, Island or Aura change is applied.",
                        es: "Comprueba una llamada remota, un resultado cero, lectura de memoria y cierre en esta ruta exacta de Terminus. Si falla la sesión nativa, SpringBoard puede reiniciarse; guarda tu trabajo antes. No aplica cambios de Dock, Isla ni Aura."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if remoteProbe.running {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(EagleLocalization.text(
                                en: "Checking and restoring SpringBoard…",
                                es: "Comprobando y restaurando SpringBoard…"
                            ))
                        }
                        .font(.subheadline)
                    } else if remoteProbe.verified {
                        Label(EagleLocalization.text(
                            en: "Remote transport verified; sessions closed.",
                            es: "Conexión remota verificada; sesiones cerradas."
                        ), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline)
                    }
                    if let summary = remoteProbe.resultSummary {
                        Text(summary)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let failure = remoteProbe.failure {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    if remoteProbe.restartRequired {
                        Text(EagleLocalization.text(
                            en: "If native cleanup was uncertain, reboot before another Terminus test and share a diagnostic report.",
                            es: "Si el cierre nativo fue incierto, reinicia antes de otra prueba de Terminus y comparte un reporte de diagnóstico."
                        ))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Button(EagleLocalization.text(
                            en: "Check SpringBoard transport",
                            es: "Comprobar conexión con SpringBoard"
                        )) { remoteProbe.run() }
                            .buttonStyle(.bordered)
                            .disabled(remoteProbe.running || probe.running || probe.restartRequired)
                    }
                }

                if !probe.running && !remoteProbe.running,
                   EagleTerminusKernelcacheExport.hasCachedImage(for: profile) {
                    if let kernelcacheShareURL {
                        ShareLink(item: kernelcacheShareURL) {
                            Label(EagleLocalization.text(
                                en: "Share cached kernelcache",
                                es: "Compartir kernelcache guardado"
                            ), systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button {
                            prepareKernelcacheShare(for: profile)
                        } label: {
                            if kernelcacheExporting {
                                ProgressView()
                            } else {
                                Label(EagleLocalization.text(
                                    en: "Prepare cached kernelcache to share",
                                    es: "Preparar kernelcache guardado para compartir"
                                ), systemImage: "doc.on.doc")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(kernelcacheExporting)
                    }
                    Text(EagleLocalization.text(
                        en: "Only the exact-build image already saved by Terminus is copied when requested. Sharing it helps analyze compatibility; it does not enable Prepare or effects.",
                        es: "Solo se copia, cuando lo pides, la imagen de esta build que Terminus ya guardó. Compartirla ayuda a analizar la compatibilidad; no habilita Preparar ni los efectos."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let kernelcacheExportError {
                    Text(kernelcacheExportError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } else {
                Text("\(devicemachine()) · \(eagleSystemBuild() ?? "build unknown")")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                Text(EagleLocalization.text(
                    en: "This device and build are not in Terminus's exact profile table. You can ask its native engine for a diagnostic result and share the report. A rejection does not enable Prepare or effects.",
                    es: "Este dispositivo y esta build no figuran en la tabla de perfiles exactos de Terminus. Puedes pedir un resultado de diagnóstico al motor nativo y compartir el reporte. Un rechazo no habilita Preparar ni los efectos."
                ))
                .font(.subheadline)
                if probe.running {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(EagleLocalization.text(
                            en: "Checking and closing the Terminus session…",
                            es: "Comprobando y cerrando la sesión de Terminus…"
                        ))
                    }
                    .font(.subheadline)
                }
                if let report = probe.capabilityReport {
                    Text(report)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !probe.restartRequired {
                    Button(EagleLocalization.text(
                        en: "Run Terminus diagnostic",
                        es: "Ejecutar diagnóstico de Terminus"
                    )) { probe.run() }
                        .buttonStyle(.borderedProminent)
                        .disabled(probe.running || remoteProbe.running || remoteProbe.restartRequired)
                }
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

    private func prepareKernelcacheShare(for profile: EagleTerminusProfile) {
        guard !kernelcacheExporting else { return }
        kernelcacheExporting = true
        kernelcacheExportError = nil
        Task { @MainActor in
            do {
                let url = try await Task.detached(priority: .utility) {
                    try EagleTerminusKernelcacheExport.makeShareCopy(for: profile)
                }.value
                kernelcacheShareURL = url
            } catch {
                globallogger.log("(terminus) cached kernelcache export failed: \(error)")
                kernelcacheExportError = EagleLocalization.text(
                    en: "The cached kernelcache could not be copied for sharing.",
                    es: "No se pudo copiar el kernelcache guardado para compartir."
                )
            }
            kernelcacheExporting = false
        }
    }
}
