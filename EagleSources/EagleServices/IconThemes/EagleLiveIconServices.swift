#if !DISABLE_REMOTECALL
/// App selection of the current live-icon adapter; constructing it runs no operation.
nonisolated enum EagleLiveIconServices {
    static let live: any EagleLiveIconAccess<RemoteCall> = EagleDarkSwordLiveIconAccess()
}
#endif
