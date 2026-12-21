import Foundation

/// A partial file provider may touch only digit PNGs below one cache directory
/// that was verified for this session. Normalize the /var alias before
/// comparing paths and never accept a second cache or a traversal component.
nonisolated enum EaglePasscodeAlternatePath {
    static let cachesRoot = "/private/var/mobile/Library/Caches"

    static func cacheRoot(_ value: String) -> String? {
        let path = canonical(value)
        let prefix = cachesRoot + "/TelephonyUI-"
        guard path.hasPrefix(prefix), !path.hasSuffix("/"),
              path.dropFirst((cachesRoot + "/").count).utf8.count <= 64,
              let generation = Int(path.dropFirst(prefix.count)),
              generation >= 8,
              path == prefix + String(generation) else { return nil }
        return path
    }

    static func digitPath(_ value: String, cacheRoot: String) -> String? {
        guard let root = self.cacheRoot(cacheRoot) else { return nil }
        let path = canonical(value)
        let prefix = root + "/"
        guard path.hasPrefix(prefix), path.utf8.count <= 1_024 else { return nil }
        let relative = path.dropFirst(prefix.count)
        guard !relative.isEmpty, relative.utf8.count <= 512 else { return nil }
        let components = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.count <= 7,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              components.last?.lowercased().hasSuffix(".png") == true else { return nil }
        return path
    }

    private static func canonical(_ path: String) -> String {
        path.hasPrefix("/var/") ? "/private" + path : path
    }
}

struct EaglePasscodeWriteResult: Equatable {
    let ok: Bool
    let message: String
}

/// File boundary for passcode themes. The feature owns backup, verification
/// and rollback decisions; this service selects the existing local/VFS access
/// path without exposing the inherited manager to that logic.
struct EaglePasscodeFileAccess {
    let read: (_ path: String, _ maximumSize: Int) -> Data?
    let write: (_ path: String, _ data: Data) -> EaglePasscodeWriteResult

    /// Bind both file operations to the same prepared DarkSword session. An
    /// additional provider must supply its own complete read/write boundary.
    static func darkSword(manager: EagleAccessManager) -> EaglePasscodeFileAccess {
        EaglePasscodeFileAccess(read: { path, maximumSize in
            guard maximumSize > 0 else { return nil }
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let size = (attributes[.size] as? NSNumber)?.int64Value {
                guard size > 0, size <= Int64(maximumSize) else { return nil }
                if let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) {
                    guard data.count == Int(size) else { return nil }
                    return data
                }
            }
            let size = manager.vfssize(path: path)
            guard size > 0, size <= Int64(maximumSize),
                  let data = manager.vfsread(path: path, maxSize: maximumSize),
                  data.count == Int(size) else { return nil }
            return data
        },
        write: { path, data in
            let result = manager.overwriteFile(
                target: path,
                data: data
            )
            return EaglePasscodeWriteResult(
                ok: result.ok,
                message: result.message
            )
        })
    }

    static let live = darkSword(manager: .shared)

#if os(iOS)
    /// Only Passcode's separate experimental manager uses this boundary.
    /// Styles and every existing `.live` caller remain bound to DarkSword.
    static let hotd0g = EaglePasscodeFileAccess(
        read: { EaglePasscodeHotd0gProvider.shared.read(path: $0, maximumSize: $1) },
        write: { EaglePasscodeHotd0gProvider.shared.write(path: $0, data: $1) }
    )
#endif
}

