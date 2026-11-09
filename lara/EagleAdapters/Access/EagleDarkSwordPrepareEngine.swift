import Foundation

/// Preserves the existing DarkSword native entry and readiness checks while
/// moving the engine-specific decision out of the app's legacy manager.
nonisolated struct EagleDarkSwordPrepareEngine: EaglePrepareEngine {
    let identifier = EagleLegacyDarkSwordRoute.engineID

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
}
