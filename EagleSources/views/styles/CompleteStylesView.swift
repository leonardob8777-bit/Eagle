import SwiftUI
import Combine
import CryptoKit
import Darwin
import UIKit

struct CompleteCustomStyleSelection {
    let title: String
    let wallpaperImage: UIImage?
    let wallpaperFloatingImage: UIImage?
    let passcodeImages: [String: Data]?
    let cardImage: Data?
    let visualPackID: String?

    var selectedCount: Int {
        [wallpaperImage != nil, passcodeImages != nil, cardImage != nil]
            .filter { $0 }
            .count
    }
}

private struct CompleteStyleCachedResource: Sendable {
    let data: Data
    let cameFromCache: Bool
}

private enum CompleteStyleEngineError: LocalizedError {
    case badDownload
    case incompletePasscode
    case passcodePackageTooLarge
    case passcodeTargetsIncomplete
    case passcodeSnapshotChanged
    case passcodeUnavailable
    case passcodeWriteFailed(String)
    case passcodeVerificationFailed
    case passcodeRecoveryUnverified
    case passcodeOriginalBackupFailed
    case passcodeOriginalCleanupFailed
    case unsafeRecoveryTarget
    case passcodeOriginalMissingAfterChange
    case passcodeSafetyRecordFailed
    case cardUnavailable
    case cardImageFailed
    case cardBackupFailed
    case cardWriteFailed(String)
    case undoPreparationFailed(String)
    case undoWriteFailed(String)
    case undoUnavailable
    case cacheWriteFailed
    case nothingToRestore

    var errorDescription: String? {
        switch self {
        case .badDownload:
            return EagleLocalization.text(en: "One of the style assets could not be downloaded.", es: "No se pudo descargar uno de los recursos del estilo.")
        case .incompletePasscode:
            return EagleLocalization.text(en: "The passcode theme does not contain all ten digits.", es: "El tema del código no contiene los diez números.")
        case .passcodePackageTooLarge:
            return EagleLocalization.text(
                en: "This passcode theme is too large or contains too many files to process safely.",
                es: "Este tema del código es demasiado grande o contiene demasiados archivos para procesarlo de forma segura."
            )
        case .passcodeTargetsIncomplete:
            return EagleLocalization.text(en: "Eagle found the passcode cache, but not all ten system digits.", es: "Eagle encontró la caché del código, pero no los diez números del sistema.")
        case .passcodeSnapshotChanged:
            return EagleLocalization.text(
                en: "The passcode cache changed while Eagle prepared this style. No digit images were written; try again.",
                es: "La caché del código cambió mientras Eagle preparaba este estilo. No se escribieron imágenes de números; inténtalo de nuevo."
            )
        case .passcodeUnavailable:
            return EagleLocalization.text(en: "The passcode cache was not found on this iPhone.", es: "No se encontró la caché del código en este iPhone.")
        case .passcodeWriteFailed(let message):
            return EagleLocalization.text(en: "A passcode digit could not be written: \(message)", es: "No se pudo escribir un número del código: \(message)")
        case .passcodeVerificationFailed:
            return EagleLocalization.text(en: "A passcode digit did not match after writing. Eagle could not verify that change.", es: "Un número del código no coincidió después de escribirlo. Eagle no pudo verificar ese cambio.")
        case .passcodeRecoveryUnverified:
            return EagleLocalization.text(en: "Eagle could not verify that all previous passcode digits were restored. Review the saved recovery images before applying another theme.", es: "Eagle no pudo verificar que se restauraran todas las imágenes anteriores de los números del código. Revisa las imágenes guardadas para recuperación antes de aplicar otro tema.")
        case .passcodeOriginalBackupFailed:
            return EagleLocalization.text(en: "The previous passcode digit images could not be saved safely.", es: "No se pudieron guardar de forma segura las imágenes anteriores de los números del código.")
        case .passcodeOriginalCleanupFailed:
            return EagleLocalization.text(
                en: "Saved digit images were verified, but cleanup of their recovery record did not finish. Retry Restore before applying another style.",
                es: "Se verificaron las imágenes guardadas de los números, pero no terminó la limpieza del registro de recuperación. Repite Restaurar antes de aplicar otro estilo."
            )
        case .unsafeRecoveryTarget:
            return EagleLocalization.text(
                en: "A saved recovery file does not belong to the current Passcode or Wallet card layout. Eagle kept the checkpoint and did not write that file.",
                es: "Un archivo de recuperación guardado no pertenece al diseño actual de Código o Tarjeta de Wallet. Eagle conservó el punto y no escribió ese archivo."
            )
        case .passcodeOriginalMissingAfterChange:
            return EagleLocalization.text(
                en: "A recent Styles or Guardian passcode change has no saved previous digit images. Eagle kept Undo and did not change Passcode. Review the recovery point before using Passcode Restore.",
                es: "Un cambio reciente del código en Estilos o Guardian no tiene imágenes anteriores guardadas. Eagle conservó Deshacer y no cambió el código. Revisa el punto de recuperación antes de usar Restaurar en Código."
            )
        case .passcodeSafetyRecordFailed:
            return EagleLocalization.text(
                en: "Eagle could not verify the Passcode recovery record. No digit images were changed.",
                es: "Eagle no pudo verificar el registro de recuperación del código. No se cambió ninguna imagen de los números."
            )
        case .cardUnavailable:
            return EagleLocalization.text(en: "No compatible Wallet card was found.", es: "No se encontró una tarjeta de Wallet compatible.")
        case .cardImageFailed:
            return EagleLocalization.text(en: "The card design could not be generated.", es: "No se pudo generar el diseño de la tarjeta.")
        case .cardBackupFailed:
            return EagleLocalization.text(en: "The card backup could not be saved or verified, so Eagle made no change.", es: "No se pudo guardar o verificar la copia de la tarjeta; Eagle no realizó el cambio.")
        case .cardWriteFailed(let message):
            return EagleLocalization.text(en: "The card could not be updated: \(message)", es: "No se pudo actualizar la tarjeta: \(message)")
        case .undoPreparationFailed(let component):
            return EagleLocalization.text(en: "Undo could not be prepared for \(component), so Eagle made no change.", es: "No se pudo preparar Deshacer para \(component); Eagle no realizó ese cambio.")
        case .undoWriteFailed(let message):
            return EagleLocalization.text(en: "A previous file could not be recovered: \(message)", es: "No se pudo recuperar uno de los archivos anteriores: \(message)")
        case .undoUnavailable:
            return EagleLocalization.text(en: "There is no recent change for Eagle to undo.", es: "No hay un cambio reciente que Eagle pueda deshacer.")
        case .cacheWriteFailed:
            return EagleLocalization.text(en: "The asset downloaded, but Eagle could not save it safely.", es: "El recurso se descargó, pero Eagle no pudo guardarlo de forma segura.")
        case .nothingToRestore:
            return EagleLocalization.text(en: "There are no Style changes to restore yet.", es: "Todavía no hay cambios de Estilos para restaurar.")
        }
    }
}

@MainActor
private final class CompleteStyleResourceCache {
    static let shared = CompleteStyleResourceCache()

    private let disk = EagleStyleResourceCache(
        cachesDirectory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
        defaults: .standard
    )

    func resource(
        at url: URL,
        maximumSize: Int,
        forceRefresh: Bool = false
    ) async throws -> CompleteStyleCachedResource {
        if !forceRefresh,
           let cached = disk.verifiedData(for: url, maximumSize: maximumSize) {
            return CompleteStyleCachedResource(data: cached, cameFromCache: true)
        }

        var lastError: Error = CompleteStyleEngineError.badDownload

        for attempt in 0..<2 {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 120
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, response) = try await EagleBoundedDownloadedData.fetch(
                    request, maximumBytes: maximumSize
                )
                guard let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      !data.isEmpty,
                      data.count <= maximumSize else {
                    throw CompleteStyleEngineError.badDownload
                }

                try store(data, for: url)
                return CompleteStyleCachedResource(data: data, cameFromCache: false)
            } catch {
                lastError = error
                if (error as? URLError)?.code == .dataLengthExceedsMaximum { break }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
            }
        }

        throw lastError
    }

    func remove(_ url: URL) -> Bool {
        disk.remove(url)
    }

    func clear() -> Bool {
        return disk.clear()
    }

    private func store(_ data: Data, for url: URL) throws {
        do {
            try disk.store(data, for: url)
        } catch {
            throw CompleteStyleEngineError.cacheWriteFailed
        }
    }
}

@MainActor
final class CompleteStyleUndoStore {
    static let shared = CompleteStyleUndoStore()

    private let fm = FileManager.default
    private let storage = EagleStyleRecoveryStorage.shared

    private var finalURL: URL {
        get throws { try storage.url(for: .lastChange) }
    }

    private var pendingURL: URL {
        get throws { try storage.url(for: .pendingChange) }
    }

    private init() {}

    var hasSnapshot: Bool {
        do {
            return try storage.hasLastChange()
        } catch {
            // Keep Undo available so its action can explain the read failure.
            return true
        }
    }

