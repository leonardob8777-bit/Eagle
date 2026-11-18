#if !DISABLE_REMOTECALL
/// Remote operations scoped to application processes rather than SpringBoard.
nonisolated struct EagleRemoteApplicationEffects {
    func applyYouTubeTweaks(session: RemoteCall?) {
        youtube_tweak(session)
    }
}
#endif
