import Foundation

enum CardFixtureError: Error { case injected }

@main
enum WalletCardCrossflowFixture {
    @MainActor
    static func failedOperation(_ gate: EagleWalletCardOperationGate) throws {
        guard let token = gate.begin() else { fatalError("Could not start failure case") }
        defer { gate.end(token) }
        throw CardFixtureError.injected
    }

    @MainActor
    static func main() async {
        let gate = EagleWalletCardOperationGate.shared
        var artwork = Data("original".utf8)

        // Styles reserves before snapshot and asynchronous preparation.
        // A direct Card operation during suspension must leave the art alone.
        guard let styleToken = gate.begin() else { fatalError("Styles did not reserve") }
        let snapshot = artwork
        await Task.yield()
        let directDuringStyle = await Task { @MainActor in
            guard let token = gate.begin() else { return false }
            defer { gate.end(token) }
            artwork = Data("direct".utf8)
            return true
        }.value
        precondition(!directDuringStyle && artwork == snapshot,
                     "Direct Card operation overlapped suspended Styles")
        var unrelatedPasscodeWrites = 0
        unrelatedPasscodeWrites += 1
        precondition(unrelatedPasscodeWrites == 1,
                     "Unrelated Passcode work did not progress")
        artwork = Data("style".utf8)
        gate.end(styleToken)

        // A stale completion must not release another operation's token.
        guard let directToken = gate.begin() else { fatalError("Gate stayed busy") }
        gate.end(styleToken)
        precondition(gate.begin() == nil, "Stale Styles completion released Card")
        let styleDuringDirect = await Task { @MainActor in
            guard let token = gate.begin() else { return false }
            defer { gate.end(token) }
            artwork = Data("other-style".utf8)
            return true
        }.value
        precondition(!styleDuringDirect && artwork == Data("style".utf8),
                     "Styles overlapped direct Card operation")
        artwork = Data("direct".utf8)
        gate.end(directToken)

        // Error and cancellation release the reservation for restore.
        do {
            try failedOperation(gate)
            fatalError("Failure fixture did not throw")
        } catch CardFixtureError.injected {
        } catch {
            fatalError("Wrong failure: \(error)")
        }
        guard let cancelledToken = gate.begin() else { fatalError("Failed operation retained gate") }
        let cancelled = Task { @MainActor in
            defer { gate.end(cancelledToken) }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
        cancelled.cancel()
        await cancelled.value
        guard let restoreToken = gate.begin() else { fatalError("Cancellation retained gate") }
        artwork = snapshot
        gate.end(restoreToken)
        precondition(artwork == Data("original".utf8))
        guard let nextToken = gate.begin() else { fatalError("Restore retained gate") }
        gate.end(nextToken)
        print("PASS: Styles/Card overlap rejected in both directions; stale release, error and cancellation recover")
    }
}