#if os(iOS)
/// One validated TelephonyUI cache, not a global sandbox-ready flag. The
/// transport itself serializes file I/O and rejects links or new files.
nonisolated final class EaglePasscodeHotd0gProvider: @unchecked Sendable {
    struct Session: Sendable {
        let cacheRoot: String
        let generation: UInt64
    }

    static let shared = EaglePasscodeHotd0gProvider()
    private let lock = NSLock()
    private var session: Session?

    private init() {}

    var isSelected: Bool { snapshot() != nil }

    var isReady: Bool {
        guard let selection = snapshot() else { return false }
        let transport = EagleHotd0gTransport.shared
        return transport.hasCarrier && transport.generation == selection.generation
    }

    var selectedCacheRoot: String? { snapshot()?.cacheRoot }

    func select(_ selection: Session) -> Bool {
        let transport = EagleHotd0gTransport.shared
        guard transport.hasCarrier,
              transport.generation == selection.generation,
              EaglePasscodeAlternatePath.cacheRoot(selection.cacheRoot) != nil else { return false }
        lock.lock()
        session = selection
        lock.unlock()
        return true
    }

    func clear() {
        lock.lock()
        session = nil
        lock.unlock()
    }

    private func snapshot() -> Session? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    private func admittedPath(_ path: String) -> (path: String, generation: UInt64)? {
        guard let selection = snapshot(),
              EagleHotd0gTransport.shared.hasCarrier,
              EagleHotd0gTransport.shared.generation == selection.generation,
              let normalized = EaglePasscodeAlternatePath.digitPath(
                path, cacheRoot: selection.cacheRoot
              ),
              EaglePasscodeDigitFilename.digit(in: normalized) != nil else { return nil }
        return (normalized, selection.generation)
    }

    func read(path: String, maximumSize: Int) -> Data? {
        guard maximumSize > 0, maximumSize <= 8 * 1024 * 1024,
              let admitted = admittedPath(path) else { return nil }
        return try? EagleHotd0gTransport.shared.readExact(
            path: admitted.path, maxBytes: maximumSize,
            expectedGeneration: admitted.generation
        )
    }

    func write(path: String, data: Data) -> EaglePasscodeWriteResult {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024,
              let admitted = admittedPath(path) else {
            return EaglePasscodeWriteResult(ok: false, message: "Passcode access expired or target rejected")
        }
        do {
            try EagleHotd0gTransport.shared.overwriteExisting(
                path: admitted.path, data: data, maxBytes: 8 * 1024 * 1024,
                expectedGeneration: admitted.generation
            )
            return EaglePasscodeWriteResult(ok: true, message: "Passcode file written")
        } catch {
            return EaglePasscodeWriteResult(ok: false, message: "Passcode file write failed")
        }
    }

    /// Probe on a worker. The legacy cache resolver must see the same exact
    /// directory through its normal FileManager route before selection.
    func probe() throws -> Session {
        let transport = EagleHotd0gTransport.shared
        guard transport.hasCarrier else { throw ProbeError.carrierUnavailable }
        let generation = transport.generation
        try transport.grantDirectory(
            path: EaglePasscodeAlternatePath.cachesRoot,
            expectedGeneration: generation
        )
        let names = try transport.listDirectory(
            path: EaglePasscodeAlternatePath.cachesRoot, maxEntries: 1_024,
            expectedGeneration: generation
        )
        let nameSet = Set(names)
        let legacy = EaglePasscodeTelephonyCache.versions.first(where: { nameSet.contains($0) })
        let newer = names.filter { name in
            guard name.hasPrefix("TelephonyUI-"),
                  let number = Int(name.dropFirst("TelephonyUI-".count)) else { return false }
            return number >= 16 && name.utf8.count <= 64 && name == "TelephonyUI-\(number)"
        }
        // The shared resolver allows one complete newer cache even if older
        // incomplete newer directories remain after an OS update.
        let uniqueNewer = newer.count == 1 ? newer.first :
            EaglePasscodeTelephonyCache.uniqueNewerCache(
                at: EaglePasscodeAlternatePath.cachesRoot,
                listNames: { _ in names }
            ).map { ($0 as NSString).lastPathComponent }
        guard let name = legacy ?? uniqueNewer,
              let cache = EaglePasscodeAlternatePath.cacheRoot(
                EaglePasscodeAlternatePath.cachesRoot + "/" + name
              ) else { throw ProbeError.cacheUnavailable }
        try transport.grantDirectory(path: cache, expectedGeneration: generation)
        guard transport.generation == generation,
              EaglePasscodeTelephonyCache.resolve(record: { _ in })
                .flatMap(EaglePasscodeAlternatePath.cacheRoot) == cache,
              EaglePasscodeTargets.isCompleteCandidate(at: cache),
              let targets = EaglePasscodeTargets.discover(at: cache),
              targets.count == 10,
              let sample = targets["0"]?.first,
              let samplePath = EaglePasscodeAlternatePath.digitPath(sample, cacheRoot: cache),
              let sampleSize = try? transport.fileSize(
                path: samplePath, expectedGeneration: generation
              ),
              sampleSize >= 8, sampleSize <= 8 * 1024 * 1024,
              let original = try? transport.readExact(
                path: samplePath, maxBytes: 8 * 1024 * 1024,
                expectedGeneration: generation
              ),
              Int64(original.count) == sampleSize,
              original.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              (try? transport.canOverwriteExisting(
                path: samplePath, maxBytes: 8 * 1024 * 1024,
                expectedGeneration: generation
              )) == true,
              transport.generation == generation else { throw ProbeError.cacheUnavailable }
        return Session(cacheRoot: cache, generation: generation)
    }

    enum ProbeError: LocalizedError {
        case carrierUnavailable
        case cacheUnavailable

        var errorDescription: String? {
            switch self {
            case .carrierUnavailable:
                return EagleLocalization.text(
                    en: "Configure the alternative access carrier in Compatibility first.",
                    es: "Configura primero el acceso alternativo en Compatibilidad."
                )
            case .cacheUnavailable:
                return EagleLocalization.text(
                    en: "The exact Passcode cache and an original digit could not be verified. No files were changed.",
                    es: "No se pudieron verificar la caché exacta del código ni un número original. No se cambió ningún archivo."
                )
            }
        }
    }
}
#endif
