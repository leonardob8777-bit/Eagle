#!/usr/bin/env python3
"""Exercise Lara route selection and admission with host-only native-entry stubs.

The app's real routing, registry and admission sources are compiled with minimal
engine constructors and a controlled DarkSword support predicate. This checks
which provider may attempt Prepare; it never runs a native engine, verifies
kernel access or proves device effects. Exact Terminus profiles remain routing
inputs only, and this script does not run Terminus's native verifiers.
"""

from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "EagleSources/EagleCore/Access/EagleAccessRoute.swift",
    "EagleSources/EagleCore/Access/EagleTerminusProfile.swift",
    "EagleSources/EagleAdapters/Access/EagleTerminusKernelRoute.swift",
    "EagleSources/EagleAdapters/Access/EagleLaraKernelRoute.swift",
    "EagleSources/EagleAdapters/Access/EagleLegacyDarkSwordRoute.swift",
    "EagleSources/EagleAdapters/Access/EaglePrepareEngineRegistry.swift",
    "EagleSources/EagleCore/Access/EaglePrepareViewAdmission.swift",
    "EagleSources/config/EagleFeatureProfile.swift",
    "EagleSources/EagleCore/Features/EagleProviderFeatureAdmission.swift",
    "EagleSources/classes/EagleDynamicIslandCompatibility.swift",
]

