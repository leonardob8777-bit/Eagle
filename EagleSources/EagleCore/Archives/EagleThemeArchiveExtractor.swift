import Foundation

/// Shared theme extraction, moved from IconThemeManager without changing its
/// metadata filters or best-effort per-entry failure behavior. The ZIP reader
/// retains its original attribution in EagleZIPArchive.swift.
nonisolated enum EagleThemeArchiveExtractor {
    static func extract(
        at source: URL,
        to destination: URL,
        archiveLog: @escaping @Sendable (String) -> Void,
        log: (String) -> Void
    ) throws {
        try FileManager.default.createDirectory(
            at: destination,
            withIntermediateDirectories: true
        )

        let archive = try ZipArchive(data: try Data(contentsOf: source), log: archiveLog)
        log("zip entries: \(archive.entries.count)")

        for entry in archive.entries {
            log("entry: \(entry.path)")

            let normalizedPath = entry.path.replacingOccurrences(of: "\\", with: "/")
            let pathComponents = normalizedPath.split(separator: "/").map(String.init)
            if pathComponents.contains("__MACOSX") ||
                pathComponents.last == ".DS_Store" ||
                pathComponents.last?.hasPrefix("._") == true {
                log("skip archive metadata: \(normalizedPath)")
                continue
            }
            let outputURL = destination.appendingPathComponent(normalizedPath)

            log("output: \(outputURL.path)")

            guard !normalizedPath.contains("..") else {
                log("skip path traversal: \(normalizedPath)")
                continue
            }

            if entry.isDirectory {
                do {
                    try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                } catch {
                    log("mkdir fail: \(error.localizedDescription)")
                }

            } else {

                do {
                    try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let extracted = try archive.extract(entry)
                    log("extracted size: \(extracted.count)")

                    try extracted.write(to: outputURL)
                    log("wrote to file")
                } catch { log("extract fail: \(entry.path) to \(error.localizedDescription)") }
            }
        }

        log("contents:")

        if let e = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: nil) { for case let fileURL as URL in e { log(fileURL.path) } }
    }
}
