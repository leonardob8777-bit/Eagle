import Foundation

nonisolated struct Scenario {
    let name: String
    var prepared = true
    var hasSession = true
    var prepareError: String?
    var targetPID: Int32 = 42
    var beforePID: Int32 = 42
    var afterPID: Int32 = 42
    var isolated = true
    var laterIsolated: Bool?
    var admitted = true
    var shape: Int32 = 0
    var shaped: Int32 = 2
    var themed: Int32 = 3
    var healthy = true
    var timedOut = false
    var nativeError: String?
    var expectedCode: Int?
    var expectedCounts: [Int] = [2, 3]
    var expectedNativeCalls = 2
    var expectedQuarantines = 0
}

nonisolated enum CompletionSnapshot: Equatable {
    case success(Int, Int)
    case failure(String, Int, String)
}

nonisolated struct RunSnapshot: Equatable {
    let events: [String]
    let result: CompletionSnapshot
    let isApplying: Bool
    let progress: Double
    let message: String
}

@MainActor enum Context {
    static var scenario = Scenario(name: "uninitialized")
    static var events: [String] = []
    static var phase = "caller"
    static var pidReads = 0
    static var isolationReads = 0
    static var owner: String?
    static var session: RemoteCall!
    static let paths = ["org.eagle.Águila": "/scratch/秋 🦅.png", "org.eagle.other": "/scratch/other.png"]

    static func note(_ value: String) { events.append(phase + ":" + value) }

    static func currentPID() -> Int32 {
        let value = pidReads == 0 ? scenario.beforePID : scenario.afterPID
        note("lookup:\(pidReads):\(value)")
        pidReads += 1
        return value
    }

    static func shape(_ process: RemoteCall, _ shape: Int32) -> Int32 {
        precondition(process === session && shape == scenario.shape)
        precondition(phase == "background" && owner == "Live Icons fixture-token")
        note("native.shape:\(shape)")
        return scenario.shaped
    }

    static func theme(_ process: RemoteCall, _ paths: [String: String], _ shape: Int32) -> Int32 {
        precondition(process === session && paths == Self.paths && shape == scenario.shape)
        precondition(phase == "background" && owner == "Live Icons fixture-token")
        note("native.theme:\(shape)")
        return scenario.themed
    }
}

@MainActor final class RemoteCall {
    var pid: Int32 { Context.note("read.pid"); return Context.scenario.targetPID }
    var creatingExtraThread: Bool {
        Context.note("read.isolated")
        defer { Context.isolationReads += 1 }
        if Context.isolationReads > 0, let later = Context.scenario.laterIsolated { return later }
        return Context.scenario.isolated
    }
    var isHealthy: Bool { Context.note("read.health"); return Context.scenario.healthy }
    var lastCallTimedOut: Bool { Context.note("read.timeout"); return Context.scenario.timedOut }
    var lastError: String? { Context.note("read.error"); return Context.scenario.nativeError }
}

// These functions only observe the controlled, main-actor test scheduler.
// Its logical background phase does not run any native work or real thread.
nonisolated func find_process_pid(_ process: UnsafePointer<CChar>) -> Int32 {
    let name = String(cString: process)
    return MainActor.assumeIsolated {
        precondition(name == "SpringBoard")
        return Context.currentPID()
    }
}
nonisolated func eagle_apply_live_icon_shape(_ process: RemoteCall, _ shape: Int32) -> Int32 {
    MainActor.assumeIsolated { Context.shape(process, shape) }
}
nonisolated func eagle_apply_live_icon_theme(
    _ process: RemoteCall, _ paths: [String: String], _ shape: Int32
) -> Int32 {
    MainActor.assumeIsolated { Context.theme(process, paths, shape) }
}

nonisolated struct FakeLiveIconAccess: EagleLiveIconAccess {
    typealias Session = RemoteCall
    func sessionPID(session: RemoteCall) -> Int32 {
        MainActor.assumeIsolated { session.pid }
    }
    func hasExtraThread(session: RemoteCall) -> Bool {
        MainActor.assumeIsolated { session.creatingExtraThread }
    }
    func isHealthy(session: RemoteCall) -> Bool {
        MainActor.assumeIsolated { session.isHealthy }
    }
    func didTimeOut(session: RemoteCall) -> Bool {
        MainActor.assumeIsolated { session.lastCallTimedOut }
    }
    func lastError(session: RemoteCall) -> String? {
        MainActor.assumeIsolated { session.lastError }
    }
    func currentSpringBoardPID() -> Int32 {
        MainActor.assumeIsolated { Context.currentPID() }
    }
    func applyShape(session: RemoteCall, shape: Int32) -> Int {
        Int(eagle_apply_live_icon_shape(session, shape))
    }
    func applyTheme(session: RemoteCall, paths: [String: String], shape: Int32) -> Int {
        Int(eagle_apply_live_icon_theme(session, paths, shape))
    }
}