FIXTURE = r'''
import Foundation
var allowsDarkSword = false
var cachedLaraProfiles: Set<String> = []
var profileQueries: [String] = []
func lara_profile_supported(_ machine: UnsafePointer<CChar>, _ build: UnsafePointer<CChar>) -> Bool {
    let key = String(cString: machine) + "/" + String(cString: build)
    profileQueries.append(key)
    return cachedLaraProfiles.contains(key)
}
struct Assessment { var allowsPrepare: Bool }
enum Execution { case a18KernelStageLab, normal }
func eagleSupportAssessment(version: OperatingSystemVersion, machine: String, systemBuild: String?) -> Assessment {
    Assessment(allowsPrepare: allowsDarkSword)
}
func eaglePrepareExecutionRoute(version: OperatingSystemVersion, machine: String, systemBuild: String?) -> Execution { .normal }
func devicemachine() -> String { "iPhone14,3" }
func eagleSystemBuild() -> String? { "24B119" }
nonisolated protocol EaglePrepareEngine { var identifier: String { get } }
nonisolated struct EagleDarkSwordPrepareEngine: EaglePrepareEngine { let identifier = "darksword" }
nonisolated struct EagleLaraPrepareEngine: EaglePrepareEngine { let identifier = "lara" }
func context(_ machine: String, _ build: String?, _ major: Int = 27) -> EagleAccessContext {
    EagleAccessContext(version: OperatingSystemVersion(majorVersion: major, minorVersion: 0, patchVersion: 0), machine: machine, systemBuild: build)
}
@main struct Checks {
    @MainActor static func main() {
        let admittedTargets = [
            context("iPhone17,2", "24B156"),
            context("iPhone19,3", "24A446"),
            context("iPhone14,3", "24B119"),
            context("iPhone19,7", "24A446"),
            context("iPhone15,5", "24A446"),
            context("iPhone14,7", "24B5099f"),
        ]
        for target in admittedTargets {
            let route = EagleAccessComposition.select(for: target)!
            precondition(route == EagleAccessRoute(engineID: "lara", scope: .fullPrepare))
            precondition(EaglePrepareEngineRegistry.make(for: route)?.identifier == "lara")
            let screen = EaglePrepareViewAdmission(route: route, fullPrepareBackendRegistered: true)
            precondition(screen.canStartFullPrepare && screen.canAttemptPrepare(privateKernelStageLab: false))
            precondition(!screen.canResumeLegacyCompatibility(preparedEngineIdentifier: "lara"))
            precondition(!EaglePrepareViewAdmission(route: route, fullPrepareBackendRegistered: false).canStartFullPrepare)
            let feature = EagleProviderFeatureAdmission.assess(context: target, route: route, fullPrepareBackendRegistered: true)
            precondition(feature.provider == .lara && feature.terminusProfile == nil && feature.canStartFullPrepare)
            precondition(!feature.canRunKernelCheck)
            precondition(!feature.admits(.customOverwrite, readyCapabilities: []))
            precondition(!feature.admits(.customOverwrite, readyCapabilities: [.exploit]))
            precondition(feature.admits(.customOverwrite, readyCapabilities: [.exploit, .vfs]))
            precondition(!feature.admits(.remoteCallCustomizer, readyCapabilities: [.exploit, .vfs, .sandbox]))
            allowsDarkSword = true
            precondition(EagleAccessComposition.select(for: target)?.engineID == "darksword")
            allowsDarkSword = false
        }
        for target in [
            context("iPhone17,2", "24A446"), context("iPhone19,3", "24B156"),
            context("iPhone17,2", nil), context("iPhone19,2", "wrong"),
            context("iPhone14,3", "24B156"), context("iPhone14,3", nil),
            context("iPhone14,2", "24B119"), context("iPhone14,4", "24B119"),
            context("iPhone14,7", "24B119"), context("iPhone14,7", "24A446"),
        ] {
            precondition(EagleLaraKernelRoute.candidate.resolve(target) == nil)
            precondition(EagleAccessComposition.select(for: target) == EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly))
        }
        for target in admittedTargets {
            for major in [18, 26, 28] {
                precondition(EagleAccessComposition.select(for:
                    context(target.machine, target.systemBuild, major)) == nil)
            }
        }
        let noIsland = EagleDynamicIslandCompatibility.classify(
            runtimeMachine: "iPhone14,3", modelIdentifier: "iPhone14,3",
            isSimulator: false
        )
        precondition(noIsland.availability == .unsupported)
        precondition(!noIsland.canAttemptLiveIslandAura,
                     "A Lara route must not grant Dynamic Island hardware to iPhone14,3")
        for profile in EagleTerminusProfile.allCases {
            let target = context(profile.machine, profile.systemBuild)
            precondition(EagleLaraKernelRoute.candidate.resolve(target) == nil)
            precondition(EagleAccessComposition.select(for: target) == EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly))
        }
        // A validated exact cached profile may admit a new attempt without
        // turning kernel/VFS/sandbox readiness into an unverified true flag.
        let cachedTarget = context("iPhone20,1", "24C100")
        precondition(EagleLaraKernelRoute.candidate.resolve(cachedTarget) == nil)
        cachedLaraProfiles.insert("iPhone20,1/24C100")
        precondition(EagleAccessComposition.select(for: cachedTarget)?.engineID == "lara")
        precondition(EagleLaraKernelRoute.candidate.resolve(context("iPhone20,1", "24C101")) == nil)
        cachedLaraProfiles.removeAll()
        precondition(EagleLaraKernelRoute.candidate.resolve(cachedTarget) == nil)
        let unknownHardware = EagleDynamicIslandCompatibility.classify(
            runtimeMachine: "iPhone20,1", modelIdentifier: "iPhone20,1", isSimulator: false)
        precondition(unknownHardware.availability == .unknown && !unknownHardware.canAttemptLiveIslandAura)
        let queriesBefore = profileQueries.count
        for target in [context("arm64", "24A446"), context("iPhone0,1", "24A446"),
                       context("iPhone1,0", "24A446"), context("iPhone1,+1", "24A446"),
                       context("iPhone20,1", "../24C100"), context("iPhone20,1", "wrong"),
                       context("iPhone20,1", "24C100/evil"), context("iPhone20,1", "24C100\0evil")] {
            precondition(EagleLaraKernelRoute.candidate.resolve(target) == nil)
        }
        precondition(profileQueries.count == queriesBefore)
        for profile in EagleTerminusProfile.allCases {
            cachedLaraProfiles.insert(profile.machine + "/" + profile.systemBuild)
            precondition(EagleLaraKernelRoute.candidate.resolve(context(profile.machine, profile.systemBuild)) == nil)
        }
        cachedLaraProfiles.removeAll()
        let kernelLara = EagleAccessRoute(engineID: "lara", scope: .kernelStageOnly)
        precondition(EaglePrepareEngineRegistry.make(for: kernelLara) == nil)
        precondition(!EaglePrepareViewAdmission(route: kernelLara, fullPrepareBackendRegistered: true).canAttemptPrepare(privateKernelStageLab: true))
        let legacy = EaglePrepareViewAdmission(route: EagleAccessRoute(engineID: "darksword", scope: .fullPrepare), fullPrepareBackendRegistered: true)
        precondition(legacy.canResumeLegacyCompatibility(preparedEngineIdentifier: "darksword"))
        precondition(!legacy.canResumeLegacyCompatibility(preparedEngineIdentifier: "lara"))
        print("PASS: six checked Lara targets, exact validated-cache admission, unknown/invalid-target rejection, registry, DS/Terminus preservation, compatibility isolation and Island hardware gates")
    }
}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="eagle-lara-routing-") as folder:
        directory = Path(folder)
        source = directory / "Check.swift"
        binary = directory / "verify"
        source.write_text(FIXTURE)
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=minimal",
            *(str(ROOT / path) for path in SOURCES), str(source),
            "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=15)


if __name__ == "__main__":
    main()
