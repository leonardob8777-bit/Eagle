//
//  LogsView.swift
//
//  Created by lunginspector on 5/3/26.
//

import SwiftUI
import Combine

struct LogsView: View {
    @ObservedObject var logger: EagleDiagnosticLogger
    @Environment(\.dismiss) private var dismiss
    @AppStorage(EaglePreferenceKeys.disableLogDividers)
    private var combinesLogEntries = true
    @State private var searchText = ""
    @State private var copied = false
    @State private var exporting = false
    @State private var exportError = false
    @State private var shareExport: EagleLogShareExport?
    @State private var viewVisible = false
    
    var body: some View {
        let filteredLogs = EagleLogSearch.matches(in: logger.logs, query: searchText)

        NavigationStack {
            List {
                if let notice = logger.filePersistenceNotice {
                    Label {
                        Text(localizedPersistenceNotice(notice))
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.footnote)
                }
                if filteredLogs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: searchText.isEmpty ? "terminal" : "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(searchText.isEmpty
                            ? EagleLocalization.text(en: "No logs yet", es: "Todavía no hay logs")
                            : EagleLocalization.text(en: "No matching logs", es: "No hay logs coincidentes"))
                            .font(.headline)
                        if !searchText.isEmpty {
                            Text(EagleLocalization.text(
                                en: "Try another word or clear the search.",
                                es: "Prueba otra palabra o limpia la búsqueda."
                            ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .accessibilityElement(children: .combine)
                } else if combinesLogEntries {
                    let combined = filteredLogs.joined(separator: "\n")
                    Text(combined)
                        .font(.system(.footnote, design: .monospaced))
                        .lineSpacing(1)
                        .textSelection(.enabled)
                } else {
                    ForEach(Array(filteredLogs.enumerated()), id: \.offset) { _, log in
                        Text(log)
                            .font(.system(.footnote, design: .monospaced))
                            .lineSpacing(1)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(EagleLocalization.text(en: "Logs", es: "Registros"))
            .searchable(
                text: $searchText,
                prompt: EagleLocalization.text(en: "Search logs", es: "Buscar en los logs")
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(EagleLocalization.text(en: "Close", es: "Cerrar"))
                            .foregroundStyle(EagleVisualTheme.accent)
                    }
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle(isOn: $combinesLogEntries) {
                            Text(EagleLocalization.text(
                                en: "Hide log dividers",
                                es: "Ocultar separadores del registro"
                            ))
                        }
                        // A menu's own check mark, not Eagle's switch.
                        .toggleStyle(.automatic)
                    } label: {
                        Image(systemName: "text.alignleft")
                    }
                    .accessibilityLabel(EagleLocalization.text(
                        en: "Log display",
                        es: "Vista del registro"
                    ))

                    Button(action: prepareShare) {
                        Image(systemName: exporting ? "hourglass" : "square.and.arrow.up")
                    }
                    .disabled(exporting)
                    .accessibilityLabel(EagleLocalization.text(en: "Share log file", es: "Compartir archivo de logs"))

                    Button {
                        copy(filteredLogs.joined(separator: "\n\n"))
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(filteredLogs.isEmpty)
                    .accessibilityLabel(copied
                        ? EagleLocalization.text(en: "Copied", es: "Copiado")
                        : EagleLocalization.text(en: "Copy visible logs", es: "Copiar logs visibles"))
                    
                }
            }
            .onAppear {
                viewVisible = true
                logger.refreshFilePersistenceNotice()
            }
            .onChange(of: combinesLogEntries) { disabled in
                EaglePreferenceMigration.persistDisableLogDividers(disabled)
            }
            .onDisappear { viewVisible = false }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                logger.refreshFilePersistenceNotice()
            }
            .sheet(item: $shareExport) { export in
                EagleLogShareSheet(export: export)
            }
            .alert(
                EagleLocalization.text(en: "Log file unavailable", es: "Archivo de registros no disponible"),
                isPresented: $exportError
            ) {
                Button(EagleLocalization.text(en: "OK", es: "Aceptar"), role: .cancel) {}
            } message: {
                Text(EagleLocalization.text(
                    en: "Eagle could not safely copy the current log. You can still copy the visible messages.",
                    es: "Eagle no pudo copiar de forma segura el registro actual. Aún puedes copiar los mensajes visibles."
                ))
            }
        }
    }

    private func localizedPersistenceNotice(_ notice: String) -> String {
        let spanish: String
        switch notice {
        case "Another logger owns the diagnostic file":
            spanish = "Otra instancia controla el archivo de diagnóstico"
        case "Log file unavailable; diagnostics pending in memory":
            spanish = "El archivo de registro no está disponible; los diagnósticos están pendientes en memoria"
        case "Log file failed; diagnostics may be incomplete":
            spanish = "Falló el archivo de registro; los diagnósticos pueden estar incompletos"
        case "Log filename changed; diagnostics remain in the original file":
            spanish = "Cambió el nombre del registro; los diagnósticos permanecen en el archivo original"
        default:
            spanish = notice
        }
        return EagleLocalization.text(en: notice, es: spanish)
    }

    private func prepareShare() {
        guard !exporting else { return }
        exporting = true
        let logger = logger
        Task.detached(priority: .utility) {
            let result = Result { try logger.makeShareSnapshot() }
            await MainActor.run {
                exporting = false
                switch result {
                case .success(let url):
                    let export = EagleLogShareExport(url: url)
                    if viewVisible { shareExport = export }
                case .failure:
                    if viewVisible {
                        logger.refreshFilePersistenceNotice()
                        exportError = true
                    }
                }
            }
        }
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }
}

private final class EagleLogShareExport: Identifiable {
    let url: URL
    var id: URL { url }

    init(url: URL) { self.url = url }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

private struct EagleLogShareSheet: UIViewControllerRepresentable {
    let export: EagleLogShareExport

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [export.url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
