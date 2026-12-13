import Foundation

actor SuspendedImport {
    private var continuation: CheckedContinuation<Void, Never>?
    private var entered = false

    func wait() async {
        entered = true
        await withCheckedContinuation { continuation = $0 }
    }

    func isWaiting() -> Bool { entered }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor final class SelectionFixture {
    var gate = EagleWallpaperSelectionGate()
    var preview: String?

    func finish(_ selection: UInt64, video: String) {
        if gate.accepts(selection) { preview = video }
    }
}

@main struct Checks {
    @MainActor static func main() async {
        let fixture = SelectionFixture()
        let suspended = SuspendedImport()
        fixture.gate.appear()

        let firstSelection = fixture.gate.begin()
        let first = Task {
            await suspended.wait()
            fixture.finish(firstSelection, video: "older")
        }
        while !(await suspended.isWaiting()) { await Task.yield() }

        let secondSelection = fixture.gate.begin()
        fixture.finish(secondSelection, video: "newer")
        await suspended.release()
        await first.value
        precondition(fixture.preview == "newer", "Older selection replaced the new preview")

        let pendingOnExit = fixture.gate.begin()
        fixture.gate.disappear()
        fixture.finish(pendingOnExit, video: "after-exit")
        precondition(fixture.preview == "newer", "Import published after leaving the screen")
        precondition(!fixture.gate.shouldPlay(createMode: true, currentTab: true, activeScene: true))

        fixture.gate.appear()
        precondition(!fixture.gate.accepts(pendingOnExit))
        precondition(fixture.gate.shouldPlay(createMode: true, currentTab: true, activeScene: true))
        precondition(!fixture.gate.shouldPlay(createMode: false, currentTab: true, activeScene: true))
        precondition(!fixture.gate.shouldPlay(createMode: true, currentTab: false, activeScene: true))
        precondition(!fixture.gate.shouldPlay(createMode: true, currentTab: true, activeScene: false))
        print("PASS: stale picker completion, screen exit and offscreen playback gates")
    }
}
