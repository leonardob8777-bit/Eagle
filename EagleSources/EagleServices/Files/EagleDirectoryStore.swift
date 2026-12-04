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
                self.allitems = listing.items
                self.shownitems = shown
                self.emptymsg = empty
                self.loading = false
            }
        }
    }

    func cancel() {
        latestTicket?.cancel()
        latestTicket = nil
        latestRequest = nil
        loading = false
    }
}
