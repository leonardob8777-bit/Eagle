import Foundation

/// A successful native entry is only one stage of Prepare. Each engine must
/// verify its own primitive before the app can report that stage as ready.
nonisolated protocol EaglePrepareEngine: Sendable {
    var identifier: String { get }
    func configureCallbacks(
        log: @escaping (String) -> Void,
        progress: @escaping (Double) -> Void
    )
    func enterNative() -> Int32
    func verifyNativeEntry(returnCode: Int32) -> EaglePrepareNativeResult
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
