//
//  EagleAccessManager.swift
//  Eagle
//
//  Created by ruter on 23.03.26.
//

import Combine
import Foundation
import Darwin
import notify
import UIKit
import WebKit


final class EagleAccessManager: ObservableObject {
    private var prepareEngine: any EaglePrepareEngine = EagleDarkSwordPrepareEngine()
    var preparedEngineIdentifier: String? {
        dsready ? prepareEngine.identifier : nil
    }
    var canUseLegacyKernelCacheTools: Bool {
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        return EagleLegacyEngineToolAdmission.allowsKernelCacheTools(
            route: EagleAccessComposition.select(for: context),
            preparedEngineIdentifier: preparedEngineIdentifier
        )
    }
    private var prepareEngineGeneration = UUID()
    private let sandboxFileAccess: any EagleSandboxFileAccess = EagleSandboxFileWriter()
    private var sandboxTokens: any EagleSandboxTokenAccess { prepareEngine.sandboxTokens }
    private var apfsOwnership: any EagleAPFSOwnershipAccess { prepareEngine.apfsOwnership }
    var filePermissionsAccess: (any EagleFilePermissionsAccess)? {
        guard dsready else { return nil }
        return prepareEngine.filePermissions
    }
    private let remoteSessions = EagleRemoteCallSessionStore()
    #if !DISABLE_REMOTECALL
    private let remoteSessionValidator = EagleRemoteCallSessionValidator()
    private let remoteFactory = EagleRemoteCallFactory()
    #endif
    private let diagnostics: EagleDiagnosticDelivery
    private var logHistory: EagleLogHistory { diagnostics.history }
    private var logHistoryObservation: AnyCancellable?
    var log: String {
        get { logHistory.text }
        set { logHistory.text = newValue }
    }
    nonisolated private let prepareDiagnostics = EaglePrepareDiagnosticBuffer()
    @Published var hasOffsets: Bool = false {
        didSet {
            if hasOffsets {
                EaglePrepareAttemptJournal.mark(
                    prepareAttemptID,
                    stage: .compatibilityDataReady,
                    detail: usesEngineCompatibility
                        ? "selected engine compatibility data verified"
                        : "kernelcache compatibility data resolved"
                )
            }
        }
    }
    @Published var dsrunning: Bool = false {
        didSet {
            #if !DISABLE_REMOTECALL
            if dsrunning { beginRemoteBackgroundTask() }
            else { DispatchQueue.main.async { [weak self] in self?.finishRemoteWorkIfIdle() } }
            #endif
        }
    }
    @Published var dsready: Bool = false
    @Published var dsattempted: Bool = false
    @Published var dsfailed: Bool = false
    @Published var dsprogress: Double = 0.0
    @Published var kernbase: UInt64 = 0
    @Published var kernslide: UInt64 = 0
    
    @Published var kaccessready: Bool = false
    @Published var kaccesserror: String?
    @Published var fileopinprogress: Bool = false {
        didSet {
            #if !DISABLE_REMOTECALL
            if !fileopinprogress { DispatchQueue.main.async { [weak self] in self?.finishRemoteWorkIfIdle() } }
            #endif
        }
    }
    @Published var testresult: String?
    #if !DISABLE_REMOTECALL
    @Published var rcrunning: Bool = false {
        didSet {
            // Reserve execution time before native work starts, including if
            // the user switches apps halfway through an apply operation.
            if rcrunning { beginRemoteBackgroundTask() }
            else {
                DispatchQueue.main.async { [weak self] in
                    self?.finishRemoteWorkIfIdle()
                }
            }
        }
    }
    @Published var eligibilitystate: Bool?
    @Published var eu1progress: Double = 0.0
    @Published var eu1running: Bool = false
    @Published var eu2progress: Double = 0.0
    @Published var eu2running: Bool = false
    @Published var rcLastError: String?
    #endif
    
