import Darwin
import Foundation

/// The C callbacks cannot capture a Swift closure. Keep the current listener
/// behind a lock and call it outside the lock so native bursts cannot block
/// registration or re-enter the lock through app logging.
private nonisolated final class EagleDarkSwordCallbackSink: @unchecked Sendable {
    static let shared = EagleDarkSwordCallbackSink()
    private let lock = NSLock()
    private var logHandler: ((String) -> Void)?
    private var progressHandler: ((Double) -> Void)?
    private var vfsLogHandler: ((String) -> Void)?
    private var vfsProgressHandler: ((Double) -> Void)?
    private var sandboxLogHandler: ((String) -> Void)?

    func configure(log: @escaping (String) -> Void, progress: @escaping (Double) -> Void) {
        lock.lock()
        logHandler = log
        progressHandler = progress
        lock.unlock()
    }

    func emitLog(_ message: String) {
        lock.lock()
        let handler = logHandler
        lock.unlock()
        handler?(message)
    }

    func emitProgress(_ value: Double) {
        lock.lock()
        let handler = progressHandler
        lock.unlock()
        handler?(value)
    }

    func configureVFS(log: @escaping (String) -> Void, progress: @escaping (Double) -> Void) {
        lock.lock()
        vfsLogHandler = log
        vfsProgressHandler = progress
        lock.unlock()
    }

    func configureSandbox(log: @escaping (String) -> Void) {
        lock.lock()
        sandboxLogHandler = log
        lock.unlock()
    }

    func emitVFSLog(_ message: String) {
        lock.lock()
        let handler = vfsLogHandler
        lock.unlock()
        handler?(message)
    }

    func emitVFSProgress(_ value: Double) {
        lock.lock()
        let handler = vfsProgressHandler
        lock.unlock()
        handler?(value)
    }

    func emitSandboxLog(_ message: String) {
        lock.lock()
        let handler = sandboxLogHandler
        lock.unlock()
        handler?(message)
    }
}

/// Serializes the legacy C status cache with its verified native operation.
private nonisolated final class EagleDarkSwordASLRState: @unchecked Sendable {
    static let shared = EagleDarkSwordASLRState()
    private let lock = NSLock()

    func read() -> Bool? {
        // Keep Prepare from replacing the global KRW transport while ASLR
        // resolves launchd and reads its flag. The native gate is nonblocking.
        guard eagle_rc_lease_begin_operation() else { return nil }
        defer { eagle_rc_lease_end_operation() }
        lock.lock()
        defer { lock.unlock() }
        return getaslrstate() ? aslrstate : nil
    }

    func toggle() -> Bool? {
        guard eagle_rc_lease_begin_operation() else { return nil }
        defer { eagle_rc_lease_end_operation() }
        lock.lock()
        defer { lock.unlock() }
        return toggleaslr() == 0 ? aslrstate : nil
    }
}

private nonisolated struct EagleDarkSwordASLRControl: EagleASLRControl {
    func readState() -> Bool? { EagleDarkSwordASLRState.shared.read() }
    func toggle() -> Bool? { EagleDarkSwordASLRState.shared.toggle() }
}

