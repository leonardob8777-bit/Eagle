import SwiftUI

/// Eagle no longer has Styles. Whoever still has one on, or changes of one to undo, takes it off here;
/// for everybody else there is nothing. It is the same restore that the Styles screen had.
struct EagleAppliedStyleSection: View {
    @ObservedObject private var styles = CompleteStyleManager.shared
    @ObservedObject private var access = EagleAccessManager.shared
    @State private var confirming = false
    let background: Color

    var body: some View {
        // After an Undo in Styles only the saved passcode is left, and it keeps Passcode from applying a theme.
        if styles.hasActiveStyle || styles.canUndo || styles.isWorking
            || EaglePasscodeStyleOriginalPresence.scan() == .present {
            Section {
                Button(role: .destructive) { confirming = true } label: {
                    HStack {
                        Text(EagleLocalization.text(en: "Restore saved appearance", es: "Restaurar apariencia guardada"))
                        Spacer(minLength: 8)
                        if styles.isWorking { ProgressView() }
                    }
                }
                .disabled(styles.isWorking || !access.sbxready)
                .confirmationDialog(
                    EagleLocalization.text(en: "Restore saved appearance?", es: "¿Restaurar la apariencia guardada?"),
                    isPresented: $confirming,
                    titleVisibility: .visible
                ) {
                    Button(EagleLocalization.text(en: "Restore changes", es: "Restaurar cambios"), role: .destructive) {
                        styles.restoreOriginals()
                    }
                    Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {}
                } message: {
                    explanation
                }
            } footer: {
                if access.sbxready {
                    explanation
                } else {
                    Text(EagleLocalization.text(
                        en: "Prepare access before restoring.", es: "Prepara el acceso antes de restaurar."
                    ))
                }
            }
            .listRowBackground(background)
        }
    }

    private var explanation: Text {
        Text(EagleLocalization.text(
            en: "Eagle will restore the passcode and card backups and remove the wallpapers added from Styles.",
            es: "Eagle restaurará los respaldos del código y la tarjeta, y retirará los fondos agregados desde Estilos."
        ))
    }
}

/// How the restore went. It goes on the list: the section is gone as soon as there is nothing left to restore.
/// In Settings, only what ends while it is open: Eagle System leaves its own results in the same place, and there
/// what ended with the screen closed is told on coming back to it.
struct EagleAppliedStyleNotice: ViewModifier {
    var tellsWhatIsPending = false
    @ObservedObject private var styles = CompleteStyleManager.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: styles.lastResult?.id) { _ in tell() }
            .onAppear { if tellsWhatIsPending { tell() } }
    }

    private func tell() {
        guard let result = styles.lastResult else { return }
        EagleNotifications.shared.show(
            title: result.title,
            message: result.message,
            kind: result.failed || result.hasFailedComponent ? .error : (result.allComponentsApplied ? .success : .information)
        )
        styles.lastResult = nil
    }
}
