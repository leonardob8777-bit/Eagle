import Foundation

nonisolated struct ChangeSpec {
    let name: String
    var theme: String?
    var changed = 1
    var setError = false
    var backupError = false
    var restoreError = false
}

nonisolated struct Scenario {
    let name: String
    var changes: [ChangeSpec] = []
    var neededError = false
    var directoryError = false
    var expectedChanges = 0
    var expectedErrors: [String] = []
    var expectedReferenceChanges: Int?
    var seedPending = true
}

nonisolated struct Failure: Equatable {
    let domain: String
    let code: Int
    let message: String
}

nonisolated struct Snapshot: Equatable {
    let events: [String]
    let errors: [String]?
    let changes: Int?
    let failure: Failure?
    let pending: Bool
    let applying: Bool
    let progress: Double
    let message: String
}

@MainActor enum Context {
    static var scenario = Scenario(name: "uninitialized")
    static var phase = "worker"
    static var events: [String] = []
    static var requests = 0
    static func note(_ value: String) { events.append(phase + ":" + value) }
    static func requestCache() {
        precondition(phase == "worker", "Cache request moved away from the applying queue")
        requests += 1
        note("cache.request")
    }
}

// This represents only request submission, never a successful XPC reply.
@MainActor func clearIconCache() { Context.requestCache() }
nonisolated struct FakeCacheAccess: EagleIconCacheAccess {
    func requestInvalidation() {
        MainActor.assumeIsolated { Context.requestCache() }
    }
}

@MainActor enum FixtureQueues {
    struct Queue {
        func async(_ work: @escaping () -> Void) {
            Context.note("enqueue.main")
            jobs.append(work)
        }
    }
    static let main = Queue()
    static var jobs: [() -> Void] = []
    static func drain() {
        var count = 0
        while !jobs.isEmpty {
            count += 1
            precondition(count < 50)
            Context.phase = "main"
            Context.note("run")
            jobs.removeFirst()()
        }
        Context.phase = "worker"
    }
}

@MainActor final class FixtureDefaults {
    static let standard = FixtureDefaults()
    var pending = false
    func set(_ value: Bool, forKey key: String) {
        precondition(key == "lara.iconThemes.pendingFixup")
        Context.note("pending:\(value)")
        pending = value
    }
}

nonisolated struct EagleIconShape {
    let value = "fixture-shape"
}
nonisolated struct EagleThemedIcon { let themeName: String }
nonisolated struct EagleIconApplyResult {
    let errors: [String]
    let fileChangeCount: Int
}
@MainActor enum LaraL10n {
    static func text(en: String, es: String) -> String { en }
}
typealias EagleLocalization = LaraL10n

@MainActor struct FixtureApp {
    let spec: ChangeSpec
    var name: String { spec.name }
    func backUpPNGIcons() throws {
        Context.note("backup:" + name)
        if spec.backupError {
            throw NSError(domain: "FixtureBackup", code: 11,
                          userInfo: [NSLocalizedDescriptionKey: "backup \(name) failed"])
        }
    }
    func setPNGIcons(icon: EagleThemedIcon, shape: EagleIconShape) throws -> Int {
        precondition(shape.value == "fixture-shape" && icon.themeName == spec.theme)
        Context.note("set:\(name):\(icon.themeName)")
        if spec.setError {
            throw NSError(domain: "FixtureSet", code: 7, userInfo: [NSLocalizedDescriptionKey: "set \(name) failed"])
        }
        return spec.changed
    }
    func restorePNGIcons() throws {
        Context.note("restore:" + name)
        if spec.restoreError {
            throw NSError(domain: "FixtureRestore", code: 8, userInfo: [NSLocalizedDescriptionKey: "restore \(name) failed"])
        }
    }
}
@MainActor struct EagleAppIconChange {
    let app: FixtureApp
    let icon: EagleThemedIcon?
}

@MainActor final class FixtureFileManager {
    func createDirectory(at url: URL, withIntermediateDirectories intermediates: Bool, attributes: [FileAttributeKey: Any]?) throws {
        precondition(intermediates && attributes == nil)
        precondition(url.deletingLastPathComponent() == processedThemesDir)
        Context.note("mkdir:" + url.lastPathComponent)
        if Context.scenario.directoryError {
            throw NSError(domain: "FixtureDirectory", code: 9)
        }
    }
}
let processedThemesDir = URL(fileURLWithPath: "/simulated/processed", isDirectory: true)

