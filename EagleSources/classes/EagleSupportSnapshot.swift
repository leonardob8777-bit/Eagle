import Darwin
import Foundation
import SwiftUI
import UIKit

enum EagleDeviceIdentity {
    static func displayName(for identifier: String) -> String {
        guard let marketingName = marketingNames[identifier] else {
            return identifier
        }
        return "\(marketingName) (\(identifier))"
    }

    private static let marketingNames: [String: String] = [
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone19,2": "iPhone 18 Pro",
        "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone19,7": "iPhone 18 Pro Max",
        "iPhone19,4": "iPhone Duo",
    ]
}

extension EagleDynamicIslandCompatibility {
    var displayModel: String {
        EagleDeviceIdentity.displayName(for: modelIdentifier)
    }
}

enum EagleSupportSnapshot {
    static func accessRouteText(
        version: OperatingSystemVersion,
        machine: String,
        systemBuild: String?
    ) -> String {
        let context = EagleAccessContext(
            version: version, machine: machine, systemBuild: systemBuild
        )
        if let route = EagleAccessComposition.select(for: context) {
            switch route.scope {
            case .fullPrepare:
                return "\(route.engineID): full Prepare candidate; live result unverified"
            case .kernelStageOnly:
                if route.engineID == EagleTerminusKernelRoute.engineID {
                    guard let profile = EagleTerminusProfile.resolve(for: context) else {
                        return "terminus: unprofiled native diagnostic only; Eagle feature access unavailable"
                    }
                    if !profile.supportsMappedKernelIO {
                        return "terminus: profile diagnostics only; mapped kernel read/write unavailable"
                    }
                }
                return "\(route.engineID): kernel stage only; Eagle feature access unavailable"
            }
        }
        if let profile = EagleTerminusProfile.resolve(for: context),
           !profile.supportsMappedKernelIO {
            return "terminus: upstream profile present; mapped kernel read/write unavailable"
        }
        return "none"
    }

    /// Captures app-owned readiness without entering the native engine or
    /// opening a SpringBoard session. This is useful after a failed Prepare.
    @MainActor
    static func effectPresentation(
        manager: EagleAccessManager,
        version: OperatingSystemVersion,
        simulator: Bool,
        support: EagleSupportAssessment? = nil,
        modelIdentifier: String,
        systemBuild: String? = nil
    ) -> EagleSpringBoardEffectPresentation {
        let context = EagleAccessContext(
            version: version, machine: modelIdentifier,
            systemBuild: systemBuild ?? sysctlString("kern.osversion")
        )
        let route = EagleAccessComposition.select(for: context)
        let registered: (any EaglePrepareEngine)? = route.flatMap { route in
            route.scope == .fullPrepare ? EaglePrepareEngineRegistry.make(for: route) : nil
        }
        let legacyAllowed = (support ?? eagleSupportAssessment(
            version: version, machine: modelIdentifier, systemBuild: context.systemBuild
        )).allowsPrepare
        let hardware = EagleDynamicIslandCompatibility.classify(
            runtimeMachine: modelIdentifier, modelIdentifier: modelIdentifier,
            isSimulator: simulator
        ).availability
        let islandHardware: EagleSpringBoardEffectPresentation.IslandHardware
        switch hardware {
        case .supported: islandHardware = .supported
        case .unsupported: islandHardware = .absent
        case .unknown: islandHardware = .unknown
        }
        return EagleSpringBoardEffectPresentation(
            simulator: simulator,
            compatibilityChecking: EaglePrepareAvailability.shared.isChecking,
            compatibilityUnverified: EaglePrepareAvailability.shared.canRetryMetadata,
            selectedRendererAvailable: registered.map { $0 is any EagleSpringBoardAuraAccess } ?? false,
            legacyPrepareAllowed: legacyAllowed && registered != nil && route?.engineID == "darksword",
            preparedRendererReady: manager.preparedSpringBoardAuraAccess != nil &&
                manager.hasOffsets && manager.vfsready && manager.sbxready,
            legacyAccessReady: manager.dsready && manager.preparedEngineIdentifier == "darksword",
            remoteSafetyLocked: manager.rcSafetyLocked,
            legacyDockSupported: EagleSpringBoardEffectIdentity.supportsRenderer(
                version, surface: .dock, modelIdentifier: modelIdentifier),
            legacyIslandSupported: EagleSpringBoardEffectIdentity.supportsRenderer(
                version, surface: .island, modelIdentifier: modelIdentifier),
            islandHardware: islandHardware,
            nativeIntegrationPending: route?.engineID == "terminus" ||
                (route == nil && EagleTerminusProfile.resolve(for: context) != nil)
        )
    }

