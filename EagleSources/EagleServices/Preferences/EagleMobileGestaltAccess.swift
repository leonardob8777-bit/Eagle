import Foundation
import CoreFoundation

/// Access boundary used by the MobileGestalt screen. Document editing, backup
/// selection and user confirmation remain in the feature during this cut.
@MainActor
struct EagleMobileGestaltAccess {
    typealias WriteResult = (ok: Bool, message: String)
    private static let islandSuppressionKey = "SBSuppressDynamicIslandCompletely"

    let overwrite: (_ path: String, _ data: Data, _ fallbackVFS: Bool) -> WriteResult
    let read: (_ path: String, _ maximumSize: Int) -> Data?
    let respring: () -> Void

    func writeCache(path: String, data: Data) -> WriteResult {
        // MobileGestalt's existing write policy deliberately excludes VFS.
        overwrite(path, data, false)
    }

    func readCompleteCache(path: String, maximumSize: Int) -> Data? {
        read(path, maximumSize)
    }

    func writeVerifiedCache(
        path: String, previous: Data, desired: Data, maximumSize: Int
    ) -> EagleVerifiedFileTransaction.Outcome {
        EagleVerifiedFileTransaction.run(
            previous: previous,
            desired: desired,
            write: { overwrite(path, $0, false).ok },
            read: { read(path, maximumSize) }
        )
    }

    func getPreference(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        EaglePropertyListService.get(path: path, key: key)
    }

    func setPreference(
        path: String,
        key: (key: String, value: Any?),
        force: Bool = false
    ) -> WriteResult {
        EaglePropertyListService.set(path: path, key: key, force: force) { path, data in
            // The ancillary preference toggles retain the ordinary fallback.
            overwrite(path, data, true)
        }
    }

    /// Gestalt exposes the same Island setting as Hide Island & Dock Background. Preserve
    /// the complete prior plist and require exact readback before reporting
    /// success; an accepted VFS write alone is not evidence of a saved value.
    func setVerifiedIslandSuppression(path: String, enabled: Bool) -> WriteResult {
        let key = Self.islandSuppressionKey
        let existed = FileManager.default.fileExists(atPath: path)
        let previous: Data?
        var dictionary: [String: Any]
        if existed {
            guard let snapshot = read(path, EaglePropertyListService.maximumDocumentBytes),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: snapshot, options: [], format: nil
                  ),
                  let values = plist as? [String: Any] else {
                return (false, "Could not snapshot the Island preferences; nothing was changed.")
            }
            previous = snapshot
            dictionary = values
        } else {
            previous = nil
            dictionary = [:]
        }

        if let stored = dictionary[key] {
            guard let number = stored as? NSNumber,
                  CFGetTypeID(number) == CFBooleanGetTypeID() else {
                return (false, "The stored Island setting is not a Boolean; nothing was changed.")
            }
            if enabled && number.boolValue { return (true, "Island setting already enabled.") }
        } else if !enabled {
            return (true, "Island setting already has its original value.")
        }

        if enabled {
            dictionary[key] = true
        } else {
            dictionary.removeValue(forKey: key)
        }
        let desired: Data
        do {
            desired = try EaglePropertyListService.validatedOverwriteData(
                dictionary, targetPath: path
            )
        } catch {
            return (false, "The Island preferences could not be validated: \(error)")
        }

        let maximumSize = EaglePropertyListService.maximumDocumentBytes
        if let previous {
            let outcome = EagleVerifiedFileTransaction.run(
                previous: previous,
                desired: desired,
                write: { overwrite(path, $0, true).ok },
                read: { read(path, maximumSize) }
            )
            switch outcome {
            case .applied, .alreadyDesired:
                return (true, "Island setting written and verified.")
            case .unchanged:
                return (false, "The Island setting was not saved; the previous plist is intact.")
            case .recovered:
                return (false, "The Island setting was not saved; the previous plist was restored.")
            case .recoveryUnverified:
                return (false, "The Island setting and its recovery could not be verified. Recheck before changing it again.")
            }
        }

        // A missing domain has no bytes to restore. Preserve the existing
        // ability to create it, but never call an unverified creation success.
        let accepted = overwrite(path, desired, true).ok
        let observed = read(path, maximumSize)
        if accepted && observed == desired {
            return (true, "Island setting written and verified.")
        }
        return (false, "The new Island preferences could not be verified. Recheck before changing them again.")
    }
}

/// Temporary composition bridge: the view receives only Eagle operations.
/// Replacing this bridge does not require changing its document/UI logic.
extension EagleMobileGestaltAccess {
    static func legacy(manager: EagleAccessManager) -> Self {
        Self(
            overwrite: { path, data, fallback in
                manager.overwriteFile(target: path, data: data, fallback_vfs: fallback)
            },
            read: { path, maximumSize in
                guard maximumSize > 0,
                      let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                      let size = (attributes[.size] as? NSNumber)?.int64Value,
                      size > 0, size <= Int64(maximumSize),
                      let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      data.count == Int(size) else { return nil }
                return data
            },
            respring: { manager.respring() }
        )
    }
}
