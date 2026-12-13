import Foundation

@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}

@MainActor final class FixtureDefaults {
    static let standard = FixtureDefaults()
    var pending = true
    func set(_ value: Bool, forKey key: String) {
        precondition(key == "pending")
        pending = value
    }
}

@MainActor enum FixtureQueues {
    enum QoS { case userInitiated }
    struct Queue {
        func async(_ body: @escaping () -> Void) { jobs.append(body) }
    }
    static let main = Queue()
    static func global(qos: QoS) -> Queue { Queue() }
    static var jobs: [() -> Void] = []
    static func drain() {
        var iterations = 0
        while !jobs.isEmpty {
            iterations += 1
            precondition(iterations < 100)
            jobs.removeFirst()()
        }
    }
}

@MainActor struct FakeRuntime {
    var isSandboxReady = true
}

@MainActor struct FakeApp {
    let name: String
    var hiddenFromSpringboard = false
    var pngIconPaths = ["icon.png"]
    var hasBackup = true
    var restoreFails = false

    func backedUpIconURL(fileName: String) -> URL? {
        hasBackup ? URL(fileURLWithPath: "/backup/" + fileName) : nil
    }
    func restorePNGIcons() throws {
        Host.restored.append(name)
        if restoreFails { throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "restore failed for " + name]) }
    }
}

@MainActor final class Host {
    static var restored: [String] = []
    var runtime = FakeRuntime()
    var installedApps: [FakeApp] = []
    var discoveredApps: [FakeApp] = []
    var discoveryFails = false
    var isFixingUp = false
    var fixupFailed = false
    var showFixupSheet = false
    var fixupProgress = 0.0
    var fixupMessage = ""
    let pendingFixupKey = "pending"
    var hasPendingFixup: Bool { FixtureDefaults.standard.pending }

    func refreshApps(requireCompleteScan: Bool = false) throws {
        precondition(requireCompleteScan)
        if discoveryFails { throw NSError(domain: "fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "scan failed"]) }
        installedApps = discoveredApps
    }
}

@main struct Checks {
    @MainActor static func main() {
        let defaults = FixtureDefaults.standard
        let host = Host()
        host.runtime.isSandboxReady = false
        host.startPendingFixup()
        precondition(host.fixupFailed && defaults.pending && host.showFixupSheet && !host.isFixingUp)

        host.runtime.isSandboxReady = true
        host.discoveryFails = true
        host.startPendingFixup()
        precondition(host.fixupFailed && defaults.pending && host.fixupMessage.contains("scan failed"))
        host.discoveryFails = false

        host.startPendingFixup()
        precondition(host.fixupFailed && defaults.pending && host.fixupMessage.contains("No apps"))
        host.discoveredApps = [FakeApp(name: "no-backup", hasBackup: false)]
        host.startPendingFixup()
        precondition(host.fixupFailed && defaults.pending && Host.restored.isEmpty)

        host.discoveredApps = [FakeApp(name: "first"), FakeApp(name: "second", restoreFails: true)]
        host.startPendingFixup()
        FixtureQueues.drain()
        precondition(host.fixupFailed && defaults.pending && !host.isFixingUp)
        precondition(host.fixupMessage.contains("restore failed for second"))
        precondition(Host.restored == ["first", "second"])

        Host.restored = []
        host.discoveredApps = [FakeApp(name: "first"), FakeApp(name: "second")]
        host.startPendingFixup()
        FixtureQueues.drain()
        precondition(!host.fixupFailed && !defaults.pending && !host.isFixingUp)
        precondition(Host.restored == ["first", "second"])
        print("PASS: icon fixup keeps pending on access, discovery, backup and restore failures; successful retry clears it")
    }
}