    @MainActor
    static func runtimeText(
        manager: EagleAccessManager,
        version: OperatingSystemVersion,
        simulator: Bool,
        support: EagleSupportAssessment? = nil,
        modelIdentifier: String = ""
    ) -> String {
        let prepareStage: String
        if manager.dsrunning {
            prepareStage = "running"
        } else if manager.dsready {
            prepareStage = "ready"
        } else if manager.dsfailed {
            prepareStage = "failed"
        } else if manager.dsattempted {
            prepareStage = "attempted; not ready"
        } else {
            prepareStage = "not attempted in this app session"
        }
        let effects = effectPresentation(
            manager: manager, version: version, simulator: simulator,
            support: support, modelIdentifier: modelIdentifier)
        let islandEvidence = terminusIslandEvidence(
            version: version,
            machine: modelIdentifier,
            systemBuild: sysctlString("kern.osversion"),
            hardware: EagleDynamicIslandCompatibility.classify(
                runtimeMachine: modelIdentifier,
                modelIdentifier: modelIdentifier,
                isSimulator: simulator
            ).availability
        )
        let dockRenderer = effects.diagnosticText(for: effects.dock)
        let islandRenderer = effects.diagnosticText(for: effects.island)
        return ([
            "Selected access route: \(accessRouteText(version: version, machine: modelIdentifier, systemBuild: sysctlString("kern.osversion")))",
            "Prepare stage: \(prepareStage)",
            "Prepared engine (app flag): \(manager.preparedEngineIdentifier ?? "none")",
            "Kernel offset data present (app flag): \(manager.hasOffsets)",
            "VFS ready (app flag): \(manager.vfsready)",
            "Sandbox ready (app flag): \(manager.sbxready)",
            "SpringBoard session ready (app flag): \(manager.rcready)",
            "Remote call safety locked: \(manager.rcSafetyLocked)",
            "Dock effect: \(dockRenderer)",
            "Island effect: \(islandRenderer)",
        ] + (islandEvidence.map { ["Terminus Island route evidence: \($0)"] } ?? []))
            .joined(separator: "\n")
    }

