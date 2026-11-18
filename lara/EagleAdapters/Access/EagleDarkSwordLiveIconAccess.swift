#if !DISABLE_REMOTECALL
/// Stateless bindings for the existing live-icon operations. Admission and
/// exclusive ownership remain with the caller and its runtime manager.
nonisolated struct EagleDarkSwordLiveIconAccess: EagleLiveIconAccess {
    typealias Session = RemoteCall

    func currentSpringBoardPID() -> Int32 {
        "SpringBoard".withCString { find_process_pid($0) }
    }

    func sessionPID(session: RemoteCall) -> Int32 {
        session.pid
    }

    func hasExtraThread(session: RemoteCall) -> Bool {
        session.creatingExtraThread
    }

    func isHealthy(session: RemoteCall) -> Bool {
        session.isHealthy
    }

    func didTimeOut(session: RemoteCall) -> Bool {
        session.lastCallTimedOut
    }

    func lastError(session: RemoteCall) -> String? {
        session.lastError
    }

    func applyShape(session: RemoteCall, shape: Int32) -> Int {
        Int(eagle_apply_live_icon_shape(session, shape))
    }

    func applyTheme(session: RemoteCall, paths: [String: String], shape: Int32) -> Int {
        Int(eagle_apply_live_icon_theme(session, paths, shape))
    }
}
#endif
