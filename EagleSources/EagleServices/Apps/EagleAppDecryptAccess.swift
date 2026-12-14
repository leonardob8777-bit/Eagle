import Combine
import Foundation

/// Ensures the foreground notification and the launch timer resume one attempt once.
struct EagleDecryptResumeGate {
    private(set) var attempt: UUID?

    mutating func begin() -> UUID {
        let value = UUID()
        attempt = value
        return value
    }

    mutating func consume(expected: UUID? = nil) -> Bool {
        guard let active = attempt, expected == nil || expected == active else { return false }
        attempt = nil
        return true
    }
}

/// Owns only Eagle's temporary export names. Finished IPA files are never candidates.
nonisolated enum EagleDecryptTemporaryExport {
    static let sessionID = UUID()

    struct Locations {
        let exportDirectory: URL
        let stagingDirectory: URL
        let workDirectory: URL
        let stagedIPA: URL
    }

    static func locations(documentsDirectory: URL, applicationSupportDirectory: URL) -> Locations {
        let stagingDirectory = applicationSupportDirectory.appendingPathComponent(
            "EagleDecryptStaging", isDirectory: true
        )
        return locations(documentsDirectory: documentsDirectory, stagingDirectory: stagingDirectory)
    }

    private static func locations(documentsDirectory: URL, stagingDirectory: URL) -> Locations {
        let exportDirectory = documentsDirectory.appendingPathComponent("Decrypted", isDirectory: true)
        return Locations(
            exportDirectory: exportDirectory,
            stagingDirectory: stagingDirectory,
            workDirectory: workDirectory(in: stagingDirectory),
            stagedIPA: stagedIPA(in: stagingDirectory)
        )
    }

    /// Prefer persistent private storage; a host that cannot set the backup
    /// exclusion may still export through the app's private temporary directory.
    static func prepareLocations(
        documentsDirectory: URL,
        applicationSupportDirectory: URL?,
        temporaryDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> Locations {
        if let applicationSupportDirectory {
            let primary = locations(
                documentsDirectory: documentsDirectory,
                applicationSupportDirectory: applicationSupportDirectory
            )
            do {
                try prepareStagingDirectory(
                    primary.stagingDirectory,
                    outside: documentsDirectory,
                    fileManager: fileManager
                )
                return primary
            } catch {
                // The primary root was not used for an export, so leave it untouched.
            }
        }

        let fallback = locations(
            documentsDirectory: documentsDirectory,
            stagingDirectory: temporaryDirectory.appendingPathComponent(
                "EagleDecryptStaging", isDirectory: true
            )
        )
        try prepareStagingDirectory(
            fallback.stagingDirectory,
            outside: documentsDirectory,
            excludeFromBackup: false,
            fileManager: fileManager
        )
        return fallback
    }

    /// App Support is outside the Documents tree exposed through File Sharing.
    /// Reject an existing symlink at the staging root before making a copy.
    static func prepareStagingDirectory(
        _ directory: URL,
        outside documentsDirectory: URL? = nil,
        excludeFromBackup: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(directory.path, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if let documentsDirectory {
            guard let stagingPath = resolvedPath(directory),
                  let documentsPath = resolvedPath(documentsDirectory),
                  stagingPath != documentsPath,
                  !stagingPath.hasPrefix(documentsPath + "/") else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        if excludeFromBackup {
            var directory = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            guard try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
                .isExcludedFromBackup == true else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
    }

    private static func resolvedPath(_ directory: URL) -> String? {
        directory.path.withCString { path in
            guard let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    static func workDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent(
            ".tmp_\(sessionID.uuidString)-\(UUID().uuidString)", isDirectory: true
        )
    }

    static func stagedIPA(in directory: URL) -> URL {
        directory.appendingPathComponent(
            ".export_\(sessionID.uuidString)-\(UUID().uuidString).ipa"
        )
    }

    @discardableResult
    static func pruneOrphans(
        in directory: URL,
        currentSession: UUID = sessionID,
        fileManager: FileManager = .default
    ) -> Int {
        var rootInfo = stat()
        guard lstat(directory.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              let entries = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
              ) else { return 0 }
        var removed = 0
        for entry in entries {
            let name = entry.lastPathComponent
            let identifier: String
            let expectedType: mode_t
            if name.hasPrefix(".tmp_") {
                identifier = String(name.dropFirst(".tmp_".count))
                expectedType = mode_t(S_IFDIR)
            } else if name.hasPrefix(".export_"), name.hasSuffix(".ipa") {
                identifier = String(name.dropFirst(".export_".count).dropLast(".ipa".count))
                expectedType = mode_t(S_IFREG)
            } else { continue }
            guard isPreviousAttempt(identifier, currentSession: currentSession) else { continue }
            var entryInfo = stat()
            guard lstat(entry.path, &entryInfo) == 0,
                  (entryInfo.st_mode & mode_t(S_IFMT)) == expectedType else { continue }
            do {
                try fileManager.removeItem(at: entry)
                removed += 1
            } catch { continue }
        }
        return removed
    }

    private static func isPreviousAttempt(_ identifier: String, currentSession: UUID) -> Bool {
        // Pre-session builds wrote .tmp_<UUID> and .export_<UUID>.ipa.
        if UUID(uuidString: identifier) != nil { return true }
        let parts = identifier.split(separator: "-")
        guard parts.count == 10,
              let session = UUID(uuidString: parts.prefix(5).joined(separator: "-")),
              UUID(uuidString: parts.suffix(5).joined(separator: "-")) != nil else { return false }
        return session != currentSession
    }
}

/// Copies the entire source bundle before any binary is modified or archived.
enum EagleDecryptBundleStaging {
    private enum StagingError: LocalizedError {
        case unsupportedEntry

        var errorDescription: String? {
            "The app bundle contains a link or special file that cannot be exported safely."
        }
    }

    static func copyBundle(from source: URL, to destination: URL,
                           fileManager: FileManager = .default) throws {
        var rootInfo = stat()
        guard lstat(source.path, &rootInfo) == 0,
              (rootInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw StagingError.unsupportedEntry
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        guard let sourcePath = source.path.withCString({ path -> String? in
            guard let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }) else { throw CocoaError(.fileReadUnknown) }
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: source, includingPropertiesForKeys: nil,
            errorHandler: { _, error in enumerationError = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        for case let item as URL in enumerator {
            guard item.path.hasPrefix(sourcePath + "/") else { throw CocoaError(.fileReadUnknown) }
            let relative = String(item.path.dropFirst(sourcePath.count + 1))
            let target = destination.appendingPathComponent(relative)
            var info = stat()
            guard lstat(item.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
                try fileManager.copyItem(at: item, to: target)
            } else {
                throw StagingError.unsupportedEntry
            }
        }
        if let enumerationError { throw enumerationError }
    }
}

/// Current preparation state and native app-decrypt operations used by the view.
final class EagleAppDecryptAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let engineReady: () -> Bool
    private let log: (String) -> Void
    private let installLogCallback: () -> Void
    private let processID: (String) -> pid_t
    private let encryptionStatus: (String, String) -> Int32
    private let pathEncryptionStatus: (String) -> Int32
    private let launchApplication: (String) -> Int32
    private let decryptBinary: (String, pid_t, String) -> Int32

    var isSandboxReady: Bool { sandboxReady() }
    var isEngineReady: Bool { engineReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        engineReady: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        installLogCallback: @escaping () -> Void,
        processID: @escaping (String) -> pid_t,
        encryptionStatus: @escaping (String, String) -> Int32,
        pathEncryptionStatus: @escaping (String) -> Int32,
        launchApplication: @escaping (String) -> Int32,
        decryptBinary: @escaping (String, pid_t, String) -> Int32
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.engineReady = engineReady
        self.log = log
        self.installLogCallback = installLogCallback
        self.processID = processID
        self.encryptionStatus = encryptionStatus
        self.pathEncryptionStatus = pathEncryptionStatus
        self.launchApplication = launchApplication
        self.decryptBinary = decryptBinary
    }

    func startLogging() { installLogCallback() }
    func record(_ message: String) { log(message) }
    func pid(for executable: String) -> pid_t { processID(executable) }
    func encryption(of bundlePath: String, executable: String) -> Int32 {
        encryptionStatus(bundlePath, executable)
    }
    func encryption(of binaryPath: String) -> Int32 { pathEncryptionStatus(binaryPath) }
    func launch(_ bundleID: String) -> Int32 { launchApplication(bundleID) }
    func decrypt(_ binaryPath: String, pid: pid_t, to outputPath: String) -> Int32 {
        decryptBinary(binaryPath, pid, outputPath)
    }

    /// The bundle has already been copied into Eagle's private work directory.
    /// Read and replace that copy instead of reopening the installed app path.
    func decryptStagedBinary(at path: String, pid: pid_t) -> Int32 {
        decryptBinary(path, pid, path)
    }

    static func legacy(manager: EagleAccessManager) -> EagleAppDecryptAccess {
        EagleAppDecryptAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            engineReady: { manager.dsready },
            log: { manager.logmsg($0) },
            installLogCallback: {
                set_log_callback { message in
                    guard let message else { return }
                    let text = String(cString: message)
                    DispatchQueue.main.async {
                        EagleAccessManager.shared.logmsg("(decrypt) \(text)")
                    }
                }
            },
            processID: { find_process_pid($0) },
            encryptionStatus: { is_encrypted($0, $1) },
            pathEncryptionStatus: { is_encrypted_path($0) },
            launchApplication: { launch_app($0) },
            decryptBinary: { decrypt_binary_pid($0, $1, $2) }
        )
    }
}