    static func makeText(
        defaults: UserDefaults = .standard,
        date: Date = Date()
    ) -> String {
        let bundle = Bundle.main
        let version = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        let build = bundle.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "unknown"
        let operatingSystem = ProcessInfo.processInfo.operatingSystemVersion
        let systemVersion = [
            operatingSystem.majorVersion,
            operatingSystem.minorVersion,
            operatingSystem.patchVersion,
        ].map(String.init).joined(separator: ".")
        let systemBuild = sysctlString("kern.osversion") ?? "unknown"
        let island = EagleDynamicIslandCompatibility.current
        let support = eagleSupportAssessment()
        let channel = EagleFeaturePolicy.persistedChannel(defaults: defaults)
        let language = EagleLanguage.resolve(defaults: defaults)
        let prepareSupport = EaglePrepareSupportDescription.text(
            support, simulator: island.isSimulator
        )
        let accessRoute = accessRouteText(
            version: operatingSystem,
            machine: island.modelIdentifier,
            systemBuild: systemBuild == "unknown" ? nil : systemBuild
        )
        let islandEvidence = terminusIslandEvidence(
            version: operatingSystem,
            machine: island.modelIdentifier,
            systemBuild: systemBuild == "unknown" ? nil : systemBuild,
            hardware: island.availability
        )
        let effects = effectPresentation(
            manager: .shared, version: operatingSystem, simulator: island.isSimulator,
            support: support, modelIdentifier: island.modelIdentifier, systemBuild: systemBuild)
        let dockRenderer = effects.diagnosticText(for: effects.dock)
        let islandRenderer = effects.diagnosticText(for: effects.island)

        return ([
            "Eagle Support Snapshot",
            "App: Eagle \(version) (\(build))",
            "Eagle module UUID (binary only): \(EagleExecutableIdentity.currentUUID)",
            "Host executable UUID (binary only): \(EagleExecutableIdentity.hostUUID)",
            "Device: \(island.displayModel)",
            "iOS: \(systemVersion) (\(systemBuild))",
            "Selected access route: \(accessRoute)",
            "Legacy Prepare support: \(prepareSupport)",
            "Dock renderer: \(dockRenderer)",
            "Island renderer: \(islandRenderer)",
            "Dynamic Island hardware: \(island.availability.rawValue)",
            "Feature channel: \(channel.rawValue)",
            "Interface language: \(language.rawValue)",
            "Generated: \(timestampFormatter.string(from: date))",
        ] + (islandEvidence.map { ["Terminus Island route evidence: \($0)"] } ?? []))
            .joined(separator: "\n")
    }

    private static func terminusIslandEvidence(
        version: OperatingSystemVersion,
        machine: String,
        systemBuild: String?,
        hardware: EagleDynamicIslandCompatibility.Availability
    ) -> String? {
        let context = EagleAccessContext(
            version: version, machine: machine, systemBuild: systemBuild
        )
        let route = EagleAccessComposition.select(for: context)
        guard route?.engineID == EagleTerminusKernelRoute.engineID else { return nil }
        let admission = EagleProviderFeatureAdmission.assess(
            context: context,
            route: route,
            fullPrepareBackendRegistered: false
        )
        return admission.islandCandidate(
            hardware: EagleProviderFeatureAdmission.IslandHardware(
                rawValue: hardware.rawValue
            ) ?? .unknown
        ).rawValue
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0,
              size > 1, size <= 4_096 else {
            return nil
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let length = buffer.firstIndex(of: 0) ?? buffer.count
        return String(decoding: buffer[..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

struct EagleSupportSnapshotCard: View {
    @ObservedObject private var accessManager = EagleAccessManager.shared
    @State private var copied = false

    private var snapshot: String {
        EagleSupportSnapshot.makeText() + "\n" +
            EagleSupportSnapshot.runtimeText(
                manager: accessManager,
                version: ProcessInfo.processInfo.operatingSystemVersion,
                simulator: EagleDynamicIslandCompatibility.current.isSimulator,
                modelIdentifier: EagleDynamicIslandCompatibility.current.modelIdentifier
            ) + "\n" + EagleHotd0gAccessState.shared.diagnosticText()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(EagleLocalization.text(
                    en: "Support Snapshot",
                    es: "Resumen de soporte"
                ))
                    .fontWeight(.medium)
                Text(EagleLocalization.text(
                    en: "Share app, device, iOS, and compatibility details without attaching logs.",
                    es: "Comparte la app, el dispositivo, iOS y la compatibilidad sin adjuntar logs."
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                ShareLink(item: snapshot) {
                    Text(EagleLocalization.text(en: "Share", es: "Compartir"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                // The contrasting colour on the black/white fill, grey while disabled.
                .eagleProminentLabel()

                Button(action: copySnapshot) {
                    Text(copied
                         ? EagleLocalization.text(en: "Copied", es: "Copiado")
                         : EagleLocalization.text(en: "Copy", es: "Copiar"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copySnapshot() {
        UIPasteboard.general.string = snapshot
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            copied = false
        }
    }
}
