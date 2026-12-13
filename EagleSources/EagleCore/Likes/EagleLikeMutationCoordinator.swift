import Foundation

/// Serializes writes for each public like while allowing different items to update independently.
/// Local favorites live in their gallery stores; this only reconciles the public count.
@MainActor
final class EagleLikeMutationCoordinator {
    private struct Key: Hashable {
        let kind: String
        let item: String
    }

    private struct Pending {
        var confirmedCount: Int
        var revision: UInt64
        var tail: Task<Int?, Never>
    }

    private var pending: [Key: Pending] = [:]
    private var explicitlyUnliked: Set<Key> = []

    /// Returns the immediate count to show while the server writes are queued.
    func setLiked(
        kind: String,
        item: String,
        liked: Bool,
        currentCount: Int,
        send: @escaping @MainActor (Bool) async -> Int?,
        show: @escaping @MainActor (Int) -> Void
    ) -> Int {
        let key = Key(kind: kind, item: item)
        if liked { explicitlyUnliked.remove(key) } else { explicitlyUnliked.insert(key) }
        let prior = pending[key]
        let revision = (prior?.revision ?? 0) &+ 1
        let optimisticCount = max(0, currentCount + (liked ? 1 : -1))
        let task = Task { [weak self] () -> Int? in
            _ = await prior?.tail.value
            guard let self else { return nil }
            let confirmed = await send(liked)
            self.finish(key, revision: revision, confirmed: confirmed, show: show)
            return confirmed
        }
        pending[key] = Pending(
            confirmedCount: prior?.confirmedCount ?? currentCount,
            revision: revision,
            tail: task
        )
        return optimisticCount
    }

    /// Historical favorites use the same per-item lane so an unlike cannot overtake a backfill.
    func backfill(
        kind: String,
        item: String,
        currentCount: Int,
        send: @escaping @MainActor () async -> Int?
    ) async -> Bool {
        let key = Key(kind: kind, item: item)
        // The caller's historical favorite snapshot may predate a tap in this session.
        if explicitlyUnliked.contains(key) { return true }
        let prior = pending[key]
        let revision = (prior?.revision ?? 0) &+ 1
        let task = Task { [weak self] () -> Int? in
            _ = await prior?.tail.value
            guard let self else { return nil }
            let confirmed = await send()
            self.finish(key, revision: revision, confirmed: confirmed, show: { _ in })
            return confirmed
        }
        pending[key] = Pending(
            confirmedCount: prior?.confirmedCount ?? currentCount,
            revision: revision,
            tail: task
        )
        return await task.value != nil
    }

    /// An in-flight fetch may have started before a local tap. Preserve that tap in the UI.
    func preservingPending(kind: String, fetched: [String: Int], visible: [String: Int]) -> [String: Int] {
        var merged = fetched
        for (key, _) in pending where key.kind == kind {
            if let value = visible[key.item] { merged[key.item] = value }
        }
        return merged
    }

    private func finish(
        _ key: Key,
        revision: UInt64,
        confirmed: Int?,
        show: @MainActor (Int) -> Void
    ) {
        guard var state = pending[key] else { return }
        if let confirmed { state.confirmedCount = max(0, confirmed) }
        guard state.revision == revision else {
            pending[key] = state
            return
        }
        pending.removeValue(forKey: key)
        show(state.confirmedCount)
    }
}
