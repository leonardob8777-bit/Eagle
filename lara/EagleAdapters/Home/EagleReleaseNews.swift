import Combine
import Foundation

/// The Customize options this version of Eagle brings something new to. Each shows NEW until it is
/// opened once. Kept per version, so installing a new IPA over an existing Eagle shows that version's
/// news again, while a plain relaunch remembers what was already opened.
@MainActor
final class EagleReleaseNews: ObservableObject {
    static let shared = EagleReleaseNews(defaults: .standard)

    /// What 1.0.7 brings, matching its updates window. Update it with each release (EagleHomeToolRoute IDs).
    private static let version = "1.0.7"
    private static let sections: Set<EagleHomeToolRoute> = [
        .wallpapers, .passcode, .islandGallery, .dockGallery,
        .cards, .dock, .homeLabelColor, .completeStyles,
    ]

    private static var storageKey: String { "eagle.releaseNews.\(version).opened" }

    @Published private var opened: Set<String>
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        opened = Set(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    func isNew(_ route: EagleHomeToolRoute) -> Bool {
        Self.sections.contains(route) && !opened.contains(route.rawValue)
    }

    func markSeen(_ route: EagleHomeToolRoute) {
        guard isNew(route) else { return }
        opened.insert(route.rawValue)
        defaults.set(opened.sorted(), forKey: Self.storageKey)
    }
}
