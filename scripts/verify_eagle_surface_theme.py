#!/usr/bin/env python3
"""Exercise what Eagle System says is on the Island and the Dock, with the values the tools really save."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / app_source_path(path) for path in (
    "classes/EagleSurfaceTheme.swift",
    "classes/EagleStoredThemeValues.swift",
    "EagleCore/AuraStudio/EagleAuraStudioMode.swift",
    "EagleCore/DockGallery/EagleDockGalleryStoredSelection.swift",
    "EagleCore/Features/EagleSpringBoardEffectIdentity.swift",
)]
theme = SOURCES[0].read_text()
hub = (ROOT / app_source_path("views/system/EagleSystemView.swift")).read_text()
assert not any(write in theme for write in (".set(", "removeObject", "register(")), "Eagle System must only read"
assert "EagleSurfaceTheme.read(" in hub, "System must read saved receipts independently of renderer admission"


def block_after(text: str, marker: str) -> str:
    start = text.index(marker)
    opening = text.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        assert cursor < len(text), marker
        depth += (text[cursor] == "{") - (text[cursor] == "}")
        cursor += 1
    return text[opening + 1:cursor - 1]


system = hub[hub.index("struct EagleSystemView: View"):]
read_method = block_after(system, "    private func readThemes()")
show_method = block_after(system, "    private func show(")
read_task = block_after(system, ".task(id: themeReadID)")
disappear = block_after(system, ".onDisappear")
assert "find_process_pid(" not in read_method + read_task
assert "EagleSpringBoardEffectIdentity" not in read_method + read_task
assert "EagleAuraStudioAccess.currentSpringBoardPID()" in read_task
assert "DispatchQueue.global(qos: .utility).async" in read_task
assert "!Task.isCancelled, inFront, themeReadID == expectedID" in read_task
assert "EagleSurfaceTheme.saved() == expectedSaved" in read_task
assert "inFront = false" in disappear and "themeReadID = UUID()" in disappear


def isolated_defaults(body: str) -> str:
    # Inject only the private fixture store; scheduling and guards stay real.
    return body.replace("EagleSurfaceTheme.saved()", "EagleSurfaceTheme.saved(defaults: defaults)").replace(
        "EagleSurfaceTheme.read(currentPID:", "EagleSurfaceTheme.read(defaults: defaults, currentPID:"
    )
# The places that write what is read here.
island = (ROOT / app_source_path("EagleAdapters/Access/EagleIslandGalleryExecutor.swift")).read_text()
dock = (ROOT / app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")).read_text()
assert 'customID.map { "custom-\\($0.uuidString)" } ?? liveTheme?.id ?? "singularity-live"' in island
assert dock.count('defaults.set(35, forKey: "eagle.auraStudio.activeDockMode")') == 2

FIXTURE = r'''
import Foundation

enum EagleDockGalleryBuiltInTheme: Int { case bubblegum = 15 }

@main struct Checks {
    static func main() {
        let suite = "test.eagle.surface-theme." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = UUID()
        func save(_ values: [String: Any]) {
            defaults.removePersistentDomain(forName: suite)
            values.forEach { defaults.set($1, forKey: "eagle." + $0) }
        }
        func island(_ current: Int = 321) -> EagleSurfaceTheme? { .onIsland(defaults: defaults) { $0 == current } }
        func dock(_ current: Int = 321) -> EagleSurfaceTheme? { .onDock(defaults: defaults) { $0 == current } }

        save([:])
        precondition(island() == nil && dock() == nil)
        // Each key that decides something is noticed when it changes.
        for key in ["auraStudio.activeFlags", "auraStudio.activeSpringBoardPID", "auraStudio.activeIslandMode",
                    "auraStudio.activeIslandRed", "auraStudio.activeDockMode", "auraStudio.activeDockBlue",
                    "homeLabelColor.activePageCount", "homeIconNeon.activeSpringBoardPID"] {
            let before = EagleSurfaceTheme.saved(defaults: defaults)
            defaults.set(7, forKey: "eagle." + key)
            precondition(EagleSurfaceTheme.saved(defaults: defaults) != before, key)
        }
        for key in ["islandGallery.activeLiveID", "dockGallery.activeRemoteID", "customMedia.activeDockID"] {
            let before = EagleSurfaceTheme.saved(defaults: defaults)
            defaults.set("a", forKey: "eagle." + key)
            precondition(EagleSurfaceTheme.saved(defaults: defaults) != before, key)
        }

        // A theme from each collection: neither shows on the other, and a restart takes both off.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 36, "islandGallery.activeLiveID": "terminal-green",
              "auraStudio.activeDockMode": 35, "dockGallery.activeRemoteID": "bart-fortune"])
        precondition(island() == .gallery(id: "terminal-green") && dock() == .gallery(id: "bart-fortune"))
        precondition(island(322) == nil && dock(322) == nil)
        defaults.set(1, forKey: "eagle.auraStudio.activeFlags")
        precondition(island() != nil && dock() == nil)
        defaults.set(32, forKey: "eagle.auraStudio.activeFlags")
        precondition(island() == nil && dock() != nil)
        for damaged in [-1, Int.max] {
            defaults.set(damaged, forKey: "eagle.auraStudio.activeFlags")
            precondition(island() == nil && dock() == nil)
        }

        // The person's own files.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 36, "islandGallery.activeLiveID": "custom-\(file.uuidString)",
              "auraStudio.activeDockMode": 35, "customMedia.activeDockID": file.uuidString])
        precondition(island() == .own(file) && dock() == .own(file))
        defaults.set("custom-damaged", forKey: "eagle.islandGallery.activeLiveID")
        defaults.removeObject(forKey: "eagle.customMedia.activeDockID")
        precondition(island() == .other && dock() == .other)

        // Aura Studio, with each surface's own colour, and Eagle's black and white style.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 1, "auraStudio.activeIslandRed": 10,
              "auraStudio.activeIslandGreen": 20, "auraStudio.activeIslandBlue": 999,
              "auraStudio.activeDockMode": 2, "auraStudio.activeDockRed": -4,
              "auraStudio.activeDockGreen": 5, "auraStudio.activeDockBlue": 6])
        precondition(island() == .aura(.glow, red: 10, green: 20, blue: 255))
        precondition(dock() == .aura(.pulse, red: 0, green: 5, blue: 6))
        defaults.set(37, forKey: "eagle.auraStudio.activeIslandMode")
        precondition(island() == .aura(.eagle, red: 10, green: 20, blue: 255))

        // Styles that come inside Eagle, and Dock themes from before they were online.
        for mode in Array(9...14) + Array(32...34) {
            defaults.set(mode, forKey: "eagle.auraStudio.activeIslandMode")
            precondition(island() == .style(mode: mode))
        }
        for mode in 15...31 {
            defaults.set(mode, forKey: "eagle.auraStudio.activeDockMode")
            precondition(dock() == .gallery(id: EagleDockGalleryStoredSelection.remoteID(forLegacyMode: mode)!))
        }
        for mode in [0, 8, 99, -3] {
            defaults.set(mode, forKey: "eagle.auraStudio.activeIslandMode")
            defaults.set(mode, forKey: "eagle.auraStudio.activeDockMode")
            precondition(island() == .other && dock() == .other)
        }

        save(["homeIconNeon.activeSpringBoardPID": 321, "homeIconNeon.activePageCount": 3])
        precondition(EagleSurfaceTheme.homePages("homeIconNeon", defaults: defaults) { $0 == 321 } == 3)
        precondition(EagleSurfaceTheme.homePages("homeIconNeon", defaults: defaults) { $0 == 322 } == 0)
        precondition(EagleSurfaceTheme.homePages("homeLabelColor", defaults: defaults) { $0 == 321 } == 0)

        // The read-only System model is about a saved receipt and the current
        // process, not permission to start a renderer on another iOS version.
        save(["auraStudio.activeFlags": 33, "auraStudio.activeSpringBoardPID": 321,
              "auraStudio.activeIslandMode": 36, "islandGallery.activeLiveID": "terminal-green",
              "auraStudio.activeDockMode": 35, "dockGallery.activeRemoteID": "bart-fortune",
              "homeLabelColor.activeSpringBoardPID": 321, "homeLabelColor.activePageCount": 2,
              "homeIconNeon.activeSpringBoardPID": 321, "homeIconNeon.activePageCount": 3])
        let beforeReadings = defaults.persistentDomain(forName: suite)!
        for minor in [0, 2, 3] {
            let version = OperatingSystemVersion(majorVersion: 27, minorVersion: minor, patchVersion: 1)
            precondition(!EagleSpringBoardEffectIdentity.supportsRenderer(version))
            precondition(!EagleSpringBoardEffectIdentity.isCurrent(
                storedPID: 321, currentPID: 321, version: version, surface: .dock, modelIdentifier: "iPhone19,7"))
            let current = EagleSurfaceTheme.read(defaults: defaults, currentPID: 321)
            precondition(current.processVerified && current.island == .gallery(id: "terminal-green") &&
                         current.dock == .gallery(id: "bart-fortune") && current.namePages == 2 && current.iconPages == 3)
        }
        for missingPID: Int32 in [0, -1, -2] {
            let unknown = EagleSurfaceTheme.read(defaults: defaults, currentPID: missingPID)
            precondition(!unknown.processVerified && unknown.island == .gallery(id: "terminal-green") &&
                         unknown.dock == .gallery(id: "bart-fortune") && unknown.namePages == 2 && unknown.iconPages == 3)
        }
        let restarted = EagleSurfaceTheme.read(defaults: defaults, currentPID: 322)
        precondition(restarted.processVerified && restarted.island == nil && restarted.dock == nil &&
                     restarted.namePages == 0 && restarted.iconPages == 0)
        precondition(NSDictionary(dictionary: beforeReadings).isEqual(to: defaults.persistentDomain(forName: suite)!))
        defaults.set(0, forKey: "eagle.auraStudio.activeSpringBoardPID")
        let invalidReceipt = EagleSurfaceTheme.read(defaults: defaults, currentPID: -2)
        precondition(invalidReceipt.island == nil && invalidReceipt.dock == nil)
        print("PASS: System reads same-PID receipts on27.x without widening renderer admission; unknown/busy retains last applied, changed PID invalidates, and reads never write defaults")
        print("PASS: Eagle System reads themes, own files, Aura, old styles and Home pages, and nothing after a restart")
    }
}
'''

ASYNC_FIXTURE = r'''
import Foundation

enum EagleDockGalleryBuiltInTheme: Int { case bubblegum = 15 }

final class LookupJobs: @unchecked Sendable {
    final class Job: @unchecked Sendable {
        let id: Int
        let semaphore = DispatchSemaphore(value: 0)
        var value: Int32 = 0
        init(_ id: Int) { self.id = id }
    }
    private let lock = NSLock()
    private var jobs: [Job] = []
    private var nextID = 0
    private(set) var workerReads = 0
    func read() -> Int32 {
        precondition(!Thread.isMainThread, "The shared PID read must stay off the UI thread")
        lock.lock()
        let job = Job(nextID); nextID += 1; workerReads += 1; jobs.append(job)
        lock.unlock()
        precondition(job.semaphore.wait(timeout: .now() + 5) == .success, "Fixture worker timed out")
        return job.value
    }
    var pending: [Int] {
        lock.lock(); defer { lock.unlock() }; return jobs.map(\.id)
    }
    func finish(_ id: Int, _ value: Int32) {
        lock.lock()
        let index = jobs.firstIndex { $0.id == id }!
        let job = jobs.remove(at: index)
        lock.unlock()
        job.value = value; job.semaphore.signal()
    }
}
enum EagleAuraStudioAccess {
    static let lookup = LookupJobs()
    static func currentSpringBoardPID() -> Int32 { lookup.read() }
}

@MainActor final class SystemFixture {
    let defaults: UserDefaults
    var island: EagleSurfaceTheme?, dock: EagleSurfaceTheme?
    var namePages = 0, iconPages = 0, processVerified = false
    var themeReadID = UUID(), saved: [String] = [], inFront = true
    init(_ defaults: UserDefaults) { self.defaults = defaults }
    func readThemes() { __READ__ }
    func show(_ readings: EagleSurfaceTheme.Readings) { __SHOW__ }
    func refreshTask() async { __TASK__ }
    func leave() { __LEAVE__ }
}

@main struct AsyncChecks {
    @MainActor static func main() async {
        let suite = "test.eagle.system-theme.async." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func save(_ id: String = "old") {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(33, forKey: "eagle.auraStudio.activeFlags")
            defaults.set(321, forKey: "eagle.auraStudio.activeSpringBoardPID")
            defaults.set(36, forKey: "eagle.auraStudio.activeIslandMode")
            defaults.set(id, forKey: "eagle.islandGallery.activeLiveID")
            defaults.set(35, forKey: "eagle.auraStudio.activeDockMode")
            defaults.set(id, forKey: "eagle.dockGallery.activeRemoteID")
        }
        func pending(_ count: Int) async -> [Int] {
            for _ in 0..<500 {
                let jobs = EagleAuraStudioAccess.lookup.pending
                if jobs.count == count { return jobs }
                try! await Task.sleep(for: .milliseconds(2))
            }
            preconditionFailure("Missing fixture worker")
        }
        func task(_ host: SystemFixture) -> Task<Void, Never> {
            Task { @MainActor in await host.refreshTask() }
        }
        save()
        let before = defaults.persistentDomain(forName: suite)!
        let fresh = SystemFixture(defaults)
        fresh.readThemes()
        precondition(!fresh.processVerified && fresh.dock == .gallery(id: "old") &&
                     fresh.island == .gallery(id: "old") && EagleAuraStudioAccess.lookup.pending.isEmpty)
        let verified = task(fresh); let id = await pending(1)
        EagleAuraStudioAccess.lookup.finish(id[0], 321); await verified.value
        precondition(fresh.processVerified && fresh.dock == .gallery(id: "old"))
        precondition(NSDictionary(dictionary: before).isEqual(to: defaults.persistentDomain(forName: suite)!))

        let busy = SystemFixture(defaults); busy.readThemes()
        let busyTask = task(busy); let busyID = await pending(1)
        EagleAuraStudioAccess.lookup.finish(busyID[0], -2); await busyTask.value
        precondition(!busy.processVerified && busy.dock == .gallery(id: "old"))

        // A second request finishes first. The stale PID cannot expire its result.
        let replaced = SystemFixture(defaults); replaced.readThemes()
        let old = task(replaced); let first = await pending(1)
        replaced.readThemes()
        let newer = task(replaced); let both = await pending(2)
        let second = both.first { $0 != first[0] }!
        EagleAuraStudioAccess.lookup.finish(second, 321); await newer.value
        EagleAuraStudioAccess.lookup.finish(first[0], 322); await old.value
        precondition(replaced.processVerified && replaced.dock == .gallery(id: "old"))

        // Preference changes also invalidate a result before the notification is handled.
        let changed = SystemFixture(defaults); changed.readThemes()
        let changedTask = task(changed); let changedID = await pending(1)
        defaults.set("new", forKey: "eagle.dockGallery.activeRemoteID")
        EagleAuraStudioAccess.lookup.finish(changedID[0], 321); await changedTask.value
        precondition(!changed.processVerified && changed.dock == .gallery(id: "old"))
        changed.readThemes()
        precondition(!changed.processVerified && changed.dock == .gallery(id: "new"))

        let offscreen = SystemFixture(defaults); offscreen.readThemes()
        let offscreenTask = task(offscreen); let offscreenID = await pending(1)
        offscreen.leave()
        EagleAuraStudioAccess.lookup.finish(offscreenID[0], 321); await offscreenTask.value
        precondition(!offscreen.processVerified)

        let cancelled = SystemFixture(defaults); cancelled.readThemes()
        let cancelledTask = task(cancelled); let cancelledID = await pending(1)
        cancelledTask.cancel()
        EagleAuraStudioAccess.lookup.finish(cancelledID[0], 321); await cancelledTask.value
        precondition(!cancelled.processVerified)

        let beforeOffscreen = EagleAuraStudioAccess.lookup.workerReads
        await offscreen.refreshTask()
        precondition(EagleAuraStudioAccess.lookup.workerReads == beforeOffscreen)
        precondition(EagleAuraStudioAccess.lookup.pending.isEmpty)
        print("PASS: actual System task uses shared lookup off-main; fresh/busy state, newer request, changed defaults, disappearance and cancellation reject late results; no Prepare/Apply/native backend")
    }
}
'''

for marker, value in (("__READ__", read_method), ("__SHOW__", show_method),
                      ("__TASK__", read_task), ("__LEAVE__", disappear)):
    ASYNC_FIXTURE = ASYNC_FIXTURE.replace(marker, isolated_defaults(value))

with tempfile.TemporaryDirectory(prefix="eagle-surface-theme-") as scratch:
    for name, content in (("Model", FIXTURE), ("Async", ASYNC_FIXTURE)):
        fixture = Path(scratch) / (name + ".swift")
        fixture.write_text(content)
        binary = Path(scratch) / name
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                        "-warnings-as-errors", "-parse-as-library", *map(str, SOURCES),
                        str(fixture), "-o", str(binary)], check=True, timeout=90)
        subprocess.run([str(binary)], check=True, timeout=30)
