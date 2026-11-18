#if !DISABLE_REMOTECALL
/// Stateless bindings for the existing live-icon operations. Admission and
/// exclusive ownership remain with the caller and its runtime manager.
nonisolated struct EagleDarkSwordLiveIconAccess: EagleLiveIconAccess {
    typealias Session = RemoteCall

    func currentSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    func applyShape(session: RemoteCall, shape: Int32) -> Int {
        Int(eagle_apply_live_icon_shape(session, shape))
    }

    func applyTheme(session: RemoteCall, paths: [String: String], shape: Int32) -> Int {
        Int(eagle_apply_live_icon_theme(session, paths, shape))
    }
}
#endif
