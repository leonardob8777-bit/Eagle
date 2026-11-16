import Foundation

nonisolated struct EagleGalleryNewsRecord: Codable {
    var known: Set<String>
    private(set) var fresh: [String: Date] = [:]

    private static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    mutating func observe(_ ids: [String], at date: Date) -> Bool {
        var changed = false
        for id in ids where known.insert(id).inserted {
            fresh[id] = date
            changed = true
        }
        return changed
    }

    mutating func markSeen(_ id: String) -> Bool {
        fresh.removeValue(forKey: id) != nil
    }

    mutating func pruneExpired(at date: Date) -> Bool {
        let cutoff = date.addingTimeInterval(-Self.lifetime)
        let remaining = fresh.filter { $0.value > cutoff }
        guard remaining.count != fresh.count else { return false }
        fresh = remaining
        return true
    }
}
