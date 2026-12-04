import Combine
import Foundation
import os

nonisolated struct FixtureReadEngine: EagleVFSReadAccess {
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func fileSize(path: String) -> Int64 { -1 }
}

// Listings are simulated. A temporary directory exercises the real recursive search.
nonisolated enum ListingFixture {
    struct Read: Sendable {
        let listing: EagleDirectoryListing
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
    }

    static let pending = OSAllocatedUnfairLock(initialState: [Read]())

    static func enqueue(_ items: [EagleFileItem], empty: String? = nil) -> Read {
        let read = Read(listing: EagleDirectoryListing(items: items, empty: empty))
        pending.withLock { $0.append(read) }
        return read
    }

    static func read(_ item: EagleFileItem, _ readsSandbox: Bool) -> EagleDirectoryListing {
        precondition(!Thread.isMainThread)
        let read = pending.withLock { $0.removeFirst() }
        read.started.signal()
        precondition(read.release.wait(timeout: .now() + 5) == .success)
        return read.listing
    }

}

@main
struct Checks {
    @MainActor
    static func main() async throws {
        let store = EagleDirectoryStore(
            item: EagleFileItem(path: "/fixture", isdir: true),
            readsbx: true, writevfs: false,
            readDirectory: { item, sandbox, _ in ListingFixture.read(item, sandbox) },
            readSnapshot: { EagleFileBrowserReadSnapshot(engine: FixtureReadEngine(), isVFSReady: true) }
        )
        let first = EagleFileItem(path: "/fixture/first", isdir: false)
        let last = EagleFileItem(path: "/fixture/last", isdir: false)
        var visibleEvents: [[String]] = []
        let subscription = store.$shownitems.sink { items in
            precondition(Thread.isMainThread)
            visibleEvents.append(items.map(\.path))
        }

        // Browser reads serialize; a pending old result cannot overwrite the
        // newer request once it gets its turn on the queue.
        let oldRead = ListingFixture.enqueue([first])
        store.load(query: "first")
        precondition(oldRead.started.wait(timeout: .now() + 3) == .success)
        let newRead = ListingFixture.enqueue([last])
        store.load(query: "last")
        precondition(newRead.started.wait(timeout: .now() + 0.05) == .timedOut)
        oldRead.release.signal()
        precondition(newRead.started.wait(timeout: .now() + 3) == .success)
        newRead.release.signal()
        try await waitUntil { !store.loading }
        precondition(store.allitems == [last] && store.shownitems == [last] && store.emptymsg == nil)
        precondition(store.allitems == [last] && !visibleEvents.contains([first.path]))

        // An obsolete completion must not clear the spinner while the latest read waits.
        let prior = ListingFixture.enqueue([first])
        store.load()
        precondition(prior.started.wait(timeout: .now() + 3) == .success)
        let latest = ListingFixture.enqueue([], empty: "Unable to list directory.")
        store.load()
        precondition(latest.started.wait(timeout: .now() + 0.05) == .timedOut)
        prior.release.signal()
        precondition(latest.started.wait(timeout: .now() + 3) == .success)
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(store.loading && store.shownitems == [last])
        latest.release.signal()
        try await waitUntil { !store.loading }
        precondition(store.allitems.isEmpty && store.shownitems.isEmpty)
        precondition(store.emptymsg == "Unable to list directory.")

        let cancelled = ListingFixture.enqueue([first])
        store.load()
        precondition(cancelled.started.wait(timeout: .now() + 3) == .success)
        store.cancel()
        cancelled.release.signal()
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(!store.loading && store.allitems.isEmpty && store.shownitems.isEmpty)

        // Sorting and hidden-file settings are captured when the request starts.
        let hidden = EagleFileItem(path: "/fixture/.hidden", isdir: false)
        let sorted = ListingFixture.enqueue([first, hidden, last])
        store.showhidden = false
        store.sort = .za
        store.load()
        precondition(sorted.started.wait(timeout: .now() + 3) == .success)
        store.showhidden = true
        store.sort = .az
        sorted.release.signal()
        try await waitUntil { !store.loading }
        precondition(store.allitems == [first, hidden, last])
        precondition(store.shownitems == [last, first])

        // Recursive search can find nested items outside the immediate listing,
        // and must stay disabled when Foundation reads are unavailable.
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("Match.txt")
        try Data().write(to: file)
        let parent = EagleFileItem(path: root.path, isdir: true)
        let childDirectory = EagleFileItem(path: directory.path, isdir: true)
        for readsSandbox in [true, false] {
            let search = EagleDirectoryStore(
                item: parent, readsbx: readsSandbox, writevfs: false,
                readDirectory: { item, sandbox, _ in
                    precondition(item == parent && sandbox == readsSandbox)
                    return ListingFixture.read(item, sandbox)
                },
                readSnapshot: { EagleFileBrowserReadSnapshot(engine: FixtureReadEngine(), isVFSReady: true) }
            )
            search.recsearch = true
            let read = ListingFixture.enqueue([childDirectory])
            search.load(query: "  match  ")
            precondition(read.started.wait(timeout: .now() + 3) == .success)
            search.recsearch = false
            read.release.signal()
            try await waitUntil { !search.loading }
            precondition(search.allitems == [childDirectory])
            precondition(search.shownitems.map(\.path) == (readsSandbox ? [file.path] : []))
            precondition(search.emptymsg == (readsSandbox ? nil : "No matching items."))
        }
        withExtendedLifetime(subscription) {}
        print("PASS: latest directory results, pending spinner, failure messages, setting snapshots, recursive read gate and main-thread delivery")
    }

    @MainActor
    static func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<200 {
            if ready() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Directory result did not arrive")
    }
}
