#!/usr/bin/env python3
"""Check exact Terminus profiles and feature admission without native access."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation

func devicemachine() -> String { "test-device" }
func eagleSystemBuild() -> String? { nil }
enum EagleAccessComposition {
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? {
        EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly)
    }
}
enum EaglePrepareEngineRegistry {
    static func make(for route: EagleAccessRoute) -> Any? { nil }
}

func context(_ machine: String, _ build: String) -> EagleAccessContext {
    EagleAccessContext(
        version: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
        machine: machine,
        systemBuild: build
    )
}

func islandCandidate(
    _ machine: String, _ build: String
) -> EagleProviderFeatureAdmission.IslandCandidate {
    let hardware = EagleDynamicIslandCompatibility.classify(
        runtimeMachine: machine, modelIdentifier: machine, isSimulator: false
    )
    let admission = EagleProviderFeatureAdmission.assess(
        context: context(machine, build),
        route: EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly),
        fullPrepareBackendRegistered: false
    )
    return admission.islandCandidate(hardware:
        EagleProviderFeatureAdmission.IslandHardware(
            rawValue: hardware.availability.rawValue
        ) ?? .unknown
    )
}

let mapped = EagleTerminusProfile.allCases.filter(\.supportsMappedKernelIO)
precondition(mapped.count == 8)
for profile in EagleTerminusProfile.allCases {
    let target = context(profile.machine, profile.systemBuild)
    let route = EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly)
    let admission = EagleProviderFeatureAdmission.assess(
        context: target, route: route, fullPrepareBackendRegistered: false
    )
    precondition(admission.provider == .terminus)
    precondition(admission.terminusProfile == profile)
    precondition(admission.canRunKernelCheck)
    precondition(admission.hasUpstreamSpringBoardDemo == profile.supportsSpringBoardDemo)
    precondition(!admission.canStartFullPrepare)
    precondition(!admission.admits(.remoteCallCustomizer,
        readyCapabilities: [.exploit, .remoteCall]))
    precondition(!admission.admits(.cardOverwrite,
        readyCapabilities: [.exploit, .vfs]))
    precondition(!admission.admits(.passcodeTheme,
        readyCapabilities: [.exploit, .sandbox]))
    precondition(admission.admits(.cardOverwrite,
        readyCapabilities: [.verifiedCardFiles]))
    precondition(admission.admits(.passcodeTheme,
        readyCapabilities: [.verifiedPasscodeCache]))
    let island = islandCandidate(profile.machine, profile.systemBuild)
    switch profile {
    case .iPhone16_2_24A446, .iPhone19_2_24A446, .iPhone19_4_24A94425:
        precondition(island == .mappedKernelAndSpringBoardDemo)
    case .iPhone19_4_24C65:
        precondition(island == .profileWithoutMappedKernelIO)
    default:
        precondition(island == .noIslandHardware)
    }
}

for machine in ["iPhone19,3", "iPhone19,7", "iPhone18,1"] {
    precondition(islandCandidate(machine, "24B156") == .generalDiagnosis)
}
precondition(islandCandidate("iPhone16,2", "wrong-build") == .generalDiagnosis)
precondition(islandCandidate("iPhone19,2", "wrong-build") == .generalDiagnosis)
precondition(islandCandidate("iPhone19,8", "24A446") == .hardwareUnverified)
precondition(islandCandidate("iPhone12,1", "wrong-build") == .noIslandHardware)

let syntheticMappedOnly = EagleProviderFeatureAdmission.assess(
    context: context("iPhone12,1", "24B156"),
    route: EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly),
    fullPrepareBackendRegistered: false
)
precondition(syntheticMappedOnly.islandCandidate(hardware: .supported) ==
    .mappedKernelProfile)
precondition(syntheticMappedOnly.islandCandidate(hardware: .unknown) ==
    .hardwareUnverified)

for (machine, build) in [("iPhone16,2", "24B156"),
                         ("iPhone19,2", "24B156"),
                         ("iPhone19,4", "24A446"),
                         ("iPhone12,1", "24C65"),
                         ("iPad17,1", "24B156")] {
    let noRoute = EagleProviderFeatureAdmission.assess(
        context: context(machine, build), route: nil,
        fullPrepareBackendRegistered: false
    )
    precondition(noRoute.provider == .none)
    let diagnosis = EagleProviderFeatureAdmission.assess(
        context: context(machine, build),
        route: EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly),
        fullPrepareBackendRegistered: true
    )
    precondition(diagnosis.provider == .terminus)
    precondition(diagnosis.terminusProfile == nil)
    precondition(diagnosis.canRunKernelCheck)
    precondition(!diagnosis.canStartFullPrepare)
    precondition(!diagnosis.hasUpstreamSpringBoardDemo)
    precondition(!diagnosis.admits(.remoteCallCustomizer,
        readyCapabilities: [.exploit, .remoteCall]))
    precondition(!diagnosis.admits(.cardOverwrite,
        readyCapabilities: [.exploit, .vfs]))
    precondition(diagnosis.admits(.cardOverwrite,
        readyCapabilities: [.verifiedCardFiles]))
}

let full = EagleAccessRoute(engineID: "terminus", scope: .fullPrepare)
let target = context("iPhone12,8", "24B156")
let missingBackend = EagleProviderFeatureAdmission.assess(
    context: target, route: full, fullPrepareBackendRegistered: false
)
precondition(!missingBackend.canStartFullPrepare)
precondition(!missingBackend.admits(.remoteCallCustomizer,
    readyCapabilities: [.exploit, .remoteCall]))

let registered = EagleProviderFeatureAdmission.assess(
    context: target, route: full, fullPrepareBackendRegistered: true
)
precondition(registered.canStartFullPrepare)
precondition(!registered.admits(.remoteCallCustomizer,
    readyCapabilities: [.exploit]))
precondition(registered.admits(.remoteCallCustomizer,
    readyCapabilities: [.exploit, .remoteCall]))
precondition(registered.admits(.cardOverwrite,
    readyCapabilities: [.exploit, .vfs]))
precondition(registered.admits(.passcodeTheme,
    readyCapabilities: [.exploit, .sandbox]))
precondition(!registered.admits(.passcodeTheme,
    readyCapabilities: [.exploit, .vfs]))

let legacy = EagleProviderFeatureAdmission.assess(
    context: EagleAccessContext(
        version: OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2),
        machine: "iPhone17,1", systemBuild: "22G100"
    ),
    route: EagleAccessRoute(engineID: "darksword", scope: .fullPrepare),
    fullPrepareBackendRegistered: true
)
precondition(legacy.provider == .darkSword && legacy.canStartFullPrepare)
precondition(legacy.terminusProfile == nil)
precondition(!legacy.canRunKernelCheck)
precondition(legacy.admits(.remoteCallCustomizer,
    readyCapabilities: [.exploit, .remoteCall]))
precondition(legacy.islandCandidate(hardware: .supported) == .notTerminus)

var candidateStatus = EagleCompatibilityFeatures(
    prepareAllowed: false,
    effectsReady: false,
    dockEffectsSupportedOS: false,
    islandEffectsSupportedOS: false,
    passcodeReady: false,
    walletMutationReady: false,
    canApplyIslandOnDevice: false,
    experimentalWallpapers: true,
    wallpaperExperimentPaused: true,
    canAttemptWallpaperInstallation: false
)
candidateStatus.terminusIntegrationPending = true
precondition(candidateStatus.dockEffects == .nativeIntegrationPending)
precondition(candidateStatus.islandEffects == .nativeIntegrationPending)
precondition(candidateStatus.auraStudio == .nativeIntegrationPending)
precondition(candidateStatus.passcodeThemes == .nativeIntegrationPending)
precondition(candidateStatus.walletArtwork == .nativeIntegrationPending)
precondition(candidateStatus.wallpaperInstallation == .experimentalPaused)
candidateStatus.islandHardwareAbsent = true
precondition(candidateStatus.islandEffects == .islandUnavailable)
print("PASS: Island hardware/profile intersections, generic diagnosis and DarkSword")
'''


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    wallet_provider = (repo / app_source_path(
        "EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift"
    )).read_text()
    card_selection = wallet_provider.split(
        "static func selectLive() -> EagleWalletCardAccess {", 1
    )[1].split("\n    nonisolated static func probe(", 1)[0]
    assert "route.scope == .fullPrepare" in card_selection
    assert "EaglePrepareEngineRegistry.make(for: route) != nil" in card_selection
    assert "eagleSupportAssessment()" not in card_selection
    assert "return make()" in card_selection
    assert "return .legacy(manager: EagleAccessManager.shared)" in card_selection
    sources = [
        "EagleCore/Access/EagleAccessRoute.swift",
        "EagleCore/Access/EagleTerminusProfile.swift",
        "config/EagleFeatureProfile.swift",
        "EagleCore/Features/EagleProviderFeatureAdmission.swift",
        "EagleCore/Features/EagleCompatibilityFeatures.swift",
        "classes/EagleDynamicIslandCompatibility.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-terminus-feature-admission-") as directory:
        source = Path(directory) / "main.swift"
        executable = Path(directory) / "checks"
        source.write_text(FIXTURE)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            *(str(repo / app_source_path(path)) for path in sources),
            str(source), "-o", str(executable),
        ], check=True, timeout=60)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
