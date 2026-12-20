import SwiftUI

/// The Prepare report on Access, without a card: only the orange button, then Share once a report
/// exists. Same report and same actions as `EaglePrepareCrashReportCard`.
struct EaglePrepareReportButton: View {
    @ObservedObject private var diagnostics = EaglePrepareDiagnostics.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(
                en: "If Prepare or Apply fails, or the device restarts, create and share this report.",
                es: "Si Preparar o Aplicar falla, o el dispositivo se reinicia, crea y comparte este reporte."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if let url = diagnostics.reportURL {
                ShareLink(item: url) {
                    Label(
                        EagleLocalization.text(en: "Share Diagnostic Report", es: "Compartir reporte de diagnóstico"),
                        systemImage: "square.and.arrow.up"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
                .disabled(diagnostics.isCreatingReport)

                createReportButton(EagleLocalization.text(
                    en: "Create New Diagnostic Report",
                    es: "Crear nuevo reporte de diagnóstico"
                ))
                .buttonStyle(.bordered)
            } else {
                createReportButton(EagleLocalization.text(
                    en: "Create Diagnostic Report",
                    es: "Crear reporte de diagnóstico"
                ))
                .buttonStyle(.borderedProminent)
            }

            if let error = diagnostics.reportError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private func createReportButton(_ title: String) -> some View {
        Button {
            diagnostics.createReport()
        } label: {
            HStack {
                if diagnostics.isCreatingReport {
                    EagleRainbowSpinner(size: 18)
                }
                Text(title)
                    .frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
        .tint(.orange)
        .disabled(diagnostics.isCreatingReport)
    }
}
