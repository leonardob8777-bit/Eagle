#!/usr/bin/env python3
"""Check that exported Prepare labels agree with the actual admission gate."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
fixture = r'''
import Foundation

func check(
    _ version: OperatingSystemVersion,
    _ machine: String,
    _ expected: String,
    build: String? = nil
) {
    let support = eagleSupportAssessment(version: version, machine: machine, systemBuild: build)
    precondition(EaglePrepareSupportDescription.text(support, simulator: false) == expected)
    precondition(EaglePrepareSupportDescription.text(support, simulator: true) == "unavailable [simulator]")
}

check(OperatingSystemVersion(majorVersion: 16, minorVersion: 6, patchVersion: 0),
      "iPhone14,5", "possible [ios16.experimental]")
check(OperatingSystemVersion(majorVersion: 16, minorVersion: 7, patchVersion: 2),
      "iPad13,1", "possible [ipados16.engine-unverified]")
check(OperatingSystemVersion(majorVersion: 16, minorVersion: 7, patchVersion: 2),
      "iPhone11,6", "testedNeedsMoreTesting [ios16.7.2.tested-limited]")
check(OperatingSystemVersion(majorVersion: 16, minorVersion: 7, patchVersion: 2),
      "iPhone11,4", "testedNeedsMoreTesting [ios16.7.2.tested-limited]")
check(OperatingSystemVersion(majorVersion: 16, minorVersion: 7, patchVersion: 2),
      "iPhone14,5", "possible [ios16.experimental]")
check(OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2),
      "iPhone17,1", "supported [ios17.0-ios18.7.1.supported]")
check(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0),
      "iPhone17,1", "supported [ios26.0-ios26.0.1.supported]")
check(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0),
      "iPhone18,1", "unavailable [device.mie.unsupported]")
check(OperatingSystemVersion(majorVersion: 26, minorVersion: 2, patchVersion: 0),
      "iPhone17,1", "unavailable [ios26.after-26.0.1.unsupported]")
let ios16 = OperatingSystemVersion(majorVersion: 16, minorVersion: 6, patchVersion: 0)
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
    OperatingSystemVersion(majorVersion: 15, minorVersion: 8, patchVersion: 0),
    surface: .dock, modelIdentifier: "iPhone15,2"))
precondition(EagleSpringBoardEffectIdentity.isCurrent(
    storedPID: 101, currentPID: 101, version: ios16,
    surface: .island, modelIdentifier: "iPhone15,2"))
precondition(!EagleSpringBoardEffectIdentity.isCurrent(
    storedPID: 101, currentPID: 102, version: ios16,
    surface: .island, modelIdentifier: "iPhone15,2"))
precondition(!EagleSpringBoardEffectIdentity.isCurrent(
    storedPID: 101, currentPID: 101, version: ios16,
    surface: .island, modelIdentifier: "iPhone14,5"))
precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0)))
precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 18, minorVersion: 6, patchVersion: 2)))
precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 18, minorVersion: 7, patchVersion: 2)))
precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)))
precondition(EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)))
precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 2)))
precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(
    OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)))
let ios27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(ios27))
let terminusContext = EagleAccessContext(
    version: ios27, machine: "iPhone12,8", systemBuild: "24B156"
)
let terminus = EagleProviderFeatureAdmission.assess(
    context: terminusContext,
    route: EagleAccessRoute(engineID: "terminus", scope: .kernelStageOnly),
    fullPrepareBackendRegistered: false
)
precondition(terminus.provider == .terminus && terminus.canRunKernelCheck)
precondition(!terminus.canStartFullPrepare)
precondition(!terminus.admits(.remoteCallCustomizer,
    readyCapabilities: [.exploit, .remoteCall]))
#if EAGLE_A18_PREPARE_LAB
check(OperatingSystemVersion(majorVersion: 18, minorVersion: 5, patchVersion: 0),
      "iPhone17,3", "kernel-stage-only [iphone17,3-ios18.5.kernel-stage-lab]", build: "22F76")
check(OperatingSystemVersion(majorVersion: 18, minorVersion: 5, patchVersion: 0),
      "iPhone17,3", "unavailable [iphone17,3-ios18.5.field-restart]", build: "22F77")
#endif
print("PASS: Prepare admission and independent Dock/Island renderer gates for iOS 16, 17, 18, 26 and simulator")
'''

with tempfile.TemporaryDirectory(prefix="eagle-prepare-description-") as directory:
    source = Path(directory) / "main.swift"
    source.write_text(fixture)
    for name, flags in (("public", []), ("lab", ["-D", "EAGLE_A18_PREPARE_LAB"])):
        binary = Path(directory) / name
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", *flags,
            str(ROOT / app_source_path("funcs/isunsupported.swift")),
            str(ROOT / app_source_path("EagleCore/Features/EaglePrepareSupportDescription.swift")),
            str(ROOT / app_source_path("EagleCore/Features/EagleSpringBoardEffectIdentity.swift")),
            str(ROOT / app_source_path("EagleCore/Access/EagleAccessRoute.swift")),
            str(ROOT / app_source_path("EagleCore/Access/EagleTerminusProfile.swift")),
            str(ROOT / app_source_path("config/EagleFeatureProfile.swift")),
            str(ROOT / app_source_path("EagleCore/Features/EagleProviderFeatureAdmission.swift")),
            str(source), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=20)

snapshot = (ROOT / app_source_path("classes/EagleSupportSnapshot.swift")).read_text()
diagnostic = (ROOT / app_source_path("classes/EaglePrepareDiagnostics.swift")).read_text()
center = (ROOT / app_source_path("views/new/EagleCompatibilityCenterView.swift")).read_text()
assert "Selected access route: \\(accessRoute)" in snapshot
assert "Legacy Prepare support: \\(prepareSupport)" in snapshot
assert "Selected access route: \\(EagleSupportSnapshot.accessRouteText(" in diagnostic
assert "Legacy Prepare support: \\(EaglePrepareSupportDescription.text(" in diagnostic
assert "EagleProviderFeatureAdmission.assess(" in center
assert "providerAdmission.canStartFullPrepare && !island.isSimulator" in center
assert "features.terminusIntegrationPending = providerAdmission.provider == .terminus" in center
assert "prepareAllowed: prepareAllowedOnDevice" in center
assert "dockEffectsSupportedOS: EagleSpringBoardEffectIdentity.supportsRenderer(" in center
assert "islandEffectsSupportedOS: EagleSpringBoardEffectIdentity.supportsRenderer(" in center
assert "effectsReady: !simulator && accessManager.dsready" in center
assert "passcodeReady: !simulator && passcodeAccess.isReady" in center
assert "walletMutationReady: !simulator && walletAccess.canMutate" in center
assert "canAttemptWallpaperInstallation: !simulator" in center
assert "if island.isSimulator {\n            return EagleLocalization.text(en: \"Prepare unavailable\"" in center
print("PASS: report and Compatibility Center show selected provider and its actual scope")
