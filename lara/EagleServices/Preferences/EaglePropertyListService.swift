import Foundation

/// Property-list preparation is independent of the access route used to write
/// the resulting bytes. The supplied writer keeps the caller's existing
/// sandbox and VFS fallback policy.
nonisolated enum EaglePropertyListService {
    private struct InvalidRoot: Error, CustomStringConvertible {
        var description: String { "Property list root is not a dictionary." }
    }

    static func set(
        path: String,
        key: (key: String, value: Any?),
        force: Bool = false,
        overwrite: (String, Data) -> (ok: Bool, message: String)
    ) -> (ok: Bool, message: String) {
        do {
            let manager = FileManager.default
            var dictionary = NSMutableDictionary()
            if !manager.fileExists(atPath: path) {
                if !force { return (false, "file at \(path) does not exist or couldn't be found") }
            } else {
                dictionary = try loadDictionary(from: URL(fileURLWithPath: path))
            }
            if let value = key.value {
                dictionary[key.key] = value
            } else {
                dictionary.removeObject(forKey: key.key)
            }
            let data = try PropertyListSerialization.data(
                fromPropertyList: dictionary,
                format: .binary,
                options: 0
            )
            let result = overwrite(path, data)
            if result.ok {
                return (true, "overwrote plist at path \(path)")
            }
            return (false, "overwrite failed: \(result.message)")
        } catch {
            return (false, "an error occurred: \(error)")
        }
    }

    static func get(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: path) {
                let dictionary = try loadDictionary(from: URL(fileURLWithPath: path))
                if let value = dictionary[key] {
                    return (true, "success", value)
                }
                return (false, "key \(key) not found", nil)
            }
            return (false, "file at \(path) does not exist or couldn't be found", nil)
        } catch {
            return (false, "an error occurred: \(error)", nil)
        }
    }

    private static func loadDictionary(from url: URL) throws -> NSMutableDictionary {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        )
        guard let dictionary = plist as? NSMutableDictionary else {
            throw InvalidRoot()
        }
        return dictionary
    }
}
