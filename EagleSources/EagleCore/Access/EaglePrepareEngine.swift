import Foundation

/// Optional tools capability supplied by the selected Prepare engine.
/// A missing capability must never fall back to a global native backend.
nonisolated protocol EagleASLRControl: Sendable {
    func readState() -> Bool?
    /// Returns the verified new state, or nil when the write is uncertain.
    func toggle() -> Bool?
}

/// Optional kernelcache capture supplied by the selected native engine.
/// Engines without this capability cannot enter a legacy capture path.
nonisolated enum EagleKernelCacheCaptureResult: Sendable, Equatable {
    case loaded
    case failed
    case recoveryRequired
}

nonisolated protocol EagleKernelCacheCaptureAccess: Sendable {
    /// Validate the published cache after the native redirected source closes.
    /// The capture keeps its publication receipt and backup ownership decision
    /// until validation completes.
    func captureKernelCache(validatePublished: () -> Bool) -> EagleKernelCacheCaptureResult
}

/// A successful native entry is only one stage of Prepare. Each engine must
/// verify its own primitive before the app can report that stage as ready.
nonisolated protocol EaglePrepareEngine: EagleVFSReadAccess, EagleVFSWriteAccess, EagleKernelPrimitiveAccess {
    var identifier: String { get }
    /// Support services belong to the same native session as the primitives.
    /// A new engine must provide its own adapters before it can be registered.
    var sandboxTokens: any EagleSandboxTokenAccess { get }
    var apfsOwnership: any EagleAPFSOwnershipAccess { get }
    var filePermissions: (any EagleFilePermissionsAccess)? { get }
    var aslrControl: (any EagleASLRControl)? { get }
    var kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? { get }
    func configureCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    )
    func configureVFSCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    )
    func configureSandboxCallback(log: @escaping (String) -> Void)
    func enterNative() -> Int32
    func verifyNativeEntry(returnCode: Int32) -> EaglePrepareNativeResult
    func initializeVFS() -> Int32
    func verifyVFS(returnCode: Int32) -> Bool
    func openSandbox() -> Int32
    func verifySandbox(returnCode: Int32) -> Bool
}

/// Engines with their own compatibility data verify the data applied to the
/// current native session. They must never enter DarkSword's kernelcache flow.
/// A successful native entry alone does not satisfy this contract.
nonisolated protocol EaglePrepareCompatibilityAccess: Sendable {
    func verifyCompatibilityData() -> Bool
}

/// Opt-in for engines whose kernel transport must remain registered after
/// native entry. Called once after the Prepare worker unbinds, while the
/// exclusive native token still blocks concurrent operations. On `false`,
/// clean pending native state and finish the token without publishing a
/// session. An uncertain cleanup must poison the native gate and return false.
/// DarkSword does not implement this hook and keeps its existing lease path.
nonisolated protocol EaglePrepareNativeLeaseHandoff: Sendable {
    /// Enter only when the given token belongs to the bound Prepare worker.
    /// This avoids acquiring a second exclusive lease inside enterNative().
    func enterNative(underPrepareLease token: UInt64) -> Int32
    func finishNativePrepareLease(
        _ token: UInt64, publishVerifiedPrimitive: Bool
    ) -> Bool
}

extension EaglePrepareEngine {
    nonisolated var filePermissions: (any EagleFilePermissionsAccess)? { nil }
    nonisolated var aslrControl: (any EagleASLRControl)? { nil }
    nonisolated var kernelCacheCapture: (any EagleKernelCacheCaptureAccess)? { nil }
}

nonisolated struct EaglePrepareNativeResult: Sendable {
    let primitiveVerified: Bool
    let kernelBase: UInt64
    let kernelSlide: UInt64

    static let failed = EaglePrepareNativeResult(
        primitiveVerified: false,
        kernelBase: 0,
        kernelSlide: 0
    )
}
