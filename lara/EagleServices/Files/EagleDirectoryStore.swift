// Directory loading extracted from DirectoryView.swift.
// Original author: lunginspector, 22/05/2026.

import Combine
import Foundation

@MainActor
final class EagleDirectoryStore: ObservableObject {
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

    init(item: EagleFileItem, readsbx: Bool, writevfs: Bool) {
        self.item = item
        self.readsbx = readsbx
        self.writevfs = writevfs
    }

    func load(query: String = "") {
        let request = UUID()
        latestRequest = request
        loading = true
        let item = item
        let readsbx = readsbx
        let sort = sort
        let showhidden = showhidden
        let recsearch = recsearch

        DispatchQueue.global(qos: .userInitiated).async {
            let listing = santanderfs.listdir(item: item, readsbx: readsbx)
            let shown = santanderfs.filteritems(
                all: listing.items,
                base: item.path,
                query: query,
                showhidden: showhidden,
                recsearch: recsearch,
                sort: sort,
                readsbx: readsbx
            )
            let empty = santanderfs.emptymessage(
                shown: shown,
                all: listing.items,
                query: query,
                showhidden: showhidden,
                fallback: listing.empty
            )

            DispatchQueue.main.async {
                guard self.latestRequest == request else { return }
                self.allitems = listing.items
                self.shownitems = shown
                self.emptymsg = empty
                self.loading = false
            }
        }
    }
}
