import Foundation

@main
struct PosterBoardExperimentRouteChecks {
    static func main() {
        typealias Policy = EaglePosterBoardExperimentPolicy
        let cases: [(String, OperatingSystemVersion, Bool, Bool)] = [
            ("iOS 18.6.2", .init(majorVersion: 18, minorVersion: 6, patchVersion: 2), false, false),
            ("iOS 26.0", .init(majorVersion: 26, minorVersion: 0, patchVersion: 0), false, false),
            ("iOS 26.0.1", .init(majorVersion: 26, minorVersion: 0, patchVersion: 1), false, false),
            ("iOS 26.1", .init(majorVersion: 26, minorVersion: 1, patchVersion: 0), true, true),
            ("iOS 26.2", .init(majorVersion: 26, minorVersion: 2, patchVersion: 0), true, true),
            ("iOS 26.7.3", .init(majorVersion: 26, minorVersion: 7, patchVersion: 3), true, true),
            ("iOS 27.0", .init(majorVersion: 27, minorVersion: 0, patchVersion: 0), true, false),
            ("iOS 27.0.1", .init(majorVersion: 27, minorVersion: 0, patchVersion: 1), true, true),
            ("iOS 27.2", .init(majorVersion: 27, minorVersion: 2, patchVersion: 0), true, true),
            ("iOS 27.3", .init(majorVersion: 27, minorVersion: 3, patchVersion: 0), true, false),
            ("iOS 28.0", .init(majorVersion: 28, minorVersion: 0, patchVersion: 0), false, false),
        ]
        // This route intentionally has no hardware allowlist. MIE does not
        // imply Prepare support; both models still need a signed group and
        // device-side probe before even one test descriptor can be copied.
        for machine in ["iPhone17,1", "iPhone18,1"] {
            for (label, version, experimental, probe) in cases {
                precondition(Policy.usesExperimentalRoute(version) == experimental,
                             "\(machine) \(label) route")
                precondition(Policy.permitsKamuiProbe(version) == probe,
                             "\(machine) \(label) probe")
            }
        }
        print("PASS: PosterBoard experiment routing preserves 26.0 and gates 26.1+/MIE probes")
    }
}
