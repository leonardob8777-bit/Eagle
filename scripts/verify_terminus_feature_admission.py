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



WALLET_SELECTION_FIXTURE = r'''
import Foundation

@MainActor
enum WalletFixtureState {
    static var route: EagleAccessRoute?
    static var backendRegistered = false
    static var alternativeReadable = false
    static var routeQueries = 0
    static var registryQueries = 0
    static var registryScopes: [EagleAccessScope] = []
    static var preparedFactories = 0
    static var alternativeFactories = 0
    static var observedPublisherCount = 0

    static func reset(route: EagleAccessRoute?, registered: Bool,
                      alternative: Bool, ready: Bool) {
        self.route = route
        backendRegistered = registered
        alternativeReadable = alternative
        routeQueries = 0
        registryQueries = 0
        registryScopes = []
        preparedFactories = 0
        alternativeFactories = 0
        observedPublisherCount = 0
        EagleAccessManager.shared.sbxready = ready
    }
}

@MainActor
struct WalletFixturePublisher {}

@MainActor
final class EagleAccessManager {
    static let shared = EagleAccessManager()
    var sbxready = false
    let objectWillChange = WalletFixturePublisher()
}

@MainActor
enum EagleAccessComposition {
    static func select(for context: EagleAccessContext) -> EagleAccessRoute? {
        precondition(context.machine == "wallet-test-device")
        precondition(context.systemBuild == "wallet-test-build")
        WalletFixtureState.routeQueries += 1
        return WalletFixtureState.route
    }
}

@MainActor
enum EaglePrepareEngineRegistry {
    struct InertRegisteredEngine {}

    static func make(for route: EagleAccessRoute) -> InertRegisteredEngine? {
        WalletFixtureState.registryQueries += 1
        WalletFixtureState.registryScopes.append(route.scope)
        // Deliberately do not duplicate the selector's scope gate here.
        // A missing outer gate must be detectable even with a permissive fake.
        return WalletFixtureState.backendRegistered ? InertRegisteredEngine() : nil
    }
}

@MainActor
func devicemachine() -> String { "wallet-test-device" }
@MainActor
func eagleSystemBuild() -> String? { "wallet-test-build" }

@MainActor
final class EagleWalletCardAccess {
    let identifier: String
    private let readiness: () -> Bool
    private let resolve: (() -> EagleWalletCardAccess)?

    init(identifier: String, readiness: @escaping () -> Bool,
         resolve: (() -> EagleWalletCardAccess)? = nil) {
        self.identifier = identifier
        self.readiness = readiness
        self.resolve = resolve
    }

    var currentProvider: EagleWalletCardAccess { resolve?() ?? self }
    var providerIdentifier: String { currentProvider.identifier }
    var canDiscover: Bool { currentProvider.readiness() }

    static func legacy(manager: EagleAccessManager) -> EagleWalletCardAccess {
        WalletFixtureState.preparedFactories += 1
        return .init(identifier: "prepared", readiness: { manager.sbxready })
    }

    static func routing(prepared: EagleWalletCardAccess,
                        alternative: EagleWalletCardAccess,
                        prefersPrepared: @escaping () -> Bool,
                        observe: [WalletFixturePublisher]) -> EagleWalletCardAccess {
        WalletFixtureState.observedPublisherCount = observe.count
        // Only this inert dispatch mechanism is fake. The predicate below is
        // the real extracted source, retained and evaluated on each read.
        let selected = { prefersPrepared() ? prepared : alternative }
        _ = selected()
        return .init(identifier: "routing", readiness: { false }, resolve: selected)
    }
}

@MainActor
enum EagleHotd0gWalletCardProvider {
    static func make() -> EagleWalletCardAccess {
        WalletFixtureState.alternativeFactories += 1
        return .init(identifier: "alternative",
                     readiness: { WalletFixtureState.alternativeReadable })
    }

SELECT_LIVE_SOURCE

PREPARED_ROUTE_SOURCE
}

@main
enum WalletSelectionChecks {
    @MainActor
    static func main() {
        let full = EagleAccessRoute(engineID: "fixture-only-registered", scope: .fullPrepare)
        let kernel = EagleAccessRoute(engineID: "fixture-only-diagnostic", scope: .kernelStageOnly)
        var groups = 0

        func create(_ route: EagleAccessRoute?, registered: Bool,
                    alternative: Bool = false, ready: Bool = true) -> EagleWalletCardAccess {
            WalletFixtureState.reset(route: route, registered: registered,
                                     alternative: alternative, ready: ready)
            let access = EagleHotd0gWalletCardProvider.selectLive()
            precondition(WalletFixtureState.preparedFactories == 1)
            precondition(WalletFixtureState.alternativeFactories == 1)
            precondition(WalletFixtureState.observedPublisherCount == 1)
            return access
        }

        let noRoute = create(nil, registered: true)
        precondition(noRoute.providerIdentifier == "alternative")
        precondition(WalletFixtureState.routeQueries > 0 && WalletFixtureState.registryQueries == 0)
        groups += 1

        let diagnostic = create(kernel, registered: true)
        precondition(diagnostic.providerIdentifier == "alternative")
        precondition(WalletFixtureState.routeQueries > 0 && WalletFixtureState.registryQueries == 0)
        groups += 1

        let noBackend = create(full, registered: false)
        precondition(noBackend.providerIdentifier == "alternative")
        precondition(WalletFixtureState.registryQueries > 0)
        precondition(WalletFixtureState.registryScopes.allSatisfy { $0 == .fullPrepare })
        groups += 1

        let registered = create(full, registered: true)
        precondition(registered.providerIdentifier == "prepared" && registered.canDiscover)
        precondition(WalletFixtureState.registryQueries > 0)
        precondition(WalletFixtureState.registryScopes.allSatisfy { $0 == .fullPrepare })
        groups += 1

        let workingAlternative = create(full, registered: true, alternative: true, ready: false)
        precondition(workingAlternative.providerIdentifier == "alternative" && workingAlternative.canDiscover)
        precondition(WalletFixtureState.routeQueries == 0 && WalletFixtureState.registryQueries == 0)
        groups += 1

        let coldPrepared = create(full, registered: true, alternative: false, ready: false)
        precondition(coldPrepared.providerIdentifier == "prepared" && !coldPrepared.canDiscover)
        groups += 1

        let bothReady = create(full, registered: true, alternative: true, ready: true)
        precondition(bothReady.providerIdentifier == "prepared" && bothReady.canDiscover)
        groups += 1

        let noRegisteredRoute = create(full, registered: false, alternative: true, ready: true)
        precondition(noRegisteredRoute.providerIdentifier == "alternative" && noRegisteredRoute.canDiscover)
        groups += 1

        // Keep one facade and both factory instances throughout this sequence.
        let dynamic = create(nil, registered: false, alternative: true, ready: false)
        let facadeID = ObjectIdentifier(dynamic)
        let alternativeID = ObjectIdentifier(dynamic.currentProvider)
        precondition(dynamic.providerIdentifier == "alternative")
        WalletFixtureState.route = full
        WalletFixtureState.backendRegistered = true
        precondition(dynamic.providerIdentifier == "alternative")
        precondition(WalletFixtureState.routeQueries == 0 && WalletFixtureState.registryQueries == 0)
        EagleAccessManager.shared.sbxready = true
        precondition(dynamic.providerIdentifier == "prepared")
        let preparedID = ObjectIdentifier(dynamic.currentProvider)
        precondition(preparedID != alternativeID)
        WalletFixtureState.backendRegistered = false
        precondition(ObjectIdentifier(dynamic.currentProvider) == alternativeID)
        WalletFixtureState.backendRegistered = true
        let registryBeforeKernel = WalletFixtureState.registryQueries
        WalletFixtureState.route = kernel
        precondition(dynamic.providerIdentifier == "alternative")
        precondition(WalletFixtureState.registryQueries == registryBeforeKernel)
        WalletFixtureState.route = full
        precondition(ObjectIdentifier(dynamic.currentProvider) == preparedID)
        EagleAccessManager.shared.sbxready = false
        let routeQueriesBeforeLoss = WalletFixtureState.routeQueries
        precondition(ObjectIdentifier(dynamic.currentProvider) == alternativeID)
        precondition(WalletFixtureState.routeQueries == routeQueriesBeforeLoss)
        precondition(ObjectIdentifier(dynamic) == facadeID)
        precondition(WalletFixtureState.preparedFactories == 1 && WalletFixtureState.alternativeFactories == 1)
        groups += 1

        print("PASS: \(groups) real Wallet selector groups; opaque in-memory route/registry/factories; no engine or file access")
    }
}
'''


def wallet_selection_member(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def verify_wallet_selection(repo: Path) -> None:
    provider = (repo / app_source_path(
        "EagleServices/Wallet/EagleHotd0gWalletCardProvider.swift"
    )).read_text()
    selector = wallet_selection_member(
        provider, "static func selectLive() -> EagleWalletCardAccess {"
    )
    route_gate = wallet_selection_member(
        provider, "private static func hasPreparedRoute() -> Bool {"
    )
    code = WALLET_SELECTION_FIXTURE.replace("SELECT_LIVE_SOURCE", selector).replace(
        "PREPARED_ROUTE_SOURCE", route_gate
    )
    with tempfile.TemporaryDirectory(prefix="eagle-wallet-selection-admission-") as directory:
        source = Path(directory) / "WalletSelection.swift"
        executable = Path(directory) / "wallet-selection"
        source.write_text(code)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(repo / app_source_path("EagleCore/Access/EagleAccessRoute.swift")),
            str(source), "-o", str(executable),
        ], check=True, timeout=60)
        subprocess.run([str(executable)], check=True, timeout=30)


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    verify_wallet_selection(repo)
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
