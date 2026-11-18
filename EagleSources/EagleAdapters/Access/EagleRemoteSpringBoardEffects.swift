#if !DISABLE_REMOTECALL
/// Native SpringBoard operations exposed to Eagle's RemoteCall tools.
/// This adapter preserves the existing return values; callers remain
/// responsible for session admission, serialization and user-facing policy.
nonisolated struct EagleRemoteSpringBoardEffects {
    func setStatusBarTimeFormat(session: RemoteCall?, format: String) {
        status_bar_time_format(session, format)
    }

    func hideIconLabels(session: RemoteCall?) -> Int32 {
        hide_icon_labels(session)
    }

    func patchHomeScreenGrid(session: RemoteCall?, columns: Int32, rows: Int32) -> Bool {
        patch_homescreen_grid(session, columns, rows)
    }

    func setDockIconCount(session: RemoteCall?, count: Int32) -> Int32 {
        set_dock_icon_count(session, count)
    }

    func enableUpsideDown(session: RemoteCall?) -> Int32 {
        enable_upside_down(session)
    }

    func enableFloatingDock(session: RemoteCall?) -> Int32 {
        enable_floating_dock(session)
    }

    func enableGridAppSwitcher(session: RemoteCall?) -> Int32 {
        enable_grid_app_switcher(session)
    }

    func enableDebugOverlay(session: RemoteCall?) -> Int32 {
        enable_debug_overlay(session)
    }

    func performanceHUD(session: RemoteCall?) -> Int32 {
        get_performance_hud(session)
    }

    @discardableResult
    func setPerformanceHUD(session: RemoteCall?, selection: Int32) -> Int32 {
        set_performance_hud(session, selection)
    }

    func enableFreakyDogOverlay(session: RemoteCall) -> UInt64 {
        enable_freaky_dog_overlay(session)
    }

    func moveFreakyDogOverlay(
        session: RemoteCall,
        view: UInt64,
        x: Int32,
        y: Int32,
        width: Int32,
        height: Int32
    ) -> Int32 {
        move_freaky_dog_overlay(session, view, x, y, width, height)
    }

    func disableFreakyDogOverlay(session: RemoteCall) -> Int32 {
        disable_freaky_dog_overlay(session)
    }
}
#endif