    func load() throws -> CompleteStyleUndoSnapshot? {
        try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: finalURL)
    }

    func loadPending() throws -> CompleteStyleUndoSnapshot? {
        try EagleStyleRecoveryFileReader.read(CompleteStyleUndoSnapshot.self, at: pendingURL)
    }

    func begin(_ snapshot: CompleteStyleUndoSnapshot) throws {
        try write(snapshot, to: pendingURL, reserveProgress: true)
    }

    func commit(_ snapshot: CompleteStyleUndoSnapshot) async throws {
        try write(snapshot, to: finalURL, reserveProgress: false)
        try? fm.removeItem(at: pendingURL)
        guard !snapshot.changedComponents.isEmpty else { return }
        do {
            try await EagleGuardianStore.shared.archive(snapshot)
            EagleGuardianStore.shared.clearArchiveIssue()
        } catch {
            EagleGuardianStore.shared.reportArchiveIssue(error)
            EagleAccessManager.shared.logmsg("(guardian) checkpoint archive failed: \(error.localizedDescription)")
        }
    }

    func discardPending() {
        do {
            _ = try CompleteStyleRecoveryReads.validate()
        } catch {
            return
        }
        try? fm.removeItem(at: pendingURL)
    }

    // Automatic cleanup may remove only the Pending created by this action.
    // Guardian's explicit discard action uses the separate no-argument method.
    func discardPending(ownedBy transactionID: UUID?) {
        guard let transactionID else { return }
        do {
            let records = try CompleteStyleRecoveryReads.validatedRecords()
            guard records.pending?.transactionID == transactionID else { return }
        } catch {
            return
        }
        try? fm.removeItem(at: pendingURL)
    }

    func clear(removing: ((URL) throws -> Void)? = nil) throws {
        _ = try CompleteStyleRecoveryReads.validateLatestUndo()
        // Remove Pending first so a denied deletion leaves LastChange available
        // for Undo. Check each pathname after the operation before reporting success.
        for url in [try pendingURL, try finalURL] {
            guard try EagleStyleRecoveryFileReader.hasEntry(at: url, fileManager: fm) else { continue }
            if let removing {
                try removing(url)
            } else {
                try fm.removeItem(at: url)
            }
            guard try !EagleStyleRecoveryFileReader.hasEntry(at: url, fileManager: fm) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    private func write(
        _ snapshot: CompleteStyleUndoSnapshot, to url: URL, reserveProgress: Bool
    ) throws {
        if reserveProgress {
            try CompleteStyleRecoveryReads.validatePendingBeforeNewAction()
            _ = try CompletePasscodeOriginalStore.shared.load()
        } else {
            try CompleteStyleRecoveryReads.validateCommitOwnership(of: snapshot.transactionID)
        }
        let reserve = reserveProgress ? EagleStyleRecoveryFileReader.pendingProgressReserveBytes : 0
        let payloads = snapshot.passcodeFiles.map(\.data) +
            [snapshot.cardFile?.data].compactMap { $0 } +
            (snapshot.wallpaperFilesToRestore ?? []).map(\.data)
        try EagleStyleRecoveryFileReader.requirePayloadFits(payloads, reserveBytes: reserve)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(snapshot)
        try EagleStyleRecoveryFileReader.requireEncodedFits(data, reserveBytes: reserve)
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
private final class CompletePasscodeOriginalStore {
    static let shared = CompletePasscodeOriginalStore()

    private struct DurableIdentity: Equatable {
        let path: String
        let device: UInt64
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
        let changedSeconds: Int64
        let changedNanoseconds: Int64
        let sha256: [UInt8]

        init(path: String, info: stat, data: Data) {
            self.path = path
            device = UInt64(info.st_dev)
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            modifiedSeconds = Int64(info.st_mtimespec.tv_sec)
            modifiedNanoseconds = Int64(info.st_mtimespec.tv_nsec)
            changedSeconds = Int64(info.st_ctimespec.tv_sec)
            changedNanoseconds = Int64(info.st_ctimespec.tv_nsec)
            sha256 = Array(SHA256.hash(data: data))
        }
    }

    private let fm = FileManager.default
    private let storage = EagleStyleRecoveryStorage.shared
    private var durableIdentity: DurableIdentity?

    private var fileURL: URL {
        get throws { try storage.url(for: .originalPasscode) }
    }

    private init() {}

    func saveIfNeeded(
        _ files: [CompleteStyleFileSnapshot], requireDurableExisting: Bool = false
    ) throws {
        let incoming = try validatedOriginals(files)
        try CompleteStyleRecoveryReads.validatePendingBeforeNewAction()
        let previousData: Data?
        var originals: [String: Data] = [:]
        if let data = try EagleStyleRecoveryFileReader.readDataIfPresent(at: fileURL) {
            let existing = try EagleStyleRecoveryFileReader.decode([CompleteStyleFileSnapshot].self, from: data)
            previousData = data
            originals = try validatedOriginals(existing)
        } else {
            previousData = nil
        }

        // A cache can gain another scale/appearance variant after a theme was
        // applied. Keep the first original for every known path and add only
        // new variants; current themed bytes must never replace originals.
        let previousCount = originals.count
        for (path, data) in incoming where originals[path] == nil {
            originals[path] = data
        }
        if let previousData, originals.count == previousCount {
            if requireDurableExisting || !cachedIdentityMatches(previousData) {
                do {
                    durableIdentity = try syncPublishedOriginal(previousData)
                } catch {
                    durableIdentity = nil
                    throw CompleteStyleEngineError.passcodeOriginalBackupFailed
                }
            }
            return
        }
        let data: Data
        do {
            try EagleStyleRecoveryFileReader.requirePayloadFits(originals.values)
            let merged = originals.keys.sorted().map {
                CompleteStyleFileSnapshot(path: $0, data: originals[$0]!)
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            data = try encoder.encode(merged)
            try EagleStyleRecoveryFileReader.requireEncodedFits(data)
        } catch {
            throw CompleteStyleEngineError.passcodeOriginalBackupFailed
        }

        do {
            durableIdentity = nil
            try data.write(to: fileURL, options: .atomic)
            durableIdentity = try syncPublishedOriginal(data)
        } catch {
            durableIdentity = nil
            if let previousData { try? previousData.write(to: fileURL, options: .atomic) }
            throw CompleteStyleEngineError.passcodeOriginalBackupFailed
        }
    }

    private func cachedIdentityMatches(_ data: Data) -> Bool {
        guard let durableIdentity, let url = try? fileURL else { return false }
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1 else { return false }
        return durableIdentity == DurableIdentity(path: url.path, info: info, data: data)
    }

    private func syncPublishedOriginal(_ expectedData: Data) throws -> DurableIdentity {
        let url = try fileURL
        let parent = url.deletingLastPathComponent()
        let directory = parent.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard directory >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(directory) }
        try verifyDirectory(directory, at: parent)

        let name = url.lastPathComponent
        let descriptor = name.withCString {
            Darwin.openat(directory, $0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { _ = Darwin.close(descriptor) }
        var opened = stat()
        var named = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              opened.st_nlink == 1,
              opened.st_size == expectedData.count,
              name.withCString({ Darwin.fstatat(directory, $0, &named, AT_SYMLINK_NOFOLLOW) }) == 0,
              named.st_dev == opened.st_dev, named.st_ino == opened.st_ino,
              try EagleStyleRecoveryFileReader.readDataIfPresent(at: url) == expectedData,
              Darwin.fsync(descriptor) == 0,
              Darwin.fsync(directory) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        var final = stat()
        var finalName = stat()
        guard Darwin.fstat(descriptor, &final) == 0,
              name.withCString({ Darwin.fstatat(directory, $0, &finalName, AT_SYMLINK_NOFOLLOW) }) == 0,
              final.st_dev == opened.st_dev, final.st_ino == opened.st_ino,
              final.st_size == opened.st_size,
              final.st_mtimespec.tv_sec == opened.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == opened.st_mtimespec.tv_nsec,
              final.st_ctimespec.tv_sec == opened.st_ctimespec.tv_sec,
              final.st_ctimespec.tv_nsec == opened.st_ctimespec.tv_nsec,
              finalName.st_dev == opened.st_dev, finalName.st_ino == opened.st_ino else {
            throw CocoaError(.fileWriteUnknown)
        }
        try verifyDirectory(directory, at: parent)
        return DurableIdentity(path: url.path, info: final, data: expectedData)
    }

    private func validatedOriginals(_ files: [CompleteStyleFileSnapshot]) throws -> [String: Data] {
        guard !files.isEmpty else { throw CompleteStyleEngineError.passcodeOriginalBackupFailed }
        var originals: [String: Data] = [:]
        for file in files {
            guard !file.path.isEmpty, !file.data.isEmpty, originals[file.path] == nil else {
                throw CompleteStyleEngineError.passcodeOriginalBackupFailed
            }
            originals[file.path] = file.data
        }
        return originals
    }

    func load() throws -> [CompleteStyleFileSnapshot]? {
        try EagleStyleRecoveryFileReader.read([CompleteStyleFileSnapshot].self, at: fileURL)
    }

    func clear(removing: ((Int32, String) throws -> Void)? = nil) throws {
        durableIdentity = nil
        _ = try CompleteStyleRecoveryReads.validateLatestUndo()
        let url = try fileURL
        let parent = url.deletingLastPathComponent()
        let directory = parent.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard directory >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { _ = Darwin.close(directory) }
        try verifyDirectory(directory, at: parent)
        let name = url.lastPathComponent
        guard try hasRecord(named: name, in: directory) else {
            try verifyDirectory(directory, at: parent)
            return
        }
        if let removing {
            try removing(directory, name)
        } else {
            let status = name.withCString { Darwin.unlinkat(directory, $0, 0) }
            guard status == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
        try verifyDirectory(directory, at: parent)
        guard try !hasRecord(named: name, in: directory) else { throw CocoaError(.fileWriteUnknown) }
    }

    private func hasRecord(named name: String, in directory: Int32) throws -> Bool {
        // Inspect the entry without following a replacement symlink, using
        // the same directory descriptor that will be used for unlinkat.
        var info = stat()
        let status = name.withCString { Darwin.fstatat(directory, $0, &info, AT_SYMLINK_NOFOLLOW) }
        if status == 0 {
            guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_nlink == 1 else {
                throw CocoaError(.fileReadUnknown)
            }
            return true
        }
        if errno == ENOENT { return false }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    private func verifyDirectory(_ directory: Int32, at url: URL) throws {
        var opened = stat()
        guard Darwin.fstat(directory, &opened) == 0 else { throw CocoaError(.fileReadUnknown) }
        var named = stat()
        guard let status = url.withUnsafeFileSystemRepresentation({ path -> Int32? in
            guard let path else { return nil }
            return Darwin.lstat(path, &named)
        }), status == 0,
              (named.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              opened.st_dev == named.st_dev, opened.st_ino == named.st_ino else {
            throw CocoaError(.fileReadUnknown)
        }
    }
}

@MainActor
private enum CompleteStyleRecoveryReads {
    @discardableResult
    static func validate() throws -> CompleteStyleUndoSnapshot? {
        try validatedRecords().final
    }

    static func validatedRecords() throws -> (
        final: CompleteStyleUndoSnapshot?, pending: CompleteStyleUndoSnapshot?
    ) {
        let final = try CompleteStyleUndoStore.shared.load()
        let pending = try CompleteStyleUndoStore.shared.loadPending()
        _ = try CompletePasscodeOriginalStore.shared.load()
        return (final, pending)
    }

    static func validateUndo() throws -> CompleteStyleUndoSnapshot? {
        let snapshot = try CompleteStyleUndoStore.shared.load()
        _ = try CompleteStyleUndoStore.shared.loadPending()
        return snapshot
    }

    static func validateLatestUndo() throws -> CompleteStyleUndoSnapshot? {
        let records = try validatedRecords()
        try rejectUnresolvedPending(final: records.final, pending: records.pending)
        return records.final
    }

    static func validatePendingBeforeNewAction() throws {
        let final = try CompleteStyleUndoStore.shared.load()
        let pending = try CompleteStyleUndoStore.shared.loadPending()
        try rejectUnresolvedPending(final: final, pending: pending)
    }

    static func validateCommitOwnership(of transactionID: UUID?) throws {
        let records = try validatedRecords()
        let owner = records.pending == nil
            ? records.final?.transactionID : records.pending?.transactionID
        guard let transactionID,
              owner == transactionID else {
            throw EagleStyleRecoveryReadError(underlying: NSError(
                domain: "EagleStyleRecovery", code: 2,
                userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "This recovery transaction is no longer current. Eagle kept the existing backup.",
                    es: "Esta transacción de recuperación ya no está vigente. Eagle conservó el respaldo existente."
                )]
            ))
        }
    }

    private static func rejectUnresolvedPending(
        final: CompleteStyleUndoSnapshot?, pending: CompleteStyleUndoSnapshot?
    ) throws {
        guard let pending else { return }
        guard let pendingID = pending.transactionID,
              pendingID == final?.transactionID else {
            throw EagleStyleRecoveryReadError(underlying: NSError(
                domain: "EagleStyleRecovery", code: 1,
                userInfo: [NSLocalizedDescriptionKey: EagleLocalization.text(
                    en: "A recovery point is pending. Open Eagle System before continuing.",
                    es: "Hay un punto de recuperación pendiente. Abre Eagle System antes de continuar."
                )]
            ))
        }
    }
}

@MainActor
final class CompleteStyleManager: ObservableObject {
    static let shared = CompleteStyleManager()

    @Published private(set) var isWorking = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var stage = EagleLocalization.text(en: "Preparing", es: "Preparando")
    @Published private(set) var passcodeAvailable = false
    @Published private(set) var cardAvailable = false
    @Published var lastResult: CompleteStyleRunResult?
    // Scene owns this receipt until it reads the result. StylesView may consume
    // lastResult for its notification while the Scene awaits completion.
    private var sceneResultReceipt: (token: UUID, result: CompleteStyleRunResult)?
    private var sceneUndoReceipt: UUID?
    @Published private(set) var activePackID: String?
    @Published private(set) var activeStyleName: String?
    @Published private(set) var activeVisualPackID: String?
    @Published private(set) var canUndo = false

    private let activeStyleStorage = EagleActiveStyleStorage(defaults: .standard)
    private let wallpaperPathStorage = EagleStyleWallpaperPathStorage(defaults: .standard)

    @MainActor
    private struct PasscodeReservation {
        let token: UUID?

        func release() {
            if let token { EaglePasscodeOperationGate.shared.end(token) }
        }
    }

    private func reservePasscode(if needed: Bool) -> PasscodeReservation? {
        guard needed else { return PasscodeReservation(token: nil) }
        guard let token = EaglePasscodeOperationGate.shared.begin() else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Passcode", es: "Código"),
                message: EaglePasscodeOperationGate.busyMessage,
                components: []
            )
            return nil
        }
        return PasscodeReservation(token: token)
    }

    @MainActor
    private struct CardReservation {
        let token: UUID?

        func release() {
            if let token { EagleWalletCardOperationGate.shared.end(token) }
        }
    }

    private func reserveCard(if needed: Bool) -> CardReservation? {
        guard needed else { return CardReservation(token: nil) }
        guard let token = EagleWalletCardOperationGate.shared.begin() else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Card", es: "Tarjeta"),
                message: EagleWalletCardOperationGate.busyMessage,
                components: []
            )
            return nil
        }
        return CardReservation(token: token)
    }

    @MainActor
    private struct MutationReservations {
        let passcode: PasscodeReservation
        let card: CardReservation

        func release() {
            card.release()
            passcode.release()
        }
    }

    private func reserveMutations(
        passcode: Bool, card: Bool, sceneToken: UUID? = nil
    ) -> MutationReservations? {
        guard EagleGuardianTransactionContext.shared.permitsStyleMutation(sceneToken: sceneToken) else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Another change is in progress", es: "Hay otro cambio en curso"),
                message: EagleLocalization.text(
                    en: "Wait for the current Scene to finish before changing Styles or recovery.",
                    es: "Espera a que termine la Scene actual antes de cambiar Estilos o la recuperación."
                ),
                components: []
            )
            return nil
        }
        guard let passcodeReservation = reservePasscode(if: passcode) else { return nil }
        guard let cardReservation = reserveCard(if: card) else {
            passcodeReservation.release()
            return nil
        }
        return MutationReservations(passcode: passcodeReservation, card: cardReservation)
    }

    private func rememberSceneResult(for token: UUID?) {
        guard let token, let result = lastResult else { return }
        sceneResultReceipt = (token, result)
    }

    func clearSceneResult(for token: UUID) {
        if sceneResultReceipt?.token == token { sceneResultReceipt = nil }
        if sceneUndoReceipt == token { sceneUndoReceipt = nil }
    }

    func hasConfirmedSceneUndo(for token: UUID) -> Bool {
        sceneUndoReceipt == token
    }

    func consumeSceneResult(for token: UUID) -> CompleteStyleRunResult? {
        guard sceneResultReceipt?.token == token else { return nil }
        defer {
            sceneResultReceipt = nil
            if sceneUndoReceipt == token { sceneUndoReceipt = nil }
        }
        return sceneResultReceipt?.result
    }

    private init() {
        let selection = activeStyleStorage.load()
        activePackID = selection.packID
        activeStyleName = selection.name
        activeVisualPackID = selection.visualPackID
        canUndo = CompleteStyleUndoStore.shared.hasSnapshot
    }

    var activePack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == activePackID }
    }

    var activeVisualPack: CompleteStylePack? {
        CompleteStylePack.all.first { $0.id == activeVisualPackID }
            ?? activePack
    }

    var hasActiveStyle: Bool { activeStyleName != nil }

    func refreshCompatibility() {
        guard EagleAccessManager.shared.sbxready else {
            passcodeAvailable = false
            cardAvailable = false
            return
        }
        passcodeAvailable = CompletePasscodeStyleEngine.basePath() != nil
        cardAvailable = CompleteCardStyleEngine.hasCompatibleCard()
    }

    func apply(
        pack: CompleteStylePack,
        wallpaper: Bool,
        passcode: Bool,
        card: Bool
    ) {
        apply(selection: CompleteStyleSelection(
            title: pack.name,
            wallpaperPack: wallpaper ? pack : nil,
            passcodePack: passcode ? pack : nil,
            cardPack: card ? pack : nil
        ))
    }

    func apply(selection: CompleteStyleSelection, sceneToken: UUID? = nil) {
        guard !isWorking else { return }
        defer {
            if !isWorking { rememberSceneResult(for: sceneToken) }
        }
        guard EagleAccessManager.shared.sbxready else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Eagle needs access", es: "Eagle necesita acceso"),
                message: EagleLocalization.text(en: "Tap Continue under Prepare Access before applying a style.", es: "Pulsa Continuar en Preparar acceso antes de aplicar un estilo."),
                components: []
            )
            return
        }

        let selectedCount = selection.selectedCount
        guard selectedCount > 0 else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Choose at least one part", es: "Elige al menos una parte"),
                message: EagleLocalization.text(en: "Turn on Wallpaper, Passcode, or Card in the style options.", es: "Activa Fondo, Código o Tarjeta en las opciones del estilo."),
                components: []
            )
            return
        }
        if selection.wallpaperPack != nil {
            do { _ = try wallpaperPathStorage.load() }
            catch {
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Style not applied", es: "No se aplicó el estilo"),
                    message: error.localizedDescription,
                    components: [.init(component: .wallpaper, state: .failed, detail: error.localizedDescription)]
                )
                return
            }
        }
        guard let reservations = reserveMutations(
            passcode: selection.passcodePack != nil,
            card: selection.cardPack != nil,
            sceneToken: sceneToken
        ) else {
            return
        }

        isWorking = true
        progress = 0
        stage = EagleLocalization.text(en: "Checking compatibility", es: "Comprobando compatibilidad")
        lastResult = nil

        Task {
            defer { reservations.release() }
            var completed = 0
            var results: [CompleteStyleComponentResult] = []
            var installedWallpaperPaths: [String] = []
            var undoSaved = true
            var stoppedForUndo = false
            var undoSnapshot = CompleteStyleUndoSnapshot(
                createdAt: Date(),
                previousActiveName: activeStyleName,
                previousActivePackID: activePackID,
                previousVisualPackID: activeVisualPackID,
                passcodeFiles: [],
                cardFile: nil,
                installedWallpaperPaths: [],
                changedComponents: []
            )
            undoSnapshot.transactionID = UUID()
            undoSnapshot.displayName = selection.title
            undoSnapshot.previousDockCapacity = EagleStoredThemeValues.dockUndoCapacity()
            undoSnapshot.previousIconThemeNames = IconThemeManager.shared.selectedThemeNames
            undoSnapshot.previousIconShape = IconThemeManager.shared.selectedIconShape.rawValue
            undoSnapshot.changedLiveConfiguration = EagleGuardianTransactionContext.shared.consumeLiveChange()

            @MainActor func advance(_ nextStage: String) {
                completed += 1
                progress = Double(completed) / Double(selectedCount)
                stage = nextStage
            }

            @MainActor func persistUndoProgress() async {
                do {
                    try await CompleteStyleUndoStore.shared.commit(undoSnapshot)
                    canUndo = true
                    undoSaved = true
                } catch {
                    EagleAccessManager.shared.logmsg("(styles) Undo commit failed; Pending preserved: \(error.localizedDescription)")
                    canUndo = false
                    undoSaved = false
                    stoppedForUndo = true
                }
            }

            do {
                stage = EagleLocalization.text(en: "Preparing Undo", es: "Preparando Deshacer")
                if selection.passcodePack != nil,
                   CompletePasscodeStyleEngine.basePath() != nil {
                    undoSnapshot.passcodeFiles = try CompletePasscodeStyleEngine.snapshot()
                    let originalFiles = try undoSnapshot.passcodeFiles.map { file -> CompleteStyleFileSnapshot in
                        guard let original = EaglePasscodeThemeManager.shared.originalDataForStyleSnapshot(
                            targetPath: file.path, currentData: file.data
                        ) else {
                            throw CompleteStyleEngineError.passcodeOriginalBackupFailed
                        }
                        return CompleteStyleFileSnapshot(path: file.path, data: original)
                    }
                    try CompletePasscodeOriginalStore.shared.saveIfNeeded(originalFiles)
                }
                if selection.cardPack != nil,
                   CompleteCardStyleEngine.hasCompatibleCard() {
                    undoSnapshot.cardFile = try CompleteCardStyleEngine.snapshot()
                }
                try CompleteStyleUndoStore.shared.begin(undoSnapshot)
            } catch {
                CompleteStyleUndoStore.shared.discardPending(ownedBy: undoSnapshot.transactionID)
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "No changes were made", es: "No se realizó ningún cambio"),
                    message: EagleLocalization.text(en: "Eagle could not save the current state for Undo. Your files remain unchanged.", es: "Eagle no pudo guardar el estado actual para Deshacer. Tus archivos permanecen intactos."),
                    components: []
                )
                rememberSceneResult(for: sceneToken)
                progress = 0
                stage = EagleLocalization.text(en: "No changes", es: "Sin cambios")
                isWorking = false
                return
            }

            if let pack = selection.passcodePack {
                stage = EagleLocalization.text(en: "Preparing \(pack.passcodeName)", es: "Preparando \(pack.passcodeName)")
                do {
                    guard CompletePasscodeStyleEngine.basePath() != nil else {
                        throw CompleteStyleEngineError.passcodeUnavailable
                    }
                    let prepared = try await passcodeImages(for: pack)
                    let images = prepared.images
                    let count = try CompletePasscodeStyleEngine.apply(
                        images: images,
                        rollbackFiles: undoSnapshot.passcodeFiles
                    )
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.passcode.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .passcode,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "\(pack.passcodeName), \(count) files verified\(prepared.cameFromCache ? " · cached" : "")",
                            es: "\(pack.passcodeName), \(count) archivos verificados\(prepared.cameFromCache ? " · guardado" : "")"
                        )
                    ))
                } catch CompleteStyleEngineError.passcodeUnavailable {
                    results.append(.init(
                        component: .passcode,
                        state: .skipped,
                        detail: EagleLocalization.text(en: "Unavailable on this device", es: "No disponible en este dispositivo")
                    ))
                } catch {
                    results.append(.init(
                        component: .passcode,
                        state: .failed,
                        detail: error.localizedDescription
                    ))
                }
                advance(EagleLocalization.text(en: "Passcode complete", es: "Código terminado"))
            }

            if let pack = selection.cardPack, !stoppedForUndo {
                stage = EagleLocalization.text(en: "Designing card", es: "Diseñando la tarjeta")
                do {
                    try CompleteCardStyleEngine.apply(pack: pack)
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.card.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .card,
                        state: .applied,
                        detail: EagleLocalization.text(en: "Design created locally and backed up", es: "Diseño creado localmente y respaldado")
                    ))
                } catch CompleteStyleEngineError.cardUnavailable {
                    results.append(.init(
                        component: .card,
                        state: .skipped,
                        detail: EagleLocalization.text(en: "No compatible card in Wallet", es: "No hay una tarjeta compatible en Wallet")
                    ))
                } catch {
                    results.append(.init(
                        component: .card,
                        state: .failed,
                        detail: error.localizedDescription
                    ))
                }
                advance(EagleLocalization.text(en: "Card complete", es: "Tarjeta terminada"))
            } else if selection.cardPack != nil {
                results.append(.init(
                    component: .card, state: .skipped,
                    detail: EagleLocalization.text(
                        en: "Stopped because Eagle could not update Undo",
                        es: "Se detuvo porque Eagle no pudo actualizar Deshacer"
                    )
                ))
                advance(EagleLocalization.text(en: "Card skipped", es: "Tarjeta omitida"))
            }

            if let pack = selection.wallpaperPack, !stoppedForUndo {
                stage = EagleLocalization.text(en: "Installing \(pack.wallpaperName)", es: "Instalando \(pack.wallpaperName)")
                do {
                    let prepared = try await installWallpaper(pack)
                    let install = prepared.result
                    installedWallpaperPaths = install.installedDestinations.map(\.path)
                    undoSnapshot.installedWallpaperPaths = installedWallpaperPaths
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.wallpaper.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .wallpaper,
                        state: .applied,
                        detail: install.installedCount > 0
                            ? EagleLocalization.text(
                                en: "\(pack.wallpaperName) added to Wallpapers\(prepared.cameFromCache ? " · cached" : "")",
                                es: "\(pack.wallpaperName) agregado a Fondos\(prepared.cameFromCache ? " · guardado" : "")"
                            )
                            : EagleLocalization.text(en: "\(pack.wallpaperName) was already installed", es: "\(pack.wallpaperName) ya estaba instalado")
                    ))
                } catch {
                    results.append(.init(
                        component: .wallpaper,
                        state: .failed,
                        detail: error.localizedDescription
                    ))
                }
                advance(EagleLocalization.text(en: "Wallpaper complete", es: "Fondo terminado"))
            } else if selection.wallpaperPack != nil {
                results.append(.init(
                    component: .wallpaper, state: .skipped,
                    detail: EagleLocalization.text(
                        en: "Stopped because Eagle could not update Undo",
                        es: "Se detuvo porque Eagle no pudo actualizar Deshacer"
                    )
                ))
                advance(EagleLocalization.text(en: "Wallpaper skipped", es: "Fondo omitido"))
            }

            let changed = results.contains { $0.state == .applied }
            var wallpaperReceiptFailed = false
            if changed {
                await persistUndoProgress()
                do { try rememberWallpaperPaths(installedWallpaperPaths) }
                catch {
                    wallpaperReceiptFailed = true
                    if let index = results.firstIndex(where: { $0.component == .wallpaper }) {
                        results[index] = .init(component: .wallpaper, state: .failed,
                                               detail: EagleLocalization.text(
                                                en: "The wallpaper may be installed, but Eagle could not verify its recovery record. \(error.localizedDescription)",
                                                es: "El fondo puede estar instalado, pero Eagle no pudo verificar su registro de recuperación. \(error.localizedDescription)"))
                    }
                }
            } else {
                CompleteStyleUndoStore.shared.discardPending(ownedBy: undoSnapshot.transactionID)
            }
            let applied = results.filter { $0.state == .applied }.count
            if applied > 0 {
                setActiveStyle(
                    name: selection.title,
                    packID: selection.uniformPackID,
                    visualPackID: selection.visualPack?.id
                )
            }
            let failed = results.filter { $0.state == .failed }.count

            var message: String
            if failed == 0 && applied == selectedCount {
                message = EagleLocalization.text(en: "The selected parts were applied and verified successfully.", es: "Las partes elegidas se aplicaron y verificaron correctamente.")
            } else if applied > 0 {
                message = stoppedForUndo
                    ? EagleLocalization.text(en: "Eagle stopped the remaining parts after an Undo save failed. Review each result.", es: "Eagle detuvo las partes restantes porque falló el guardado de Deshacer. Revisa cada resultado.")
                    : failed > 0
                    ? EagleLocalization.text(en: "The style was partially applied. Review each result.", es: "El estilo se aplicó parcialmente. Revisa cada resultado.")
                    : EagleLocalization.text(en: "Everything compatible with this iPhone was applied.", es: "Se aplicó todo lo compatible con este iPhone.")
            } else if wallpaperReceiptFailed {
                message = EagleLocalization.text(
                    en: "The wallpaper may be installed, but its recovery record could not be verified. Review the wallpaper result.",
                    es: "El fondo puede estar instalado, pero no se pudo verificar su registro de recuperación. Revisa el resultado del fondo."
                )
            } else {
                message = EagleLocalization.text(en: "None of the selected parts could be applied.", es: "No se pudo aplicar ninguna de las partes elegidas.")
            }
            if changed, !undoSaved {
                message += EagleLocalization.text(en: " The saved recovery files remain protected, but Undo is unavailable for this action.", es: " Los archivos de recuperación guardados siguen protegidos, pero Deshacer no está disponible para esta acción.")
            }
            if changed, EagleGuardianStore.shared.lastArchiveIssue != nil {
                message += EagleLocalization.text(
                    en: " Guardian did not save a timeline point. Restore saved appearance remains available in Settings.",
                    es: " Guardian no guardó un punto en la línea de recuperación. Restaurar apariencia guardada sigue disponible en Ajustes."
                )
            }

            lastResult = CompleteStyleRunResult(
                title: applied > 0
                    ? (failed > 0
                        ? EagleLocalization.text(en: "Style partially applied", es: "Estilo aplicado parcialmente")
                        : EagleLocalization.text(
                        en: "\(EagleLocalization.localized(selection.title)) is ready",
                        es: "\(EagleLocalization.localized(selection.title)) está listo"
                    ))
                    : (wallpaperReceiptFailed
                        ? EagleLocalization.text(en: "Style needs review", es: "El estilo necesita revisión")
                        : EagleLocalization.text(en: "Style not applied", es: "No se aplicó el estilo")),
                message: message,
                components: results
            )
            sceneUndoReceipt = changed && undoSaved && undoSnapshot.changedLiveConfiguration == true
                ? sceneToken : nil
            rememberSceneResult(for: sceneToken)
            progress = 1
            stage = EagleLocalization.text(en: "Done", es: "Listo")
            isWorking = false
            refreshCompatibility()

            if !installedWallpaperPaths.isEmpty {
                _ = PosterBoardWriter.refreshCollections()
            }
        }
    }

    func apply(custom selection: CompleteCustomStyleSelection) {
        guard !isWorking else { return }
        guard EagleAccessManager.shared.sbxready else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Eagle needs access", es: "Eagle necesita acceso"),
                message: EagleLocalization.text(
                    en: "Prepare access before applying this composition.",
                    es: "Prepara el acceso antes de aplicar esta composición."
                ),
                components: []
            )
            return
        }

        let selectedCount = selection.selectedCount
        guard selectedCount > 0 else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Choose at least one part", es: "Elige al menos una parte"),
                message: EagleLocalization.text(
                    en: "Turn on Wallpaper, Passcode, or Card.",
                    es: "Activa Fondo, Código o Tarjeta."
                ),
                components: []
            )
            return
        }
        if selection.wallpaperImage != nil {
            do { _ = try wallpaperPathStorage.load() }
            catch {
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Composition not applied", es: "No se aplicó la composición"),
                    message: error.localizedDescription,
                    components: [.init(component: .wallpaper, state: .failed, detail: error.localizedDescription)]
                )
                return
            }
        }
        guard let reservations = reserveMutations(
            passcode: selection.passcodeImages != nil,
            card: selection.cardImage != nil
        ) else {
            return
        }

        isWorking = true
        progress = 0
        stage = EagleLocalization.text(en: "Preparing your composition", es: "Preparando tu composición")
        lastResult = nil

        Task {
            defer { reservations.release() }
            var completed = 0
            var results: [CompleteStyleComponentResult] = []
            var installedWallpaperPaths: [String] = []
            var undoSaved = true
            var stoppedForUndo = false
            var undoSnapshot = CompleteStyleUndoSnapshot(
                createdAt: Date(),
                previousActiveName: activeStyleName,
                previousActivePackID: activePackID,
                previousVisualPackID: activeVisualPackID,
                passcodeFiles: [],
                cardFile: nil,
                installedWallpaperPaths: [],
                changedComponents: []
            )
            undoSnapshot.transactionID = UUID()
            undoSnapshot.displayName = selection.title
            undoSnapshot.previousDockCapacity = EagleStoredThemeValues.dockUndoCapacity()
            undoSnapshot.previousIconThemeNames = IconThemeManager.shared.selectedThemeNames
            undoSnapshot.previousIconShape = IconThemeManager.shared.selectedIconShape.rawValue
            undoSnapshot.changedLiveConfiguration = EagleGuardianTransactionContext.shared.consumeLiveChange()

            @MainActor func advance(_ nextStage: String) {
                completed += 1
                progress = Double(completed) / Double(selectedCount)
                stage = nextStage
            }

            @MainActor func persistUndoProgress() async {
                do {
                    try await CompleteStyleUndoStore.shared.commit(undoSnapshot)
                    canUndo = true
                    undoSaved = true
                } catch {
                    EagleAccessManager.shared.logmsg("(styles) Undo commit failed; Pending preserved: \(error.localizedDescription)")
                    canUndo = false
                    undoSaved = false
                    stoppedForUndo = true
                }
            }

            do {
                stage = EagleLocalization.text(en: "Protecting the current design", es: "Protegiendo el diseño actual")
                if selection.passcodeImages != nil,
                   CompletePasscodeStyleEngine.basePath() != nil {
                    undoSnapshot.passcodeFiles = try CompletePasscodeStyleEngine.snapshot()
                    let originalFiles = try undoSnapshot.passcodeFiles.map { file -> CompleteStyleFileSnapshot in
                        guard let original = EaglePasscodeThemeManager.shared.originalDataForStyleSnapshot(
                            targetPath: file.path, currentData: file.data
                        ) else {
                            throw CompleteStyleEngineError.passcodeOriginalBackupFailed
                        }
                        return CompleteStyleFileSnapshot(path: file.path, data: original)
                    }
                    try CompletePasscodeOriginalStore.shared.saveIfNeeded(originalFiles)
                }
                if selection.cardImage != nil,
                   CompleteCardStyleEngine.hasCompatibleCard() {
                    undoSnapshot.cardFile = try CompleteCardStyleEngine.snapshot()
                }
                try CompleteStyleUndoStore.shared.begin(undoSnapshot)
            } catch {
                CompleteStyleUndoStore.shared.discardPending(ownedBy: undoSnapshot.transactionID)
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "No changes were made", es: "No se realizó ningún cambio"),
                    message: EagleLocalization.text(
                        en: "Eagle could not prepare Undo, so your current files were left untouched.",
                        es: "Eagle no pudo preparar Deshacer, por lo que tus archivos actuales no se modificaron."
                    ),
                    components: []
                )
                progress = 0
                stage = EagleLocalization.text(en: "No changes", es: "Sin cambios")
                isWorking = false
                return
            }

            if let images = selection.passcodeImages {
                stage = EagleLocalization.text(en: "Creating coordinated digits", es: "Creando números coordinados")
                do {
                    guard CompletePasscodeStyleEngine.basePath() != nil else {
                        throw CompleteStyleEngineError.passcodeUnavailable
                    }
                    let count = try CompletePasscodeStyleEngine.apply(
                        images: images,
                        rollbackFiles: undoSnapshot.passcodeFiles
                    )
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.passcode.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .passcode,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "Ten custom digits generated; \(count) system files verified",
                            es: "Diez números personalizados generados; \(count) archivos del sistema verificados"
                        )
                    ))
                } catch CompleteStyleEngineError.passcodeUnavailable {
                    results.append(.init(
                        component: .passcode,
                        state: .skipped,
                        detail: EagleLocalization.text(en: "Unavailable on this device", es: "No disponible en este dispositivo")
                    ))
                } catch {
                    results.append(.init(component: .passcode, state: .failed, detail: error.localizedDescription))
                }
                advance(EagleLocalization.text(en: "Passcode complete", es: "Código terminado"))
            }

            if let cardImage = selection.cardImage, !stoppedForUndo {
                stage = EagleLocalization.text(en: "Designing your Wallet card", es: "Diseñando tu tarjeta de Wallet")
                do {
                    try CompleteCardStyleEngine.apply(imageData: cardImage)
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.card.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .card,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "Artwork generated from your image and verified",
                            es: "Diseño generado desde tu imagen y verificado"
                        )
                    ))
                } catch CompleteStyleEngineError.cardUnavailable {
                    results.append(.init(
                        component: .card,
                        state: .skipped,
                        detail: EagleLocalization.text(en: "No compatible card in Wallet", es: "No hay una tarjeta compatible en Wallet")
                    ))
                } catch {
                    results.append(.init(component: .card, state: .failed, detail: error.localizedDescription))
                }
                advance(EagleLocalization.text(en: "Card complete", es: "Tarjeta terminada"))
            } else if selection.cardImage != nil {
                results.append(.init(
                    component: .card, state: .skipped,
                    detail: EagleLocalization.text(
                        en: "Stopped because Eagle could not update Undo",
                        es: "Se detuvo porque Eagle no pudo actualizar Deshacer"
                    )
                ))
                advance(EagleLocalization.text(en: "Card skipped", es: "Tarjeta omitida"))
            }

            if let wallpaperImage = selection.wallpaperImage, !stoppedForUndo {
                stage = EagleLocalization.text(en: "Building your wallpaper", es: "Creando tu fondo")
                var completedBuild: AnimatedWallpaperBuilder.BuildResult?
                do {
                    let build = try AnimatedWallpaperBuilder.build(
                        stillImage: wallpaperImage,
                        floatingImage: selection.wallpaperFloatingImage,
                        name: selection.title,
                        targetSize: AnimatedWallpaperBuilder.recommendedPixelSize()
                    )
                    completedBuild = build
                    let install = try PosterBoardWriter.install(descriptor: build.descriptorURL)
                    installedWallpaperPaths = install.wasCreated ? [install.destination.path] : []
                    undoSnapshot.installedWallpaperPaths = installedWallpaperPaths
                    undoSnapshot.changedComponents.append(CompleteStyleComponent.wallpaper.rawValue)
                    await persistUndoProgress()
                    results.append(.init(
                        component: .wallpaper,
                        state: .applied,
                        detail: install.wasCreated
                            ? (selection.wallpaperFloatingImage == nil
                                ? EagleLocalization.text(
                                    en: "Your photo was added to the system wallpaper picker",
                                    es: "Tu foto se agregó al selector de fondos del sistema"
                                )
                                : EagleLocalization.text(
                                    en: "Eagle Depth was added with separate background and floating-subject layers",
                                    es: "Eagle Depth se agregó con capas separadas de fondo y sujeto flotante"
                                ))
                            : EagleLocalization.text(en: "This wallpaper was already installed", es: "Este fondo ya estaba instalado")
                    ))
                } catch {
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
                _ = completedBuild?.cleanup()
                advance(EagleLocalization.text(en: "Wallpaper complete", es: "Fondo terminado"))
            } else if selection.wallpaperImage != nil {
                results.append(.init(
                    component: .wallpaper, state: .skipped,
                    detail: EagleLocalization.text(
                        en: "Stopped because Eagle could not update Undo",
                        es: "Se detuvo porque Eagle no pudo actualizar Deshacer"
                    )
                ))
                advance(EagleLocalization.text(en: "Wallpaper skipped", es: "Fondo omitido"))
            }

            let changed = results.contains { $0.state == .applied }
            var wallpaperReceiptFailed = false
            if changed {
                await persistUndoProgress()
                do { try rememberWallpaperPaths(installedWallpaperPaths) }
                catch {
                    wallpaperReceiptFailed = true
                    if let index = results.firstIndex(where: { $0.component == .wallpaper }) {
                        results[index] = .init(component: .wallpaper, state: .failed,
                                               detail: EagleLocalization.text(
                                                en: "The wallpaper may be installed, but Eagle could not verify its recovery record. \(error.localizedDescription)",
                                                es: "El fondo puede estar instalado, pero Eagle no pudo verificar su registro de recuperación. \(error.localizedDescription)"))
                    }
                }
            } else {
                CompleteStyleUndoStore.shared.discardPending(ownedBy: undoSnapshot.transactionID)
            }
            let applied = results.filter { $0.state == .applied }.count
            if applied > 0 {
                setActiveStyle(name: selection.title, packID: nil, visualPackID: selection.visualPackID)
            }
            let failed = results.filter { $0.state == .failed }.count

            var message: String
            if failed == 0 && applied == selectedCount {
                message = EagleLocalization.text(
                    en: "Your image now connects every selected part of the phone.",
                    es: "Tu imagen ahora conecta cada parte seleccionada del teléfono."
                )
            } else if applied > 0 {
                message = stoppedForUndo
                    ? EagleLocalization.text(en: "Eagle stopped the remaining parts after an Undo save failed. Review each result.", es: "Eagle detuvo las partes restantes porque falló el guardado de Deshacer. Revisa cada resultado.")
                    : failed > 0
                    ? EagleLocalization.text(en: "The composition was partially applied. Review each result.", es: "La composición se aplicó parcialmente. Revisa cada resultado.")
                    : EagleLocalization.text(en: "Everything compatible with this iPhone was applied.", es: "Se aplicó todo lo compatible con este iPhone.")
            } else if wallpaperReceiptFailed {
                message = EagleLocalization.text(
                    en: "The wallpaper may be installed, but its recovery record could not be verified. Review the wallpaper result.",
                    es: "El fondo puede estar instalado, pero no se pudo verificar su registro de recuperación. Revisa el resultado del fondo."
                )
            } else {
                message = EagleLocalization.text(en: "None of the selected parts could be applied.", es: "No se pudo aplicar ninguna de las partes elegidas.")
            }
            if changed, !undoSaved {
                message += EagleLocalization.text(
                    en: " The saved recovery files remain protected, but Undo is unavailable for this action.",
                    es: " Los archivos de recuperación guardados siguen protegidos, pero Deshacer no está disponible para esta acción."
                )
            }
            if changed, EagleGuardianStore.shared.lastArchiveIssue != nil {
                message += EagleLocalization.text(
                    en: " Guardian did not save a timeline point. Restore saved appearance remains available in Settings.",
                    es: " Guardian no guardó un punto en la línea de recuperación. Restaurar apariencia guardada sigue disponible en Ajustes."
                )
            }

            lastResult = CompleteStyleRunResult(
                title: applied > 0
                    ? (failed > 0
                        ? EagleLocalization.text(en: "Composition partially applied", es: "Composición aplicada parcialmente")
                        : EagleLocalization.text(en: "Your composition is ready", es: "Tu composición está lista"))
                    : (wallpaperReceiptFailed
                        ? EagleLocalization.text(en: "Composition needs review", es: "La composición necesita revisión")
                        : EagleLocalization.text(en: "Composition not applied", es: "No se aplicó la composición")),
                message: message,
                components: results
            )
            progress = 1
            stage = EagleLocalization.text(en: "Done", es: "Listo")
            isWorking = false
            refreshCompatibility()

            if !installedWallpaperPaths.isEmpty {
                _ = PosterBoardWriter.refreshCollections()
            }
        }
    }

    func undoLastStyle() {
        guard !isWorking else { return }
        guard EagleAccessManager.shared.sbxready else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Eagle needs access", es: "Eagle necesita acceso"),
                message: EagleLocalization.text(en: "Prepare access before undoing the latest style.", es: "Prepara el acceso antes de deshacer el último estilo."),
                components: []
            )
            return
        }
        let loadedSnapshot: CompleteStyleUndoSnapshot?
        do {
            loadedSnapshot = try CompleteStyleRecoveryReads.validateLatestUndo()
        } catch {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Undo incomplete", es: "Deshacer incompleto"),
                message: error.localizedDescription,
                components: []
            )
            return
        }
        guard let snapshot = loadedSnapshot else {
            canUndo = false
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Nothing to undo", es: "Nada que deshacer"),
                message: CompleteStyleEngineError.undoUnavailable.localizedDescription,
                components: []
            )
            return
        }
        let wallpaperReadError: String?
        if snapshot.changedComponents.contains(CompleteStyleComponent.wallpaper.rawValue) {
            do {
                _ = try wallpaperPathStorage.load()
                wallpaperReadError = nil
            } catch {
                wallpaperReadError = error.localizedDescription
            }
        } else {
            wallpaperReadError = nil
        }
        guard let reservations = reserveMutations(
            passcode: snapshot.changedComponents.contains(CompleteStyleComponent.passcode.rawValue),
            card: snapshot.changedComponents.contains(CompleteStyleComponent.card.rawValue)
        ) else { return }

        isWorking = true
        progress = 0
        stage = EagleLocalization.text(en: "Recovering previous style", es: "Recuperando el estilo anterior")
        lastResult = nil

        Task {
            defer { reservations.release() }
            let changed = Set(snapshot.changedComponents)
            var results: [CompleteStyleComponentResult] = []

            if changed.contains(CompleteStyleComponent.passcode.rawValue) {
                do {
                    let count = try CompletePasscodeStyleEngine.restoreSnapshot(snapshot.passcodeFiles)
                    results.append(.init(
                        component: .passcode,
                        state: .applied,
                        detail: EagleLocalization.text(en: "Recovered \(count) previous files", es: "Se recuperaron \(count) archivos anteriores")
                    ))
                } catch {
                    results.append(.init(component: .passcode, state: .failed, detail: error.localizedDescription))
                }
            }
            progress = 0.34

            if changed.contains(CompleteStyleComponent.card.rawValue) {
                do {
                    guard let cardFile = snapshot.cardFile else {
                        throw CompleteStyleEngineError.undoPreparationFailed(
                            EagleLocalization.text(en: "the card", es: "la tarjeta")
                        )
                    }
                    try CompleteCardStyleEngine.restoreSnapshot(cardFile)
                    results.append(.init(
                        component: .card,
                        state: .applied,
                        detail: EagleLocalization.text(en: "The previous design was recovered", es: "Se recuperó el diseño anterior")
                    ))
                } catch {
                    results.append(.init(component: .card, state: .failed, detail: error.localizedDescription))
                }
            }
            progress = 0.67

            if changed.contains(CompleteStyleComponent.wallpaper.rawValue) {
                if let wallpaperReadError {
                    results.append(.init(component: .wallpaper, state: .failed, detail: wallpaperReadError))
                } else {
                    do {
                        let directories = snapshot.wallpaperDirectoriesToRestore ?? []
                        let files = snapshot.wallpaperFilesToRestore ?? []
                        let restored = directories.isEmpty ? 0 : try CompleteWallpaperStyleEngine.restoreDescriptors(
                            directories: directories,
                            files: files
                        )
                        try rememberWallpaperPaths(directories)
                        let removal = CompleteWallpaperStyleEngine.removeTrackedDescriptors(
                            paths: snapshot.installedWallpaperPaths
                        )
                        try forgetWallpaperPaths(snapshot.installedWallpaperPaths.filter {
                            !removal.unresolvedPaths.contains($0)
                        })
                        results.append(.init(
                            component: .wallpaper,
                            state: !removal.unresolvedPaths.isEmpty ? .failed
                                : (!directories.isEmpty || removal.removed > 0 ? .applied : .skipped),
                            detail: !removal.unresolvedPaths.isEmpty
                                ? EagleLocalization.text(en: "Some parts need another attempt. Eagle kept the snapshot.", es: "Algunas partes necesitan otro intento. Eagle conservó la instantánea.")
                                : !directories.isEmpty
                                ? EagleLocalization.text(
                                    en: "Rebuilt \(directories.count) previous wallpaper package(s) from \(restored) files",
                                    es: "Se reconstruyeron \(directories.count) fondo(s) anteriores desde \(restored) archivos"
                                )
                                : (removal.removed > 0
                                    ? EagleLocalization.text(en: "The wallpaper from the latest change was removed", es: "Se retiró el fondo del último cambio")
                                    : EagleLocalization.text(en: "That wallpaper already existed, so it was not removed", es: "Ese fondo ya existía; no fue necesario retirarlo"))
                        ))
                    } catch {
                        results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                    }
                }
            }

            let liveResults: [EagleSceneComponentResult]
            if snapshot.changedLiveConfiguration == true {
                liveResults = await EagleLiveConfigurationController.shared.applyForScene(
                    dockCapacity: snapshot.previousDockCapacity,
                    iconThemeNames: snapshot.previousIconThemeNames,
                    iconShapeRaw: snapshot.previousIconShape,
                    applyIcons: snapshot.previousIconThemeNames != nil || snapshot.previousIconShape != nil
                )
            } else {
                liveResults = []
            }
            let liveMessage = liveResults.isEmpty ? nil : liveResults.map {
                "\($0.component.localizedName): \($0.state.localizedName) — \($0.detail)"
            }.joined(separator: ". ")

            if changed.contains(CompleteStyleComponent.wallpaper.rawValue),
               wallpaperReadError == nil,
               !results.contains(where: { $0.component == .wallpaper && $0.state == .failed }) {
                do { _ = try wallpaperPathStorage.load() }
                catch {
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
            }
            var failed = results.contains { $0.state == .failed } ||
                liveResults.contains { $0.state != .applied }
            var undoCleanupError: String?
            if !failed {
                do {
                    try CompleteStyleUndoStore.shared.clear()
                    setActiveStyle(
                        name: snapshot.previousActiveName,
                        packID: snapshot.previousActivePackID,
                        visualPackID: snapshot.previousVisualPackID
                    )
                    canUndo = false
                } catch {
                    failed = true
                    undoCleanupError = error.localizedDescription
                }
            }

            progress = 1
            stage = failed
                ? EagleLocalization.text(en: "Undo incomplete", es: "Deshacer incompleto")
                : EagleLocalization.text(en: "Change undone", es: "Cambio deshecho")
            isWorking = false
            lastResult = CompleteStyleRunResult(
                title: failed
                    ? EagleLocalization.text(en: "Could not undo everything", es: "No se pudo deshacer todo")
                    : EagleLocalization.text(en: "Previous style restored", es: "Volviste al estilo anterior"),
                message: (undoCleanupError.map { error in
                    EagleLocalization.text(
                        en: "The previous files were restored, but Eagle could not verify Undo cleanup. The active style remains recorded.",
                        es: "Se restauraron los archivos anteriores, pero Eagle no pudo verificar la limpieza de Deshacer. El estilo activo sigue registrado."
                    ) + " \(error)"
                } ?? (failed
                    ? EagleLocalization.text(en: "Some parts need another attempt. Eagle kept the snapshot.", es: "Algunas partes necesitan otro intento. Eagle conservó la instantánea.")
                    : EagleLocalization.text(en: "Eagle recovered the exact state from before the latest change.", es: "Eagle recuperó el estado exacto que existía antes del último cambio."))) +
                    (liveMessage.map { " \($0)" } ?? ""),
                components: results
            )
            _ = PosterBoardWriter.refreshCollections()
        }
    }

    func restoreGuardianCheckpoint(_ source: EagleGuardianRestoreSource) {
        guard !isWorking else { return }
        guard EagleAccessManager.shared.sbxready else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Eagle needs access", es: "Eagle necesita acceso"),
                message: EagleLocalization.text(
                    en: "Prepare access before restoring a recovery point.",
                    es: "Prepara el acceso antes de restaurar un punto de recuperación."
                ),
                components: [],
                failed: true
            )
            return
        }
        guard reserveMutations(passcode: false, card: false) != nil else { return }
        isWorking = true
        progress = 0
        stage = EagleLocalization.text(en: "Verifying recovery point", es: "Verificando punto de recuperación")
        lastResult = nil
        Task {
            do {
                let verified = try await EagleGuardianIO.shared.verify(source)
                guard EagleGuardianRecoveryCodec.matchesSource(source) else {
                    throw EagleGuardianError.unreadable
                }
                beginVerifiedGuardianRestore(verified.snapshot, title: verified.title)
            } catch {
                isWorking = false
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Checkpoint blocked", es: "Punto bloqueado"),
                    message: error.localizedDescription,
                    components: [],
                    failed: true
                )
            }
        }
    }

    private func beginVerifiedGuardianRestore(
        _ target: CompleteStyleUndoSnapshot, title checkpointTitle: String
    ) {
        let wallpaperReadError: String?
        if !target.installedWallpaperPaths.isEmpty ||
           !(target.wallpaperDirectoriesToRestore ?? []).isEmpty {
            do {
                _ = try wallpaperPathStorage.load()
                wallpaperReadError = nil
            }
            catch {
                wallpaperReadError = error.localizedDescription
            }
        } else {
            wallpaperReadError = nil
        }
        if let wallpaperReadError,
           target.passcodeFiles.isEmpty,
           target.cardFile == nil,
           target.changedLiveConfiguration != true {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Checkpoint blocked", es: "Punto bloqueado"),
                message: wallpaperReadError,
                components: [.init(component: .wallpaper, state: .failed, detail: wallpaperReadError)]
            )
            isWorking = false
            return
        }
        guard let reservations = reserveMutations(
            passcode: !target.passcodeFiles.isEmpty,
            card: target.cardFile != nil
        ) else {
            isWorking = false
            return
        }

        progress = 0
        stage = EagleLocalization.text(en: "Creating a recovery point", es: "Creando un punto de recuperación")
        lastResult = nil

        Task {
            defer { reservations.release() }
            var rescue = CompleteStyleUndoSnapshot(
                createdAt: Date(),
                previousActiveName: activeStyleName,
                previousActivePackID: activePackID,
                previousVisualPackID: activeVisualPackID,
                passcodeFiles: [],
                cardFile: nil,
                installedWallpaperPaths: [],
                changedComponents: []
            )
            rescue.transactionID = UUID()
            rescue.displayName = EagleLocalization.text(
                en: "Before restoring \(checkpointTitle)",
                es: "Antes de restaurar \(checkpointTitle)"
            )
            rescue.previousDockCapacity = EagleStoredThemeValues.dockUndoCapacity()
            rescue.previousIconThemeNames = IconThemeManager.shared.selectedThemeNames
            rescue.previousIconShape = IconThemeManager.shared.selectedIconShape.rawValue
            rescue.changedLiveConfiguration = target.changedLiveConfiguration

            do {
                if !target.passcodeFiles.isEmpty {
                    rescue.passcodeFiles = try CompletePasscodeStyleEngine.snapshot()
                    rescue.changedComponents.append(CompleteStyleComponent.passcode.rawValue)
                }
                if target.cardFile != nil {
                    rescue.cardFile = try CompleteCardStyleEngine.snapshot()
                    rescue.changedComponents.append(CompleteStyleComponent.card.rawValue)
                }
                let wallpaperTargets = wallpaperReadError == nil ? Array(Set(
                    target.installedWallpaperPaths + (target.wallpaperDirectoriesToRestore ?? [])
                )) : []
                if !wallpaperTargets.isEmpty {
                    let existing = wallpaperTargets.filter {
                        FileManager.default.fileExists(atPath: $0)
                    }
                    let absent = wallpaperTargets.filter { !existing.contains($0) }
                    rescue.wallpaperDirectoriesToRestore = existing
                    rescue.wallpaperFilesToRestore = try CompleteWallpaperStyleEngine.snapshotDescriptors(
                        paths: existing
                    )
                    rescue.installedWallpaperPaths = absent
                    rescue.changedComponents.append(CompleteStyleComponent.wallpaper.rawValue)
                }
                if target.changedLiveConfiguration == true {
                    rescue.changedComponents.append("homeScreen")
                }
                try CompleteStyleUndoStore.shared.begin(rescue)
                try await CompleteStyleUndoStore.shared.commit(rescue)
                canUndo = !rescue.changedComponents.isEmpty
            } catch {
                CompleteStyleUndoStore.shared.discardPending(ownedBy: rescue.transactionID)
                progress = 0
                stage = EagleLocalization.text(en: "Restore stopped", es: "Restauración detenida")
                isWorking = false
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Nothing was changed", es: "No se cambió nada"),
                    message: EagleLocalization.text(
                        en: "Eagle could not protect the current state, so the recovery point was not restored.",
                        es: "Eagle no pudo proteger el estado actual, así que no restauró el punto."
                    ),
                    components: [],
                    failed: true
                )
                return
            }

            var results: [CompleteStyleComponentResult] = []
            var wallpaperRecordReady = wallpaperReadError == nil
            if let wallpaperReadError {
                results.append(.init(component: .wallpaper, state: .failed, detail: wallpaperReadError))
            }
            stage = EagleLocalization.text(en: "Restoring verified files", es: "Restaurando archivos verificados")

            if !target.passcodeFiles.isEmpty {
                do {
                    let count = try CompletePasscodeStyleEngine.restoreSnapshot(target.passcodeFiles)
                    results.append(.init(
                        component: .passcode,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "Restored and verified \(count) passcode files",
                            es: "Se restauraron y verificaron \(count) archivos del código"
                        )
                    ))
                } catch {
                    results.append(.init(component: .passcode, state: .failed, detail: error.localizedDescription))
                }
            }
            progress = 0.34

            if let cardFile = target.cardFile {
                do {
                    try CompleteCardStyleEngine.restoreSnapshot(cardFile)
                    results.append(.init(
                        component: .card,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "Previous Wallet artwork restored",
                            es: "Se restauró el diseño anterior de Wallet"
                        )
                    ))
                } catch {
                    results.append(.init(component: .card, state: .failed, detail: error.localizedDescription))
                }
            }
            progress = 0.67

            if let directories = target.wallpaperDirectoriesToRestore,
               let files = target.wallpaperFilesToRestore,
               !directories.isEmpty && wallpaperRecordReady {
                do {
                    let count = try CompleteWallpaperStyleEngine.restoreDescriptors(
                        directories: directories,
                        files: files
                    )
                    try rememberWallpaperPaths(directories)
                    results.append(.init(
                        component: .wallpaper,
                        state: .applied,
                        detail: EagleLocalization.text(
                            en: "Rebuilt \(directories.count) wallpaper package(s) from \(count) verified files",
                            es: "Se reconstruyeron \(directories.count) fondo(s) desde \(count) archivos verificados"
                        )
                    ))
                } catch {
                    wallpaperRecordReady = false
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
            }

            if !target.installedWallpaperPaths.isEmpty && wallpaperRecordReady {
                let removal = CompleteWallpaperStyleEngine.removeTrackedDescriptors(
                    paths: target.installedWallpaperPaths
                )
                do {
                    try forgetWallpaperPaths(target.installedWallpaperPaths.filter {
                        !removal.unresolvedPaths.contains($0)
                    })
                    results.append(.init(
                        component: .wallpaper,
                        state: !removal.unresolvedPaths.isEmpty ? .failed
                            : (removal.removed > 0 ? .applied : .skipped),
                        detail: EagleLocalization.text(
                            en: !removal.unresolvedPaths.isEmpty
                                ? "Some parts need another attempt. Eagle kept the snapshot."
                                : (removal.removed > 0
                                    ? "Removed \(removal.removed) wallpaper addition(s) from that change"
                                    : "Those wallpaper additions were already absent"),
                            es: !removal.unresolvedPaths.isEmpty
                                ? "Algunas partes necesitan otro intento. Eagle conservó la instantánea."
                                : (removal.removed > 0
                                    ? "Se retiraron \(removal.removed) fondo(s) agregados por ese cambio"
                                    : "Esos fondos ya no estaban instalados")
                        )
                    ))
                } catch {
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
            }

            let liveResults: [EagleSceneComponentResult]
            let liveMessage: String
            if target.changedLiveConfiguration == true {
                liveResults = await EagleLiveConfigurationController.shared.applyForScene(
                    dockCapacity: target.previousDockCapacity,
                    iconThemeNames: target.previousIconThemeNames,
                    iconShapeRaw: target.previousIconShape,
                    applyIcons: target.previousIconThemeNames != nil || target.previousIconShape != nil
                )
                liveMessage = liveResults.map {
                    "\($0.component.localizedName): \($0.state.localizedName) — \($0.detail)"
                }.joined(separator: ". ")
            } else {
                liveResults = []
                liveMessage = EagleLocalization.text(
                    en: "Dock and icons were not part of this recovery point.",
                    es: "Dock e iconos no formaban parte de este punto."
                )
            }

            if wallpaperReadError == nil,
               (!target.installedWallpaperPaths.isEmpty ||
                !(target.wallpaperDirectoriesToRestore ?? []).isEmpty),
               !results.contains(where: { $0.component == .wallpaper && $0.state == .failed }) {
                do { _ = try wallpaperPathStorage.load() }
                catch {
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
            }
            let failed = results.contains { $0.state == .failed } ||
                liveResults.contains { $0.state != .applied }
            if !failed {
                setActiveStyle(
                    name: target.previousActiveName,
                    packID: target.previousActivePackID,
                    visualPackID: target.previousVisualPackID
                )
            }
            progress = 1
            stage = failed
                ? EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta")
                : EagleLocalization.text(en: "Checkpoint restored", es: "Punto restaurado")
            isWorking = false
            lastResult = CompleteStyleRunResult(
                title: failed
                    ? EagleLocalization.text(en: "Some files need another attempt", es: "Algunos archivos necesitan otro intento")
                    : EagleLocalization.text(en: "Restore complete", es: "Restauración terminada"),
                message: EagleLocalization.text(
                    en: "Eagle restored only files whose checkpoint passed verification. \(liveMessage)",
                    es: "Eagle restauró solo archivos cuyo punto pasó la verificación. \(liveMessage)"
                ),
                components: results,
                failed: failed
            )
            EagleGuardianStore.shared.refresh()
            _ = PosterBoardWriter.refreshCollections()
        }
    }

    func restoreOriginals() {
        guard !isWorking else { return }
        guard EagleAccessManager.shared.sbxready else {
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Eagle needs access", es: "Eagle necesita acceso"),
                message: EagleLocalization.text(en: "Prepare access before restoring.", es: "Prepara el acceso antes de restaurar."),
                components: [],
                failed: true
            )
            return
        }
        guard let reservations = reserveMutations(passcode: true, card: true) else { return }

        let trackedWallpapers: [String]?
        let wallpaperReadError: String?
        do {
            _ = try CompleteStyleRecoveryReads.validateLatestUndo()
        } catch {
            reservations.release()
            lastResult = CompleteStyleRunResult(
                title: EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta"),
                message: error.localizedDescription,
                components: [],
                failed: true
            )
            return
        }
        do {
            trackedWallpapers = try wallpaperPathStorage.load()
            wallpaperReadError = nil
        } catch {
            trackedWallpapers = nil
            wallpaperReadError = error.localizedDescription
        }

        isWorking = true
        progress = 0
        stage = EagleLocalization.text(en: "Restoring saved appearance", es: "Restaurando apariencia guardada")

        Task {
            defer { reservations.release() }
            var results: [CompleteStyleComponentResult] = []
            var passcodeCleanupUncertain = false

            do {
                let restored = try CompletePasscodeStyleEngine.restoreOriginals()
                let alreadyRestored: Bool
                if !restored, case .released = try EagleStylePasscodeMutationJournal.shared.load() {
                    alreadyRestored = true
                } else {
                    alreadyRestored = false
                }
                results.append(.init(
                    component: .passcode,
                    state: restored ? .applied : .skipped,
                    detail: restored
                        ? EagleLocalization.text(en: "Saved digit images restored", es: "Imágenes guardadas de los números restauradas")
                        : (alreadyRestored
                            ? EagleLocalization.text(en: "Saved digit images were already restored and verified", es: "Las imágenes guardadas de los números ya estaban restauradas y verificadas")
                            : EagleLocalization.text(en: "No passcode backup was available", es: "No había respaldo del código"))
                ))
            } catch let error as EagleStyleRecoveryReadError {
                lastResult = CompleteStyleRunResult(
                    title: EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta"),
                    message: error.localizedDescription,
                    components: [],
                    failed: true
                )
                isWorking = false
                return
            } catch CompleteStyleEngineError.passcodeOriginalCleanupFailed {
                passcodeCleanupUncertain = true
                results.append(.init(
                    component: .passcode,
                    state: .failed,
                    detail: CompleteStyleEngineError.passcodeOriginalCleanupFailed.localizedDescription
                ))
            } catch {
                results.append(.init(component: .passcode, state: .failed, detail: error.localizedDescription))
            }
            progress = 0.34

            do {
                let restored = try CompleteCardStyleEngine.restoreOriginal()
                results.append(.init(
                    component: .card,
                    state: restored ? .applied : .skipped,
                    detail: restored
                        ? EagleLocalization.text(en: "Saved card image restored", es: "Imagen guardada de la tarjeta restaurada")
                        : EagleLocalization.text(en: "No card backup was available", es: "No había respaldo de tarjeta")
                ))
            } catch {
                results.append(.init(component: .card, state: .failed, detail: error.localizedDescription))
            }
            progress = 0.67

            if let trackedWallpapers {
                do {
                    guard try wallpaperPathStorage.load() == trackedWallpapers else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let removal = CompleteWallpaperStyleEngine.removeTrackedDescriptors(paths: trackedWallpapers)
                    try forgetWallpaperPaths(trackedWallpapers.filter { !removal.unresolvedPaths.contains($0) })
                    results.append(.init(
                        component: .wallpaper,
                        state: !removal.unresolvedPaths.isEmpty ? .failed
                            : (removal.removed > 0 ? .applied : .skipped),
                        detail: !removal.unresolvedPaths.isEmpty
                            ? EagleLocalization.text(en: "Some parts need another attempt. Eagle kept the snapshot.", es: "Algunas partes necesitan otro intento. Eagle conservó la instantánea.")
                            : (removal.removed > 0
                                ? EagleLocalization.text(en: "Removed \(removal.removed) wallpapers added by Styles", es: "Se retiraron \(removal.removed) fondos agregados por Estilos")
                                : EagleLocalization.text(en: "No wallpapers were recorded", es: "No había fondos registrados"))
                    ))
                } catch {
                    results.append(.init(component: .wallpaper, state: .failed, detail: error.localizedDescription))
                }
            } else {
                results.append(.init(component: .wallpaper, state: .failed,
                                     detail: wallpaperReadError ?? CocoaError(.fileReadCorruptFile).localizedDescription))
            }
            var failed = results.contains { $0.state == .failed }
            var undoCleanupError: String?
            if !failed {
                do {
                    guard try wallpaperPathStorage.load().isEmpty else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    try wallpaperPathStorage.clear()
                } catch {
                    failed = true
                    if let index = results.lastIndex(where: { $0.component == .wallpaper }) {
                        results[index] = .init(component: .wallpaper, state: .failed,
                                               detail: error.localizedDescription)
                    }
                }
            }
            if !failed {
                do {
                    try CompleteStyleUndoStore.shared.clear()
                } catch {
                    failed = true
                    undoCleanupError = error.localizedDescription
                }
            }
            if !failed {
                setActiveStyle(name: nil, packID: nil, visualPackID: nil)
                canUndo = false
            }

            progress = 1
            stage = failed
                ? EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta")
                : EagleLocalization.text(en: "Restore completed", es: "Restauración completada")
            isWorking = false
            let resultMessage: String
            if passcodeCleanupUncertain {
                resultMessage = EagleLocalization.text(
                    en: "The digit images were restored, but cleanup of their recovery record needs another attempt. Eagle kept Undo. Card and wallpaper results are listed below.",
                    es: "Se restauraron las imágenes de los números, pero la limpieza del registro de recuperación necesita otro intento. Eagle conservó Deshacer. Los resultados de Tarjeta y fondos aparecen abajo."
                )
            } else if let undoCleanupError {
                resultMessage = EagleLocalization.text(
                    en: "Eagle could not verify Undo cleanup. The active style remains recorded.",
                    es: "Eagle no pudo verificar la limpieza de Deshacer. El estilo activo sigue registrado."
                ) + " \(undoCleanupError)"
            } else if failed {
                resultMessage = EagleLocalization.text(en: "Some parts need another attempt. Eagle kept the snapshot.", es: "Algunas partes necesitan otro intento. Eagle conservó la instantánea.")
            } else {
                resultMessage = EagleLocalization.text(en: "Eagle restored the available backups. You can restart the interface to see every change.", es: "Eagle restauró los respaldos disponibles. Puedes reiniciar la interfaz para ver todos los cambios.")
            }
            lastResult = CompleteStyleRunResult(
                title: failed
                    ? EagleLocalization.text(en: "Restore incomplete", es: "Restauración incompleta")
                    : EagleLocalization.text(en: "Restore complete", es: "Restauración terminada"),
                message: resultMessage,
                components: results,
                failed: failed
            )
            _ = PosterBoardWriter.refreshCollections()
        }
    }

    func clearResult() {
        lastResult = nil
    }

    func refreshUndoAvailability() {
        canUndo = CompleteStyleUndoStore.shared.hasSnapshot
    }

    func openWallpaperPicker() {
        _ = "com.apple.PosterBoard".withCString { launch_app($0) }
    }

    func clearDownloadedStyles() {
        guard CompleteStyleResourceCache.shared.clear() else {
            EagleNotifications.shared.show(
                title: EagleLocalization.text(en: "Downloads not fully cleared", es: "No se vaciaron todas las descargas"),
                message: EagleLocalization.text(
                    en: "Some style files could not be removed. Try clearing downloads again.",
                    es: "No se pudieron eliminar algunos archivos de Estilos. Intenta vaciar las descargas de nuevo."
                ),
                kind: .error
            )
            return
        }
    }

    private func passcodeImages(
        for pack: CompleteStylePack
    ) async throws -> (images: [String: Data], cameFromCache: Bool) {
        let cache = CompleteStyleResourceCache.shared
        let first = try await cache.resource(
            at: pack.passcodeURL,
            maximumSize: 50 * 1024 * 1024
        )
        do {
            return (try CompletePasscodeStyleEngine.images(from: first.data), first.cameFromCache)
        } catch where first.cameFromCache {
            if !cache.remove(pack.passcodeURL) {
                globallogger.log("(eagle.styles.cache) passcode retirement incomplete; refreshing from network")
            }
            let refreshed = try await cache.resource(
                at: pack.passcodeURL,
                maximumSize: 50 * 1024 * 1024,
                forceRefresh: true
            )
            return (try CompletePasscodeStyleEngine.images(from: refreshed.data), false)
        }
    }

    private func installWallpaper(
        _ pack: CompleteStylePack
    ) async throws -> (result: TendiesInstallResult, cameFromCache: Bool) {
        let cache = CompleteStyleResourceCache.shared
        let first = try await cache.resource(
            at: pack.wallpaperURL,
            maximumSize: TendiesInstaller.maximumCompressedSize
        )
        do {
            return (try TendiesInstaller.install(data: first.data, engine: EagleDarkSwordPosterBoardAccess()), first.cameFromCache)
        } catch where first.cameFromCache {
            if !cache.remove(pack.wallpaperURL) {
                globallogger.log("(eagle.styles.cache) wallpaper retirement incomplete; refreshing from network")
            }
            let refreshed = try await cache.resource(
                at: pack.wallpaperURL,
                maximumSize: TendiesInstaller.maximumCompressedSize,
                forceRefresh: true
            )
            return (try TendiesInstaller.install(data: refreshed.data, engine: EagleDarkSwordPosterBoardAccess()), false)
        }
    }

    private func setActiveStyle(name: String?, packID: String?, visualPackID: String?) {
        activeStyleName = name
        activePackID = packID
        activeVisualPackID = visualPackID
        activeStyleStorage.save(name: name, packID: packID, visualPackID: visualPackID)
    }

    private func rememberWallpaperPaths(_ paths: [String]) throws {
        try wallpaperPathStorage.remember(paths)
    }

    private func forgetWallpaperPaths(_ paths: [String]) throws {
        try wallpaperPathStorage.forget(paths)
    }
}

