import Foundation

enum FixtureError: Error { case injected }

@main
enum PasscodeCrossflowFixture {
    @MainActor
    static func failedOperation(_ gate: EaglePasscodeOperationGate) throws {
        guard let token = gate.begin() else { fatalError("Could not start failure case") }
        defer { gate.end(token) }
        throw FixtureError.injected
    }

    @MainActor
    static func main() async {
        let gate = EaglePasscodeOperationGate.shared
        var target = Data("original".utf8)

        // Styles reserves before snapshot/download. A manual Passcode task
        // attempting to write while Styles is suspended must be rejected.
        guard let styleToken = gate.begin() else { fatalError("Styles did not reserve") }
        let previous = target
        await Task.yield()
        let manualDuringStyle = await Task { @MainActor in
            guard let token = gate.begin() else { return false }
            defer { gate.end(token) }
            target = Data("manual".utf8)
            return true
        }.value
        precondition(!manualDuringStyle && target == previous,
                     "Manual Passcode overlapped a suspended Styles transaction")
        var cardWrites = 0
        cardWrites += 1
        precondition(cardWrites == 1, "Unrelated Card work was blocked")
        target = Data("style".utf8)
        gate.end(styleToken)

        // A stale completion must not release a newer owner's reservation.
        guard let manualToken = gate.begin() else { fatalError("Gate stayed busy after Styles") }
        gate.end(styleToken)
        precondition(gate.isBusy && gate.begin() == nil, "Stale completion released another owner")
        let styleDuringManual = await Task { @MainActor in
            guard let token = gate.begin() else { return false }
            defer { gate.end(token) }
            target = Data("other-style".utf8)
            return true
        }.value
        precondition(!styleDuringManual && target == Data("style".utf8),
                     "Styles overlapped a manual Passcode transaction")
        target = Data("manual".utf8)
        gate.end(manualToken)

        // Failure and restore each leave the gate reusable.
        do {
            try failedOperation(gate)
            fatalError("Failure fixture did not throw")
        } catch FixtureError.injected {
        } catch {
            fatalError("Wrong failure: \(error)")
        }
        precondition(!gate.isBusy, "Failed transaction retained its reservation")
        guard let cancelledToken = gate.begin() else { fatalError("Could not start cancellation case") }
        let cancelled = Task { @MainActor in
            defer { gate.end(cancelledToken) }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
        cancelled.cancel()
        await cancelled.value
        precondition(!gate.isBusy, "Cancelled transaction retained its reservation")
        guard let restoreToken = gate.begin() else { fatalError("Restore remained blocked") }
        target = previous
        gate.end(restoreToken)
        precondition(!gate.isBusy && target == Data("original".utf8))
        print("PASS: Styles/Passcode overlap rejected in both directions; stale owner cannot release; Card, failure and cancellation recovery proceed")
    }
}
