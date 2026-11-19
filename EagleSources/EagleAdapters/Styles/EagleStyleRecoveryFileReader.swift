import Foundation

nonisolated struct EagleStyleRecoveryReadError: LocalizedError {
    let underlying: Error

    var errorDescription: String? { underlying.localizedDescription }
}

nonisolated enum EagleStyleRecoveryFileReader {
    static func hasEntry(at url: URL, fileManager: FileManager = .default) throws -> Bool {
        try validateParent(of: url, fileManager: fileManager)
        do {
            _ = try fileManager.attributesOfItem(atPath: url.path)
            return true
        } catch let error as NSError where isMissing(error) {
            return false
        }
    }

    static func readDataIfPresent(
        at url: URL, fileManager: FileManager = .default
    ) throws -> Data? {
        do {
            try validateParent(of: url, fileManager: fileManager)
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try fileManager.attributesOfItem(atPath: url.path)
            } catch let error as NSError where isMissing(error) {
                return nil
            }
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadUnknown)
            }
            // If an observed file disappears or becomes unreadable, propagate
            // the error rather than selecting another recovery source.
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    static func read<Value: Decodable>(
        _ type: Value.Type, at url: URL, fileManager: FileManager = .default
    ) throws -> Value? {
        guard let data = try readDataIfPresent(at: url, fileManager: fileManager) else { return nil }
        return try decode(type, from: data)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do {
            return try PropertyListDecoder().decode(type, from: data)
        } catch {
            throw EagleStyleRecoveryReadError(underlying: error)
        }
    }

    private static func validateParent(of url: URL, fileManager: FileManager) throws {
        let parent = url.deletingLastPathComponent()
        guard parent != url else { return }
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: parent.path)
        } catch let error as NSError where isMissing(error) {
            // A missing child under a dangling directory link is not absence.
            try validateParent(of: parent, fileManager: fileManager)
            return
        }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    private static func isMissing(_ error: NSError) -> Bool {
        error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
    }
}
