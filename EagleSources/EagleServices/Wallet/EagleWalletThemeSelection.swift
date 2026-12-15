import CryptoKit
import Foundation

/// Gallery preferences are separate from Wallet's original-artwork backups.
/// An active badge is shown only while the card's current bytes still match
/// the artwork Eagle last wrote for that card.
@MainActor
struct EagleWalletThemeSelection {
    var defaults: UserDefaults = .standard

    private static let favoritesKey = "eagle.wallet.themes.favorites.v1"
    private static let activeKey = "eagle.wallet.themes.active.v1"

    func favorites() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
            .filter { EagleWalletTheme.contains($0) }
    }

    func setFavorite(_ favorite: Bool, themeID: String) {
        guard EagleWalletTheme.contains(themeID) else { return }
        // Preserve previously stored IDs when changing a favorite, even if an
        // older theme is not in the current catalog.
        var ids = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        if favorite { ids.insert(themeID) } else { ids.remove(themeID) }
        defaults.set(ids.sorted(), forKey: Self.favoritesKey)
    }

    func activeThemeID(for card: EagleWalletCard, currentArtwork: Data?) -> String? {
        guard let data = currentArtwork,
              let record = activeRecords()[card.imgpath],
              let id = record["id"], EagleWalletTheme.contains(id),
              record["sha256"] == digest(data) else { return nil }
        return id
    }

    /// The gallery opened without a card may label a theme active only when
    /// there is exactly one possible card. With several cards, an active ID
    /// belongs to a specific card and must not imply a global selection.
    func activeThemeID(
        forOnlyCardIn cards: [EagleWalletCard],
        currentArtwork: (EagleWalletCard) -> Data?
    ) -> String? {
        guard cards.count == 1, let card = cards.first else { return nil }
        return activeThemeID(for: card, currentArtwork: currentArtwork(card))
    }

    func markApplied(_ themeID: String, to card: EagleWalletCard, artwork: Data) {
        guard EagleWalletTheme.contains(themeID) else { return }
        var records = activeRecords()
        records[card.imgpath] = ["id": themeID, "sha256": digest(artwork)]
        defaults.set(records, forKey: Self.activeKey)
    }

    func clearActive(for card: EagleWalletCard) {
        var records = activeRecords()
        records.removeValue(forKey: card.imgpath)
        defaults.set(records, forKey: Self.activeKey)
    }

    private func activeRecords() -> [String: [String: String]] {
        defaults.dictionary(forKey: Self.activeKey) as? [String: [String: String]] ?? [:]
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
