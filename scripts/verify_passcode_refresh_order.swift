import Foundation

@MainActor final class EagleNewItems {
    enum Kind { case passcode }
    static let shared = EagleNewItems()
    private(set) var observed: [[String]] = []
    func observe(_ kind: Kind, ids: [String]) { observed.append(ids) }
}

actor DeferredPasscodeCatalog {
    private var pending: [(URLRequest, CheckedContinuation<(Data, URLResponse), Error>)] = []

    func request(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            pending.append((request, continuation))
        }
    }

    func count() -> Int { pending.count }

    func finish(_ index: Int, name: String, themeID: String) {
        let request = pending[index].0
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
        )!
        let catalog = """
        {"schemaVersion":1,"repo_name":"\(name)","themes":[{
        "id":"\(themeID)","name":"\(name)","preview":"https://example.test/preview.png",
        "url":"https://example.test/theme.passthm",
        "sha256":"\(String(repeating: "a", count: 64))","byteCount":1}]}
        """
        pending[index].1.resume(returning: (Data(catalog.utf8), response))
    }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let catalog = DeferredPasscodeCatalog()
        let store = EaglePasscodeGalleryStore(transport: EaglePasscodeGalleryTransport(
            requestData: { try await catalog.request($0) },
            urlData: { _ in throw URLError(.unsupportedURL) }
        ))

        let older = Task { await store.refreshRepos() }
        while await catalog.count() < 1 { await Task.yield() }
        let newer = Task { await store.refreshRepos(forceRefresh: true) }
        while await catalog.count() < 2 { await Task.yield() }

        await catalog.finish(1, name: "New", themeID: "new")
        await newer.value
        precondition(store.themes.map(\.id) == ["new"])
        precondition(EagleNewItems.shared.observed == [["new"]])
        precondition(!store.isLoading && store.loadError == nil)

        await catalog.finish(0, name: "Old", themeID: "old")
        await older.value
        precondition(store.themes.map(\.id) == ["new"])
        precondition(EagleNewItems.shared.observed == [["new"]])
        precondition(!store.isLoading && store.loadError == nil)
        print("PASS: late passcode catalog cannot replace a newer refresh or report stale new items")
    }
}