    @Published var vfsready: Bool = false
    @Published var vfsinitlog: String = ""
    @Published var vfsattempted: Bool = false
    @Published var vfsfailed: Bool = false
    @Published var vfsrunning: Bool = false
    @Published var vfsprogress: Double = 0.0
    @Published var sbxready: Bool = false
    @Published var sbxattempted: Bool = false
    @Published var sbxfailed: Bool = false
    @Published var sbxrunning: Bool = false
    @Published var rcready: Bool = false
    @Published var rcfailed: Bool = false
    @Published private var remoteSafety = EagleRemoteCallSafetyState()
    var rcSafetyLocked: Bool { remoteSafety.isLocked }
    var rcSafetyReason: String? { remoteSafety.reason }
    @Published var showrespring: Bool = false
    private var respringPresentationID: UUID?
    
    @Published var showLogs: Bool = false
    
    var sbProc: RemoteCall? {
        get {
            #if !DISABLE_REMOTECALL
            guard Thread.isMainThread, rcready,
                  let storedSBProc = remoteSessions.session else {
                return remoteSessions.session
            }
            if let issue = remoteCallSessionIssue(storedSBProc, process: "SpringBoard") {
                rcLastError = issue
                rcready = false
                // Reading a property must not launch untracked teardown while
                // preparation or another worker is about to use the transport.
                logmsg("invalid SpringBoard session awaiting serialized cleanup: \(issue)")
                return nil
            }
            return storedSBProc
            #else
            return remoteSessions.session
            #endif
        }
        set {
            remoteSessions.replaceSession(newValue)
        }
    }
    private let remoteBackground = EagleRemoteCallBackgroundCoordinator()

    private var remoteCallAdmission: EagleRemoteCallAdmission {
        EagleRemoteCallAdmission(
            fileOperationInProgress: fileopinprogress,
            remoteRunning: rcrunning,
            freshSessionInFlight: remoteSessions.freshSessionInFlight,
            nativeCallInFlight: remoteSessions.nativeCallInFlight,
            safetyLocked: rcSafetyLocked
        )
    }

    func remoteAppDidEnterBackground() {
        remoteBackground.appDidEnterBackground(store: remoteSessions, host: self)
    }

    func remoteAppDidBecomeActive() {
        remoteBackground.appDidBecomeActive(store: remoteSessions, host: self)
        // Re-arm the lara socket carrier if we still hold kernel R/W (it is
        // closed on background to survive a force-quit SIGKILL). Returns <0 and
        // is ignored when there is no live kernel session.
        _ = lk_resume_carrier()
    }

    // EagleRemoteCallBackgroundHost: the background coordinator calls this once
    // all kernel work is idle. Closing the lara carrier here — not directly in
    // didEnterBackground — guarantees any async rcdestroy has finished using it.
    func suspendKernelCarrierForBackground() {
        lk_suspend_carrier()
    }

