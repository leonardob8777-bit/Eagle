#!/usr/bin/env python3
"""Verify SpringBoard effect argument and result forwarding."""

from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-remote-effects-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
final class RemoteCall {}

var lastCall = ""
var integerArguments: [Int32] = []
var stringArgument = ""

func status_bar_time_format(_ session: RemoteCall?, _ format: String) {
    lastCall = "time"
    stringArgument = format
}
func hide_icon_labels(_ session: RemoteCall?) -> Int32 { lastCall = "labels"; return 11 }
func patch_homescreen_grid(_ session: RemoteCall?, _ columns: Int32, _ rows: Int32) -> Bool {
    lastCall = "grid"; integerArguments = [columns, rows]; return true
}
func set_dock_icon_count(_ session: RemoteCall?, _ count: Int32) -> Int32 {
    lastCall = "dock"; integerArguments = [count]; return 12
}
func enable_upside_down(_ session: RemoteCall?) -> Int32 { lastCall = "upside"; return 13 }
func enable_floating_dock(_ session: RemoteCall?) -> Int32 { lastCall = "floating"; return 14 }
func enable_grid_app_switcher(_ session: RemoteCall?) -> Int32 { lastCall = "switcher"; return 15 }
func enable_debug_overlay(_ session: RemoteCall?) -> Int32 { lastCall = "overlay"; return 16 }
func get_performance_hud(_ session: RemoteCall?) -> Int32 { lastCall = "getHUD"; return 17 }
func set_performance_hud(_ session: RemoteCall?, _ selection: Int32) -> Int32 {
    lastCall = "setHUD"; integerArguments = [selection]; return 18
}

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let session = RemoteCall()
let effects = EagleRemoteSpringBoardEffects()
effects.setStatusBarTimeFormat(session: session, format: "HH:mm")
require(lastCall == "time" && stringArgument == "HH:mm", "Status format changed")
require(effects.hideIconLabels(session: session) == 11 && lastCall == "labels", "Label result changed")
require(effects.patchHomeScreenGrid(session: session, columns: 4, rows: 6), "Grid result changed")
require(lastCall == "grid" && integerArguments == [4, 6], "Grid arguments changed")
require(effects.setDockIconCount(session: session, count: 9) == 12, "Dock result changed")
require(lastCall == "dock" && integerArguments == [9], "Dock argument changed")
require(effects.enableUpsideDown(session: session) == 13 && lastCall == "upside", "Upside-down result changed")
require(effects.enableFloatingDock(session: session) == 14 && lastCall == "floating", "Floating Dock result changed")
require(effects.enableGridAppSwitcher(session: session) == 15 && lastCall == "switcher", "Switcher result changed")
require(effects.enableDebugOverlay(session: session) == 16 && lastCall == "overlay", "Overlay result changed")
require(effects.performanceHUD(session: session) == 17 && lastCall == "getHUD", "HUD read changed")
require(effects.setPerformanceHUD(session: session, selection: 8) == 18, "HUD write result changed")
require(lastCall == "setHUD" && integerArguments == [8], "HUD selection changed")
print("PASS: SpringBoard effect arguments and native results are preserved")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / "lara/EagleAdapters/Access/EagleRemoteSpringBoardEffects.swift"),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary)], check=True)

remote_view = (root / "lara/views/tweaks/RemoteView.swift").read_text()
for forbidden in (
    "status_bar_time_format(mgr.",
    "hide_icon_labels(mgr.",
    "patch_homescreen_grid(mgr.",
    "set_dock_icon_count(mgr.",
    "enable_upside_down(mgr.",
    "enable_floating_dock(mgr.",
    "enable_grid_app_switcher(mgr.",
    "enable_debug_overlay(mgr.",
    "get_performance_hud(mgr.",
    "set_performance_hud(mgr.",
):
    if forbidden in remote_view:
        raise SystemExit(f"RemoteView bypasses SpringBoard effect adapter: {forbidden}")
print("PASS: RemoteView routes the selected SpringBoard effects through the adapter")