@MainActor
enum CompletePasscodeStyleEngine {
    private static let telephonyOptions = (8...15).reversed().map { "TelephonyUI-\($0)" }
    private static let maximumPasscodeImageBytes = 8 * 1024 * 1024

    static func basePath() -> String? {
        for version in telephonyOptions {
            let path = "/var/mobile/Library/Caches/\(version)"
            if hasAllDigits(targetPaths(in: path)) {
                return path
            }
        }
        // Newer cache generations are selected only when exactly one folder
        // has a bounded, complete and coherent PNG digit layout. Existing
        // snapshot and byte-for-byte preflight still run before any write.
        guard let candidate = EaglePasscodeTelephonyCache.uniqueNewerCache(),
              hasAllDigits(targetPaths(in: candidate)) else { return nil }
        return candidate
    }

    static func images(from data: Data) throws -> [String: Data] {
        guard data.count <= 50 * 1024 * 1024 else {
            throw CompleteStyleEngineError.passcodePackageTooLarge
        }
        let archive: ZipArchive
        do {
            archive = try ZipArchive(
                data: data,
                log: CurrentArchiveDiagnostics.log,
                maximumEntries: 4096
            )
        } catch ZipError.corruptArchive(let reason)
            where reason == "ZIP entry count exceeds the import limit" {
            throw CompleteStyleEngineError.passcodePackageTooLarge
        }
        var expandedBytes: UInt64 = 0
        for entry in archive.entries {
            let (next, overflow) = expandedBytes.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, next <= 128 * 1024 * 1024 else {
                throw CompleteStyleEngineError.passcodePackageTooLarge
            }
            expandedBytes = next
        }
        var result: [String: Data] = [:]

        for entry in archive.entries where !entry.isDirectory {
            let path = entry.path.replacingOccurrences(of: "\\", with: "/")
            let lower = path.lowercased()
            guard !lower.contains("__macosx/"),
                  ["png", "jpg", "jpeg"].contains((path as NSString).pathExtension.lowercased()),
                  let digit = digit(in: lower) else { continue }
            guard entry.uncompressedSize <= UInt64(maximumPasscodeImageBytes) else {
                throw CompleteStyleEngineError.passcodePackageTooLarge
            }
            result[digit] = try archive.extract(entry)
        }

        guard result.count == 10 else { throw CompleteStyleEngineError.incompletePasscode }
        return result
    }

