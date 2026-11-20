import Foundation

nonisolated struct EagleLogFiles {
    static let currentFilename = "eagle.log"

    let directory: URL

    var current: URL { directory.appendingPathComponent(Self.currentFilename) }
    var previous: URL { directory.appendingPathComponent("eagle.previous.log") }
    var older: URL { directory.appendingPathComponent("eagle.previous.2.log") }

    // Legacy logs are read-only history. They never become the active sink or
    // get copied back after a clear. Reports select the newest two available
    // sessions, so a first upgrade can still include the last legacy session.
    func previousSessions(fileManager: FileManager = .default) -> [URL] {
        let candidates = [previous, older] + [
            "lara.log", "lara.previous.log", "lara.previous.2.log",
        ].map { directory.appendingPathComponent($0) }
        return Array(candidates.filter { url in
            do {
                _ = try fileManager.attributesOfItem(atPath: url.path)
                return true
            } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                return false
            } catch {
                // Keep an unreadable entry selected so the report exposes the
                // read error instead of silently substituting older evidence.
                return true
            }
        }.prefix(2))
    }
}