    private func beginRemoteBackgroundTask() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.beginRemoteBackgroundTask() }
            return
        }
        remoteBackground.begin(store: remoteSessions, host: self)
    }

    private func finishRemoteWorkIfIdle() {
        remoteBackground.finishIfIdle(store: remoteSessions, host: self)
    }
    private var prepareAttemptID: String?
    
    static let shared = EagleAccessManager(diagnostics: EagleAppDiagnostics.shared)
    init(diagnostics: EagleDiagnosticDelivery? = nil) {
        self.diagnostics = diagnostics ?? EagleAppDiagnostics.makeDelivery()
        logHistoryObservation = logHistory.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    nonisolated func enqueueDSLog(_ message: String) {
        prepareDiagnostics.enqueue(logLine: message, progress: nil) { [weak self] batch in
            self?.consumePrepareDiagnostics(batch)
        }
    }

    nonisolated func enqueueDSProgress(_ progress: Double) {
        // A non-finite native callback would trap when the UI converts the
        // percentage to Int. Reject it before it replaces a pending valid value.
        guard progress.isFinite else { return }
        let bounded = min(1.0, max(0.0, progress))
        prepareDiagnostics.enqueue(logLine: nil, progress: bounded) { [weak self] batch in
            self?.consumePrepareDiagnostics(batch)
        }
    }

    private func consumePrepareDiagnostics(_ batch: EaglePrepareDiagnosticBatch) {
        let lines = batch.lines
        let progress = batch.progress
        if !lines.isEmpty {
            let batch = lines.joined(separator: "\n")
            logHistory.append(batch)
            // pe_log already wrote through Eagle's file owner. Deliver the
            // callback to the visible history without appending it again.
            globallogger.presentNativeLog(batch)
        }
        // A native worker can finish before the 50 ms diagnostic batch is
        // delivered. Never let that late value replace terminal progress.
        if let progress, dsrunning {
            dsprogress = progress
        }
    }


    #if !DISABLE_REMOTECALL
    private func remoteCallSessionIssue(
        _ session: RemoteCall?,
        process: String
    ) -> String? {
        remoteSessionValidator.issue(session, process: process)
    }

    #endif

    /// Returns only whether this request reserved the shared cache/native
    /// gate. Route, lease and native success are reported by completion.
    @discardableResult
    func run(completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
            completion?(false)
            return false
        }
        EaglePrepareStartCoordinator().start(
            admission: remoteCallAdmission, store: remoteSessions,
            host: self, onAdmitted: { route in
                // The compatibility flag belongs to one backend. Lara always
                // verifies its applied signed profile for the new session.
                if route.engineID != prepareEngine.identifier ||
                    route.engineID != EagleLegacyDarkSwordRoute.engineID {
                    hasOffsets = false
                }
                if route.engineID == EagleLegacyDarkSwordRoute.engineID {
                    offsets_init()
                }
                return true
            }
        ) { result in
            EagleKernelCacheOperation.finish(cacheReservation)
            completion?(result)
        }
        return true
    }

    /// The private lab creates its one-shot journal only after route and
    /// native lease admission, while retaining the caller's cache ownership.
    func runLab(cacheReservation: UUID, onAdmitted: () -> Bool,
                completion: ((Bool) -> Void)? = nil) {
        guard EagleKernelCacheOperation.owns(cacheReservation) else {
            completion?(false)
            return
        }
        EaglePrepareStartCoordinator().start(
            admission: remoteCallAdmission, store: remoteSessions,
            host: self, onAdmitted: { _ in onAdmitted() }
        ) { result in
            EagleKernelCacheOperation.finish(cacheReservation)
            completion?(result)
        }
    }

    func installPrepareEngine(_ engine: any EaglePrepareEngine) {
        // Readiness belongs to the previous engine's verified native session.
        // A replacement must complete Prepare before exposing its capabilities.
        dsready = false
        prepareEngineGeneration = UUID()
        prepareEngine = engine
    }

    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        var generation: UInt64 = 0
        let generationAvailable = eagle_rc_lease_snapshot_generation(&generation)
        let nativeReservation = generationAvailable ? EagleFileBrowserReadReservation(
            generation: generation,
            begin: { eagle_rc_lease_begin_operation_if_generation($0) },
            end: { eagle_rc_lease_end_operation() }
        ) : nil
        return EagleFileBrowserReadSnapshot(
            engine: prepareEngine,
            isVFSReady: vfsready && !fileopinprogress && generationAvailable,
            nativeReservation: nativeReservation
        )
    }

    func laraLaunchdConfigurationSnapshot() -> EagleLaraLaunchdConfigurationSnapshot? {
        let machine = devicemachine()
        guard let build = eagleSystemBuild(),
              dsready, hasOffsets, vfsready, sbxready,
              !dsrunning, !vfsrunning, !sbxrunning, !rcrunning,
              !fileopinprogress, !rcSafetyLocked,
              prepareEngine.identifier == "lara" else { return nil }
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: machine, systemBuild: build
        )
        guard let route = EagleAccessComposition.select(for: context),
              route.engineID == prepareEngine.identifier, route.scope == .fullPrepare,
              let support = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
              ).first else { return nil }
        var generation: UInt64 = 0
        guard eagle_rc_lease_snapshot_generation(&generation) else { return nil }
        return EagleLaraLaunchdConfigurationSnapshot(
            engine: prepareEngine, nativeGeneration: generation,
            begin: { eagle_rc_lease_begin_operation_if_generation($0) },
            end: { eagle_rc_lease_end_operation() },
            backup: EagleLaunchdConfigurationBackup(
                root: support.appendingPathComponent("EagleLaraLaunchdBackups", isDirectory: true),
                machine: machine, build: build
            )
        )
    }

    func installPrepareAttempt(_ attemptID: String?) {
        // Preserve queued lines in the persistent log, then invalidate the
        // old timer before the next attempt resets its visible history.
        flushPrepareDiagnostics()
        prepareAttemptID = attemptID
    }

    func flushPrepareDiagnostics() {
        // The worker has returned before this is called at completion, so
        // known native lines reach the logger before success/failure is shown.
        let pending = prepareDiagnostics.takePending()
        if !pending.lines.isEmpty || pending.progress != nil {
            consumePrepareDiagnostics(pending)
        }
    }
    

    func logmsg(_ message: String) {
        diagnostics.enqueue(message, retaining: self)
    }
    
    func kread64(address: UInt64) -> UInt64 {
        guard dsready else { return 0 }
        return prepareEngine.read64(address: address)
    }

    func currentProcessAddress() -> UInt64 {
        guard dsready else { return 0 }
        return prepareEngine.currentProcessAddress()
    }

    func currentTaskAddress() -> UInt64 {
        guard dsready else { return 0 }
        return prepareEngine.currentTaskAddress()
    }

    func currentKernelBase() -> UInt64 {
        guard dsready else { return 0 }
        return prepareEngine.currentKernelBase()
    }

    var kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? {
        guard dsready else { return nil }
        return prepareEngine.kernelCacheCapture
    }

    var usesEngineCompatibility: Bool {
        dsready && prepareEngine is any EaglePrepareCompatibilityAccess
    }

    /// The prepared engine's own SpringBoard Aura transport, when it has one.
    /// lara supplies this (it has no `RemoteCall`); DarkSword returns nil and
    /// keeps using the `RemoteCall` path. nil unless Prepare has completed.
    var preparedSpringBoardAuraAccess: (any EagleSpringBoardAuraAccess)? {
        guard dsready else { return nil }
        return prepareEngine as? any EagleSpringBoardAuraAccess
    }

    /// Verify backend-owned compatibility on a worker, retaining the selected
    /// engine and rejecting stale completion after an engine replacement.
    /// The shared reservation also excludes Clear/Fetch and another Prepare.
    func resolveEngineCompatibility(completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard dsready, !dsrunning, !vfsrunning, !sbxrunning, !fileopinprogress,
              let compatibility = prepareEngine as? any EaglePrepareCompatibilityAccess,
              let reservation = EagleKernelCacheOperation.tryBegin() else {
            completion(false)
            return
        }
        let generation = prepareEngineGeneration
        hasOffsets = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let verified = compatibility.verifyCompatibilityData()
            DispatchQueue.main.async { [weak self] in
                // Release before the continuation reserves VFS initialization.
                EagleKernelCacheOperation.finish(reservation)
                guard let self, self.dsready,
                      self.prepareEngineGeneration == generation else {
                    completion(false)
                    return
                }
                self.hasOffsets = verified
                if !verified {
                    EaglePrepareAttemptJournal.finish(
                        self.prepareAttemptID, succeeded: false,
                        detail: "selected engine compatibility data verification failed"
                    )
                }
                completion(verified)
            }
        }
    }

    var isASLRAvailable: Bool {
        dsready && prepareEngine.aslrControl != nil
    }

    func readASLRState() -> Bool? {
        guard dsready else { return nil }
        let engine = prepareEngine
        return engine.aslrControl?.readState()
    }

    func toggleASLR() -> Bool? {
        guard dsready else { return nil }
        let engine = prepareEngine
        return engine.aslrControl?.toggle()
    }
    
    func kwrite64(address: UInt64, value: UInt64) {
        guard dsready else { return }
        prepareEngine.write64(address: address, value: value)
    }
    
    func kread32(address: UInt64) -> UInt32 {
        guard dsready else { return 0 }
        return prepareEngine.read32(address: address)
    }
    
    func kwrite32(address: UInt64, value: UInt32) {
        guard dsready else { return }
        prepareEngine.write32(address: address, value: value)
    }
    
    func panic() {
        let base = kernbase
        guard dsready, !dsrunning, base != 0,
              prepareEngine.currentKernelBase() == base else { return }

        let generation = prepareEngineGeneration
        globallogger.log("panic requested")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.dsready, !self.dsrunning,
                  self.prepareEngineGeneration == generation,
                  self.kernbase == base,
                  self.prepareEngine.currentKernelBase() == base else {
                globallogger.log("panic cancelled: Prepare session changed")
                return
            }
            globallogger.log("attempting to write to read-only memory at kernel base")
            self.prepareEngine.write64(address: base, value: 0xDEADBEEF)
        }
    }
    
    func respring() {
        guard !showrespring, respringPresentationID == nil else { return }
        #if DISABLE_REMOTECALL
        let remoteWorkInProgress = false
        #else
        let remoteWorkInProgress = rcrunning
        #endif
        guard !dsrunning, !vfsrunning, !sbxrunning, !fileopinprogress, !remoteWorkInProgress else {
            EagleNotifications.shared.show(
                title: "Eagle",
                message: EagleLocalization.text(
                    en: "Wait for the current operation and return to Eagle.",
                    es: "Espera a que termine la operación y vuelve a Eagle."
                ),
                kind: .information
            )
            return
        }
        let presentationID = UUID()
        respringPresentationID = presentationID
        showrespring = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.respringPresentationID == presentationID else { return }
            self.clearRespringPresentation()
        }
    }

    func clearRespringPresentation() {
        respringPresentationID = nil
        showrespring = false
    }
    
    func vfsinit(completion: ((Bool) -> Void)? = nil) {
        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
            completion?(false)
            return
        }
        EaglePrepareSubsystemCoordinator().initializeVFS(
            engine: prepareEngine, host: self
        ) { [weak self] result in
            EagleKernelCacheOperation.finish(cacheReservation)
            if !result, let self, self.usesEngineCompatibility {
                EaglePrepareAttemptJournal.finish(
                    self.prepareAttemptID, succeeded: false,
                    detail: "selected engine VFS verification failed"
                )
            }
            completion?(result)
        }
    }

    func sbxescape(cacheReservation existingReservation: UUID? = nil,
                   completion: ((Bool) -> Void)? = nil) {
        let cacheReservation: UUID
        if let existingReservation {
            guard EagleKernelCacheOperation.owns(existingReservation) else {
                completion?(false)
                return
            }
            cacheReservation = existingReservation
        } else {
            guard let newReservation = EagleKernelCacheOperation.tryBegin() else {
                completion?(false)
                return
            }
            cacheReservation = newReservation
        }
        EaglePrepareSubsystemCoordinator().openSandbox(
            engine: prepareEngine, attemptID: prepareAttemptID,
            host: self
        ) { result in
            EagleKernelCacheOperation.finish(cacheReservation)
            completion?(result)
        }
    }

    func vfslistdir(path: String) -> [(name: String, isDir: Bool)]? {
        guard vfsready else {
            logmsg(" listdir: not ready (\(path))")
            return nil
        }
        let result = prepareEngine.listDirectory(path: path)
        guard case .listed(let entries) = result else {
            if case .failed(let code) = result {
                logmsg(" listdir failed (\(path)) r=\(code)")
            }
            return nil
        }
        logmsg(" listdir \(path) -> \(entries.count)")
        return entries.map { (name: $0.name, isDir: $0.isDirectory) }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }
    
    func vfsread(path: String, maxSize: Int = 512 * 1024) -> Data? {
        guard vfsready else { return nil }
        return prepareEngine.readFile(path: path, maxSize: maxSize)
    }
    
    func vfswrite(path: String, data: Data) -> Bool {
        guard vfsready else { return false }
        return prepareEngine.writeFile(path: path, data: data)
    }
    
    func vfssize(path: String) -> Int64 {
        guard vfsready else { return -1 }
        return prepareEngine.fileSize(path: path)
    }

    func vfsreadChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard vfsready, count > 0, count <= 1024 * 1024,
              offset >= 0, offset <= Int64.max - Int64(count),
              let data = prepareEngine.readFileChunk(path: path, count: count, offset: offset),
              !data.isEmpty, data.count <= count else { return nil }
        return data
    }
    
    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        print("(vfs) target \(source) -> \(target)")
        
        guard vfsready else {
            print("(vfs) not ready")
            return false
        }
        
        guard FileManager.default.fileExists(atPath: source) else {
            print("(vfs) source file not found: \(source)")
            return false
        }
        
        let r = prepareEngine.overwriteFile(target: target, source: source)
        
        print("(vfs) vfs_overwritefile returned: \(r)")
        
        if r == 0 {
            print("(vfs) file overwritten")
        } else {
            print("(vfs) failed to overwrite file")
        }
        
        return r == 0
    }
    
    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        guard vfsready else { return false }
        let tmp = NSTemporaryDirectory() + "vfs_src_\(arc4random()).bin"
        do { try data.write(to: URL(fileURLWithPath: tmp)) } catch { return false }
        let ok = vfsoverwritefromlocalpath(target: target, source: tmp)
        try? FileManager.default.removeItem(atPath: tmp)
        return ok
    }
    
    @discardableResult
    func overwriteFile(target: String, source: String, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        guard FileManager.default.fileExists(atPath: source) else {
            return (false, "source file not found: \(source)")
        }
        
        let result: (ok: Bool, message: String)
        if sbxready {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: source))
                result = sandboxFileAccess.overwrite(path: target, data: data)
            } catch {
                result = (false, "sbx read source failed: \(error.localizedDescription)")
            }
        } else {
            result = (false, "sbx not ready")
        }
        
        if result.ok {
            return result
        }

        // A known unsafe local target must not be retried by a VFS route
        // that could follow the same link or special file.
        if EagleSandboxFileWriter.isUnsafeTargetFailure(result) { return result }

        guard fallback_vfs else {
            return result
        }

        // When sandbox access was unavailable, it never inspected this path.
        // Do not send a visible link or special file to the VFS fallback.
        guard !EagleSandboxFileWriter.knownUnsafeTarget(path: target) else {
            return (false, "unsafe target: not a single regular file")
        }
        
        guard vfsready else {
            return (false, result.message + " | vfs not ready")
        }
        
        let ok = vfsoverwritefromlocalpath(target: target, source: source)
        return ok ? (true, "ok (vfs overwrite)") : (false, result.message + " | vfs overwrite failed")
    }
    
    @discardableResult
    func overwriteFile(target: String, data: Data, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        let result = sbxready ? sandboxFileAccess.overwrite(path: target, data: data) : (false, "sbx not ready")
        if result.0 {
            return result
        }

        if EagleSandboxFileWriter.isUnsafeTargetFailure(result) { return result }

        guard fallback_vfs else {
            return result
        }

        guard !EagleSandboxFileWriter.knownUnsafeTarget(path: target) else {
            return (false, "unsafe target: not a single regular file")
        }
        
        guard vfsready else {
            return (false, result.1 + ", vfs not ready")
        }
        
        let ok = vfsoverwritewithdata(target: target, data: data)
        return ok ? (true, "vfs overwrite ok") : (false, result.1 + ", vfs overwrite failed")
    }
    
    func vfszeropage(at path: String, dumb: Bool) -> Bool {
        guard vfsready else {
            self.logmsg("(vfs) zero failed (vfs not ready)")
            return false
        }

        if dumb {
            let ok = prepareEngine.zeroFile(path: path, entireFile: true) == 0

            if !ok {
                self.logmsg("(vfs) zerofile failed")
                return false
            }
            
            self.logmsg("(vfs) zeroed \(path)")
            return true
        } else {
            let result = prepareEngine.zeroFile(path: path, entireFile: false)

            if result != 0 {
                self.logmsg("(vfs) zeropage failed")
                return false
            }
    
            self.logmsg("(vfs) zeroed first page of \(path)")
            return true
        }
    }
    
    func sbxgettoken(pid: Int32) -> UInt64? {
        sandboxTokens.tokenAddress(pid: pid)
    }

    func sbxgettokenstring(pid: Int32) -> String? {
        sandboxTokens.copyToken(pid: pid)
    }

    func sbxissuetoken(extClass: String, path: String) -> String? {
        sandboxTokens.issueToken(extensionClass: extClass, path: path)
    }
    
    func sbxelevate() {
        let tokens = sandboxTokens
        DispatchQueue.main.async {
            tokens.elevate()
        }
    }
    
    func isapfs(_ path: String) -> Bool {
        apfsOwnership.isAPFS(path: path)
    }

    func PPHelper() -> Bool {
        EaglePocketPosterHelper.installHashes(
            isPhone: UIDevice.current.userInterfaceIdiom == .phone,
            log: logmsg
        )
    }
    
    func setplistvalue(path: String, key: (key: String, value: Any?), force: Bool = false) -> (ok: Bool, message: String) {
        EaglePropertyListService.set(path: path, key: key, force: force) { target, data in
            self.overwriteFile(target: target, data: data)
        }
    }

    func getplistvalue(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        EaglePropertyListService.get(path: path, key: key)
    }

    @discardableResult
    func apfsown(path: String, uid: UInt32, gid: UInt32) -> Bool {
        if !isapfs(path) {
            print("\(path) is apfs!")
        }
        
        if !apfsOwnership.changeOwner(path: path, uid: uid, gid: gid) {
            print("failed to chown \(path)")
            return false
        }
        
        print("changed owner of \(path) to \(uid):\(gid)!")
        return true
    }
    
    #if !DISABLE_REMOTECALL
    /// A file-capable Prepare engine is not evidence for the legacy
    /// SpringBoard transport. Lara does not supply that transport.
    var hasPreparedRemoteCallBackend: Bool {
        dsready && prepareEngine.identifier == EagleLegacyDarkSwordRoute.engineID
    }

    private func requirePreparedRemoteCallBackend() -> Bool {
        guard hasPreparedRemoteCallBackend else {
            if dsready {
                rcLastError = "The selected Prepare engine does not provide SpringBoard remote calls."
            }
            return false
        }
        return true
    }

    func rcinit(process: String, migbypass: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard requirePreparedRemoteCallBackend() else {
            completion?(false)
            return
        }
        EagleRemoteCallSetupCoordinator().start(
            process: process, migbypass: migbypass,
            store: remoteSessions, host: self,
            isAppActive: { UIApplication.shared.applicationState == .active },
            completion: completion
        )
    }

    /// Builds a brand-new RemoteCall session without ever overlapping teardown
    /// and initialization. Aura Studio uses this before every individual
    /// SpringBoard module so a stale exception port cannot leak into the next
    /// mutation. A timeout invalidates the generation; late work is discarded
    /// and never starts another session.
    func prepareFreshRemoteCall(
        process: String,
        migbypass: Bool = false,
        timeout: TimeInterval = 12,
        completion: @escaping (RemoteCall?, String?) -> Void
    ) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.prepareFreshRemoteCall(
                    process: process,
                    migbypass: migbypass,
                    timeout: timeout,
                    completion: completion
                )
            }
            return
        }
        guard requirePreparedRemoteCallBackend() else {
            completion(nil, rcLastError ?? "Eagle access is not ready")
            return
        }
        EagleRemoteCallFreshSessionCoordinator().start(
            process: process, migbypass: migbypass, timeout: timeout,
            admission: remoteCallAdmission, store: remoteSessions, host: self,
            isAppActive: UIApplication.shared.applicationState == .active,
            completion: completion
        )
    }

    /// Prevents any retry after an unverified native mutation. The live object
    /// is deliberately retained and not destroyed here because it may still be
    /// unwinding a timed-out remote call. Closing and reopening Eagle is the
    /// only reset, which keeps a late callback from starting another mutation.
    func quarantineRemoteCall(reason: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.quarantineRemoteCall(reason: reason)
            }
            return
        }
        EagleRemoteCallSafetyCoordinator().quarantine(reason: reason, store: remoteSessions, host: self)
    }

    @MainActor
    func retainFailedDetachedRemoteCall(_ session: RemoteCall, reason: String) {
        precondition(Thread.isMainThread)
        if remoteSessions.session === session {
            _ = remoteSessions.detachSession()
        }
        remoteSessions.retainQuarantinedSession(session)
        quarantineRemoteCall(reason: reason)
    }

    func publishRemoteCallSafetyLock(reason: String) {
        remoteSafety.lock(reason: reason)
    }

    func beginExclusiveRemoteCall(label: String, expectedSession: RemoteCall) -> Bool {
        guard requirePreparedRemoteCallBackend() else { return false }
        return EagleRemoteCallExclusiveCoordinator().begin(
            label: label, expectedSession: expectedSession,
            admission: remoteCallAdmission, store: remoteSessions, host: self,
            isAppActive: UIApplication.shared.applicationState == .active
        )
    }

    func endExclusiveRemoteCall(label: String) {
        EagleRemoteCallExclusiveCoordinator().end(label: label, store: remoteSessions, host: self)
    }

    func rcinitDaemon(serviceName: String, framework: String? = nil, process: String, migbypass: Bool = false, completion: ((RemoteCall?) -> Void)? = nil) {
        guard requirePreparedRemoteCallBackend() else {
            completion?(nil)
            return
        }
        let request = EagleRemoteCallDaemonRequest(
            serviceName: serviceName,
            framework: framework,
            process: process,
            migbypass: migbypass,
            completion: completion
        )

        EagleRemoteCallDaemonCoordinator().submit(request, store: remoteSessions, host: self)
    }
    
    func rcdestroy(completion: (() -> Void)? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rcdestroy(completion: completion) }
            return
        }
        EagleRemoteCallTeardownCoordinator().destroy(
            admission: remoteCallAdmission,
            store: remoteSessions,
            host: self,
            completion: completion
        )
    }

    func stashKRWToLaunchd(completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { completion?(false); return }
                self.stashKRWToLaunchd(completion: completion)
            }
            return
        }
        guard requirePreparedRemoteCallBackend(), !dsrunning, remoteCallAdmission.allowsPersistenceTransfer,
              !remoteSessions.daemonRunning,
              UIApplication.shared.applicationState == .active else {
            completion?(false)
            return
        }

        let generation = remoteSessions.advanceGeneration()
        rcrunning = true
        rcLastError = nil
        logmsg("(persist) manually transferring KRW primitives to launchd...")
        let factory = remoteFactory

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let success = factory.transferKRWToLaunchd()

            DispatchQueue.main.async { [weak self] in
                guard let self else { completion?(false); return }
                guard self.remoteSessions.isCurrent(generation: generation),
                      !self.rcSafetyLocked else {
                    self.logmsg("(persist) ignored stale manual KRW transfer result")
                    completion?(false)
                    return
                }
                self.rcrunning = false
                if success {
                    self.rcLastError = nil
                    self.logmsg("(persist) manual KRW transfer to launchd succeeded")
                } else {
                    let error = self.remoteFactory.lastError()
                    self.rcLastError = error
                    if let error, !error.isEmpty {
                        self.logmsg("(persist) manual KRW transfer to launchd failed: \(error)")
                    } else {
                        self.logmsg("(persist) manual KRW transfer to launchd failed")
                    }
                }
                completion?(success)
            }
        }
    }
    
    //  params:
    //  - name: function to call
    //  - args: up to 8 args in registers (x0-x7) and extra args passed to stack pointer
    //  - timeout: timeout in ms
    //  ret: return value from rc
    func rccall(name: String, args: [UInt64] = [], timeout: Int32 = 100) -> UInt64 {
        guard hasPreparedRemoteCallBackend, rcready, !rcrunning, !rcSafetyLocked,
              let session = sbProc,
              remoteCallSessionIssue(session, process: "SpringBoard") == nil else {
            return 0
        }
        let label = "rccall \(UUID().uuidString)"
        guard beginExclusiveRemoteCall(label: label, expectedSession: session) else {
            return 0
        }
        defer { endExclusiveRemoteCall(label: label) }
        guard let result = remoteFactory.call(
            session: session,
            name: name,
            args: args,
            timeout: timeout
        ) else {
            rcLastError = "RemoteCall symbol not found: \(name)"
            logmsg("(rc) symbol not found: \(name)")
            return 0
        }
        if !session.isHealthy || session.lastCallTimedOut {
            let detail = session.lastError?.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = detail.flatMap { $0.isEmpty ? nil : $0 } ??
                "RemoteCall session became unhealthy after \(name)"
            quarantineRemoteCall(reason: reason)
        }
        return result
    }
    #endif
}

#if !DISABLE_REMOTECALL
extension EagleAccessManager: EagleRemoteCallDaemonHost, EagleRemoteCallTeardownHost, EagleRemoteCallSetupHost, EagleRemoteCallFreshSessionHost, EagleRemoteCallExclusiveHost, EagleRemoteCallSafetyHost, EagleRemoteCallBackgroundHost {}
#endif

extension EagleAccessManager: EaglePrepareStartHost {}
