import Foundation

/// A file write is successful only when its complete readback matches.
/// If the result is uncertain, restore the bytes captured immediately before
/// this operation and verify that restoration independently.
nonisolated enum EagleVerifiedFileTransaction {
    enum Outcome: Equatable {
        case alreadyDesired
        case applied
        case unchanged
        case recovered
        case recoveryUnverified
    }

    static func run(
        previous: Data,
        desired: Data,
        write: (Data) -> Bool,
        read: () -> Data?
    ) -> Outcome {
        if previous == desired { return .alreadyDesired }

        let accepted = write(desired)
        let observed = read()
        if accepted && observed == desired { return .applied }
        if observed == previous { return .unchanged }

        let rollbackAccepted = write(previous)
        let restored = read() == previous
        return rollbackAccepted && restored ? .recovered : .recoveryUnverified
    }
}
