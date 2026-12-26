import Foundation

nonisolated struct EagleTerminusSandboxPrerequisites: Sendable, Equatable {
    let generation: UUID
    let kernelBase: UInt64
    let mappedIOVerified: Bool
    let selfProc: UInt64
    let selfTask: UInt64
}

nonisolated enum EagleTerminusSandboxFailure: Error, Sendable, Equatable {
    case noExactProfile
    case profileHasNoMappedKRW
    case kernelSessionUnverified
    case selfIdentityUnavailable
    case backendUnavailable
    case backendProfileMismatch
    case invalidNativeProof
    case native(String)
}

/// Evidence required before publishing the sandbox stage. The backend must
/// validate the exact proc/ucred/label/extension layouts for this build and
/// independently read back its effect. DarkSword offsets are never inherited.
nonisolated struct EagleTerminusSandboxNativeProof: Sendable, Equatable {
    let machine: String
    let systemBuild: String
    let generation: UUID
    let selfProc: UInt64
    let selfTask: UInt64
    let procCredentialLayoutVerified: Bool
    let sandboxLabelLayoutVerified: Bool
    let extensionSetLayoutVerified: Bool
    let escapeReadbackVerified: Bool
    let tokenIssueReadbackVerified: Bool
}

/// No production implementation exists until the exact iOS 27 sandbox
/// structures and checked mutation/restore path are available on a device.
/// A future backend must not synchronously wait for another thread to call
/// this boundary while `establish` or `sessionIsCurrent` is running; those
/// callbacks execute under its state lock to serialize invalidation.
nonisolated protocol EagleTerminusSandboxBackend: Sendable {
    var profile: EagleTerminusProfile { get }
    func establish(
        context: EagleAccessContext,
        prerequisites: EagleTerminusSandboxPrerequisites
    ) -> Result<EagleTerminusSandboxNativeProof, EagleTerminusSandboxFailure>
    func sessionIsCurrent(generation: UUID) -> Bool
}

/// Keeps sandbox readiness false unless a same-session, exact-build native
/// backend supplies every required proof. A nil backend is the production
/// state today; it performs no credential or sandbox-label mutation.
nonisolated final class EagleTerminusSandboxBoundary: @unchecked Sendable {
    private let lock = NSLock()
    private let backend: (any EagleTerminusSandboxBackend)?
    private var activeGeneration: UUID?
    private var failure: EagleTerminusSandboxFailure = .backendUnavailable

    init(backend: (any EagleTerminusSandboxBackend)? = nil) {
        self.backend = backend
    }

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasCurrentSession()
    }

    var lastFailure: EagleTerminusSandboxFailure? {
        let ready = isReady
        lock.lock()
        defer { lock.unlock() }
        return ready ? nil : failure
    }

    func open(
        context: EagleAccessContext,
        prerequisites: EagleTerminusSandboxPrerequisites
    ) -> Result<Void, EagleTerminusSandboxFailure> {
        lock.lock()
        defer { lock.unlock() }
        activeGeneration = nil

        guard let profile = EagleTerminusProfile.resolve(for: context) else {
            return reject(.noExactProfile)
        }
        guard profile.supportsMappedKernelIO else {
            return reject(.profileHasNoMappedKRW)
        }
        guard prerequisites.kernelBase != 0,
              prerequisites.mappedIOVerified else {
            return reject(.kernelSessionUnverified)
        }
        guard prerequisites.selfProc != 0,
              prerequisites.selfTask != 0 else {
            return reject(.selfIdentityUnavailable)
        }
        guard let backend else { return reject(.backendUnavailable) }
        guard backend.profile == profile else {
            return reject(.backendProfileMismatch)
        }

        switch backend.establish(context: context, prerequisites: prerequisites) {
        case .failure(let reason): return reject(reason)
        case .success(let proof):
            guard proof.machine == context.machine,
                  proof.systemBuild == context.systemBuild,
                  proof.generation == prerequisites.generation,
                  proof.selfProc == prerequisites.selfProc,
                  proof.selfTask == prerequisites.selfTask,
                  proof.procCredentialLayoutVerified,
                  proof.sandboxLabelLayoutVerified,
                  proof.extensionSetLayoutVerified,
                  proof.escapeReadbackVerified,
                  proof.tokenIssueReadbackVerified,
                  backend.sessionIsCurrent(generation: prerequisites.generation) else {
                return reject(.invalidNativeProof)
            }
            activeGeneration = prerequisites.generation
            return .success(())
        }
    }

    func invalidate() {
        lock.lock()
        activeGeneration = nil
        failure = .kernelSessionUnverified
        lock.unlock()
    }

    private func reject(_ reason: EagleTerminusSandboxFailure)
        -> Result<Void, EagleTerminusSandboxFailure> {
        failure = reason
        return .failure(reason)
    }

    /// Called with `lock` held. Losing the native session revokes readiness.
    private func hasCurrentSession() -> Bool {
        guard let activeGeneration else { return false }
        guard let backend,
              backend.sessionIsCurrent(generation: activeGeneration) else {
            self.activeGeneration = nil
            failure = .kernelSessionUnverified
            return false
        }
        return true
    }
}
