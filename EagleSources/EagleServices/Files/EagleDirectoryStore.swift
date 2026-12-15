// Directory loading extracted from DirectoryView.swift.
// Original author: lunginspector, 22/05/2026.

import Combine
import Foundation

@MainActor
final class EagleDirectoryStore: ObservableObject {
    typealias ReadDirectory = @Sendable (
        EagleFileItem, Bool, EagleFileBrowserReadSnapshot
    ) -> EagleDirectoryListing

    @Published var allitems: [EagleFileItem] = []
    @Published var shownitems: [EagleFileItem] = []
    @Published var emptymsg: String?
    @Published var loading = false

    let item: EagleFileItem
    let readsbx: Bool
    let writevfs: Bool

    var sort: EagleFileSortOrder = .az
    var showhidden = true
    var recsearch = false
    private var latestRequest: UUID?
    private var latestTicket: EagleFileBrowserReadTicket?
    private var displayedSnapshot: EagleFileBrowserReadSnapshot?
    private let readDirectory: ReadDirectory
    private let readSnapshot: @MainActor () -> EagleFileBrowserReadSnapshot

    init(
        item: EagleFileItem,
        readsbx: Bool,
        writevfs: Bool,
        readDirectory: @escaping ReadDirectory,
        readSnapshot: @escaping @MainActor () -> EagleFileBrowserReadSnapshot
    ) {
        self.item = item
        self.readsbx = readsbx
        self.writevfs = writevfs
        self.readDirectory = readDirectory
        self.readSnapshot = readSnapshot
    }

    func load(query: String = "") {
        latestTicket?.cancel()
        let ticket = EagleFileBrowserReadTicket()
        latestTicket = ticket
        let request = UUID()
        latestRequest = request
        loading = true
        let item = item
        let readsbx = readsbx
        let sort = sort
        let showhidden = showhidden
        let recsearch = recsearch
        let readDirectory = readDirectory
        let snapshot = readSnapshot()

        EagleFileBrowserReadWorker.queue.async {
            guard !ticket.isCancelled else { return }
            let listing = readDirectory(item, readsbx, snapshot)
            let shown = EagleFileCollection.visible(
                all: listing.items,
                query: query,
                showsHiddenFiles: showhidden,
                sort: sort,
                recursiveSearch: recsearch && readsbx
                    ? { EagleFilePaths.recursiveSearch(root: item.path, query: $0) }
                    : nil
            )
            let empty = EagleFileCollection.emptyMessage(
                shown: shown,
                all: listing.items,
                query: query,
                showsHiddenFiles: showhidden,
                fallback: listing.empty
            )

            DispatchQueue.main.async {
                guard self.latestRequest == request, !ticket.isCancelled else { return }
                let publish = {
                    self.allitems = listing.items
                    self.shownitems = shown
                    self.emptymsg = empty
                    self.displayedSnapshot = self.writevfs ? snapshot : nil
                    self.loading = false
                }
                if self.writevfs {
                    // The rows and the VFS write target must belong to the
                    // same native Prepare session. Hold that session until
                    // the rows are published on the main actor.
                    guard snapshot.withCurrentNativeSession(failure: false, operation: {
                        publish()
                        return true
                    }) else {
                        self.displayedSnapshot = nil
                        self.allitems = []
                        self.shownitems = []
                        self.emptymsg = "VFS not ready."
                        self.loading = false
                        return
                    }
                } else {
                    publish()
                }
            }
        }
    }

    /// A menu action can outlive the listing that supplied its row. Reserve
    /// that listing's native session through the entire synchronous overwrite.
    func withDisplayedVFSWrite(for entry: EagleFileItem, operation: () -> Bool) -> Bool {
        guard writevfs, !loading, shownitems.contains(entry),
              let displayedSnapshot else { return false }
        return displayedSnapshot.withCurrentNativeSession(failure: false, operation: operation)
    }

    func cancel() {
        latestTicket?.cancel()
        latestTicket = nil
        latestRequest = nil
        displayedSnapshot = nil
        loading = false
    }
}
