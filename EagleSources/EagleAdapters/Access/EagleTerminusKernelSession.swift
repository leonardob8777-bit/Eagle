import Foundation

/// A KRW session is deliberately separate from EaglePrepareEngine. Terminus
/// has no Eagle VFS, sandbox, proc/task, or SpringBoard implementation yet.
nonisolated struct EagleTerminusKernelSessionInfo: Sendable, Equatable {
    let kernelBase: UInt64
    let kernelSlide: UInt64
    let capabilities: UInt64
    let readableBase: UInt64
    let readableSize: UInt64
    let sourceGuardSize: Int
    /// Read/write/restore was checked against Terminus's reversible scratch.
    /// Capability bits alone never establish Eagle Prepare readiness.
    let mappedIOVerified: Bool
}

nonisolated enum EagleTerminusKernelSessionError: Error, Sendable, Equatable {
    case unsupportedProfile
    case busy
    case checkpointUnavailable
    case notRunning
    case notReady
    case missingCapability(UInt64)
    case invalidLength
    case native(status: Int, detail: String)
    case quarantined(String)
}

/// Owns Terminus's process-wide KRW state. All public calls serialize under
/// `lock`; each memory operation also holds Eagle's native operation lease.
/// Start publishes one session atomically with its exclusive Prepare lease,
/// and stop reserves that same lease before touching the KRW transport.
/// An uncertain teardown retains the native reservation and its checkpoint.
nonisolated final class EagleTerminusKernelSession: EaglePrepareNativeLeaseHandoff,
    @unchecked Sendable {
    static let shared = EagleTerminusKernelSession()

    private enum State {
        case idle
        case pending(EagleTerminusKernelSessionInfo, attemptID: String, token: UInt64)
        case active(EagleTerminusKernelSessionInfo, attemptID: String)
        case quarantined(String)
    }

    private struct NativeInitialization {
        let info: EagleTerminusKernelSessionInfo?
        let failure: EagleTerminusKernelSessionError?
        let scratchRestoreUncertain: Bool
    }

    private static let mappedRead: UInt64 = 1 << 5
    private static let mappedWrite: UInt64 = 1 << 6
    private let lock = NSLock()
    // Stable address used only as a native lease identity. The singleton owns
    // it for the lifetime of this process, including quarantine.
    private let identity = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
    private var state: State = .idle
    private var quarantinedCacheReservation: UUID?

    private init() {}

    func start() -> Result<EagleTerminusKernelSessionInfo, EagleTerminusKernelSessionError> {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .active, .pending: return .failure(.busy)
        case .quarantined(let reason): return .failure(.quarantined(reason))
        case .idle: break
        }

        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        guard let profile = EagleTerminusProfile.resolve(for: context) else {
            return .failure(.unsupportedProfile)
        }
        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
            return .failure(.busy)
        }
        if EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot() {
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(.quarantined("Terminus cleanup was not confirmed on this boot"))
        }
        guard let attemptID = EagleTerminusAttemptJournal.begin(profile: profile) else {
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(.checkpointUnavailable)
        }
        let token = eagle_rc_lease_try_prepare(nil)
        guard token != 0 else {
            EagleTerminusAttemptJournal.finish(attemptID, outcome: "native-busy", detail: nil)
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(.busy)
        }
        guard eagle_rc_lease_old_closed(token), eagle_rc_lease_bind_worker(token) else {
            eagle_rc_lease_abort_prepare(token)
            EagleTerminusAttemptJournal.finish(attemptID, outcome: "native-busy", detail: nil)
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(.busy)
        }

        let initialization = initializeNative()
        if let initializationError = initialization.failure {
            let cleanup = krw_deinit()
            let detail = krw_last_error()
            eagle_rc_lease_unbind_worker(token)
            if initialization.scratchRestoreUncertain {
                eagle_rc_lease_abort_prepare(token)
                return quarantine(
                    "Terminus mapped I/O proof failed: \(initializationError); " +
                    "cleanup \(cleanup): \(detail)",
                    reservation: cacheReservation
                )
            }
            guard cleanup == 0, eagle_rc_lease_finish_prepare(token) else {
                eagle_rc_lease_abort_prepare(token)
                return quarantine("Terminus init cleanup failed (\(cleanup)): \(detail)",
                                  reservation: cacheReservation)
            }
            EagleTerminusAttemptJournal.finish(attemptID, outcome: "init-failed-and-closed",
                                               detail: String(describing: initializationError))
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(initializationError)
        }

        guard let info = initialization.info else {
            eagle_rc_lease_unbind_worker(token)
            eagle_rc_lease_abort_prepare(token)
            return quarantine("Terminus initialization returned no verified state",
                              reservation: cacheReservation)
        }
        eagle_rc_lease_unbind_worker(token)
        guard eagle_rc_lease_finish_prepare_with_session(token, identity) else {
            // The failed owned finish poisons the native gate. Keep the cache
            // reservation and journal unfinished even if KRW cleanup succeeds.
            let cleanup = krw_deinit()
            let detail = krw_last_error()
            eagle_rc_lease_abort_prepare(token)
            return quarantine("Terminus session publication failed; cleanup \(cleanup): \(detail)",
                              reservation: cacheReservation)
        }
        state = .active(info, attemptID: attemptID)
        EagleKernelCacheOperation.finish(cacheReservation)
        return .success(info)
    }

    /// Entry for a future full Prepare engine. Eagle's coordinator already
    /// owns the cache reservation and exclusive native token; taking either
    /// again would deadlock or reject the attempt. The worker identity check
    /// prevents standalone callers from entering KRW without that ownership.
    func beginUnderPrepareLease(
        _ token: UInt64
    ) -> Result<EagleTerminusKernelSessionInfo, EagleTerminusKernelSessionError> {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .active, .pending: return .failure(.busy)
        case .quarantined(let reason): return .failure(.quarantined(reason))
        case .idle: break
        }
        guard eagle_rc_lease_worker_owns_prepare(token) else { return .failure(.busy) }
        let context = EagleAccessContext(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            machine: devicemachine(), systemBuild: eagleSystemBuild()
        )
        guard let profile = EagleTerminusProfile.resolve(for: context) else {
            return .failure(.unsupportedProfile)
        }
        guard !EagleTerminusAttemptJournal.hasUnfinishedCurrentBoot() else {
            return .failure(.quarantined("Terminus cleanup was not confirmed on this boot"))
        }
        guard let attemptID = EagleTerminusAttemptJournal.begin(profile: profile) else {
            return .failure(.checkpointUnavailable)
        }
        let initialization = initializeNative()
        if let error = initialization.failure {
            let cleanup = krw_deinit()
            let cleanupDetail = krw_last_error()
            if initialization.scratchRestoreUncertain || cleanup != 0 {
                let reason = "Terminus Prepare KRW failed: \(error); " +
                    "cleanup \(cleanup): \(cleanupDetail)"
                state = .quarantined(reason)
                eagle_rc_lease_quarantine()
                return .failure(.quarantined(reason))
            }
            EagleTerminusAttemptJournal.finish(
                attemptID, outcome: "init-failed-and-closed",
                detail: String(describing: error)
            )
            return .failure(error)
        }
        guard let info = initialization.info else {
            state = .quarantined("Terminus Prepare KRW returned no verified state")
            eagle_rc_lease_quarantine()
            return .failure(.quarantined("Terminus Prepare KRW returned no verified state"))
        }
        state = .pending(info, attemptID: attemptID, token: token)
        return .success(info)
    }

    /// `EaglePrepareNativeLeaseHandoff` entry. A future engine can forward
    /// directly; the registry must still withhold that engine until VFS,
    /// sandbox and any feature-specific transports are implemented.
    func enterNative(underPrepareLease token: UInt64) -> Int32 {
        switch beginUnderPrepareLease(token) {
        case .success: return 0
        case .failure: return -1
        }
    }

    /// Called once after the native worker unbinds. Publishing and releasing
    /// the Prepare gate happen atomically inside the native lease registry.
    func finishNativePrepareLease(
        _ token: UInt64, publishVerifiedPrimitive: Bool
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .idle:
            // Entry failed and cleaned up without producing a session.
            let closed = eagle_rc_lease_finish_prepare(token)
            return closed && !publishVerifiedPrimitive
        case .pending(let info, let attemptID, let pendingToken):
            guard pendingToken == token else {
                state = .quarantined("Terminus Prepare lease token changed")
                eagle_rc_lease_quarantine()
                return false
            }
            if publishVerifiedPrimitive && info.mappedIOVerified && krw_is_ready() {
                guard eagle_rc_lease_finish_prepare_with_session(token, identity) else {
                    let cleanup = krw_deinit()
                    state = .quarantined("Terminus Prepare session handoff failed; cleanup \(cleanup)")
                    eagle_rc_lease_abort_prepare(token)
                    return false
                }
                state = .active(info, attemptID: attemptID)
                return true
            }
            let cleanup = krw_deinit()
            if cleanup != 0 {
                let reason = "Terminus Prepare cleanup failed (\(cleanup)): \(krw_last_error())"
                state = .quarantined(reason)
                eagle_rc_lease_abort_prepare(token)
                return false
            }
            guard eagle_rc_lease_finish_prepare(token) else {
                state = .quarantined("Terminus Prepare lease could not finish after cleanup")
                return false
            }
            state = .idle
            EagleTerminusAttemptJournal.finish(
                attemptID, outcome: "not-published-and-closed", detail: nil
            )
            return !publishVerifiedPrimitive
        case .active:
            state = .quarantined("Terminus Prepare completed while another session was active")
            eagle_rc_lease_quarantine()
            return false
        case .quarantined:
            eagle_rc_lease_abort_prepare(token)
            return false
        }
    }

    func stop() -> Result<Void, EagleTerminusKernelSessionError> {
        lock.lock()
        defer { lock.unlock() }
        let attemptID: String
        switch state {
        case .idle: return .failure(.notRunning)
        case .pending: return .failure(.busy)
        case .quarantined(let reason): return .failure(.quarantined(reason))
        case .active(_, let id): attemptID = id
        }
        guard let cacheReservation = EagleKernelCacheOperation.tryBegin() else {
            return .failure(.busy)
        }
        let token = eagle_rc_lease_try_prepare(identity)
        guard token != 0 else {
            EagleKernelCacheOperation.finish(cacheReservation)
            return .failure(.busy)
        }
        let cleanup = krw_deinit()
        if cleanup != 0 {
            let detail = krw_last_error()
            eagle_rc_lease_finish_session(identity, false)
            eagle_rc_lease_abort_prepare(token)
            return quarantine("Terminus cleanup failed (\(cleanup)): \(detail)",
                              reservation: cacheReservation)
        }
        eagle_rc_lease_finish_session(identity, true)
        guard eagle_rc_lease_old_closed(token), eagle_rc_lease_bind_worker(token) else {
            eagle_rc_lease_abort_prepare(token)
            return quarantine("Terminus native session could not close its exclusive lease",
                              reservation: cacheReservation)
        }
        eagle_rc_lease_unbind_worker(token)
        guard eagle_rc_lease_finish_prepare(token) else {
            return quarantine("Terminus native session lease could not finish",
                              reservation: cacheReservation)
        }
        state = .idle
        EagleTerminusAttemptJournal.finish(attemptID, outcome: "session-closed", detail: nil)
        EagleKernelCacheOperation.finish(cacheReservation)
        return .success(())
    }

    func currentInfo() -> Result<EagleTerminusKernelSessionInfo, EagleTerminusKernelSessionError> {
        withOperation(requires: 0) { info in .success(info) }
    }

    func read(address: UInt64, size: Int) -> Result<Data, EagleTerminusKernelSessionError> {
        guard size > 0 else { return .failure(.invalidLength) }
        return withOperation(requires: Self.mappedRead) { _ in
            var bytes = [UInt8](repeating: 0, count: size)
            let status = bytes.withUnsafeMutableBytes { buffer in
                krw_kreadbuf(address, buffer.baseAddress!, size)
            }
            guard status == 0 else {
                return .failure(.native(status: Int(status), detail: krw_last_error()))
            }
            return .success(Data(bytes))
        }
    }

    func write(address: UInt64, data: Data) -> Result<Void, EagleTerminusKernelSessionError> {
        guard !data.isEmpty else { return .failure(.invalidLength) }
        return withOperation(requires: Self.mappedWrite) { _ in
            let status = data.withUnsafeBytes { buffer in
                krw_kwritebuf(address, buffer.baseAddress!, buffer.count)
            }
            guard status == 0 else {
                return .failure(.native(status: Int(status), detail: krw_last_error()))
            }
            return .success(())
        }
    }

    func read64(address: UInt64) -> Result<UInt64, EagleTerminusKernelSessionError> {
        read(address: address, size: MemoryLayout<UInt64>.size).map { data in
            var value: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &value) { data.copyBytes(to: $0) }
            return UInt64(littleEndian: value)
        }
    }

    func read32(address: UInt64) -> Result<UInt32, EagleTerminusKernelSessionError> {
        read(address: address, size: MemoryLayout<UInt32>.size).map { data in
            var value: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &value) { data.copyBytes(to: $0) }
            return UInt32(littleEndian: value)
        }
    }

    /// The caller must keep live kernel owners quiescent on profiles whose
    /// exact write transport passes through a transient zero value.
    func write64(address: UInt64, value: UInt64) -> Result<Void, EagleTerminusKernelSessionError> {
        var copy = value.littleEndian
        return withUnsafeBytes(of: &copy) { write(address: address, data: Data($0)) }
    }

    func write32(address: UInt64, value: UInt32) -> Result<Void, EagleTerminusKernelSessionError> {
        var copy = value.littleEndian
        return withUnsafeBytes(of: &copy) { write(address: address, data: Data($0)) }
    }

    private func withOperation<T>(
        requires capability: UInt64,
        _ body: (EagleTerminusKernelSessionInfo) -> Result<T, EagleTerminusKernelSessionError>
    ) -> Result<T, EagleTerminusKernelSessionError> {
        lock.lock()
        defer { lock.unlock() }
        let info: EagleTerminusKernelSessionInfo
        switch state {
        case .idle: return .failure(.notRunning)
        case .pending: return .failure(.busy)
        case .quarantined(let reason): return .failure(.quarantined(reason))
        case .active(let activeInfo, _): info = activeInfo
        }
        guard eagle_rc_lease_begin_operation() else { return .failure(.busy) }
        defer { eagle_rc_lease_end_operation() }
        guard krw_is_ready() else { return .failure(.notReady) }
        guard info.capabilities & capability == capability else {
            return .failure(.missingCapability(capability))
        }
        return body(info)
    }

    private func quarantine<T>(
        _ reason: String, reservation: UUID
    ) -> Result<T, EagleTerminusKernelSessionError> {
        state = .quarantined(reason)
        quarantinedCacheReservation = reservation
        return .failure(.quarantined(reason))
    }

    /// Caller holds `lock` and an exclusive native Prepare worker lease.
    /// Cleanup remains the caller's job on every failure path.
    private func initializeNative() -> NativeInitialization {
        var status = krw_init(nil)
        if status == 1 { status = krw_init(nil) }
        guard status == 0 else {
            return NativeInitialization(
                info: nil,
                failure: .native(status: Int(status), detail: krw_last_error()),
                scratchRestoreUncertain: false
            )
        }
        guard krw_is_ready() else {
            return NativeInitialization(info: nil, failure: .notReady,
                                        scratchRestoreUncertain: false)
        }
        let nativeInfo = krw_info()
        let mappedIO: UInt64 = Self.mappedRead | Self.mappedWrite
        var verified = false
        if nativeInfo.capabilities & mappedIO == mappedIO {
            guard nativeInfo.kernelBase != 0 else {
                return NativeInitialization(info: nil, failure: .notReady,
                                            scratchRestoreUncertain: false)
            }
            let proof = krw_run_probe()
            guard proof == 0 else {
                return NativeInitialization(
                    info: nil,
                    failure: .native(status: Int(proof), detail: krw_last_error()),
                    scratchRestoreUncertain: true
                )
            }
            verified = true
        }
        let info = EagleTerminusKernelSessionInfo(
            kernelBase: nativeInfo.kernelBase, kernelSlide: nativeInfo.kernelSlide,
            capabilities: nativeInfo.capabilities,
            readableBase: nativeInfo.readableBase,
            readableSize: nativeInfo.readableSize,
            sourceGuardSize: Int(nativeInfo.sourceGuardSize),
            mappedIOVerified: verified
        )
        return NativeInitialization(info: info, failure: nil,
                                    scratchRestoreUncertain: false)
    }
}
