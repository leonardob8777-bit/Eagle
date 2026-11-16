import Combine
import Foundation
import CoreText

@MainActor final class Gate {
    var pending: [String: CheckedContinuation<String, Error>] = [:]
    func load(_ id: String) async throws -> String {
        try await withCheckedThrowingContinuation { pending[id] = $0 }
    }
    func finish(_ id: String, _ result: Result<String, Error>) { pending.removeValue(forKey: id)!.resume(with: result) }
    func started(_ id: String) async { while pending[id] == nil { await Task.yield() } }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fontURL = root.appendingPathComponent("font.ttc")
        let system = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        guard let original = CTFontCopyAttribute(system, kCTFontURLAttribute) as? URL else { fatalError("No host font fixture") }
        try FileManager.default.copyItem(at: original, to: fontURL)
        try EagleFontRepositoryTransport.validateFont(at: fontURL)
        for payload in [Data(), Data("<html>404 Not Found</html>".utf8), Data([0, 1, 2])] {
            let bad = root.appendingPathComponent("invalid.ttf")
            try payload.write(to: bad)
            precondition(!EagleFontRepositoryTransport.isFont(at: bad))
        }
        let url = URL(string: "https://example.test/font.ttf")!
        for status in [200, 204, 404, 500] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            do {
                try EagleFontRepositoryTransport.requireSuccess(response)
                precondition(status < 300)
            } catch { precondition(status >= 300) }
        }
        let nonce = UUID().uuidString
        let catalog = """
        {"repo_name":"\(nonce)","repo_author":"Test","fonts":[{"name":"Bad","url":"https://example.test/\(nonce).ttf"}],"emojis":[]}
        """
        let repo = try JSONDecoder().decode(EagleFontRepoData.self, from: Data(catalog.utf8))
        let invalidDownload = root.appendingPathComponent("download-body")
        try Data("HTML error body".utf8).write(to: invalidDownload)
        let domain = "feature-safety-\(nonce)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = EagleFontRepositoryStore(defaults: defaults, transport: EagleFontRepositoryTransport(
            catalogData: { _ in Data(catalog.utf8) }, downloadedFile: { _ in invalidDownload }))
        await store.dlfont(repo.fonts[0], repo: repo)
        precondition(!FileManager.default.fileExists(atPath: EagleFontRepositoryStore.localFontURL(repo: repo, font: repo.fonts[0])!.path))
        precondition(!FileManager.default.fileExists(atPath: invalidDownload.path))

        let coordinator = EagleComposerSelectionCoordinator()
        let gate = Gate()
        var events: [String] = []
        func begin(_ id: String) {
            coordinator.load(operation: { try await gate.load(id) },
                onSuccess: { events.append($0) }, onError: { _ in events.append("error:\(id)") },
                onFinish: { events.append("finish:\(id)") })
        }
        begin("A")
        await gate.started("A")
        begin("B")
        await gate.started("B")
        gate.finish("A", .success("stale"))
        for _ in 0..<30 { await Task.yield() }
        precondition(events.isEmpty && coordinator.isProcessing)
        gate.finish("B", .success("B"))
        while coordinator.isProcessing { await Task.yield() }
        precondition(events == ["B", "finish:B"])
        begin("C")
        await gate.started("C")
        begin("D")
        await gate.started("D")
        gate.finish("C", .failure(URLError(.cannotLoadFromNetwork)))
        for _ in 0..<30 { await Task.yield() }
        precondition(events == ["B", "finish:B"] && coordinator.isProcessing)
        coordinator.cancel()
        gate.finish("D", .success("cancelled"))
        for _ in 0..<30 { await Task.yield() }
        precondition(events == ["B", "finish:B"] && !coordinator.isProcessing)
        begin("E")
        await gate.started("E")
        gate.finish("E", .failure(URLError(.cannotLoadFromNetwork)))
        while coordinator.isProcessing { await Task.yield() }
        precondition(events == ["B", "finish:B", "error:E", "finish:E"])
        print("PASS: font HTTP/content validation and invalid-cache rejection; stale media successes/failures, cancellation and busy lifecycle")
    }
}