    static func snapshot() throws -> [CompleteStyleFileSnapshot] {
        guard let basePath = basePath() else {
            throw CompleteStyleEngineError.passcodeUnavailable
        }
        let paths = targetPaths(in: basePath).values.flatMap { $0 }
        guard !paths.isEmpty else {
            throw CompleteStyleEngineError.undoPreparationFailed(
                EagleLocalization.text(en: "the passcode", es: "el código")
            )
        }

        return try paths.map { path in
            guard let data = read(path, maximumSize: 8 * 1024 * 1024), !data.isEmpty else {
                throw CompleteStyleEngineError.undoPreparationFailed(
                    EagleLocalization.text(en: "the passcode", es: "el código")
                )
            }
            return CompleteStyleFileSnapshot(path: path, data: data)
        }
    }

    static func currentPreviewImages() -> [String: UIImage] {
        guard let basePath = basePath() else { return [:] }
        let targets = targetPaths(in: basePath)
        var result: [String: UIImage] = [:]
        for digit in (0...9).map(String.init) {
            guard let path = targets[digit]?.first,
                  let data = read(path, maximumSize: 8 * 1024 * 1024),
                  let image = UIImage(data: data) else { continue }
            result[digit] = image
        }
        return result
    }

    static func restoreSnapshot(_ files: [CompleteStyleFileSnapshot]) throws -> Int {
        guard !files.isEmpty,
              files.allSatisfy({
                  !$0.path.isEmpty && !$0.data.isEmpty &&
                  $0.data.count <= maximumPasscodeImageBytes
              }),
              Set(files.map(\.path)).count == files.count else {
            throw CompleteStyleEngineError.undoPreparationFailed(
                EagleLocalization.text(en: "the passcode", es: "el código")
            )
        }
        // Undo and Guardian payloads are app-owned files, not authority to
        // write an arbitrary absolute path. Check every target before the
        // first system write, including snapshots from older Eagle versions.
        guard let basePath = basePath() else { throw CompleteStyleEngineError.passcodeUnavailable }
        let currentTargets = Set(targetPaths(in: basePath).values.flatMap { $0 })
        guard !currentTargets.isEmpty,
              files.allSatisfy({ currentTargets.contains($0.path) }) else {
            throw CompleteStyleEngineError.unsafeRecoveryTarget
        }
        try rearmReleasedOriginalsIfNeeded(currentTargets: currentTargets)
        // Undo, Guardian and Restore all use this writer. Publish the mutation
        // receipt before the first attempted overwrite, including rollback
        // paths reached through an earlier Apply.
        let journal = EagleStylePasscodeMutationJournal.shared
        do {
            try journal.markActive()
        } catch {
            throw CompleteStyleEngineError.passcodeSafetyRecordFailed
        }
        var restored = 0
        for file in files {
            let result = EagleAccessManager.shared.overwriteFile(target: file.path, data: file.data)
            guard result.ok else {
                throw CompleteStyleEngineError.undoWriteFailed(result.message)
            }
            guard read(file.path, maximumSize: 8 * 1024 * 1024) == file.data else {
                throw CompleteStyleEngineError.passcodeVerificationFailed
            }
            restored += 1
        }
        return restored
    }

