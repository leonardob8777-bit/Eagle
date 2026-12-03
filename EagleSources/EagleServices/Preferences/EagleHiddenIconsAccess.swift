import Combine
import CoreFoundation
import Foundation

/// Targets used by the existing Show Hidden Icons tool.
nonisolated struct EagleHiddenIconsTargets {
    let preferencePath: String
    let preferenceKey: String
    let databasePaths: [String]

    static let live = EagleHiddenIconsTargets(
        preferencePath: "/var/Managed Preferences/mobile/.GlobalPreferences.plist",
        preferenceKey: "SBIconVisibility",
        databasePaths: [
            "/var/mobile/Library/FrontBoard/applicationState.db",
            "/var/mobile/Library/FrontBoard/applicationState.db-wal",
            "/var/mobile/Library/FrontBoard/applicationState.db-shm",
        ]
    )
}

/// Observable access surface; the view retains the explicit rebuild confirmation.
@MainActor
final class EagleHiddenIconsAccess: ObservableObject {
    typealias WriteResult = (ok: Bool, message: String)

    let objectWillChange: ObservableObjectPublisher
    private let targets: EagleHiddenIconsTargets
    private let ready: () -> Bool
    private let read: (_ path: String, _ maximumSize: Int) -> Data?
    private let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    private let maximumPreferenceSize = 16 * 1024 * 1024

    var isReady: Bool { ready() }
    /// Clearing an in-use SQLite database needs process quiescence, a durable
    /// snapshot, readback and a safe restore path. None is currently present.
    var canSafelyRebuildApplicationStateDatabase: Bool { false }

    private func isBooleanPreference(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    init(
        objectWillChange: ObservableObjectPublisher,
        targets: EagleHiddenIconsTargets = .live,
        ready: @escaping () -> Bool,
        read: @escaping (_ path: String, _ maximumSize: Int) -> Data?,
        overwrite: @escaping (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    ) {
        self.objectWillChange = objectWillChange
        self.targets = targets
        self.ready = ready
        self.read = read
        self.overwrite = overwrite
    }

    func getVisibilityPreference() -> (ok: Bool, message: String, value: Any?) {
        guard let data = read(targets.preferencePath, maximumPreferenceSize),
              let dictionary = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
              ) as? [String: Any] else {
            return (false, "Global Preferences could not be read completely.", nil)
        }
        let value = dictionary[targets.preferenceKey]
        guard value.map(isBooleanPreference) ?? true else {
            return (false, "SBIconVisibility has an unexpected value type.", nil)
        }
        return (true, "ok", value)
    }

    func setVisibilityPreference(_ enabled: Bool) -> WriteResult {
        let path = targets.preferencePath
        guard let previous = read(path, maximumPreferenceSize),
              var dictionary = try? PropertyListSerialization.propertyList(
                from: previous, options: [], format: nil
              ) as? [String: Any] else {
            return (false, "Global Preferences could not be read completely. Nothing changed.")
        }
        guard dictionary[targets.preferenceKey].map(isBooleanPreference) ?? true else {
            return (false, "SBIconVisibility has an unexpected value type. Nothing changed.")
        }
        let current = dictionary[targets.preferenceKey] as? Bool
        if (enabled && current == true) || (!enabled && current == nil) {
            return (true, "Global Preferences already has the requested visibility value.")
        }
        if enabled {
            dictionary[targets.preferenceKey] = true
        } else {
            dictionary.removeValue(forKey: targets.preferenceKey)
        }
        guard PropertyListSerialization.propertyList(dictionary, isValidFor: .binary),
              let desired = try? PropertyListSerialization.data(
                fromPropertyList: dictionary, format: .binary, options: 0
              ), !desired.isEmpty, desired.count <= maximumPreferenceSize else {
            return (false, "The updated Global Preferences could not be prepared.")
        }
        let result = EagleVerifiedFileTransaction.run(
            previous: previous, desired: desired,
            write: { overwrite(path, $0, true).ok },
            read: { read(path, maximumPreferenceSize) }
        )
        switch result {
        case .applied, .alreadyDesired:
            return (true, "Global Preferences update verified.")
        case .unchanged:
            return (false, "The preference was not changed; the previous file is intact.")
        case .recovered:
            return (false, "The preference write was not verified; the previous file was restored.")
        case .recoveryUnverified:
            return (false, "The preference write and recovery could not be verified. Stop and inspect the device.")
        }
    }

    func clearApplicationStateDatabase() -> [(path: String, result: WriteResult)] {
        targets.databasePaths.map { path in
            (path: path, result: (
                false,
                "Database rebuild is unavailable until its backup, process quiescence, readback and restore are verified."
            ))
        }
    }
}

extension EagleHiddenIconsAccess {
    static func legacy(manager: EagleAccessManager, targets: EagleHiddenIconsTargets = .live) -> EagleHiddenIconsAccess {
        EagleHiddenIconsAccess(
            objectWillChange: manager.objectWillChange,
            targets: targets,
            ready: { manager.sbxready || manager.vfsready },
            read: { path, maximumSize in
                guard maximumSize > 0 else { return nil }
                if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                   let size = (attributes[.size] as? NSNumber)?.int64Value {
                    guard size > 0, size <= Int64(maximumSize) else { return nil }
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                       data.count == Int(size) { return data }
                }
                let size = manager.vfssize(path: path)
                guard size > 0, size <= Int64(maximumSize),
                      let data = manager.vfsread(path: path, maxSize: maximumSize),
                      data.count == Int(size) else { return nil }
                return data
            },
            overwrite: { path, data, fallback in
                manager.overwriteFile(target: path, data: data, fallback_vfs: fallback)
            }
        )
    }
}
