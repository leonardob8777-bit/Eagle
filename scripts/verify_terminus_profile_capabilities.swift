import Foundation

private struct ExpectedProfile {
    let machine: String
    let build: String
    let mappedIO: Bool
    let springBoardDemo: Bool
}

@main
private enum VerifyTerminusProfileCapabilities {
    static func main() {
        // Expected pairs and flags come from Terminus 0d8a848 + PR #15
        // (ae75bf8d) target_profile.m and demo_target.m, not Eagle's DarkSword gate.
        let expected: [ExpectedProfile] = [
            .init(machine: "iPad16,1", build: "24B156", mappedIO: true, springBoardDemo: false),
            .init(machine: "iPhone16,2", build: "24A446", mappedIO: true, springBoardDemo: true),
            .init(machine: "iPhone12,1", build: "24B156", mappedIO: true, springBoardDemo: false),
            .init(machine: "iPhone12,3", build: "24B156", mappedIO: true, springBoardDemo: false),
            .init(machine: "iPhone12,8", build: "24B156", mappedIO: true, springBoardDemo: true),
            .init(machine: "iPhone12,8", build: "24A446", mappedIO: true, springBoardDemo: false),
            .init(machine: "iPhone19,2", build: "24A446", mappedIO: true, springBoardDemo: true),
            .init(machine: "iPhone19,4", build: "24A94425", mappedIO: true, springBoardDemo: true),
            .init(machine: "iPhone19,4", build: "24C65", mappedIO: false, springBoardDemo: false),
        ]

        precondition(EagleTerminusProfile.allCases.count == expected.count)
        let uniquePairs = Set(EagleTerminusProfile.allCases.map {
            "\($0.machine)/\($0.systemBuild)"
        })
        precondition(uniquePairs.count == expected.count, "Duplicate exact profile")

        let ios27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)
        for test in expected {
            let context = EagleAccessContext(version: ios27, machine: test.machine,
                                             systemBuild: test.build)
            guard let profile = EagleTerminusProfile.resolve(for: context) else {
                fatalError("Missing \(test.machine)/\(test.build)")
            }
            precondition(profile.supportsMappedKernelIO == test.mappedIO,
                         "Wrong mapped I/O capability for \(test.machine)/\(test.build)")
            precondition(profile.supportsSpringBoardDemo == test.springBoardDemo,
                         "Wrong demo route for \(test.machine)/\(test.build)")
        }

        let unknownPairs: [(String, String?)] = [
            ("iPhone16,2", "24B156"),
            ("iPhone16,1", "24A446"),
            ("iPhone19,4", "24A446"),
            ("iPhone19,2", "24A94425"),
            ("iPhone12,1", "24C65"),
            ("iPhone17,1", "24B156"),
            ("iPhone19,4", "24C5037i"),
            ("iPhone19,4", ""),
            ("iPhone19,4", " 24C65 "),
            ("iphone19,4", "24C65"),
            ("iPhone19,4", nil),
        ]
        for (machine, build) in unknownPairs {
            let context = EagleAccessContext(version: ios27, machine: machine,
                                             systemBuild: build)
            precondition(EagleTerminusProfile.resolve(for: context) == nil,
                         "Admitted unknown or malformed target \(machine)/\(build ?? "nil")")
        }

        let wrongOS = EagleAccessContext(
            version: .init(majorVersion: 26, minorVersion: 0, patchVersion: 1),
            machine: "iPhone12,8", systemBuild: "24B156"
        )
        precondition(EagleTerminusProfile.resolve(for: wrongOS) == nil)
        precondition(EagleTerminusProfile.allCases.filter { $0.supportsMappedKernelIO }.count == 8)
        precondition(EagleTerminusProfile.allCases.filter { $0.supportsSpringBoardDemo }.count == 4)
        precondition(EagleTerminusProfile.allCases.allSatisfy {
            !$0.supportsSpringBoardDemo || $0.supportsMappedKernelIO
        })
        precondition(EagleTerminusProfile.allCases.allSatisfy {
            !$0.eagleEffectsAvailable
        })
        print("PASS: 9 exact Terminus profiles, 8 mapped I/O profiles, 4 demo routes, unknown pairs rejected")
    }
}
