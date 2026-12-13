import Foundation

nonisolated private final class FaultFileManager: FileManager, @unchecked Sendable {
    let staging: URL
    let destination: URL
    let publishFailure: NSError?
    let recoveryFailure: NSError?

    init(staging: URL, destination: URL, publishFailure: NSError? = nil,
         recoveryFailure: NSError? = nil) {
        self.staging = staging
        self.destination = destination
        self.publishFailure = publishFailure
        self.recoveryFailure = recoveryFailure
        super.init()
    }

    override func moveItem(at source: URL, to target: URL) throws {
        MainActor.preconditionIsolated()
        if source == staging && target == destination, let publishFailure { throw publishFailure }
        if target == destination && source.lastPathComponent.contains("-previous-"),
           let recoveryFailure { throw recoveryFailure }
        try super.moveItem(at: source, to: target)
    }
}

@main private struct DockCacheCommitChecks {
    @MainActor static func main() throws {
        let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        precondition(work.lastPathComponent.hasPrefix("eagle-dock-cache-commit-"))
        let fm = FileManager.default
        let old = Data("previous verified frames".utf8)
        let new = Data("replacement verified frames".utf8)
        let filename = "frame01.png"

        func setup(_ name: String, previous: Data?, stagingExists: Bool = true) throws -> (URL, URL, URL) {
            let root = work.appendingPathComponent(name, isDirectory: true)
            let destination = root.appendingPathComponent("theme-v1", isDirectory: true)
            let staging = root.appendingPathComponent(".theme-staging", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            if let previous {
                try fm.createDirectory(at: destination, withIntermediateDirectories: false)
                try previous.write(to: destination.appendingPathComponent(filename))
            }
            if stagingExists { try fm.createDirectory(at: staging, withIntermediateDirectories: false) }
            return (root, destination, staging)
        }
        func payload(_ directory: URL) throws -> Data {
            try Data(contentsOf: directory.appendingPathComponent(filename))
        }
        func backups(_ root: URL) throws -> [URL] {
            try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.contains("-previous-") }
        }
        func publish(_ root: URL, _ destination: URL, _ staging: URL,
                     using manager: FileManager = .default,
                     prepare: @MainActor () throws -> Void) throws {
            try EagleDockGalleryCacheCommit.commit(
                staging: staging, to: destination, fileManager: manager, cacheRoot: root,
                prepareFrames: prepare
            )
        }

        do {
            let (root, destination, staging) = try setup("new", previous: nil)
            try publish(root, destination, staging) { try new.write(to: staging.appendingPathComponent(filename)) }
            precondition((try? payload(destination)) == new)
            precondition(!fm.fileExists(atPath: staging.path) && (try? backups(root))?.isEmpty == true)
        }
        do {
            let (root, destination, staging) = try setup("replacement", previous: old)
            try publish(root, destination, staging) { try new.write(to: staging.appendingPathComponent(filename)) }
            precondition((try? payload(destination)) == new)
            precondition(!fm.fileExists(atPath: staging.path) && (try? backups(root))?.isEmpty == true)
        }
        do {
            let (root, destination, staging) = try setup("invalid-frames", previous: old)
            let error = NSError(domain: "DockCacheFixture", code: 1)
            do {
                try publish(root, destination, staging) { throw error }
                preconditionFailure("Accepted invalid frames")
            } catch { precondition((error as NSError).code == 1) }
            precondition((try? payload(destination)) == old)
            precondition(!fm.fileExists(atPath: staging.path) && (try? backups(root))?.isEmpty == true)
        }
        do {
            let (root, destination, staging) = try setup("failed-publish", previous: old)
            let error = NSError(domain: "DockCacheFixture", code: 2)
            let manager = FaultFileManager(staging: staging, destination: destination, publishFailure: error)
            do {
                try publish(root, destination, staging, using: manager) {
                    try new.write(to: staging.appendingPathComponent(filename))
                }
                preconditionFailure("Accepted failed publication")
            } catch { precondition((error as NSError).code == 2) }
            precondition((try? payload(destination)) == old, "Previous cache was lost after failed publish")
            precondition(!fm.fileExists(atPath: staging.path) && (try? backups(root))?.isEmpty == true)
        }
        do {
            let (root, destination, staging) = try setup("failed-recovery", previous: old)
            let publishError = NSError(domain: "DockCacheFixture", code: 3)
            let recoveryError = NSError(domain: "DockCacheFixture", code: 4)
            let manager = FaultFileManager(staging: staging, destination: destination,
                                           publishFailure: publishError, recoveryFailure: recoveryError)
            do {
                try publish(root, destination, staging, using: manager) {
                    try new.write(to: staging.appendingPathComponent(filename))
                }
                preconditionFailure("Accepted failed recovery")
            } catch {
                guard case let EagleDockGalleryCacheCommit.CommitError.recoveryFailed(backup, original, recovery) = error else {
                    preconditionFailure("Lost recovery failure details")
                }
                precondition((original as NSError).code == 3 && (recovery as NSError).code == 4)
                precondition((try? payload(backup)) == old, "Recovery copy was deleted")
            }
            precondition(!fm.fileExists(atPath: destination.path) && !fm.fileExists(atPath: staging.path))
            precondition((try? backups(root))?.count == 1)
        }
        do {
            let (root, destination, staging) = try setup("missing-staging", previous: old, stagingExists: false)
            do {
                try publish(root, destination, staging) {}
                preconditionFailure("Accepted missing staging directory")
            } catch { precondition((error as NSError).code == NSFileNoSuchFileError) }
            precondition((try? payload(destination)) == old, "Missing staging deleted previous cache")
            precondition((try? backups(root))?.isEmpty == true)
        }
        print("PASS: Dock cache publication, rollback after failed move, retained backup after failed recovery, and staging cleanup")
    }
}