private nonisolated struct EagleDarkSwordKernelCacheCapture: EagleKernelCacheCaptureAccess {
    func captureKernelCache(validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult {
        guard ds_is_ready(),
              ds_get_our_proc() != 0,
              ds_get_our_task() != 0,
              off_proc_p_fd != 0,
              off_filedesc_fd_ofiles != 0,
              off_fileproc_fp_glob != 0,
              off_fileglob_fg_data != 0,
              off_vnode_v_data != 0,
              off_namecache_nc_vp != 0,
              off_namecache_nc_child_tqe_next != 0 else {
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) exploit, self proc/task, or offsets not ready")
            return .failed
        }

        guard let kcpath = syskcpath(record: EaglePrepareDiagnosticBridge.shared.log) else {
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to get kernelcache path")
            return .failed
        }

        guard let outpath = eagleKernelCachePath() else {
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to get output path")
            return .failed
        }

        switch EagleKernelCachePublication.capturePreflightStatus(at: outpath) {
        case .permitted:
            break
        case .blockedBackup:
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) previous kernelcache backup requires recovery")
            return .recoveryRequired
        case .blockedPath:
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) active kernelcache path blocks capture")
            return .failed
        }

        // Leave the redirected source scope before offset resolution.
        // The native unredirect has no readback guarantee; its return value
        // alone is not proof that the vnode was restored.
        let capture: (EagleKernelCachePublication.PublicationResult,
                      EagleKernelCachePublication.CaptureParkingReceipt)? = {
            let fakeread = "/private/preboot/Cryptexes/OS/System/Library/CoreServices/RestoreVersion.plist"

            var ogvn: UInt64 = 0
            var ogvd: UInt64 = 0

            let redirect = kcpath.withCString { kcCString in
                vn_fileredirect(fakeread, kcCString, &ogvn, &ogvd)
            }
            if !redirect {
                EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to redirect vnode")
                return nil
            }
            defer { vn_fileunredirect(ogvn, ogvd) }

            let src = open(fakeread, O_RDONLY)
            if src < 0 {
                EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to open redirected source")
                return nil
            }
            defer { close(src) }

            // Keep the previous active cache in place until the redirected copy is
            // complete, synced and recognized as IMG4. Oversize or I/O failure must
            // not park it merely because a capture was attempted.
            var parking: EagleKernelCachePublication.CaptureParkingReceipt = .noPrevious
            let publication = EagleKernelCachePublication.publishWithReceipt(
                to: outpath,
                beforePublish: {
                    guard let receipt = EagleKernelCachePublication.parkExistingForCapture(at: outpath) else {
                        EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) could not park the previous kernelcache")
                        return false
                    }
                    parking = receipt
                    switch receipt {
                    case .noPrevious, .parked: return true
                    case .uncertainParked, .uncertainUnparked: return false
                    }
                }
            ) { dst -> Int? in
                switch EagleKernelCachePublication.copyCapture(from: src, to: dst) {
                case .complete(let bytes):
                    return bytes
                case .sourceReadFailed:
                    EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to read kernelcache")
                case .destinationWriteFailed:
                    EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) failed to write kernelcache")
                case .exceededLimit:
                    EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) kernelcache exceeds the 1 GiB capture limit")
                }
                return nil
            }
            return (publication, parking)
        }()
        guard let (publication, parking) = capture else {
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) kernelcache capture was not published")
            return .failed
        }
        switch EagleKernelCachePublication.finishCapture(
            publication, at: outpath, parking: parking,
            validatePublished: validatePublished
        ) {
        case .validated:
            break
        case .validatedWithBackup:
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) offsets resolved; previous backup cleanup failed")
        case .notPublished:
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) kernelcache capture was not published")
            return .failed
        case .recoveryRequired:
            EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) offset resolution or cache ownership failed; cache state requires recovery")
            return .recoveryRequired
        }

        EaglePrepareDiagnosticBridge.shared.log("(fetchkcache) kernelcache fetched and offsets resolved")
        return .loaded
    }
}

