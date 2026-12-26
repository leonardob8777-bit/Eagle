import Foundation

/// The live Terminus session, captured for one Prepare attempt. The generation
/// must change whenever the kernel session is restarted or replaced.
nonisolated struct EagleTerminusVFSKernelSnapshot: Sendable, Equatable {
    let generation: UUID
    let capabilities: UInt64
    let kernelBase: UInt64
    let kernelSlide: UInt64
    let mappedIOVerified: Bool
}

nonisolated enum EagleTerminusVFSFailure: Error, Sendable, Equatable {
    case noExactProfile
    case profileHasNoMappedKRW
    case kernelSessionUnverified
    case mappedReadUnavailable
    case mappedWriteUnavailable
    case backendUnavailable
    case backendProfileMismatch
    case invalidNativeProof
    case native(String)
}

/// Evidence returned by a future iOS 27 VFS backend after checking the exact
/// kernel layout and a reversible file mutation on the physical device.
/// Values from DarkSword's offsets table are not an acceptable proof.
nonisolated struct EagleTerminusVFSNativeProof: Sendable, Equatable {
    let machine: String
    let systemBuild: String
    let generation: UUID
    let kernelBase: UInt64
    let selfProc: UInt64
    let selfTask: UInt64
    let rootVnode: UInt64
    let procTaskLayoutVerified: Bool
    let vnodeNamecacheLayoutVerified: Bool
    let vmMapLayoutVerified: Bool
    let exactFileReadVerified: Bool
    let exactFileWriteRestoreVerified: Bool
}

/// A backend must own its Terminus session and native operation lease. It
/// must supply per-build structure offsets and checked file I/O. It owns a
/// native lease held from beginOperation through endOperation, preventing
/// session teardown while a file call is in flight. There is no implementation yet.
nonisolated protocol EagleTerminusVFSBackend: EagleVFSReadAccess, EagleVFSWriteAccess {
    var profile: EagleTerminusProfile { get }
    func establish(
        context: EagleAccessContext,
        kernel: EagleTerminusVFSKernelSnapshot
    ) -> Result<EagleTerminusVFSNativeProof, EagleTerminusVFSFailure>
    func sessionIsCurrent(generation: UUID) -> Bool
    func beginOperation(generation: UUID) -> Bool
    func endOperation(generation: UUID)
}

