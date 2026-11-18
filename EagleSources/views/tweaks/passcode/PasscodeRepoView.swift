import SwiftUI

struct PasscodeRepoView: View {
    @ObservedObject private var gallery = EaglePasscodeGalleryStore.shared

    var body: some View {
        List {
            Section {
                Label("Eagle Gallery", systemImage: "lock.square")
                if let error = gallery.loadError {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    Text(EagleLocalization.text(
                        en: "Passcode styles are published by Eagle.",
                        es: "Eagle publica los estilos del código."
                    ))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(EagleLocalization.text(en: "Passcode catalog", es: "Catálogo del código"))
        .refreshable { await gallery.loadThemes(forceRefresh: true) }
    }
}