/// Preserves the existing DarkSword native entry and readiness checks while
/// moving the engine-specific decision out of the app's legacy manager.
nonisolated struct EagleDarkSwordPrepareEngine: EaglePrepareEngine {
    let identifier = EagleLegacyDarkSwordRoute.engineID
    let sandboxTokens: any EagleSandboxTokenAccess = EagleDarkSwordSandboxTokens()
    let apfsOwnership: any EagleAPFSOwnershipAccess = EagleDarkSwordAPFSOwnership()
    let filePermissions: (any EagleFilePermissionsAccess)? = EagleDarkSwordFilePermissions()
    let aslrControl: (any EagleASLRControl)? = EagleDarkSwordASLRControl()
    let kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? = EagleDarkSwordKernelCacheCapture()

    func configureCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    ) {
        EagleDarkSwordCallbackSink.shared.configure(log: log, progress: progress)
        ds_set_log_callback { messageCStr in
            guard let messageCStr else { return }
            let message = String(cString: messageCStr)
            EagleDarkSwordCallbackSink.shared.emitLog("(ds) \(message)")
        }
        ds_set_progress_callback { value in
            EagleDarkSwordCallbackSink.shared.emitProgress(value)
        }
    }

    func configureVFSCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    ) {
        EagleDarkSwordCallbackSink.shared.configureVFS(log: log, progress: progress)
        EagleVFSOperationGate.withLock {
            vfs_setlogcallback { messageCStr in
                guard let messageCStr else { return }
                EagleDarkSwordCallbackSink.shared.emitVFSLog(String(cString: messageCStr))
            }
            vfs_setprogresscallback { value in
                EagleDarkSwordCallbackSink.shared.emitVFSProgress(value)
            }
        }
    }

    func configureSandboxCallback(log: @escaping (String) -> Void) {
        EagleDarkSwordCallbackSink.shared.configureSandbox(log: log)
        sbx_setlogcallback { messageCStr in
            guard let messageCStr else { return }
            EagleDarkSwordCallbackSink.shared.emitSandboxLog(String(cString: messageCStr))
        }
    }

    func enterNative() -> Int32 {
        ds_run()
    }

    func verifyNativeEntry(returnCode: Int32) -> EaglePrepareNativeResult {
        guard returnCode == 0,
              ds_is_ready(),
              ds_get_our_proc() != 0,
              ds_get_our_task() != 0,
              ds_get_kernel_base() != 0 else {
            return .failed
        }
        return EaglePrepareNativeResult(
            primitiveVerified: true,
            kernelBase: ds_get_kernel_base(),
            kernelSlide: ds_get_kernel_slide()
        )
    }

    func initializeVFS() -> Int32 {
        EagleVFSOperationGate.withLock { vfs_init() }
    }

    func verifyVFS(returnCode: Int32) -> Bool {
        EagleVFSOperationGate.withLock { returnCode == 0 && vfs_isready() }
    }

    func openSandbox() -> Int32 {
        sbx_escape(ds_get_our_proc())
    }

    func verifySandbox(returnCode: Int32) -> Bool {
        returnCode == 0
    }

    func listDirectory(path: String) -> EagleVFSListResult {
        guard eagle_rc_lease_begin_operation() else { return .failed(-1) }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withLock {
            var pointer: UnsafeMutablePointer<vfs_entry_t>?
            var count: Int32 = 0
            let result = vfs_listdir(path, &pointer, &count)
            guard result == 0, let entries = pointer else {
                return .failed(result)
            }
            defer { vfs_freelisting(entries) }
            guard (0...10000).contains(count) else { return .failed(-1) }

            var items: [EagleVFSDirectoryEntry] = []
            for index in 0..<Int(count) {
                let entry = entries[index]
                let name = withUnsafePointer(to: entry.name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: 256) {
                        String(cString: $0)
                    }
                }
                items.append(EagleVFSDirectoryEntry(name: name, isDirectory: entry.d_type == 4))
            }
            return .listed(items)
        }
    }

    func readFile(path: String, maxSize: Int) -> Data? {
        guard eagle_rc_lease_begin_operation() else { return nil }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withLock {
            let size = vfs_filesize(path)
            if size <= 0 || maxSize <= 0 { return nil }
            let toRead = min(Int(size), maxSize)
            var buffer = [UInt8](repeating: 0, count: toRead)
            let count = vfs_read(path, &buffer, toRead, 0)
            if count <= 0 || count > toRead { return nil }
            return Data(buffer.prefix(Int(count)))
        }
    }

    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard count > 0, count <= 1024 * 1024, offset >= 0,
              offset <= Int64.max - Int64(count) else { return nil }
        guard eagle_rc_lease_begin_operation() else { return nil }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withLock {
            var buffer = [UInt8](repeating: 0, count: count)
            let received = vfs_read(path, &buffer, count, off_t(offset))
            guard received > 0, received <= count else { return nil }
            return Data(buffer.prefix(Int(received)))
        }
    }

    func fileSize(path: String) -> Int64 {
        guard eagle_rc_lease_begin_operation() else { return -1 }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withLock { vfs_filesize(path) }
    }

    func writeFile(path: String, data: Data) -> Bool {
        guard eagle_rc_lease_begin_operation() else { return false }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withMutation {
            var written = 0
            return data.withUnsafeBytes { pointer -> Bool in
                guard let base = pointer.baseAddress else { return data.isEmpty }
                while written < data.count {
                    let count = vfs_write(
                        path,
                        base.advanced(by: written),
                        data.count - written,
                        off_t(written)
                    )
                    if count <= 0 { return false }
                    written += Int(count)
                }
                return true
            }
        }
    }

    func overwriteFile(target: String, source: String) -> Int32 {
        guard eagle_rc_lease_begin_operation() else { return -1 }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withMutation { vfs_overwritefile(target, source) }
    }

    func zeroFile(path: String, entireFile: Bool) -> Int32 {
        guard eagle_rc_lease_begin_operation() else { return -1 }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withMutation {
            if entireFile {
                return path.withCString { vfs_zerofile($0) }
            }
            return path.withCString { vfs_zeropage($0, 0) }
        }
    }

    // These app-facing methods run after Prepare. Reserve the native session
    // for the whole primitive so a new Prepare cannot replace its transport.
    // Native entry and verification above run under Prepare's own reservation.
    func read64(address: UInt64) -> UInt64 {
        guard eagle_rc_lease_begin_operation() else { return 0 }
        defer { eagle_rc_lease_end_operation() }
        return ds_kread64(address)
    }

    func read32(address: UInt64) -> UInt32 {
        guard eagle_rc_lease_begin_operation() else { return 0 }
        defer { eagle_rc_lease_end_operation() }
        return ds_kread32(address)
    }

    func write64(address: UInt64, value: UInt64) {
        guard eagle_rc_lease_begin_operation() else { return }
        defer { eagle_rc_lease_end_operation() }
        ds_kwrite64(address, value)
    }

    func write32(address: UInt64, value: UInt32) {
        guard eagle_rc_lease_begin_operation() else { return }
        defer { eagle_rc_lease_end_operation() }
        ds_kwrite32(address, value)
    }

    func currentKernelBase() -> UInt64 {
        guard eagle_rc_lease_begin_operation() else { return 0 }
        defer { eagle_rc_lease_end_operation() }
        return ds_get_kernel_base()
    }

    func currentProcessAddress() -> UInt64 {
        guard eagle_rc_lease_begin_operation() else { return 0 }
        defer { eagle_rc_lease_end_operation() }
        return ds_get_our_proc()
    }

    func currentTaskAddress() -> UInt64 {
        guard eagle_rc_lease_begin_operation() else { return 0 }
        defer { eagle_rc_lease_end_operation() }
        return ds_get_our_task()
    }
}
