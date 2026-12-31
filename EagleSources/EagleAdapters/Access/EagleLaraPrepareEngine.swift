import Darwin
import Foundation

/// Each callback family belongs to lara's sealed native session. Invoke Swift
/// listeners outside this lock so logging cannot block callback registration.
private nonisolated final class EagleLaraCallbackSink: @unchecked Sendable {
    static let shared = EagleLaraCallbackSink()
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

/// Keep Prepare from replacing the native session during an app operation.
/// The recursive VFS gate also serializes lara's kernel and helper calls.
private nonisolated enum EagleLaraNativeOperation {
    static func withSession<T>(unavailable: T, _ operation: () -> T) -> T {
        guard eagle_rc_lease_begin_operation() else { return unavailable }
        defer { eagle_rc_lease_end_operation() }
        return EagleVFSOperationGate.withLock {
            guard lk_access_ready() else { return unavailable }
            return operation()
        }
    }
}

private nonisolated struct EagleLaraSandboxTokens: EagleSandboxTokenAccess {
    func tokenAddress(pid: Int32) -> UInt64? {
        EagleLaraNativeOperation.withSession(unavailable: nil) {
            let address = lk_access_sbx_gettoken(pid)
            return address == 0 ? nil : address
        }
    }

    func copyToken(pid: Int32) -> String? {
        EagleLaraNativeOperation.withSession(unavailable: nil) {
            guard let token = lk_access_sbx_copytoken(pid) else { return nil }
            defer { lk_access_sbx_freestr(token) }
            return String(cString: token)
        }
    }

    func issueToken(extensionClass: String, path: String) -> String? {
        EagleLaraNativeOperation.withSession(unavailable: nil) {
            guard let token = lk_access_sbx_issue_token(extensionClass, path) else { return nil }
            defer { lk_access_sbx_freestr(token) }
            return String(cString: token)
        }
    }

    func elevate() {
        EagleLaraNativeOperation.withSession(unavailable: ()) {
            // lara currently reports this operation as unsupported. Preserve
            // its failure and log rather than borrowing another engine.
            _ = lk_access_sbx_elevate()
        }
    }
}

private nonisolated struct EagleLaraAPFSOwnership: EagleAPFSOwnershipAccess {
    func isAPFS(path: String) -> Bool {
        var status = statfs()
        guard path.withCString({ statfs($0, &status) }) == 0 else { return false }
        let name = status.f_fstypename
        return withUnsafePointer(to: name) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: name)) {
                String(cString: $0) == "apfs"
            }
        }
    }

    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) {
            EagleVFSOperationGate.withMutation {
                // The native helper verifies the resulting uid/gid via stat.
                lk_access_apfs_own(path, uid, gid) == 0
            }
        }
    }
}

/// The File Manager's permission surface belongs to this lara session. Mode
/// requests carry permission bits only; the shim preserves and verifies type.
private nonisolated struct EagleLaraFilePermissions: EagleFilePermissionsAccess {
    func isReadyForPermission() -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) {
            lk_access_profile_ready()
        }
    }

    func changeMode(path: String, mode: UInt16) -> Bool {
        guard !path.isEmpty, !path.utf8.contains(0), mode <= 0o7777 else { return false }
        return EagleLaraNativeOperation.withSession(unavailable: false) {
            guard lk_access_profile_ready() else { return false }
            return EagleVFSOperationGate.withMutation {
                lk_access_apfs_mod(path, mode_t(mode)) == 0
            }
        }
    }

    func changeOwner(path: String, uid: UInt32, gid: UInt32) -> Bool {
        guard !path.isEmpty, !path.utf8.contains(0) else { return false }
        return EagleLaraNativeOperation.withSession(unavailable: false) {
            guard lk_access_profile_ready(), EagleLaraAPFSOwnership().isAPFS(path: path) else {
                return false
            }
            return EagleLaraAPFSOwnership().changeOwner(path: path, uid: uid, gid: gid)
        }
    }
}

