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
