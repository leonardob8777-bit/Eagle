import Combine
import Foundation
import os

nonisolated struct FixtureReadEngine: EagleVFSReadAccess {
    func listDirectory(path: String) -> EagleVFSListResult { .failed(-1) }
    func readFile(path: String, maxSize: Int) -> Data? { nil }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? { nil }
    func fileSize(path: String) -> Int64 { -1 }
}

nonisolated final class DisplayedVFSSession: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var active = 0

    func snapshot(vfsReady: Bool = true) -> EagleFileBrowserReadSnapshot {
        lock.lock()
        let captured = generation
        lock.unlock()
        return EagleFileBrowserReadSnapshot(
            engine: FixtureReadEngine(), isVFSReady: vfsReady,
            nativeReservation: EagleFileBrowserReadReservation(
                generation: captured,
                begin: { [self] expected in
                    lock.lock()
                    defer { lock.unlock() }
                    guard generation == expected else { return false }
                    active += 1
                    return true
                },
                end: { [self] in
                    lock.lock()
                    defer { lock.unlock() }
                    precondition(active > 0)
                    active -= 1
                }
            )
        )
    }

    func completePrepare() {
        lock.lock()
        defer { lock.unlock() }
        precondition(active == 0)
        generation += 1
    }

    func prepareCanEnter() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active == 0
    }

    func activeCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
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

        // A completed listing can arrive on the main queue after Prepare
        // switched native sessions. It must not publish writable old rows.
        let vfsSession = DisplayedVFSSession()
        let vfsStore = EagleDirectoryStore(
            item: EagleFileItem(path: "/fixture", isdir: true),
            readsbx: false, writevfs: true,
            readDirectory: { item, sandbox, _ in ListingFixture.read(item, sandbox) },
            readSnapshot: { vfsSession.snapshot() }
        )
        let late = ListingFixture.enqueue([first])
        vfsStore.load()
        precondition(late.started.wait(timeout: .now() + 3) == .success)
        vfsSession.completePrepare()
        late.release.signal()
        try await waitUntil { !vfsStore.loading }
        precondition(vfsStore.shownitems.isEmpty && vfsStore.emptymsg == "VFS not ready.",
                     "Old VFS rows were published after Prepare")

        let fresh = ListingFixture.enqueue([last])
        vfsStore.load()
        precondition(fresh.started.wait(timeout: .now() + 3) == .success)
        fresh.release.signal()
        try await waitUntil { !vfsStore.loading }
        precondition(vfsStore.shownitems == [last])
        guard let oldReplaceRow = vfsStore.displayedNativeRow(for: last) else {
            preconditionFailure("VFS row lost its captured listing")
        }
        precondition(vfsStore.vfsSourceReservation(for: oldReplaceRow)?.generation != nil,
                     "Current VFS Copy lost its native source generation")
        var writeCount = 0
        let wrote = vfsStore.withDisplayedVFSWrite(for: oldReplaceRow) {
            precondition(!vfsSession.prepareCanEnter(),
                         "Prepare entered during a displayed-row VFS write")
            writeCount += 1
            return true
        }
        precondition(wrote && writeCount == 1 && vfsSession.activeCount() == 0)
        precondition(vfsStore.displayedNativeRow(for: first) == nil)
        precondition(writeCount == 1, "A row outside the current listing was written")
        let refreshing = ListingFixture.enqueue([last])
        vfsStore.load()
        precondition(refreshing.started.wait(timeout: .now() + 3) == .success)
        precondition(!vfsStore.withDisplayedVFSWrite(for: oldReplaceRow) { writeCount += 1; return true })
        precondition(writeCount == 1, "A row was written while its listing refreshed")
        refreshing.release.signal()
        try await waitUntil { !vfsStore.loading }
        // A retained context menu can fire after the same path is published
        // again. Its old publication ID must not rebind to the new snapshot.
        precondition(vfsStore.shownitems == [last])
        precondition(!vfsStore.withDisplayedVFSWrite(for: oldReplaceRow) { writeCount += 1; return true })
        precondition(vfsStore.vfsSourceReservation(for: oldReplaceRow) == nil,
                     "Old VFS Copy rebound to the refreshed listing")
        guard let freshReplaceRow = vfsStore.displayedNativeRow(for: last) else {
            preconditionFailure("Refreshed VFS row lost its captured listing")
        }
        precondition(vfsStore.vfsSourceReservation(for: freshReplaceRow)?.generation != nil)
        precondition(vfsStore.withDisplayedVFSWrite(for: freshReplaceRow) {
            precondition(!vfsSession.prepareCanEnter())
            writeCount += 1
            return true
        })
        precondition(writeCount == 2 && vfsSession.activeCount() == 0)
        vfsSession.completePrepare()
        precondition(!vfsStore.withDisplayedVFSWrite(for: freshReplaceRow) { writeCount += 1; return true })
        precondition(vfsStore.vfsSourceReservation(for: freshReplaceRow) == nil,
                     "VFS Copy accepted a source from the previous Prepare session")
        precondition(writeCount == 2, "An old displayed row wrote into the new VFS session")

        // APFS permissions also work in SBX mode, where the VFS readiness
        // bit is false. The shown row still carries the native generation.
        let sandboxSession = DisplayedVFSSession()
        let sandboxStore = EagleDirectoryStore(
            item: EagleFileItem(path: "/fixture", isdir: true),
            readsbx: true, writevfs: false,
            readDirectory: { item, sandbox, _ in ListingFixture.read(item, sandbox) },
            readSnapshot: { sandboxSession.snapshot(vfsReady: false) }
        )
        let sandboxRead = ListingFixture.enqueue([last])
        sandboxStore.load()
        precondition(sandboxRead.started.wait(timeout: .now() + 3) == .success)
        sandboxRead.release.signal()
        try await waitUntil { !sandboxStore.loading }
        guard let oldPermissionRow = sandboxStore.displayedNativeRow(for: last) else {
            preconditionFailure("SBX row lost its captured native generation")
        }
        precondition(sandboxStore.vfsSourceReservation(for: oldPermissionRow) == nil,
                     "SBX clipboard source unexpectedly required VFS")
        var clearCount = 0
        var permissionCount = 0
        precondition(sandboxStore.withDisplayedAPFSPermission(for: oldPermissionRow) {
            precondition(!sandboxSession.prepareCanEnter(),
                         "Prepare entered during an APFS permission action")
            clearCount += 1
            permissionCount += 1
            return true
        })
        precondition(clearCount == 1 && permissionCount == 1 && sandboxSession.activeCount() == 0)
        precondition(sandboxStore.displayedNativeRow(for: first) == nil,
                     "An absent row received a native permission token")

        // A sheet can outlive a refresh whose new listing has the SAME path.
        // Even without Prepare, the old sheet's publication token must fail.
        let samePathRead = ListingFixture.enqueue([last])
        sandboxStore.load()
        precondition(samePathRead.started.wait(timeout: .now() + 3) == .success)
        precondition(!sandboxStore.withDisplayedAPFSPermission(for: oldPermissionRow) {
            clearCount += 1; return true
        })
        samePathRead.release.signal()
        try await waitUntil { !sandboxStore.loading }
        precondition(!sandboxStore.withDisplayedAPFSPermission(for: oldPermissionRow) {
            clearCount += 1; return true
        })
        guard let newPermissionRow = sandboxStore.displayedNativeRow(for: last) else {
            preconditionFailure("Refreshed SBX row lost native generation")
        }
        precondition(sandboxStore.withDisplayedAPFSPermission(for: newPermissionRow) {
            permissionCount += 1; return true
        })
        sandboxSession.completePrepare()
        precondition(!sandboxStore.withDisplayedAPFSPermission(for: newPermissionRow) {
            clearCount += 1; return true
        })
        precondition(clearCount == 1 && permissionCount == 2,
                     "Old permission sheet reached immutable clear or native write")

        let noNativeStore = EagleDirectoryStore(
            item: EagleFileItem(path: "/fixture", isdir: true),
            readsbx: true, writevfs: false,
            readDirectory: { item, sandbox, _ in ListingFixture.read(item, sandbox) },
            readSnapshot: { EagleFileBrowserReadSnapshot(engine: FixtureReadEngine(), isVFSReady: false) }
        )
        let noNativeRead = ListingFixture.enqueue([last])
        noNativeStore.load()
        precondition(noNativeRead.started.wait(timeout: .now() + 3) == .success)
        noNativeRead.release.signal()
        try await waitUntil { !noNativeStore.loading }
        precondition(noNativeStore.shownitems == [last] && noNativeStore.displayedNativeRow(for: last) == nil,
                     "SBX listing should remain visible while unavailable APFS is disabled")

        let vfsPermissionRead = ListingFixture.enqueue([last])
        vfsStore.load()
        precondition(vfsPermissionRead.started.wait(timeout: .now() + 3) == .success)
        vfsPermissionRead.release.signal()
        try await waitUntil { !vfsStore.loading }
        guard let vfsPermissionRow = vfsStore.displayedNativeRow(for: last) else {
            preconditionFailure("VFS row lost APFS permission generation")
        }
        precondition(vfsStore.withDisplayedAPFSPermission(for: vfsPermissionRow) {
            precondition(!vfsSession.prepareCanEnter())
            permissionCount += 1
            return true
        })
        precondition(permissionCount == 3 && vfsSession.activeCount() == 0)

        withExtendedLifetime(subscription) {}
        print("PASS: latest directory results, VFS Replace and SBX/VFS APFS row sessions, same-path refresh rejection, balanced reservations, recursive read gate and main-thread delivery")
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