/// Prepare adapter for lara's data-only kernel transport. Successful entry
/// keeps its session alive for VFS and sandbox work; it supplies no RemoteCall,
/// ASLR or legacy kernelcache-capture capability.
nonisolated struct EagleLaraPrepareEngine: EaglePrepareEngine, EaglePrepareCompatibilityAccess {
    let identifier = "lara"
    let sandboxTokens: any EagleSandboxTokenAccess = EagleLaraSandboxTokens()
    let apfsOwnership: any EagleAPFSOwnershipAccess = EagleLaraAPFSOwnership()
    let filePermissions: (any EagleFilePermissionsAccess)? = EagleLaraFilePermissions()

    func configureCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    ) {
        EagleLaraCallbackSink.shared.configure(log: log, progress: progress)
        lk_access_set_callbacks({ message in
            guard let message else { return }
            EagleLaraCallbackSink.shared.emitLog("(lara) \(String(cString: message))")
        }, { value in
            EagleLaraCallbackSink.shared.emitProgress(value)
        })
    }

    func configureVFSCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    ) {
        EagleLaraCallbackSink.shared.configureVFS(log: log, progress: progress)
        EagleVFSOperationGate.withLock {
            lk_access_vfs_set_callbacks({ message in
                guard let message else { return }
                EagleLaraCallbackSink.shared.emitVFSLog(String(cString: message))
            }, { value in
                EagleLaraCallbackSink.shared.emitVFSProgress(value)
            })
        }
    }

    func configureSandboxCallback(log: @escaping (String) -> Void) {
        EagleLaraCallbackSink.shared.configureSandbox(log: log)
        EagleVFSOperationGate.withLock {
            lk_access_sbx_set_callback { message in
                guard let message else { return }
                EagleLaraCallbackSink.shared.emitSandboxLog(String(cString: message))
            }
        }
    }

    func enterNative() -> Int32 {
        // A retry owns Prepare's exclusive lease. End an earlier lara session
        // before applying the next profile or initializing its replacement.
        if lk_access_ready() { lk_fini() }
        guard LKProfileUpdater.shared.ensureProfileForStartup() else {
            EagleLaraCallbackSink.shared.emitLog("(lara) no valid signed profile for this device/build")
            lk_fini()
            return -10
        }
        let entered = lk_init()
        guard entered == 0 else {
            lk_fini()
            return entered
        }
        let proof = lk_selftest()
        guard proof == 0 else {
            EagleLaraCallbackSink.shared.emitLog("(lara) kernel self-test failed (\(proof)); closing session")
            lk_fini()
            return -11
        }
        // Do not call lk_fini here: the following Prepare stages and app file
        // operations must retain this exact verified lara session.
        return 0
    }

    func verifyNativeEntry(returnCode: Int32) -> EaglePrepareNativeResult {
        guard returnCode == 0, lk_access_ready(), lk_access_profile_ready(),
              lk_kbase_get() != 0, lk_access_proc() != 0, lk_access_task() != 0 else {
            lk_fini()
            return .failed
        }
        return EaglePrepareNativeResult(
            primitiveVerified: true,
            kernelBase: lk_kbase_get(),
            kernelSlide: lk_access_slide()
        )
    }

    func verifyCompatibilityData() -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) {
            lk_access_profile_ready() && lk_kbase_get() != 0 &&
                lk_access_proc() != 0 && lk_access_task() != 0
        }
    }

    func initializeVFS() -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -1) { lk_access_vfs_init() }
    }

    func verifyVFS(returnCode: Int32) -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) {
            returnCode == 0 && lk_access_vfs_isready()
        }
    }

    func openSandbox() -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -1) { lk_access_sbx_escape() }
    }

    func verifySandbox(returnCode: Int32) -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) { returnCode == 0 }
    }

    func listDirectory(path: String) -> EagleVFSListResult {
        EagleLaraNativeOperation.withSession(unavailable: .failed(-1)) {
            guard lk_access_vfs_isready() else { return .failed(-1) }
            var pointer: UnsafeMutablePointer<lk_access_vfs_entry_t>?
            var count: Int32 = 0
            let result = lk_access_vfs_listdir(path, &pointer, &count)
            defer { lk_access_vfs_freelisting(pointer) }
            guard result == 0, (0...10000).contains(count) else { return .failed(result == 0 ? -1 : result) }
            guard count > 0 else { return .listed([]) }
            guard let entries = pointer else { return .failed(-1) }

            var items: [EagleVFSDirectoryEntry] = []
            items.reserveCapacity(Int(count))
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
        guard maxSize > 0 else { return nil }
        return EagleLaraNativeOperation.withSession(unavailable: nil) {
            guard lk_access_vfs_isready() else { return nil }
            let size = lk_access_vfs_filesize(path)
            guard size > 0 else { return nil }
            let count = Int(min(size, Int64(maxSize)))
            var buffer = [UInt8](repeating: 0, count: count)
            let received = lk_access_vfs_read(path, &buffer, count, 0)
            guard received > 0, received <= count else { return nil }
            return Data(buffer.prefix(Int(received)))
        }
    }

    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard count > 0, count <= 1024 * 1024, offset >= 0,
              offset <= Int64.max - Int64(count) else { return nil }
        return EagleLaraNativeOperation.withSession(unavailable: nil) {
            guard lk_access_vfs_isready() else { return nil }
            var buffer = [UInt8](repeating: 0, count: count)
            let received = lk_access_vfs_read(path, &buffer, count, offset)
            guard received > 0, received <= count else { return nil }
            return Data(buffer.prefix(Int(received)))
        }
    }

    func fileSize(path: String) -> Int64 {
        EagleLaraNativeOperation.withSession(unavailable: -1) {
            guard lk_access_vfs_isready() else { return -1 }
            return lk_access_vfs_filesize(path)
        }
    }

    func writeFile(path: String, data: Data) -> Bool {
        EagleLaraNativeOperation.withSession(unavailable: false) {
            guard lk_access_vfs_isready() else { return false }
            return EagleVFSOperationGate.withMutation {
                // lara cannot create or enlarge a target through its VFS.
                // overwritefile preserves its size and zeroes any remainder.
                let size = lk_access_vfs_filesize(path)
                guard size >= 0, Int64(data.count) <= size else { return false }
                if data.isEmpty { return size == 0 || lk_access_vfs_zerofile(path) == 0 }

                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent(".eagle-lara-write-\(UUID().uuidString)")
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                } catch {
                    EagleLaraCallbackSink.shared.emitVFSLog("temporary write directory failed: \(error.localizedDescription)")
                    return false
                }
                defer {
                    do { try FileManager.default.removeItem(at: directory) }
                    catch { EagleLaraCallbackSink.shared.emitVFSLog("temporary write cleanup failed: \(error.localizedDescription)") }
                }
                let source = directory.appendingPathComponent("source")
                do {
                    try data.write(to: source, options: .withoutOverwriting)
                } catch {
                    EagleLaraCallbackSink.shared.emitVFSLog("temporary write source failed: \(error.localizedDescription)")
                    return false
                }
                return lk_access_vfs_overwritefile(path, source.path) == 0
            }
        }
    }

    func overwriteFile(target: String, source: String) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -1) {
            guard lk_access_vfs_isready() else { return -1 }
            return EagleVFSOperationGate.withMutation {
                lk_access_vfs_overwritefile(target, source)
            }
        }
    }

    func zeroFile(path: String, entireFile: Bool) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -1) {
            guard lk_access_vfs_isready() else { return -1 }
            return EagleVFSOperationGate.withMutation {
                entireFile ? lk_access_vfs_zerofile(path) : lk_access_vfs_zeropage(path, 0)
            }
        }
    }

    func read64(address: UInt64) -> UInt64 {
        EagleLaraNativeOperation.withSession(unavailable: 0) { lk_access_read64(address) }
    }

    func read32(address: UInt64) -> UInt32 {
        EagleLaraNativeOperation.withSession(unavailable: 0) { lk_access_read32(address) }
    }

    func write64(address: UInt64, value: UInt64) {
        EagleLaraNativeOperation.withSession(unavailable: ()) { lk_access_write64(address, value) }
    }

    func write32(address: UInt64, value: UInt32) {
        EagleLaraNativeOperation.withSession(unavailable: ()) { lk_access_write32(address, value) }
    }

    func currentKernelBase() -> UInt64 {
        EagleLaraNativeOperation.withSession(unavailable: 0) { lk_kbase_get() }
    }

    func currentProcessAddress() -> UInt64 {
        EagleLaraNativeOperation.withSession(unavailable: 0) { lk_access_proc() }
    }

    func currentTaskAddress() -> UInt64 {
        EagleLaraNativeOperation.withSession(unavailable: 0) { lk_access_task() }
    }
}

