import Foundation

@main
struct VerifySpringBoardEffectIdentity {
    static func main() {
        let ios16 = OperatingSystemVersion(majorVersion: 16, minorVersion: 6, patchVersion: 0)
        let ios17 = OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0)
        let ios18 = OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)
        let ios19 = OperatingSystemVersion(majorVersion: 19, minorVersion: 0, patchVersion: 0)
        let ios26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let ios2601 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)
        let ios2602 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 2)
        let ios261 = OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)
        let ios1871 = OperatingSystemVersion(majorVersion: 18, minorVersion: 7, patchVersion: 1)
        let ios1872 = OperatingSystemVersion(majorVersion: 18, minorVersion: 7, patchVersion: 2)
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios16))
        for model in ["iPhone15,2", "iPhone15,3"] {
            precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
                ios16, surface: .island, modelIdentifier: model))
            precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
                ios16, surface: .dock, modelIdentifier: model))
        }
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
            ios16, surface: .island, modelIdentifier: "iPhone14,5"))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
            ios16, surface: .dock, modelIdentifier: "iPhone14,5"))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
            ios16, surface: .dock, modelIdentifier: "iPad13,1"))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
            ios16, surface: .dock, modelIdentifier: ""))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios17))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios18))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios19))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios1871))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios1872))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios26))
        precondition(EagleSpringBoardEffectIdentity.supportsRenderer(ios2601))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios2602))
        precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios261))
        precondition(EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios18
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 322, version: ios18
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 0, currentPID: 321, version: ios18
        ))
        precondition(EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios26
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios261
        ))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 0, version: ios18
        ))
        precondition(EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios16,
            surface: .island, modelIdentifier: "iPhone15,2"))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 322, version: ios16,
            surface: .island, modelIdentifier: "iPhone15,2"))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios16,
            surface: .island, modelIdentifier: "iPhone14,5"))
        precondition(EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios16,
            surface: .dock, modelIdentifier: "iPhone14,5"))
        precondition(!EagleSpringBoardEffectIdentity.isCurrent(
            storedPID: 321, currentPID: 321, version: ios16,
            surface: .dock, modelIdentifier: "iPad13,1"))
        print("PASS: SpringBoard identity requires matching PID and surface/model admission on iOS 16, 17, 18 and 26")
    }
}
