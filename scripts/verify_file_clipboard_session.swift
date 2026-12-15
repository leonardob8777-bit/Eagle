import Combine
import Foundation

nonisolated final class ClipboardLeaseProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 1
    private var preparing = false
    private var operations = 0
    private var begins = 0
    private var ends = 0

    func reservation() -> EagleFileBrowserReadReservation {
        lock.lock()
        let captured = generation
        lock.unlock()
        return EagleFileBrowserReadReservation(
            generation: captured,
            begin: { [self] expected in
                lock.lock()
                defer { lock.unlock() }
                begins += 1
                guard !preparing, generation == expected else { return false }
                operations += 1
                return true
            },
            end: { [self] in
                lock.lock()
                defer { lock.unlock() }
                precondition(operations > 0)
                operations -= 1
                ends += 1
            }
        )
    }

    func completePrepare() {
        lock.lock()
        defer { lock.unlock() }
        precondition(operations == 0)
        generation += 1
    }

    func setPreparing(_ value: Bool) {
        lock.lock()
        preparing = value
        lock.unlock()
    }

    func activeCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return operations
    }

    func counts() -> (begins: Int, ends: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (begins, ends)
    }
}

@main struct Checks {
    @MainActor static func main() {
        let native = ClipboardLeaseProbe()
        let clipboard = EagleFileClipboard()
        let old = EagleFileClipboardItem(path: "/session1/source", isdir: false, name: "source")
        clipboard.set(item: old, source: .vfs(reservation: native.reservation()))
        guard let copied = clipboard.selection else { preconditionFailure("Copy lost its source") }
        precondition(copied.item.path == old.path && clipboard.item?.name == "source")

        let destination = native.reservation()
        precondition(destination.begin(destination.generation))
        var writes = 0
        precondition(copied.source.withCurrentSession(failure: false) {
            precondition(native.activeCount() == 2,
                         "Source and destination leases were not held together")
            writes += 1
            return true
        })
        destination.end()
        precondition(writes == 1 && native.activeCount() == 0)

        native.completePrepare()
        let freshDestination = native.reservation()
        precondition(freshDestination.begin(freshDestination.generation))
        precondition(!copied.source.withCurrentSession(failure: false) {
            writes += 1
            return true
        })
        freshDestination.end()
        precondition(writes == 1, "Old VFS clipboard source wrote into a new session")

        clipboard.set(item: EagleFileClipboardItem(path: "/local/source", isdir: false, name: "local"),
                      source: .sandbox)
        guard let local = clipboard.selection else { preconditionFailure("Local copy disappeared") }
        native.setPreparing(true)
        let beforeLocal = native.counts().begins
        precondition(local.source.withCurrentSession(failure: false) {
            writes += 1
            return true
        })
        native.setPreparing(false)
        precondition(writes == 2 && native.counts().begins == beforeLocal,
                     "Sandbox copy unexpectedly required a native lease")

        let busy = EagleFileClipboardSource.vfs(reservation: native.reservation())
        native.setPreparing(true)
        precondition(!busy.withCurrentSession(failure: false) { writes += 1; return true })
        native.setPreparing(false)
        let counts = native.counts()
        precondition(native.activeCount() == 0 && counts.begins == counts.ends + 2,
                     "A successful clipboard reservation was not balanced")
        print("PASS: clipboard source/destination leases, stale and busy VFS rejection, sandbox source, balanced reservations")
    }
}