/// Visual SpringBoard effects over lara. `enterNative()` never calls `lk_fini`,
/// so after Prepare the verified kernel session stays live; this opens a fresh
/// `lk_RemoteCall` into SpringBoard, paints through the sealed renderer, then
/// closes it — all under the same native-operation lease and VFS gate that
/// serialize every other lara call, so Prepare cannot replace the session
/// mid-apply. Verified painting the Dynamic Island red on iPhone17,2/iOS 27.2.1
/// (appliedFlags=0x1).
extension EagleLaraPrepareEngine: EagleSpringBoardAuraAccess {
    /// Serialize process reads with lara's other native operations. UI callers
    /// fail immediately when busy; workers may wait without blocking the UI.
    static func currentSpringBoardPID(waitUntilAvailable: Bool = false) -> Int32 {
        guard eagle_rc_lease_begin_operation() else {
            return EagleSpringBoardProcessIdentity.busyPID
        }
        defer { eagle_rc_lease_end_operation() }
        let lookup = {
            guard lk_access_ready() else { return Int32(-1) }
            return lk_sb_pid()
        }
        if waitUntilAvailable && !Thread.isMainThread {
            return EagleVFSOperationGate.withLock(lookup)
        }
        return EagleVFSOperationGate.tryWithLock(lookup)
            ?? EagleSpringBoardProcessIdentity.busyPID
    }

