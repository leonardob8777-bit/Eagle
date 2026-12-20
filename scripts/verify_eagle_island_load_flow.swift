import Foundation

@MainActor final class Host {
    var events: [String] = []
    var loading = false
    var status: EagleIslandGalleryLoadStatus = .idle
    var themes = ["old"]
    var selected = "old"
    var result = EagleIslandGalleryCatalogResult(themes: ["new"], source: .network)
    var fail = false
    var suspend = false
    var pending: CheckedContinuation<Void, Never>?

    func run(force: Bool = false) async {
        await EagleIslandGalleryLoadFlow.load(
            force: force,
            readLoading: {
                events.append("read:\(loading)")
                return loading
            },
            writeLoading: {
                loading = $0
                events.append("loading:\($0)")
            },
            hasCurrentThemes: {
                events.append("has:\(!themes.isEmpty)")
                return !themes.isEmpty
            },
            fetch: { force in
                events.append("fetch:\(force)")
                if suspend { await withCheckedContinuation { pending = $0 } }
                if fail { throw URLError(.notConnectedToInternet) }
                return result
            },
            writeThemes: {
                themes = $0
                events.append("themes:\($0)")
            },
            writeStatus: {
                status = $0
                events.append("status:\($0)")
            },
            restoreSelection: {
                events.append("restore")
                if !themes.contains(selected) { selected = themes.first ?? "" }
            },
            synchronizeSelection: { events.append("sync") }
        )
    }
}

@MainActor func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<10_000 {
        if condition() { return }
        await Task.yield()
    }
    fatalError("Timed out waiting for suspended fetch")
}

@main struct Checks {
    @MainActor static func main() async {
        let network = Host()
        await network.run(force: true)
        precondition(network.themes == ["new"] && network.selected == "new" && network.status == .fresh)
        precondition(network.events == ["read:false", "loading:true", "fetch:true", "themes:[\"new\"]",
                                        "restore", "sync", "status:fresh", "loading:false"])

        let cachedEmpty = Host()
        cachedEmpty.themes = []
        cachedEmpty.selected = "remote"
        cachedEmpty.result = EagleIslandGalleryCatalogResult(themes: ["remote"], source: .cache)
        await cachedEmpty.run()
        precondition(cachedEmpty.themes == ["remote"] && cachedEmpty.selected == "remote")
        precondition(cachedEmpty.status == .cached && cachedEmpty.events.contains("restore"))

        let cachedExisting = Host()
        cachedExisting.result = EagleIslandGalleryCatalogResult(themes: ["stale"], source: .cache)
        await cachedExisting.run(force: true)
        precondition(cachedExisting.themes == ["old"] && cachedExisting.selected == "old")
        precondition(cachedExisting.status == .cached)
        precondition(!cachedExisting.events.contains { $0.hasPrefix("themes:") || $0 == "restore" || $0 == "sync" })

        cachedExisting.result = EagleIslandGalleryCatalogResult(themes: ["recent"], source: .network)
        await cachedExisting.run(force: true)
        precondition(cachedExisting.themes == ["recent"] && cachedExisting.selected == "recent")
        precondition(cachedExisting.status == .fresh)

        let failure = Host()
        failure.fail = true
        await failure.run(force: true)
        precondition(failure.themes == ["old"] && failure.selected == "old" && failure.status == .failed)
        precondition(!failure.events.contains { $0.hasPrefix("themes:") || $0 == "restore" })

        let overlap = Host()
        overlap.suspend = true
        let first = Task { await overlap.run(force: true) }
        await waitUntil { overlap.pending != nil }
        let eventsBeforeSecond = overlap.events
        await overlap.run(force: false)
        precondition(overlap.events == eventsBeforeSecond + ["read:true"])
        overlap.pending?.resume()
        overlap.pending = nil
        await first.value
        precondition(overlap.status == .fresh && !overlap.loading)

        let cancelled = Host()
        cancelled.suspend = true
        let task = Task { await cancelled.run(force: true) }
        await waitUntil { cancelled.pending != nil }
        task.cancel()
        cancelled.pending?.resume()
        cancelled.pending = nil
        await task.value
        precondition(!cancelled.loading && cancelled.status == .idle)
        precondition(cancelled.themes == ["old"] && cancelled.selected == "old")
        precondition(!cancelled.events.contains { $0.hasPrefix("themes:") || $0.hasPrefix("status:") })

        print("PASS: network, cached first load, stale-cache preservation, retry, failure, overlap and cancellation")
    }
}
