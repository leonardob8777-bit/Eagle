import Foundation

@main
struct VerifySpringBoardEffectIdentity {
    static func main() {
        let ios17 = OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0)
        let ios18 = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
        let ios19 = OperatingSystemVersion(majorVersion: 19, minorVersion: 0, patchVersion: 0)
        let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios17))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios18))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios19))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios26))
        precondition(EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios18
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 322, version: ios18
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 0, currentPID: 321, version: ios18
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios26
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 0, version: ios18
        ))
        print("PASS: SpringBoard effect identity rejects stale PID and unverified renderer releases")
    }
}