/// Provider-neutral VFS facade for a future Terminus backend. Production uses
/// a nil backend until exact iOS 27 layouts and file read/write/restore proofs
/// exist. In that state every operation fails and `isReady` stays false.
nonisolated final class EagleTerminusVFSBoundary: EagleVFSReadAccess, EagleVFSWriteAccess,
    @unchecked Sendable {
    private static let mappedRead: UInt64 = 1 << 5
    private static let mappedWrite: UInt64 = 1 << 6

    private let lock = NSLock()
    private let backend: (any EagleTerminusVFSBackend)?
    private var activeGeneration: UUID?
    private var failure: EagleTerminusVFSFailure = .backendUnavailable
    private var revision: UInt64 = 0

    init(backend: (any EagleTerminusVFSBackend)? = nil) {
        self.backend = backend
    }

    var isReady: Bool {
        guard let generation = currentGeneration() else { return false }
        guard let backend,
              backend.sessionIsCurrent(generation: generation) else {
            markStaleSession(generation)
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return activeGeneration == generation
    }

    var lastFailure: EagleTerminusVFSFailure? {
        let ready = isReady
        lock.lock()
        defer { lock.unlock() }
        return ready ? nil : failure
    }

    func initialize(
        context: EagleAccessContext,
        kernel: EagleTerminusVFSKernelSnapshot
    ) -> Result<Void, EagleTerminusVFSFailure> {
        lock.lock()
        revision &+= 1
        let attemptRevision = revision
        activeGeneration = nil
        lock.unlock()

        guard let profile = EagleTerminusProfile.resolve(for: context) else {
            return reject(.noExactProfile, revision: attemptRevision)
        }
        guard profile.supportsMappedKernelIO else {
            return reject(.profileHasNoMappedKRW, revision: attemptRevision)
        }
        guard kernel.kernelBase != 0,
              kernel.kernelBase & 0x3fff == 0,
              kernel.kernelSlide & 0x3fff == 0 else {
            return reject(.kernelSessionUnverified, revision: attemptRevision)
        }
        guard kernel.capabilities & Self.mappedRead != 0 else {
            return reject(.mappedReadUnavailable, revision: attemptRevision)
        }
        guard kernel.capabilities & Self.mappedWrite != 0 else {
            return reject(.mappedWriteUnavailable, revision: attemptRevision)
        }
        guard kernel.mappedIOVerified else {
            return reject(.kernelSessionUnverified, revision: attemptRevision)
        }
        guard let backend else { return reject(.backendUnavailable, revision: attemptRevision) }
        guard backend.profile == profile else {
            return reject(.backendProfileMismatch, revision: attemptRevision)
        }

        switch backend.establish(context: context, kernel: kernel) {
        case .failure(let reason): return reject(reason, revision: attemptRevision)
        case .success(let proof):
            guard proof.machine == context.machine,
                  proof.systemBuild == context.systemBuild,
                  proof.generation == kernel.generation,
                  proof.kernelBase == kernel.kernelBase,
                  proof.selfProc != 0, proof.selfTask != 0,
                  proof.rootVnode != 0,
                  proof.procTaskLayoutVerified,
                  proof.vnodeNamecacheLayoutVerified,
                  proof.vmMapLayoutVerified,
                  proof.exactFileReadVerified,
                  proof.exactFileWriteRestoreVerified,
                  backend.sessionIsCurrent(generation: kernel.generation) else {
                return reject(.invalidNativeProof, revision: attemptRevision)
            }
            lock.lock()
            defer { lock.unlock() }
            guard revision == attemptRevision else {
                return .failure(.kernelSessionUnverified)
            }
            activeGeneration = kernel.generation
            failure = .backendUnavailable
            return .success(())
        }
    }

    func invalidate() {
        lock.lock()
        revision &+= 1
        activeGeneration = nil
        failure = .kernelSessionUnverified
        lock.unlock()
    }

    func listDirectory(path: String) -> EagleVFSListResult {
        withReady(.failed(-1)) { $0.listDirectory(path: path) }
    }

    func readFile(path: String, maxSize: Int) -> Data? {
        guard maxSize > 0 else { return nil }
        return withReady(nil) { backend in
            guard let data = backend.readFile(path: path, maxSize: maxSize),
                  data.count <= maxSize else { return nil }
            return data
        }
    }

    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        guard count > 0, offset >= 0 else { return nil }
        return withReady(nil) { backend in
            guard let data = backend.readFileChunk(path: path, count: count, offset: offset),
                  data.count <= count else { return nil }
            return data
        }
    }

    func fileSize(path: String) -> Int64 {
        withReady(-1) { $0.fileSize(path: path) }
    }

    func writeFile(path: String, data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        return withReady(false) { $0.writeFile(path: path, data: data) }
    }

    func overwriteFile(target: String, source: String) -> Int32 {
        withReady(-1) { $0.overwriteFile(target: target, source: source) }
    }

    func zeroFile(path: String, entireFile: Bool) -> Int32 {
        withReady(-1) { $0.zeroFile(path: path, entireFile: entireFile) }
    }

    private func reject(_ reason: EagleTerminusVFSFailure, revision attemptRevision: UInt64)
        -> Result<Void, EagleTerminusVFSFailure> {
        lock.lock()
        if revision == attemptRevision { failure = reason }
        lock.unlock()
        return .failure(reason)
    }

    private func currentGeneration() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        return activeGeneration
    }

    private func markStaleSession(_ expected: UUID? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard let activeGeneration,
              expected == nil || activeGeneration == expected else { return }
        revision &+= 1
        self.activeGeneration = nil
        failure = .kernelSessionUnverified
    }

    private func withReady<T>(
        _ unavailable: T,
        _ operation: (any EagleTerminusVFSBackend) -> T
    ) -> T {
        guard let generation = currentGeneration() else { return unavailable }
        guard let backend,
              backend.beginOperation(generation: generation) else {
            markStaleSession(generation)
            return unavailable
        }
        guard currentGeneration() == generation else {
            backend.endOperation(generation: generation)
            return unavailable
        }
        // The backend owns the native session lease; Swift's state lock is
        // never held across a callback, so a failure may invalidate here.
        let value = operation(backend)
        let stillCurrent = backend.sessionIsCurrent(generation: generation)
        backend.endOperation(generation: generation)
        guard stillCurrent else {
            markStaleSession(generation)
            return unavailable
        }
        lock.lock()
        defer { lock.unlock() }
        return activeGeneration == generation ? value : unavailable
    }
}