    private static func rearmReleasedOriginalsIfNeeded(currentTargets: Set<String>) throws {
        // A completed Styles Restore removes its original file after recording
        // the restored hashes. Guardian or Undo may later reintroduce a prior
        // theme. A retained backup must match the release receipt. If no
        // backup remains, only matching current digits may seed a new one.
        // Complete this verification before publishing an active mutation.
        let journal = EagleStylePasscodeMutationJournal.shared
        do {
            guard case .released(let entries) = try journal.load() else { return }
            guard Set(entries.map(\.path)) == currentTargets else {
                throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
            }
            let originals: [CompleteStyleFileSnapshot]
            let savedOriginalWasAbsent: Bool
            if let saved = try CompletePasscodeOriginalStore.shared.load() {
                originals = saved
                savedOriginalWasAbsent = false
            } else {
                savedOriginalWasAbsent = true
                guard journal.matchesReleased(entries, read: { read($0, maximumSize: $1) }) else {
                    throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
                }
                originals = try entries.map { entry in
                    guard let data = read(entry.path, maximumSize: entry.byteCount),
                          data.count == entry.byteCount else {
                        throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
                    }
                    return CompleteStyleFileSnapshot(path: entry.path, data: data)
                }
            }
            guard Set(try journal.validateReleasePayload(originals: originals)) == Set(entries) else {
                throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
            }
            try CompletePasscodeOriginalStore.shared.saveIfNeeded(
                originals, requireDurableExisting: true
            )
            guard try CompletePasscodeOriginalStore.shared.load().map({
                Set(try journal.validateReleasePayload(originals: $0)) == Set(entries)
            }) == true else {
                throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
            }
            if savedOriginalWasAbsent,
               !journal.matchesReleased(entries, read: { read($0, maximumSize: $1) }) {
                throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
            }
        } catch let error as CompleteStyleEngineError {
            throw error
        } catch {
            throw CompleteStyleEngineError.passcodeSafetyRecordFailed
        }
    }

