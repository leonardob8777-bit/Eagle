import Darwin
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Local data transfer only. This view is shared by Eagle's first-launch
/// importer and the separate export-only bridge; it has no app-engine owners.
struct EagleDataTransferView: View {
    enum Mode { case welcome, export }

    let mode: Mode
    var onContinue: (() -> Void)? = nil

    @State private var busy = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var showFreshConfirmation = false
    @State private var imported = false
    @State private var message: String?
    @State private var failed = false
    @State private var exportLease: EagleMigrationExportLease?

    private var title: String {
        mode == .welcome ? text("Welcome to Eagle", "Bienvenido a Eagle")
            : text("Transfer Eagle data", "Trasladar datos de Eagle")
    }

    var body: some View {
        List {
            Section {
                Label(title, systemImage: "arrow.triangle.2.circlepath")
                    .font(.title2.bold())
                Text(mode == .welcome
                     ? text("Bring your saved Eagle data into this installation, or start with a new library.",
                            "Trae tus datos guardados de Eagle a esta instalación o comienza con una biblioteca nueva.")
                     : text("Save a transfer file before moving to Eagle's new installation.",
                            "Guarda un archivo de traslado antes de pasar a la nueva instalación de Eagle."))
                Text(text("Keep the previous Eagle installation and your transfer file until you have checked favorites, saved media and recovery copies in the new one.",
                          "Conserva la instalación anterior de Eagle y el archivo de traslado hasta comprobar los favoritos, los medios y las copias de restauración en la nueva."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                if mode == .welcome {
                    if imported {
                        Button(text("Continue to Eagle", "Continuar a Eagle")) {
                            guard !busy else { return }
                            busy = true
                            onContinue?()
                        }
                            .disabled(busy || onContinue == nil)
                            .accessibilityIdentifier("eagle-migration-continue")
                    } else {
                        Button { showImporter = true } label: {
                            Label(text("Import transfer file", "Importar archivo de traslado"),
                                  systemImage: "square.and.arrow.down")
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("eagle-migration-import")

                        Button(text("Start a new installation", "Comenzar una instalación nueva")) {
                            showFreshConfirmation = true
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("eagle-migration-fresh")
                    }
                } else {
                    Button(action: beginExport) {
                        Label(text("Export saved Eagle data", "Exportar los datos guardados de Eagle"),
                              systemImage: "square.and.arrow.up")
                    }
                    .disabled(busy || showExporter)
                    .accessibilityIdentifier("eagle-migration-export")
                }
            } footer: {
                Text(text("The transfer copies data stored inside Eagle. Files outside the app and access permissions do not move automatically. Store the transfer file somewhere private.",
                          "El traslado copia los datos guardados dentro de Eagle. Los archivos externos y los permisos de acceso no se transfieren automáticamente. Guarda el archivo de traslado en un lugar privado."))
            }

            if mode == .welcome {
                Section {
                    EagleCompatibilityList(text: text)
                        .padding(.vertical, 4)
                } header: {
                    Text(text("Eagle compatibility", "Compatibilidad de Eagle"))
                }
            }

            if busy {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(text("Checking and copying data…", "Comprobando y copiando los datos…"))
                    }
                    Text(text("Keep this screen open until the operation finishes.",
                              "Mantén esta pantalla abierta hasta que termine la operación."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let message {
                Section {
                    Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(failed ? Color.red : Color.primary)
                        .accessibilityIdentifier("eagle-migration-status")
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
        .confirmationDialog(
            text("Start without importing?", "¿Comenzar sin importar?"),
            isPresented: $showFreshConfirmation, titleVisibility: .visible
        ) {
            Button(text("Start new", "Comenzar nueva")) { beginFreshInstallation() }
        } message: {
            Text(text("This creates a fresh installation here. It does not remove data from the previous Eagle app. Keep that app if you still need its saved data or original recovery copies.",
                      "Esto inicia una instalación nueva aquí. No elimina los datos de la app Eagle anterior. Consérvala si todavía necesitas sus datos o las copias originales de restauración."))
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                beginImport(url)
            case .failure(let error):
                report(error)
            }
        }
        .sheet(isPresented: $showExporter, onDismiss: finishExportPresentation) {
            if let exportLease {
                EagleMigrationExportPicker(url: exportLease.url) { saved in
                    message = saved
                        ? text("Transfer file saved. Keep the previous Eagle app until the import has been checked.",
                               "Archivo de traslado guardado. Conserva la app Eagle anterior hasta comprobar la importación.")
                        : text("Export was cancelled. Your Eagle data is unchanged.",
                               "Se canceló la exportación. Tus datos de Eagle no cambiaron.")
                    failed = false
                    showExporter = false
                }
            }
        }
        .onDisappear {
            if !busy && !showExporter { finishExportPresentation() }
        }
    }

    private func text(_ english: String, _ spanish: String) -> String {
        let defaults = UserDefaults.standard
        let selected = defaults.string(forKey: "eagle.interfaceLanguage")
            ?? defaults.string(forKey: "lara.interfaceLanguage")
            ?? Locale.preferredLanguages.first ?? "en"
        return selected.hasPrefix("es") ? spanish : english
    }

    private func beginExport() {
        guard !busy else { return }
        busy = true
        message = nil
        failed = false
        let service = EagleIdentityMigrationService()
        Task { @MainActor in
            do {
                let lease = try await Task.detached(priority: .userInitiated) {
                    try EagleMigrationExportLease.prepare(using: service)
                }.value
                exportLease = lease
                busy = false
                showExporter = true
            } catch {
                busy = false
                report(error)
            }
        }
    }

    private func beginImport(_ url: URL) {
        guard !busy else { return }
        busy = true
        message = nil
        failed = false
        let service = EagleIdentityMigrationService()
        Task { @MainActor in
            // The permission belongs to the entire asynchronous import, not
            // merely to the fileImporter callback that starts it.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try service.importPackage(from: url)
                }.value
                imported = true
                busy = false
                message = text("Import checked", "Importación comprobada") + ": " +
                    "\(summary.fileCount) " + text("files", "archivos") + " · " +
                    ByteCountFormatter.string(fromByteCount: summary.byteCount, countStyle: .file) + ". " +
                    text("Keep the previous installation until you check your data in Eagle.",
                         "Conserva la instalación anterior hasta comprobar tus datos en Eagle.")
            } catch {
                busy = false
                report(error)
            }
        }
    }

    private func beginFreshInstallation() {
        guard !busy else { return }
        busy = true
        let service = EagleIdentityMigrationService()
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try service.completeFreshInstall()
                }.value
                busy = false
                onContinue?()
            } catch {
                busy = false
                report(error)
            }
        }
    }

    private func report(_ error: Error) {
        failed = true
        message = text("Transfer could not be completed. ", "No se pudo completar el traslado. ") +
            error.localizedDescription
    }

    private func finishExportPresentation() {
        exportLease?.cleanup()
        exportLease = nil
    }
}

/// The iOS versions where Eagle can Prepare, for people to read. It decides nothing: the app's own
/// checks (`eagleSupportAssessment` and the iOS 27 routes) do. Update it when those ranges change.
/// Shown on the first-launch window and in Updates.
struct EagleCompatibilityList: View {
    let text: (_ english: String, _ spanish: String) -> String

    private struct Entry: Identifiable {
        let range: String
        let detail: String?
        var id: String { range }
    }

    var body: some View {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        VStack(alignment: .leading, spacing: 20) {
            Text(text("Your iOS version", "Tu versión de iOS") +
                 ": \(version.majorVersion).\(version.minorVersion)" +
                 (version.patchVersion > 0 ? ".\(version.patchVersion)" : ""))
                .font(.subheadline.weight(.semibold))
            group(text("Compatible", "Compatible"), .green, [
                Entry(range: "iOS 17.0 – 18.7.1", detail: nil),
                Entry(range: "iOS 26.0 – 26.0.1", detail: text(
                    "Except the iPhone 17 family, iPhone Air and iPad Pro (M5).",
                    "Excepto la familia iPhone 17, iPhone Air y iPad Pro (M5)."))
            ])
            group(text("Compatible, experimental", "Compatible, experimental"), .orange, [
                Entry(range: text("iOS 16 (all versions)", "iOS 16 (todas las versiones)"), detail: nil),
                Entry(range: "iOS 27.0 – 27.0.1", detail: text(
                    "On 27.0.1, not yet on iPhone SE (2nd generation), iPhone 15 Pro Max or iPhone 18 Pro.",
                    "En 27.0.1, todavía no en iPhone SE (2.ª generación), iPhone 15 Pro Max ni iPhone 18 Pro.")),
                Entry(range: "iOS 27.1", detail: text(
                    "iPhone Duo only, depending on the exact build.",
                    "Solo iPhone Duo, según la compilación exacta.")),
                Entry(range: "iOS 27.2 – 27.2.1", detail: text(
                    "On 27.2.1, not yet on iPhone 11, iPhone 11 Pro, iPhone SE (2nd generation) or iPad mini (A17 Pro).",
                    "En 27.2.1, todavía no en iPhone 11, iPhone 11 Pro, iPhone SE (2.ª generación) ni iPad mini (A17 Pro)."))
            ])
            group(text("Not compatible", "No compatible"), .red, [
                Entry(range: text("iOS 15 and earlier", "iOS 15 y anteriores"), detail: nil),
                Entry(range: text("iOS 18.7.2 and later iOS 18", "iOS 18.7.2 y posteriores de iOS 18"), detail: nil),
                Entry(range: text("iOS 26.0.2 and later iOS 26", "iOS 26.0.2 y posteriores de iOS 26"), detail: nil),
                Entry(range: text("iOS 27.3 and later", "iOS 27.3 y posteriores"), detail: text(
                    "Not ready for most models yet.",
                    "Todavía no está listo para la mayoría de los modelos."))
            ])
            Text(text(
                "Experimental means it can fail or restart the device. Restarts have been reported on iPhone 18 Pro Max. On iOS 27, Eagle needs internet the first time to check your exact model.",
                "Experimental significa que puede fallar o reiniciar el dispositivo. Se han reportado reinicios en iPhone 18 Pro Max. En iOS 27, Eagle necesita internet la primera vez para comprobar tu modelo exacto."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func group(_ title: String, _ color: Color, _ entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(color)
                .accessibilityAddTraits(.isHeader)
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.range)
                            .font(.subheadline.weight(.medium))
                        if let detail = entry.detail {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Keeps the package on disk while Files copies it. Cleanup owns one regular
/// file and an empty directory; it never recursively removes a substituted path.
nonisolated private final class EagleMigrationExportLease: @unchecked Sendable {
    let url: URL
    private let directory: URL
    private let directoryDevice: dev_t
    private let directoryInode: ino_t
    private let fileIdentity: EagleOwnedFileIdentity
    private let lock = NSLock()
    private var cleaned = false

    private init(url: URL, directory: URL, metadata: stat, fileIdentity: EagleOwnedFileIdentity) {
        self.url = url
        self.directory = directory
        directoryDevice = metadata.st_dev
        directoryInode = metadata.st_ino
        self.fileIdentity = fileIdentity
    }

    static func prepare(using service: EagleIdentityMigrationService) throws -> EagleMigrationExportLease {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "EagleTransfer-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        var metadata = stat()
        guard lstat(directory.path, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = directory.appendingPathComponent("Eagle-Transfer.eaglemigration")
        do {
            _ = try service.exportPackage(to: url)
            guard let fileIdentity = EagleOwnedFileIdentity(regularFileAt: url) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return EagleMigrationExportLease(url: url, directory: directory,
                                             metadata: metadata, fileIdentity: fileIdentity)
        } catch {
            // The service owns any in-progress package. Only retire our empty
            // directory on failure; do not adopt and delete an unknown file.
            var current = stat()
            if lstat(directory.path, &current) == 0,
               current.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
               current.st_dev == metadata.st_dev, current.st_ino == metadata.st_ino {
                _ = rmdir(directory.path)
            }
            throw error
        }
    }

    func cleanup() {
        lock.lock()
        defer { lock.unlock() }
        guard !cleaned else { return }
        cleaned = true
        var metadata = stat()
        guard lstat(directory.path, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              metadata.st_dev == directoryDevice, metadata.st_ino == directoryInode else { return }
        fileIdentity.removeIfOwned(at: url)
        _ = rmdir(directory.path)
    }

    deinit { cleanup() }
}

private struct EagleMigrationExportPicker: UIViewControllerRepresentable {
    let url: URL
    let completed: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) { }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let completed: (Bool) -> Void
        private var finished = false
        init(completed: @escaping (Bool) -> Void) { self.completed = completed }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(!urls.isEmpty)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(false) }
        private func finish(_ saved: Bool) {
            guard !finished else { return }
            finished = true
            completed(saved)
        }
    }
}
