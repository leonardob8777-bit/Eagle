import Foundation
import Combine
import Darwin

/// Reserves the Passcode cache across snapshots, downloads, writes and rollback.
/// Callers acquire and release on the main actor before starting background work.
@MainActor
final class EaglePasscodeOperationGate {
    static let shared = EaglePasscodeOperationGate()

    private var activeToken: UUID?

    private init() {}

    var isBusy: Bool { activeToken != nil }

    func begin() -> UUID? {
        guard activeToken == nil else { return nil }
        let token = UUID()
        activeToken = token
        return token
    }

    func end(_ token: UUID) {
        guard activeToken == token else { return }
        activeToken = nil
    }

    static var busyMessage: String {
        EagleLocalization.text(
            en: "Another passcode change is in progress. Wait for it to finish and try again.",
            es: "Hay otro cambio del código en curso. Espera a que termine e inténtalo de nuevo."
        )
    }
}

final class EaglePasscodeThemeManager: ObservableObject {
    static let shared = EaglePasscodeThemeManager()

    @Published var isApplying = false
    @Published var progress: Double = 0
    @Published var message = ""

    private let fm = FileManager.default
    private let fileAccess: EaglePasscodeFileAccess
    private let backupLocations: EaglePasscodeBackupLocations
    private let defaults: UserDefaults
    private static let previouslyAppliedKey = "eagle.passcode.appliedOriginalPaths"

    init(
        fileAccess: EaglePasscodeFileAccess = .live,
        backupLocations: EaglePasscodeBackupLocations = .live,
        defaults: UserDefaults = .standard
    ) {
        self.fileAccess = fileAccess
        self.backupLocations = backupLocations
        self.defaults = defaults
    }

    private func previouslyAppliedPaths() -> Set<String>? {
        guard let saved = defaults.object(forKey: Self.previouslyAppliedKey) else { return [] }
        guard let paths = saved as? [String], paths.count <= 4096 else { return nil }
        return Set(paths)
    }

    private func markOriginalRequired(_ targetPath: String) -> Bool {
        guard var paths = previouslyAppliedPaths() else { return false }
        if paths.contains(targetPath) { return true }
        guard paths.count < 4096 else { return false }
        paths.insert(targetPath)
        defaults.set(paths.sorted(), forKey: Self.previouslyAppliedKey)
        return previouslyAppliedPaths()?.contains(targetPath) == true
    }