    static func apply(
        images: [String: Data],
        rollbackFiles: [CompleteStyleFileSnapshot],
        fileAccess suppliedAccess: EaglePasscodeFileAccess? = nil
    ) throws -> Int {
        let fileAccess = suppliedAccess ?? .live
        guard let basePath = basePath() else { throw CompleteStyleEngineError.passcodeUnavailable }
        let targets = targetPaths(in: basePath)
        guard hasAllDigits(targets) else { throw CompleteStyleEngineError.passcodeTargetsIncomplete }
        guard (0...9).allSatisfy({ images[String($0)]?.isEmpty == false }) else {
            throw CompleteStyleEngineError.incompletePasscode
        }
        guard images.values.allSatisfy({ $0.count <= maximumPasscodeImageBytes }) else {
            throw CompleteStyleEngineError.passcodePackageTooLarge
        }

        guard rollbackFiles.allSatisfy({ !$0.path.isEmpty && !$0.data.isEmpty }),
              Set(rollbackFiles.map(\.path)).count == rollbackFiles.count else {
            throw CompleteStyleEngineError.passcodeOriginalBackupFailed
        }
        let rollbackByPath = Dictionary(uniqueKeysWithValues: rollbackFiles.map { ($0.path, $0.data) })
        let targetPaths = targets.values.flatMap { $0 }
        guard Set(targetPaths).count == targetPaths.count,
              Set(targetPaths) == Set(rollbackByPath.keys),
              targetPaths.allSatisfy({ path in
                  fileAccess.read(path, maximumPasscodeImageBytes) == rollbackByPath[path]
              }) else {
            throw CompleteStyleEngineError.passcodeSnapshotChanged
        }
        do {
            try EagleStylePasscodeMutationJournal.shared.markActive()
        } catch {
            throw CompleteStyleEngineError.passcodeSafetyRecordFailed
        }
        var writtenPaths: [String] = []
        var applied = 0

        do {
            for digit in (0...9).map(String.init) {
                guard let image = images[digit] else {
                    throw CompleteStyleEngineError.incompletePasscode
                }
                guard let digitTargets = targets[digit], !digitTargets.isEmpty else {
                    throw CompleteStyleEngineError.passcodeTargetsIncomplete
                }

                for path in digitTargets {
                    // A failed overwrite may already have changed some bytes.
                    // Include the attempted target in rollback before writing.
                    guard rollbackByPath[path] != nil else {
                        throw CompleteStyleEngineError.passcodeOriginalBackupFailed
                    }
                    writtenPaths.append(path)
                    let result = fileAccess.write(path, image)
                    guard result.ok else {
                        throw CompleteStyleEngineError.passcodeWriteFailed(result.message)
                    }
                    guard fileAccess.read(path, 8 * 1024 * 1024) == image else {
                        throw CompleteStyleEngineError.passcodeVerificationFailed
                    }
                    applied += 1
                }
            }
        } catch {
            guard rollback(writtenPaths, using: rollbackByPath, fileAccess: fileAccess) else {
                throw CompleteStyleEngineError.passcodeRecoveryUnverified
            }
            throw error
        }

        guard applied >= 10 else {
            guard rollback(writtenPaths, using: rollbackByPath, fileAccess: fileAccess) else {
                throw CompleteStyleEngineError.passcodeRecoveryUnverified
            }
            throw CompleteStyleEngineError.passcodeTargetsIncomplete
        }
        return applied
    }

    static func restoreOriginals() throws -> Bool {
        if let originals = try CompletePasscodeOriginalStore.shared.load(), !originals.isEmpty {
            let releaseEntries: [EagleStylePasscodeMutationJournal.Entry]
            do {
                releaseEntries = try EagleStylePasscodeMutationJournal.shared
                    .validateReleasePayload(originals: originals)
            } catch {
                throw CompleteStyleEngineError.passcodeSafetyRecordFailed
            }
            _ = try restoreSnapshot(originals)
            do {
                try EagleStylePasscodeMutationJournal.shared.markReleased(entries: releaseEntries)
                try CompletePasscodeOriginalStore.shared.clear()
            } catch {
                // Digit writes already passed readback. The original file may
                // remain or have been removed; keep Undo and report uncertain
                // cleanup while Card and wallpaper restoration continue.
                throw CompleteStyleEngineError.passcodeOriginalCleanupFailed
            }
            return true
        }

        switch try EagleStylePasscodeMutationJournal.shared.load() {
        case .active:
            throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
        case .released(let entries):
            guard let currentBase = basePath(),
                  Set(entries.map(\.path)) ==
                    Set(targetPaths(in: currentBase).values.flatMap { $0 }),
                  EagleStylePasscodeMutationJournal.shared.matchesReleased(entries, read: {
                read($0, maximumSize: $1)
            }) else {
                throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
            }
            // A prior Restore was verified, and no Styles writer has run
            // since. The direct backup may still be a historical theme.
            return false
        case .absent:
            break
        }

        // Guardian and Undo can reintroduce a themed digit after the Styles
        // original record was cleared or lost. The direct backup may itself
        // contain themed bytes, so its presence cannot prove this Restore
        // returns to the state before Styles. Keep Undo and report the gap.
        let latest = try CompleteStyleRecoveryReads.validateLatestUndo()
        if latest?.changedComponents.contains(CompleteStyleComponent.passcode.rawValue) == true {
            throw CompleteStyleEngineError.passcodeOriginalMissingAfterChange
        }

        guard let basePath = basePath() else { return false }
        let targets = targetPaths(in: basePath).values.flatMap { $0 }
        guard targets.contains(where: EaglePasscodeThemeManager.shared.hasBackup(targetPath:)) else {
            return false
        }
        try EaglePasscodeThemeManager.shared.restoreAll(basePath: basePath)
        return true
    }

    private static func targetPaths(in basePath: String) -> [String: [String]] {
        var files: [String] = []
        if let enumerator = FileManager.default.enumerator(atPath: basePath) {
            for case let file as String in enumerator {
                files.append("\(basePath)/\(file)")
            }
        }

        if files.isEmpty {
            files = vfsFiles(in: basePath)
        }

        var result: [String: [String]] = [:]
        for path in files where path.lowercased().hasSuffix(".png") {
            if let digit = digit(in: path.lowercased()) {
                result[digit, default: []].append(path)
            }
        }
        return result.mapValues { Array(Set($0)).sorted() }
    }

    private static func hasAllDigits(_ targets: [String: [String]]) -> Bool {
        (0...9).allSatisfy { !(targets[String($0)] ?? []).isEmpty }
    }

    private static func vfsFiles(in root: String) -> [String] {
        let mgr = EagleAccessManager.shared
        guard mgr.vfsready else { return [] }

        var pending: [(path: String, depth: Int)] = [(root, 0)]
        var visited = Set<String>()
        var files: [String] = []

        while let current = pending.popLast(),
              visited.count < 1_024 {
            guard visited.insert(current.path).inserted,
                  let entries = mgr.vfslistdir(path: current.path) else { continue }

            for entry in entries where entry.name != "." && entry.name != ".." {
                let path = "\(current.path)/\(entry.name)"
                if entry.isDir, current.depth < 6 {
                    pending.append((path, current.depth + 1))
                } else if !entry.isDir {
                    files.append(path)
                }
            }
        }
        return files
    }

    private static func rollback(
        _ paths: [String],
        using originals: [String: Data],
        fileAccess: EaglePasscodeFileAccess
    ) -> Bool {
        var recovered = true
        for path in paths.reversed() {
            guard let original = originals[path] else {
                recovered = false
                EagleAccessManager.shared.logmsg("(styles) passcode rollback missing original: \(path)")
                continue
            }
            let result = fileAccess.write(path, original)
            let restored = fileAccess.read(path, 8 * 1024 * 1024) == original
            if !result.ok || !restored {
                recovered = false
                EagleAccessManager.shared.logmsg("(styles) passcode rollback unverified: \(path) · \(result.message)")
            }
        }
        return recovered
    }

    private static func read(_ path: String, maximumSize: Int) -> Data? {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
            return data.count <= maximumSize ? data : nil
        }
        return EagleAccessManager.shared.vfsready
            ? EagleAccessManager.shared.vfsread(path: path, maxSize: maximumSize)
            : nil
    }

    private static func digit(in lower: String) -> String? {
        EaglePasscodeDigitFilename.digit(in: lower)
    }
}

@MainActor
enum CompleteCardStyleEngine {
    private struct CardTarget {
        let imagePath: String
        let directoryPath: String
    }

    private static let cardRoots = [
        "/var/mobile/Library/Passes/Cards",
        "/private/var/mobile/Library/Passes/Cards",
        "/var/mobile/Library/Passes/Passes/Cards",
        "/private/var/mobile/Library/Passes/Passes/Cards"
    ]

    private static let fileNames = [
        "cardBackground@2x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined-watch@2x.png"
    ]

    static func hasCompatibleCard() -> Bool {
        firstCard() != nil
    }

    static func snapshot() throws -> CompleteStyleFileSnapshot {
        guard let card = firstCard() else { throw CompleteStyleEngineError.cardUnavailable }
        guard let data = read(card.imagePath, maximumSize: 20 * 1024 * 1024) else {
            throw CompleteStyleEngineError.undoPreparationFailed("la tarjeta")
        }
        return CompleteStyleFileSnapshot(path: card.imagePath, data: data)
    }

    static func restoreSnapshot(_ file: CompleteStyleFileSnapshot) throws {
        guard let card = cardTarget(forSnapshotPath: file.path) else {
            throw CompleteStyleEngineError.unsafeRecoveryTarget
        }
        try verifiedWrite(file.data, to: file.path)
        clearCache(for: card)
    }

    private static func cardTarget(forSnapshotPath path: String) -> CardTarget? {
        for root in cardRoots where path.hasPrefix(root + "/") {
            let suffix = path.dropFirst(root.count + 1)
            let components = suffix.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...3).contains(components.count),
                  let name = components.last,
                  fileNames.contains(String(name)),
                  components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                return nil
            }
            var parent = root
            var info = stat()
            // The system Card root can be an OS-managed alias. Match the
            // existing Card discovery there, then reject links introduced
            // inside that root by a saved recovery path.
            var rootIsDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: parent, isDirectory: &rootIsDirectory),
                  rootIsDirectory.boolValue else { return nil }
            for part in components.dropLast() {
                guard !part.hasPrefix(".") else { return nil }
                parent += "/" + String(part)
                guard Darwin.lstat(parent, &info) == 0,
                      info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return nil }
            }
            guard Darwin.lstat(path, &info) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_nlink == 1 else { return nil }
            return CardTarget(imagePath: path, directoryPath: parent)
        }
        return nil
    }

    static func previewImage(pack: CompleteStylePack) -> UIImage? {
        guard let data = renderCard(pack: pack) else { return nil }
        return UIImage(data: data)
    }

    static func currentPreviewImage() -> UIImage? {
        guard let card = firstCard(),
              let data = read(card.imagePath, maximumSize: 20 * 1024 * 1024) else {
            return nil
        }
        return UIImage(data: data)
    }

    static func apply(pack: CompleteStylePack) throws {
        guard let imageData = renderCard(pack: pack) else {
            throw CompleteStyleEngineError.cardImageFailed
        }
        try apply(imageData: imageData)
    }

    static func apply(imageData: Data) throws {
        guard let card = firstCard() else { throw CompleteStyleEngineError.cardUnavailable }
        guard let image = UIImage(data: imageData), image.size.width > 0, image.size.height > 0 else {
            throw CompleteStyleEngineError.cardImageFailed
        }

        let backup = card.imagePath + ".backup"
        let backupService = EagleWalletCardBackupService(files: cardFiles)
        guard backupService.saveIfMissing(
            source: card.imagePath, backup: backup, maximumSize: 20 * 1024 * 1024
        ) != .failed,
            let backupData = backupService.readVerifiedBackup(path: backup, maximumSize: 20 * 1024 * 1024),
            UIImage(data: backupData) != nil else {
            throw CompleteStyleEngineError.cardBackupFailed
        }

        try verifiedWrite(imageData, to: card.imagePath)
        clearCache(for: card)
    }

    static func restoreOriginal() throws -> Bool {
        guard let card = firstCard() else { return false }
        let backup = card.imagePath + ".backup"
        let files = cardFiles
        guard FileManager.default.fileExists(atPath: backup) ||
            (files.vfsReady() && files.vfsFileSize(backup) >= 0) else { return false }
        guard let data = EagleWalletCardBackupService(files: files).readVerifiedBackup(
            path: backup, maximumSize: 20 * 1024 * 1024
        ), UIImage(data: data) != nil else { throw CompleteStyleEngineError.cardBackupFailed }
        try verifiedWrite(data, to: card.imagePath)
        clearCache(for: card)
        return true
    }

    private static func firstCard() -> CardTarget? {
        for root in cardRoots {
            if let found = findCard(in: root, depth: 0) { return found }
        }
        return nil
    }

    private static func findCard(in directory: String, depth: Int) -> CardTarget? {
        guard depth <= 2,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return nil
        }

        for fileName in fileNames where entries.contains(fileName) {
            return CardTarget(
                imagePath: (directory as NSString).appendingPathComponent(fileName),
                directoryPath: directory
            )
        }

        for entry in entries where !entry.hasPrefix(".") {
            let nested = (directory as NSString).appendingPathComponent(entry)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: nested, isDirectory: &isDirectory),
               isDirectory.boolValue,
               let found = findCard(in: nested, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private static func renderCard(pack: CompleteStylePack) -> Data? {
        let size = CGSize(width: 1016, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let image = renderer.image { context in
            let cg = context.cgContext
            let colors = pack.tones.map { $0.uiColor.cgColor } as CFArray
            let locations: [CGFloat] = [0, 0.56, 1]
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: locations
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            drawMotif(pack.motif, in: CGRect(origin: .zero, size: size), context: cg, accent: pack.tertiary.uiColor)

            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.14).cgColor)
            cg.setLineWidth(2)
            cg.stroke(CGRect(x: 22, y: 22, width: size.width - 44, height: size.height - 44))

            let shine = UIBezierPath()
            shine.move(to: CGPoint(x: -80, y: 100))
            shine.addLine(to: CGPoint(x: size.width * 0.74, y: -40))
            shine.addLine(to: CGPoint(x: size.width * 0.43, y: size.height + 40))
            shine.close()
            UIColor.white.withAlphaComponent(0.035).setFill()
            shine.fill()
        }
        return image.pngData()
    }

    private static func drawMotif(
        _ motif: CompleteStyleMotif,
        in rect: CGRect,
        context: CGContext,
        accent: UIColor
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)

        switch motif {
        case .orbit:
            context.setStrokeColor(accent.withAlphaComponent(0.28).cgColor)
            for index in 0..<5 {
                let inset = CGFloat(index * 54)
                context.setLineWidth(index == 0 ? 7 : 2)
                context.strokeEllipse(in: CGRect(x: rect.width * 0.57 - inset / 2, y: -180 + inset / 2, width: 620 - inset, height: 620 - inset))
            }
        case .ribbons:
            for index in 0..<4 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: -80, y: 130 + CGFloat(index * 92)))
                path.addCurve(
                    to: CGPoint(x: rect.width + 80, y: 80 + CGFloat(index * 110)),
                    controlPoint1: CGPoint(x: rect.width * 0.28, y: 420 + CGFloat(index * 20)),
                    controlPoint2: CGPoint(x: rect.width * 0.68, y: -80 + CGFloat(index * 80))
                )
                accent.withAlphaComponent(0.11 + CGFloat(index) * 0.035).setStroke()
                path.lineWidth = 28 - CGFloat(index * 4)
                path.stroke()
            }
        case .grid:
            context.setStrokeColor(accent.withAlphaComponent(0.16).cgColor)
            context.setLineWidth(1)
            for x in stride(from: CGFloat(0), through: rect.width, by: 64) {
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x, y: rect.height))
            }
            for y in stride(from: CGFloat(0), through: rect.height, by: 64) {
                context.move(to: CGPoint(x: 0, y: y))
                context.addLine(to: CGPoint(x: rect.width, y: y))
            }
            context.strokePath()
        case .prism:
            for index in 0..<7 {
                let width = CGFloat(240 + index * 34)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: rect.width - CGFloat(index * 62), y: -60))
                path.addLine(to: CGPoint(x: rect.width + 80, y: width * 0.52))
                path.addLine(to: CGPoint(x: rect.width - width * 0.42, y: width))
                path.close()
                accent.withAlphaComponent(0.035 + CGFloat(index) * 0.018).setFill()
                path.fill()
            }
        case .bubbles:
            for index in 0..<10 {
                let diameter = CGFloat(48 + (index % 4) * 38)
                let x = CGFloat((index * 137) % 940)
                let y = CGFloat((index * 83) % 560)
                context.setFillColor(accent.withAlphaComponent(0.06 + CGFloat(index % 3) * 0.035).cgColor)
                context.fillEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
            }
        case .circuit:
            context.setStrokeColor(accent.withAlphaComponent(0.25).cgColor)
            context.setFillColor(accent.withAlphaComponent(0.55).cgColor)
            context.setLineWidth(3)
            for index in 0..<7 {
                let y = CGFloat(90 + index * 72)
                context.move(to: CGPoint(x: 60, y: y))
                context.addLine(to: CGPoint(x: 240 + CGFloat(index * 42), y: y))
                context.addLine(to: CGPoint(x: 300 + CGFloat(index * 42), y: y - 34))
                context.addLine(to: CGPoint(x: rect.width - 50, y: y - 34))
                context.strokePath()
                context.fillEllipse(in: CGRect(x: rect.width - 56, y: y - 40, width: 12, height: 12))
            }
        }
    }

    private static var cardFiles: EagleWalletCardFileAccess {
        let manager = EagleAccessManager.shared
        return EagleWalletCardFileAccess(
            vfsReady: { manager.sbxready || manager.vfsready },
            vfsRead: { path, maximumSize in
                manager.vfsread(path: path, maxSize: maximumSize)
            },
            vfsWrite: { path, data in
                manager.overwriteFile(target: path, data: data).ok
            },
            vfsFileSize: { manager.vfssize(path: $0) }
        )
    }

    private static func read(_ path: String, maximumSize: Int) -> Data? {
        cardFiles.readCompletePreferLocal(path: path, maximumSize: maximumSize)
    }

    private static func verifiedWrite(_ desired: Data, to path: String) throws {
        let maximumSize = 20 * 1024 * 1024
        guard !desired.isEmpty, desired.count <= maximumSize,
              let previous = read(path, maximumSize: maximumSize) else {
            throw CompleteStyleEngineError.cardWriteFailed(EagleLocalization.text(
                en: "The current card design could not be read. No changes were made.",
                es: "No se pudo leer el diseño actual de la tarjeta. No se realizó ningún cambio."
            ))
        }
        let files = cardFiles
        let manager = EagleAccessManager.shared
        let outcome = EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { manager.overwriteFile(target: path, data: $0).ok },
            read: { files.readCompletePreferLocal(path: path, maximumSize: maximumSize) }
        )
        guard outcome == .applied || outcome == .alreadyDesired else {
            throw CompleteStyleEngineError.cardWriteFailed(EagleLocalization.text(
                en: "The card write could not be verified. The saved card backup is kept.",
                es: "No se pudo verificar la escritura de la tarjeta. Se conserva la copia guardada de la tarjeta."
            ))
        }
    }

    private static func clearCache(for card: CardTarget) {
        let cache = card.directoryPath.lowercased().hasSuffix(".pkpass")
            ? String(card.directoryPath.dropLast("pkpass".count)) + "cache"
            : card.directoryPath + ".cache"
        try? FileManager.default.removeItem(atPath: cache)
    }
}