@MainActor enum FixtureQueues {
    enum QoS { case userInitiated }
    struct Queue {
        let phase: String
        func async(_ body: @escaping () -> Void) {
            Context.note("enqueue." + phase)
            jobs.append((phase, body))
        }
    }
    static var jobs: [(String, () -> Void)] = []
    static let main = Queue(phase: "main")
    static func global(qos: QoS) -> Queue { Queue(phase: "background") }
    static func drain() {
        var count = 0
        while !jobs.isEmpty {
            count += 1
            precondition(count < 40, "Workflow unexpectedly requeued itself")
            let (phase, body) = jobs.removeFirst()
            Context.phase = phase
            Context.note("run")
            body()
        }
        Context.phase = "caller"
    }
}

@MainActor final class FakeRuntime {
    var isPrepared: Bool { Context.note("ready"); return Context.scenario.prepared }
    func prepareSession(
        process: String, timeout: TimeInterval, completion: @escaping (RemoteCall?, String?) -> Void
    ) {
        precondition(process == "SpringBoard" && timeout == 20)
        Context.note("prepare:\(process):\(timeout)")
        completion(Context.scenario.hasSession ? Context.session : nil, Context.scenario.prepareError)
    }
    func beginExclusive(label: String, expectedSession: RemoteCall) -> Bool {
        precondition(label == "Live Icons fixture-token" && expectedSession === Context.session)
        Context.note("begin:" + label)
        if Context.scenario.admitted { Context.owner = label }
        return Context.scenario.admitted
    }
    func endExclusive(label: String) {
        precondition(Context.phase == "main" && Context.owner == label)
        Context.note("end:" + label)
        Context.owner = nil
    }
    func quarantine(reason: String) {
        Context.note("quarantine.request:" + reason)
        if Context.phase == "background" {
            FixtureQueues.main.async { Context.note("quarantine.lock:" + reason) }
        } else {
            Context.note("quarantine.lock:" + reason)
        }
    }
}

nonisolated struct EagleIconShape {
    let liveValue: Int32
    static let original = Self(liveValue: 0)
}
nonisolated struct EagleLiveIconResult {
    let shapedIconCount: Int
    let themedIconCount: Int
}
@MainActor enum LaraL10n {
    static func text(en: String, es: String) -> String { en }
}
typealias EagleLocalization = LaraL10n

@MainActor class WorkflowHost {
    let runtime = FakeRuntime()
    let liveIcons: any EagleLiveIconAccess<RemoteCall> = FakeLiveIconAccess()
    var selectedIconShape: EagleIconShape { EagleIconShape(liveValue: Context.scenario.shape) }
    var isApplying = false { didSet { Context.note("applying:\(isApplying)") } }
    var applyProgress: Double = 0 { didSet { Context.note("progress:\(applyProgress)") } }
    var applyMessage = "" { didSet { Context.note("message:" + applyMessage) } }
    init() {}
    func preferredLiveIconPaths() -> [String: String] {
        Context.note("paths")
        return Context.paths
    }
}
@MainActor final class ReferenceHost: WorkflowHost {}
@MainActor final class CurrentHost: WorkflowHost {}

