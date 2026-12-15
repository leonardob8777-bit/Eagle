import SwiftUI

/// The Prepare report on Access, without a card: only the orange button, then Share once a report
/// exists. Same report and same actions as `EaglePrepareCrashReportCard`.
struct EaglePrepareReportButton: View {
    @ObservedObject private var diagnostics = EaglePrepareDiagnostics.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(EagleLocalization.text(
                en: "If Prepare fails or the iPhone restarts, create and share this report.",
                es: "Si Preparar falla o el iPhone se reinicia, crea y comparte este reporte."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if let url = diagnostics.reportURL {
                ShareLink(item: url) {
                    Label(
                        EagleLocalization.text(en: "Share Prepare Report", es: "Compartir reporte de preparación"),
                        systemImage: "square.and.arrow.up"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
                .disabled(diagnostics.isCreatingReport)

                createReportButton(EagleLocalization.text(
                    en: "Create New Prepare Report",
                    es: "Crear nuevo reporte de preparación"
                ))
                .buttonStyle(.bordered)
            } else {
                createReportButton(EagleLocalization.text(
                    en: "Create Prepare Report",
                    es: "Crear reporte de preparación"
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