    func applySpringBoardAura(
        surface: Int32,
        x: Double,
        y: Double,
        shadowPercent: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_apply_aura(
                surface, x, y, shadowPercent, red, green, blue, mode, flags
            )
        }
    }

    func applyDockGallery(
        x: Double,
        y: Double,
        dockIntensityPercent: Int32,
        framePath: String?,
        frameCount: Int32,
        frameDuration: Double,
        frameHashes: String?,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            func paint(_ p: UnsafePointer<CChar>?, _ h: UnsafePointer<CChar>?) -> Int32 {
                lk_sb_apply_dock_gallery(
                    x, y, dockIntensityPercent, p, frameCount, frameDuration, h,
                    red, green, blue, mode, flags
                )
            }
            if let framePath, let frameHashes {
                return framePath.withCString { p in frameHashes.withCString { h in paint(p, h) } }
            }
            return paint(nil, nil)
        }
    }

    func applyIslandGallery(
        x: Double,
        y: Double,
        shadowPercent: Int32,
        framePath: String?,
        frameHashes: String?,
        red: Int32,
        green: Int32,
        blue: Int32,
        mode: Int32,
        flags: UInt32
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            func paint(_ p: UnsafePointer<CChar>?, _ h: UnsafePointer<CChar>?) -> Int32 {
                lk_sb_apply_island_gallery(
                    x, y, shadowPercent, p, h, red, green, blue, mode, flags
                )
            }
            if let framePath, let frameHashes {
                return framePath.withCString { p in frameHashes.withCString { h in paint(p, h) } }
            }
            return paint(nil, nil)
        }
    }

    func applyBattery(
        shadowPercent: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        style: Int32
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_apply_battery(shadowPercent, red, green, blue, style)
        }
    }

    func applyIconNeon(
        style: Int32,
        palette: Int32,
        intensity: Int32,
        red: Int32,
        green: Int32,
        blue: Int32,
        shadowPercent: Int32?
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            // nil => sin sombra: la puerta trata shadowPercent < 0 como "sin sombra".
            return lk_sb_apply_icon_neon(
                style, palette, intensity, red, green, blue, shadowPercent ?? -1
            )
        }
    }

    func applyLabelColor(
        red: Int32,
        green: Int32,
        blue: Int32,
        enabled: Bool
    ) -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_apply_label_color(red, green, blue, enabled ? 1 : 0)
        }
    }

    func applyDockCapacity(_ count: Int32) -> Int32 {
        guard (4...6).contains(count) else { return -101 }
        return EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_apply_dock_capacity(count)
        }
    }

    func inspectIslandCutouts() -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_inspect_island_cutouts()
        }
    }

    func inspectDockBackground() -> Int32 {
        EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_inspect_dock_background()
        }
    }

    func setDockBackgroundHidden(_ hidden: Bool) -> Int32 {
        setNativeBackgroundHidden(surface: 1, hidden: hidden)
    }

    func setIslandBackgroundHidden(_ hidden: Bool) -> Int32 {
        setNativeBackgroundHidden(surface: 0, hidden: hidden)
    }

    private func setNativeBackgroundHidden(surface: Int32, hidden: Bool) -> Int32 {
        guard surface == 0 || surface == 1 else { return -101 }
        return EagleLaraNativeOperation.withSession(unavailable: -100) {
            let opened = lk_sb_open()
            guard opened == 0 else { return opened }
            defer { lk_sb_close() }
            return lk_sb_set_native_background_hidden(surface, hidden ? 1 : 0)
        }
    }
}
