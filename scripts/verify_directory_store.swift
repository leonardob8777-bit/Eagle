import Combine
import Foundation
import os

// Reads are simulated. The production store and collection rules are compiled unchanged.
nonisolated enum santanderfs {
    struct Read: Sendable {
        let listing: santanderlisting
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
    }

    static let pending = OSAllocatedUnfairLock(initialState: [Read]())

    static func enqueue(_ items: [EagleFileItem], empty: String? = nil) -> Read {
        let read = Read(listing: santanderlisting(items: items, empty: empty))
        pending.withLock { $0.append(read) }
        return read
    }

    static func listdir(item: santanderitem, readsbx: Bool) -> santanderlisting {
        precondition(!Thread.isMainThread)
        let read = pending.withLock { $0.removeFirst() }
        read.started.signal()
        precondition(read.release.wait(timeout: .now() + 5) == .success)
        return read.listing
    }

    static func recsearchsbx(root: String, query: String) -> [santanderitem] {
        fatalError("These scenarios must not request recursive access")
    }
}

@main
struct Checks {
    @MainActor
    static func main() async throws {
        let store = EagleDirectoryStore(
            item: EagleFileItem(path: "/fixture", isdir: true),
            readsbx: true, writevfs: false
        )
        let first = EagleFileItem(path: "/fixture/first", isdir: false)
        let last = EagleFileItem(path: "/fixture/last", isdir: false)
        var visibleEvents: [[String]] = []
        let subscription = store.$shownitems.sink { items in
            precondition(Thread.isMainThread)
            visibleEvents.append(items.map(\.path))
        }

        // The latest completed load remains visible if an older read finishes later.
        let oldRead = santanderfs.enqueue([first])
        store.load(query: "first")
        precondition(oldRead.started.wait(timeout: .now() + 3) == .success)
        let newRead = santanderfs.enqueue([last])
        store.load(query: "last")
        precondition(newRead.started.wait(timeout: .now() + 3) == .success)
        newRead.release.signal()
        try await waitUntil { !store.loading }
        precondition(store.allitems == [last] && store.shownitems == [last] && store.emptymsg == nil)
        oldRead.release.signal()
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(store.allitems == [last] && !visibleEvents.contains([first.path]))

        // An obsolete completion must not clear the spinner while the latest read waits.
        let prior = santanderfs.enqueue([first])
        store.load()
        precondition(prior.started.wait(timeout: .now() + 3) == .success)
        let latest = santanderfs.enqueue([], empty: "Unable to list directory.")
        store.load()
        precondition(latest.started.wait(timeout: .now() + 3) == .success)
        prior.release.signal()
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(store.loading && store.shownitems == [last])
        latest.release.signal()
        try await waitUntil { !store.loading }
        precondition(store.allitems.isEmpty && store.shownitems.isEmpty)
        precondition(store.emptymsg == "Unable to list directory.")

        // Sorting and hidden-file settings are captured when the request starts.
        let hidden = EagleFileItem(path: "/fixture/.hidden", isdir: false)
        let sorted = santanderfs.enqueue([first, hidden, last])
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
        withExtendedLifetime(subscription) {}
        print("PASS: latest directory results, pending spinner, failure message, setting snapshots and main-thread delivery")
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
