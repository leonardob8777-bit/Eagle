# Prepare view while VFS or Dock file work is active

`EagleAccessView` previously treated only native entry and sandbox opening as
busy. Its `prepare()` checks that local flag before calling `offsets_init()`.
The active Dock background controller in `HideDockIslandView` sets the shared
manager's `fileopinprogress` flag and may start `vfsinit()` on a worker. A
Prepare view opened through another surface could therefore begin offset
initialization while that operation was in progress. The later admission guard
in `EaglePrepareStartCoordinator` does not cover the view's already prepared
shortcut.

The view now includes `vfsrunning` and `fileopinprogress` in its busy state.
When RemoteCall is compiled in, it also includes `rcrunning`: an already
prepared session takes the view's sandbox shortcut rather than Prepare's
RemoteCall admission gate, so it must wait for an active remote operation.
That state disables its button and the same `prepare()` entry guard rejects a
tap before `offsets_init()` or the private lab branch. Existing idle entry and
sandbox paths are unchanged.

`verify_prepare_view_busy_gate.py` compiles and executes the view's actual
busy property and `prepare()` method with a state wrapper and simulated manager.
It checks the active VFS, file and RemoteCall flags before the offset call,
plus the two idle paths. The fixture also compiles with RemoteCall disabled.
The Dock controller and Prepare cleanup fixtures cover the adjacent flows.
These tests do not exercise concurrent native operations or a physical device.