@MainActor class WorkflowHost {
    let iconCache: any EagleIconCacheAccess = FakeCacheAccess()
    let fm = FixtureFileManager()
    let pendingFixupKey = "lara.iconThemes.pendingFixup"
    var hasPendingFixup: Bool { FixtureDefaults.standard.pending }
    var selectedIconShape: EagleIconShape { Context.note("shape"); return EagleIconShape() }
    var isApplying = false { didSet { Context.note("applying:\(isApplying)") } }
    var applyProgress: Double = -1 { didSet { Context.note("progress:\(applyProgress)") } }
    var applyMessage = "initial" { didSet { Context.note("message:" + applyMessage) } }
    init() {}
    func createDirectoriesIfNeeded() { Context.note("roots") }
    func neededChanges() throws -> [EagleAppIconChange] {
        Context.note("needed")
        if Context.scenario.neededError {
            throw NSError(domain: "FixtureNeeded", code: 10, userInfo: [NSLocalizedDescriptionKey: "needed changes failed"])
        }
        return Context.scenario.changes.map { spec in
            EagleAppIconChange(app: FixtureApp(spec: spec), icon: spec.theme.map { EagleThemedIcon(themeName: $0) })
        }
    }
}
@MainActor final class ReferenceHost: WorkflowHost {}
@MainActor final class CurrentHost: WorkflowHost {}

