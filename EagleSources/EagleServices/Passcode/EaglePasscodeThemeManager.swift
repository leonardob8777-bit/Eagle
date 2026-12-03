import Foundation
import Combine

final class EaglePasscodeThemeManager: ObservableObject {
    static let shared = EaglePasscodeThemeManager()

    @Published var isApplying = false
    @Published var progress: Double = 0
    @Published var message = ""

    private let fm = FileManager.default
    private let fileAccess: EaglePasscodeFileAccess
    private let backupLocations: EaglePasscodeBackupLocations

    init(
        fileAccess: EaglePasscodeFileAccess = .live,
        backupLocations: EaglePasscodeBackupLocations = .live
    ) {
        self.fileAccess = fileAccess
        self.backupLocations = backupLocations
    }

    func createDirectoriesIfNeeded() {
        try? fm.createDirectory(
            at: backupLocations.currentDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    func backupIfNeeded(targetPath: String) {
        createDirectoriesIfNeeded()
        let backupURL = backupURLFor(targetPath: targetPath)

        guard !hasBackup(targetPath: targetPath) else { return }
        let original = fileAccess.read(targetPath, 8 * 1024 * 1024)
        guard let original, !original.isEmpty else { return }
        try? original.write(to: backupURL, options: .atomic)
    }

    func hasBackup(targetPath: String) -> Bool {
        fm.fileExists(atPath: backupURLFor(targetPath: targetPath).path) ||
            fm.fileExists(atPath: legacyBackupURLFor(targetPath: targetPath).path)
    }

    func originalDataIfAvailable(targetPath: String) -> Data? {
        if let current = readCompleteBackup(at: backupURLFor(targetPath: targetPath)) {
            return current
        }
        return readCompleteBackup(at: legacyBackupURLFor(targetPath: targetPath))
    }

    private func readCompleteBackup(at url: URL) -> Data? {
        guard let attributes = try? fm.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              size > 0, size <= 8 * 1024 * 1024,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count == Int(size) else { return nil }
        return data
    }

    func restoreBackup(targetPath: String) throws {
        guard let data = originalDataIfAvailable(targetPath: targetPath),
              !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The original digit backup is missing or unreadable.",
                    es: "La copia del número original falta o no se puede leer."
                )
            ])
        }
        guard let previous = fileAccess.read(targetPath, 8 * 1024 * 1024),
              !previous.isEmpty, previous.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The current digit could not be read before restoration.",
                    es: "No se pudo leer el número actual antes de restaurarlo."
                )
            ])
        }
        if previous == data { return }
        let overwrite = fileAccess.write(targetPath, data)
        let restored = fileAccess.read(targetPath, 8 * 1024 * 1024)
        guard overwrite.ok && restored == data else {
            var recovered = restored == previous
            if !recovered {
                let rollback = fileAccess.write(targetPath, previous)
                recovered = rollback.ok &&
                    fileAccess.read(targetPath, 8 * 1024 * 1024) == previous
            }
            throw NSError(domain: "PasscodeTheme", code: 7, userInfo: [
                NSLocalizedDescriptionKey: recovered
                    ? EagleLocalization.text(
                        en: "The original digit was not verified. The previous image is preserved.",
                        es: "No se verificó el número original. Se conserva la imagen anterior."
                    )
                    : EagleLocalization.text(
                        en: "The original digit and recovery could not be verified. Its backup is retained.",
                        es: "No se pudieron verificar el número original ni la recuperación. Se conserva su copia."
                    )
            ])
        }
    }

    func restoreAll(basePath: String, logmsg: ((String) -> Void)? = nil) throws {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: basePath) else {
            throw NSError(domain: "PasscodeTheme", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to enumerate cache"])
        }

        var allTargets: [String] = []
        for case let file as String in enumerator {
            guard file.lowercased().hasSuffix(".png") else { continue }
            let fullPath = "\(basePath)/\(file)"
            if EaglePasscodeDigitFilename.digit(in: file) != nil, hasBackup(targetPath: fullPath) {
                allTargets.append(fullPath)
            }
        }

        guard !allTargets.isEmpty else {
            throw NSError(domain: "PasscodeTheme", code: 5, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "No original digit backups were found to restore.",
                    es: "No se encontraron copias de números originales para restaurar."
                )
            ])
        }
        var failures: [String] = []
        for path in allTargets {
            do {
                try restoreBackup(targetPath: path)
                logmsg?("restored \(path)")
            } catch {
                failures.append(error.localizedDescription)
                logmsg?("failed to restore \(path): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            throw NSError(domain: "PasscodeTheme", code: 6, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "Could not restore \(failures.count) digit files. Original backups are retained.",
                    es: "No se pudieron restaurar \(failures.count) archivos de números. Se conservan las copias originales."
                ) + "\n" + failures.joined(separator: "\n")
            ])
        }
    }

    func applyImage(data: Data, to targetPath: String) throws {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw NSError(domain: "PasscodeTheme", code: 8, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The selected digit image is empty or exceeds 8 MB.",
                    es: "La imagen del número seleccionado está vacía o supera los 8 MB."
                )
            ])
        }
        backupIfNeeded(targetPath: targetPath)
        guard let original = originalDataIfAvailable(targetPath: targetPath),
              !original.isEmpty, original.count <= 8 * 1024 * 1024 else {
            throw NSError(
                domain: "PasscodeTheme",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The original digit could not be saved.",
                    es: "No se pudo guardar el número original."
                )]
            )
        }
        // Roll back to the current theme on failure, while keeping the original
        // digit backup available for an explicit Restore.
        func readCurrent() -> Data? {
            fileAccess.read(targetPath, 8 * 1024 * 1024)
        }
        guard let previous = readCurrent(), !previous.isEmpty else {
            throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The current digit could not be saved before applying the image.",
                    es: "No se pudo guardar el número actual antes de aplicar la imagen."
                )
            ])
        }
        let overwrite = fileAccess.write(targetPath, data)
        let applied = readCurrent()
        guard overwrite.ok, applied == data else {
            var recovered = applied == previous
            if !recovered {
                let rollback = fileAccess.write(targetPath, previous)
                recovered = rollback.ok && readCurrent() == previous
            }
            let detail = recovered
                ? EagleLocalization.text(
                    en: "The digit was not applied. The previous image is preserved.",
                    es: "El número no se aplicó. Se conserva la imagen anterior."
                )
                : EagleLocalization.text(
                    en: "The digit could not be applied or recovered. Its original backup is retained; use Restore to retry recovery.",
                    es: "No se pudo aplicar ni recuperar el número. Se conserva su copia original; usa Restaurar para reintentar la recuperación."
                )
            throw NSError(domain: "PasscodeTheme", code: 2, userInfo: [NSLocalizedDescriptionKey: detail])
        }
    }

    private func backupURLFor(targetPath: String) -> URL {
        backupLocations.currentURL(for: targetPath)
    }

    private func legacyBackupURLFor(targetPath: String) -> URL {
        backupLocations.legacyURL(for: targetPath)
    }
}
