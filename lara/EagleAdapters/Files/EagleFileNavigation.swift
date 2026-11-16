// Navigation state extracted from SantanderView.swift.
// Original author: ruter, 15/02/2026.

import Combine

@MainActor
final class EagleFileNavigation: ObservableObject {
    @Published var root: EagleFileItem
    @Published var stack: [EagleFileItem] = []

    init(root: EagleFileItem) {
        self.root = root
    }

    func go(_ item: EagleFileItem) {
        root = item
        stack.removeAll()
    }
}
