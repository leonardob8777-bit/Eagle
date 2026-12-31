import Foundation
import Combine

/// Presentation of the existing Prepare admission. This does not grant access
/// or replace the selected provider's runtime checks.
@MainActor
struct EaglePreparePresentation {
    let legacySupport: EagleSupportAssessment
    let admission: EaglePrepareViewAdmission
    let isSimulator: Bool
    let privateKernelStageLab: Bool

    static var current: Self {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        let route = EagleAccessComposition.select(for: context)
        let admission = EaglePrepareViewAdmission(
            route: route,
            fullPrepareBackendRegistered: route.map {
                EaglePrepareEngineRegistry.make(for: $0) != nil
            } ?? false
        )
#if targetEnvironment(simulator)
        let isSimulator = true
#else
        let isSimulator = false
#endif
#if EAGLE_A18_PREPARE_LAB
        let privateKernelStageLab = eaglePrepareExecutionRoute(
            version: context.version, machine: context.machine,
            systemBuild: context.systemBuild
        ) == .a18KernelStageLab
#else
        let privateKernelStageLab = false
#endif
        return Self(
            legacySupport: eagleSupportAssessment(), admission: admission,
            isSimulator: isSimulator, privateKernelStageLab: privateKernelStageLab
        )
    }

    var canAttemptPrepare: Bool {
        !isSimulator && admission.canAttemptPrepare(privateKernelStageLab: privateKernelStageLab)
    }

    var showsSelectedRouteAvailability: Bool {
        !isSimulator && admission.canStartFullPrepare && admission.route?.engineID != "darksword"
    }

    var displayStatus: EagleSupportStatus {
        guard canAttemptPrepare else { return .unsupported }
        return showsSelectedRouteAvailability ? .supported : legacySupport.status
    }

    func message(spanish: Bool) -> String {
        if isSimulator {
            return spanish
                ? "Preparar no está disponible en el simulador. Las vistas previas siguen disponibles."
                : "Prepare is unavailable in Simulator. Previews remain available."
        }
        if showsSelectedRouteAvailability {
            return spanish
                ? "Preparar está disponible para este dispositivo y esta versión de iOS. Eagle elige automáticamente el acceso compatible."
                : "Prepare is available for this device and iOS version. Eagle chooses the compatible access automatically."
        }
        if !canAttemptPrepare && legacySupport.allowsPrepare {
            return spanish
                ? "Preparar no está disponible con la configuración actual. Las vistas previas siguen disponibles."
                : "Prepare is unavailable with the current configuration. Previews remain available."
        }
        return legacySupport.message(spanish: spanish)
    }
}

/// Loads compatibility metadata only; live Prepare remains a separate user action.
@MainActor
final class EaglePrepareAvailability: ObservableObject {
    enum Phase { case idle, checking, available, unavailable }

    static let shared = EaglePrepareAvailability()
    @Published private(set) var phase = Phase.idle
    private var refresh: Task<Bool, Never>?
    private let resolve: @MainActor () -> EaglePreparePresentation
    private let canWarmMetadata: () -> Bool
    private let loadMetadata: @Sendable () -> Bool

    init(
        resolve: @escaping @MainActor () -> EaglePreparePresentation = { .current },
        canWarmMetadata: @escaping () -> Bool = {
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 &&
                ["iPhone", "iPad", "iPod"].contains { devicemachine().hasPrefix($0) }
        },
        loadMetadata: @escaping @Sendable () -> Bool = {
            LKProfileUpdater.shared.ensureProfileForStartup()
        }
    ) {
        self.resolve = resolve
        self.canWarmMetadata = canWarmMetadata
        self.loadMetadata = loadMetadata
    }

    var presentation: EaglePreparePresentation { resolve() }
    var isChecking: Bool {
        phase == .checking || (phase == .idle && needsMetadata)
    }
    var canRetryMetadata: Bool { phase == .unavailable && needsMetadata }
    var canRequestPrepare: Bool {
        presentation.canAttemptPrepare || isChecking || canRetryMetadata
    }
    func message(spanish: Bool) -> String {
        if isChecking {
            return spanish
                ? "Comprobando la compatibilidad para este dispositivo y esta versión de iOS."
                : "Checking compatibility for this device and iOS version."
        }
        if canRetryMetadata {
            return spanish
                ? "Compatibilidad sin verificar. Reintenta la comprobación o comparte un reporte de Preparar."
                : "Compatibility not verified. Retry the check or share a Prepare report."
        }
        return presentation.message(spanish: spanish)
    }
    private var needsMetadata: Bool {
        !presentation.isSimulator && !presentation.canAttemptPrepare && canWarmMetadata()
    }

    func refreshIfNeeded(retry: Bool = false) async -> Bool {
        if let refresh {
            _ = await refresh.value
            return presentation.canAttemptPrepare
        }
        if presentation.canAttemptPrepare {
            phase = .available
            return true
        }
        guard needsMetadata, phase != .unavailable || retry else {
            phase = .unavailable
            return false
        }
        phase = .checking
        let load = loadMetadata
        let operation = Task.detached(priority: .userInitiated) { load() }
        refresh = operation
        _ = await operation.value
        refresh = nil
        let admitted = presentation.canAttemptPrepare
        phase = admitted ? .available : .unavailable
        return admitted
    }
}

/// A presentation may consume an automatic request once; leaving invalidates pending work.
struct EaglePrepareRequestState {
    private(set) var isActive = false
    private(set) var isPending = false
    private var consumedAutoStart: UUID?
    private var generation = 0

    mutating func appear() { isActive = true }
    mutating func disappear() {
        isActive = false
        isPending = false
        generation += 1
    }
    mutating func begin(autoStart: UUID?, busy: Bool, ready: Bool) -> Int? {
        guard isActive, !isPending else { return nil }
        if let autoStart {
            guard consumedAutoStart != autoStart else { return nil }
            consumedAutoStart = autoStart
        }
        guard !busy, !ready else { return nil }
        generation += 1
        isPending = true
        return generation
    }
    func isCurrent(_ token: Int) -> Bool { isActive && isPending && token == generation }
    mutating func finish(_ token: Int) {
        if token == generation { isPending = false }
    }
}
