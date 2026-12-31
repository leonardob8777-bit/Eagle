import Foundation
import Combine
import UIKit

/// Owns only client coordination and last verified live state. Originals stay
/// with the native view; no color, pointer or recipe preference is stored here.
@MainActor
final class EagleNativeBackgroundController: ObservableObject {
    nonisolated enum Surface: Int32, CaseIterable, Sendable { case island = 0, dock = 1 }

    nonisolated struct Result: Sendable {
        let succeeded: Bool
        let message: String
        let shouldNotify: Bool
    }

    private nonisolated final class Work: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var started = false
        private var entered = false

        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func startOnce() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !started else { return false }
            started = true
            return true
        }
        func enterUnlessCancelled() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !cancelled, !entered else { return false }
            entered = true
            return true
        }
    }

    private nonisolated struct Context: Sendable {
        let access: EagleSpringBoardAuraAccessBox
        let snapshot: EagleFileBrowserReadSnapshot
        let engine: String
        let generation: UInt64
    }

    private nonisolated struct Response: Sendable {
        var nativeResult: Int32?
        var targetPID: Int32 = -1
        var currentPID: Int32 = -1
    }

    private struct Receipt {
        let engine: String
        let generation: UInt64
        let pid: Int32
    }

    @MainActor private final class BackgroundTime {
        private var identifier: UIBackgroundTaskIdentifier = .invalid

        func begin(onExpire: @escaping @Sendable () -> Void) {
            identifier = UIApplication.shared.beginBackgroundTask(withName: "Native background") { [weak self] in
                onExpire()
                Task { @MainActor in self?.end() }
            }
        }

        func end() {
            guard identifier != .invalid else { return }
            let current = identifier
            identifier = .invalid
            UIApplication.shared.endBackgroundTask(current)
        }
    }

    static let shared = EagleNativeBackgroundController()

    /// An absent entry is unknown, never a verified original/default color.
    @Published private(set) var hidden: [Surface: Bool] = [:]
    @Published private(set) var needsRecovery: Set<Surface> = []
    @Published private(set) var isOperating = false
    /// Lets the UI discard an older asynchronous identity lookup.
    @Published private(set) var stateRevision: UInt64 = 0

    private let manager: EagleAccessManager
    private let runtimeMajor: @MainActor () -> Int
    private let isForeground: @MainActor () -> Bool
    private let currentPID: @Sendable () -> Int32
    private let schedule: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let log: @Sendable (String) -> Void
    private var receipts: [Surface: Receipt] = [:]
    private var operationID: UUID?
    private var operationOwner: UUID?
    private var work: Work?

    private convenience init() {
        self.init(
            manager: .shared,
            runtimeMajor: { ProcessInfo.processInfo.operatingSystemVersion.majorVersion },
            isForeground: { UIApplication.shared.applicationState == .active },
            currentPID: { EagleAuraStudioAccess.currentSpringBoardPID() },
            schedule: { body in DispatchQueue.global(qos: .userInitiated).async(execute: body) },
            log: { line in
                EaglePrepareDiagnosticBridge.shared.log(line)
                _ = eagle_diagnostic_sink_sync()
            }
        )
    }

    /// Dependencies retain the existing public operation boundaries and allow
    /// inert lifecycle tests without a renderer, device or file provider.
    init(
        manager: EagleAccessManager,
        runtimeMajor: @escaping @MainActor () -> Int,
        isForeground: @escaping @MainActor () -> Bool,
        currentPID: @escaping @Sendable () -> Int32,
        schedule: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.manager = manager
        self.runtimeMajor = runtimeMajor
        self.isForeground = isForeground
        self.currentPID = currentPID
        self.schedule = schedule
        self.log = log
    }

    private var remoteWorkInProgress: Bool {
        #if DISABLE_REMOTECALL
        false
        #else
        manager.rcrunning
        #endif
    }

    private var ready: Bool {
        runtimeMajor() == 27 && manager.preparedEngineIdentifier == "lara" &&
            manager.dsready && manager.hasOffsets && manager.vfsready && manager.sbxready &&
            !manager.rcSafetyLocked && manager.preparedSpringBoardAuraAccess != nil
    }

    func setHidden(_ requested: Bool, for surface: Surface, ownerID: UUID = UUID()) async -> Result {
        let id = UUID()
        let label = String(id.uuidString.prefix(8))
        log("(eagle.native.background) op=\(label) stage=request surface=\(surface.rawValue) hidden=\(requested)")
        guard !Task.isCancelled else { return cancelled() }
        guard !isOperating, !manager.fileopinprogress, !manager.dsrunning,
              !remoteWorkInProgress, !manager.vfsrunning, !manager.sbxrunning, isForeground() else {
            return failure(en: "Wait for the current operation and return to Eagle.",
                           es: "Espera a que termine la operación y vuelve a Eagle.")
        }
        guard ready, let access = manager.preparedSpringBoardAuraAccess else {
            return failure(en: "Prepare Eagle access before changing the native background.",
                           es: "Prepara el acceso de Eagle antes de cambiar el fondo nativo.")
        }
        // Capture before publishing fileopinprogress: the existing snapshot
        // readiness deliberately excludes another active file operation.
        let snapshot = manager.fileBrowserReadSnapshot()
        guard snapshot.isVFSReady, let generation = snapshot.nativeReservation?.generation else {
            return failure(en: "The prepared session is unavailable. Nothing was changed.",
                           es: "La sesión preparada no está disponible. No se cambió nada.")
        }
        let context = Context(access: EagleSpringBoardAuraAccessBox(access), snapshot: snapshot,
                              engine: "lara", generation: generation)
        let ticket = Work()
        operationID = id; operationOwner = ownerID; work = ticket
        stateRevision &+= 1
        isOperating = true
        manager.fileopinprogress = true
        let backgroundTime = BackgroundTime()
        backgroundTime.begin { ticket.cancel() }
        let observer = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: nil
        ) { _ in ticket.cancel() }
        defer {
            NotificationCenter.default.removeObserver(observer)
            backgroundTime.end()
            // A late completion never releases another operation's UI flags.
            if operationID == id {
                work = nil; operationID = nil; operationOwner = nil
                manager.fileopinprogress = false; isOperating = false
            }
        }
        log("(eagle.native.background) op=\(label) stage=admitted generation=\(generation)")
        let getPID = currentPID
        let writeLog = log
        let response: Response = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                schedule {
                    guard ticket.startOnce() else { return }
                    Task.detached { [self] in
                        // Recheck app-side guards before taking a reservation;
                        // never synchronously wait for MainActor while holding it.
                        let admitted = await self.mayEnter(id: id, context: context, ticket: ticket)
                        let response = admitted ? Self.perform(
                            requested, surface: surface, context: context,
                            ticket: ticket, label: label, getPID: getPID, log: writeLog
                        ) : Response()
                        continuation.resume(returning: response)
                    }
                }
            }
        } onCancel: { ticket.cancel() }

        guard operationID == id else { return cancelled() }
        let matches = contextMatches(context)
        let pidMatches = response.targetPID > 0 && response.currentPID == response.targetPID
        let notify = !ticket.isCancelled && !Task.isCancelled && isForeground() && matches
        log("(eagle.native.background) op=\(label) stage=identity result=\(response.nativeResult.map(String.init) ?? "not-entered") pidMatched=\(pidMatches) contextMatched=\(matches)")
        if matches, pidMatches, response.nativeResult == 0 {
            receipts[surface] = Receipt(engine: context.engine, generation: generation, pid: response.targetPID)
            hidden[surface] = requested
            needsRecovery.remove(surface)
            stateRevision &+= 1
            return Result(succeeded: true, message: EagleLocalization.text(
                en: requested ? "Background color updated." : "Original background color restored.",
                es: requested ? "Color del fondo actualizado." : "Color original del fondo restaurado."
            ), shouldNotify: notify)
        }
        if response.currentPID > 0, response.targetPID > 0, response.currentPID != response.targetPID {
            invalidate(knownPID: response.currentPID)
        } else {
            invalidate(knownPID: nil)
            if response.nativeResult != nil {
                // This is uncertainty, not a new verified hidden/OFF receipt.
                if response.targetPID > 0 {
                    receipts[surface] = Receipt(engine: context.engine, generation: generation, pid: response.targetPID)
                }
                hidden.removeValue(forKey: surface)
                needsRecovery.insert(surface)
                stateRevision &+= 1
            }
        }
        if ticket.isCancelled && response.nativeResult == nil { return cancelled() }
        return failure(en: "The background update could not be verified. Restore remains available.",
                       es: "No se pudo verificar el cambio del fondo. Restaurar sigue disponible.", notify: notify)
    }

    func cancelPendingWork(ownerID: UUID) {
        guard operationOwner == ownerID else { return }
        work?.cancel()
    }

    /// No RPC and no persisted cache. A busy/unknown PID is not a restart.
    func reconcile(knownPID: Int32? = nil) {
        guard !isOperating else { return }
        invalidate(knownPID: knownPID)
    }

    private func invalidate(knownPID: Int32?) {
        let engine = manager.preparedEngineIdentifier
        let generation = manager.fileBrowserReadSnapshot().nativeReservation?.generation
        var changed = false
        for (surface, receipt) in receipts {
            if let knownPID, knownPID > 0, knownPID != receipt.pid {
                hidden.removeValue(forKey: surface); needsRecovery.remove(surface)
                receipts.removeValue(forKey: surface)
                changed = true
            } else if !ready || engine != receipt.engine || generation != receipt.generation {
                changed = hidden.removeValue(forKey: surface) != nil || changed
                changed = needsRecovery.insert(surface).inserted || changed
            }
        }
        if changed { stateRevision &+= 1 }
    }

    private func contextMatches(_ context: Context) -> Bool {
        ready && manager.preparedEngineIdentifier == context.engine &&
            manager.fileBrowserReadSnapshot().nativeReservation?.generation == context.generation
    }

    private func mayEnter(id: UUID, context: Context, ticket: Work) -> Bool {
        operationID == id && !ticket.isCancelled && isForeground() && contextMatches(context) &&
            manager.fileopinprogress && !manager.dsrunning && !remoteWorkInProgress &&
            !manager.vfsrunning && !manager.sbxrunning
    }

    private nonisolated static func perform(
        _ hidden: Bool, surface: Surface, context: Context, ticket: Work,
        label: String, getPID: @Sendable () -> Int32, log: @Sendable (String) -> Void
    ) -> Response {
        guard !ticket.isCancelled else { return Response() }
        return context.snapshot.withCapturedNativeSession(failure: Response()) {
            guard !ticket.isCancelled else { return Response() }
            log("(eagle.native.background) op=\(label) stage=target.lookup")
            let target = getPID()
            guard target > 0, ticket.enterUnlessCancelled() else {
                return Response(targetPID: target, currentPID: target)
            }
            log("(eagle.native.background) op=\(label) stage=native.call surface=\(surface.rawValue) hidden=\(hidden) targetPID=\(target)")
            let result = surface == .island
                ? context.access.value.setIslandBackgroundHidden(hidden)
                : context.access.value.setDockBackgroundHidden(hidden)
            // Persist the returned boundary before the second identity lookup.
            log("(eagle.native.background) op=\(label) stage=native.returned result=\(result)")
            let current = getPID()
            return Response(nativeResult: result, targetPID: target, currentPID: current)
        }
    }

    private func cancelled() -> Result {
        Result(succeeded: false, message: EagleLocalization.text(
            en: "Background update cancelled before changing the view.",
            es: "Actualización del fondo cancelada antes de cambiar la vista."
        ), shouldNotify: false)
    }

    private func failure(en: String, es: String, notify: Bool = true) -> Result {
        Result(succeeded: false, message: EagleLocalization.text(en: en, es: es), shouldNotify: notify)
    }
}
