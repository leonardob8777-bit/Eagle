import Foundation

@MainActor
private final class NetworkGate {
    struct Request {
        let item: String
        let liked: Bool
        let answer: CheckedContinuation<Int?, Never>
    }

    private(set) var requests: [Request] = []

    func send(_ item: String, liked: Bool) async -> Int? {
        await withCheckedContinuation { answer in
            requests.append(Request(item: item, liked: liked, answer: answer))
        }
    }

    func waitForRequests(_ count: Int) async {
        for _ in 0..<1_000 {
            if requests.count >= count { return }
            await Task.yield()
        }
        preconditionFailure("Expected \(count) network requests, got \(requests.count)")
    }
}

@main
private enum LikeMutationOrderContract {
    @MainActor
    static func main() async {
        let queue = EagleLikeMutationCoordinator()
        let network = NetworkGate()
        var visibleA = 10
        var visibleB = 4

        visibleA = queue.setLiked(kind: "dock", item: "a", liked: true, currentCount: visibleA,
            send: { await network.send("a", liked: $0) }, show: { visibleA = $0 })
        await network.waitForRequests(1)
        precondition(visibleA == 11 && network.requests[0].liked)

        visibleA = queue.setLiked(kind: "dock", item: "a", liked: false, currentCount: visibleA,
            send: { await network.send("a", liked: $0) }, show: { visibleA = $0 })
        precondition(visibleA == 10 && network.requests.count == 1,
                     "Same-item writes must wait for the earlier request")
        precondition(queue.preservingPending(kind: "dock", fetched: ["a": 99, "b": 8],
            visible: ["a": visibleA, "b": visibleB]) == ["a": 10, "b": 8],
            "A refresh must preserve pending local counts and update other items")

        visibleB = queue.setLiked(kind: "dock", item: "b", liked: true, currentCount: visibleB,
            send: { await network.send("b", liked: $0) }, show: { visibleB = $0 })
        await network.waitForRequests(2)
        precondition(network.requests[1].item == "b" && visibleB == 5,
                     "A different item should not wait for A")

        network.requests[0].answer.resume(returning: 11)
        await network.waitForRequests(3)
        precondition(network.requests[2].item == "a" && !network.requests[2].liked)
        precondition(visibleA == 10, "An earlier reply must not overwrite the latest intent")
        network.requests[2].answer.resume(returning: 10)
        network.requests[1].answer.resume(returning: 5)
        for _ in 0..<1_000 {
            if visibleA == 10 && visibleB == 5 &&
                queue.preservingPending(kind: "dock", fetched: ["a": 7, "b": 6],
                    visible: ["a": visibleA, "b": visibleB]) == ["a": 7, "b": 6] { break }
            await Task.yield()
        }
        precondition(visibleA == 10 && visibleB == 5)
        precondition(queue.preservingPending(kind: "dock", fetched: ["a": 7, "b": 6],
            visible: ["a": visibleA, "b": visibleB]) == ["a": 7, "b": 6],
            "Completed writes must release refresh protection")

        visibleA = queue.setLiked(kind: "dock", item: "a", liked: true, currentCount: visibleA,
            send: { await network.send("a", liked: $0) }, show: { visibleA = $0 })
        await network.waitForRequests(4)
        visibleA = queue.setLiked(kind: "dock", item: "a", liked: false, currentCount: visibleA,
            send: { await network.send("a", liked: $0) }, show: { visibleA = $0 })
        network.requests[3].answer.resume(returning: 11)
        await network.waitForRequests(5)
        network.requests[4].answer.resume(returning: nil)
        for _ in 0..<1_000 {
            if visibleA == 11 { break }
            await Task.yield()
        }
        precondition(visibleA == 11, "A failed final request must show the last confirmed server count")

        var visibleC = 1
        let backfill = Task {
            await queue.backfill(kind: "dock", item: "c", currentCount: visibleC,
                send: { await network.send("c", liked: true) })
        }
        await network.waitForRequests(6)
        visibleC = queue.setLiked(kind: "dock", item: "c", liked: false, currentCount: visibleC,
            send: { await network.send("c", liked: $0) }, show: { visibleC = $0 })
        precondition(network.requests.count == 6,
                     "An unlike must not overtake an older-favorite backfill")
        network.requests[5].answer.resume(returning: 1)
        await network.waitForRequests(7)
        precondition(!network.requests[6].liked)
        network.requests[6].answer.resume(returning: 0)
        let backfillSent = await backfill.value
        precondition(backfillSent)
        for _ in 0..<1_000 {
            if visibleC == 0 { break }
            await Task.yield()
        }
        precondition(visibleC == 0)

        let staleBackfill = await queue.backfill(kind: "dock", item: "c", currentCount: visibleC,
            send: { await network.send("c", liked: true) })
        precondition(staleBackfill && network.requests.count == 7,
                     "A stale favorite snapshot must not relike an item removed in this session")
        print("PASS: same-item write order, latest-intent count, independent items, refresh protection, failed final reply and backfill ordering")
    }
}