enum CompleteWallpaperStyleEngine {
    struct RemovalReport {
        let removed: Int
        let unresolvedPaths: [String]
    }

    static func snapshotDescriptors(paths: [String]) throws -> [CompleteStyleFileSnapshot] {
        guard let containerID = EaglePosterBoardUUID.discoverAndSave() else {
            throw EagleGuardianError.unsafeSnapshot
        }
        var result: [CompleteStyleFileSnapshot] = []
        var totalBytes = 0

        for path in paths {
            guard let safeRoot = safeDescriptorRootPath(path, containerID: containerID) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            let root = URL(fileURLWithPath: safeRoot, isDirectory: true)
            guard FileManager.default.fileExists(atPath: safeRoot) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            var enumerationFailed = false
            guard let enumerator = FileManager.default.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                    options: [],
                    errorHandler: { _, _ in enumerationFailed = true; return false }
                  ) else { throw EagleGuardianError.unsafeSnapshot }

            for case let fileURL as URL in enumerator {
                let values = try fileURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
                )
                guard values.isSymbolicLink != true,
                      let actualPath = canonicalDescriptorPath(fileURL.path),
                      actualPath.hasPrefix(safeRoot + "/"),
                      hasNoSymbolicLinkComponents(
                        actualPath,
                        leaf: values.isDirectory == true ? .directory : .regularFile
                      ) else {
                    throw EagleGuardianError.unsafeSnapshot
                }
                if values.isDirectory == true { continue }
                guard values.isRegularFile == true, result.count < 512,
                      let size = values.fileSize,
                      size > 0, size <= 64 * 1024 * 1024,
                      totalBytes <= 192 * 1024 * 1024 - size else {
                    throw EagleGuardianError.unsafeSnapshot
                }
                // Resource values are only an early rejection. Read the same
                // verified inode through directory descriptors in case the
                // pathname changes before the payload is opened.
                let data = try readDescriptorFile(
                    at: fileURL.path,
                    expectedBytes: size,
                    maximumBytes: min(64 * 1024 * 1024, 192 * 1024 * 1024 - totalBytes),
                    mapped: true
                )
                guard !data.isEmpty, data.count <= 64 * 1024 * 1024,
                      totalBytes <= 192 * 1024 * 1024 - data.count else {
                    throw EagleGuardianError.unsafeSnapshot
                }
                totalBytes += data.count
                result.append(.init(path: fileURL.standardizedFileURL.path, data: data))
            }
            guard !enumerationFailed else { throw EagleGuardianError.unsafeSnapshot }
        }
        return result
    }

    static func restoreDescriptors(
        directories: [String],
        files: [CompleteStyleFileSnapshot]
    ) throws -> Int {
        guard directories.count <= 512, files.count <= 512 else {
            throw EagleGuardianError.unsafeSnapshot
        }
        guard let containerID = EaglePosterBoardUUID.discoverAndSave() else {
            throw EagleGuardianError.unsafeSnapshot
        }
        var safeRoots: [String] = []
        for directory in directories {
            guard let safeRoot = safeDescriptorRootPath(directory, containerID: containerID) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            safeRoots.append(safeRoot)
        }
        guard Set(safeRoots).count == safeRoots.count,
              !safeRoots.contains(where: { root in
                safeRoots.contains(where: { other in other != root && root.hasPrefix(other + "/") })
              }) else {
            throw EagleGuardianError.unsafeSnapshot
        }
        var safeFiles: [String] = []
        var seenFiles: Set<String> = []
        var totalBytes = 0
        for file in files {
            guard let safePath = canonicalDescriptorPath(file.path),
                  safeRoots.contains(where: { safePath.hasPrefix($0 + "/") }),
                  hasNoSymbolicLinkComponents(safePath, leaf: .regularFile),
                  !file.data.isEmpty,
                  file.data.count <= 64 * 1024 * 1024,
                  totalBytes <= 192 * 1024 * 1024 - file.data.count,
                  seenFiles.insert(safePath).inserted else {
                throw EagleGuardianError.unsafeSnapshot
            }
            totalBytes += file.data.count
            safeFiles.append(safePath)
        }
        guard !safeFiles.contains(where: { path in
            safeFiles.contains(where: { other in other != path && path.hasPrefix(other + "/") })
        }) else { throw EagleGuardianError.unsafeSnapshot }

        guard safeRoots.allSatisfy({
            safeDescriptorRootPath($0, containerID: containerID) != nil && hasNoSymbolicLinksBelowRoot($0)
        }) else { throw EagleGuardianError.unsafeSnapshot }

        for root in safeRoots {
            guard safeDescriptorRootPath(root, containerID: containerID) != nil,
                  hasNoSymbolicLinksBelowRoot(root) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            if FileManager.default.fileExists(atPath: root) {
                try FileManager.default.removeItem(atPath: root)
            }
            guard safeDescriptorRootPath(root, containerID: containerID) != nil else {
                throw EagleGuardianError.unsafeSnapshot
            }
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: root, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        var restored = 0
        for (file, safePath) in zip(files, safeFiles) {
            guard hasNoSymbolicLinkComponents(safePath, leaf: .regularFile) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            let url = URL(fileURLWithPath: safePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            guard hasNoSymbolicLinkComponents(safePath, leaf: .regularFile) else {
                throw EagleGuardianError.unsafeSnapshot
            }
            try file.data.write(to: url, options: .atomic)
            guard hasNoSymbolicLinkComponents(safePath, leaf: .regularFile),
                  let verification = try? readDescriptorFile(
                    at: url.path,
                    expectedBytes: file.data.count,
                    maximumBytes: file.data.count,
                    mapped: false
                  ), verification == file.data else {
                throw EagleGuardianError.integrity
            }
            restored += 1
        }
        return restored
    }

    static func removeTrackedDescriptors(
        paths: [String],
        remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) -> RemovalReport {
        guard let containerID = EaglePosterBoardUUID.discoverAndSave() else {
            return RemovalReport(removed: 0, unresolvedPaths: paths)
        }
        var removed = 0
        var unresolvedPaths: [String] = []
        for path in paths {
            guard let safeRoot = safeDescriptorRootPath(path, containerID: containerID),
                  hasNoSymbolicLinksBelowRoot(safeRoot) else {
                unresolvedPaths.append(path)
                continue
            }
            let url = URL(fileURLWithPath: safeRoot, isDirectory: true)
            do {
                try remove(url)
                removed += 1
            } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                continue
            } catch {
                unresolvedPaths.append(path)
                EagleAccessManager.shared.logmsg("(styles) could not remove wallpaper descriptor: \(error.localizedDescription)")
            }
        }
        return RemovalReport(removed: removed, unresolvedPaths: unresolvedPaths)
    }

    private enum DescriptorLeaf {
        case directory
        case regularFile
    }

    /// Open every directory component without following links, then read the
    /// leaf from the same parent descriptor used to observe its identity.
    private static func readDescriptorFile(
        at path: String, expectedBytes: Int, maximumBytes: Int, mapped: Bool
    ) throws -> Data {
        guard let canonical = canonicalDescriptorPath(path),
              expectedBytes > 0, maximumBytes > 0,
              expectedBytes <= maximumBytes else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let components = canonical.split(separator: "/")
        guard let leaf = components.last else { throw EagleGuardianError.unsafeSnapshot }
        var directory = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw EagleGuardianError.unsafeSnapshot }
        defer { _ = Darwin.close(directory) }
        for component in components.dropLast() {
            let next = String(component).withCString {
                Darwin.openat(directory, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            }
            guard next >= 0 else { throw EagleGuardianError.unsafeSnapshot }
            _ = Darwin.close(directory)
            directory = next
        }

        var observed = stat()
        let observedResult = String(leaf).withCString {
            Darwin.fstatat(directory, $0, &observed, AT_SYMLINK_NOFOLLOW)
        }
        guard observedResult == 0,
              (observed.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              observed.st_size == expectedBytes else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let descriptor = String(leaf).withCString {
            Darwin.openat(directory, $0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else { throw EagleGuardianError.unsafeSnapshot }
        defer { _ = Darwin.close(descriptor) }
        var opened = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              (opened.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              opened.st_dev == observed.st_dev,
              opened.st_ino == observed.st_ino,
              opened.st_size == observed.st_size else {
            throw EagleGuardianError.unsafeSnapshot
        }
        let data = try mapped
            ? EagleBoundedDownloadedData.readMapped(descriptor: descriptor, maximumBytes: maximumBytes)
            : EagleBoundedDownloadedData.read(descriptor: descriptor, maximumBytes: maximumBytes)
        var after = stat()
        var named = stat()
        var absolute = stat()
        guard data.count == expectedBytes,
              Darwin.fstat(descriptor, &after) == 0,
              String(leaf).withCString({ Darwin.fstatat(directory, $0, &named, AT_SYMLINK_NOFOLLOW) }) == 0,
              Darwin.lstat(canonical, &absolute) == 0,
              hasNoSymbolicLinkComponents(canonical, leaf: .regularFile),
              [after, named, absolute].allSatisfy({ candidate in
                  (candidate.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) &&
                  candidate.st_dev == opened.st_dev && candidate.st_ino == opened.st_ino &&
                  candidate.st_size == opened.st_size &&
                  candidate.st_mtimespec.tv_sec == opened.st_mtimespec.tv_sec &&
                  candidate.st_mtimespec.tv_nsec == opened.st_mtimespec.tv_nsec &&
                  candidate.st_ctimespec.tv_sec == opened.st_ctimespec.tv_sec &&
                  candidate.st_ctimespec.tv_nsec == opened.st_ctimespec.tv_nsec
              }) else { throw EagleGuardianError.unsafeSnapshot }
        return data
    }

    private static func canonicalDescriptorPath(_ path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count > 1, components[0].isEmpty,
              components.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !path.utf8.contains(0) else { return nil }
        // Foundation may serialize an existing /private/var path as /var.
        // Operate through the physical prefix so that historical receipts still work.
        return path.hasPrefix("/var/") ? "/private" + path : path
    }

    private static func safeDescriptorRootPath(_ path: String, containerID: String) -> String? {
        guard let canonical = canonicalDescriptorPath(path),
              hasExpectedDescriptorShape(canonical, containerID: containerID),
              hasNoSymbolicLinkComponents(canonical, leaf: .directory) else { return nil }
        return canonical
    }

    private static func hasExpectedDescriptorShape(_ canonical: String, containerID: String) -> Bool {
        let base = "/private/var/mobile/Containers/Data/Application/"
        guard canonical.hasPrefix(base) else { return false }
        let parts = canonical.dropFirst(base.count).split(separator: "/")
        guard parts.count == 9,
              UUID(uuidString: String(parts[0])) != nil,
              parts[0] == Substring(containerID),
              parts[1] == "Library",
              parts[2] == "Application Support",
              parts[3] == "PRBPosterExtensionDataStore",
              !parts[4].isEmpty && parts[4].allSatisfy(\.isNumber),
              parts[5] == "Extensions",
              parts[7] == "descriptors" else { return false }
        return true
    }

    private static func hasNoSymbolicLinkComponents(_ path: String, leaf: DescriptorLeaf) -> Bool {
        guard let canonical = canonicalDescriptorPath(path) else { return false }
        let components = canonical.split(separator: "/")
        var current = ""
        for (index, component) in components.enumerated() {
            current += "/" + component
            var metadata = Darwin.stat()
            let result = current.withCString { Darwin.lstat($0, &metadata) }
            if result == 0 {
                let kind = metadata.st_mode & mode_t(S_IFMT)
                if index == components.count - 1 {
                    guard kind == (leaf == .directory ? mode_t(S_IFDIR) : mode_t(S_IFREG)) else {
                        return false
                    }
                } else if kind != mode_t(S_IFDIR) {
                    return false
                }
            } else if errno == ENOENT {
                // A missing ancestor has no entry to follow. Recheck at each mutation.
                return true
            } else {
                return false
            }
        }
        return true
    }

    private static func hasNoSymbolicLinksBelowRoot(_ root: String) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root) else { return true }
        var enumerationFailed = false
        guard let enumerator = manager.enumerator(
            at: URL(fileURLWithPath: root, isDirectory: true),
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in enumerationFailed = true; return false }
        ) else { return false }
        var entries = 0
        for case let url as URL in enumerator {
            entries += 1
            guard entries <= 4096,
                  let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
                  ),
                  values.isSymbolicLink != true,
                  let canonical = canonicalDescriptorPath(url.path),
                  canonical.hasPrefix(root + "/"),
                  values.isRegularFile == true || values.isDirectory == true,
                  hasNoSymbolicLinkComponents(
                    canonical,
                    leaf: values.isDirectory == true ? .directory : .regularFile
                  ) else { return false }
        }
        return !enumerationFailed
    }
}

struct CompleteStylesView: View {
    @ObservedObject private var manager = CompleteStyleManager.shared
    @ObservedObject private var mgr = EagleAccessManager.shared
    @State private var confirmRestore = false
    @State private var notificationDetails: CompleteStyleRunResult?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if manager.hasActiveStyle,
                   let visual = manager.activeVisualPack {
                    EagleCurrentStyleCard(
                        symbol: visual.symbol,
                        name: EagleLocalization.localized(manager.activeStyleName ?? visual.name),
                        isUndoDisabled: manager.isWorking || !mgr.sbxready,
                        onUndo: manager.canUndo ? { manager.undoLastStyle() } : nil
                    )
                }

