import Foundation
import Combine

/// Which gallery items are really new: ones that appear in the Eagle Gallery after Eagle has seen that
/// gallery once. The first time a gallery loads, everything in it is taken as known (nothing is new);
/// afterwards each added item is NEW for a week, or until it is opened.
@MainActor
final class EagleNewItems: ObservableObject {
    static let shared = EagleNewItems(defaults: .standard)

    enum Kind: String {
        case wallpaper, passcode
    }

    @Published private var records: [Kind: EagleGalleryNewsRecord] = [:]
    private let defaults: UserDefaults
    private let now: () -> Date

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        for kind in [Kind.wallpaper, .passcode] {
            if let data = defaults.data(forKey: Self.storageKey(kind)),
               let record = try? JSONDecoder().decode(EagleGalleryNewsRecord.self, from: data) {
                records[kind] = record
            }
        }
        pruneExpired()
    }

    func isNew(_ kind: Kind, _ id: String) -> Bool {
        records[kind]?.fresh[id] != nil
    }

    /// The gallery has at least one new item not yet opened.
    func hasNew(_ kind: Kind) -> Bool {
        !(records[kind]?.fresh.isEmpty ?? true)
    }

    /// Called with every item a gallery offers each time its catalog loads.
    func observe(_ kind: Kind, ids: [String]) {
        guard !ids.isEmpty else { return }
        guard var record = records[kind] else {
            // First look at this gallery: all of it is the starting point, not news.
            save(EagleGalleryNewsRecord(known: Set(ids)), kind)
            return
        }
        guard record.observe(ids, at: now()) else { return }
        save(record, kind)
    }

    /// The item was opened: it is no longer news.
    func markSeen(_ kind: Kind, _ id: String) {
        guard var record = records[kind], record.markSeen(id) else { return }
        save(record, kind)
    }

    private func pruneExpired() {
        let date = now()
        for (kind, var record) in records where record.pruneExpired(at: date) {
            save(record, kind)
        }
    }

    private func save(_ record: EagleGalleryNewsRecord, _ kind: Kind) {
        records[kind] = record
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: Self.storageKey(kind))
        }
    }

    private static func storageKey(_ kind: Kind) -> String {
        "eagle.newItems.\(kind.rawValue)"
    }
}
