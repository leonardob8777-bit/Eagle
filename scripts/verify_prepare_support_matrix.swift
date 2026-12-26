import Foundation

private struct MatrixCase {
    let name: String
    let version: OperatingSystemVersion
    let machine: String
    let build: String?
    let expectedStatus: EagleSupportStatus
    let expectedReason: EagleSupportReason
}

private struct PrepareGateCase {
    let name: String
    let version: OperatingSystemVersion
    let machine: String
    let expectedAllowsPrepare: Bool
}

@main
private enum VerifyPrepareSupportMatrix {
    static func main() {
#if EAGLE_A18_PREPARE_LAB
        let exactFieldStatus = EagleSupportStatus.possible
        let exactFieldReason = EagleSupportReason.iphone16IOS185KernelStageLab
        let otherFieldStatus = EagleSupportStatus.unsupported
        let otherFieldReason = EagleSupportReason.iphone16IOS185FieldRestart
        let reported185AllowsPrepare = false
#else
        let exactFieldStatus = EagleSupportStatus.possible
        let exactFieldReason = EagleSupportReason.iphone16IOS185FieldWarning
        let otherFieldStatus = EagleSupportStatus.possible
        let otherFieldReason = EagleSupportReason.iphone16IOS185FieldWarning
        let reported185AllowsPrepare = true
#endif
        let cases = [
            MatrixCase(
                name: "proven iPhone 16 Pro remains supported",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 6,
                    patchVersion: 2
                ),
                machine: "iPhone17,1",
                build: "22G100",
                expectedStatus: .supported,
                expectedReason: .ios17Through1871
            ),
            MatrixCase(
                name: "iPhone 16 iOS 18.5 follows the selected build route",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 5,
                    patchVersion: 0
                ),
                machine: "iPhone17,3",
                build: "22F76",
                expectedStatus: exactFieldStatus,
                expectedReason: exactFieldReason
            ),
            MatrixCase(
                name: "iPhone 16 iOS 18.5 without a build follows the selected route",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 5,
                    patchVersion: 0
                ),
                machine: "iPhone17,3",
                build: nil,
                expectedStatus: otherFieldStatus,
                expectedReason: otherFieldReason
            ),
            MatrixCase(
                name: "another iPhone 16 iOS 18.5 build follows the selected route",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 5,
                    patchVersion: 0
                ),
                machine: "iPhone17,3",
                build: "22F77",
                expectedStatus: otherFieldStatus,
                expectedReason: otherFieldReason
            ),
            MatrixCase(
                name: "blank iPhone 16 iOS 18.5 build follows the selected route",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 5,
                    patchVersion: 0
                ),
                machine: "iPhone17,3",
                build: "   ",
                expectedStatus: otherFieldStatus,
                expectedReason: otherFieldReason
            ),
            MatrixCase(
                name: "iPhone 16 Plus is not inferred from iPhone 16 report",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 5,
                    patchVersion: 0
                ),
                machine: "iPhone17,4",
                build: "22F76",
                expectedStatus: .supported,
                expectedReason: .ios17Through1871
            ),
            MatrixCase(
                name: "iPhone 16 newer release follows the normal matrix",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 6,
                    patchVersion: 2
                ),
                machine: "iPhone17,3",
                build: "22G100",
                expectedStatus: .supported,
                expectedReason: .ios17Through1871
            ),
            MatrixCase(
                name: "MIE hardware remains blocked",
                version: OperatingSystemVersion(
                    majorVersion: 18,
                    minorVersion: 7,
                    patchVersion: 1
                ),
                machine: "iPhone18,1",
                build: "22H999",
                expectedStatus: .unsupported,
                expectedReason: .memoryIntegrityEnforcement
            ),
            MatrixCase(
                name: "A-series iPad inside the engine range is admitted",
                version: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2),
                machine: "iPad13,1",
                build: "22G100",
                expectedStatus: .supported,
                expectedReason: .ios17Through1871
            ),
            MatrixCase(
                name: "M-series iPad inside the engine range is admitted",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1),
                machine: "iPad16,3",
                build: nil,
                expectedStatus: .supported,
                expectedReason: .ios260Through2601
            ),
            MatrixCase(
                name: "M5 iPad is blocked before Prepare",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1),
                machine: "iPad17,2",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .memoryIntegrityEnforcement
            ),
            MatrixCase(
                name: "future iPhone family needs its own engine proof",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0),
                machine: "iPhone19,1",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .unverifiedHardware
            ),
            MatrixCase(
                name: "future iPad family needs its own engine proof",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 0),
                machine: "iPad18,1",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .unverifiedHardware
            ),
            MatrixCase(
                name: "simulator runtime is not an iPhone Prepare target",
                version: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2),
                machine: "arm64",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .unverifiedHardware
            ),
            MatrixCase(
                name: "Mac runtime is not an iPad Prepare target",
                version: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2),
                machine: "Mac14,2",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .unverifiedHardware
            ),
            MatrixCase(
                name: "malformed current-family identifier is not admitted",
                version: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2),
                machine: "iPhone17,unknown",
                build: nil,
                expectedStatus: .unsupported,
                expectedReason: .unverifiedHardware
            ),
            MatrixCase(
                name: "iPhone XS Max iPhone11,6 iOS 16.7.2 has limited test status",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPhone11,6",
                build: nil,
                expectedStatus: .testedNeedsMoreTesting,
                expectedReason: .ios1672LimitedTesting
            ),
            MatrixCase(
                name: "iPhone XS Max iPhone11,4 iOS 16.7.2 has limited test status",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPhone11,4",
                build: nil,
                expectedStatus: .testedNeedsMoreTesting,
                expectedReason: .ios1672LimitedTesting
            ),
            MatrixCase(
                name: "other iPhone iOS 16.7.2 stays experimental",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPhone14,5",
                build: nil,
                expectedStatus: .possible,
                expectedReason: .ios16Experimental
            ),
            MatrixCase(
                name: "iPhone XS Max on another iOS 16 release stays experimental",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 1),
                machine: "iPhone11,6",
                build: nil,
                expectedStatus: .possible,
                expectedReason: .ios16Experimental
            ),
            MatrixCase(
                name: "iPadOS 16.7.2 does not inherit the iPhone exception",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPad13,1",
                build: nil,
                expectedStatus: .possible,
                expectedReason: .ipados16Unverified
            ),
        ]

        var failures = 0
        for test in cases {
            let assessment = eagleSupportAssessment(
                version: test.version,
                machine: test.machine,
                systemBuild: test.build
            )
            guard assessment.status == test.expectedStatus,
                  assessment.reason == test.expectedReason else {
                failures += 1
                fputs(
                    "FAIL: \(test.name): got \(assessment.status.rawValue) " +
                        "[\(assessment.reason.rawValue)]\n",
                    stderr
                )
                continue
            }
            print("PASS: \(test.name)")
        }

        let gateCases = [
            PrepareGateCase(
                name: "reported iPhone 16 iOS 18.5 risk follows selected route",
                version: .init(majorVersion: 18, minorVersion: 5, patchVersion: 0),
                machine: "iPhone17,3",
                expectedAllowsPrepare: reported185AllowsPrepare
            ),
            PrepareGateCase(
                name: "experimental iPhone iOS 16.1 can report a Prepare attempt",
                version: .init(majorVersion: 16, minorVersion: 1, patchVersion: 0),
                machine: "iPhone15,3",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "experimental iPhone iOS 16.1.1 can report a Prepare attempt",
                version: .init(majorVersion: 16, minorVersion: 1, patchVersion: 1),
                machine: "iPhone15,3",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "experimental iPhone iOS 16.2 can report a Prepare attempt",
                version: .init(majorVersion: 16, minorVersion: 2, patchVersion: 0),
                machine: "iPhone15,3",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iPhone XS Max iOS 16.7.2 remains available",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPhone11,6",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "other iPhone iOS 16.7.2 remains available",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPhone14,5",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iOS 18.7.1 boundary remains available",
                version: .init(majorVersion: 18, minorVersion: 7, patchVersion: 1),
                machine: "iPhone16,2",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iOS 18.7.2 boundary is blocked",
                version: .init(majorVersion: 18, minorVersion: 7, patchVersion: 2),
                machine: "iPhone16,2",
                expectedAllowsPrepare: false
            ),
            PrepareGateCase(
                name: "iOS 26.0.1 boundary remains available",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1),
                machine: "iPhone17,1",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iOS 26.0.2 is blocked",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 2),
                machine: "iPhone17,1",
                expectedAllowsPrepare: false
            ),
            PrepareGateCase(
                name: "iOS 26.6 is blocked",
                version: .init(majorVersion: 26, minorVersion: 6, patchVersion: 0),
                machine: "iPhone17,1",
                expectedAllowsPrepare: false
            ),
            PrepareGateCase(
                name: "iPadOS 16.7.2 remains an experimental attempt",
                version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
                machine: "iPad13,1",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "A15 iPadOS 16 can attempt Prepare",
                version: .init(majorVersion: 16, minorVersion: 6, patchVersion: 0),
                machine: "iPad14,1",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "M2 iPadOS 16 can attempt Prepare",
                version: .init(majorVersion: 16, minorVersion: 6, patchVersion: 0),
                machine: "iPad14,3",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iPadOS 18.7.1 boundary remains available",
                version: .init(majorVersion: 18, minorVersion: 7, patchVersion: 1),
                machine: "iPad14,3",
                expectedAllowsPrepare: true
            ),
            PrepareGateCase(
                name: "iPadOS 18.7.2 boundary is blocked",
                version: .init(majorVersion: 18, minorVersion: 7, patchVersion: 2),
                machine: "iPad14,3",
                expectedAllowsPrepare: false
            ),
            PrepareGateCase(
                name: "M5 iPad remains blocked on an engine release",
                version: .init(majorVersion: 18, minorVersion: 7, patchVersion: 1),
                machine: "iPad17,1",
                expectedAllowsPrepare: false
            ),
            PrepareGateCase(
                name: "future iPad remains blocked even on an admitted iPadOS release",
                version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1),
                machine: "iPad18,1",
                expectedAllowsPrepare: false
            ),
        ]

        for test in gateCases {
            let assessment = eagleSupportAssessment(
                version: test.version,
                machine: test.machine
            )
            guard assessment.allowsPrepare == test.expectedAllowsPrepare else {
                failures += 1
                fputs(
                    "FAIL: \(test.name): allowsPrepare=\(assessment.allowsPrepare) " +
                        "[\(assessment.reason.rawValue)]\n",
                    stderr
                )
                continue
            }
            print("PASS: \(test.name)")
        }

        let available = EagleAccessContext(
            version: .init(majorVersion: 18, minorVersion: 6, patchVersion: 2),
            machine: "iPhone17,1",
            systemBuild: "22G100"
        )
        let unavailable = EagleAccessContext(
            version: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0),
            machine: "iPhone17,1",
            systemBuild: "24B115"
        )
        let currentRoute = EagleAccessComposition.select(for: available)
        if currentRoute != EagleAccessRoute(engineID: "darksword", scope: .fullPrepare) {
            failures += 1
            fputs("FAIL: current device must select the existing full DarkSword route\n", stderr)
        }
        if EagleAccessComposition.select(for: unavailable) !=
            EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly) {
            failures += 1
            fputs("FAIL: unprofiled physical iOS 27 device needs a diagnostic Terminus route\n", stderr)
        }
        for machine in ["arm64", "x86_64", "Mac14,1", "iPhone", "iPad0,1", "iPhone17,0"] {
            let context = EagleAccessContext(
                version: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                machine: machine, systemBuild: "24B115"
            )
            if EagleAccessComposition.select(for: context) != nil {
                failures += 1
                fputs("FAIL: simulator, Mac or malformed device \(machine) gained a Terminus route\n", stderr)
            }
        }
        for machine in ["iPhone17,1", "iPad99,2", "iPod42,1"] {
            let context = EagleAccessContext(
                version: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                machine: machine, systemBuild: nil
            )
            if EagleAccessComposition.select(for: context) !=
                EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly) {
                failures += 1
                fputs("FAIL: physical iOS 27 device \(machine) missed generic diagnostic route\n", stderr)
            }
        }
        let unknownBuild = EagleAccessContext(
            version: .init(majorVersion: 27, minorVersion: 3, patchVersion: 0),
            machine: "iPhone19,4", systemBuild: "24C5037i"
        )
        if EagleAccessComposition.select(for: unknownBuild) !=
            EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly) {
            failures += 1
            fputs("FAIL: known model on an unprofiled iOS 27 build missed diagnostics\n", stderr)
        }
        for profile in EagleTerminusProfile.allCases {
            let context = EagleAccessContext(
                version: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                machine: profile.machine, systemBuild: profile.systemBuild
            )
            let expected = EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly)
            if EagleAccessComposition.select(for: context) != expected {
                failures += 1
                fputs("FAIL: Terminus route differs for \(profile.machine)/\(profile.systemBuild)\n", stderr)
            }
        }
        let experimentalIPhone = EagleAccessContext(
            version: .init(majorVersion: 16, minorVersion: 1, patchVersion: 0),
            machine: "iPhone15,3",
            systemBuild: nil
        )
        if EagleAccessComposition.select(for: experimentalIPhone) !=
            EagleAccessRoute(engineID: "darksword", scope: .fullPrepare) {
            failures += 1
            fputs("FAIL: eligible iOS 16 iPhone must reach manual DarkSword Prepare\n", stderr)
        } else {
            print("PASS: experimental iPhone iOS 16 selects manual full Prepare")
        }
        let experimentalIPad = EagleAccessContext(
            version: .init(majorVersion: 16, minorVersion: 7, patchVersion: 2),
            machine: "iPad13,1",
            systemBuild: nil
        )
        if EagleAccessComposition.select(for: experimentalIPad) !=
            EagleAccessRoute(engineID: "darksword", scope: .fullPrepare) {
            failures += 1
            fputs("FAIL: eligible iPadOS 16 must reach manual DarkSword Prepare\n", stderr)
        } else {
            print("PASS: experimental iPadOS 16 selects manual full Prepare")
        }
        let fieldContext = EagleAccessContext(
            version: .init(majorVersion: 18, minorVersion: 5, patchVersion: 0),
            machine: "iPhone17,3",
            systemBuild: "22F76"
        )
#if EAGLE_A18_PREPARE_LAB
        let expectedFieldScope: EagleAccessScope = .kernelStageOnly
#else
        let expectedFieldScope: EagleAccessScope = .fullPrepare
#endif
        if EagleAccessComposition.select(for: fieldContext)?.scope != expectedFieldScope {
            failures += 1
            fputs("FAIL: the A18 field route changed its allowed scope\n", stderr)
        }
        let futureCandidate = EagleAccessCandidate { context in
            context.version.majorVersion == 27
                ? EagleAccessRoute(engineID: "future-test", scope: .fullPrepare) : nil
        }
        if EagleAccessRouter.select(for: unavailable, from: [
            EagleLegacyDarkSwordRoute.candidate, futureCandidate
        ]) != EagleAccessRoute(engineID: "future-test", scope: .fullPrepare) {
            failures += 1
            fputs("FAIL: a future engine must be selectable by its own compatibility rule\n", stderr)
        }
        if EagleAccessRouter.select(for: available, from: [
            EagleLegacyDarkSwordRoute.candidate, futureCandidate
        ]) != currentRoute {
            failures += 1
            fputs("FAIL: a future engine must not displace an admitted existing route\n", stderr)
        }

        if failures > 0 {
            exit(1)
        }
    }
}