@main struct Checks {
    @MainActor static func main() {
        let cases: [Scenario] = [
            Scenario(name: "empty"),
            Scenario(name: "apply", changes: [ChangeSpec(name: "Águila 🦅", theme: "theme 秋", changed: 3)], expectedChanges: 3),
            Scenario(name: "restore", changes: [ChangeSpec(name: "Restore", theme: nil)]),
            Scenario(name: "mixed", changes: [
                ChangeSpec(name: "First", theme: "one", changed: 2),
                ChangeSpec(name: "Second", theme: nil),
                ChangeSpec(name: "Third", theme: "two", changed: 4),
            ], expectedChanges: 6),
            Scenario(name: "set-error-continues", changes: [
                ChangeSpec(name: "First", theme: "one", setError: true),
                ChangeSpec(name: "Second", theme: "two", changed: 2),
            ], expectedChanges: 2, expectedErrors: ["set First failed"]),
            Scenario(name: "backup-error-skips-writer", changes: [
                ChangeSpec(name: "First", theme: "one", backupError: true),
                ChangeSpec(name: "Second", theme: "two", changed: 2),
            ], expectedChanges: 2, expectedErrors: ["backup First failed"], expectedReferenceChanges: 3),
            Scenario(name: "restore-error-continues", changes: [
                ChangeSpec(name: "First", theme: nil, restoreError: true),
                ChangeSpec(name: "Second", theme: "two", changed: 2),
            ], expectedChanges: 2, expectedErrors: ["restore First failed"]),
            Scenario(name: "all-errors-still-requests", changes: [
                ChangeSpec(name: "First", theme: "one", setError: true),
                ChangeSpec(name: "Second", theme: nil, restoreError: true),
            ], expectedErrors: ["set First failed", "restore Second failed"]),
            Scenario(name: "needed-error", neededError: true),
            Scenario(name: "directory-error-ignored", changes: [ChangeSpec(name: "First", theme: "one", changed: 2)], directoryError: true, expectedChanges: 2),
            Scenario(name: "zero-set", changes: [ChangeSpec(name: "First", theme: "one", changed: 0)]),
            Scenario(name: "negative-set", changes: [ChangeSpec(name: "First", theme: "one", changed: -2)], expectedChanges: -2),
            Scenario(name: "empty-pending-false", seedPending: false),
        ]

        func run(_ scenario: Scenario, reference: Bool) -> Snapshot {
            Context.scenario = scenario
            Context.phase = "worker"
            Context.events = []
            Context.requests = 0
            FixtureQueues.jobs = []
            FixtureDefaults.standard.pending = scenario.seedPending
            let host: WorkflowHost = reference ? ReferenceHost() : CurrentHost()
            var result: EagleIconApplyResult?
            var failure: Failure?
            do {
                if let host = host as? ReferenceHost { result = try host.applyThemes() }
                else { result = try (host as! CurrentHost).applyThemes() }
                Context.note("return")
            } catch {
                let error = error as NSError
                failure = Failure(domain: error.domain, code: error.code, message: error.localizedDescription)
                Context.note("throw")
            }
            if scenario.neededError {
                precondition(Context.events == ["worker:roots", "worker:needed", "worker:throw"])
                precondition(FixtureQueues.jobs.isEmpty && Context.requests == 0)
                precondition(FixtureDefaults.standard.pending == scenario.seedPending)
                precondition(failure == Failure(domain: "FixtureNeeded", code: 10, message: "needed changes failed"))
            } else {
                precondition(failure == nil && Context.requests == 1)
                let expectedChanges = reference
                    ? scenario.expectedReferenceChanges ?? scenario.expectedChanges
                    : scenario.expectedChanges
                let expectedErrors = reference && scenario.expectedReferenceChanges != nil
                    ? [] : scenario.expectedErrors
                precondition(result?.fileChangeCount == expectedChanges && result?.errors == expectedErrors)
                let expectedPending = reference
                    ? expectedChanges > 0
                    : scenario.seedPending || expectedChanges > 0 || !expectedErrors.isEmpty
                precondition(FixtureDefaults.standard.pending == expectedPending)
                let cacheIndex = Context.events.firstIndex(of: "worker:cache.request")!
                precondition(Context.events[cacheIndex - 1] == "worker:enqueue.main",
                             "Cache progress stopped being enqueued before requesting invalidation")
                precondition(Array(Context.events.suffix(4)) == [
                    "worker:cache.request", "worker:pending:\(expectedPending)",
                    "worker:enqueue.main", "worker:return",
                ], "Cache request moved after preference update, defer or return")
                let operations = Context.events.enumerated().filter {
                    $0.element.hasPrefix("worker:set:") || $0.element.hasPrefix("worker:restore:")
                }
                let expectedOperations = reference ? scenario.changes.count :
                    scenario.changes.filter { !$0.backupError }.count
                precondition(operations.count == expectedOperations)
                precondition(operations.allSatisfy { $0.offset < cacheIndex }, "Cache requested before applying every change")
                precondition(!host.isApplying && host.applyProgress == -1 && host.applyMessage == "initial",
                             "Queued progress became immediate")
            }
            FixtureQueues.drain()
            precondition(!host.isApplying)
            if !scenario.neededError {
                precondition(host.applyProgress == 1 && host.applyMessage == "Refreshing the icon cache…")
            }
            return Snapshot(
                events: Context.events, errors: result?.errors, changes: result?.fileChangeCount,
                failure: failure, pending: FixtureDefaults.standard.pending,
                applying: host.isApplying, progress: host.applyProgress, message: host.applyMessage
            )
        }

        var events = 0
        for scenario in cases {
            let expected = run(scenario, reference: true)
            let actual = run(scenario, reference: false)
            if scenario.expectedReferenceChanges != nil {
                precondition(actual != expected)
                precondition(!actual.events.contains(where: { $0.hasPrefix("worker:set:First:") }),
                             "A theme writer ran after its original backup failed")
                precondition(expected.events.contains(where: { $0.hasPrefix("worker:set:First:") }),
                             "The historical unchecked backup failure was not reproduced")
            } else {
                let referenceEvents = expected.events.filter { !$0.hasPrefix("worker:pending:") }
                let currentEvents = actual.events.filter { !$0.hasPrefix("worker:pending:") }
                precondition(currentEvents == referenceEvents && actual.errors == expected.errors &&
                             actual.changes == expected.changes && actual.failure == expected.failure &&
                             actual.applying == expected.applying && actual.progress == expected.progress &&
                             actual.message == expected.message,
                             "Cache/application workflow diverged: " + scenario.name)
            }
            events += actual.events.count
        }
        print("PASS: \(cases.count) PNG/cache workflows / \(events) ordered events; failed backup skips theme writer, other routes preserve cache timing; requests and queues simulated")
    }
}