    func createDirectoriesIfNeeded() {
        try? fm.createDirectory(
            at: backupLocations.currentDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    func backupIfNeeded(targetPath: String) -> Bool {
        createDirectoriesIfNeeded()
        let backupURL = backupURLFor(targetPath: targetPath)

        if hasBackup(targetPath: targetPath) { return true }
        // After an earlier Apply, the current cache can contain themed bytes.
        // A missing backup must not be recreated from those bytes.
        guard previouslyAppliedPaths()?.contains(targetPath) == false else { return false }
        let original = fileAccess.read(targetPath, 8 * 1024 * 1024)
        guard let original, !original.isEmpty else { return false }
        do {
            try original.write(to: backupURL, options: .atomic)
        } catch {
            return false
        }
        return readCompleteBackup(at: backupURL) == original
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
        // Opening the backup itself with O_NOFOLLOW prevents an imported or
        // damaged symlink from redirecting an apply/restore to unrelated data.
        // O_NONBLOCK also keeps a substituted pipe from blocking this path.
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var initial = stat()
        guard Darwin.fstat(descriptor, &initial) == 0,
              initial.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              initial.st_nlink == 1,
              initial.st_size > 0, initial.st_size <= 8 * 1024 * 1024 else {
            return nil
        }

        var data = Data(count: Int(initial.st_size))
        let complete = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let start = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(descriptor, start.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if count == 0 { return false }
                offset += count
            }
            return true
        }
        guard complete else { return nil }

        var final = stat()
        guard Darwin.fstat(descriptor, &final) == 0,
              final.st_dev == initial.st_dev,
              final.st_ino == initial.st_ino,
              final.st_size == initial.st_size,
              final.st_mtimespec.tv_sec == initial.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == initial.st_mtimespec.tv_nsec else {
            return nil
        }
        var extra: UInt8 = 0
        let extraCount = Darwin.read(descriptor, &extra, 1)
        guard extraCount == 0 else { return nil }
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

        var currentTargets: [String] = []
        for case let file as String in enumerator {
            guard file.lowercased().hasSuffix(".png") else { continue }
            let fullPath = "\(basePath)/\(file)"
            if EaglePasscodeDigitFilename.digit(in: file) != nil {
                currentTargets.append(fullPath)
            }
        }

        // Compare Eagle and inherited Lara backups only for this exact cache
        // layout. A missing target with either original backup makes a
        // complete restore impossible and must be reported before changing
        // any other digit. Unrelated historical layouts remain untouched.
        let prefix = backupURLFor(targetPath: basePath + "/").lastPathComponent
        let targetNames = Set(currentTargets.map { backupURLFor(targetPath: $0).lastPathComponent })
        for directory in [backupLocations.currentDirectory, backupLocations.legacyDirectory]
            where fm.fileExists(atPath: directory.path) {
            let backupNames = try fm.contentsOfDirectory(atPath: directory.path)
            let missingTargets = backupNames.filter { name in
                name.hasPrefix(prefix) &&
                    name.lowercased().hasSuffix(".png") &&
                    EaglePasscodeDigitFilename.digit(in: name) != nil &&
                    !targetNames.contains(name)
            }
            guard missingTargets.isEmpty else {
                throw NSError(domain: "PasscodeTheme", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "An original digit backup has no matching file in the current passcode layout. No digits were changed.",
                        es: "Una copia original no tiene archivo correspondiente en el diseño actual del código. No se cambió ningún número."
                    )
                ])
            }
        }
        let allTargets = currentTargets.filter { hasBackup(targetPath: $0) }

        // A lost backup for an already changed digit cannot disappear from
        // Restore's work list and make the remaining digits look complete.
        let cachePrefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        guard let appliedPaths = previouslyAppliedPaths(),
              appliedPaths.filter({ $0.hasPrefix(cachePrefix) }).allSatisfy({
                  currentTargets.contains($0) && hasBackup(targetPath: $0)
              }) else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "An original digit backup is missing or unreadable. No digits were changed.",
                    es: "Falta una copia original o no se puede leer. No se cambió ningún número."
                )
            ])
        }

        guard !allTargets.isEmpty else {
            throw NSError(domain: "PasscodeTheme", code: 5, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "No original digit backups were found to restore.",
                    es: "No se encontraron copias de números originales para restaurar."
                )
            ])
        }
        // Reject known incomplete inputs before restoring any digit. The
        // per-file restore still rereads and verifies both sides because a
        // backup or target can change after this preflight.
        for path in allTargets {
            guard originalDataIfAvailable(targetPath: path) != nil else {
                throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "An original digit backup is missing or unreadable. No digits were changed.",
                        es: "Falta una copia original o no se puede leer. No se cambió ningún número."
                    )
                ])
            }
            guard let current = fileAccess.read(path, 8 * 1024 * 1024),
                  !current.isEmpty, current.count <= 8 * 1024 * 1024 else {
                throw NSError(domain: "PasscodeTheme", code: 9, userInfo: [
                    NSLocalizedDescriptionKey: EagleLocalization.text(
                        en: "A current digit could not be read. No digits were changed.",
                        es: "No se pudo leer un número actual. No se cambió ningún número."
                    )
                ])
            }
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
        guard backupIfNeeded(targetPath: targetPath) else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The original digit backup is missing or unreadable.",
                    es: "La copia del número original falta o no se puede leer."
                )
            ])
        }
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
        guard markOriginalRequired(targetPath) else {
            throw NSError(domain: "PasscodeTheme", code: 4, userInfo: [
                NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "The original digit backup is missing or unreadable.",
                    es: "La copia del número original falta o no se puede leer."
                )
            ])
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
