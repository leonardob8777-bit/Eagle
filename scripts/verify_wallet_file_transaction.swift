import Foundation

@main
struct VerifyWalletFileTransaction {
    static func main() {
        let old = Data("original".utf8)
        let desired = Data("updated".utf8)

        var bytes = old
        var writes = 0
        let applied = EagleVerifiedFileTransaction.run(
            previous: old, desired: desired,
            write: { data in writes += 1; bytes = data; return true },
            read: { bytes }
        )
        precondition(applied == .applied && bytes == desired && writes == 1)

        writes = 0
        let noOp = EagleVerifiedFileTransaction.run(
            previous: old, desired: old,
            write: { _ in writes += 1; return true },
            read: { old }
        )
        precondition(noOp == .alreadyDesired && writes == 0)

        bytes = old
        let rejected = EagleVerifiedFileTransaction.run(
            previous: old, desired: desired,
            write: { _ in false },
            read: { bytes }
        )
        precondition(rejected == .unchanged && bytes == old)

        bytes = old
        writes = 0
        let recovered = EagleVerifiedFileTransaction.run(
            previous: old, desired: desired,
            write: { data in
                writes += 1
                bytes = writes == 1 ? Data("partial".utf8) : data
                return true
            },
            read: { bytes }
        )
        precondition(recovered == .recovered && bytes == old && writes == 2)

        bytes = old
        writes = 0
        let falseAcknowledgement = EagleVerifiedFileTransaction.run(
            previous: old, desired: desired,
            write: { data in writes += 1; bytes = data; return writes != 1 },
            read: { bytes }
        )
        precondition(falseAcknowledgement == .recovered && bytes == old)

        bytes = old
        writes = 0
        let uncertain = EagleVerifiedFileTransaction.run(
            previous: old, desired: desired,
            write: { data in
                writes += 1
                if writes == 1 { bytes = Data("partial".utf8) }
                _ = data
                return writes == 1
            },
            read: { bytes }
        )
        precondition(uncertain == .recoveryUnverified && bytes != old)
        print("PASS: Wallet write readback and recovery outcomes")
    }
}
