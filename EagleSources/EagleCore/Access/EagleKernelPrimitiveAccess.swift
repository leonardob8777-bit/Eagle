import Foundation

/// Native memory primitives are exposed only through the selected engine.
/// The caller must require a verified Prepare stage before using them.
nonisolated protocol EagleKernelPrimitiveAccess: Sendable {
    func read64(address: UInt64) -> UInt64
    func read32(address: UInt64) -> UInt32
    func write64(address: UInt64, value: UInt64)
    func write32(address: UInt64, value: UInt32)
    func currentKernelBase() -> UInt64
    func currentProcessAddress() -> UInt64
    func currentTaskAddress() -> UInt64
}