                // Eagle's two creative tools, side by side.
                HStack(alignment: .top, spacing: 12) {
                    NavigationLink {
                        EagleComposerView()
                    } label: {
                        EagleStyleToolTile(
                            title: "Eagle Composer",
                            subtitle: EagleLocalization.text(
                                en: "One photo styles your whole iPhone",
                                es: "Una foto da estilo a todo tu iPhone"
                            ),
                            systemImage: "camera.filters",
                            artwork: .composer
                        )
                    }
                    .buttonStyle(EagleStyleToolPressFeedback())

                    NavigationLink {
                        EagleResonanceView()
                    } label: {
                        EagleStyleToolTile(
                            title: "Eagle Resonance",
                            subtitle: EagleLocalization.text(
                                en: "A sound becomes your visual signature",
                                es: "Un sonido se convierte en tu firma visual"
                            ),
                            systemImage: "waveform",
                            isNew: true,
                            artwork: .resonance
                        )
                    }
                    .buttonStyle(EagleStyleToolPressFeedback())
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(EagleLocalization.text(en: "Create with your own", es: "Crea con lo tuyo"))
                        .font(.title3.weight(.bold))
                        .eagleBackdropText()
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        NavigationLink {
                            AnimatedWallpapersView()
                        } label: {
                            EagleStyleCreateRow(
                                title: EagleLocalization.text(en: "Animated wallpaper", es: "Fondo animado"),
                                detail: EagleLocalization.text(en: "From one of your videos", es: "Desde uno de tus videos"),
                                systemImage: "play.rectangle.fill"
                            )
                        }
                        .buttonStyle(EaglePressableStyle(kind: .row))

                        Divider().padding(.leading, 62)

                        NavigationLink {
                            PasscodeView(access: .legacy(manager: mgr))
                        } label: {
                            EagleStyleCreateRow(
                                title: EagleLocalization.text(en: "Passcode digits", es: "Números del código"),
                                detail: EagleLocalization.text(en: "A style or your own images", es: "Un estilo o tus propias imágenes"),
                                systemImage: "circle.grid.3x3.fill"
                            )
                        }
                        .buttonStyle(EaglePressableStyle(kind: .row))

                        Divider().padding(.leading, 62)

                        NavigationLink {
                            CardView()
                        } label: {
                            EagleStyleCreateRow(
                                title: EagleLocalization.text(en: "Card", es: "Tarjeta"),
                                detail: EagleLocalization.text(en: "A design for your Wallet card", es: "Un diseño para tu tarjeta de Wallet"),
                                systemImage: "creditcard.fill"
                            )
                        }
                        .buttonStyle(EaglePressableStyle(kind: .row))
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .eagleScreenBackdrop()
        .navigationTitle(EagleLocalization.text(en: "Styles", es: "Estilos"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if manager.hasActiveStyle || manager.canUndo {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button(role: .destructive) { confirmRestore = true } label: {
                            Label(
                                EagleLocalization.text(en: "Restore saved appearance", es: "Restaurar apariencia guardada"),
                                systemImage: "arrow.uturn.backward"
                            )
                        }
                        .disabled(!mgr.sbxready)
                        Button { manager.clearDownloadedStyles() } label: {
                            Label(
                                EagleLocalization.text(en: "Clear downloads", es: "Vaciar descargas"),
                                systemImage: "trash"
                            )
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(manager.isWorking)
                    .accessibilityLabel(EagleLocalization.text(en: "More options", es: "Más opciones"))
                }
            }
        }
        .onAppear { manager.refreshCompatibility() }
        .onChange(of: mgr.sbxready) { _ in manager.refreshCompatibility() }
        .confirmationDialog(
            EagleLocalization.text(en: "Restore saved appearance?", es: "¿Restaurar la apariencia guardada?"),
            isPresented: $confirmRestore,
            titleVisibility: .visible
        ) {
            Button(EagleLocalization.text(en: "Restore changes", es: "Restaurar cambios"), role: .destructive) {
                manager.restoreOriginals()
            }
            Button(EagleLocalization.text(en: "Cancel", es: "Cancelar"), role: .cancel) {}
        } message: {
            Text(EagleLocalization.text(
                en: "Eagle will restore the passcode and card backups and remove the wallpapers added from Styles.",
                es: "Eagle restaurará los respaldos del código y la tarjeta, y retirará los fondos agregados desde Estilos."
            ))
        }
        .onChange(of: manager.lastResult?.id) { _ in
            guard let result = manager.lastResult else { return }
            EagleNotifications.shared.show(title: result.title, message: result.message,
                kind: result.hasFailedComponent ? .error : (result.allComponentsApplied ? .success : .information),
                actionTitle: EagleLocalization.text(en: "View details", es: "Ver detalles"),
                action: { notificationDetails = result })
            manager.lastResult = nil
        }
        .sheet(item: $notificationDetails) { result in
            CompleteStyleResultView(result: result)
        }
    }
}

private struct CompleteStyleCard: View {
    let pack: CompleteStylePack
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: pack.tones.map(\.color),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                StyleLivingSheen(reduceMotion: reduceMotion, intensity: 0.16)
                motif

                Image(systemName: pack.symbol)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 5)

                if isActive {
                    Label("Activo", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.26), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(10)
                }
            }
            .frame(height: 132)
            // The motif's circles stay inside the artwork instead of spilling onto the name below.
            .clipped()

            VStack(alignment: .leading, spacing: 5) {
                Text(pack.localizedName)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(
                    isActive ? pack.tertiary.color.opacity(0.55) : .primary.opacity(0.06),
                    lineWidth: isActive ? 2 : 1
                )
        }
        .shadow(
            color: isActive ? pack.secondary.color.opacity(0.22) : .black.opacity(0.04),
            radius: isActive ? 12 : 5,
            y: isActive ? 6 : 3
        )
    }

    private var motif: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.15), lineWidth: 2)
                .frame(width: 150, height: 150)
                .offset(x: 64, y: -48)
            Circle()
                .fill(pack.tertiary.color.opacity(0.18))
                .frame(width: 70, height: 70)
                .offset(x: -72, y: 58)
        }
    }
}

private struct CompleteStyleDetailView: View {
    let pack: CompleteStylePack
    @ObservedObject private var manager = CompleteStyleManager.shared
    @ObservedObject private var mgr = EagleAccessManager.shared
    @State private var includeWallpaper = true
    @State private var includePasscode = true
    @State private var includeCard = true
    @State private var showOptions = false
    @State private var showLivePreview = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                CompleteStylePreview(pack: pack)

                Button {
                    showLivePreview = true
                } label: {
                    Label("Ver vista previa real", systemImage: "eye.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EagleSecondaryButtonStyle())
                .disabled(!(includeWallpaper || includePasscode || includeCard))

                VStack(alignment: .leading, spacing: 7) {
                    // Name and summary follow the backdrop beneath them, so they still read when they
                    // scroll up onto its dark top.
                    Text(pack.localizedName)
                        .font(.largeTitle.bold())
                        .eagleBackdropText()
                    Text(pack.localizedTagline)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(pack.tertiary.color)
                    Text(pack.localizedSummary)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .eagleBackdropText()
                }

                componentSummary

                DisclosureGroup(isExpanded: $showOptions) {
                    VStack(spacing: 0) {
                        optionToggle(
                            "Fondo",
                            detail: pack.wallpaperName,
                            systemImage: CompleteStyleComponent.wallpaper.systemImage,
                            isOn: $includeWallpaper,
                            available: true
                        )
                        Divider().padding(.leading, 50)
                        optionToggle(
                            "Código",
                            detail: manager.passcodeAvailable ? pack.passcodeName : "Se comprobará al preparar Eagle",
                            systemImage: CompleteStyleComponent.passcode.systemImage,
                            isOn: $includePasscode,
                            available: mgr.sbxready ? manager.passcodeAvailable : true
                        )
                        Divider().padding(.leading, 50)
                        optionToggle(
                            "Tarjeta",
                            detail: manager.cardAvailable ? "Diseño coordinado" : "Se omitirá si no hay tarjeta compatible",
                            systemImage: CompleteStyleComponent.card.systemImage,
                            isOn: $includeCard,
                            available: mgr.sbxready ? manager.cardAvailable : true
                        )
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Personalizar antes de aplicar", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                credits
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        // Apply stays fixed at the bottom, in reach of the thumb; Prepare takes its place until ready.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EagleApplyBar(ready: mgr.sbxready, onPrepared: { manager.refreshCompatibility() }) {
                applyBar
            }
        }
        .eagleScreenBackdrop()
        .navigationTitle(pack.localizedName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.refreshCompatibility() }
        .onChange(of: mgr.sbxready) { _ in manager.refreshCompatibility() }
        .fullScreenCover(isPresented: $showLivePreview) {
            CompleteStyleLivePreviewView(
                title: pack.localizedName,
                wallpaperPack: includeWallpaper ? pack : nil,
                passcodePack: includePasscode ? pack : nil,
                cardPack: includeCard ? pack : nil
            ) {
                manager.apply(
                    pack: pack,
                    wallpaper: includeWallpaper,
                    passcode: includePasscode,
                    card: includeCard
                )
            }
        }
    }

    private var applyBar: some View {
        VStack(spacing: 12) {
            if manager.isWorking {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(manager.stage)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(Int(manager.progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: manager.progress)
                        .tint(pack.tertiary.color)
                }
                .eagleActionBarCard()
                .transition(.opacity)
            }

            Button {
                manager.apply(
                    pack: pack,
                    wallpaper: includeWallpaper,
                    passcode: includePasscode,
                    card: includeCard
                )
            } label: {
                HStack(spacing: 10) {
                    if manager.isWorking {
                        // Same colour as the text: a white spinner vanished on the white dark-mode button.
                        EagleMarkSpinner(size: 18, color: EagleVisualTheme.actionText)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(manager.isWorking
                        ? EagleLocalization.text(en: "Applying \(pack.localizedName)…", es: "Aplicando \(pack.localizedName)…")
                        : EagleLocalization.text(en: "Apply style", es: "Aplicar estilo"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(EagleApplyButtonStyle(busy: manager.isWorking))
            .disabled(manager.isWorking || !mgr.sbxready || !(includeWallpaper || includePasscode || includeCard))
        }
        .animation(.easeInOut(duration: 0.25), value: manager.isWorking)
    }

    private var componentSummary: some View {
        VStack(spacing: 0) {
            componentRow(.wallpaper, value: pack.wallpaperName)
            Divider().padding(.leading, 52)
            componentRow(.passcode, value: pack.passcodeName)
            Divider().padding(.leading, 52)
            componentRow(.card, value: EagleLocalization.text(en: "Eagle design", es: "Diseño Eagle"))
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
    }

    private func componentRow(_ component: CompleteStyleComponent, value: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: component.systemImage)
                .foregroundStyle(pack.tertiary.color)
                .frame(width: 34, height: 34)
                .background(pack.tertiary.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(component.title).font(.subheadline.weight(.semibold))
                Text(value).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "checkmark")
                .font(.caption.bold())
                .foregroundStyle(.green)
        }
        .padding(14)
    }

    private func optionToggle(
        _ title: String,
        detail: String,
        systemImage: String,
        isOn: Binding<Bool>,
        available: Bool
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(pack.tertiary.color)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(EagleLocalization.localized(title)).font(.subheadline.weight(.medium))
                    Text(EagleLocalization.localized(detail)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .tint(pack.secondary.color)
        .padding(.vertical, 10)
        // The disclosure clips its content at the edge, and the switch draws a little wider than its frame.
        .padding(.trailing, 4)
        .disabled(!available)
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Créditos")
                .font(.footnote.weight(.semibold))
            Text("Fondo \(pack.wallpaperName) por \(pack.wallpaperAuthor). Código \(pack.passcodeName) por \(pack.passcodeAuthor). Curaduría y tarjeta por Eagle.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Link(
                "Abrir Nugget Wallpapers",
                destination: URL(string: "https://github.com/SerStars/Nugget-Wallpapers")!
            )
            .font(.footnote.weight(.medium))
        }
        .eagleBackdropText()
    }
}

private struct CompleteStylePreview: View {
    let pack: CompleteStylePack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LinearGradient(
                colors: pack.tones.map(\.color),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            StyleLivingSheen(reduceMotion: reduceMotion, intensity: 0.14)

            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let breathe = 1 + 0.06 * sin(t * 0.5)
                let drift = 7 * cos(t * 0.4)
                Circle()
                    .fill(pack.tertiary.color.opacity(0.24))
                    .frame(width: 210, height: 210)
                    .blur(radius: 2)
                    .scaleEffect(breathe)
                    .offset(x: 130 + drift, y: -130 - drift * 0.5)
            }

            HStack(alignment: .bottom, spacing: -20) {
                phonePreview
                cardPreview
                    .offset(y: -24)
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 350)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: pack.primary.color.opacity(0.22), radius: 22, y: 12)
    }

    private var phonePreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color.black)

            EagleGalleryMediaPreview(
                url: pack.wallpaperPreviewURL,
                animated: false,
                contentMode: .fill,
                showsRetry: false,
                compactPlaceholder: true,
                background: pack.secondary.color
            )
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(4)

            VStack {
                Spacer()
                VStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(1..<4, id: \.self) { column in
                                Circle()
                                    .fill(.ultraThinMaterial)
                                    .frame(width: 25, height: 25)
                                    .overlay {
                                        Text("\(row * 3 + column)")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                            }
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 5, y: 2)
            .padding(.top, 26)
            .padding(.bottom, 22)
        }
        .frame(width: 150, height: 304)
        .shadow(color: .black.opacity(0.28), radius: 18, y: 10)
    }

    private var cardPreview: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [pack.primary.color, pack.secondary.color, pack.tertiary.color],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 178, height: 112)
            .overlay(alignment: .topLeading) {
                Image(systemName: pack.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(16)
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "wave.3.right")
                    .foregroundStyle(.white.opacity(0.78))
                    .padding(16)
            }
            .overlay {
                StyleTravelingGlint(reduceMotion: reduceMotion)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .rotationEffect(.degrees(4))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 9)
    }
}

private struct CompleteStyleResultView: View {
    let result: CompleteStyleRunResult
    @ObservedObject private var manager = CompleteStyleManager.shared
    @ObservedObject private var mgr = EagleAccessManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasRequestedRestart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: result.hasAppliedComponent
                              ? "checkmark.seal.fill"
                              : "exclamationmark.triangle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(result.hasAppliedComponent ? Color.green : Color.orange)
                            .background {
                                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
                                    let t = timeline.date.timeIntervalSinceReferenceDate
                                    let pulse = 0.92 + 0.12 * sin(t * 1.3)
                                    Circle()
                                        .fill((result.hasAppliedComponent ? Color.green : Color.orange).opacity(0.16))
                                        .frame(width: 64, height: 64)
                                        .scaleEffect(pulse)
                                        .blur(radius: 6)
                                }
                            }
                        Text(result.title)
                            .font(.title2.bold())
                        Text(result.message)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    if !result.components.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(result.components.enumerated()), id: \.element.id) { index, item in
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: item.state.systemImage)
                                        .foregroundStyle(item.state.color)
                                        .font(.title3)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.component.title)
                                            .font(.headline)
                                        Text(item.detail)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(15)
                                if index < result.components.count - 1 {
                                    Divider().padding(.leading, 50)
                                }
                            }
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }

                    VStack(spacing: 10) {
                        if result.appliedPasscode {
                            Label(
                                "Reinicia la interfaz para que iOS cargue los nuevos números del código.",
                                systemImage: "arrow.clockwise.circle.fill"
                            )
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }

                        if result.changedSystemArtwork {
                            Button {
                                guard !hasRequestedRestart else { return }
                                hasRequestedRestart = true
                                mgr.respring()
                            } label: {
                                Label(
                                    result.appliedPasscode ? "Finalizar y reiniciar" : "Reiniciar interfaz",
                                    systemImage: "arrow.clockwise"
                                )
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            // The contrasting colour on the black/white fill, grey while disabled.
                            .eagleProminentLabel()
                            .controlSize(.large)
                            .disabled(hasRequestedRestart)
                        }

                        if result.installedWallpaper {
                            Button {
                                manager.openWallpaperPicker()
                            } label: {
                                Label("Elegir el fondo", systemImage: "photo.on.rectangle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(EagleSecondaryButtonStyle())
                        }

                        if manager.canUndo,
                           result.hasAppliedComponent {
                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    manager.undoLastStyle()
                                }
                            } label: {
                                Label("Deshacer este cambio", systemImage: "arrow.uturn.backward")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(EagleSecondaryButtonStyle())
                        }
                    }
                }
                .padding(20)
            }
            .eagleScreenBackdrop()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { manager.clearResult() }
    }
}

// MARK: - Presentation helpers (visual only)

/// A soft light that slowly drifts across a coloured surface so gradients feel
/// alive without ever calling attention to themselves. Honours Reduce Motion by
/// pausing the timeline, in which case the light simply rests in place.
private struct StyleLivingSheen: View {
    var reduceMotion: Bool
    var highlight: Color = .white
    var intensity: Double = 0.16

    var body: some View {
        GeometryReader { geo in
            let maxDim = max(geo.size.width, geo.size.height)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let x = 0.5 + 0.30 * cos(t * 0.33)
                let y = 0.40 + 0.22 * sin(t * 0.26)
                RadialGradient(
                    colors: [highlight.opacity(intensity), highlight.opacity(0)],
                    center: UnitPoint(x: x, y: y),
                    startRadius: 0,
                    endRadius: max(1, maxDim * 0.85)
                )
                .blendMode(.plusLighter)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A thin diagonal glint that travels across a surface on a slow loop, like light
/// grazing a card. Hidden entirely when Reduce Motion is on so nothing moves and
/// no static streak is left parked on the surface.
private struct StyleTravelingGlint: View {
    var reduceMotion: Bool
    var period: Double = 5.5

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let travel = w * 1.7
            // 60 fps: the glint travels about 110 pt a second, which steps visibly at 20.
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let p = t.truncatingRemainder(dividingBy: period) / period
                LinearGradient(
                    colors: [.white.opacity(0), .white.opacity(0.28), .white.opacity(0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: w * 0.28)
                .rotationEffect(.degrees(18))
                .offset(x: -travel * 0.5 + travel * p)
                .frame(width: w, alignment: .leading)
                .opacity(reduceMotion ? 0 : 1)
                .blendMode(.plusLighter)
            }
        }
        .allowsHitTesting(false)
    }
}
