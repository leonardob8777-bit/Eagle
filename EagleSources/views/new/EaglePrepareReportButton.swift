import SwiftUI

/// Creates the diagnostic report Leonardo needs to investigate a failed or restarted Prepare or Apply: one row
/// that says what it is for, with its button beside it. Report creation stays in EaglePrepareDiagnostics.
struct EaglePrepareReportButton: View {
    /// Among other rows it needs no card of its own.
    var inCard = false
    @ObservedObject private var diagnostics = EaglePrepareDiagnostics.shared
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if inCard {
            row
        } else {
            row
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(EagleVisualTheme.surfaceBorder(for: colorScheme), lineWidth: 1)
                }
                .eagleSurfaceShadow(cornerRadius: 22)
        }
    }

    private var row: some View {
        // Beside each other while there is room for both.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(EagleLocalization.text(en: "Diagnostic report", es: "Reporte de diagnóstico"))
                    .font(.body.weight(.medium))
                Text(EagleLocalization.text(
                    en: "If Prepare or Apply fails, or the device restarts.",
                    es: "Si Preparar o Aplicar falla, o el dispositivo se reinicia."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                if let error = diagnostics.reportError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if diagnostics.reportURL != nil {
                    Button(EagleLocalization.text(en: "Create another", es: "Crear otro")) { diagnostics.createReport() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .underline()
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .disabled(diagnostics.isCreatingReport)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .animation(.easeOut(duration: 0.2), value: diagnostics.reportURL)
    }

    @ViewBuilder private var action: some View {
        if let url = diagnostics.reportURL, !diagnostics.isCreatingReport {
            ShareLink(item: url) { label(EagleLocalization.text(en: "Share", es: "Compartir")) }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
        } else {
            Button { diagnostics.createReport() } label: { label(EagleLocalization.text(en: "Create", es: "Crear")) }
                .buttonStyle(EaglePressableStyle(kind: .swatch))
                .disabled(diagnostics.isCreatingReport)
                .accessibilityLabel(EagleLocalization.text(en: "Create Diagnostic Report", es: "Crear reporte de diagnóstico"))
        }
    }

    /// Black on white, or white on black, like Eagle's other main buttons.
    private func label(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(EagleVisualTheme.actionText)
            .opacity(diagnostics.isCreatingReport ? 0 : 1)
            .overlay {
                if diagnostics.isCreatingReport { EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .background(EagleVisualTheme.actionFill, in: Capsule())
            .contentShape(Capsule())
    }
}
