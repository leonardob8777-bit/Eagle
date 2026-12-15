import Foundation
import CryptoKit

nonisolated final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.lock(); defer { lock.unlock() }; values.append(value) }
    var snapshot: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

nonisolated final class TestFiles: FileManager {
    let root: URL
    let scenario: String
    let events: Events
    init(root: URL, scenario: String, events: Events) {
        self.root = root; self.scenario = scenario; self.events = events; super.init()
    }
    override func url(for directory: FileManager.SearchPathDirectory, in domain: FileManager.SearchPathDomainMask,
                      appropriateFor url: URL?, create shouldCreate: Bool) throws -> URL {
        precondition(directory == .cachesDirectory && domain == .userDomainMask && url == nil && shouldCreate)
        events.append("root")
        if scenario == "root-fails" { throw CocoaError(.fileReadNoPermission) }
        return root
    }
    override func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool,
                                  attributes: [FileAttributeKey: Any]? = nil) throws {
        let stage = url.lastPathComponent.hasPrefix(".island-")
        events.append(stage ? "mkdir.stage" : "mkdir.root")
        if scenario == "mkdir-fails" || (stage && scenario == "stage-fails") { throw CocoaError(.fileWriteNoPermission) }
        try super.createDirectory(at: url, withIntermediateDirectories: createIntermediates, attributes: attributes)
    }
    override func removeItem(at url: URL) throws {
        events.append(url.lastPathComponent.hasPrefix(".island-") ? "remove.stage" : "remove.\(url.lastPathComponent)")
        try super.removeItem(at: url)
    }
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.lastPathComponent.hasPrefix(".island-") &&
           dstURL.lastPathComponent == "singularity-live-v1" {
            events.append("move.stage")
        }
        if scenario == "move-fails" { throw CocoaError(.fileWriteNoPermission) }
        if ["stage-publish-fails", "recovery-fails"].contains(scenario) &&
           srcURL.lastPathComponent.hasPrefix(".island-") &&
           dstURL.lastPathComponent == "singularity-live-v1" {
            throw CocoaError(.fileWriteNoPermission)
        }
        if scenario == "recovery-fails" &&
           srcURL.lastPathComponent.hasPrefix(".previous-singularity-live-") &&
           dstURL.lastPathComponent == "singularity-live-v1" {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

nonisolated struct Result: Equatable {
    let value: String
    let events: [String]
    let files: [String: String]
}

@main struct Checks {
    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    nonisolated static func fileURLs(_ root: URL) -> [URL] {
        FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])!.allObjects.compactMap { $0 as? URL }
    }
    nonisolated static func exercise(root: URL, fixture: URL, scenario: String, supplied: Bool, owned: Bool) async throws -> Result {
        let fm = FileManager.default
        let events = Events()
        let cache = root.appendingPathComponent("EagleGallery/Island", isDirectory: true)
        let destination = cache.appendingPathComponent("singularity-live-v1", isDirectory: true)
        let saved = cache.appendingPathComponent("singularity-live-v1.json")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let fixtureManifest = try Data(contentsOf: fixture.appendingPathComponent("manifest.json"))
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.appendingPathComponent("theme.json"))) as! [String: Any]
        if scenario == "bad-hash" { object["sha256"] = String(repeating: "0", count: 64) }
        if scenario == "bad-size" { object["byteCount"] = (object["byteCount"] as! Int) + 1 }
        if scenario == "unsupported" { object["fps"] = 7 }
        if scenario == "wrong-id" { object["id"] = "blue-flame" }
        let theme = try JSONDecoder().decode(EagleIslandGalleryTheme.self, from: JSONSerialization.data(withJSONObject: object))
        let encoded = try JSONEncoder().encode(theme.manifest)
        var responseData = encoded
        if scenario == "malformed" { responseData = Data("bad JSON".utf8) }
        if scenario == "manifest-limit" { responseData.append(Data(repeating: 32, count: 32 * 1024 - responseData.count)) }
        if scenario == "manifest-oversize" { responseData.append(Data(repeating: 32, count: 32 * 1024 + 1 - responseData.count)) }
        if ["offline", "http-manifest", "nonhttp-manifest", "manifest-oversize"].contains(scenario) ||
           scenario.hasPrefix("recover-") { try fixtureManifest.write(to: saved) }
        let recoveryBackup = cache.appendingPathComponent(
            scenario == "recover-wrong-name"
                ? ".previous-singularity-live-not-a-uuid"
                : ".previous-singularity-live-00000000-0000-0000-0000-000000000001",
            isDirectory: true
        )
        if scenario.hasPrefix("recover-") {
            if scenario == "recover-symlink-backup" {
                try fm.createSymbolicLink(at: recoveryBackup,
                                          withDestinationURL: fixture.appendingPathComponent("frames"))
            } else {
                try fm.copyItem(at: fixture.appendingPathComponent("frames"), to: recoveryBackup)
            }
            if scenario == "recover-wrong-hash" {
                try Data("foreign".utf8).write(to: recoveryBackup.appendingPathComponent("frame01.png"))
            }
            if scenario == "recover-extra" {
                try Data("foreign".utf8).write(to: recoveryBackup.appendingPathComponent("unrelated.txt"))
            }
            if scenario == "recover-symlink-frame" || scenario == "recover-hardlink-frame" {
                let frame = recoveryBackup.appendingPathComponent("frame01.png")
                try fm.removeItem(at: frame)
                let original = fixture.appendingPathComponent("frames/frame01.png")
                if scenario == "recover-symlink-frame" {
                    try fm.createSymbolicLink(at: frame, withDestinationURL: original)
                } else {
                    try fm.linkItem(at: original, to: frame)
                }
            }
            if scenario == "recover-occupied" {
                try Data("foreign".utf8).write(to: destination)
            }
        }
        if scenario == "cache-oversize" {
            var oversized = fixtureManifest
            oversized.append(Data(repeating: 32, count: 32 * 1024 + 1 - oversized.count))
            try oversized.write(to: saved)
        }
        if scenario == "cache-symlink" {
            try fm.createSymbolicLink(at: saved, withDestinationURL: fixture.appendingPathComponent("manifest.json"))
        }
        if scenario == "bad-cache" { try Data("bad".utf8).write(to: saved) }
        if ["save-fails", "save-fails-with-cache"].contains(scenario) {
            try fm.createDirectory(at: saved, withIntermediateDirectories: false)
        }
        if ["cache-hit", "cache-corrupt", "cache-missing", "cache-empty", "cache-huge", "replace", "move-fails", "stage-publish-fails", "recovery-fails", "save-fails-with-cache"].contains(scenario) {
            try fm.copyItem(at: fixture.appendingPathComponent("frames"), to: destination)
            let first = destination.appendingPathComponent("frame01.png")
            switch scenario {
            case "cache-hit": break
            case "cache-missing": try fm.removeItem(at: first)
            case "cache-empty": try Data().write(to: first)
            case "cache-huge": try Data(repeating: 0, count: 2 * 1024 * 1024 + 1).write(to: first)
            default: try Data("old".utf8).write(to: first)
            }
        }
        let oldDestination = try? Data(contentsOf: destination.appendingPathComponent("frame01.png"))
        let files: @Sendable () -> FileManager = { TestFiles(root: root, scenario: scenario, events: events) }
        let manifestResponse = responseData
        let fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            events.append("fetch")
            precondition(request.timeoutInterval == 20 && request.cachePolicy == .useProtocolCachePolicy)
            precondition(request.url!.lastPathComponent == "island-live-v1.json")
            if scenario == "recover-cancel" { withUnsafeCurrentTask { $0?.cancel() } }
            if ["offline", "no-cache", "bad-cache", "cache-oversize", "cache-symlink"].contains(scenario) ||
               scenario.hasPrefix("recover-") { throw URLError(.notConnectedToInternet) }
            if scenario == "cancel-manifest" { throw CancellationError() }
            if scenario == "nonhttp-manifest" { return (manifestResponse, URLResponse(url: request.url!, mimeType: nil, expectedContentLength: manifestResponse.count, textEncodingName: nil)) }
            return (manifestResponse, HTTPURLResponse(url: request.url!, statusCode: scenario == "http-manifest" ? 500 : 200, httpVersion: nil, headerFields: nil)!)
        }
        let download: @Sendable (URLRequest, Int) async throws -> (URL, URLResponse) = { request, maximumBytes in
            events.append("download")
            precondition(request.timeoutInterval == 90 && request.cachePolicy == .reloadIgnoringLocalCacheData)
            precondition(request.url == theme.manifest.packageURL)
            precondition(maximumBytes == theme.manifest.byteCount)
            if scenario == "download-fails" || scenario.hasPrefix("recover-") { throw URLError(.notConnectedToInternet) }
            let file = root.appendingPathComponent("download.zip")
            try FileManager.default.copyItem(at: fixture.appendingPathComponent("package.zip"), to: file)
            if scenario == "cancel-download" { withUnsafeCurrentTask { $0?.cancel() } }
            if scenario == "nonhttp-download" { return (file, URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)) }
            return (file, HTTPURLResponse(url: request.url!, statusCode: scenario == "http-download" ? 404 : 200, httpVersion: nil, headerFields: nil)!)
        }
        let value: String
        do {
            let url: URL
            if owned {
                let receipt = try await EagleIslandGalleryPackage.prepareVerified(
                    theme: supplied ? theme : nil, fileManager: files,
                    fetch: fetch, downloadPackage: download, log: { _ in }
                )
                precondition(receipt.frameSHA256 == theme.manifest.frameSHA256,
                             "Apply receipt must retain the validated manifest hashes")
                precondition(receipt.digestString == theme.manifest.frameSHA256.joined(),
                             "Apply receipt must be complete and native-compatible")
                url = receipt.directory
            } else {
                url = try await PublicPackage.prepare(theme: supplied ? theme : nil, fileManager: files,
                                                     fetch: fetch, downloadPackage: download, log: { _ in })
            }
            value = "ok:\(url.lastPathComponent)"
            precondition(url == (scenario == "recover-valid-backup" ? recoveryBackup : destination))
        } catch {
            if scenario == "recovery-fails" {
                guard case EagleIslandGalleryPackage.CacheCommitError.recoveryFailed(let backup, _, _) = error else {
                    preconditionFailure("Recovery failure must identify the recoverable backup")
                }
                precondition((try? Data(contentsOf: backup.appendingPathComponent("frame01.png"))) == oldDestination,
                             "Failed recovery must retain the prior cache in its backup")
            }
            let error = error as NSError
            value = "error:\(error.domain):\(error.code)"
        }
        var snapshot: [String: String] = [:]
        for file in fileURLs(root) {
            let relative = String(file.path.dropFirst(root.path.count + 1))
            let type = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if type.isSymbolicLink == true { snapshot[relative] = "symlink" }
            else if type.isDirectory == true { snapshot[relative] = "directory" }
            else {
                let data = try Data(contentsOf: file)
                if file == saved, let json = try? JSONSerialization.jsonObject(with: data),
                   let normalized = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) {
                    snapshot[relative] = digest(normalized)
                } else { snapshot[relative] = digest(data) }
            }
        }
        precondition(!snapshot.keys.contains { $0.contains(".island-") || $0 == "download.zip" }, "Temporary files leaked")
        if scenario != "recovery-fails" && !scenario.hasPrefix("recover-") {
            precondition(!snapshot.keys.contains { $0.contains(".previous-singularity-live-") }, "Successful recovery leaked a backup")
        }
        if scenario == "recover-valid-backup" {
            precondition(value == "ok:\(recoveryBackup.lastPathComponent)" && !events.snapshot.contains("download"),
                         "Valid backup was not recovered before downloading")
            precondition((try? Data(contentsOf: recoveryBackup.appendingPathComponent("frame01.png"))) ==
                         (try? Data(contentsOf: fixture.appendingPathComponent("frames/frame01.png"))) &&
                         !fm.fileExists(atPath: destination.path), "Verified backup was not preserved exactly")
        }
        if ["recover-wrong-hash", "recover-extra", "recover-occupied",
            "recover-symlink-backup", "recover-symlink-frame", "recover-hardlink-frame",
            "recover-wrong-name", "recover-cancel"].contains(scenario) {
            precondition(value.hasPrefix("error:") && fm.fileExists(atPath: recoveryBackup.path),
                         "Invalid or occupied backup case changed the backup")
            if scenario == "recover-occupied" {
                precondition((try? Data(contentsOf: destination)) == Data("foreign".utf8),
                             "Recovery overwrote an occupied destination")
            }
        }
        if scenario == "cache-hit" {
            precondition(value.hasPrefix("ok:") && !events.snapshot.contains("download"))
            precondition(!fm.fileExists(atPath: saved.path), "Fast path must not newly save manifest")
        }
        if fixture.lastPathComponent == "valid" && scenario == "normal" {
            precondition(value.hasPrefix("ok:"))
            precondition((try? Data(contentsOf: destination.appendingPathComponent("frame17.png"))) != nil)
            precondition(fm.fileExists(atPath: saved.path))
        }
        if scenario == "bad-hash" || scenario == "http-download" || scenario == "bad-size" {
            precondition(value.hasPrefix("error:") && !events.snapshot.contains("mkdir.stage"))
            precondition((try? Data(contentsOf: destination.appendingPathComponent("frame01.png"))) == oldDestination)
        }
        if scenario == "cancel-download" { precondition(value.hasPrefix("error:") && !events.snapshot.contains("mkdir.stage")) }
        if ["cache-oversize", "cache-symlink"].contains(scenario) {
            precondition(value.hasPrefix("error:") && !events.snapshot.contains("download"))
        }
        if scenario == "save-fails" {
            precondition(value.hasPrefix("error:") && fm.fileExists(atPath: destination.appendingPathComponent("frame17.png").path))
        }
        if scenario == "save-fails-with-cache" {
            precondition(value.hasPrefix("error:"), "The injected manifest publication must fail")
            precondition((try? Data(contentsOf: destination.appendingPathComponent("frame01.png"))) == oldDestination,
                         "Failed manifest publication must restore the prior cache")
        }
        if scenario == "stage-publish-fails" {
            precondition(value.hasPrefix("error:"), "The injected staging move must fail")
            precondition((try? Data(contentsOf: destination.appendingPathComponent("frame01.png"))) == oldDestination,
                         "A failed staging move must preserve the prior cache")
        }
        if scenario == "move-fails" && owned {
            precondition(value.hasPrefix("error:"), "The injected cache move must fail")
            precondition((try? Data(contentsOf: destination.appendingPathComponent("frame01.png"))) == oldDestination,
                         "A failed cache move must preserve the prior cache")
        }
        return Result(value: value, events: events.snapshot, files: snapshot)
    }

    static func main() async throws {
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let runRoot = FileManager.default.temporaryDirectory.appendingPathComponent("eagle-package-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: runRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: runRoot) }
        let variants = ["valid", "deflated", "missing", "extra", "path", "directory", "empty", "huge", "badpng", "dimensions", "framehash", "badzip"]
        let scenarios = ["normal", "cache-hit", "cache-corrupt", "cache-missing", "cache-empty", "cache-huge", "replace",
                         "root-fails", "mkdir-fails", "stage-fails", "save-fails", "unsupported", "bad-hash", "bad-size",
                         "download-fails", "http-download", "nonhttp-download", "cancel-download"]
        var cases = 0
        func check(_ variant: String, _ scenario: String, _ supplied: Bool) async throws {
            let caseRoot = runRoot.appendingPathComponent("case-\(cases)")
            let a = try await exercise(root: caseRoot.appendingPathComponent("public"), fixture: fixtures.appendingPathComponent(variant), scenario: scenario, supplied: supplied, owned: false)
            let b = try await exercise(root: caseRoot.appendingPathComponent("owned"), fixture: fixtures.appendingPathComponent(variant), scenario: scenario, supplied: supplied, owned: true)
            // The intentional cache swap retains the old destination until
            // publication, so the public implementation's recursive removal
            // event is absent. All other events and final files still match.
            let oldEvents = a.events.filter { $0 != "remove.singularity-live-v1" }
            let newEvents = b.events.filter { !$0.hasPrefix("remove..previous-singularity-live-") }
            precondition(a.value == b.value && a.files == b.files && oldEvents == newEvents,
                         "Parity: \(variant)/\(scenario)/\(supplied)\n\(a)\n\(b)")
            try FileManager.default.removeItem(at: caseRoot)
            cases += 1
        }
        for supplied in [false, true] {
            for scenario in scenarios { try await check("valid", scenario, supplied) }
            for variant in variants.dropFirst() { try await check(variant, "normal", supplied) }
        }
        for scenario in ["offline", "no-cache", "bad-cache", "cache-oversize", "cache-symlink", "http-manifest", "nonhttp-manifest", "manifest-limit", "manifest-oversize", "malformed", "wrong-id", "cancel-manifest"] {
            try await check("valid", scenario, false)
        }
        let ownedRoot = runRoot.appendingPathComponent("owned-stage-publish-fails")
        _ = try await exercise(root: ownedRoot, fixture: fixtures.appendingPathComponent("valid"),
                               scenario: "stage-publish-fails", supplied: true, owned: true)
        let preSwapRoot = runRoot.appendingPathComponent("owned-before-swap-fails")
        _ = try await exercise(root: preSwapRoot, fixture: fixtures.appendingPathComponent("valid"),
                               scenario: "move-fails", supplied: true, owned: true)
        let recoveryRoot = runRoot.appendingPathComponent("owned-recovery-fails")
        _ = try await exercise(root: recoveryRoot, fixture: fixtures.appendingPathComponent("valid"),
                               scenario: "recovery-fails", supplied: true, owned: true)
        let manifestRoot = runRoot.appendingPathComponent("owned-manifest-fails")
        _ = try await exercise(root: manifestRoot, fixture: fixtures.appendingPathComponent("valid"),
                               scenario: "save-fails-with-cache", supplied: true, owned: true)
        for scenario in ["recover-valid-backup", "recover-wrong-hash", "recover-extra", "recover-occupied",
                         "recover-symlink-backup", "recover-symlink-frame", "recover-hardlink-frame",
                         "recover-wrong-name", "recover-cancel"] {
            _ = try await exercise(root: runRoot.appendingPathComponent("owned-\(scenario)"),
                                   fixture: fixtures.appendingPathComponent("valid"),
                                   scenario: scenario, supplied: false, owned: true)
        }
        print("PASS: 9 selective backup/cancellation states preserve valid and rejected snapshots")
        print("PASS: \(cases) public/owned package scenarios with actual UIKit, CryptoKit, ZIP and temporary filesystem")
        print("PASS: manifest/network/cache paths, 17-frame validation, stored/deflated archives, corrupt inputs, cleanup, worker cancellation and failure ordering; no live network or native applying")
    }
}