@main struct Checks {
    @MainActor static func main() {
        var scenarios: [Scenario] = []
        func add(_ name: String, _ configure: (inout Scenario) -> Void = { _ in }) {
            var value = Scenario(name: name)
            configure(&value)
            scenarios.append(value)
        }
        func reject(_ value: inout Scenario, _ code: Int, quarantine: Int = 0) {
            value.expectedCode = code
            value.expectedNativeCalls = 0
            value.expectedQuarantines = quarantine
        }
        add("not-prepared") { $0.prepared = false; reject(&$0, 12) }
        add("missing-session") { $0.hasSession = false; reject(&$0, 12) }
        add("blank-prepare-error") { $0.hasSession = false; $0.prepareError = " \n "; reject(&$0, 12) }
        add("trimmed-prepare-error") { $0.hasSession = false; $0.prepareError = "  preparation failed 秋 \n"; reject(&$0, 12) }
        add("zero-target") { $0.targetPID = 0; reject(&$0, 14, quarantine: 1) }
        add("negative-target") { $0.targetPID = -1; reject(&$0, 14, quarantine: 1) }
        add("PID-mismatch") { $0.beforePID = 43; reject(&$0, 14, quarantine: 1) }
        add("missing-PID") { $0.beforePID = -1; reject(&$0, 14, quarantine: 1) }
        add("unisolated-session") { $0.isolated = false; reject(&$0, 14, quarantine: 1) }
        add("changing-isolation") {
            $0.isolated = false; $0.laterIsolated = true; reject(&$0, 14, quarantine: 1)
        }
        add("exclusive-denied") { $0.admitted = false; reject(&$0, 15) }
        add("original-order")
        add("changed-order") { $0.shape = 1 }
        add("negative-shape-value") { $0.shape = -7 }
        add("zero-shaped") { $0.shaped = 0; $0.expectedCode = 13 }
        add("negative-shaped") { $0.shaped = -9; $0.expectedCode = 13 }
        add("zero-shaped-theme-first") { $0.shape = 2; $0.shaped = 0; $0.expectedCode = 13 }
        add("negative-themed") { $0.shape = 2; $0.themed = -8; $0.expectedCounts = [2, 0] }
        add("zero-themed") { $0.themed = 0; $0.expectedCounts = [2, 0] }
        add("unhealthy") { $0.healthy = false; $0.expectedCode = 17; $0.expectedQuarantines = 1 }
        add("timed-out") { $0.timedOut = true; $0.expectedCode = 17; $0.expectedQuarantines = 1 }
        add("empty-native-error") { $0.nativeError = "" }
        add("native-error") { $0.nativeError = "native failure 秋"; $0.expectedCode = 17; $0.expectedQuarantines = 1 }
        add("PID-restarted") { $0.afterPID = 99; $0.expectedCode = 16; $0.expectedQuarantines = 1 }
        add("restart-before-health-failure") {
            $0.afterPID = -1; $0.healthy = false; $0.nativeError = "native fault"
            $0.expectedCode = 16; $0.expectedQuarantines = 1
        }
        add("health-before-zero-shaped") {
            $0.shaped = 0; $0.timedOut = true; $0.expectedCode = 17; $0.expectedQuarantines = 1
        }
        add("max-counts") {
            $0.shaped = Int32.max; $0.themed = Int32.max
            $0.expectedCounts = [Int(Int32.max), Int(Int32.max)]
        }

        func run(_ scenario: Scenario, reference: Bool) -> RunSnapshot {
            Context.scenario = scenario
            Context.events = []
            Context.phase = "caller"
            Context.pidReads = 0
            Context.isolationReads = 0
            Context.owner = nil
            Context.session = RemoteCall()
            FixtureQueues.jobs = []
            let host: WorkflowHost = reference ? ReferenceHost() : CurrentHost()
            var completion: CompletionSnapshot?
            let finish: (Result<EagleLiveIconResult, Error>) -> Void = { result in
                precondition(Context.phase == "main" && completion == nil && !host.isApplying)
                switch result {
                case let .success(value):
                    completion = .success(value.shapedIconCount, value.themedIconCount)
                case let .failure(error):
                    let value = error as NSError
                    completion = .failure(value.domain, value.code, value.localizedDescription)
                }
                Context.note("completion")
            }
            if let host = host as? ReferenceHost { host.applyLiveIcons(completion: finish) }
            else { (host as! CurrentHost).applyLiveIcons(completion: finish) }
            precondition(completion == nil && !FixtureQueues.jobs.isEmpty,
                         "Workflow completion stopped being deferred")
            FixtureQueues.drain()
            guard let completion else { preconditionFailure("Missing completion: " + scenario.name) }
            precondition(!host.isApplying && Context.owner == nil)
            return RunSnapshot(
                events: Context.events, result: completion, isApplying: host.isApplying,
                progress: host.applyProgress, message: host.applyMessage
            )
        }

        var eventCount = 0
        for scenario in scenarios {
            let expected = run(scenario, reference: true)
            let actual = run(scenario, reference: false)
            precondition(actual == expected, "Workflow mismatch: " + scenario.name)
            switch actual.result {
            case let .failure(domain, code, message):
                precondition(domain == "IconThemer" && code == scenario.expectedCode,
                             "Incorrect error classification: " + scenario.name)
                if scenario.name == "trimmed-prepare-error" { precondition(message == "preparation failed 秋") }
                if scenario.name == "changing-isolation" { precondition(message.hasSuffix("isolated true)")) }
            case let .success(shaped, themed):
                precondition(scenario.expectedCode == nil && [shaped, themed] == scenario.expectedCounts)
            }
            let native = actual.events.filter { $0.contains(":native.") }
            precondition(native.count == scenario.expectedNativeCalls, "Native calls skipped or added: " + scenario.name)
            let quarantines = actual.events.filter { $0.contains(":quarantine.lock:") }
            precondition(quarantines.count == scenario.expectedQuarantines)
            if !native.isEmpty {
                let order = scenario.shape == 0 ? ["shape", "theme"] : ["theme", "shape"]
                precondition(native == order.map { "background:native.\($0):\(scenario.shape)" })
                let finalNative = actual.events.lastIndex(where: { $0.contains(":native.") })!
                let after = Array(actual.events.dropFirst(finalNative + 1).prefix(4))
                precondition(after == [
                    "background:read.health", "background:read.timeout", "background:read.error",
                    "background:lookup:1:\(scenario.afterPID)",
                ], "Post-call snapshot changed: " + scenario.name)
                precondition(actual.events.filter { $0.hasPrefix("main:end:") } == ["main:end:Live Icons fixture-token"])
            }
            eventCount += actual.events.count
        }
        print("PASS: \(scenarios.count) complete live-icon workflows / \(eventCount) ordered events match b8fff85; admission, operation order, metadata reads, exact errors, progress and deferred completion; queues and native sessions simulated")
    }
}
