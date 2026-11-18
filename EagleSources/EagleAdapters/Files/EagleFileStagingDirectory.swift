import Foundation

nonisolated enum EagleFileStagingDirectory {
    static func create(beside destination: URL, prefix: String, fileManager: FileManager) throws -> URL {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return staging
    }
}
