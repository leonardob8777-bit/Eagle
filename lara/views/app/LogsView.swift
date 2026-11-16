//
//  LogsView.swift
//  lara
//
//  Created by lunginspector on 5/3/26.
//

import SwiftUI

struct LogsView: View {
    @ObservedObject var logger: EagleDiagnosticLogger
    @Environment(\.dismiss) private var dismiss
    @AppStorage(EaglePreferenceKeys.disableLogDividers)
    private var combinesLogEntries = true
    @State private var searchText = ""
    @State private var copied = false
    
    let logsURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("lara.log")
    }()

    var body: some View {
        let filteredLogs = EagleLogSearch.matches(in: logger.logs, query: searchText)

        NavigationStack {
            List {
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
                    ShareLink(item: logsURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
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
